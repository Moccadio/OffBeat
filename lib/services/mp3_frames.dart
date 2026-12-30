import 'dart:io';
import 'dart:typed_data';

/// The header of one MP3 frame: how many bytes and samples it takes, its
/// samples per second, and [kind], the bits every frame of a file shares.
typedef Mp3Frame = ({int size, int samples, int rate, int kind, bool mono});

const _rates = [44100, 48000, 32000];

/// kbps by bitrate index, for MPEG-1 layer 1, 2 and 3, then for MPEG-2 and
/// 2.5 layer 1, and layer 2 and 3.
const _kbps = [
  [0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448],
  [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384],
  [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320],
  [0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256],
  [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
];

/// The MP3 frame whose header is at [at] in [bytes], or null.
Mp3Frame? mp3FrameAt(Uint8List bytes, int at) {
  if (at < 0 || at + 4 > bytes.length) return null;
  final b1 = bytes[at + 1], b2 = bytes[at + 2];
  if (bytes[at] != 0xFF || b1 & 0xE0 != 0xE0) return null;
  final version = b1 >> 3 & 3; // 3: MPEG-1, 2: MPEG-2, 0: MPEG-2.5
  final layer = 4 - (b1 >> 1 & 3);
  final bitrate = b2 >> 4;
  final rateIndex = b2 >> 2 & 3;
  if (version == 1 || layer == 4 || rateIndex == 3) return null;
  if (bitrate == 0 || bitrate == 15) return null;
  final first = version == 3;
  final row = first ? layer - 1 : (layer == 1 ? 3 : 4);
  final bits = _kbps[row][bitrate] * 1000;
  final rate = _rates[rateIndex] ~/ (first ? 1 : (version == 2 ? 2 : 4));
  final padding = b2 >> 1 & 1;
  final samples = switch (layer) {
    1 => 384,
    2 => 1152,
    _ => first ? 1152 : 576,
  };
  return (
    size: layer == 1
        ? (12 * bits ~/ rate + padding) * 4
        : samples ~/ 8 * bits ~/ rate + padding,
    samples: samples,
    rate: rate,
    kind: (b1 & 0xFE) << 8 | b2 & 0x0C,
    mono: bytes[at + 3] >> 6 == 3,
  );
}

/// Where the first frame in [bytes] starts, or null. The next one has to
/// follow right behind it: the few bits that mark a frame turn up in any
/// file by chance.
int? firstMp3Frame(Uint8List bytes) {
  for (var i = 0; i + 4 <= bytes.length; i++) {
    final frame = mp3FrameAt(bytes, i);
    if (frame != null && mp3FrameAt(bytes, i + frame.size)?.kind == frame.kind) {
      return i;
    }
  }
  return null;
}

/// Moves [file] past the ID3 tags at its start (some editors put a new one
/// in front of the old).
void skipId3(RandomAccessFile file) {
  var at = 0;
  file.setPositionSync(0);
  while (true) {
    final head = file.readSync(10);
    if (head.length < 10 || String.fromCharCodes(head, 0, 3) != 'ID3') break;
    at +=
        10 +
        (head[6] << 21 | head[7] << 14 | head[8] << 7 | head[9]) +
        (head[3] == 4 && head[5] & 0x10 != 0 ? 10 : 0); // footer
    file.setPositionSync(at);
  }
  file.setPositionSync(at);
}

/// How long the MP3 at [path] lasts, from the number of frames its encoder
/// wrote in the first one ("Xing", "Info" or "VBRI"). Null when it isn't
/// there: the length then has to come from the tag or the file's size.
Duration? mp3Length(String path) {
  final file = File(path).openSync();
  try {
    skipId3(file);
    final bytes = file.readSync(16384);
    final start = firstMp3Frame(bytes);
    if (start == null) return null;
    final frame = mp3FrameAt(bytes, start)!;
    final data = ByteData.sublistView(bytes);
    bool says(String word, int at) =>
        at + 18 <= bytes.length &&
        String.fromCharCodes(bytes, at, at + 4) == word;

    final first = frame.kind >> 8 & 0x18 == 0x18; // MPEG-1
    final side = first ? (frame.mono ? 17 : 32) : (frame.mono ? 9 : 17);
    final xing = start + 4 + side;
    final vbri = start + 4 + 32;
    final int count;
    if ((says('Xing', xing) || says('Info', xing)) &&
        data.getUint32(xing + 4) & 1 == 1) {
      count = data.getUint32(xing + 8);
    } else if (says('VBRI', vbri)) {
      count = data.getUint32(vbri + 14);
    } else {
      return null;
    }
    if (count == 0) return null;
    return Duration(
      milliseconds: count * frame.samples * 1000 ~/ frame.rate,
    );
  } finally {
    file.closeSync();
  }
}
