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
import 'package:offbeat/services/storage/database.dart';
import 'package:offbeat/widgets/lyrics_view.dart';
import 'package:offbeat/widgets/song_list.dart';

class _Online extends OnlinePlay {
  @override
  String? sourceOf(Song song) => song.isOnline ? 'https://song' : null;
}

class _Downloads extends Downloads {
  @override
  void add(String url, String title, {String? thumbnail, bool edit = false}) =>
      state = DownloadState(
        jobs: [DownloadJob(id: 0, url: url, title: title)],
      );
}

void main() {
  Future<void> pump(WidgetTester tester, Widget child) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          allSongsProvider.overrideWithValue(const AsyncData([])),
          onlinePlayProvider.overrideWith(_Online.new),
          downloadProvider.overrideWith(_Downloads.new),
        ],
        child: MaterialApp(
          theme: AppTheme.build(
            skin: Skin.standard,
            brightness: Brightness.dark,
            accent: Colors.teal,
          ),
          home: Scaffold(body: Center(child: child)),
        ),
      ),
    );
  }

  const online = Song(
    path: '/cache/${Song.onlineFolder}/x/Song.m4a',
    title: 'Song',
    artist: 'Someone',
  );
  const own = Song(path: '/Music/Song.m4a', title: 'Song', artist: 'Someone');
  const libraryOnly = [
    'Go to artist',
    'Edit tags & details',
    'Hide song',
    'Delete from device',
  ];

  testWidgets('an online song can be downloaded from its menu', (tester) async {
    await pump(tester, const SongMoreButton(song: online));
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Download'));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SongMoreButton)),
    );
    final job = container.read(downloadProvider).jobs.single;
    expect((job.url, job.title), ('https://song', 'Someone - Song'));
    // Only once.
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Downloading…'), findsOneWidget);
    expect(find.text('Download'), findsNothing);
    // The message goes by itself.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });

  for (final song in [online, own]) {
    final shown = song.isOnline ? findsNothing : findsOneWidget;
    final kind = song.isOnline ? 'an online song' : 'a library song';

    testWidgets('the menu of $kind', (tester) async {
      await pump(tester, SongMoreButton(song: song));
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Play next'), findsOneWidget);
      expect(find.text('Add to queue'), findsOneWidget);
      expect(find.byTooltip('Add to favorites'), shown);
      expect(find.textContaining(RegExp(r'^(Add to p|P)laylist$')), shown);
      for (final label in libraryOnly) {
        expect(find.text(label), shown, reason: label);
      }
    });

    testWidgets('no lyrics for $kind', (tester) async {
      await pump(tester, NoLyricsView(song: song));
      expect(find.text('Find lyrics'), shown);
      expect(find.text('Paste my own'), shown);
    });
  }
}
