part of '../audio_handler.dart';

/// The ending song fading out on a second player under the next one.
extension _Crossfade on OffBeatAudioHandler {
  /// Hands the ending song to a second player at the same spot, so it can
  /// fade out there while [_player] moves on and fades the next song in.
  ///
  /// The second player starts silent and is lined up with [_player] before
  /// the sound moves over, in a short crossover: muting [_player] the moment
  /// the other was told to play left a gap of about 80 ms (heard as a
  /// click), as a player takes a while to make sound.
  Future<void> _crossfade() async {
    final index = _player.currentIndex;
    if (index == null) return;
    final ending = _song(_player.sequence[index]);
    // Its own player, which mustn't take the audio focus from the main one.
    final tail = _tail = AudioPlayer(handleAudioSessionActivation: false);
    _handingOver = true;
    // By the clock, not by what the tail tells: on the laptop a player says
    // it is done while its last second is still to be heard. Ending it then
    // left a hole before the next song had faded in.
    final heard = Stopwatch();
    final Duration left;
    try {
      // The very file playing (a swap may be waiting for the song's end),
      // at the same speed and pitch: the song mustn't change as it ends.
      await tail.setAudioSource(
        AudioSource.file(_fileAt(index) ?? _fileFor(ending), tag: ending),
      );
      await tail.setSpeed(_player.speed);
      await tail.setPitch(_player.pitch);
      await tail.setVolume(0);
      if (Platform.isAndroid) _mirrorEffects(tail);
      await tail.seek(_player.position + _handOverLead);
      if (_tail != tail || !_player.playing) {
        await _endTail(tail);
        return;
      }
      tail.play();
      if (!await _lineUp(
        tail,
        _player,
        () => _tail == tail && _player.playing,
      )) {
        await _endTail(tail);
        return;
      }
      heard.start();
      left = (tail.duration ?? Duration.zero) - tail.position;
      await _crossover(_player, tail, _player.volume);
      // The next song starts silent and fades in with its position.
      final next = _songAt(_player.nextIndex);
      final sound = _newSound(next);
      if (next != null && sound != null) {
        await _goInSound(next, sound, _player.seekToNext);
      } else {
        await _player.seekToNext();
      }
    } catch (_) {
      // Can't overlap (e.g. the file went away): the plain fade carries on.
      await _endTail(tail);
      return;
    } finally {
      _handingOver = false;
    }
    final fade = _fade;
    final speed = tail.speed;
    Timer.periodic(const Duration(milliseconds: 30), (timer) {
      if (_tail != tail) return timer.cancel();
      final rest = left - heard.elapsed * speed;
      final share = fade == Duration.zero
          ? 0.0
          : (rest.inMilliseconds / fade.inMilliseconds).clamp(0.0, 1.0);
      if (share <= 0.01) {
        timer.cancel();
        _endTail(tail);
      } else {
        tail.setVolume(_volume * evenFade(share, cubed: Platform.isWindows));
      }
    });
  }

  /// Stops and frees the fading-out player.
  Future<void> _endTail([AudioPlayer? which]) async {
    final tail = which ?? _tail;
    if (tail == null) return;
    if (_tail == tail) _tail = null;
    await _dispose(tail);
  }
}
