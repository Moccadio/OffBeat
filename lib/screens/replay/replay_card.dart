part of '../replay_screen.dart';

/// A Replay card on Home: the period, the time listened, the top cover.
class ReplayCard extends ConsumerWidget {
  const ReplayCard({super.key, required this.period});

  final ReplayPeriod period;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final replay = ref.watch(replayProvider(period));
    if (replay == null) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final hours = replay.time.inHours;
    final minutes = replay.time.inMinutes % 60;
    return Material(
      color: context.colors.surfaceContainer,
      borderRadius: BorderRadius.circular(Radii.large),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(
          context,
          rootNavigator: true,
        ).push(ReplayScreen.route(period)),
        child: Stack(
          children: [
            Positioned.fill(
              child: MeshBackdrop(
                coverPath: replay.topSongs.first.$1.coverPath,
                moving: false,
                veil: 0.72,
              ),
            ),
            // Wide cards (a laptop) show the month's top songs beside the
            // numbers, and who topped it, so the card isn't a lone figure.
            LayoutBuilder(
              builder: (context, box) {
                // As many covers as leave the words room for "December"
                // on one line: they went down to a letter a line.
                const words = 190.0;
                final fit = ((box.maxWidth - 32 - words) / 104).floor();
                final covers = [
                  for (final (song, _) in replay.topSongs.take(fit.clamp(0, 3)))
                    song,
                ];
                final roomy = covers.length == 3;
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Replay', style: text.labelLarge),
                            Text(
                              replay.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.titleLarge,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              hours > 0
                                  ? '${hours}h ${minutes}m'
                                  : '${minutes}m',
                              style: text.headlineSmall?.copyWith(
                                color: context.colors.primary,
                              ),
                            ),
                            Text(
                              [
                                '${replay.songCount} songs',
                                if (roomy && replay.topArtist != null)
                                  'Top: ${replay.topArtist!.$1}',
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodyMedium?.copyWith(
                                color: context.colors.onSurface.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      for (final (i, song) in covers.indexed)
                        Padding(
                          padding: EdgeInsets.only(left: i == 0 ? 12 : 8),
                          child: CoverArt(
                            coverPath: song.coverPath,
                            title: song.title,
                            artist: song.artist,
                            size: 96,
                            borderRadius: Radii.medium,
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

String _plays(int count) => '$count ${count == 1 ? 'play' : 'plays'}';
