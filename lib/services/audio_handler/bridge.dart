part of '../audio_handler.dart';

/// A second player that sounds while the main one reopens a song's file.
extension _Bridge on OffBeatAudioHandler {
  /// Starts a second player on [file] at [_player]'s spot and moves the
  /// sound over to it, so a save is heard without a break: [copy] plays a
  /// copy, as the file itself is about to be rewritten. Null when it can't.
  Future<({AudioPlayer player, String? copy})?> _startBridge(
    String file, {
    required bool copy,
  }) async {
    final player = AudioPlayer(handleAudioSessionActivation: false);
    final song = currentSong;
    bool going() => _player.playing && currentSong == song;
    String? copied;
    try {
      if (copy) {
        copied = p.join(
          Directory.systemTemp.path,
          'offbeat-${DateTime.now().microsecondsSinceEpoch}'
          '${p.extension(file)}',
        );
        await File(file).copy(copied);
      }
      await player.setAudioSource(AudioSource.file(copied ?? file));
      await player.setSpeed(_player.speed);
      await player.setPitch(_player.pitch);
      await player.setVolume(0);
      if (Platform.isAndroid) _mirrorEffects(player);
      await player.seek(_player.position + _handOverLead);
      player.play();
      if (!await _lineUp(player, _player, going) || !going()) {
        throw StateError('The bridge player did not start');
      }
      // From here on Next waits; until now it simply calls this off.
      _bridge = player;
      _bridgeHurried = false;
      _bridgeOver = Completer();
      await _crossover(_player, player, _player.volume);
      return (player: player, copy: copied);
    } catch (_) {
      await _player.setVolume(_volume);
      await _dispose(player);
      if (copied != null) await _deleteQuietly(copied);
      return null;
    }
  }

  /// Plays the reopened song on [_player] again from where [bridge] is,
  /// with [track] added again, and moves the sound back to it.
  Future<void> _endBridge(
    ({AudioPlayer player, String? copy}) bridge,
    int index,
    String? track,
  ) async {
    final other = bridge.player;
    try {
      final volume = other.volume;
      await _player.setVolume(0);
      if (!other.playing) {
        // Paused meanwhile: it stays so, where the sound stopped.
        await _player.seek(other.position, index: index);
        await _player.setVolume(volume);
        return;
      }
      await _player.seek(other.position + _handOverLead, index: index);
      // Paused during that seek.
      if (other.playing) unawaited(_player.play());
      if (track != null) {
        await _player.processingStateStream
            .firstWhere((state) => state == ProcessingState.ready)
            .timeout(const Duration(seconds: 2));
        final mpv = queuePlayer(_player.sequence.length, index);
        if (mpv != null) {
          final source = _player.sequence[index];
          await _switchTrack(mpv, source, _fileAt(index)!, track);
        }
      }
      await _backFrom(other, volume);
    } catch (_) {
      // Not lined up: the song still plays on, a little off for a moment.
      await _player.setVolume(_volume);
    } finally {
      await _dropBridge(bridge);
    }
  }

  /// Moves the sound from the bridge player [other] back to [_player].
  Future<void> _backFrom(AudioPlayer other, double volume) async {
    await _lineUp(_player, other, () => other.playing && !_bridgeHurried);
    await _crossover(other, _player, volume);
  }

  /// Ends [bridge] and lets waiting jumps go on; nothing when it was ended.
  Future<void> _dropBridge(({AudioPlayer player, String? copy}) bridge) async {
    if (_bridge != bridge.player) return;
    _bridge = null;
    _bridgeOver?.complete();
    _bridgeOver = null;
    await _dispose(bridge.player);
    if (bridge.copy case final copy?) await _deleteQuietly(copy);
  }
}
