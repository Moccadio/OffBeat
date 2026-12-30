import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:offbeat/services/library_scanner.dart';
import 'package:offbeat/services/mp3_frames.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('offbeat_mp3'));
  tearDown(() => dir.deleteSync(recursive: true));

  Uint8List frame([Map<int, List<int>> at = const {}]) {
    final bytes = Uint8List(417)..setAll(0, [0xFF, 0xFB, 0x90, 0x64]);
    at.forEach(bytes.setAll);
    return bytes;
  }

  /// A tag that says the song lasts [ms].
  List<int> tlen(String ms) => [
    ...[0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, 11 + ms.length],
    ...[...'TLEN'.codeUnits, 0, 0, 0, 1 + ms.length, 0, 0, 0],
    ...ms.codeUnits,
  ];

  String file(List<int> bytes) {
    final path = p.join(dir.path, 'a.mp3');
    File(path).writeAsBytesSync(bytes);
    return path;
  }

  test('reads a frame header', () {
    final read = mp3FrameAt(frame(), 0)!;
    expect(read.size, 417);
    expect(read.samples, 1152);
    expect(read.rate, 44100);
    expect(mp3FrameAt(Uint8List.fromList([0xFF, 0xFB, 0xF0, 0]), 0), isNull);
    expect(mp3FrameAt(Uint8List.fromList([0xFF, 0xFB]), 0), isNull);
  });

  for (final (name, at) in [('Xing', 36), ('Info', 36), ('VBRI', 36)]) {
    test('the frames counted in $name win over the length tag', () {
      const frames = [0, 0, 0x08, 0xFB]; // 2299 frames: 60 s
      final head = name == 'VBRI'
          ? frame({at: name.codeUnits, at + 14: frames})
          : frame({
              at: name.codeUnits,
              at + 4: [0, 0, 0, 1],
              at + 8: frames,
            });
      final path = file([...tlen('202000'), ...head, ...frame()]);
      expect(mp3Length(path)!.inSeconds, 60);
      expect(LibraryScanner.readSong(path).duration!.inSeconds, 60);
    });
  }

  test('without a count, the tag is all there is', () {
    final path = file([...tlen('202000'), ...frame(), ...frame()]);
    expect(mp3Length(path), isNull);
    expect(LibraryScanner.readSong(path).duration!.inSeconds, 202);
  });

  test('a cut-off or empty file has no length', () {
    expect(mp3Length(file([])), isNull);
    expect(mp3Length(file([0x49, 0x44, 0x33, 3, 0, 0, 127, 127])), isNull);
    expect(mp3Length(file(tlen('5'))), isNull);
    expect(mp3Length(file(frame({36: 'Xing'.codeUnits}))), isNull);
  });
}
