part of '../audio_handler.dart';

// OffBeat's songs and modes as audio_service and just_audio know them.

/// What the notification and lock screen show for [song].
MediaItem _toMediaItem(Song song) => MediaItem(
  id: song.path,
  title: song.title,
  artist: song.artist,
  album: song.album,
  duration: song.duration,
  artUri: switch (song.coverPath) {
    null => null,
    final cover when cover.startsWith('http') => Uri.parse(cover),
    final cover => Uri.file(cover),
  },
);

PlayerRepeatMode _toRepeatMode(LoopMode mode) => switch (mode) {
  LoopMode.off => PlayerRepeatMode.off,
  LoopMode.all => PlayerRepeatMode.all,
  LoopMode.one => PlayerRepeatMode.one,
};

LoopMode _toLoopMode(PlayerRepeatMode mode) => switch (mode) {
  PlayerRepeatMode.off => LoopMode.off,
  PlayerRepeatMode.all => LoopMode.all,
  PlayerRepeatMode.one => LoopMode.one,
};

bool _sameSongs(List<Song> a, List<Song> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].path != b[i].path) return false;
  }
  return true;
}
