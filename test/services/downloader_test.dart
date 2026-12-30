import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offbeat/core/utils/friendly_error.dart';
import 'package:offbeat/services/downloader.dart';

void main() {
  test('stopping a program stops what it started too', () async {
    // The inner cmd holds the output open: it only ends when both are gone.
    final process = await Process.start('cmd', [
      '/c',
      'cmd /c ping -n 30 127.0.0.1',
    ]);
    final output = process.stdout.drain<void>();
    process.stderr.drain<void>();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await stopProcess(process);
    await output.timeout(const Duration(seconds: 5));
    expect(await process.exitCode, isNot(0));
  }, skip: !Platform.isWindows);

  test('the phone poses as another app before the slow way', () {
    const song = 'https://www.youtube.com/watch?v=a';
    expect(Downloader.clientsFor(song, phone: true), [
      'visionos',
      'visionos',
      null,
    ]);
    expect(Downloader.clientsFor(song, phone: false), [null]);
    expect(Downloader.clientsFor('https://soundcloud.com/a/b', phone: true), [
      null,
    ]);
  });

  test('a long title still fits in a file name', () {
    final name = safeFileName('歌' * 120);
    expect(name, '歌' * 66);
    expect(safeFileName('Artist - Title'), 'Artist - Title');
  });

  test('only a refusal is worth another way', () {
    expect(
      refused(
        'WARNING: x\nERROR: unable to download video data: '
        'HTTP Error 403: Forbidden',
      ),
      isTrue,
    );
    expect(
      refused('ERROR: [youtube] a: Requested format is not available. Use'),
      isTrue,
    );
    expect(refused('ERROR: [youtube] a: Video unavailable'), isFalse);
    expect(refused('ERROR: <urlopen error getaddrinfo failed>'), isFalse);
    expect(refused('WARNING: HTTP Error 403'), isFalse);
  });

  test('checksums are found by file name, or the only one', () {
    final sums =
        '${'a' * 64}  yt-dlp\n'
        '${'b' * 64}  yt-dlp.exe\n';
    expect(sumFor(sums, 'yt-dlp.exe'), 'b' * 64);
    expect(
      sumFor('Algorithm : SHA256\nHash      : ${'C' * 64}', null),
      'c' * 64,
    );
    expect(sumFor(sums, 'deno.exe'), isNull);
  });

  test('search results put the official audio first', () {
    final results = rankResults(
      parseSearch(
        jsonEncode({
          'entries': [
            {
              'id': 'a',
              'title': 'Kakusei (Official Video)',
              'channel': 'Ricky',
            },
            {
              'id': 'b',
              'title': 'Kakusei',
              'channel': 'Ricky - Topic',
              'duration': 268,
            },
            {
              'id': 'c',
              'title': 'Kakusei (Official Audio)',
              'channel': 'Label',
            },
          ],
        }),
      ),
    );
    expect(
      [for (final r in results) r.title],
      ['Kakusei', 'Kakusei (Official Audio)', 'Kakusei (Official Video)'],
    );
    expect(results.first.duration, const Duration(seconds: 268));
    expect(results.first.url, 'https://www.youtube.com/watch?v=b');
  });

  test('progress lines read as a fraction', () {
    expect(parsePercent(' 45.3%'), closeTo(0.453, 1e-9));
    expect(parsePercent('100%'), 1.0);
    expect(parsePercent('[youtube] Extracting URL'), isNull);
  });

  test("yt-dlp's errors read as words for the user", () {
    // What yt-dlp says with the Wi-Fi off.
    expect(
      errorOf(
        'ERROR: [youtube] abc123: Unable to download API page: <urlopen '
        'error [Errno 11001] getaddrinfo failed> (caused by '
        "TransportError('<urlopen error [Errno 11001] getaddrinfo "
        "failed>'))",
      ),
      offlineReason,
    );
    expect(
      errorOf('WARNING: x\nERROR: [youtube] abc123: Video unavailable'),
      "This video isn't available.",
    );
    expect(
      errorOf(
        'ERROR: [youtube] abc: Private video. Sign in if you\'ve been '
        'granted access to this video',
      ),
      "This video isn't available.",
    );
    expect(
      errorOf('ERROR: [youtube] abc: Sign in to confirm your age.'),
      contains('age-restricted'),
    );
    expect(
      errorOf("ERROR: Unsupported URL: https://example.com/"),
      contains("isn't supported"),
    );
    expect(
      errorOf(
        'ERROR: unable to download video data: HTTP Error 403: '
        'Forbidden',
      ),
      contains('refused'),
    );
    // Unknown, or nothing said: never the raw text.
    expect(
      errorOf('ERROR: [generic] weird internal KeyError: x'),
      startsWith('Check the link'),
    );
    expect(errorOf(''), startsWith('Check the link'));
  });

  test('links are told from words, and named by their site', () {
    expect(isLink(' https://youtu.be/x '), isTrue);
    expect(isLink('https what is it'), isFalse);
    expect(isLink('https://a.b c'), isFalse);
    expect(siteOf('https://www.youtube.com/watch?v=x'), 'YouTube');
    expect(siteOf('https://soundcloud.com/a/b'), 'SoundCloud');
    expect(siteOf('https://www.bandcamp.com/a'), 'bandcamp.com');
  });

  test('a link\'s song gets its own address', () {
    final result = resultFromInfo({
      'webpage_url': 'https://www.youtube.com/watch?v=x',
      'title': 'Numb',
      'uploader': 'Someone',
      'duration': 185.4,
      'thumbnail': 'big.jpg',
    }, 'https://youtu.be/x');
    expect(result, (
      url: 'https://www.youtube.com/watch?v=x',
      title: 'Numb',
      channel: 'Someone',
      duration: const Duration(seconds: 185),
      thumbnail: 'big.jpg',
    ));
  });

  test('a dead address is not called no internet', () {
    const refused = 'Failed to establish a new connection';
    expect(errorOf('ERROR: [generic] x: $refused'), contains('Check the link'));
    expect(errorOf('ERROR: [youtube] x: $refused'), offlineReason);
    expect(
      errorOf('ERROR: [youtube] x: This video is unavailable'),
      "This video isn't available.",
    );
  });

  group('tags', () {
    test("the song's own details win", () {
      final tags = tagsFromInfo({
        'title': 'Ricky - Kakusei (Official Video)',
        'track': 'Kakusei',
        'artists': ['Ricky'],
        'album': 'Song Collection',
      });
      expect(tags, (
        title: 'Kakusei',
        artist: 'Ricky',
        album: 'Song Collection',
      ));
    });

    test('"Artist - Title" in the video title', () {
      final tags = tagsFromInfo({
        'title': 'Ricky - Kakusei [Official Music Video]',
        'channel': 'Some Label',
      });
      expect(tags, (title: 'Kakusei', artist: 'Ricky', album: null));
    });

    test('"Title - Artist" on the artist\'s own channel', () {
      for (final channel in [
        'Linkin Park',
        'LinkinParkVEVO',
        'Linkin Park - Topic',
      ]) {
        final tags = tagsFromInfo({
          'title': 'In The End [Official HD Music Video] - Linkin Park',
          'channel': channel,
        });
        expect(tags, (title: 'In The End', artist: 'Linkin Park', album: null));
      }
      expect(
        tagsFromInfo({
          'title': 'BELLAKEO (Video Oficial) - Peso Pluma, Anitta',
          'channel': 'Peso Pluma',
        }),
        (title: 'BELLAKEO', artist: 'Peso Pluma, Anitta', album: null),
      );
      expect(
        tagsFromInfo({
          'title': 'Numb / Encore [Official Music Video] - Linkin Park / JAY-Z',
          'channel': 'Linkin Park',
        }),
        (title: 'Numb / Encore', artist: 'Linkin Park / JAY-Z', album: null),
      );
      // The usual way round stays, on that channel too.
      expect(
        tagsFromInfo({'title': 'Linkin Park - Numb', 'channel': 'Linkin Park'})
            .title,
        'Numb',
      );
    });

    test('else the channel, without " - Topic"', () {
      final tags = tagsFromInfo({
        'title': 'Kakusei (Lyrics)',
        'channel': 'Ricky - Topic',
      });
      expect(tags, (title: 'Kakusei', artist: 'Ricky', album: null));
    });
  });

  test('file names lose what Windows forbids', () {
    expect(safeFileName('AC/DC: Back?  In "Black". '), 'ACDC Back In Black');
    expect(safeFileName('???'), 'Download');
  });

  test('the thumbnail closest to 360 px wide is used', () {
    final results = parseSearch(
      jsonEncode({
        'entries': [
          {
            'id': 'a',
            'title': 'Song',
            'thumbnails': [
              {'url': 'small.jpg', 'width': 168},
              {'url': 'medium.jpg', 'width': 336},
              {'url': 'big.jpg', 'width': 720},
            ],
          },
        ],
      }),
    );
    expect(results.single.thumbnail, 'medium.jpg');
    expect(isAudioOnly(results.single), isFalse);
  });

  test('versionOf tells results of the same song apart', () {
    String? version(String title, [String channel = 'Coldplay']) => versionOf((
      url: 'a',
      title: title,
      channel: channel,
      duration: null,
      thumbnail: null,
    ));
    expect(version('Coldplay - Yellow (Official Video)'), 'Official Video');
    expect(version('Coldplay - Yellow [Lyrics]'), 'Lyrics');
    expect(version('Yellow', 'Coldplay - Topic'), 'Official Audio');
    expect(version('Coldplay - Yellow (Live in Madrid)'), isNull);
  });
}
