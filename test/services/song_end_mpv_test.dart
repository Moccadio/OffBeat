import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:media_kit/media_kit.dart';
import 'package:offbeat/models/song.dart';
import 'package:offbeat/services/audio_handler.dart';
import 'package:offbeat/services/mpv_tracks.dart';
import 'package:path/path.dart' as p;

/// mpv from a Windows build; without one these tests are skipped.
final _mpv = File(
  p.join('build', 'windows', 'x64', 'runner', 'Release', 'libmpv-2.dll'),
);

const _rate = 44100;

Uint8List _tone(double hz, int seconds) {
  final frames = seconds * _rate;
  final data = ByteData(44 + frames * 4);
  void ascii(int at, String text) {
    for (var i = 0; i < text.length; i++) {
      data.setUint8(at + i, text.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  data.setUint32(4, 36 + frames * 4, Endian.little);
  ascii(8, 'WAVEfmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 2, Endian.little);
  data.setUint32(24, _rate, Endian.little);
  data.setUint32(28, _rate * 4, Endian.little);
  data.setUint16(32, 4, Endian.little);
  data.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  data.setUint32(40, frames * 4, Endian.little);
  for (var i = 0; i < frames; i++) {
    final v = (sin(2 * pi * hz * i / _rate) * 8000).round();
    data.setInt16(44 + i * 4, v, Endian.little);
    data.setInt16(46 + i * 4, v, Endian.little);
  }
  return data.buffer.asUint8List();
}

Future<void> _until(bool Function() done, [int seconds = 12]) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('Waited too long');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Songs ending by themselves on the laptop, with the real mpv, silent.
void main() {
  final skip = !Platform.isWindows || !_mpv.existsSync()
      ? 'needs libmpv-2.dll from a Windows build'
      : false;
  if (skip != false) {
    test('songs ending with mpv', () {}, skip: skip);
    return;
  }

  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  for (final name in ['com.ryanheise.audio_session', 'com.alexmercerind/x']) {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (_) async => null,
    );
  }
  JustAudioMediaKit.ensureInitialized(
    linux: false,
    windows: true,
    libmpv: _mpv.absolute.path,
  );
  NativePlayer? mpv;
  JustAudioMediaKit.onPlayerCreated = (player) {
    mpv = player.platform as NativePlayer;
    rememberMpvPlayer(player);
  };

  late Directory dir;
  late List<Song> songs;
  late OffBeatAudioHandler handler;

  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('song_end_');
    songs = [
      for (final name in ['a', 'b', 'c'])
        Song.fromPath(p.join(dir.path, '$name.wav')),
    ];
    for (final (i, song) in songs.indexed) {
      File(song.path).writeAsBytesSync(_tone(200 + i * 100, 5));
    }
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  /// Plays a, near its end; b is remembered faster and higher.
  Future<void> start() async {
    handler = OffBeatAudioHandler()
      ..soundFor = (path) => path == songs[1].path
          ? (speed: 1.5, pitch: 12)
          : (speed: 1, pitch: 0);
    await handler.setVolume(0);
    await handler.loadQueue(songs, 0);
    unawaited(handler.play());
    await _until(() => handler.position > const Duration(milliseconds: 100));
    await handler.seek(const Duration(seconds: 2));
  }

  test('the next song is told about when heard, in its own sound', () async {
    await start();
    // mpv goes on to b with a's last second still to be heard.
    await _until(() => mpv!.state.playlist.index == 1);
    final ahead = Stopwatch()..start();
    expect(handler.currentSong, songs[0]);
    expect(handler.speed, 1, reason: 'told with the song');
    var last = handler.position;
    expect(last, greaterThan(const Duration(milliseconds: 3500)));
    var held = 0;
    while (handler.currentSong == songs[0]) {
      expect(
        handler.position,
        greaterThanOrEqualTo(last - const Duration(milliseconds: 60)),
        reason: "a's position goes on",
      );
      last = handler.position;
      held++;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(held, lessThan(250), reason: 'told in the end');
    }
    expect(last, greaterThan(const Duration(milliseconds: 4800)));
    // As long after mpv went on as its buffer lasts.
    expect(ahead.elapsedMilliseconds, inInclusiveRange(850, 1300));
    expect(handler.position, lessThan(const Duration(milliseconds: 300)));
    await pumpEventQueue();
    expect(handler.currentSong, songs[1]);
    expect(handler.speed, 1.5);
    expect(handler.pitch, 12);
    expect(mpv!.state.rate, 1.5);
    expect(mpv!.state.pitch, closeTo(2, 0.001));

    // And c, after it, has the usual sound again.
    await _until(() => handler.currentSong == songs[2]);
    await pumpEventQueue();
    expect(handler.speed, 1);
    expect(mpv!.state.rate, 1);
    expect(mpv!.state.pitch, 1);
    // The last one stops at its start, as ever.
    await _until(() => !handler.playing);
    expect(handler.currentSong, songs[2]);
    await handler.dispose();
  });

  test('a song with an .lrc file beside it plays', () async {
    final lrc = File(p.setExtension(songs[0].path, '.lrc'))
      ..writeAsStringSync('[00:01.00]one\n[00:02.00]two');
    addTearDown(lrc.deleteSync);
    handler = OffBeatAudioHandler();
    await handler.setVolume(0);
    await handler.loadQueue(songs, 0);
    unawaited(handler.play());
    await _until(() => handler.position > const Duration(milliseconds: 1000));
    expect(handler.currentSong, songs[0]);
    await handler.dispose();
  });

  test('back to the start in the last second: the same song', () async {
    await start();
    await _until(() => mpv!.state.playlist.index == 1);
    await handler.seek(const Duration(seconds: 1));
    await _until(() => mpv!.state.playlist.index == 0);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(handler.currentSong, songs[0]);
    expect(handler.position.inMilliseconds, inInclusiveRange(1000, 2200));
    expect(mpv!.state.rate, 1);
    expect(mpv!.state.pitch, 1);
    await handler.dispose();
  });

  test('Next in the last second: the next song, not the one after', () async {
    await start();
    await _until(() => mpv!.state.playlist.index == 1);
    await handler.skipToNext();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(handler.currentSong, songs[1]);
    expect(handler.speed, 1.5);
    expect(mpv!.state.rate, 1.5);
    expect(handler.position, lessThan(const Duration(milliseconds: 1500)));
    await handler.dispose();
  });

  test('paused in the last second: the song stays until played on', () async {
    await start();
    await _until(() => mpv!.state.playlist.index == 1);
    await _until(() => handler.position > const Duration(milliseconds: 4300));
    await handler.pause();
    await Future<void>.delayed(const Duration(milliseconds: 3500));
    expect(handler.currentSong, songs[0]);
    unawaited(handler.play());
    await _until(() => handler.currentSong == songs[1], 3);
    await handler.dispose();
  });

  test('a repeated song counts to its end, then from its start', () async {
    await start();
    await handler.setRepeatMode(AudioServiceRepeatMode.one);
    await _until(() => handler.position > const Duration(milliseconds: 3700));
    var last = handler.position;
    while (handler.position >= last - const Duration(milliseconds: 60)) {
      last = handler.position;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      if (last > const Duration(seconds: 6)) fail('Never started again');
    }
    expect(last, greaterThan(const Duration(milliseconds: 4800)));
    expect(handler.position, lessThan(const Duration(milliseconds: 300)));
    expect(handler.currentSong, songs[0]);
    await handler.dispose();
  });

  test('sleeping at the end of the song: heard to its end', () async {
    await start();
    var stopped = false;
    handler.stopAtSongEnd(() => stopped = true);
    var last = Duration.zero;
    await _until(() {
      if (handler.currentSong == songs[0] && handler.playing) {
        last = handler.position;
      }
      return stopped;
    });
    expect(last, greaterThan(const Duration(milliseconds: 4700)));
    await _until(() => !handler.playing, 2);
    await handler.dispose();
  });

  test('the queue ran out: a song that was awaited plays on', () async {
    handler = OffBeatAudioHandler();
    await handler.setVolume(0);
    await handler.loadQueue([songs[0]], 0);
    unawaited(handler.play());
    // While it plays, one more only goes in line.
    await _until(() => handler.position > const Duration(milliseconds: 100));
    await handler.addAndGoOn(songs[1]);
    expect(handler.currentSong, songs[0]);
    await handler.skipToNext();
    await handler.seek(const Duration(seconds: 3));
    await _until(() => !handler.playing);
    await handler.addAndGoOn(songs[2]);
    await _until(() => handler.playing && handler.currentSong == songs[2], 3);
    // Paused by the user isn't run out.
    await handler.pause();
    await handler.addAndGoOn(songs[0], next: true);
    await pumpEventQueue();
    expect(handler.playing, isFalse);
    expect(handler.currentSong, songs[2]);
    await handler.dispose();
  });

  /// a, a file that isn't music, b and c.
  List<Song> withBroken() {
    final noise = Random(7);
    final broken = File(p.join(dir.path, 'broken.mp3'))
      ..writeAsBytesSync([for (var i = 0; i < 60000; i++) noise.nextInt(256)]);
    addTearDown(broken.deleteSync);
    return [songs[0], Song.fromPath(broken.path), songs[1], songs[2]];
  }

  test('Next onto a broken file: the song right after it', () async {
    handler = OffBeatAudioHandler();
    await handler.setVolume(0);
    await handler.loadQueue(withBroken(), 0);
    unawaited(handler.play());
    for (var turn = 0; turn < 12; turn++) {
      await _until(() => handler.position > const Duration(milliseconds: 100));
      expect(handler.currentSong, songs[0]);
      await handler.skipToNext();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(handler.currentSong, songs[1], reason: 'turn $turn');
      expect(handler.playing, isTrue);
      await handler.skipToQueueItem(0);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await handler.dispose();
  });

  test('a song ending before a broken file: the song right after it', () async {
    handler = OffBeatAudioHandler();
    await handler.setVolume(0);
    await handler.loadQueue(withBroken(), 0);
    unawaited(handler.play());
    for (var turn = 0; turn < 3; turn++) {
      await _until(() => handler.position > const Duration(milliseconds: 100));
      await handler.seek(const Duration(seconds: 3));
      await _until(() => handler.currentSong != songs[0]);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(handler.currentSong, songs[1], reason: 'turn $turn');
      expect(handler.playing, isTrue);
      await handler.skipToQueueItem(0);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await handler.dispose();
  });

  test(
    'paused: the time stays when a song before it is renamed or leaves',
    () async {
      handler = OffBeatAudioHandler();
      await handler.setVolume(0);
      await handler.loadQueue(songs, 2);
      unawaited(handler.play());
      await _until(() => handler.position > const Duration(milliseconds: 100));
      await handler.seek(const Duration(seconds: 2));
      await handler.pause();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final at = handler.position;
      expect(at, greaterThan(const Duration(milliseconds: 1900)));
      // Renamed: its entry is taken out, and put back with the new file.
      final renamed = File(songs[0].path).copySync(p.join(dir.path, 'a2.wav'));
      addTearDown(renamed.deleteSync);
      await handler.replaceSong(songs[0].path, Song.fromPath(renamed.path));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(handler.currentSong, songs[2]);
      expect(handler.position, at);
      await handler.removeFromQueue(0);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(handler.currentSong, songs[2]);
      expect(handler.position, at);
      unawaited(handler.play());
      await _until(() => handler.position > at);
      await handler.pause();
      expect(handler.position, lessThan(const Duration(seconds: 3)));
      await handler.dispose();
    },
  );

  test('crossfade: the ending song fades out to its very end', () async {
    handler = OffBeatAudioHandler();
    await handler.setVolume(0.01);
    handler.setFade(const Duration(seconds: 2));
    await handler.loadQueue(songs, 0);
    unawaited(handler.play());
    await _until(() => handler.position > const Duration(milliseconds: 100));
    final main = mpv;
    await handler.seek(const Duration(milliseconds: 2500));
    await _until(() => mpv != main);
    final tail = mpv!;
    await _until(() => handler.currentSong == songs[1]);
    final under = Stopwatch()..start();
    await _until(() => tail.disposed);
    // From about 3.5 s of its 5 s; mpv says it is done a second early.
    expect(under.elapsedMilliseconds, inInclusiveRange(1000, 2000));
    expect(handler.currentSong, songs[1]);
    expect(handler.playing, isTrue);
    await handler.dispose();
  });

  test('karaoke made in the last seconds: the song keeps its sound', () async {
    final song = Song.fromPath(p.join(dir.path, 'long.wav'));
    final karaoke = p.join(dir.path, 'karaoke.wav');
    File(song.path).writeAsBytesSync(_tone(200, 15));
    File(karaoke).writeAsBytesSync(_tone(300, 15));
    handler = OffBeatAudioHandler();
    await handler.setVolume(0);
    await handler.loadQueue([song, songs[1]], 0);
    unawaited(handler.play());
    await _until(() => handler.position > const Duration(milliseconds: 100));
    await handler.seek(const Duration(seconds: 7));
    final main = mpv!;
    final own = await main.getProperty('aid');
    await handler.setPlayedFile(song.path, karaoke);
    expect(await main.getProperty('aid'), own);
    // Back to where there is time for it.
    await handler.seek(const Duration(seconds: 1));
    var now = own;
    for (var i = 0; i < 60 && now == own; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      now = await main.getProperty('aid');
    }
    expect(now, isNot(own));
    expect(handler.currentSong, song);
    expect(handler.playing, isTrue);
    await handler.dispose();
  });

  test('sleeping after the song: another one chosen, then that one', () async {
    handler = OffBeatAudioHandler();
    await handler.setVolume(0);
    await handler.loadQueue(songs, 0);
    unawaited(handler.play());
    await _until(() => handler.position > const Duration(milliseconds: 100));
    var stopped = false;
    handler.stopAtSongEnd(() => stopped = true);
    // Chosen in the middle of a song, and right as one ends.
    for (final (index, at) in [(1, 1000), (2, 4500), (1, 4600), (0, 300)]) {
      await handler.loadQueue(songs, index);
      unawaited(handler.play());
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(stopped, isFalse, reason: 'song $index');
      expect(handler.currentSong, songs[index]);
      expect(handler.playing, isTrue);
      await handler.seek(Duration(milliseconds: at));
    }
    for (var turn = 0; turn < 8; turn++) {
      // With and without fades, and by the queue's list too.
      handler.setFade(Duration(seconds: turn.isEven ? 0 : 2));
      await handler.seek(Duration(milliseconds: 300 * turn));
      await switch (turn % 4) {
        0 || 1 => handler.skipToNext(),
        2 => handler.skipToQueueItem(1),
        _ => handler.skipToQueueItem(0),
      };
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(stopped, isFalse, reason: 'turn $turn');
      expect(handler.playing, isTrue);
      if (turn % 4 != 0) continue;
      await handler.skipToPrevious();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(stopped, isFalse, reason: 'Previous, turn $turn');
    }
    handler.setFade(Duration.zero);
    await handler.skipToQueueItem(1);
    await _until(
      () =>
          handler.currentSong == songs[1] &&
          handler.position > const Duration(milliseconds: 100),
    );
    await handler.seek(const Duration(milliseconds: 3800));
    await _until(() => stopped, 4);
    await _until(() => !handler.playing, 2);
    await handler.dispose();
  });

  test('sleeping after the song: Next onto a broken file, then the one '
      'after it to its end', () async {
    final broken = Song.fromPath(p.join(dir.path, 'sleep_broken.mp3'));
    File(broken.path).writeAsStringSync('not a song');
    handler = OffBeatAudioHandler();
    await handler.setVolume(0);
    await handler.loadQueue([songs[0], broken, songs[1], songs[2]], 0);
    unawaited(handler.play());
    await _until(() => handler.position > const Duration(milliseconds: 100));
    var stopped = false;
    handler.stopAtSongEnd(() => stopped = true);
    await handler.skipToNext();
    await _until(() => handler.currentSong == songs[1]);
    await _until(() => handler.position > const Duration(seconds: 2));
    expect(stopped, isFalse, reason: 'the timer is still on');
    expect(handler.playing, isTrue);
    var last = Duration.zero;
    await _until(() {
      if (handler.currentSong == songs[1] && handler.playing) {
        last = handler.position;
      }
      return stopped;
    });
    expect(last, greaterThan(const Duration(milliseconds: 4500)));
    await _until(() => !handler.playing, 2);
    await handler.dispose();
  });

  test('sleeping after the last song: the timer is over too', () async {
    handler = OffBeatAudioHandler();
    await handler.setVolume(0);
    await handler.loadQueue([songs[0]], 0);
    unawaited(handler.play());
    await _until(() => handler.position > const Duration(milliseconds: 100));
    var stops = 0;
    handler.stopAtSongEnd(() => stops++);
    await handler.seek(const Duration(seconds: 3));
    await _until(() => !handler.playing);
    await _until(() => stops > 0, 2);
    expect(handler.position, Duration.zero);
    // Asleep: a song that was awaited doesn't start the music again.
    await handler.addAndGoOn(songs[1]);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(handler.playing, isFalse);
    expect(stops, 1);
    await handler.dispose();
  });

  test('closing the app: mpv calls no more, whatever plays', () async {
    final player = Player();
    rememberMpvPlayer(player);
    final native = player.platform! as NativePlayer;
    await player.setVolume(0);
    var news = 0;
    player.stream.position.listen((_) => news++);
    await player.open(Media(songs[0].path));
    await _until(() => news > 2);
    silenceMpvPlayers();
    // What was already on its way.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    news = 0;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(news, 0);
    // dispose() would wait for mpv's answer, which no longer comes.
    native.mpv.mpv_terminate_destroy(native.ctx);
  });
}
