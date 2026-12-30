part of '../audio_handler.dart';

/// Which file a queue entry plays (its own, karaoke or natural vocals), and
/// moving the playing song over to another one at the same spot.
extension _FileSwap on OffBeatAudioHandler {
  /// Gives queued entries of renamed songs their new file, except the one
  /// playing, which keeps its open file until the player moves on.
  Future<void> _swapRenamed() => _inTurn(() async {
    final sequence = _player.sequence;
    for (var i = 0; i < sequence.length; i++) {
      final edited = _edits[sequence[i]];
      if (edited == null ||
          i == _player.currentIndex ||
          edited.path == (sequence[i].tag as Song).path) {
        continue;
      }
      await _player.removeAudioSourceAt(i);
      await _insert(i, [_source(edited)]);
    }
  });

  Future<void> _swapEntries() async {
    _swapLater = false;
    final sequence = _player.sequence;
    final current = _player.currentIndex;
    final files = [
      for (final source in sequence)
        (source as UriAudioSource).uri.toFilePath(),
    ];
    final wanted = [for (final source in sequence) _fileFor(_song(source))];
    for (final i in entriesToSwap(files, wanted, current)) {
      await _player.removeAudioSourceAt(i);
      await _insert(i, [_source(_song(sequence[i]))]);
    }
    if (current == null ||
        current >= files.length ||
        _fileAt(current) == wanted[current]) {
      return;
    }
    if (_sameSound[_fileAt(current)] == wanted[current]) {
      // Nothing to hear: the kept file takes over once the song is over.
      _swapLater = true;
      return;
    }
    // Laptop: mpv may be at the next song already, with this one's last
    // second still to be heard.
    final left = _left;
    if (Platform.isWindows &&
        _player.playing &&
        left != null &&
        left < const Duration(milliseconds: 1500)) {
      _swapLater = true;
      return;
    }
    final source = sequence[current];
    // Laptop: the other file joins the playing one as an audio track and
    // takes over with no stop and reopen. Asked for now, as the bridge's
    // player can look like the queue's.
    final mpv = Platform.isWindows && _tail == null
        ? queuePlayer(_player.sequence.length, current)
        : null;
    Future<bool> switched() async =>
        mpv != null &&
        await _switchTrack(mpv, source, files[current], wanted[current]);
    final late =
        _player.loopMode != LoopMode.one &&
        nearSongEnd(_player.position, _player.duration);
    // Not while a jump or crossfade sets the volume.
    final fade = _player.playing && !_jumping && _tail == null;
    // While it is heard, a swap this late is only a cut before the end; the
    // next song has it, or this one after a jump back.
    if (!fade && await switched()) return;
    if (late) {
      _swapLater = true;
      return;
    }
    if (fade) _jumping = true;
    // The old file sounds on from a second player until the new one is
    // there; failing that, faded out and in again.
    final bridge = fade
        ? await _startBridge(_fileAt(current) ?? files[current], copy: false)
        : null;
    try {
      // Next came first: that song's turn, and this one's once it's over.
      final now = _player.sequence;
      if (_player.currentIndex != current ||
          current >= now.length ||
          now[current] != source) {
        await _player.setVolume(_volume);
        _swapLater = true;
        return;
      }
      if (fade && bridge == null) await _rampVolume(_player.volume, 0);
      if (fade && await switched()) {
        final volume =
            _fadedVolume;
        if (bridge == null) {
          await _rampVolume(0, volume);
        } else if (bridge.player.playing) {
          await _backFrom(bridge.player, volume);
        } else {
          // Paused meanwhile, both of them.
          await _player.setVolume(volume);
        }
        return;
      }
      final playing = _player.playing;
      final position = _player.position;
      // As in withFileReleased, which works on Windows; adding beside the
      // playing entry and jumping there loses track in just_audio_media_kit.
      await _player.stop();
      await _player.removeAudioSourceAt(current);
      await _insert(current, [_source(_song(sequence[current]))]);
      // Placed first, while stopped (just_audio keeps it for loading): the
      // insert moved the player's index on, and playing before the seek
      // gave a moment of the next song.
      await _player.seek(position, index: current);
      await _applyPitch();
      if (bridge != null) {
        await _endBridge(bridge, current, null);
      } else if (playing) {
        unawaited(_player.play());
        if (fade) {
          // Fading in before the new file sounds would only cut it in.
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
      if (fade) _jumping = false;
      // The swap failed before the sound could go back.
      if (bridge != null) await _dropBridge(bridge);
    }
  }

  /// Moves the volume from [from] to [to] in five steps, about 0.25 s.
  Future<void> _rampVolume(double from, double to) async {
    for (var step = 1; step <= 5; step++) {
      if (step > 1) await Future<void>.delayed(_swapFadeStep);
      await _player.setVolume(from + (to - from) * step / 5);
    }
  }

  /// Laptop: mpv reads files far ahead again, as it does on its own, once
  /// none is still being made ([_switchTrack] stops it: it would take in
  /// the empty part).
  Future<void> _readFarAhead([NativePlayer? mpv]) async {
    final index = _player.currentIndex;
    if (!Platform.isWindows || _live.isNotEmpty || index == null) return;
    mpv ??= queuePlayer(_player.sequence.length, index);
    await mpv?.setProperty('cache', 'yes');
  }

  String _fileFor(Song song) =>
      _playedFiles[song.path] ?? _vocalFiles[song.path] ?? song.path;

  /// The file the queue entry [index] plays now: on the laptop maybe a file
  /// added to it as an audio track (see [_switchTrack]).
  String? _fileAt(int? index) {
    final sequence = _player.sequence;
    if (index == null || index >= sequence.length) return null;
    if (_trackFile case final track?
        when index == _player.currentIndex && sequence[index] == _trackOf) {
      return track;
    }
    return (sequence[index] as UriAudioSource).uri.toFilePath();
  }

  /// Plays [wanted] in place of [own], the file of the current entry
  /// [source], by switching mpv's audio track: the two are the same song
  /// at the same length, so it carries on at the same spot, after a silence
  /// of some 30 ms. False when the queue's player [mpv] won't take the file.
  Future<bool> _switchTrack(
    NativePlayer mpv,
    AudioSource source,
    String own,
    String wanted,
  ) async {
    try {
      if (_trackOf != source) {
        _trackOf = source;
        _trackFile = null;
        _trackIds
          ..clear()
          ..[own] = await mpv.getProperty('aid');
      }
      if (_live.containsKey(wanted)) await mpv.setProperty('cache', 'no');
      final before = _trackFile;
      if (_trackIds[wanted] case final id?) {
        await mpv.setProperty('aid', id);
      } else {
        await mpv.command(['audio-add', wanted, 'select']);
        _trackIds[wanted] = await mpv.getProperty('aid');
      }
      _trackFile = wanted == own ? null : wanted;
      await _applyPitch();
      // One made live isn't played again: let go of its file.
      if (before != null &&
          before != wanted &&
          (_live.remove(before) != null || _sameSound.containsKey(before))) {
        final id = _trackIds.remove(before);
        if (id != null) await mpv.command(['audio-remove', id]);
      }
      await _readFarAhead(mpv);
      return true;
    } catch (error) {
      writeLog('Track switch failed: $error');
      _trackOf = null;
      _trackFile = null;
      _trackIds.clear();
      return false;
    }
  }
}
