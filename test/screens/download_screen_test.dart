import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offbeat/core/theme.dart';
import 'package:offbeat/providers/database_provider.dart';
import 'package:offbeat/providers/download_provider.dart';
import 'package:offbeat/providers/library_provider.dart';
import 'package:offbeat/providers/online_play_provider.dart';
import 'package:offbeat/providers/online_queue_provider.dart';
import 'package:offbeat/providers/player_provider.dart';
import 'package:offbeat/screens/download_screen.dart';
import 'package:offbeat/services/downloader.dart';
import 'package:offbeat/services/storage/database.dart';

class _Downloads extends Downloads {
  @override
  Future<List<VideoResult>> search(String query) async => [_video(query)];

  final lookedUp = Completer<VideoResult>();

  @override
  Future<VideoResult> lookUp(String url) => lookedUp.future;

  @override
  void add(String url, String title, {String? thumbnail, bool edit = false}) =>
      state = DownloadState(
        jobs: [
          ...state.jobs,
          DownloadJob(id: state.jobs.length, url: url, title: title),
        ],
      );

  void show(DownloadJob job) => state = DownloadState(jobs: [job]);
}

VideoResult _video(String name) => (
  url: 'a',
  title: 'Found: $name',
  channel: 'Someone',
  duration: null,
  thumbnail: null,
);

class _Online extends OnlinePlay {
  @override
  OnlineState build() => (wanted: null, progress: const {}, ready: const {'a'});

  @override
  Future<void> prepare(List<VideoResult> videos) async {}

  final played = <String>[];

  @override
  Future<void> play(VideoResult video) async => played.add(video.url);
}

/// Songs asked for stay on their way.
class _Queue extends OnlineQueue {
  @override
  Future<void> add(VideoResult video, {bool next = false}) async =>
      state = [...state, QueuedOnline(video, next: next)];
}

void main() {
  late ProviderContainer container;

  Future<void> open(WidgetTester tester, {double width = 1500}) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    tester.view
      ..physicalSize = Size(width, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          allSongsProvider.overrideWithValue(const AsyncData([])),
          downloadProvider.overrideWith(_Downloads.new),
          onlinePlayProvider.overrideWith(_Online.new),
          onlineQueueProvider.overrideWith(_Queue.new),
          queueProvider.overrideWithValue(
            const AsyncData((entries: [], index: null)),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.build(
            skin: Skin.standard,
            brightness: Brightness.dark,
            accent: Colors.teal,
          ),
          home: const Text('Home'),
        ),
      ),
    );
    container = ProviderScope.containerOf(tester.element(find.text('Home')));
    Navigator.of(tester.element(find.text('Home')))
        .push(DownloadScreen.route());
    await tester.pumpAndSettle();
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.byTooltip('Go'));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('a click on what a search found plays it', (tester) async {
    await open(tester);
    await search(tester, 'song');
    expect(find.textContaining('Ready · '), findsOneWidget);
    await tester.tap(find.text('Found: song'));
    final online = container.read(onlinePlayProvider.notifier) as _Online;
    expect(online.played, ['a']);
  });

  testWidgets('a result goes in the queue with its button, once', (
    tester,
  ) async {
    await open(tester);
    await search(tester, 'song');
    await tester.tap(find.byTooltip('Add to queue'));
    await tester.pumpAndSettle();
    final queue = container.read(onlineQueueProvider);
    expect([for (final e in queue) (e.video.url, e.next)], [('a', false)]);
    expect(find.byTooltip('Add to queue'), findsNothing);
    expect(find.byTooltip('In the queue'), findsOneWidget);
    // A second click there doesn't play the row under it.
    await tester.tap(find.byTooltip('In the queue'));
    await tester.tap(find.byTooltip('Download'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Waiting to download'));
    await tester.pumpAndSettle();
    final online = container.read(onlinePlayProvider.notifier) as _Online;
    expect(online.played, isEmpty);
    // The message goes by itself.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });

  testWidgets('a download is ticked only once it is there', (tester) async {
    await open(tester);
    await search(tester, 'song');
    final downloads = container.read(downloadProvider.notifier) as _Downloads;
    const job = DownloadJob(id: 0, url: 'a', title: 'song');
    Finder tick() => find.byIcon(Icons.check_rounded);

    downloads.show(job.copyWith(progress: 0.4));
    await tester.pump();
    expect(find.byTooltip('Downloading 40%'), findsOneWidget);
    expect(tick(), findsNothing);

    downloads.show(job.copyWith(error: 'No.'));
    await tester.pump();
    expect(tick(), findsNothing);
    await tester.tap(find.byTooltip("Couldn't download. Try again"));
    await tester.pump();
    expect(downloads.state.jobs.single.waiting, isTrue);

    downloads.show(job.copyWith(progress: 1, file: 'song.m4a'));
    await tester.pump();
    expect(find.byTooltip('Downloaded'), findsOneWidget);
    expect(tick(), findsOneWidget);
  });

  testWidgets('a right click on the row opens its menu', (tester) async {
    await open(tester);
    await search(tester, 'song');
    await tester.tap(
      find.text('Found: song'),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play next'));
    await tester.pumpAndSettle();
    expect(container.read(onlineQueueProvider).single.next, isTrue);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });

  testWidgets('a link shows its song first, and downloads only when asked', (
    tester,
  ) async {
    await open(tester);
    await search(tester, 'https://youtu.be/x');
    expect(find.text('Looking up the link…'), findsOneWidget);
    expect(container.read(downloadProvider).jobs, isEmpty);
    // Without waiting for the preview.
    await tester.tap(find.byTooltip('Download'));
    await tester.pump();
    expect(container.read(downloadProvider).jobs.single.url, contains('youtu'));

    (container.read(downloadProvider.notifier) as _Downloads).lookedUp.complete(
      _video('link'),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Found: link'), findsOneWidget);
    // The same song, though its address is written another way.
    expect(find.byTooltip('Waiting to download'), findsOneWidget);
    expect(find.byTooltip('Download'), findsNothing);
  });

  testWidgets('a link that fails says so there', (tester) async {
    await open(tester);
    await search(tester, 'https://nope.example/x');
    (container.read(downloadProvider.notifier) as _Downloads).lookedUp
        .completeError(const DownloadException('Nobody there.'));
    await tester.pump();
    await tester.pump();
    expect(find.text("Couldn't open the link"), findsOneWidget);
    expect(find.text('Nobody there.'), findsOneWidget);
    expect(container.read(downloadProvider).jobs, isEmpty);
  });

  testWidgets('the results are still there after leaving the page', (
    tester,
  ) async {
    await open(tester);
    await search(tester, 'song');
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(find.text('Found: song'), findsNothing);
    Navigator.of(tester.element(find.text('Home')))
        .push(DownloadScreen.route());
    await tester.pumpAndSettle();
    expect(find.text('Found: song'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'song'), findsOneWidget);
  });

  testWidgets('a narrow window has a way back', (tester) async {
    await open(tester, width: 640);
    await search(tester, 'song');
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
  });
}
