part of '../replay_screen.dart';

// What a card shows of the songs: covers, the clock, bars, ranked rows.

/// Up to four covers in a square, the ones played most.
class _Collage extends StatelessWidget {
  const _Collage({required this.songs});

  final List<Song> songs;

  @override
  Widget build(BuildContext context) {
    const size = 220.0;
    const gap = 6.0;
    final shown = songs.take(4).toList();
    if (shown.length < 4) {
      return CoverArt(
        coverPath: shown.first.coverPath,
        title: shown.first.title,
        artist: shown.first.artist,
        size: size,
        borderRadius: Radii.large,
      );
    }
    const tile = (size - gap) / 2;
    return SizedBox.square(
      dimension: size,
      child: Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final song in shown)
            CoverArt(
              coverPath: song.coverPath,
              title: song.title,
              artist: song.artist,
              size: tile,
              borderRadius: Radii.medium,
            ),
        ],
      ),
    );
  }
}

/// When you listen: plays by hour of the day, and by weekday, the busiest
/// in the accent; with a name for the habit.
class _Clock extends StatelessWidget {
  const _Clock({required this.byHour, required this.byWeekday});

  final List<int> byHour;
  final List<int> byWeekday;

  static String _habit(int hour) => switch (hour) {
    >= 22 || < 4 => 'A night listener',
    >= 4 && < 10 => 'An early listener',
    >= 10 && < 17 => 'A daytime listener',
    _ => 'An evening listener',
  };

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = context.colors.onSurface.withValues(alpha: 0.8);
    var peak = 0;
    for (var h = 1; h < 24; h++) {
      if (byHour[h] > byHour[peak]) peak = h;
    }
    final hour = '${peak.toString().padLeft(2, '0')}:00';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _habit(peak),
          textAlign: TextAlign.center,
          style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          'You listen most around $hour',
          textAlign: TextAlign.center,
          style: text.titleMedium?.copyWith(color: muted),
        ),
        const SizedBox(height: 28),
        _Bars(
          values: byHour,
          height: 120,
          labels: const {0: '0', 6: '6', 12: '12', 18: '18'},
        ),
        const SizedBox(height: 32),
        _Bars(
          values: byWeekday,
          height: 80,
          labels: const {
            0: 'M', 1: 'T', 2: 'W', 3: 'T', 4: 'F', 5: 'S', 6: 'S', //
          },
        ),
      ],
    );
  }
}

/// A small bar chart: bars to the same scale, the highest in the accent,
/// and labels under the bars that have one.
class _Bars extends StatelessWidget {
  const _Bars({
    required this.values,
    required this.height,
    required this.labels,
  });

  final List<int> values;
  final double height;
  final Map<int, String> labels;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final most = values.fold(0, (a, b) => b > a ? b : a);
    // Only the first busiest bar is lit, even when others tie with it.
    final peak = most == 0 ? -1 : values.indexOf(most);
    return Column(
      children: [
        SizedBox(
          height: height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final (i, value) in values.indexed)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1.5),
                    child: Container(
                      // A sliver even for none, so the row reads as a scale.
                      height: most == 0
                          ? 2
                          : (value / most * height).clamp(2, height),
                      decoration: BoxDecoration(
                        color: i == peak
                            ? colors.primary
                            : colors.onSurface.withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (var i = 0; i < values.length; i++)
              Expanded(
                child: Text(
                  labels[i] ?? '',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.visible,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// A song in a ranked or plain list on a card.
class _SongRow extends StatelessWidget {
  const _SongRow({this.rank, required this.song, required this.detail});

  final int? rank;
  final Song song;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          if (rank != null)
            SizedBox(width: 28, child: Text('$rank', style: text.titleLarge)),
          CoverArt(
            coverPath: song.coverPath,
            title: song.title,
            artist: song.artist,
            size: 52,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleMedium,
                ),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.colors.onSurface.withValues(alpha: 0.8),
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
