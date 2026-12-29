import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/utils/problem_log.dart';
import '../models/song.dart';
import '../services/downloader.dart';
import '../services/library_scanner.dart';
import '../services/tag_writer.dart';
import 'database_provider.dart';
import 'download_provider.dart';
import 'player_provider.dart';

final onlineFolderProvider = FutureProvider<String>(
  (ref) async =>
      p.join((await getApplicationCacheDirectory()).path, Song.onlineFolder),
);

/// Settings › Library › Get songs ahead on mobile data: whether the first
/// results are fetched before Play there too. Off, as most aren't played.
final aheadOnMobileDataProvider =
    AsyncNotifierProvider<AheadOnMobileData, bool>(AheadOnMobileData.new);

class AheadOnMobileData extends AsyncNotifier<bool> {
  @override
  Future<bool> build() =>
      ref.read(settingsRepositoryProvider).getAheadOnMobileData();

  Future<void> set(bool enabled) async {
    state = AsyncData(enabled);
    await ref.read(settingsRepositoryProvider).setAheadOnMobileData(enabled);
  }
}

/// Whether the internet used now is mobile data.
final meteredProvider = Provider<Future<bool> Function()>(
  (_) => onMeteredInternet,
);

/// What the Download page shows of the songs it can play.
typedef OnlineState = ({
  /// The search result asked for with Play and still being fetched.
  String? wanted,

  /// How far each song being fetched is, by address: 0..1, and 0 while
  /// yt-dlp still looks it up.
  Map<String, double> progress,

  /// Results that play at once.
  Set<String> ready,
});

/// Plays a search result of the Download page without adding it to the
/// library. The whole song is fetched first and then played as a file:
/// looking it up takes most of the time, and a file can be jumped about in
/// and plays on without internet. As that takes some ten seconds, the first
/// results are fetched ahead ([OnlinePlay.prepare]).
final onlinePlayProvider = NotifierProvider<OnlinePlay, OnlineState>(
  OnlinePlay.new,
);

/// One song on its way.
class _Fetch {
  Process? process;
  bool stopped = false;

  /// Opens when it may start (see [OnlinePlay._turn]), or was stopped.
  final turn = Completer<void>();

  /// Counted among those going.
  bool started = false;
  late final Future<Song?> song;

  void stop() {
    stopped = true;
    if (process case final process?) stopProcess(process);
    if (!turn.isCompleted) turn.complete();
  }
}

class OnlinePlay extends Notifier<OnlineState> {
  /// How many results are fetched ahead, and how many songs at a time. More
  /// would be more requests at once, and YouTube turns away who asks too
  /// much.
  static const ahead = 2;

  /// Longer ones (a concert, a mix) are only fetched when asked for.
  static const longestAhead = Duration(minutes: 15);

  /// The fetched songs are kept up to this size, the last played longest.
  static const maxBytes = 1 << 30;

  final _fetches = <String, _Fetch>{};

  /// The addresses fetched ahead for the results on the page.
  var _prepared = const <String>{};

  /// Where each song fetched since the app opened came from, by its file.
  final _sources = <String, String>{};

  /// The address of [song] on YouTube, to download it; null for others.
  String? sourceOf(Song song) => urlOf(song.path);

  /// The same, by the song's file.
  String? urlOf(String path) => _sources[path];

  /// How many places in the queue wait for each address.
  final _held = <String, int>{};

  /// The fetches that have started, and those waiting for their turn.
  var _going = 0;
  final _waiting = <String, _Fetch>{};

  Future<void> _playStarted = Future.value();

  /// Done once a song asked for with Play has started, or was given up.
  Future<void> get playStarted async {
    while (ref.mounted && state.wanted != null) {
      await _playStarted;
    }
  }

  /// Counts the presses of Play: only the last one gets to play.
  var _request = 0;

  /// Counts the searches: only the last one's results are fetched ahead.
  var _search = 0;
  bool _tidied = false;

  @override
  OnlineState build() {
    ref.onDispose(() {
      for (final fetch in _fetches.values) {
        fetch.stop();
      }
    });
    return (wanted: null, progress: const {}, ready: const {});
  }

  void _set({
    String? Function()? wanted,
    Map<String, double>? progress,
    Set<String>? ready,
  }) => state = (
    wanted: wanted == null ? state.wanted : wanted(),
    progress: progress ?? state.progress,
    ready: ready ?? state.ready,
  );

