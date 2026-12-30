part of '../audio_handler.dart';

// Work on any player: lining two up, moving the sound over, freeing one.

const _swapFadeStep = Duration(milliseconds: 60);

/// How far ahead of [_player] the second player is started, about the
/// time it takes to start making sound.
final _handOverLead = Duration(milliseconds: Platform.isWindows ? 20 : 120);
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
  for (var attempt = 0; ; attempt++) {
    if (!await _sounds(follower, going)) return false;
    final off = handOverOffset(leader.position, follower.position);
    // Still a little off after three: the crossover softens it.
    if (off == Duration.zero || attempt == 3) return true;
    // Moved already and still off: that much a seek takes.
    if (attempt > 0) {
      final lag = _seekLag + off;
      _seekLag = lag < Duration.zero || lag > _maxSeekLag ? Duration.zero : lag;
    }
    await follower.seek(follower.position + off + _seekLag);
  }
}

/// How late a player is after a seek, learned from the last one: on the
/// laptop always some 30 ms, which moving it again never made up for.
var _seekLag = Duration.zero;
const _maxSeekLag = Duration(milliseconds: 200);

/// How long a player may still be silent when its position already moves:
/// after a start or a seek that is only counted on. Moving the sound over
/// to it that soon was heard as a gap.
final _soundLag = Duration(milliseconds: Platform.isWindows ? 80 : 150);

/// Waits until sound comes out of [player]; false when it doesn't.
Future<bool> _sounds(AudioPlayer player, bool Function() going) async {
  final started = DateTime.now();
  var from = player.position;
  DateTime? moving;
  while (moving == null || DateTime.now().difference(moving) < _soundLag) {
    if (!going()) return false;
    if (DateTime.now().difference(started) > const Duration(seconds: 2)) {
      return false;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final at = player.position;
    final moves =
        player.playing &&
        player.processingState == ProcessingState.ready &&
        at > from;
    from = at;
    moving = moves ? moving ?? DateTime.now() : null;
  }
  return true;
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
