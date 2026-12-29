import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offbeat/core/theme.dart';
import 'package:offbeat/providers/online_play_provider.dart';
import 'package:offbeat/providers/online_queue_provider.dart';
import 'package:offbeat/providers/player_provider.dart';
import 'package:offbeat/services/audio_handler.dart';
import 'package:offbeat/widgets/queue_sheet.dart';

class _Player implements OffBeatAudioHandler {
  @override
  Future<void> clearUpcoming() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

QueuedOnline _entry(String name, {bool next = false}) => QueuedOnline((
  url: name,
  title: name,
  channel: 'Someone',
  duration: null,
  thumbnail: null,
), next: next);

class _Queue extends OnlineQueue {
  @override
  List<QueuedOnline> build() => [_entry('One'), _entry('Two', next: true)];
}

class _Play extends OnlinePlay {
  @override
  OnlineState build() =>
      (wanted: null, progress: const {'One': 0.5}, ready: const {});
}

void main() {
  testWidgets('songs on their way show, and can be taken out', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(_Player()),
          queueProvider.overrideWithValue(
            const AsyncData((entries: [], index: null)),
          ),
          playerStateProvider.overrideWithValue(const AsyncLoading()),
          onlineQueueProvider.overrideWith(_Queue.new),
          onlinePlayProvider.overrideWith(_Play.new),
        ],
        child: MaterialApp(
          theme: AppTheme.build(
            skin: Skin.standard,
            brightness: Brightness.dark,
            accent: Colors.teal,
          ),
          home: const Scaffold(body: QueueView()),
        ),
      ),
    );
    expect(find.text('Queue · 2'), findsOneWidget);
    expect(find.text('Getting the song…'), findsOneWidget);
    expect(find.text('Next · Waiting'), findsOneWidget);

    for (final tile in find.byType(ListTile).evaluate()) {
      // As tall as a song that is there (SongTile).
      expect(tile.size!.height, 72);
    }

    await tester.tap(find.byTooltip('Remove from queue').first);
    await tester.pump();
    expect(find.text('One'), findsNothing);
    expect(find.text('Queue · 1'), findsOneWidget);

    await tester.tap(find.text('Clear upcoming'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Queue · 0'), findsOneWidget);
  });
}
