import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offbeat/core/theme.dart';
import 'package:offbeat/models/song.dart';
import 'package:offbeat/providers/database_provider.dart';
import 'package:offbeat/providers/download_provider.dart';
import 'package:offbeat/providers/library_provider.dart';
import 'package:offbeat/providers/online_play_provider.dart';
import 'package:offbeat/screens/library_screen.dart';
import 'package:offbeat/services/downloader.dart';
import 'package:offbeat/services/storage/database.dart';

class _Downloads extends Downloads {
  final asked = <String>[];

  @override
  Future<List<VideoResult>> search(String query) async {
    asked.add(query);
    return [
      (
        url: 'a',
        title: 'Video of $query',
        channel: 'Someone',
        duration: null,
        thumbnail: null,
      ),
    ];
  }
}

class _Online extends OnlinePlay {
  @override
  Future<void> prepare(List<VideoResult> videos) async {}
}

void main() {
  Future<_Downloads> open(WidgetTester tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    tester.view
      ..physicalSize = const Size(1400, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          allSongsProvider.overrideWithValue(
            const AsyncData([Song(path: '/m/1.mp3', title: 'Numb')]),
          ),
          downloadProvider.overrideWith(_Downloads.new),
          onlinePlayProvider.overrideWith(_Online.new),
        ],
        child: MaterialApp(
          theme: AppTheme.build(
            skin: Skin.standard,
            brightness: Brightness.dark,
            accent: Colors.teal,
          ),
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(LibraryScreen)),
    );
    return container.read(downloadProvider.notifier) as _Downloads;
  }

  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('YouTube is searched from the library, when asked', (
    tester,
  ) async {
    final downloads = await open(tester);
    expect(find.textContaining('Search YouTube'), findsNothing);

    await tester.enterText(find.byType(TextField), 'numb');
    await tester.pumpAndSettle();
    expect(downloads.asked, isEmpty);
    await tester.tap(find.text('Search YouTube for “numb”'));
    await tester.pumpAndSettle();
    expect(downloads.asked, ['numb']);
    expect(find.text('Video of numb'), findsOneWidget);
    // The library's own song is still there.
    expect(find.textContaining('Numb', findRichText: true), findsWidgets);

    await end(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('what the library lacks is searched once the typing stops', (
    tester,
  ) async {
    final downloads = await open(tester);
    Future<void> type(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump(const Duration(milliseconds: 500));
    }

    await type('fai');
    expect(find.text('Searching YouTube…'), findsOneWidget);
    await type('fain');
    await type('faint');
    expect(downloads.asked, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(downloads.asked, ['faint']);
    expect(find.text('Not in your library · from YouTube'), findsOneWidget);
    expect(find.text('Video of faint'), findsOneWidget);
    expect(find.text('No songs match'), findsNothing);

    // A song that's here: YouTube waits to be asked, here with Enter.
    await type('numb');
    await tester.pump(const Duration(seconds: 2));
    expect(downloads.asked, ['faint']);
    expect(find.text('Video of faint'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(downloads.asked, ['faint', 'numb']);
    expect(find.text('On YouTube'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // Ready for the next words.
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isTrue,
    );

    // Cleared before the wait is over: nothing is searched.
    await type('crawling');
    await type('');
    await tester.pump(const Duration(seconds: 2));
    expect(downloads.asked, ['faint', 'numb']);
    await end(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('fits a narrow window', (tester) async {
    await open(tester);
    tester.view.physicalSize = const Size(640, 900);
    await tester.enterText(find.byType(TextField), 'faint');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Video of faint'), findsOneWidget);
    expect(find.byTooltip('Add to queue'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await end(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('the phone searches YouTube too, without its keyboard after', (
    tester,
  ) async {
    final downloads = await open(tester);
    tester.view.physicalSize = const Size(384, 830);
    await tester.enterText(find.byType(TextField), 'numb');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(downloads.asked, ['numb']);
    expect(find.text('Video of numb'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isFalse,
    );
    expect(tester.takeException(), isNull);
    await end(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
