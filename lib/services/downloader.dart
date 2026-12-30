import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../core/utils/friendly_error.dart';
import '../core/utils/problem_log.dart';

import 'cover_search.dart';
import 'mp4_flatten.dart';
import 'tag_writer.dart';

part 'downloader/errors.dart';
part 'downloader/files.dart';
part 'downloader/results.dart';

/// Downloading songs from YouTube (and other sites yt-dlp knows) with
/// yt-dlp. It and, on the laptop, deno, the JavaScript runtime yt-dlp needs
/// for YouTube, are fetched from their GitHub releases the first time and
/// checked against the releases' SHA-256 sums. On the phone, Python and
/// QuickJS to run it come with the app (YtDlp.kt). No ffmpeg: the audio
/// comes as M4A and the system's own remux (windows/runner/remux.cpp,
/// Remux.kt) tidies it.
class Downloader {
  Downloader(this.toolsDir);

  /// Where yt-dlp and deno.exe are kept (the app's support folder).
  final String toolsDir;

  /// yt-dlp's name in its release; on the phone the one for Python.
  static final _ytDlpFile = Platform.isAndroid ? 'yt-dlp' : 'yt-dlp.exe';

  static const _channel = MethodChannel('offbeat/ytdlp');

  /// On the phone, where Python (`python` and its `home`) and `quickjs` are.
  Map<String, String> _phone = const {};

  String get ytDlp => p.join(toolsDir, _ytDlpFile);
  String get deno => p.join(toolsDir, 'deno.exe');
  String get _updated => p.join(toolsDir, 'updated');

  static const _ytDlpRelease =
      'https://github.com/yt-dlp/yt-dlp/releases/latest/download';
  static const _denoZip =
      'https://github.com/denoland/deno/releases/latest/download/'
      'deno-x86_64-pc-windows-msvc.zip';

  /// yt-dlp and deno are tens of MB; this leaves room for them to grow.
  static const _maxTool = 400 << 20;

  Future<bool> get ready async =>
      await File(ytDlp).exists() &&
      (Platform.isAndroid || await File(deno).exists());

  /// Fetches the tools when missing; [status] says which one, for the
  /// first time it takes a while. Then, once a week, lets yt-dlp update
  /// itself, as YouTube changes often.
  Future<void> prepare({void Function(String status)? status}) async {
    var step = 'Making the tools folder $toolsDir';
    try {
      await _prepare(status, (now) => step = now);
    } on DownloadException catch (error) {
      if (error.details != null) rethrow;
      throw DownloadException(error.message, details: '$step: $error');
    } catch (error) {
      throw DownloadException(
        errorReason(error) ?? "The download tools couldn't be set up.",
        details: '$step: $error',
      );
    }
  }

  Future<void> _prepare(
    void Function(String status)? status,
    void Function(String step) step,
  ) async {
    await Directory(toolsDir).create(recursive: true);
    if (Platform.isAndroid && _phone.isEmpty) {
      step('Unpacking Python');
      _phone =
          await _channel.invokeMapMethod<String, String>('prepare') ?? const {};
    }
    if (!await File(ytDlp).exists()) {
      status?.call('Getting yt-dlp…');
      await _fetchYtDlp(step);
      await File(_updated).writeAsString('${DateTime.now()}');
    }
    if (!Platform.isAndroid && !await File(deno).exists()) {
      status?.call('Getting deno…');
      step('Getting deno from $_denoZip');
      final sum = utf8.decode(await downloadBytes('$_denoZip.sha256sum'));
      final bytes = await downloadBytes(_denoZip, maxBytes: _maxTool);
      _check(bytes, sumFor(sum, null), 'deno');
      final zip = p.join(toolsDir, 'deno.zip');
      await File(zip).writeAsBytes(bytes);
      // Unpacked into a folder of its own, then moved in whole: a broken
      // unpack must not leave a half deno.exe that counts as there.
      final unpacked = Directory(p.join(toolsDir, 'deno-unpack'));
      if (await unpacked.exists()) await unpacked.delete(recursive: true);
      await unpacked.create();
      // Windows' own tar opens zip files.
      step('Unpacking $zip');
      final unzip = await Process.run('tar', ['-xf', zip, '-C', unpacked.path]);
      await File(zip).delete();
      final unpackedDeno = File(p.join(unpacked.path, 'deno.exe'));
      final there = await unpackedDeno.exists();
      if (unzip.exitCode == 0 && there) await unpackedDeno.rename(deno);
      await unpacked.delete(recursive: true);
      if (unzip.exitCode != 0 || !there) {
        throw DownloadException(
          "The download tools couldn't be set up.",
          details:
              'Unpacking deno: tar exit ${unzip.exitCode}, '
              'deno.exe there: $there\n'
              '${unzip.stderr}',
        );
      }
    }
    final stamp = File(_updated);
    final last = await stamp.exists()
        ? DateTime.tryParse(await stamp.readAsString())
        : null;
    if (last == null ||
        DateTime.now().difference(last) > const Duration(days: 7)) {
      status?.call('Updating yt-dlp…');
      step('Updating yt-dlp');
      // A failed update keeps the old yt-dlp, which may still work.
      if (Platform.isAndroid) {
        try {
          await _fetchYtDlp(step);
        } catch (error) {
          await logProblem('Updating yt-dlp', error);
        }
      } else {
        await Process.run(ytDlp, ['-U']);
      }
      await stamp.writeAsString('${DateTime.now()}');
    }
  }

