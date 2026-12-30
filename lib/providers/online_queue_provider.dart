import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/problem_log.dart';
import '../models/song.dart';
import '../services/downloader.dart';
import 'online_play_provider.dart';
import 'player_provider.dart';

/// A search result asked for in the queue and still being fetched.
class QueuedOnline {
  QueuedOnline(this.video, {required this.next});

  final VideoResult video;

  /// Asked for with Play next: goes in right after the playing song, not at
  /// the end.
  final bool next;
}

/// The songs on their way into the queue, in the order they were asked for.
/// Each is fetched straight away, so it is there when its turn comes; the
/// player's own queue only gets songs it can play.
final onlineQueueProvider = NotifierProvider<OnlineQueue, List<QueuedOnline>>(
  OnlineQueue.new,
);

class OnlineQueue extends Notifier<List<QueuedOnline>> {
  /// The end of the line: songs go in one after another, in order, also
  /// when a later one is fetched first.
  Future<void> _last = Future.value();

  @override
  List<QueuedOnline> build() => const [];

  bool _waits(QueuedOnline entry) => ref.mounted && state.contains(entry);

  /// Fetches [video] and puts it at the end of the queue, or with [next]
  /// after the playing song. When the queue ran out meanwhile, it plays.
  /// Throws when it can't be fetched; the songs after it still go in.
  Future<void> add(VideoResult video, {bool next = false}) async {
    final entry = QueuedOnline(video, next: next);
    state = [...state, entry];
    final online = ref.read(onlinePlayProvider.notifier);
    final fetched = online.hold(video.url);
    // Failing is told below, when its turn comes.
    fetched.ignore();
    final before = _last;
    final done = Completer<void>();
    if (!next) _last = done.future;
    try {
      final Song? song;
      try {
        song = await fetched;
      } catch (error) {
        if (!_waits(entry)) return;
        await logProblem('Queueing ${video.url}', error);
        rethrow;
      }
      if (!next) await before;
      // A song just asked for with Play starts the queue these go in.
      await online.playStarted;
      if (song == null || !_waits(entry)) return;
      await ref.read(audioHandlerProvider).addAndGoOn(song, next: next);
    } finally {
      if (_waits(entry)) _drop(entry);
      done.complete();
    }
  }

  /// Takes [entry] out again before it is fetched.
  void remove(QueuedOnline entry) {
    if (state.contains(entry)) _drop(entry);
  }

  void clear() => state.forEach(remove);

  void _drop(QueuedOnline entry) {
    state = [
      for (final other in state)
        if (other != entry) other,
    ];
    ref.read(onlinePlayProvider.notifier).release(entry.video.url);
  }
}
