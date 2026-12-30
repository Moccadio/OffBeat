part of '../replay_screen.dart';

/// The last card: the period on one picture to share. The top song's
/// cover, softened, fills the back, so every month's picture has its own
/// colors; on it the top covers, the time, the top five and the top artist.
class _Summary extends StatelessWidget {
  const _Summary({
    required this.shotKey,
    required this.replay,
    required this.time,
    required this.facts,
  });

  /// What the shared picture is taken of: inside the rounded corners, so
  /// the picture's corners are the card's, not see-through (chat apps
  /// turn those white).
  final GlobalKey shotKey;
  final Replay replay;
  final String time;
  final String facts;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final accent = context.colors.primary;
    final (topSong, _) = replay.topSongs.first;
    final covers = replay.topSongs.take(3).toList();
    Widget label(String words) => Text(
      words.toUpperCase(),
      style: text.labelSmall?.copyWith(
        color: OffBeatColors.textSecondary,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.4,
      ),
    );

    return MediaQuery.withNoTextScaling(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Radii.large),
        child: RepaintBoundary(
          key: shotKey,
          child: SizedBox(
            width: 340,
            child: Stack(
              children: [
                // The top cover, decoded tiny and stretched: soft, in its
                // own colors, as behind Now Playing.
                Positioned.fill(
                  child: topSong.coverPath == null
                      ? const ColoredBox(color: OffBeatColors.ink)
                      : Image(
                          image: coverImage(topSong.coverPath!, width: 10),
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.high,
                          errorBuilder: (_, _, _) =>
                              const ColoredBox(color: OffBeatColors.ink),
                        ),
                ),
                Positioned.fill(
                  child: ColoredBox(
                    color: OffBeatColors.ink.withValues(alpha: 0.62),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 22, 24, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          SvgPicture.asset(
                            'assets/logo/offbeat.svg',
                            width: 18,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'OffBeat',
                            style: text.labelLarge?.copyWith(
                              color: OffBeatColors.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          label('${replay.label} Replay'),
                        ],
                      ),
                      const SizedBox(height: 20),
                      // The top covers side by side, the first largest.
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (final (i, (song, _)) in covers.indexed) ...[
                            if (i > 0) const SizedBox(width: 8),
                            CoverArt(
                              coverPath: song.coverPath,
                              title: song.title,
                              artist: song.artist,
                              size: i == 0 ? 132 : 76,
                              borderRadius: Radii.medium,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 22),
                      label('Time listened'),
                      Text(
                        time,
                        style: text.displaySmall?.copyWith(
                          color: accent,
                          fontWeight: FontWeight.w800,
                          height: 1.1,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        facts,
                        style: text.bodySmall?.copyWith(
                          color: OffBeatColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 20),
                      label('Top songs'),
                      const SizedBox(height: 8),
                      for (final (i, (song, _))
                          in replay.topSongs.take(5).indexed)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 20,
                                child: Text(
                                  '${i + 1}',
                                  style: text.titleSmall?.copyWith(
                                    color: accent,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              CoverArt(
                                coverPath: song.coverPath,
                                title: song.title,
                                artist: song.artist,
                                size: 34,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      song.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.bodyMedium?.copyWith(
                                        color: OffBeatColors.textPrimary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      song.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.bodySmall?.copyWith(
                                        color: OffBeatColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (replay.topArtist case (
                        final artist,
                        final plays,
                      )) ...[
                        const SizedBox(height: 16),
                        label('Top artist'),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            CoverArt(
                              coverPath: replay.topArtistCover,
                              title: artist,
                              size: 44,
                              borderRadius: 22,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: text.titleMedium?.copyWith(
                                      color: OffBeatColors.textPrimary,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    _plays(plays),
                                    style: text.bodySmall?.copyWith(
                                      color: OffBeatColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
