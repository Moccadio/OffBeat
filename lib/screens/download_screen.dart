import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/layout.dart';
import '../core/theme.dart';
import '../models/song.dart';
import '../providers/download_provider.dart';
import '../providers/library_provider.dart';
import '../providers/online_search_provider.dart';
import '../providers/player_provider.dart';
import '../providers/sync_provider.dart';
import '../widgets/cover_art.dart';
import '../widgets/empty_state.dart';
import '../widgets/problem_details.dart';
import '../widgets/mini_player.dart';
import '../widgets/online_results.dart';
import 'edit_song_screen.dart';
import 'now_playing_screen.dart';

/// Laptop only: paste a link (YouTube, YouTube Music, SoundCloud, ...) or
/// search YouTube, and play the song or download it into Music\OffBeat, tagged and
/// with a cover. Results on the left with their pictures; the downloads
/// on the right (above the results, in a narrow window). The phone copies
/// the songs from its Sync page.
class DownloadScreen extends ConsumerStatefulWidget {
  const DownloadScreen({super.key});

  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const DownloadScreen());

  @override
  ConsumerState<DownloadScreen> createState() => _DownloadScreenState();
}

class _DownloadScreenState extends ConsumerState<DownloadScreen> {
  /// Still there when coming back to the page, like the results.
  late final _query = TextEditingController(
    text: ref.read(onlineSearchProvider).text,
  );

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _go() => ref.read(onlineSearchProvider.notifier).search(_query.text);

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(downloadProvider.select((s) => s.status));
    // Not wider than a long link needs: on a big monitor a box running
    // across the whole screen is hard to take in. In the middle, over the
    // results and "Find a song".
    final search = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: TextField(
            controller: _query,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _go(),
            decoration: InputDecoration(
              hintText: 'Paste a link, or search YouTube',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(
                tooltip: 'Go',
                icon: const Icon(Icons.arrow_forward_rounded),
                onPressed: _go,
              ),
            ),
          ),
        ),
      ),
    );
    final top = [
      SliverToBoxAdapter(child: search),
      if (status != null)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$status This happens once.',
                  style: TextStyle(color: context.colors.onSurfaceVariant),
                ),
                const SizedBox(height: 6),
                const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
    ];
    return Scaffold(
      // A page of the sidebar, like the tabs: no way back but the sidebar.
      // A narrow window has neither that nor the player bar, so there it
      // gets a back button and the mini player.
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: context.isWideLayout ? null : const BackButton(),
        title: const Text('Download'),
      ),
      bottomNavigationBar: context.isWideLayout
          ? null
          : MiniPlayer(
              onTap: () => Navigator.of(
                context,
                rootNavigator: true,
              ).push(NowPlayingScreen.route()),
            ),
      body: LayoutBuilder(
        builder: (context, box) {
          // Side by side when there's room for both.
          if (box.maxWidth >= 900) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: CustomScrollView(slivers: [...top, _resultSlivers()]),
                ),
                const VerticalDivider(width: 1),
                const SizedBox(width: 340, child: _Queue()),
              ],
            );
          }
          return CustomScrollView(
            slivers: [
              ...top,
              const SliverToBoxAdapter(child: _Queue(inline: true)),
              _resultSlivers(),
            ],
          );
        },
      ),
    );
  }

  Widget _resultSlivers() {
    final searched = ref.watch(
      onlineSearchProvider.select((s) => s.results != null),
    );
    if (!searched) {
      return const SliverFillRemaining(
        hasScrollBody: false,
        child: EmptyState(
          icon: Icons.download_rounded,
          title: 'Find a song',
          hint:
              'Search YouTube, or paste a link from YouTube, SoundCloud and '
              'many other sites. Play the song first, or download it.',
        ),
      );
    }
    // Under the search box: as wide, and in the middle too.
    return SliverToBoxAdapter(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 916),
          child: const Padding(
            padding: EdgeInsets.fromLTRB(8, 0, 8, 24),
            child: OnlineResults(),
          ),
        ),
      ),
    );
  }
}

