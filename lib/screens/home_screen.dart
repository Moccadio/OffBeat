import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/layout.dart';
import '../core/theme.dart';
import '../models/playlist.dart';
import '../providers/download_provider.dart';
import '../providers/karaoke_provider.dart';
import '../providers/natural_vocals_provider.dart';
import '../providers/layout_provider.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/playlist_provider.dart';
import '../services/audio_permission.dart';
import '../services/lyrics_loader.dart';
import '../widgets/cover_art.dart';
import '../widgets/empty_state.dart';
import '../widgets/floating_tabs.dart';
import '../widgets/glass.dart';
import '../widgets/mini_player.dart';
import '../widgets/leave_guard.dart';
import '../widgets/lyrics_view.dart';
import '../widgets/now_playing_view.dart';
import '../widgets/player_controls.dart';
import '../widgets/player_shortcuts.dart';
import '../widgets/problem_details.dart';
import '../widgets/queue_sheet.dart';
import '../widgets/sleep_timer_button.dart';
import '../widgets/song_list.dart';
import '../widgets/song_swap.dart';
import '../widgets/song_tile.dart';
import '../widgets/sound_sheet.dart';
import '../widgets/sync_status.dart';
import '../widgets/update_dialog.dart';
import '../widgets/volume_control.dart';
import 'download_screen.dart';
import 'edit_song_screen.dart';
import 'favorites_screen.dart';
import 'home_tab.dart';
import 'library_screen.dart';
import 'now_playing_screen.dart';
import 'playlist_detail_screen.dart';
import 'playlists_screen.dart';
import 'settings_screen.dart';
import '../widgets/toast.dart';

part 'home/narrow_layout.dart';
part 'home/tab_pages.dart';
part 'home/wide_layout.dart';

