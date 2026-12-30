import 'dart:io';
import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:just_audio/just_audio.dart';
import 'package:media_kit/media_kit.dart' show NativePlayer;
import 'package:path/path.dart' as p;

import '../models/repeat_mode.dart';
import '../models/song.dart';
import '../core/utils/problem_log.dart';
import 'mpv_equalizer.dart';
import 'mpv_tracks.dart';
import 'playback_rules.dart';
import 'sound_effects.dart';

export 'playback_rules.dart';

part 'audio_handler/bridge.dart';
part 'audio_handler/convert.dart';
part 'audio_handler/crossfade.dart';
part 'audio_handler/file_swap.dart';
part 'audio_handler/players.dart';
part 'audio_handler/song_sound.dart';

/// One song in the queue; [id] tells apart two entries of the same song.
typedef QueueEntry = ({Song song, Object id});

/// The app's single audio player and its queue.
///
/// It is an audio_service handler: on Android the system notification, lock
/// screen and headset buttons call the same methods as the app's buttons.
/// Screens never talk to just_audio directly; they go through
/// `player_provider.dart`, which uses this class.
class OffBeatAudioHandler extends BaseAudioHandler with SeekHandler {
  /// [endsEarly] is for tests: Android's way at the end of a song.
  OffBeatAudioHandler({@visibleForTesting bool? endsEarly})
    : _endsEarly = endsEarly ?? Platform.isAndroid {
    // Keep the system's view of the player (notification, lock screen) in
    // sync with just_audio.
    _player.playbackEventStream.listen(
      (_) => _broadcastState(),
      onError: (Object _) => _broadcastState(),
    );
    _player.playingStream.listen((_) => _broadcastState());
    _player.loopModeStream.listen((_) => _broadcastState());
    List<IndexedAudioSource>? lastSequence;
    _player.sequenceStream.listen((sequence) {
      if (identical(lastSequence, sequence)) return;
      lastSequence = sequence;
      if (_swappingFile) {
        _queueDirty = true;
        return;
      }
      _broadcastQueue();
    });
    // just_audio sends a copy with each playback event, several a second
    // while playing (mpv); only a real change goes on, or everything that
    // follows the queue rebuilds it all the time.
    SequenceState? last;
    _player.sequenceStateStream.listen((state) {
      final before = last;
      last = state;
      if (before != null &&
          identical(before.sequence, state.sequence) &&
          before.currentIndex == state.currentIndex &&
          identical(before.shuffleIndices, state.shuffleIndices) &&
          before.shuffleModeEnabled == state.shuffleModeEnabled &&
          before.loopMode == state.loopMode) {
        return;
      }
      _sequenceStates.add(state);
    });
    // A renamed song that was playing gets its new file once it isn't.
    _player.currentIndexStream.listen((_) {
      // Mid-swap the player passes other entries; the swap sets the pitch.
      if (_swappingFile) return;
      _songMayHaveChanged();
      _swapRenamed();
      // A song that kept its file near its end; the swap is silent now.
      if (_swapLater) _swapPlayedFiles();
    });
    if (Platform.isWindows) onMpvLoad = _soundForLoad;
    if (_endsEarly) {
      _player.playbackEventStream.listen(
        (_) => _planSongEnd(),
        onError: (Object _) {},
      );
      _player.playingStream.listen((_) => _planSongEnd());
      _player.speedStream.listen((_) => _planSongEnd());
    }
    _player.errorStream.listen(_skipFailed);
    _player.processingStateStream.listen((state) {
      if (state == ProcessingState.ready) _errorSkips = 0;
      if (state == ProcessingState.completed) _queueEnded();
    });
  }

  /// The last song ended with repeat off. just_audio still counts that as
  /// playing, so the screens showed pause at -0:00; stop at the start of
  /// that song instead, ready for Play.
  Future<void> _queueEnded() async {
    // The sleep timer's song was the last one, and ended before the timer
    // stopped it. Asleep, so a song that is awaited doesn't play on. Not when
    // another song was just chosen: the timer is for that one then.
    if (_onSongEnd != null && !_loading && !_jumping) {
      return _stopAtSongEnd(movedOn: false);
    }
    _queueOver = true;
    await pause();
    await _player.seek(Duration.zero);
  }

  /// The queue played to its end, and nothing was played since.
  bool _queueOver = false;

  /// Songs edited while queued, by their queue entry. What the screens show
  /// changes; the playing file isn't reloaded, so the music doesn't stop.
  final _edits = Expando<Song>();

  /// Queue entries whose file was rewritten (new tags or lyrics) after the
  /// player opened it. Playing on reads the old open file, but a seek
  /// reopens it by name and lands at the old byte offsets in the new file,
  /// which fails or plays noise; so a seek in such a song reloads it first.
  final _rewritten = Expando<bool>();

  /// The player's sequence state, sent again after an edit so the screens
  /// show the new tags.
  final _sequenceStates = StreamController<SequenceState>.broadcast();

  Stream<SequenceState> get _sequenceStateStream async* {
    yield _player.sequenceState;
    yield* _sequenceStates.stream;
  }

  void _broadcastQueue() {
    _queueDirty = false;
    queue.add([for (final s in _player.sequence) _mediaItemFor(_song(s))]);
  }

  bool _queueDirty = false;
  final _mediaItems = Expando<MediaItem>();

  MediaItem _mediaItemFor(Song song) =>
      _mediaItems[song] ??= _toMediaItem(song);

  /// On the phone it reads 15 s ahead rather than 50: songs come from the
  /// phone itself, and one made while it plays (see [setVocalFile]) must be
  /// ready that far.
  final AudioPlayer _player = AudioPlayer(
    audioLoadConfiguration: const AudioLoadConfiguration(
      androidLoadControl: AndroidLoadControl(
        minBufferDuration: Duration(seconds: 15),
        maxBufferDuration: Duration(seconds: 15),
      ),
    ),
  );