/// The downloads, newest first: on the right, or above the results when
/// [inline] in a narrow window.
class _Queue extends ConsumerWidget {
  const _Queue({this.inline = false});

  final bool inline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobs = ref.watch(downloadProvider.select((s) => s.jobs));
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;
    final finished = jobs.where((j) => j.done || j.failed).toList();
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Downloads',
              style: textTheme.labelLarge?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          if (finished.isNotEmpty)
            TextButton(
              onPressed: () {
                final downloads = ref.read(downloadProvider.notifier);
                for (final job in finished) {
                  downloads.remove(job);
                }
              },
              child: const Text('Clear finished'),
            ),
        ],
      ),
    );
    if (inline) {
      if (jobs.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          for (final job in jobs) _JobTile(job: job),
          const Divider(height: 24),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Expanded(
          child: jobs.isEmpty
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    'Songs you download show here.',
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                )
              : ListView(
                  children: [for (final job in jobs) _JobTile(job: job)],
                ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'Songs go to ${ref.watch(inboxProvider)}. On the phone, copy '
            'them from Settings › Sync.',
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// One download: waiting, its progress, Play and Edit once done, or why it
/// failed with Try again.
class _JobTile extends ConsumerWidget {
  const _JobTile({required this.job});

  final DownloadJob job;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;
    final downloads = ref.read(downloadProvider.notifier);
    final file = job.file;
    final quiet = textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant);

    final saved = file == null
        ? null
        : ref.watch(
            allSongsProvider.select(
              (songs) => songs.value
                  ?.where((song) => p.equals(song.path, file))
                  .firstOrNull,
            ),
          );
    Future<void> withSong(void Function(Song song) use) async {
      final song = await downloads.songAt(file!);
      if (song != null) use(song);
    }

    final Widget status = switch (job) {
      DownloadJob(:final error?) => Text(
        error,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: textTheme.bodySmall?.copyWith(color: colors.error),
      ),
      DownloadJob(done: true) => Text('Saved · in your library', style: quiet),
      DownloadJob(waiting: true) => Text('Waiting', style: quiet),
      DownloadJob(:final progress) => Row(
        children: [
          Expanded(
            child: LinearProgressIndicator(
              // Unknown at first, while yt-dlp looks the video up.
              value: progress == 0 ? null : progress,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            progress == null || progress == 0
                ? ''
                : '${(progress * 100).round()}%',
            style: quiet?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Once saved it's a song of the library: its own cover, as
          // everywhere else.
          if (saved != null)
            CoverArt(
              coverPath: saved.coverPath,
              title: saved.title,
              artist: saved.artist,
              size: 56,
            )
          else
            VideoThumbnail(url: job.thumbnail, width: 72),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  file == null ? job.title : p.basenameWithoutExtension(file),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium,
                ),
                const SizedBox(height: 4),
                status,
                if (job.done)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(
                      spacing: 4,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => withSong(
                            (song) => ref.read(audioHandlerProvider).playQueue([
                              song,
                            ], 0),
                          ),
                          icon: const Icon(Icons.play_arrow_rounded, size: 18),
                          label: const Text('Play'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => withSong(
                            (song) =>
                                Navigator.of(context)
                                    .push(EditSongScreen.route(song)),
                          ),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          label: const Text('Edit'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (job.details case final details? when job.failed)
            IconButton(
              tooltip: 'Details',
              icon: const Icon(Icons.info_outline_rounded),
              onPressed: () => showProblemDetails(context, details),
            ),
          if (job.failed)
            IconButton(
              tooltip: 'Try again',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => downloads.retry(job),
            ),
          IconButton(
            tooltip: job.done || job.failed ? 'Clear' : 'Stop',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => downloads.remove(job),
          ),
        ],
      ),
    );
  }
}
