part of '../audio_handler.dart';

/// How long before a song's end the player moves on, when the next song
/// has another sound.
const _endLead = Duration(milliseconds: 40);

/// Gives each song its own speed and pitch, set before it is heard.
extension _SongSound on OffBeatAudioHandler {
  void _startSound(String songPath) {
    final sound = soundFor?.call(songPath);
    if (sound == null) return;
    if (_endsEarly && _player.playing && !_jumping && _tail == null) {
      // The player got to the song by itself before [_songEnding] did (a
      // length that is off): from its start again, in its own sound.
      final song = currentSong;
      final late = _newSound(song);
      if (song != null && late != null) {
        unawaited(
          _quietly(
            () => _goInSound(song, late, () => _player.seek(Duration.zero)),
          ),
        );
        return;
      }
    }
    if (_player.speed != sound.speed) _player.setSpeed(sound.speed);
    if (_pitch != sound.pitch) {
      _pitch = sound.pitch;
      _pitchChanges.add(sound.pitch);
    }
  }

  /// Gives a song the player goes on to by itself its own speed and pitch.
  Future<void> _soundForLoad(NativePlayer mpv) async {
    final wasAhead = _soundAhead != null;
    _soundAhead = null;
    // Jumps and crossfades set the sound themselves.
    if (_jumping || _soundSet || _swappingFile || _tail != null) return;
    if (!_player.playing || !mayBeQueue(mpv, _player.sequence.length)) return;
    final index = int.tryParse(await mpv.getProperty('playlist-pos'));
    // The current one opened again keeps what it has, unless the next one's
    // sound was set already.
    if (index == null || (index == _player.currentIndex && !wasAhead)) return;
    final sound = _playerSound(_songAt(index));
    if (sound == null) return;
    _soundAhead = index;
    if (mpv.state.rate == sound.speed && mpv.state.pitch == sound.pitch) return;
    await mpvEqualizer.setSound(mpv, sound.speed, sound.pitch);
  }

  /// The player's speed and pitch for [song], less the pitch its file
  /// already has; null without a sound of its own to give.
  ({double speed, double pitch})? _playerSound(Song? song) {
    final sound = song == null ? null : soundFor?.call(song.path);
    if (song == null || sound == null) return null;
    final baked = _bakedPitch[_fileFor(song)] ?? 0;
    return (speed: sound.speed, pitch: semitonesToPitch(sound.pitch - baked));
  }

  /// [_playerSound] when it isn't what the player has now.
  ({double speed, double pitch})? _newSound(Song? song) {
    final sound = _playerSound(song);
    return sound == null ||
            (sound.speed == _player.speed && sound.pitch == _player.pitch)
        ? null
        : sound;
  }

  /// Gives the player [song]'s [sound], then lets it [go] there.
  Future<void> _goInSound(
    Song song,
    ({double speed, double pitch}) sound,
    Future<void> Function() go,
  ) async {
    _soundSet = true;
    try {
      if (_player.speed != sound.speed) await _player.setSpeed(sound.speed);
      if (_player.pitch != sound.pitch) await _player.setPitch(sound.pitch);
      final semitones = soundFor?.call(song.path).pitch;
      if (semitones != null && semitones != _pitch) {
        _pitch = semitones;
        _pitchChanges.add(semitones);
      }
      await go();
    } finally {
      _soundSet = false;
    }
  }

  /// Runs [change] in silence.
  Future<void> _quietly(Future<void> Function() change) async {
    _jumping = true;
    try {
      await _player.setVolume(0);
      await change();
    } finally {
      _jumping = false;
      await _player.setVolume(
        _volume * fadeVolume(_player.position, _player.duration, _fade),
      );
    }
  }

  /// The time left of the current song at its speed; null when unknown.
  Duration? get _left {
    final duration = _player.duration;
    return duration == null
        ? null
        : (duration - _player.position) * (1 / _player.speed);
  }

  void _planSongEnd() {
    _songEnd?.cancel();
    _songEnd = null;
    final left = _left;
    if (left == null || !_player.playing) return;
    final wait = left - _endLead;
    _songEnd = Timer(wait.isNegative ? Duration.zero : wait, _songEnding);
  }

  /// Moves on to a next song of another sound a moment before the player
  /// would, with that sound set.
  Future<void> _songEnding() async {
    final left = _left;
    if (left == null || !_player.playing) return;
    // Slept through or paused meanwhile: not there yet.
    if (left > _endLead * 3) return _planSongEnd();
    if (_jumping ||
        _tail != null ||
        _swappingFile ||
        // The sleep timer stops at this song's end.
        _onSongEnd != null ||
        _player.loopMode == LoopMode.one) {
      return;
    }
    final next = _player.nextIndex;
    if (next == null) return;
    final song = _songAt(next);
    final sound = _newSound(song);
    if (song == null || sound == null) return;
    await _quietly(
      () => _goInSound(
        song,
        sound,
        () => _player.seek(Duration.zero, index: next),
      ),
    );
  }

  /// The new song's sound, when the current song is another than before;
  /// says whether it is.
  bool _songMayHaveChanged() {
    final song = currentSong;
    if (song != null) _played = heard(_played, song.path, songs);
    final changed = song != null && song.path != _soundSong;
    if (changed) {
      // mpv opened another file: the added tracks went with the old one.
      _trackOf = null;
      _trackFile = null;
      _trackIds.clear();
      if (_live.isNotEmpty) {
        // The song before was still being made: that is over.
        _live.clear();
        _readFarAhead().ignore();
      }
      _soundSong = song.path;
      _startSound(song.path);
    }
    _applyPitch();
    return changed;
  }

  /// Sets the player's pitch to what the playing file still lacks.
  Future<void> _applyPitch() {
    if (_soundSet) return Future.value();
    if (_soundAhead != null) {
      if (_soundAhead != _player.currentIndex) return Future.value();
      _soundAhead = null;
    }
    final baked = _bakedPitch[_fileAt(_player.currentIndex)] ?? 0;
    final pitch = semitonesToPitch(_pitch - baked);
    // Setting it again while a queue loads hangs mpv on Windows.
    if (_player.pitch == pitch) return Future.value();
    return _player.setPitch(pitch);
  }
}
