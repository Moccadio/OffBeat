import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offbeat/providers/power_provider.dart';
import 'package:offbeat/providers/update_provider.dart';
import 'package:offbeat/widgets/update_dialog.dart';

class _FailedUpdate extends UpdateNotifier {
  @override
  UpdateState build() => UpdateState(
    newer: (
      version: '9.0.0',
      notes: List.filled(20, '- One more thing').join('\n'),
      file: (name: 'a.apk', url: '', bytes: 30 << 20, sha256: ''),
    ),
    trouble:
        "Couldn't get the update. The download didn't match its "
        "published checksum, so it wasn't kept. Try again.",
  );

  @override
  Future<void> later() async {}
}

class _Found extends UpdateNotifier {
  @override
  UpdateState build() => const UpdateState();

  void find(String version) =>
      state = UpdateState(newer: (version: version, notes: '', file: null));

  @override
  Future<void> later() async {}
}

void main() {
  testWidgets('while music plays, a new version is a short message, once', (
    tester,
  ) async {
    late WidgetRef ref;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          updateProvider.overrideWith(_Found.new),
          playingProvider.overrideWithValue(true),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, r, _) {
                ref = r;
                listenForUpdates(context, r);
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    );
    final notifier = ref.read(updateProvider.notifier) as _Found;
    notifier.find('9.0.1');
    await tester.pumpAndSettle();
    expect(find.text('OffBeat 9.0.1 is available'), findsOneWidget);
    expect(find.text('Later'), findsNothing);

    // It leaves by itself, and coming back to the app doesn't repeat it.
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    notifier.find('9.0.1');
    await tester.pumpAndSettle();
    expect(find.text('OffBeat 9.0.1 is available'), findsNothing);

    // The next version is news again; See opens the pop-up.
    notifier.find('9.0.2');
    await tester.pumpAndSettle();
    await tester.tap(find.text('See'));
    await tester.pumpAndSettle();
    expect(find.text('Later'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
  });

  testWidgets('every button stays in reach on a small screen with big text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 600);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [updateProvider.overrideWith(_FailedUpdate.new)],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => showUpdate(context, ref),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final button in ['Try again', 'Open its page', 'Later']) {
      expect(find.text(button).hitTestable(), findsOneWidget);
    }
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(find.text('Try again'), findsNothing);
  });
}
