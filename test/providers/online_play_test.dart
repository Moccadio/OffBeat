import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offbeat/models/song.dart';
import 'package:offbeat/providers/download_provider.dart';
import 'package:offbeat/providers/online_play_provider.dart';
import 'package:offbeat/providers/online_queue_provider.dart';
import 'package:offbeat/providers/player_provider.dart';
import 'package:offbeat/services/audio_handler.dart';
import 'package:offbeat/services/downloader.dart';
import 'package:path/path.dart' as p;

class _Player implements OffBeatAudioHandler {
  final played = <Song>[];

  @override
  List<Song> get songs => played;

  @override
  Future<void> playQueue(List<Song> songs, int index) async =>
      played.add(songs[index]);

  /// Put in the queue; those to play next marked with a ">".
  final queued = <String>[];

  @override
  Future<void> addAndGoOn(Song song, {bool next = false}) async =>
      queued.add('${next ? '>' : ''}${song.title}');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Saves a file per address once its gate opens.
class _Downloader extends Downloader {
  _Downloader() : super('');

  final asked = <String>[];
  final gates = <String, Completer<void>>{};

  @override
  Future<String> download(
    String url,
    String folder, {
    void Function(double progress)? progress,
    void Function(Process process)? started,
    void Function(String title, String? thumbnail)? found,
  }) async {
    asked.add(url);
    progress?.call(0.5);
    await gates[url]?.future;
    final file = File(p.join(folder, '$url.m4a'));
    await file.writeAsString('sound');
    return file.path;
  }
}

class _Downloads extends Downloads {
  _Downloads(this.downloader);

  final Downloader downloader;