  /// Fetches the first of [videos], the results now on the page, so Play
  /// starts them at once or sooner. Gives up on those of the search before,
  /// except one waiting to be played.
  Future<void> prepare(List<VideoResult> videos) async {
    final search = ++_search;
    final first = {
      for (final video
          in videos
              .where((v) => (v.duration ?? Duration.zero) <= longestAhead)
              .take(ahead))
        video.url,
    };
    final before = _prepared;
    _prepared = first;
    before.difference(first).forEach(_stopUnneeded);
    final root = await ref.read(onlineFolderProvider.future);
    if (!ref.mounted || search != _search) return;
    _set(
      ready: {
        for (final video in videos)
          if (_audioIn(_folderOf(root, video.url)) != null) video.url,
      },
    );
    if (await ref.read(meteredProvider)() &&
        !await ref.read(aheadOnMobileDataProvider.future)) {
      return;
    }
    if (!ref.mounted || search != _search) return;
    for (final url in first.difference(state.ready)) {
      // Nobody asked for it yet, so a failure is only told on Play, which
      // tries again.
      _start(url).song.ignore();
    }
  }

  /// Plays [video] once it is fetched; at once when it is there already.
  /// Takes the place of one still being waited for. Throws when it fails.
  Future<void> play(VideoResult video) async {
    stop();
    final request = _request;
    bool current() => ref.mounted && request == _request;
    final started = Completer<void>();
    _playStarted = started.future;
    _set(wanted: () => video.url);
    try {
      final fetch = _start(video.url);
      // Somebody waits for it now: ahead of all others.
      _turn(video.url, fetch);
      final song = await fetch.song;
      if (song == null || !current()) return;
      ref.read(playingFromProvider.notifier).set(siteOf(video.url));
      await ref.read(audioHandlerProvider).playQueue([song], 0);
    } catch (error) {
      // Stopped, or another one asked for: nothing went wrong.
      if (!current()) return;
      await logProblem('Playing ${video.url}', error);
      rethrow;
    } finally {
      if (current()) _set(wanted: () => null);
      started.complete();
    }
  }

  /// No longer waits for the song asked for. One fetched ahead anyway goes
  /// on, quietly.
  void stop() {
    _request++;
    final wanted = state.wanted;
    if (wanted == null) return;
    _set(wanted: () => null);
    _stopUnneeded(wanted);
  }

  /// The song at [url] for a place in the queue: fetched even when the page
  /// moves on, until [release]. Null when given up.
  Future<Song?> hold(String url) {
    _held[url] = (_held[url] ?? 0) + 1;
    return _start(url).song;
  }

  /// One place in the queue no longer waits for [url].
  void release(String url) {
    final left = (_held[url] ?? 1) - 1;
    if (left > 0) {
      _held[url] = left;
      return;
    }
    _held.remove(url);
    _stopUnneeded(url);
  }

  /// Stops fetching [url] unless Play, the queue or the page wants it.
  void _stopUnneeded(String url) {
    if (url == state.wanted ||
        _held.containsKey(url) ||
        _prepared.contains(url)) {
      return;
    }
    _fetches[url]?.stop();
  }

  /// Lets [fetch] start now.
  void _turn(String url, _Fetch fetch) {
    if (_waiting[url] == fetch) _waiting.remove(url);
    if (fetch.turn.isCompleted) return;
    fetch.started = true;
    _going++;
    fetch.turn.complete();
  }

  /// Lets waiting fetches start while fewer than [ahead] are going: the
  /// queue's first, in order, then those only fetched ahead.
  void _nextTurn() {
    while (_going < ahead && _waiting.isNotEmpty) {
      final url =
          _waiting.keys.where(_held.containsKey).firstOrNull ??
          _waiting.keys.first;
      _turn(url, _waiting[url]!);
    }
  }

  /// The fetch of [url] that is going on, or a new one.
  _Fetch _start(String url) {
    final going = _fetches[url];
    if (going != null && !going.stopped) return going;
    final fetch = _Fetch();
    _fetches[url] = fetch;
    fetch.song = _run(url, fetch);
    return fetch;
  }

  Future<Song?> _run(String url, _Fetch fetch) async {
    bool live() => ref.mounted && !fetch.stopped;
    try {
      final song = await _fetch(url, fetch, live);
      if (song != null && live()) _set(ready: {...state.ready, url});
      return song;
    } catch (_) {
      if (!live()) return null;
      rethrow;
    } finally {
      if (fetch.started) {
        _going--;
        if (ref.mounted) _nextTurn();
      }
      // A newer fetch of the same song keeps its place.
      if (_fetches[url] == fetch) {
        _fetches.remove(url);
        if (ref.mounted) _set(progress: {...state.progress}..remove(url));
      }
    }
  }