/// App shell: the tabs plus navigation and player. Phones get a bottom bar
/// and mini player; wide windows a sidebar and a Now Playing panel.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _tab = 0;

  static const _libraryTab = 1;
  static const _playlistsTab = 3;

  static const _tabs = [
    (
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
      label: 'Home',
      screen: HomeTab(),
    ),
    (
      icon: Icons.library_music_outlined,
      selectedIcon: Icons.library_music_rounded,
      label: 'Library',
      screen: LibraryScreen(),
    ),
    (
      icon: Icons.favorite_border_rounded,
      selectedIcon: Icons.favorite_rounded,
      label: 'Favorites',
      screen: FavoritesScreen(),
    ),
    (
      icon: Icons.queue_music_outlined,
      selectedIcon: Icons.queue_music_rounded,
      label: 'Playlists',
      screen: PlaylistsScreen(),
    ),
    (
      icon: Icons.settings_outlined,
      selectedIcon: Icons.settings_rounded,
      label: 'Settings',
      screen: SettingsScreen(),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    // The background providers run in BackgroundWork (app.dart).
    _listenForMessages();
    listenForUpdates(context, ref);
    // Ctrl+F jumps to the library, which then opens its search field.
    ref.listen(searchRequestProvider, (_, _) => _selectTab(_libraryTab));
    // A finished download to edit (Download & edit, or the setting): opens
    // where pages open on the laptop.
    ref.listen(downloadToEditProvider, (_, song) {
      if (song == null) return;
      ref.read(downloadToEditProvider.notifier).set(null);
      _content.currentState?.push(EditSongScreen.route(song));
    });

    // The phone has no Download page to see a failure on, and the song's row
    // in the search is often gone by then.
    if (Platform.isAndroid) {
      ref.listen(downloadProvider, (before, now) {
        final known = {
          for (final job in before?.jobs ?? const <DownloadJob>[])
            if (job.failed) job.id,
        };
        for (final job in now.jobs) {
          if (!job.failed || known.contains(job.id)) continue;
          showToast(
            ScaffoldMessenger.of(context),
            '"${job.title}": ${job.error}',
          );
        }
      });
    }

    // On a phone the tabs also follow a swipe, except while songs are
    // being selected (a stray swipe would lose the selection).
    final swipe =
        MediaQuery.sizeOf(context).width <= wideLayoutWidth &&
        !ref.watch(selectingSongsProvider);
    final tabs = _TabFade(
      // Keeps each tab's scroll and search when a turned phone or a resized
      // window switches between the two layouts.
      key: _tabsKey,
      index: _tab,
      fade: _tappedTab,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          // The pages themselves, not the lists and shelves inside them.
          if (notification.depth == 0 &&
              notification.metrics.axis == Axis.horizontal) {
            if (notification is ScrollStartNotification &&
                notification.dragDetails != null) {
              setState(() => _swiping = true);
            } else if (notification is ScrollEndNotification && _swiping) {
              setState(() => _swiping = false);
            }
          }
          return false;
        },
        child: PageView(
          controller: _pages,
          physics: swipe
              ? const PageScrollPhysics()
              : const NeverScrollableScrollPhysics(),
          onPageChanged: (index) {
            if (index == _tab) return;
            setState(() {
              _tab = index;
              _folded = false;
              _tappedTab = false;
            });
          },
          children: [for (final tab in _tabs) _KeepAlive(child: tab.screen)],
        ),
      ),
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: LayoutBuilder(
        builder: (context, constraints) =>
            constraints.maxWidth > wideLayoutWidth
            // A phone on its side is too short for the playlists, so it gets
            // the slim icon-only sidebar.
            ? _buildWide(
                tabs,
                extendedRail:
                    constraints.maxWidth > 1100 && constraints.maxHeight > 560,
              )
            // Over the whole phone layout, so a page covers the tab bar
            // and mini player as before.
            : _withPages(_buildNarrow(tabs)),
      ),
    );
  }

  /// [base] with the pages opened from a tab on top of it. The same
  /// navigator in both layouts (the key moves it, pages and all), so a
  /// window snapped narrow or a phone turned upright keeps an open page,
  /// and the edits typed into it, instead of closing it.
  Widget _withPages(Widget base) => NavigatorPopHandler<Object?>(
    // Back closes an opened page before leaving the app.
    onPopWithResult: (_) => _content.currentState?.maybePop(),
    child: Navigator(
      key: _content,
      pages: [MaterialPage(key: const ValueKey('tabs'), child: base)],
      onDidRemovePage: (_) {},
    ),
  );

  /// When Back last asked to be pressed again to leave.
  DateTime? _backAt;

  /// Back on the main screen: steps back instead of closing the app at
  /// once. Other screens on top (a selection, a page in the laptop layout)
  /// handle Back first.
  void _back() {
    if (ref.read(selectingSongsProvider)) return;
    if (_content.currentState?.canPop() ?? false) return;
    if (_tab != 0) {
      _selectTab(0);
      return;
    }
    final now = DateTime.now();
    final last = _backAt;
    if (last != null && now.difference(last) < _exitWindow) {
      SystemNavigator.pop();
      return;
    }
    _backAt = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(toast('Press back again to exit', duration: _exitWindow));
  }

  static const _exitWindow = Duration(seconds: 2);

  /// Whether the phone's tab bar is folded into one slim pill.
  bool _folded = false;

  /// The way the list is being scrolled, and how far, in pixels, since it
  /// started going that way.
  ScrollDirection _scrollDirection = ScrollDirection.idle;
  ScrollDirection _lastWay = ScrollDirection.idle;
  double _scrolled = 0;

  /// Whether a mouse wheel scrolls, rather than a finger or touchpad.
  bool _byWheel = false;

  /// Laptops, wide windows and phones on their side, laid out like desktop
  /// music apps: sidebar on the left, a player bar along the bottom, and
  /// lyrics or the queue on the right when asked for. Pages opened from a
  /// tab open between the sidebar and the bar, so both stay in reach.
  Widget _buildWide(Widget tabs, {required bool extendedRail}) {
    final theme = Theme.of(context);
    final width = MediaQuery.sizeOf(context).width;
    // Messages float in the bottom right corner, where Windows shows its
    // own, just above the player bar (about 88 high) instead of over it.
    return Theme(
      data: theme.copyWith(
        snackBarTheme: theme.snackBarTheme.copyWith(
          insetPadding: EdgeInsets.fromLTRB(
            (width - 400 - 16).clamp(16, width),
            0,
            16,
            100,
          ),
        ),
      ),
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    // A shade darker than the page, like the player bar.
                    Material(
                      color: context.colors.surfaceContainerLowest,
                      child: _Sidebar(
                        extended: extendedRail,
                        selected: _tab,
                        downloadOpen: _downloadOpen,
                        onSelect: _selectTab,
                        // Lights Playlists, not the tab it was opened over.
                        onOpenPlaylist: (id) async {
                          if (!await _selectTab(_playlistsTab)) return;
                          _content.currentState?.push(
                            PlaylistDetailScreen.route(id),
                          );
                        },
                        onOpenDownload: _openDownload,
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: _withPages(tabs)),
                    // Lyrics or queue slide in from the right edge.
                    AnimatedSwitcher(
                      duration: context.motion(
                        const Duration(milliseconds: 260),
                      ),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, animation) => SizeTransition(
                        sizeFactor: animation,
                        axis: Axis.horizontal,
                        alignment: AlignmentDirectional.centerStart,
                        child: FadeTransition(opacity: animation, child: child),
                      ),
                      child: switch (ref.watch(sidePanelProvider)) {
                        final panel? => Row(
                          key: ValueKey(panel),
                          children: [
                            const VerticalDivider(width: 1),
                            SizedBox(
                              width: 340,
                              child: _SidePanel(
                                panel: panel,
                                onClose: ref
                                    .read(sidePanelProvider.notifier)
                                    .close,
                              ),
                            ),
                          ],
                        ),
                        null => const SizedBox.shrink(),
                      },
                    ),
                  ],
                ),
              ),
              _PlayerBar(
                panel: ref.watch(sidePanelProvider),
                onPanel: ref.read(sidePanelProvider.notifier).toggle,
              ),
            ],
          ),
        ),
      ),
    );
  }

  final _tabsKey = GlobalKey();

  /// Pages opened from a tab, in the laptop layout.
  GlobalKey<NavigatorState> get _content => pagesNavigatorKey;

  /// The Download page is open (laptop): the sidebar lights it, not the
  /// tab it was opened over.
  bool _downloadOpen = false;

  Future<void> _openDownload() async {
    final navigator = _content.currentState;
    if (_downloadOpen || navigator == null) return;
    if (!await closePages() || !mounted || _downloadOpen) return;
    setState(() => _downloadOpen = true);
    await navigator.push(DownloadScreen.route());
    if (mounted) setState(() => _downloadOpen = false);
  }

  /// setState, for the layout in home/narrow_layout.dart.
  void _update(VoidCallback change) => setState(change);

  /// Goes to the tab at [index] itself, from any page opened on top of it.
  /// False when a page there stays open.
  Future<bool> _selectTab(int index) async {
    if (!await closePages() || !mounted) return false;
    setState(() {
      _tab = index;
      _folded = false;
      _tappedTab = true;
    });
    // A tap goes straight there (with a fade), not past every tab between.
    if (_pages.hasClients) _pages.jumpToPage(index);
    return true;
  }

  late final _pages = PageController(initialPage: _tab);

  /// While a finger drags the tabs, so the tab bar's highlight follows it.
  bool _swiping = false;

  /// The tab changed by a tap (fades in) rather than a swipe (slides).
  bool _tappedTab = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  /// Shows scan results and playback problems as snackbars, whichever tab
  /// is open.
  void _listenForMessages() {
    ref.listen(libraryProvider.select((s) => s.message), (_, message) {
      if (message == null) return;
      _showSnackBar(
        message,
        // If the user said "Don't allow" before, Android won't ask again;
        // the permission has to be switched on in the app's settings.
        actionLabel: message == permissionDeniedMessage ? 'Settings' : null,
        onAction: openPermissionSettings,
      );
    });
    ref.listen(karaokeProvider.select((k) => k.problem), (_, problem) {
      if (problem == null) return;
      final details = ref.read(karaokeProvider).details;
      _showSnackBar(
        problem,
        actionLabel: details == null ? null : 'Details',
        onAction: () => showProblemDetails(context, details!),
      );
    });
    ref.listen(naturalVocalsProvider.select((v) => v.problem), (_, problem) {
      if (problem == null) return;
      final details = ref.read(naturalVocalsProvider).details;
      _showSnackBar(
        problem,
        actionLabel: details == null ? null : 'Details',
        onAction: () => showProblemDetails(context, details!),
      );
    });
    ref.listen(failedSongProvider, (_, failed) {
      final song = failed.value;
      if (song != null) {
        _showSnackBar("Skipped \"${song.title}\": can't play this file");
      }
    });
  }

  void _showSnackBar(
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    showToast(
      ScaffoldMessenger.of(context),
      message,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }
}