  @override
  Future<Downloader> tools() async => downloader;
}

VideoResult _video(String url) =>
    (url: url, title: url, channel: '', duration: null, thumbnail: null);

void main() {
  late Directory temp;
  late _Player player;
  late _Downloader downloader;
  late ProviderContainer container;
  var metered = false;
  var aheadThere = false;

  setUp(() async {
    metered = aheadThere = false;
    temp = await Directory.systemTemp.createTemp('ob-online');
    player = _Player();
    downloader = _Downloader();
    container = ProviderContainer(
      overrides: [
        audioHandlerProvider.overrideWithValue(player),
        onlineFolderProvider.overrideWith(
          (ref) => p.join(temp.path, 'offbeat_online'),
        ),
        downloadProvider.overrideWith(() => _Downloads(downloader)),
        meteredProvider.overrideWithValue(() async => metered),
        aheadOnMobileDataProvider.overrideWithBuild((_, _) => aheadThere),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await temp.delete(recursive: true);
  });

  Future<void> play(String url) =>
      container.read(onlinePlayProvider.notifier).play(_video(url));

  Future<void> untilAsked(String url) async {
    while (!downloader.asked.contains(url)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  OnlineState state() => container.read(onlinePlayProvider);

  Future<void> prepare(List<String> urls) => container
      .read(onlinePlayProvider.notifier)
      .prepare([for (final url in urls) _video(url)]);

  Future<void> untilReady(Set<String> urls) async {
    while (!state().ready.containsAll(urls)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  List<String> folders() => [
    for (final entry in Directory(
      p.join(temp.path, 'offbeat_online'),
    ).listSync())
      p.basename(entry.path),
  ];

  test('a song is fetched once, then played from its file', () async {
    await play('one');
    await play('one');
    expect(downloader.asked, ['one']);
    expect([for (final s in player.played) s.title], ['one', 'one']);
    expect(player.played.first.isOnline, isTrue);
    expect(state().wanted, isNull);
    expect(state().ready, {'one'});
  });

  test('another song asked for meanwhile plays instead', () async {
    final gate = downloader.gates['slow'] = Completer<void>();
    final slow = play('slow');
    await untilAsked('slow');
    expect(state().wanted, 'slow');
    expect(state().progress, {'slow': 0.5});
    await play('fast');
    gate.complete();
    await slow;
    expect([for (final s in player.played) s.title], ['fast']);
    expect(folders().where((name) => name.startsWith('part-')), isEmpty);
  });

  test('a stopped song says nothing and leaves nothing behind', () async {
    final gate = downloader.gates['song'] = Completer<void>();
    final playing = play('song');
    await untilAsked('song');
    container.read(onlinePlayProvider.notifier).stop();
    expect(state().wanted, isNull);
    gate.completeError(const DownloadException('killed'));
    await playing;
    expect(player.played, isEmpty);
    expect(folders(), isEmpty);
  });

  test(
    'the first two results are fetched ahead, and play from there',
    () async {
      await prepare(['a', 'b', 'c']);
      await untilReady({'a', 'b'});
      expect(downloader.asked, unorderedEquals(['a', 'b']));
      expect(player.played, isEmpty);
      await play('b');
      expect(downloader.asked, unorderedEquals(['a', 'b']));
      expect([for (final s in player.played) s.title], ['b']);
    },
  );

  test('Play joins a song still being fetched ahead', () async {
    final gate = downloader.gates['a'] = Completer<void>();
    await prepare(['a']);
    await untilAsked('a');
    final playing = play('a');
    expect(state().wanted, 'a');
    gate.complete();
    await playing;
    expect(downloader.asked, ['a']);
    expect([for (final s in player.played) s.title], ['a']);
  });

  test(
    'a new search gives up on the last one, not on what will play',
    () async {
      final a = downloader.gates['a'] = Completer<void>();
      final b = downloader.gates['b'] = Completer<void>();
      await prepare(['a', 'b']);
      await untilAsked('b');
      final playing = play('a');
      await prepare(['c']);
      // The stopped program ends, which makes room for c.
      b.completeError(const DownloadException('killed'));
      await untilReady({'c'});
      a.complete();
      await playing;
      expect([for (final s in player.played) s.title], ['a']);
      expect(state().ready, {'a', 'c'});
      expect(state().progress, isEmpty);
    },
  );

  test('one that failed ahead stays quiet, and Play tries again', () async {
    final gate = downloader.gates['a'] = Completer<void>();
    await prepare(['a']);
    await untilAsked('a');
    gate.completeError(const DownloadException('refused'));
    while (state().progress.isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    downloader.gates.remove('a');
    await play('a');
    expect(downloader.asked, ['a', 'a']);
    expect([for (final s in player.played) s.title], ['a']);
  });

  Future<void> queue(String url, {bool next = false}) =>
      container.read(onlineQueueProvider.notifier).add(_video(url), next: next);

  List<String> coming() => [
    for (final e in container.read(onlineQueueProvider)) e.video.url,
  ];

  test('queued songs go in as asked, two fetched at a time', () async {
    for (final url in ['a', 'b', 'c']) {
      downloader.gates[url] = Completer<void>();
    }
    final all = [queue('a'), queue('b'), queue('c')];
    await untilAsked('b');
    await pumpEventQueue();
    expect(downloader.asked, unorderedEquals(['a', 'b']));
    expect(coming(), ['a', 'b', 'c']);
    // b is there first, which makes room for c, but waits for a.
    downloader.gates['b']!.complete();
    await untilAsked('c');
    expect(player.queued, isEmpty);
    downloader.gates['a']!.complete();
    downloader.gates['c']!.complete();
    await all.wait;
    expect(player.queued, ['a', 'b', 'c']);
    expect(coming(), isEmpty);
  });

  test('Play next goes in as soon as it is there', () async {
    downloader.gates['a'] = Completer<void>();
    final a = queue('a');
    await queue('b', next: true);
    expect(player.queued, ['>b']);
    downloader.gates['a']!.complete();
    await a;
    expect(player.queued, ['>b', 'a']);
  });

  test('one that fails is told, and the next still goes in', () async {
    final gate = downloader.gates['a'] = Completer<void>();
    final a = expectLater(queue('a'), throwsA(isA<DownloadException>()));
    final b = queue('b');
    await untilAsked('a');
    gate.completeError(const DownloadException('refused'));
    await (a, b).wait;
    expect(player.queued, ['b']);
    expect(coming(), isEmpty);
  });

  test('one taken out again stays out, and makes room', () async {
    for (final url in ['a', 'b']) {
      downloader.gates[url] = Completer<void>();
    }
    final all = [queue('a'), queue('b'), queue('c')];
    await untilAsked('b');
    final notifier = container.read(onlineQueueProvider.notifier);
    notifier.remove(container.read(onlineQueueProvider).first);
    expect(coming(), ['b', 'c']);
    // The stopped program ends.
    downloader.gates['a']!.completeError(const DownloadException('killed'));
    downloader.gates['b']!.complete();
    await all.wait;
    expect(player.queued, ['b', 'c']);
  });

  test('songs queued while Play waits follow that song', () async {
    final gate = downloader.gates['play'] = Completer<void>();
    final playing = play('play');
    await untilAsked('play');
    final queued = queue('after');
    await untilReady({'after'});
    await pumpEventQueue();
    expect(player.queued, isEmpty);
    gate.complete();
    await (playing, queued).wait;
    expect([for (final s in player.played) s.title], ['play']);
    expect(player.queued, ['after']);
  });

  test('Play goes ahead of songs being fetched for the queue', () async {
    for (final url in ['a', 'b']) {
      downloader.gates[url] = Completer<void>();
    }
    final all = [queue('a'), queue('b'), queue('c')];
    await untilAsked('b');
    await play('now');
    expect([for (final s in player.played) s.title], ['now']);
    expect(downloader.asked, isNot(contains('c')));
    downloader.gates['a']!.complete();
    downloader.gates['b']!.complete();
    await all.wait;
  });

  test('a new search keeps fetching what is queued', () async {
    final gate = downloader.gates['a'] = Completer<void>();
    await prepare(['a']);
    final a = queue('a');
    await untilAsked('a');
    await prepare([]);
    gate.complete();
    await a;
    expect(player.queued, ['a']);
  });

  test('mobile data is only used for what is asked for', () async {
    metered = true;
    await prepare(['one', 'two']);
    expect(downloader.asked, isEmpty);
    await play('one');
    expect(downloader.asked, ['one']);
  });

  test('songs are fetched ahead on mobile data when chosen', () async {
    metered = aheadThere = true;
    await prepare(['one']);
    await untilReady({'one'});
    expect(downloader.asked, ['one']);
  });

  test('a long mix is not fetched ahead', () async {
    await container.read(onlinePlayProvider.notifier).prepare([
      (
        url: 'mix',
        title: 'mix',
        channel: '',
        duration: const Duration(minutes: 21),
        thumbnail: null,
      ),
      _video('a'),
      _video('b'),
    ]);
    await untilReady({'a', 'b'});
    expect(downloader.asked, unorderedEquals(['a', 'b']));
  });

  test('over the limit the longest unplayed go, never the queue', () {
    ({String folder, int size, DateTime at}) song(String name, int day) =>
        (folder: name, size: 10, at: DateTime(2026, 1, day));
    final songs = [
      song('new', 9),
      song('old', 1),
      song('queued', 2),
      song('mid', 5),
    ];
    expect(foldersToDrop(songs, {'queued'}, 20), ['old', 'mid']);
    expect(foldersToDrop(songs, {'queued'}, 40), isEmpty);
  });

  test('songs of the library are not online ones', () {
    expect(
      Song.fromPath(p.join('Music', 'OffBeat', 'a.m4a')).isOnline,
      isFalse,
    );
  });
}