  /// The newest yt-dlp, unless that's the one here.
  Future<void> _fetchYtDlp(void Function(String step) step) async {
    step('Getting yt-dlp from $_ytDlpRelease');
    final sums = utf8.decode(
      await downloadBytes('$_ytDlpRelease/SHA2-256SUMS'),
    );
    final sum = sumFor(sums, _ytDlpFile);
    final file = File(ytDlp);
    if (await file.exists() &&
        '${sha256.convert(await file.readAsBytes())}' == sum) {
      return;
    }
    final bytes = await downloadBytes(
      '$_ytDlpRelease/$_ytDlpFile',
      maxBytes: _maxTool,
    );
    _check(bytes, sum, 'yt-dlp');
    step('Saving $ytDlp');
    // Saved beside it first: a half-written yt-dlp would otherwise count
    // as there, and never be fetched again.
    final part = File('$ytDlp.part');
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(ytDlp);
  }

  static void _check(List<int> bytes, String? expected, String what) {
    if (expected == null || sha256.convert(bytes).toString() != expected) {
      throw DownloadException(
        "$what didn't match its published checksum, so it wasn't kept.",
      );
    }
  }

  /// UTF-8 output: otherwise Windows' old code page turns "é" in a title
  /// into a byte that isn't UTF-8, and reading it failed.
  /// --ignore-config: only these options count, whatever yt-dlp config
  /// files are on the computer.
  List<String> get _common => [
    '--ignore-config',
    '--no-warnings',
    '--encoding',
    'utf-8',
    '--js-runtimes',
    if (Platform.isAndroid) ...[
      'quickjs:${_phone['quickjs']}',
      '--cache-dir',
      p.join(toolsDir, 'cache'),
    ] else
      'deno:$deno',
  ];

  /// Runs yt-dlp with [arguments]. It unpacks itself (30 MB) into the temp
  /// folder each time and, when stopped, leaves that behind. So it gets
  /// [temp] for it, which is deleted afterwards.
  Future<Process> _run(List<String> arguments, Directory temp) {
    final all = [..._common, ...arguments];
    if (!Platform.isAndroid) {
      return Process.start(
        ytDlp,
        all,
        environment: {'TEMP': temp.path, 'TMP': temp.path},
      );
    }
    final home = _phone['home']!;
    return Process.start(
      _phone['python']!,
      [ytDlp, ...all],
      environment: {
        'PYTHONHOME': home,
        'HOME': home,
        'LD_LIBRARY_PATH': '$home/lib',
        'SSL_CERT_FILE': '$home/etc/tls/cert.pem',
        'TMPDIR': temp.path,
      },
    );
  }

  /// Reads yt-dlp's output without failing on a stray byte.
  static const _text = Utf8Codec(allowMalformed: true);

  /// Videos on YouTube for [query]: the song's official audio first.
  /// [started] gets the process, for [stopProcess].
  Future<List<VideoResult>> search(
    String query, {
    void Function(Process process)? started,
  }) async => rankResults(
    parseSearch(
      await _ask('search', [
        '--flat-playlist',
        '--dump-single-json',
        'ytsearch15:$query',
      ], started),
    ),
  );