  /// The song at [url], from its folder; null when no longer [live].
  Future<Song?> _fetch(String url, _Fetch fetch, bool Function() live) async {
    final root = await ref.read(onlineFolderProvider.future);
    if (!live()) return null;
    final folder = _folderOf(root, url);
    var file = _audioIn(folder);
    if (file == null) {
      if (!fetch.turn.isCompleted) {
        _waiting[url] = fetch;
        _nextTurn();
        await fetch.turn.future;
        if (_waiting[url] == fetch) _waiting.remove(url);
        if (!live()) return null;
      }
      _set(progress: {...state.progress, url: 0});
      final downloader = await ref.read(downloadProvider.notifier).tools();
      if (!live()) return null;
      await _tidy(root);
      // In a folder of its own until complete, so half a song never counts
      // as there.
      final part = await Directory(root).createTemp(_part);
      try {
        await downloader.download(
          url,
          part.path,
          progress: (done) {
            if (live()) _set(progress: {...state.progress, url: done});
          },
          started: (process) =>
              live() ? fetch.process = process : stopProcess(process),
        );
        if (!live()) return null;
        await part.rename(folder);
      } finally {
        if (await part.exists()) await part.delete(recursive: true);
      }
      file = _audioIn(folder);
      if (file != null) await _trim(root, keep: folder);
    } else {
      // Played again: among the last to go.
      try {
        await File(file).setLastModified(DateTime.now());
      } on FileSystemException {
        // Open in the player: then it was played last anyway.
      }
    }
    if (file == null) {
      throw const DownloadException('No audio was found at this link.');
    }
    _sources[file] = url;
    return _read(file, folder);
  }

  static const _part = 'part-';

  static String _folderOf(String root, String url) =>
      p.join(root, '${md5.convert(url.codeUnits)}');

  /// Makes the folder; the first time, takes out what a closed app left
  /// half fetched.
  Future<void> _tidy(String root) async {
    await Directory(root).create(recursive: true);
    if (_tidied) return;
    _tidied = true;
    for (final entry in Directory(root).listSync().whereType<Directory>()) {
      if (p.basename(entry.path).startsWith(_part)) await _delete(entry);
    }
  }

  /// Takes out the songs played longest ago while they are over [maxBytes]
  /// together, but none in the queue, nor [keep].
  Future<void> _trim(String root, {required String keep}) async {
    if (!ref.mounted) return;
    final queued = {
      keep,
      for (final song in ref.read(audioHandlerProvider).songs)
        p.dirname(song.path),
    };
    final songs = <({String folder, int size, DateTime at})>[];
    for (final dir in Directory(root).listSync().whereType<Directory>()) {
      final audio = _audioIn(dir.path);
      if (audio == null) continue;
      final stat = File(audio).statSync();
      songs.add((folder: dir.path, size: stat.size, at: stat.modified));
    }
    final gone = foldersToDrop(songs, queued, maxBytes);
    if (gone.isEmpty) return;
    for (final folder in gone) {
      await _delete(Directory(folder));
    }
    if (!ref.mounted) return;
    _set(
      ready: {
        for (final url in state.ready)
          if (!gone.contains(_folderOf(root, url))) url,
      },
    );
  }

  static Future<void> _delete(Directory dir) async {
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // Still open somewhere: next time.
    }
  }

  static String? _audioIn(String folder) {
    final dir = Directory(folder);
    if (!dir.existsSync()) return null;
    return dir
        .listSync()
        .whereType<File>()
        .map((file) => file.path)
        .where((path) => isAudioFile(p.basename(path)))
        .firstOrNull;
  }

  /// Static, so the isolate's closure doesn't carry this notifier along.
  static Future<Song> _read(String file, String folder) =>
      Isolate.run(() => LibraryScanner.readSong(file, coverDir: folder));
}

/// Which of [songs] go, the longest unplayed first, to bring them all to
/// [limit] bytes at most; never one of [keep].
List<String> foldersToDrop(
  List<({String folder, int size, DateTime at})> songs,
  Set<String> keep,
  int limit,
) {
  var total = songs.fold(0, (sum, song) => sum + song.size);
  final gone = <String>[];
  for (final song in [...songs]..sort((a, b) => a.at.compareTo(b.at))) {
    if (total <= limit) break;
    if (keep.contains(song.folder)) continue;
    gone.add(song.folder);
    total -= song.size;
  }
  return gone;
}
