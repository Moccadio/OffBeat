part of '../replay_screen.dart';

// The pieces a story card is made of: the card, its bars, what stood out.

/// A card with the cover whose colors fill the story behind it; its words
/// on a plain dark panel, so they read on any cover.
class _Card extends StatelessWidget {
  const _Card({required this.cover, this.panel = true, required this.child});

  final String? cover;

  /// False for a card that has a panel of its own (the summary).
  final bool panel;
  final Widget child;

  @override
  Widget build(BuildContext context) => !panel
      ? child
      : DecoratedBox(
          decoration: BoxDecoration(
            color: context.colors.surface.withValues(alpha: 0.62),
            borderRadius: BorderRadius.circular(Radii.large),
          ),
          child: Padding(padding: const EdgeInsets.all(24), child: child),
        );
}

/// Bars in the accent rising and falling while the music plays, as on a
/// stereo's display; still when muted or when the phone asks for less
/// motion. Not the song's real levels: a look, not a meter.
class _DancingBars extends StatefulWidget {
  const _DancingBars({required this.playing});

  final bool playing;

  @override
  State<_DancingBars> createState() => _DancingBarsState();
}

class _DancingBarsState extends State<_DancingBars>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );

  static const _count = 32;

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = !widget.playing || MediaQuery.disableAnimationsOf(context);
    if (still) {
      _clock.stop();
    } else if (!_clock.isAnimating) {
      _clock.repeat();
    }
    final color = context.colors.primary.withValues(alpha: 0.7);
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 0, 32, 12),
      child: SizedBox(
        height: 36,
        child: AnimatedBuilder(
          animation: _clock,
          builder: (context, _) {
            final t = _clock.value * 2 * pi;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < _count; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1.5),
                      child: FractionallySizedBox(
                        alignment: Alignment.bottomCenter,
                        // Three waves at their own speeds, so it never
                        // looks like one wave going round.
                        heightFactor: still
                            ? 0.15
                            : (0.2 +
                                      0.35 * (1 + sin(t * 3 + i * 0.7)) / 2 +
                                      0.3 * (1 + sin(t * 5 - i * 1.3)) / 2 +
                                      0.15 * (1 + sin(t * 7 + i * 2.1)) / 2)
                                  .clamp(0.1, 1.0),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The day, the run of days, the song on repeat and the kind of listener,
/// each when there is one to tell.
List<Widget> _moments(Replay replay) => [
  if (replay.busiestDay case (final day, final time))
    _Moment(
      icon: Icons.calendar_today_rounded,
      label: 'Busiest day',
      value: '${_date(day)} · ${_time(time)}',
    ),
  if (replay.streak >= 2)
    _Moment(
      icon: Icons.local_fire_department_rounded,
      label: 'Longest streak',
      value: '${replay.streak} days in a row',
    ),
  if (replay.onRepeat case (final song, final times, final day))
    _Moment(
      icon: Icons.repeat_one_rounded,
      label: 'On repeat',
      value: '${song.title}, $times times on ${_date(day)}',
    ),
  if (replay.songCount > 5)
    replay.topShare >= 0.5
        ? _Moment(
            icon: Icons.favorite_rounded,
            label: 'A loyal listener',
            value:
                'Your top 5 songs are ${(replay.topShare * 100).round()}% '
                'of your plays',
          )
        : _Moment(
            icon: Icons.explore_rounded,
            label: 'An explorer',
            value:
                '${replay.songCount} different songs; your top 5 are only '
                '${(replay.topShare * 100).round()}%',
          ),
];

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _monthsShort = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', //
  'Nov', 'Dec',
];

String _date(DateTime day) =>
    '${_weekdays[day.weekday - 1]} ${day.day} ${_monthsShort[day.month - 1]}';

/// One fact on the moments card: an icon in the accent, a label, a value.
class _Moment extends StatelessWidget {
  const _Moment({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Icon(icon, color: colors.primary, size: 28),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyLarge?.copyWith(
                    color: colors.onSurface.withValues(alpha: 0.8),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A number counting up from zero as its card comes in.
class _CountUp extends StatelessWidget {
  const _CountUp({required this.to, required this.builder});

  final Duration to;
  final Widget Function(Duration shown) builder;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: context.motion(const Duration(milliseconds: 1600)),
    curve: Curves.easeOutCubic,
    builder: (context, t, _) => builder(to * t),
  );
}

/// Comes in a moment after its card, rising a little: [order] 1 first.
class _Reveal extends StatelessWidget {
  const _Reveal({required this.order, required this.child});

  final int order;
  final Widget child;

  static const _step = 350;
  static const _rise = 350;

  @override
  Widget build(BuildContext context) {
    final wait = order * _step;
    final total = wait + _rise;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: context.motion(Duration(milliseconds: total)),
      curve: Interval(wait / total, 1, curve: Curves.easeOutCubic),
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 12 * (1 - t)),
          child: child,
        ),
      ),
    );
  }
}

String _time(Duration time) {
  final hours = time.inHours;
  final minutes = time.inMinutes % 60;
  return hours > 0 ? '${hours}h ${minutes}m' : '${minutes}m';
}

String _count(int n, String noun) => '$n ${n == 1 ? noun : '${noun}s'}';
