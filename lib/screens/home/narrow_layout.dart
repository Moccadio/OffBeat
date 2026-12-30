part of '../home_screen.dart';

/// How far a list scrolls down before the bottom bar folds, and up
/// before it unfolds: back sooner, as scrolling up means looking for it.
const _foldAfter = 48.0;

/// One click of a wheel already goes some 80 pixels: fold after three.
const _foldAfterWheel = 200.0;
const _unfoldAfter = 16.0;

/// The phone's layout.
extension _NarrowLayout on _HomeScreenState {
  /// Phones: tabs, with the mini player and tab bar floating over them as
  /// glass pills; the list scrolls on underneath. Scrolling down folds both
  /// into one slim pill to give the list more room; scrolling up, or a tap
  /// on the tab button, unfolds them.
  Widget _buildNarrow(Widget tabs) {
    final systemBar = MediaQuery.viewPaddingOf(context).bottom;
    void openPlayer() => Navigator.of(context).push(NowPlayingScreen.route());
    final tab = _HomeScreenState._tabs[_tab];

    void unfold() => _update(() {
      _folded = false;
      _scrolled = 0;
    });

    void search() {
      unfold();
      ref.read(searchRequestProvider.notifier).request();
    }

    // The mini player in its own pill over the tab pill and a round search
    // button, like the tab bars on iPhone.
    final unfolded = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MiniPlayer(onTap: openPlayer),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: ListenableBuilder(
                  listenable: _pages,
                  builder: (context, _) => FloatingTabs(
                    // Follows the finger while swiping.
                    position: _swiping && _pages.hasClients
                        ? _pages.page
                        : null,
                    tabs: [
                      for (final tab in _HomeScreenState._tabs)
                        (
                          icon: tab.icon,
                          selectedIcon: tab.selectedIcon,
                          label: tab.label,
                        ),
                    ],
                    selected: _tab,
                    onSelect: _selectTab,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _RoundGlassButton(
                tooltip: 'Search',
                icon: Icons.search_rounded,
                size: FloatingTabs.height,
                onTap: search,
              ),
            ],
          ),
        ),
      ],
    );

    final folded = Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Row(
        children: [
          _RoundGlassButton(
            tooltip: 'Show tabs',
            icon: tab.selectedIcon,
            selected: true,
            onTap: unfold,
          ),
          const SizedBox(width: 8),
          Expanded(child: MiniPlayer(onTap: openPlayer, compact: true)),
          const SizedBox(width: 8),
          _RoundGlassButton(
            tooltip: 'Search',
            icon: Icons.search_rounded,
            onTap: search,
          ),
        ],
      ),
    );

    return Scaffold(
      extendBody: true,
      body: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          // Only up-and-down lists, not the shelves that scroll sideways.
          if (notification.metrics.axis != Axis.vertical) return false;
          if (notification is UserScrollNotification) {
            if (notification.direction != _scrollDirection) {
              _scrollDirection = notification.direction;
              // Each click of a mouse wheel is a scroll of its own; the ones
              // the same way add up. A finger starts over.
              if (_scrollDirection == ScrollDirection.idle) {
                if (!_byWheel) _scrolled = 0;
              } else if (_scrollDirection != _lastWay) {
                _lastWay = _scrollDirection;
                _scrolled = 0;
              }
            }
          } else if (notification is ScrollUpdateNotification &&
              _scrollDirection != ScrollDirection.idle) {
            // A finger wobbling up and down doesn't fold and unfold the
            // bar; a real scroll one way does.
            _scrolled += (notification.scrollDelta ?? 0).abs();
            final fold = _scrollDirection == ScrollDirection.reverse;
            final far = !fold
                ? _unfoldAfter
                : _byWheel
                ? _foldAfterWheel
                : _foldAfter;
            if (_scrolled >= far && fold != _folded) {
              _update(() => _folded = fold);
            }
          }
          return false;
        },
        // Hears the wheel before the list scrolls by it.
        child: Listener(
          onPointerDown: (_) => _byWheel = false,
          onPointerPanZoomStart: (_) => _byWheel = false,
          onPointerSignal: (_) => _byWheel = true,
          child: tabs,
        ),
      ),
      bottomNavigationBar: MediaQuery.removePadding(
        context: context,
        removeBottom: true,
        child: Padding(
          padding: EdgeInsets.fromLTRB(4, 0, 4, systemBar + 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Songs copying with the laptop, over the player.
              const SyncProgressPill(),
              // The height eases while the old bar fades out and the new
              // one fades in, rising a little, so folding reads as one
              // motion.
              AnimatedSize(
                // Tabs leave slowly while reading on, come back quickly.
                duration: context.motion(
                  Duration(milliseconds: _folded ? 450 : 150),
                ),
                curve: Curves.easeOutCubic,
                alignment: Alignment.bottomCenter,
                child: AnimatedSwitcher(
                  // Each bar keeps the times it came with: the tabs come at
                  // once and fade gently, the slim pill makes way at once.
                  duration: context.motion(
                    Duration(milliseconds: _folded ? 250 : 150),
                  ),
                  reverseDuration: context.motion(
                    Duration(milliseconds: _folded ? 100 : 450),
                  ),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeOut,
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.bottomCenter,
                    children: [
                      // Both bars hold the mini player's cover Hero; only the
                      // new one may fly to Now Playing.
                      for (final old in previous)
                        HeroMode(enabled: false, child: old),
                      ?current,
                    ],
                  ),
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween(
                        begin: const Offset(0, 0.15),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  // The selection's action bar takes the tab bar's place.
                  child: ref.watch(selectingSongsProvider)
                      ? const SizedBox(
                          key: ValueKey('selecting'),
                          width: double.infinity,
                        )
                      : _folded
                      ? KeyedSubtree(
                          key: const ValueKey('folded'),
                          child: folded,
                        )
                      : KeyedSubtree(
                          key: const ValueKey('unfolded'),
                          child: unfolded,
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A round glass button beside the folded mini player.
class _RoundGlassButton extends StatelessWidget {
  const _RoundGlassButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.selected = false,
    this.size = 52,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Glass(
      color: context.colors.glassRaised,
      borderRadius: BorderRadius.circular(Radii.pill),
      outlined: true,
      child: Material(
        type: MaterialType.transparency,
        child: SizedBox.square(
          dimension: size,
          child: IconButton(
            tooltip: tooltip,
            iconSize: 26,
            color: selected ? context.colors.primary : null,
            icon: Icon(icon),
            onPressed: onTap,
          ),
        ),
      ),
    );
  }
}