  /// Files that failed in a row; reset once a song is ready to play.
  int _errorSkips = 0;

  /// When a file can't be played, goes to the song after it (up to 3 in a
  /// row) instead of stopping. just_audio's own maxSkipsOnError goes "next
  /// from wherever the player is now", which could already be one further
  /// and then skipped a good song: this jumps to an exact index instead.
  void _skipFailed(PlayerException error) {
    final next = nextAfterError(
      error.index ?? _player.currentIndex,
      _player.sequence.length,
      _errorSkips,
    );
    if (next == null) {
      _player.pause();
      return;
    }
    _errorSkips++;
    scheduleMicrotask(
      () => _player.seek(Duration.zero, index: next).catchError((_) {}),
    );
  }

  /// Shuffle reorders the queue itself (the current song keeps playing), so
  /// the queue always lists songs in the order they will play.
  /// [_unshuffled] is the order to go back to when shuffle is switched off.
  bool _shuffle = false;
  List<Song> _unshuffled = const [];

  /// Paths of the songs played in this listen, oldest first, the current
  /// one last. Switching shuffle on puts the ones still queued before the
  /// current song, so Previous goes back to them. Cleared when a list is
  /// played, and when every queued song has had its turn.
  List<String> _played = const [];
  final _shuffleChanges = StreamController<bool>.broadcast();

  /// How long every song fades in at its start and out at its end; zero is
  /// off. The volume follows the position, so it also works for gapless
  /// changes, where the player never stops between songs.
  Duration _fade = Duration.zero;
  final _fadeChanges = StreamController<Duration>.broadcast();
  StreamSubscription<Duration>? _fadeSubscription;

  /// OffBeat's own volume (the laptop's slider), 0 to 1. The fades work
  /// under it: the player's volume is this times the fade.
  double _volume = 1;
  final _volumeChanges = StreamController<double>.broadcast();

  /// True while [_jump] fades out by itself.
  bool _jumping = false;

  /// True while a song is being timed (Sync lyrics): playing it again and
  /// again to tap along isn't listening, so it adds no plays.
  bool timingLyrics = false;

  /// The queue, in play order.
  List<Song> get songs => [for (final s in _player.sequence) _song(s)];

  /// Where the current song is in [songs], as the player has it right now.
  int? get currentIndex => _player.currentIndex;

  /// The queue and the index of the current song in it. Each entry has an
  /// id of its own, because the same song can be queued twice.
  Stream<({List<QueueEntry> entries, int? index})> get queueStream =>
      _sequenceStateStream.map(
        (state) => (
          entries: [for (final s in state.sequence) (song: _song(s), id: s)],
          index: state.sequence.isEmpty ? null : state.currentIndex,
        ),
      );

  /// Songs that failed to play (broken or deleted files).
  Stream<Song> get failedSongStream => _player.errorStream
      .map((error) => error.index)
      .where((index) => index != null && index < _player.sequence.length)
      .map((index) => _song(_player.sequence[index!]));

  /// The Android audio session the sound effects go on.
  Stream<int?> get androidAudioSessionIdStream =>
      _player.androidAudioSessionIdStream;

  Stream<PlayerState> get playerStateStream => _player.playerStateStream;
  Stream<Duration> get positionStream => _player.positionStream;

  /// A jump within the song (the seek bar, arrow keys, 0-9).
  Stream<void> get seekStream => _player.positionDiscontinuityStream.where(
    (change) => change.reason == PositionDiscontinuityReason.seek,
  );
  Stream<Duration?> get durationStream => _player.durationStream;

  Stream<bool> get shuffleStream async* {
    yield _shuffle;
    yield* _shuffleChanges.stream;
  }

  Stream<Duration> get fadeStream async* {
    yield _fade;
    yield* _fadeChanges.stream;
  }

  Stream<double> get volumeStream async* {
    yield _volume;
    yield* _volumeChanges.stream;
  }

  double get volume => _volume;

  /// [volume] as the fade in or out at the current spot has it.
  double get _fadedVolume =>
      _volume *
      evenFade(
        fadeVolume(_player.position, _player.duration, _fade),
        cubed: Platform.isWindows,
      );