  /// What is at the link [url], without downloading it: of a playlist, the
  /// first song. [started] gets the process, for [stopProcess].
  Future<VideoResult> lookUp(
    String url, {
    void Function(Process process)? started,
  }) async {
    final found = await _withClients(
      url,
      (client) => _ask('link', [
        ..._oneSong,
        ...client,
        '--dump-json',
        // Ends the options: the address can never be read as one.
        '--',
        url,
      ], started),
    );
    final line = const LineSplitter()
        .convert(found)
        .where((line) => line.startsWith('{'))
        .firstOrNull;
    if (line == null) {
      throw const DownloadException('No audio was found at this link.');
    }
    return resultFromInfo(jsonDecode(line) as Map<String, dynamic>, url);
  }

  /// One song's audio, in a kind the app can tag; of a playlist, the first.
  static const _oneSong = [
    '--no-playlist',
    '--playlist-items',
    '1',
    '-f',
    'bestaudio[ext=m4a]/bestaudio[ext=mp3]',
  ];

  /// What yt-dlp prints for [arguments]; [what] names it in the log.
  Future<String> _ask(
    String what,
    List<String> arguments,
    void Function(Process process)? started,
  ) async {
    final temp = await Directory.systemTemp.createTemp('offbeat-dl');
    try {
      final process = await _run(arguments, temp);
      started?.call(process);
      final (found, errors) = await (
        process.stdout.transform(_text.decoder).join(),
        process.stderr.transform(_text.decoder).join(),
      ).wait;
      final code = await process.exitCode;
      if (code != 0) {
        debugPrint('yt-dlp $what: $errors');
        throw DownloadException(
          errorOf(errors),
          details: 'yt-dlp $what, exit $code:\n$errors',
          mayWork: _stopped[process] == null && refused(errors),
        );
      }
      return found;
    } finally {
      await deleteFolder(temp);
    }
  }

  /// The apps yt-dlp poses as to YouTube, one after another until the song
  /// comes. On the phone first the one that needs no JavaScript: its
  /// QuickJS takes some 20 seconds for that, where deno on the laptop is
  /// quick. YouTube refuses that one now and then, but often not twice.
  static List<String?> clientsFor(String url, {required bool phone}) =>
      phone && siteOf(url) == 'YouTube'
      ? const ['visionos', 'visionos', null]
      : const [null];

  /// What [ask] gets for [url] with yt-dlp's arguments for each of the
  /// [clientsFor] it, until one isn't refused.
  static Future<T> _withClients<T>(
    String url,
    Future<T> Function(List<String> client) ask,
  ) async {
    final clients = [
      for (final client in clientsFor(url, phone: Platform.isAndroid))
        client == null
            ? const <String>[]
            : ['--extractor-args', 'youtube:player_client=$client'],
    ];
    for (final client in clients.take(clients.length - 1)) {
      try {
        return await ask(client);
      } on DownloadException catch (error) {
        if (!error.mayWork) rethrow;
      }
    }
    return ask(clients.last);
  }

  /// Downloads the audio of [url] into [folder] as a tagged M4A (or MP3,
  /// for sites that only have that), named "Artist - Title". [progress]
  /// gets 0..1. [started] gets the process, to stop it. Returns the file.
  Future<String> download(
    String url,
    String folder, {
    void Function(double progress)? progress,
    void Function(Process process)? started,
    void Function(String title, String? thumbnail)? found,
  }) async {
    return _withClients(
      url,
      (client) => _download(url, folder, client, progress, started, found),
    );
  }

