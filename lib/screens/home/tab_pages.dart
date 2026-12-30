part of '../home_screen.dart';

// The tabs' pages: how they change, and stay as they were left.

/// Fades the new tab in when the tab changes. The tabs stay alive
/// underneath, so each keeps its scroll position and search.
class _TabFade extends StatefulWidget {
  const _TabFade({
    super.key,
    required this.index,
    required this.child,
    this.fade = true,
  });

  final int index;
  final Widget child;

  /// Off for swipes, where the page already slides in.
  final bool fade;

  @override
  State<_TabFade> createState() => _TabFadeState();
}

class _TabFadeState extends State<_TabFade>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: 1,
  );
  late final _opacity = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOut,
  );

  @override
  void didUpdateWidget(_TabFade old) {
    super.didUpdateWidget(old);
    if (widget.index != old.index &&
        widget.fade &&
        !MediaQuery.disableAnimationsOf(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _opacity.dispose();
    _controller.dispose();
    super.dispose();
  }

  // The new tab rises a little as it fades in, so the change reads.
  late final _offset = Tween(
    begin: const Offset(0, 0.012),
    end: Offset.zero,
  ).animate(_opacity);

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _opacity,
    child: SlideTransition(position: _offset, child: widget.child),
  );
}

/// Keeps a tab alive while another is shown, so it keeps its scroll and
/// search.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});

  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
