part of '../library_screen.dart';

// What the Library shows when it has no songs to list.

/// When every song is hidden: says they're still there, with a way back,
/// so the library doesn't look lost.
class AllSongsHidden extends ConsumerWidget {
  const AllSongsHidden({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(
      allSongsProvider.select((songs) => songs.value?.length ?? 0),
    );
    final device = Platform.isAndroid ? 'phone' : 'computer';
    return EmptyState(
      icon: Icons.visibility_off_outlined,
      title: 'All your songs are hidden',
      hint: count == 1
          ? "1 song is hidden. It's still on this $device."
          : "$count songs are hidden. They're still on this $device.",
      action: FilledButton.tonal(
        onPressed: () => Navigator.of(context).push(HiddenScreen.route()),
        child: const Text('Show hidden songs'),
      ),
    );
  }
}

class EmptyLibrary extends ConsumerWidget {
  const EmptyLibrary({super.key, required this.isScanning});

  final bool isScanning;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // While the database is still being read at start, show nothing rather
    // than flashing "No music yet" before the songs arrive.
    final allSongs = ref.watch(allSongsProvider);
    if (!allSongs.hasValue) return const SizedBox.expand();
    // Songs there, all hidden: not a first run, so no "Welcome".
    if (!isScanning && allSongs.value!.isNotEmpty) {
      return const AllSongsHidden();
    }
    final textTheme = Theme.of(context).textTheme;
    final colors = context.colors;
    final notifier = ref.read(libraryProvider.notifier);
    final phone = Platform.isAndroid;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SvgPicture.asset(
                'assets/logo/offbeat.svg',
                width: 72,
                height: 72,
                semanticsLabel: 'OffBeat logo',
              ),
              const SizedBox(height: 20),
              Text(
                isScanning ? 'Looking for music…' : 'Welcome to OffBeat',
                style: textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                isScanning
                    ? 'Going through your folders. With a big collection '
                          'this takes a minute.'
                    : phone
                    ? 'Your music, on this phone, without internet. '
                          'Where is it?'
                    : 'Your music, on this computer, without internet. '
                          'Where is it?',
                style: textTheme.bodyLarge?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              if (isScanning)
                const _ScanProgress()
              else ...[
                _StartCard(
                  icon: Icons.radar_outlined,
                  title: 'Scan my music',
                  detail: phone
                      ? 'Finds every song on this phone and SD card'
                      : 'Finds every song in your Music folder',
                  primary: true,
                  onTap: notifier.scanDefaultFolders,
                ),
                const SizedBox(height: 12),
                _StartCard(
                  icon: Icons.folder_open_outlined,
                  title: 'Choose music folder',
                  detail: 'Only the folder you pick',
                  onTap: notifier.addFolder,
                ),
              ],
              const SizedBox(height: 20),
              Text(
                'MP3 · FLAC · M4A · OGG · Opus · WAV',
                style: textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  letterSpacing: 0.4,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A way to add music: an icon key, what it does, and what it covers.
class _StartCard extends StatelessWidget {
  const _StartCard({
    required this.icon,
    required this.title,
    required this.detail,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;
    return Material(
      color: primary
          ? colors.primary.withValues(alpha: 0.12)
          : colors.surfaceContainer,
      borderRadius: BorderRadius.circular(Radii.large),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.large),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: primary ? colors.primary : colors.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(Radii.medium),
                ),
                child: Icon(
                  icon,
                  color: primary ? colors.onPrimary : colors.onSurface,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: textTheme.titleMedium),
                    Text(
                      detail,
                      style: textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// The first scan's bar: moving while the files are counted, then filling
/// up, with how many songs are read so far.
class _ScanProgress extends ConsumerWidget {
  const _ScanProgress();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(libraryProvider.select((l) => l.progress));
    final total = progress?.total ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(
          value: total == 0 ? null : progress!.done / total,
        ),
        const SizedBox(height: 8),
        Text(
          total == 0
              ? 'Finding songs…'
              : 'Reading ${progress!.done} of $total songs',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: context.colors.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