  /// [download], posing as yt-dlp's [client] arguments say.
  Future<String> _download(
    String url,
    String folder,
    List<String> client,
    void Function(double progress)? progress,
    void Function(Process process)? started,
    void Function(String title, String? thumbnail)? found,
  ) async {
    final temp = await Directory.systemTemp.createTemp('offbeat-dl');
    // Apart from the audio, which is looked for in [temp] itself.
    final own = await Directory(p.join(temp.path, 'yt-dlp')).create();
    try {
      final process = await _run([
        ..._oneSong,
        ...client,
        '--no-part',
        '--no-mtime',
        '--fixup',
        'never',
        '--dump-json',
        '--no-simulate',
        '--progress',
        '--newline',
        '--progress-template',
        'download:%(progress._percent_str)s',
        '-o',
        p.join(temp.path, 'audio.%(ext)s'),
        // Ends the options: the address can never be read as one.
        '--',
        url,
      ], own);
      started?.call(process);
      Map<String, dynamic>? info;
      final errors = StringBuffer();
      final err = process.stderr.transform(_text.decoder).forEach(errors.write);
      await process.stdout
          .transform(_text.decoder)
          .transform(const LineSplitter())
          .forEach((line) {
            if (line.startsWith('{')) {
              final details = info = jsonDecode(line) as Map<String, dynamic>;
              // A pasted link gets its real title and picture now.
              found?.call(
                details['title'] as String? ?? url,
                details['thumbnail'] as String?,
              );
            } else if (parsePercent(line) case final done?) {
              progress?.call(done);
            }
          });
      await err;
      final code = await process.exitCode;
      if (code != 0 || info == null) {
        debugPrint('yt-dlp download: $errors');
        throw DownloadException(
          errorOf(errors.toString()),
          details: 'yt-dlp download, exit $code:\n$errors',
          mayWork: _stopped[process] == null && refused('$errors'),
        );
      }
      final audio = temp.listSync().whereType<File>().firstOrNull;
      if (audio == null) {
        throw const DownloadException('No audio was found at this link.');
      }
      return await _finish(audio.path, info!, folder);
    } finally {
      await deleteFolder(temp);
    }
  }

  /// Puts the audio where it belongs: a plain M4A (Windows' remux), the
  /// title, artist and cover written in, under a free "Artist - Title".
  Future<String> _finish(
    String audio,
    Map<String, dynamic> info,
    String folder,
  ) async {
    final tags = tagsFromInfo(info);
    final ext = p.extension(audio).toLowerCase();
    var source = audio;
    if (ext == '.m4a') {
      // YouTube's audio sometimes comes in pieces (fragmented), which
      // Windows can't read: put together first.
      final whole = p.join(p.dirname(audio), 'whole.m4a');
      if (await Isolate.run(() => flattenMp4File(audio, whole))) {
        source = whole;
      }
      final plain = p.join(p.dirname(audio), 'plain.m4a');
      try {
        await const MethodChannel('offbeat/remux')
            .invokeMethod<void>('toM4a', {'from': source, 'to': plain});
        source = plain;
      } on PlatformException {
        // Not tidied: it still plays; tags may not go in.
      } on MissingPluginException {
        // The same: Android closed the screen while the music plays on.
      }
    }
    final cover = await _cover(info);
    await Isolate.run(
      () => writeTags(
        source,
        SongTags(title: tags.title, artist: tags.artist, album: tags.album),
        cover: cover,
      ),
    ).catchError((_) {});
    await Directory(folder).create(recursive: true);
    final target = freePath(
      folder,
      safeFileName(
        tags.artist == null ? tags.title : '${tags.artist} - ${tags.title}',
      ),
      ext,
    );
    await File(source).copy(target);
    return target;
  }

  /// The video's picture, cut to a square around its middle (where the
  /// album art sits in music videos), as a JPEG.
  Future<CoverChange?> _cover(Map<String, dynamic> info) async {
    final url = info['thumbnail'];
    if (url is! String) return null;
    try {
      final bytes = await downloadBytes(url);
      final jpeg = await Isolate.run(() => squareJpeg(bytes));
      return jpeg == null ? null : CoverChange.image(jpeg, 'image/jpeg');
    } catch (_) {
      return null;
    }
  }
}

/// The processes ended by [stopProcess].
final _stopped = Expando<bool>();

/// Whether the internet here is mobile data, or a Wi-Fi marked as costing
/// money. Never on the laptop.
Future<bool> onMeteredInternet() async =>
    Platform.isAndroid &&
    (await Downloader._channel.invokeMethod<bool>('metered') ?? false);

/// Stops [process] and what it started. yt-dlp.exe runs as two processes,
/// and killing the first left the second going, still downloading.
Future<void> stopProcess(Process process) async {
  _stopped[process] = true;
  if (!Platform.isWindows) {
    // As Ctrl+C: yt-dlp then stops its JavaScript too.
    process.kill(ProcessSignal.sigint);
    return;
  }
  try {
    await Process.run('taskkill', ['/PID', '${process.pid}', '/T', '/F']);
  } on ProcessException {
    process.kill();
  }
}

/// Deletes [folder]; Windows may hold files of a program stopped just now
/// for a moment, so it's tried a few times.
Future<void> deleteFolder(Directory folder) async {
  for (var tries = 0; tries < 5; tries++) {
    try {
      await folder.delete(recursive: true);
      return;
    } on FileSystemException {
      if (!await folder.exists()) return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }
}
