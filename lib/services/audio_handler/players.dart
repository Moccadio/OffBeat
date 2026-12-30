part of '../audio_handler.dart';

// Work on any player: lining two up, moving the sound over, freeing one.

const _swapFadeStep = Duration(milliseconds: 60);

/// How far ahead of [_player] the second player is started, about the
/// time it takes to start making sound.
const _handOverLead = Duration(milliseconds: 120);
const _crossoverSteps = 8;
const _crossoverStep = Duration(milliseconds: 15);

/// Waits until [follower] plays and is within a few milliseconds of
/// [leader], moving it again if it started too far off. False when it
/// doesn't start, or [going] says the hand-over was called off meanwhile.
Future<bool> _lineUp(
  AudioPlayer follower,
  AudioPlayer leader,
  bool Function() going,
) async {
  for (var attempt = 0; attempt < 3; attempt++) {
    final started = DateTime.now();
    final from = follower.position;
    // Playing, and the position moving on: sound is coming out.
    while (!(follower.playing &&
        follower.processingState == ProcessingState.ready &&
        follower.position > from)) {
      if (!going()) return false;
      if (DateTime.now().difference(started) > const Duration(seconds: 2)) {
        return false;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final off = handOverOffset(leader.position, follower.position);
    if (off == Duration.zero) return true;
    await follower.seek(follower.position + off);
  }
  // Still a little off: the crossover softens it.
  return going();
}

/// Moves the sound from [from] to [to] in a short crossover.
Future<void> _crossover(AudioPlayer from, AudioPlayer to, double volume) async {
  for (var step = 1; step <= _crossoverSteps; step++) {
    final share = step / _crossoverSteps;
    await to.setVolume(volume * share);
    await from.setVolume(volume * (1 - share));
    await Future<void>.delayed(_crossoverStep);
  }
}

Future<void> _ramp(AudioPlayer player, double from, double to) async {
  for (var step = 1; step <= 5; step++) {
    await Future<void>.delayed(_swapFadeStep);
    await player.setVolume(from + (to - from) * step / 5);
  }
}

/// The equalizer's settings on the second player too, so the sound
/// doesn't change when the ending song moves over to it.
void _mirrorEffects(AudioPlayer tail) {
  final session = tail.androidAudioSessionId;
  if (session == null) return;
  mirrorEqualizer(session).ignore();
}

/// Frees a second player and its equalizer.
Future<void> _dispose(AudioPlayer player) async {
  if (Platform.isAndroid) {
    if (player.androidAudioSessionId case final session?) {
      releaseMirroredEqualizer(session).ignore();
    }
  }
  await player.dispose();
}

Future<void> _deleteQuietly(String path) async {
  try {
    await File(path).delete();
  } on FileSystemException {
    // Already gone, or still held a moment: the temp folder is swept.
  }
}