  /// Sets OffBeat's own volume, 0 to 1, without touching the system's.
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
    _volumeChanges.add(_volume);
    // While a jump or crossfade runs, the fade sets the volume itself.
    if (_jumping || _tail != null) return;
    await _player.setVolume(
      _fadedVolume,
    );
  }

  Stream<PlayerRepeatMode> get repeatModeStream =>
      _player.loopModeStream.map(_toRepeatMode);

  /// The song that is playing (or paused) right now.
  Stream<Song?> get currentSongStream => _sequenceStateStream
      .map((state) {
        final source = state.currentSource;
        return source == null ? null : _song(source);
        // Songs equal by path; an edited song is a new object with the
        // same path, so compare objects.
      })
      .distinct(identical);

  /// The speed and pitch a song starts with (song_sound_provider.dart),
  /// given as it starts: waiting for them let a song begin in the last
  /// one's pitch.
  ({double speed, double pitch}) Function(String songPath)? soundFor;

  /// The song whose sound was set last, to tell a new song from a swap.
  String? _soundSong;

  /// Laptop: the queue entry whose sound mpv was given as it opened it,
  /// maybe before it is heard: the one before keeps its own to the end.
  int? _soundAhead;

  /// Whether the player moves on by itself a moment before a song ends when
  /// the next one has another sound (Android), as [_jump] does: set once the
  /// next song plays, its first moments would have the last one's sound.
  /// Not on the laptop: mpv is done with a song a second before it is heard
  /// to end, so moving on then would cut that second off.
  final bool _endsEarly;

  /// True while the player goes to a song whose sound is already set: the
  /// song before is still the current one, and mustn't get its own back.
  bool _soundSet = false;

  Timer? _songEnd;

  /// The song that is loaded right now (playing or paused).
  Song? get currentSong {
    final index = _player.currentIndex;
    final sequence = _player.sequence;
    return index != null && index < sequence.length
        ? _song(sequence[index])
        : null;
  }

  Duration get position => _player.position;
  Duration? get duration => _player.duration;
  bool get playing => _player.playing;
  bool get shuffleEnabled => _shuffle;
  PlayerRepeatMode get repeatMode => _toRepeatMode(_player.loopMode);

  /// Plays [songs] as the queue, starting at [index].
  ///
  /// With shuffle on, the song goes first and a new random order follows.
  /// With shuffle off and the same songs loaded, it only jumps to the song.
  Future<void> playQueue(List<Song> songs, int index) async {
    if (songs.isEmpty || index < 0 || index >= songs.length) return;

    await _jump(() async {
      if (!_shuffle && _sameSongs(songs, this.songs)) {
        if (index == _player.currentIndex) return _seekInSong(Duration.zero);
        await _player.seek(Duration.zero, index: index);
      } else {
        await loadQueue(songs, index);
      }
    }, to: songs[index]);
    await play();
  }

  /// Plays all [songs] from the first one, with shuffle off.
  Future<void> playAll(List<Song> songs) async {
    if (songs.isEmpty) return;
    _setShuffleFlag(false);
    await _jump(() => loadQueue(songs, 0), to: songs.first);
    await play();
  }

  /// Plays all [songs] in a new random order, with shuffle on.
  Future<void> shuffleAll(List<Song> songs) async {
    if (songs.isEmpty) return;
    _setShuffleFlag(true);
    final first = Random().nextInt(songs.length);
    await _jump(() => loadQueue(songs, first), to: songs[first]);
    await play();
  }

  /// Loads [songs] as the queue at [index] and [position] without playing,
  /// e.g. to continue where the user left off. With shuffle on, the song at
  /// [index] comes first and the others are shuffled after it.
  Future<void> loadQueue(
    List<Song> songs,
    int index, {
    Duration position = Duration.zero,
  }) async {
    if (songs.isEmpty || index < 0 || index >= songs.length) return;
    // Not into a swap that is still at work on the old queue. Only waited
    // for, not queued: loading a broken file can take forever.
    await _swaps.timeout(const Duration(seconds: 3), onTimeout: () {});
    _queueOver = false;
    // A new listen: what was heard before doesn't hold songs back from
    // the shuffle (a playlist played again would come out in that order).
    _played = const [];
    if (_shuffle) {
      _unshuffled = songs;
      final current = songs[index];
      songs = shuffledFrom(songs, index, null, _played);
      index = songs.indexOf(current);
    }
    await _load(songs, index, position);
  }

  /// Whether another queue is being loaded: the player tells it as if the
  /// song before had ended.
  bool _loading = false;
  int _loads = 0;

  Future<void> _load(List<Song> songs, int index, Duration position) async {
    final load = ++_loads;
    void loaded() {
      if (load == _loads) _loading = false;
    }

    _loading = true;
    // A broken file can take forever to load, while the songs after it play.
    final limit = Timer(const Duration(seconds: 3), loaded);
    try {
      await _player.setAudioSources(
        [for (final song in songs) _source(song)],
        initialIndex: index,
        initialPosition: position,
      );
    } finally {
      limit.cancel();
      loaded();
    }
  }

  /// The queue as it is now, for [restoreQueue] to put back; null when
  /// nothing is queued.
  QueueSnapshot? snapshotQueue() {
    final index = _player.currentIndex;
    if (index == null || _player.sequence.isEmpty) return null;
    return (
      songs: songs,
      index: index,
      position: _player.position,
      unshuffled: _unshuffled,
      played: _played,
    );
  }

  /// Puts back a queue from [snapshotQueue], paused, in the same order
  /// (not shuffled again).
  Future<void> restoreQueue(QueueSnapshot saved) async {
    await pause();
    _unshuffled = saved.unshuffled;
    await _load(saved.songs, saved.index, saved.position);
    _played = saved.played;
  }

  /// Puts [songs] right after the current song.
  Future<void> playNext(List<Song> songs) async {
    final index = _player.currentIndex;
    if (index == null) return playQueue(songs, 0);
    await _inTurn(
      () => _insert((_player.currentIndex ?? index) + 1, [
        for (final song in songs) _source(song),
      ]),
    );
  }

  /// Puts [songs] at the end of the queue.
  Future<void> addToQueue(List<Song> songs) async {
    if (_player.currentIndex == null) return playQueue(songs, 0);
    await _inTurn(
      () => _player.addAudioSources([for (final song in songs) _source(song)]),
    );
  }

  /// Puts [song], which took a while to fetch, at the end of the queue, or
  /// with [next] after the current song. When the queue ran out while
  /// waiting for it, the music goes on with it.
  Future<void> addAndGoOn(Song song, {bool next = false}) async {
    final index = _player.currentIndex;
    if (index == null) return playQueue([song], 0);
    final at = next ? index + 1 : _player.sequence.length;
    await (next ? playNext([song]) : addToQueue([song]));
    if (!_queueOver) return;
    await skipToQueueItem(at);
    await play();
  }

  Future<void> removeFromQueue(int index) =>
      _inTurn(() => _player.removeAudioSourceAt(index));

  /// Puts [song] back into the queue at [index], e.g. to undo a removal.
  Future<void> insertIntoQueue(int index, Song song) =>
      _inTurn(() => _insert(index, [_source(song)]));

  Future<void> moveInQueue(int from, int to) =>
      _inTurn(() => _player.moveAudioSource(from, to));

  /// Takes the songs at [paths] out of the queue, e.g. after their files
  /// were deleted.
  Future<void> removeSongs(Set<String> paths) => _inTurn(() async {
    final queued = songs;
    for (var i = queued.length - 1; i >= 0; i--) {
      if (paths.contains(queued[i].path)) await _player.removeAudioSourceAt(i);
    }
  });

  /// Takes every song that matches [test] out of the queue, except the one
  /// playing, e.g. songs that were just hidden.
  Future<void> removeUpcomingWhere(bool Function(Song song) test) async {
    _unshuffled = [
      for (final song in _unshuffled)
        if (!test(song)) song,
    ];
    await _inTurn(() async {
      final queued = songs;
      for (var i = queued.length - 1; i >= 0; i--) {
        if (i != _player.currentIndex && test(queued[i])) {
          await _player.removeAudioSourceAt(i);
        }
      }
    });
  }

  /// Runs [edit], which rewrites [path]'s file and gives the song as it is
  /// now, with the player's hold on that file let go. Windows can't replace
  /// or rename a file another program has open, so saving the loaded song
  /// failed there. The player then opens the new file at the same moment,
  /// and plays on if it was playing: a short gap instead of a failed save.
  Future<Song> withFileReleased(
    String path,
    Future<Song> Function() edit,
  ) async {
    final index = _player.currentIndex;
    final sequence = _player.sequence;
    if (!Platform.isWindows ||
        index == null ||
        index >= sequence.length ||
        (sequence[index].tag as Song).path != path) {
      return edit();
    }
    // Karaoke or natural vocals: the player has another file open, so it
    // plays on without a break while the song's file is rewritten.
    final source = sequence[index];
    if (source is UriAudioSource && source.uri.toFilePath() != path) {
      return edit();
    }
    final playing = _player.playing;
    final position = _player.position;
    // What is heard: the song's file, or karaoke added to it as a track.
    final heard = _fileAt(index) ?? path;
    final track = heard == path ? null : heard;
    final quiet = playing && !_jumping && _tail == null;
    if (quiet) _jumping = true;
    // A second player plays on meanwhile; failing that, faded out and in
    // again, as a cut gave a thud.
    final bridge = quiet
        ? await _startBridge(heard, copy: track == null)
        : null;
    if (quiet && bridge == null) await _rampVolume(_player.volume, 0);
    await _player.stop();
    var renamed = false;
    try {
      final song = await edit();
      if (song.path != path) {
        // Renamed: the entry gets the file's new name before it reopens.
        renamed = true;
        await _player.removeAudioSourceAt(index);
        await _insert(index, [_source(song)]);
      }
      return song;
    } finally {
      // Back to the edited song and where it was before playing on: taking
      // the old entry out moved the player to the next song, which would
      // otherwise start playing (at this song's position).
      if (renamed) await _player.seek(position, index: index);
      // The reopened file has lost its added karaoke track.
      _trackOf = null;
      _trackFile = null;
      _trackIds.clear();
      try {
        if (bridge != null) {
          await _endBridge(bridge, index, renamed ? null : track);
        } else if (playing) {
          unawaited(_player.play());
          if (quiet) {
            await _player.positionStream
                .firstWhere((at) => at > position)
                .timeout(const Duration(seconds: 2), onTimeout: () => position);
            await _rampVolume(
              0,
              _fadedVolume,
            );
          }
        } else {
          await _player.load();
        }
      } finally {
        if (quiet) _jumping = false;
        if (bridge != null) await _dropBridge(bridge);
      }
      // Renamed with karaoke on: the entry plays its karaoke file again.
      if (renamed && track != null) unawaited(_swapPlayedFiles());
    }
  }

  /// The second player sounding while [_player] reopens a song, and when
  /// that is over: Next or a seek waits for it, as [_player] is about to be
  /// sent back to the song's spot.
  AudioPlayer? _bridge;
  Completer<void>? _bridgeOver;

  /// Next or a seek waits for the bridge: it ends without lining up first.
  bool _bridgeHurried = false;

  Future<void> _afterBridge() async {
    final over = _bridgeOver;
    if (over == null) return;
    _bridgeHurried = true;
    await over.future;
  }

  /// Puts [song] in place of the queued copies of [oldPath], after its tags
  /// or file name were edited. The current song reloads where it was.
  Future<void> replaceSong(String oldPath, Song song) async {
    _unshuffled = withReplaced(_unshuffled, oldPath, song);
    final sequence = _player.sequence;
    if (!sequence.any((s) => _song(s).path == oldPath)) return;
    // Nothing is reloaded, so playback goes on without a gap: the entries
    // show the new tags, and a renamed file is swapped in by _swapRenamed
    // when it isn't playing. Tags are written to a new file renamed over
    // the old one, so the playing one stays readable.
    for (final source in sequence) {
      if (_song(source).path == oldPath) {
        _edits[source] = song;
        // On Windows the open file was let go and opened anew (see
        // [withFileReleased]); the rest of the queue isn't open yet.
        if (!Platform.isWindows) _rewritten[source] = true;
      }
    }
    await _swapRenamed();
    _sequenceStates.add(_player.sequenceState);
    _broadcastQueue();
    final current = currentSong;
    if (current != null) mediaItem.add(_mediaItemFor(current));
  }

  /// Files played in place of songs' own, by song path: karaoke versions
  /// (see karaoke.dart). The queue entries keep their song.
  final _playedFiles = <String, String>{};

  /// Plays [file] for the song at [songPath] from now on, or its own file
  /// again when null. The current song moves over at the same moment.
  Future<void> setPlayedFile(String songPath, String? file) async {
    if (file == null) {
      if (_playedFiles.remove(songPath) == null) return;
    } else {
      if (_playedFiles[songPath] == file) return;
      _playedFiles[songPath] = file;
    }
    await _swapPlayedFiles();
  }

  /// Songs other than those at [songPaths] play their own file again
  /// (all of them, when empty).
  Future<void> keepPlayedFiles(Set<String> songPaths) async {
    final before = _playedFiles.length;
    _playedFiles.removeWhere((path, _) => !songPaths.contains(path));
    if (_playedFiles.length != before) await _swapPlayedFiles();
  }

  /// Whether the current song is being swapped for another file of it
  /// (karaoke): it stops and starts again at the same spot, which is not a
  /// new play (see play_count_provider.dart).
  bool get swappingFile => _swappingFile;
  bool _swappingFile = false;

  /// The current song kept its file as it was close to its end; the others
  /// are swapped once it isn't current.
  bool _swapLater = false;

  /// One change to the queue at a time: each counts on the places of the
  /// songs in it. Shuffling while a swap was at work lost songs, the one
  /// last played too.
  Future<void> _swaps = Future.value();

  /// Runs [change] once the changes before it are done. Never await this
  /// inside another [change]: it would wait for itself.
  Future<void> _inTurn(Future<void> Function() change) {
    final turn = _swaps.then((_) => change());
    _swaps = turn.catchError((Object _) {});
    return turn;
  }

  /// Gives queue entries the file they should play now. The current one is
  /// faded out, swapped and faded in again at the same spot.
  Future<void> _swapPlayedFiles() => _inTurn(_swapPlayedFilesNow);

  Future<void> _swapPlayedFilesNow() async {
    // The queue looks wrong all through a swap, the other entries' too.
    _swappingFile = true;
    try {
      await _swapEntries();
    } finally {
      // The player's news of the entries it passed comes a few ms late:
      // read as the current song, it changed the pitch back and forth.
      await Future<void>.delayed(_swapSettle);
      _swappingFile = false;
      if (_queueDirty) _broadcastQueue();
      // Unless the song really changed meanwhile (Next pressed).
      if (_songMayHaveChanged() && _swapLater) unawaited(_swapPlayedFiles());
      _swapped.add(++_swapCount);
    }
  }

  static const _swapSettle = Duration(milliseconds: 100);

  /// Says when a swap of the player's files is over: karaoke and natural
  /// vocals then look at the queue again. Counts the swaps.
  Stream<int> get swappedStream => _swapped.stream;
  final _swapped = StreamController<int>.broadcast();
  int _swapCount = 0;

  /// Natural vocals versions of songs (natural_vocals_cache.dart), by song
  /// path; a karaoke file comes first. Swapped in as karaoke's are.
  final _vocalFiles = <String, String>{};

  /// The pitch each natural vocals file was made with, by file: the player
  /// adds only what is still missing (see [_applyPitch]).
  final _bakedPitch = <String, double>{};

  /// Files still being made while they play, and whether they can be played
  /// from a position on.
  final _live = <String, bool Function(Duration position)>{};

  /// The kept file (natural_vocals_cache.dart) of a song made live, by the
  /// file it was made in: the same sound.
  final _sameSound = <String, String>{};

  /// How far a song being made must be ready past the position before it is
  /// played: as far as the player reads ahead, and some more.
  static final liveAhead = Platform.isAndroid
      ? const Duration(seconds: 18)
      : const Duration(seconds: 6);

  /// Fires when the song went to a spot its live file doesn't have yet; its
  /// own file plays now. Counts them.
  Stream<int> get leftLiveStream => _leftLive.stream;
  final _leftLive = StreamController<int>.broadcast();
  int _leftLiveCount = 0;

  /// The file played live is whole now; [kept] is the same sound, for the
  /// next time the song plays.
  Future<void> finishLive(String songPath, String file, {String? kept}) async {
    file = Uri.file(file).toFilePath();
    if (_live.remove(file) != null) await _readFarAhead();
    if (kept == null || _vocalFiles[songPath] != file) return;
    kept = Uri.file(kept).toFilePath();
    _sameSound[file] = kept;
    await setVocalFile(songPath, kept, semitones: _bakedPitch[file] ?? 0);
  }

  /// Whether the song at [songPath] plays a file that isn't whole.
  bool isLive(String songPath) => _live.containsKey(_vocalFiles[songPath]);

  /// Plays [file], made with its notes moved by [semitones], for the song at
  /// [songPath] from now on, or its own file again when null. While the file
  /// is still being made, [playable] says from where it can be played.
  Future<void> setVocalFile(
    String songPath,
    String? file, {
    double semitones = 0,
    bool Function(Duration position)? playable,
  }) async {
    if (file == null) {
      if (_vocalFiles.remove(songPath) == null) return;
    } else {
      // Written as the queue writes it (see [_fileAt]), to be found there.
      file = Uri.file(file).toFilePath();
      if (_vocalFiles[songPath] == file) return;
      _vocalFiles[songPath] = file;
      _bakedPitch[file] = semitones;
      if (playable != null) _live[file] = playable;
    }
    await _swapPlayedFiles();
  }

  /// Songs other than those at [songPaths] play without natural vocals
  /// again (all of them, when empty).
  Future<void> keepVocalFiles(Set<String> songPaths) async {
    final before = _vocalFiles.length;
    _vocalFiles.removeWhere((path, _) => !songPaths.contains(path));
    if (_vocalFiles.length != before) await _swapPlayedFiles();
  }

  /// The file natural vocals plays for the song at [songPath], if any.
  String? vocalFileOf(String songPath) => _vocalFiles[songPath];

  /// Laptop: the queue entry whose file has other files added as audio
  /// tracks, the one of them playing (null: its own), and mpv's id of
  /// each track by file. mpv forgets them when it opens another file.
  AudioSource? _trackOf;
  String? _trackFile;
  final _trackIds = <String, String>{};

  /// Removes every song after the current one.
  Future<void> clearUpcoming() => _inTurn(() async {
    final index = _player.currentIndex;
    final length = _player.sequence.length;
    if (index != null && index + 1 < length) {
      await _player.removeAudioSourceRange(index + 1, length);
    }
  });

  @override
  Future<void> play() async {
    _queueOver = false;
    // Play pressed (a media key, the notification) while a clip plays:
    // the clip makes way rather than both sounding.
    if (_clip != null) {
      _resumeAfterClip = false;
      unawaited(stopClip());
    }
    // just_audio's play() only completes when playback stops, so don't
    // await it.
    _player.play();
  }

  @override
  Future<void> pause() async {
    // A song still fading out stops with the rest.
    await _endTail();
    await _bridge?.pause();
    await _player.pause();
  }

  @override
  Future<void> stop() async {
    await _endTail();
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => _seekInSong(position);

  /// Seeks in the current song, first reloading it if its file was
  /// rewritten while it played (see [_rewritten]).
  Future<void> _seekInSong(Duration position) async {
    await _afterBridge();
    final live = _live[_fileAt(_player.currentIndex)];
    if (live != null && !live(position)) {
      // Not made there yet: the song's own file, until it is made anew.
      final song = currentSong;
      if (song != null) await setVocalFile(song.path, null);
      _leftLive.add(++_leftLiveCount);
    }
    final index = _player.currentIndex;
    final sequence = _player.sequence;
    if (index == null ||
        index >= sequence.length ||
        _rewritten[sequence[index]] != true) {
      await _player.seek(position);
    } else {
      // A fresh entry right after it, jump there, then drop the old one.
      await _insert(index + 1, [_source(_song(sequence[index]))]);
      await _player.seek(position, index: index + 1);
      await _player.removeAudioSourceAt(index);
    }
    // Back from the last seconds, which kept their file: time for the other.
    if (_swapLater) unawaited(_swapPlayedFiles());
  }

  /// Whether the playing song is a favorite, for the media panel's heart.
  bool _favorite = false;
  set favorite(bool value) {
    if (value == _favorite) return;
    _favorite = value;
    _broadcastState();
  }

  /// Runs when the media panel's heart is tapped.
  void Function()? onFavoriteTap;

  /// Runs after the media panel's close button stopped the music, to quit
  /// the app altogether.
  Future<void> Function()? onClose;

  /// The media panel's heart and close buttons.
  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    switch (name) {
      case 'favorite':
        onFavoriteTap?.call();
      case 'stop':
        // Idle takes the media panel away.
        await stop();
        await onClose?.call();
    }
  }

  /// Runs once the sleep timer's "after this song" has paused the music;
  /// null when that isn't set.
  void Function()? _onSongEnd;
  StreamSubscription<Duration>? _songEndPosition;
  StreamSubscription<PositionDiscontinuity>? _songEndAdvance;

  /// Pauses when the playing song ends (whichever song plays by then), and
  /// moves to the start of the next one, so Play goes on from there. Then
  /// calls [onStopped]. For the sleep timer's "after this song".
  void stopAtSongEnd(void Function() onStopped) {
    cancelStopAtSongEnd();
    _onSongEnd = onStopped;
    // A moment before the end, so not a beat of the next song plays.
    _songEndPosition = _player
        .createPositionStream(
          minPeriod: const Duration(milliseconds: 50),
          maxPeriod: const Duration(milliseconds: 100),
        )
        .listen((position) {
          final duration = _player.duration;
          if (_player.playing &&
              !_jumping &&
              !_loading &&
              duration != null &&
              duration - position <= const Duration(milliseconds: 250)) {
            _stopAtSongEnd(movedOn: false);
          }
        });
    // In case the player got to the next song first. Not when another song
    // was chosen, or the playing one moved over to another file: the timer
    // is for whichever song plays then.
    _songEndAdvance = _player.positionDiscontinuityStream.listen((change) {
      if (change.reason == PositionDiscontinuityReason.autoAdvance &&
          _player.playing &&
          !_loading &&
          !_swappingFile &&
          // Next and Previous are told this way too when their news is late.
          wasNearEnd(change.previousEvent, _player.speed)) {
        _stopAtSongEnd(movedOn: true);
      }
    });
  }

  void cancelStopAtSongEnd() {
    _songEndPosition?.cancel();
    _songEndAdvance?.cancel();
    _songEndPosition = null;
    _songEndAdvance = null;
    _onSongEnd = null;
  }

  Future<void> _stopAtSongEnd({required bool movedOn}) async {
    final onStopped = _onSongEnd;
    if (onStopped == null) return;
    cancelStopAtSongEnd();
    await pause();
    if (movedOn && _player.loopMode != LoopMode.one) {
      // Already on the next song: from its start.
      await _player.seek(Duration.zero);
    } else if (_player.hasNext || _player.loopMode == LoopMode.one) {
      await skipToNext();
    } else {
      // The last song: Play starts it over.
      await _player.seek(Duration.zero);
    }
    onStopped();
  }

  /// Goes to the next song. On the last song (with repeat off) nothing
  /// happens; with repeat all, it wraps around to the first song.
  @override
  Future<void> skipToNext() async {
    // The player keeps Next on the same song with repeat one; here it moves
    // on, and the new song is the one that repeats.
    if (_player.loopMode == LoopMode.one) {
      final next = songInPlayOrder(
        _player.effectiveIndices,
        _player.currentIndex,
        1,
      );
      if (next != null) {
        await _jump(
          () => _player.seek(Duration.zero, index: next),
          to: _songAt(next),
        );
      }
      return;
    }
    if (_player.hasNext) {
      await _jump(_player.seekToNext, to: _songAt(_player.nextIndex));
    }
  }

  /// Like most music players: after the first 3 seconds, Previous goes back
  /// to the start of the song; otherwise it goes to the previous song.
  @override
  Future<void> skipToPrevious() async {
    final repeatOne = _player.loopMode == LoopMode.one;
    final previous = repeatOne
        ? songInPlayOrder(_player.effectiveIndices, _player.currentIndex, -1)
        : _player.previousIndex;
    if (restartsOnPrevious(_player.position) || previous == null) {
      await _jump(() => _seekInSong(Duration.zero));
    } else if (repeatOne) {
      await _jump(
        () => _player.seek(Duration.zero, index: previous),
        to: _songAt(previous),
      );
    } else {
      await _jump(_player.seekToPrevious, to: _songAt(previous));
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= _player.sequence.length) return;
    await _jump(
      () => _player.seek(Duration.zero, index: index),
      to: _songAt(index),
    );
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) =>
      setShuffle(shuffleMode != AudioServiceShuffleMode.none);

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) =>
      setPlayerRepeatMode(switch (repeatMode) {
        AudioServiceRepeatMode.none => PlayerRepeatMode.off,
        AudioServiceRepeatMode.one => PlayerRepeatMode.one,
        AudioServiceRepeatMode.all ||
        AudioServiceRepeatMode.group => PlayerRepeatMode.all,
      });

  /// Shuffles the songs around the current one, or puts the queue back in
  /// the order it had before shuffling.
  Future<void> setShuffle(bool enabled) async {
    if (enabled == _shuffle) return;
    _setShuffleFlag(enabled);
    await _inTurn(() async {
      final queued = songs;
      final index = _player.currentIndex;
      if (index == null) return;
      if (enabled) {
        _unshuffled = queued;
        await _rearrange(shuffledFrom(queued, index, null, _played));
      } else {
        await _rearrange(unshuffled(_unshuffled, queued));
      }
    });
  }

  Future<void> toggleShuffle() => setShuffle(!_shuffle);

  /// 1 = normal speed. Also called by the system's media controls.
  @override
  Future<void> setSpeed(double speed) => _player.setSpeed(speed);

  Stream<double> get speedStream => _player.speedStream;

  /// The speed now, 1 = normal.
  double get speed => _player.speed;

  /// Higher or lower by [semitones], without changing the speed.
  Future<void> setPitch(double semitones) {
    _pitch = semitones;
    _pitchChanges.add(semitones);
    return _applyPitch();
  }

  /// The pitch asked for, in semitones. A natural vocals file has some or
  /// all of it already; the player adds the rest.
  double _pitch = 0;
  final _pitchChanges = StreamController<double>.broadcast();

  /// The pitch now, in semitones.
  double get pitch => _pitch;

  /// The pitch in semitones.
  Stream<double> get pitchStream async* {
    yield _pitch;
    yield* _pitchChanges.stream;
  }

  /// The voice's colour, in semitones: up thinner, down heavier. Heard once
  /// natural vocals has made the song's file (natural_vocals_provider.dart).
  Future<void> setFormant(double semitones) async {
    _formant = semitones;
    _formantChanges.add(semitones);
  }

  double _formant = 0;
  final _formantChanges = StreamController<double>.broadcast();

  double get formant => _formant;

  Stream<double> get formantStream async* {
    yield _formant;
    yield* _formantChanges.stream;
  }

  /// Sets how long songs fade in and out; [Duration.zero] switches it off.
  void setFade(Duration fade) {
    _fade = fade;
    _fadeChanges.add(fade);
    _fadeSubscription?.cancel();
    _fadeSubscription = null;
    if (fade == Duration.zero) {
      _player.setVolume(_volume);
      return;
    }
    _fadeSubscription = _player
        .createPositionStream(
          minPeriod: const Duration(milliseconds: 50),
          maxPeriod: const Duration(milliseconds: 100),
        )
        .listen((position) {
          if (_jumping || _handingOver) return;
          final duration = _player.duration;
          if (startsCrossfade(position, duration, _fade) &&
              _tail == null &&
              // The sleep timer stops at this song's end: no next song
              // fading in, this one just fades out.
              _onSongEnd == null &&
              _player.playing &&
              _player.hasNext &&
              _player.loopMode != LoopMode.one) {
            _crossfade();
            return;
          }
          // Mid-song the volume stays put; only tell the player changes.
          final volume = _fadedVolume;
          if (volume != _player.volume) _player.setVolume(volume);
        });
  }

  /// The song that is ending, still playing and fading out while the next
  /// one fades in on [_player].
  AudioPlayer? _tail;

  /// True while [_crossfade] hands the ending song over: the two players'
  /// volumes are set there, not by the fade.
  bool _handingOver = false;

  /// A part of a song playing on its own, as behind Replay, while the
  /// queue waits paused; [stopClip] lets the queue go on if it was playing.
  AudioPlayer? _clip;
  bool _resumeAfterClip = false;

  /// Plays [song] from a little before its middle (often near the chorus),
  /// fading in, on its own player: the queue, its place and its play count
  /// stay as they were.
  Future<void> playClip(Song song) async {
    await stopClip();
    final clip = _clip = AudioPlayer(handleAudioSessionActivation: false);
    _resumeAfterClip = _player.playing;
    if (_player.playing) await pause();
    try {
      final length = await clip.setFilePath(song.path) ?? song.duration;
      if (length != null) await clip.seek(length * 0.4);
      await clip.setVolume(0);
      if (_clip != clip) return;
      clip.play();
      for (var step = 1; step <= 10; step++) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
        if (_clip != clip) return;
        await clip.setVolume(_volume * step / 10);
      }
    } catch (_) {
      // The file went away or won't play: Replay goes on without music.
      if (_clip == clip) _clip = null;
      await clip.dispose();
    }
  }

  /// Fades the clip out and lets the queue go on if it was playing.
  Future<void> stopClip() async {
    final clip = _clip;
    if (clip == null) return;
    _clip = null;
    try {
      final volume = clip.volume;
      await _ramp(clip, volume, 0);
    } catch (_) {}
    await clip.dispose();
    if (_resumeAfterClip) {
      _resumeAfterClip = false;
      await play();
    }
  }

  Future<void> setPlayerRepeatMode(PlayerRepeatMode mode) =>
      _player.setLoopMode(_toLoopMode(mode));

  Future<void> cycleRepeatMode() =>
      setPlayerRepeatMode(_toRepeatMode(_player.loopMode).next);

  Future<void> dispose() async {
    _songEnd?.cancel();
    await _shuffleChanges.close();
    await _fadeSubscription?.cancel();
    await _endTail();
    await _clip?.dispose();
    await _fadeChanges.close();
    await _volumeChanges.close();
    await _player.dispose();
  }

  /// Runs [jump] (to another song, or back to the start) after a quick
  /// fade out, so the music doesn't cut off. The next song then fades in
  /// with its position. [to] is the song it goes to, if another: a sound of
  /// its own is set first, in a short silence. Set once the song had begun,
  /// it came up to a second late on the laptop while the app was busy
  /// showing the song.
  Future<void> _jump(Future<void> Function() jump, {Song? to}) async {
    await _afterBridge();
    final sound = _newSound(to);
    if (to != null && sound != null) {
      final go = jump;
      jump = () => _goInSound(to, sound, go);
    }
    if (!_player.playing) return jump();
    if (_fade == Duration.zero) return sound == null ? jump() : _quietly(jump);
    _jumping = true;
    try {
      final volume = _player.volume;
      for (var step = 4; step >= 0; step--) {
        await _player.setVolume(volume * step / 5);
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
      await jump();
    } finally {
      _jumping = false;
    }
  }

  void _setShuffleFlag(bool enabled) {
    if (enabled == _shuffle) return;
    _shuffle = enabled;
    _shuffleChanges.add(enabled);
    _broadcastState();
  }

  /// Changes the queue to [order] without interrupting the current song:
  /// the songs around it are removed and put back in the new order.
  /// Puts [sources] into the queue at [index]. On Windows the player's own
  /// insert leaves them at the end while it reports them in place (a bug in
  /// just_audio_media_kit 2.1.0), so what showed and what played parted
  /// ways, e.g. after shuffling: they are added at the end and moved.
  Future<void> _insert(int index, List<AudioSource> sources) async {
    final length = _player.sequence.length;
    if (!Platform.isWindows || index >= length) {
      return _player.insertAudioSources(index, sources);
    }
    await _player.addAudioSources(sources);
    for (var i = 0; i < sources.length; i++) {
      await _player.moveAudioSource(length + i, index + i);
    }
  }

  Future<void> _rearrange(List<Song> order) async {
    final index = _player.currentIndex!;
    final position = _player.position;
    final length = _player.sequence.length;
    final at = order.indexOf(songs[index]);
    if (index + 1 < length) {
      await _player.removeAudioSourceRange(index + 1, length);
    }
    if (index > 0) await _player.removeAudioSourceRange(0, index);
    if (at > 0) {
      await _insert(0, [
        for (final song in order.sublist(0, at)) _source(song),
      ]);
    }
    if (at + 1 < order.length) {
      await _player.addAudioSources([
        for (final song in order.sublist(at + 1)) _source(song),
      ]);
    }
    // Moving the songs around it can leave the player reporting 0:00 for
    // a paused song (it still plays on from where it was), and that 0:00
    // was then saved as where to continue. Put the position back.
    if (_player.position < position - const Duration(seconds: 1)) {
      await _player.seek(position);
    }
  }

  void _broadcastState() {
    final index = _player.currentIndex;
    final playing = _player.playing;

    final song = currentSong;
    if (song != null && mediaItem.value?.id != song.path) {
      mediaItem.add(_mediaItemFor(song));
    }

    playbackState.add(
      playbackState.value.copyWith(
        // Android 13+ puts the first custom button left of the others and
        // the second one right of them.
        controls: [
          MediaControl.custom(
            androidIcon: _favorite
                ? 'drawable/ic_media_favorite'
                : 'drawable/ic_media_favorite_border',
            label: _favorite ? 'Remove from favorites' : 'Add to favorites',
            name: 'favorite',
          ),
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.custom(
            androidIcon: 'drawable/ic_media_close',
            label: 'Stop',
            name: 'stop',
          ),
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [1, 2, 3],
        processingState: switch (_player.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: index,
        shuffleMode: _shuffle
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
        repeatMode: switch (_player.loopMode) {
          LoopMode.off => AudioServiceRepeatMode.none,
          LoopMode.one => AudioServiceRepeatMode.one,
          LoopMode.all => AudioServiceRepeatMode.all,
        },
      ),
    );
  }

  AudioSource _source(Song song) => AudioSource.file(_fileFor(song), tag: song);

  Song? _songAt(int? index) => index == null || index >= _player.sequence.length
      ? null
      : _song(_player.sequence[index]);

  Song _song(IndexedAudioSource source) => _edits[source] ?? source.tag as Song;
}

/// A queue saved by [OffBeatAudioHandler.snapshotQueue].
typedef QueueSnapshot = ({
  List<Song> songs,
  int index,
  Duration position,
  List<Song> unshuffled,
  List<String> played,
});
