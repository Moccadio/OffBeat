part of '../downloader.dart';

// Checksums, file names and covers of what is downloaded.

/// The checksum for [file] in a checksums file ("hash  name" lines), or
/// the first hash in it when [file] is null (deno's "Hash : ..." file).
String? sumFor(String sums, String? file) {
  for (final line in const LineSplitter().convert(sums)) {
    final hash = RegExp(r'\b[0-9a-fA-F]{64}\b').firstMatch(line)?[0];
    if (hash == null) continue;
    if (file == null || line.trim().endsWith(' $file')) {
      return hash.toLowerCase();
    }
  }
  return null;
}

/// [name] without characters Windows doesn't allow in file names, and cut
/// short enough for Android: 255 bytes with the ending, where a Japanese
/// character takes three.
String safeFileName(String name) {
  final short = StringBuffer();
  var bytes = 0;
  for (final char in name.runes.map(String.fromCharCode)) {
    bytes += utf8.encode(char).length;
    if (bytes > 200) break;
    short.write(char);
  }
  final safe = '$short'
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'[. ]+$'), '');
  return safe.isEmpty ? 'Download' : safe;
}

/// A path in [folder] for [name][ext] that isn't taken: "Name (2).m4a"...
String freePath(String folder, String name, String ext) {
  var path = p.join(folder, '$name$ext');
  for (var n = 2; File(path).existsSync(); n++) {
    path = p.join(folder, '$name ($n)$ext');
  }
  return path;
}

/// [bytes] (any picture) cut to the square in its middle, as a JPEG at most
/// 1000 px; null when it can't be read.
Uint8List? squareJpeg(Uint8List bytes) {
  final image = img.decodeImage(bytes);
  if (image == null) return null;
  final side = image.width < image.height ? image.width : image.height;
  var square = img.copyCrop(
    image,
    x: (image.width - side) ~/ 2,
    y: (image.height - side) ~/ 2,
    width: side,
    height: side,
  );
  if (side > 1000) square = img.copyResize(square, width: 1000, height: 1000);
  return img.encodeJpg(square, quality: 90);
}
