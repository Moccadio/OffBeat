import 'package:flutter/widgets.dart';

import 'player_shortcuts.dart' show pagesNavigatorKey;

final _guards = <LeaveGuard>[];
bool _asking = false;

/// A page with work that would be lost when it closes. Its own Back button
/// asks by itself; this is for ways out that close every open page at once,
/// like the sidebar (see [closePages]).
mixin LeaveGuard<T extends StatefulWidget> on State<T> {
  /// Whether the page may close; asks first when that loses something.
  Future<bool> mayLeave();

  @override
  void initState() {
    super.initState();
    _guards.add(this);
  }

  @override
  void dispose() {
    _guards.remove(this);
    super.dispose();
  }
}

/// Closes all pages opened from a tab, first asking those that would lose
/// something, from the top one down. False when they stay open: the answer
/// was no, or a question is still open.
Future<bool> closePages() async {
  if (_asking) return false;
  _asking = true;
  try {
    for (final page in _guards.reversed.toList()) {
      // One already sliding away has had its answer; one over the whole
      // window (from Now Playing) stays open anyway.
      if (!page.mounted ||
          !(ModalRoute.of(page.context)?.isActive ?? false) ||
          Navigator.of(page.context) != pagesNavigatorKey.currentState) {
        continue;
      }
      if (!await page.mayLeave()) return false;
    }
    pagesNavigatorKey.currentState?.popUntil((route) => route.isFirst);
    return true;
  } finally {
    _asking = false;
  }
}
