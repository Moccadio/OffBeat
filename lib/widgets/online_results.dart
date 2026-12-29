import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/layout.dart';
import '../core/theme.dart';
import '../core/utils/format_duration.dart';
import '../core/utils/friendly_error.dart';
import '../core/utils/problem_log.dart';
import '../providers/download_provider.dart';
import '../providers/online_play_provider.dart';
import '../providers/online_queue_provider.dart';
import '../providers/online_search_provider.dart';
import '../providers/player_provider.dart';
import '../services/audio_permission.dart';
import '../services/downloader.dart';
import 'empty_state.dart';
import 'problem_details.dart';
import 'search_highlight.dart';
import 'song_tile.dart';
import 'toast.dart';

/// What the search on YouTube found, or the song at a pasted link: the
/// same on the Download page and under the Library's own matches.
class OnlineResults extends ConsumerWidget {
  const OnlineResults({super.key, this.compact = false});

  /// As rows like the library's own, for under its songs.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:text, :results) = ref.watch(onlineSearchProvider);
    final link = isLink(text);
    return switch (results) {
      null => const SizedBox.shrink(),
      AsyncData(:final value) when value.isEmpty => const EmptyState(
        icon: Icons.search_off_rounded,
        title: 'Nothing found',
        hint: 'Try other words, or paste a link.',
      ),
      AsyncData(:final value) => Column(
        children: [
          for (final video in value)
            OnlineResult(
              key: ValueKey(video.url),
              video: video,
              link: link ? text : null,
              compact: compact,
            ),
        ],
      ),
      AsyncError(:final error) => EmptyState(
        icon: link ? Icons.link_off_rounded : Icons.wifi_off_outlined,
        title: link ? "Couldn't open the link" : "Couldn't search",
        hint: errorReason(error) ?? 'Try again.',
        action: Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            FilledButton.tonal(
              onPressed: () =>
                  ref.read(onlineSearchProvider.notifier).search(text),
              child: const Text('Try again'),
            ),
            TextButton(
              onPressed: () =>
                  showProblemDetails(context, problemDetails(error)),
              child: const Text('Details'),
            ),
          ],
        ),
      ),
      _ when link => _LinkLoading(link: text),
      _ => const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: CircularProgressIndicator()),
      ),
    };
  }
}

/// How wide a result's picture is.
const _pictureWidth = 128.0;

const _rowPadding = EdgeInsets.symmetric(horizontal: 8, vertical: 6);

/// A pasted link while its song is looked up. Download needn't wait for it.
class _LinkLoading extends StatelessWidget {
  const _LinkLoading({required this.link});

  final String link;

  @override
  Widget build(BuildContext context) => Padding(
    padding: _rowPadding,
    child: Row(
      children: [
        const VideoThumbnail(
          url: null,
          width: _pictureWidth,
          child: _Ring(value: null),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Looking up the link…',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              Text(
                link,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: context.colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _DownloadButton(urls: {link}, title: link),
      ],
    ),
  );
}

/// One song found: a click plays it (without keeping it), as in the
/// library; then Add to queue and Download, and the rest in ⋮ or with a
/// right click.
class OnlineResult extends ConsumerStatefulWidget {
  const OnlineResult({
    super.key,
    required this.video,
    this.link,
    this.compact = false,
  });

  final VideoResult video;

  /// The link it was looked up by, which may be written another way.
  final String? link;

  /// Looks like a song in the library's list.
  final bool compact;

  @override
  ConsumerState<OnlineResult> createState() => _OnlineResultState();
}

class _OnlineResultState extends ConsumerState<OnlineResult> {
  var _hovered = false;

  VideoResult get video => widget.video;

  Future<void> _play(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    // A new queue: what was still on its way into the last one goes too.
    ref.read(onlineQueueProvider.notifier).clear();
    try {
      await ref.read(onlinePlayProvider.notifier).play(video);
    } catch (error) {
      if (!messenger.mounted) return;
      showToast(messenger, failureMessage("Couldn't play it.", error));
    }
  }

  /// The library's row: its cover, title and artist line up with those of
  /// the songs above. The whole title of the video is in the hint.
  Widget _compact({
    required Widget downloadButton,
    required Widget queueButton,
    required Widget moreButton,
    required String hint,
    required bool waiting,
    required double? progress,
    required bool ready,
    required bool playing,
    required VoidCallback onTap,
    required void Function(Offset position) onMenu,
  }) {
    final colors = context.colors;
    final wide = context.isWideLayout;
    final tags = tagsFromInfo({'title': video.title, 'channel': video.channel});
    final artist = tags.artist ?? '—';
    final length = video.duration == null
        ? ''
        : formatDuration(video.duration!);
    final quiet = TextStyle(color: colors.onSurfaceVariant, fontSize: 14);
    final state = waiting
        ? 'Getting…'
        : ready
        ? 'Ready'
        : '';
    final title = Text.rich(
      TextSpan(
        children: [
          highlightedSpan(context, tags.title),
          if (versionOf(video) case final version?)
            TextSpan(
              text: '  $version',
              style: TextStyle(
                fontWeight: FontWeight.w400,
                color: colors.onSurfaceVariant,
              ),
            ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: playing ? colors.primary : null,
      ),
    );
    final ring = SizedBox.square(
      dimension: 18,
      child: CircularProgressIndicator(strokeWidth: 2.5, value: progress),
    );
    // No taller than the cover, so the rows are as low as the library's.
    Widget low(List<Widget> buttons) => SizedBox(
      width: buttons.length * 48,
      height: SongTableColumns.cover,
      child: OverflowBox(maxHeight: 48, child: _Buttons(buttons)),
    );
    final row = wide
        ? Row(
            children: [
              SizedBox(
                width: SongTableColumns.number,
                child: Center(
                  child: waiting
                      ? ring
                      : Icon(
                          _hovered
                              ? Icons.play_arrow_rounded
                              : Icons.cloud_outlined,
                          size: _hovered ? 20 : 16,
                          color: _hovered
                              ? colors.onSurface
                              : colors.onSurfaceVariant,
                        ),
                ),
              ),
              const SizedBox(width: 16),
              VideoThumbnail(
                url: video.thumbnail,
                width: SongTableColumns.cover,
                square: true,
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: SongTableColumns.titleFlex(album: false),
                child: title,
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: SongTableColumns.textFlex(album: false),
                child: Text.rich(
                  highlightedSpan(context, artist),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: quiet,
                ),
              ),
              const SizedBox(width: 16),
              // As wide as the Added and Plays columns together, so the
              // length and the menu are under those of the library.
              SizedBox(
                width: SongTableColumns.added + SongTableColumns.plays - 2 * 48,
                child: Text(
                  state,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  style: TextStyle(color: colors.primary, fontSize: 13),
                ),
              ),
              low([downloadButton, queueButton]),
              SizedBox(
                width: SongTableColumns.time,
                child: Text(
                  length,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: SongTableColumns.heart),
              low([moreButton]),
            ],
          )
        : Row(
            children: [
              VideoThumbnail(
                url: video.thumbnail,
                width: 52,
                square: true,
                child: waiting ? _Ring(value: progress) : null,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    title,
                    const SizedBox(height: 2),
                    Text.rich(
                      TextSpan(
                        children: [
                          // First: a long name may be cut off.
                          if (state.isNotEmpty)
                            TextSpan(
                              text: '$state · ',
                              style: TextStyle(color: colors.primary),
                            ),
                          TextSpan(
                            text: [
                              artist,
                              if (length.isNotEmpty) length,
                            ].join(' · '),
                          ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: quiet,
                    ),
                  ],
                ),
              ),
              _Buttons([downloadButton, queueButton, moreButton]),
            ],
          );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Material(
        color: playing
            ? colors.primary.withValues(alpha: 0.10)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(Radii.small),
        clipBehavior: Clip.antiAlias,
        child: Tooltip(
          message: '${video.title}\n${video.channel}\n$hint',
          waitDuration: const Duration(milliseconds: 600),
          child: InkWell(
            onTap: onTap,
            onHover: (over) => setState(() => _hovered = over),
            onSecondaryTapUp: (details) => onMenu(details.globalPosition),
            hoverColor: colors.onSurface.withValues(alpha: 0.06),
            child: Padding(
              padding: EdgeInsets.fromLTRB(8, wide ? 5 : 8, 0, wide ? 5 : 8),
              child: row,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.link;
    final colors = context.colors;
    final textTheme = Theme.of(context).textTheme;
    final urls = {video.url, ?link};
    final online = ref.read(onlinePlayProvider.notifier);
    final (:waiting, :progress, :ready) = ref.watch(
      onlinePlayProvider.select(
        (s) => (
          waiting: s.wanted == video.url,
          progress: s.wanted == video.url ? s.progress[video.url] ?? 0 : 0.0,
          ready: s.ready.contains(video.url),
        ),
      ),
    );
    final current = ref.watch(currentSongProvider.select((s) => s.value?.path));
    final playing = current != null && online.urlOf(current) == video.url;
    final coming = ref.watch(
      onlineQueueProvider.select((q) => q.any((e) => e.video.url == video.url)),
    );
    // There already, and still to be played.
    final queued = ref.watch(
      queueProvider.select((queue) {
        final entries = queue.value?.entries ?? const [];
        return entries
            .skip((queue.value?.index ?? -1) + 1)
            .any((e) => online.urlOf(e.song.path) == video.url);
      }),
    );
    final site = siteOf(video.url);
    // Only YouTube mixes the two.
    final kind = site != 'YouTube'
        ? site
        : isAudioOnly(video)
        ? 'Audio'
        : 'Video';
    final download = ref.watch(downloadOfProvider(video.url));
    final quiet = TextStyle(color: colors.onSurfaceVariant);
    final accent = TextStyle(color: colors.primary);

    PopupMenuItem<VoidCallback> item(
      IconData icon,
      String label,
      VoidCallback action, {
      bool enabled = true,
    }) => PopupMenuItem(
      enabled: enabled,
      value: action,
      child: ListTile(
        enabled: enabled,
        leading: Icon(icon),
        title: Text(label),
      ),
    );
    final menu = <PopupMenuEntry<VoidCallback>>[
      item(
        Icons.playlist_play_rounded,
        'Play next',
        () => _queue(context, ref, video, next: true),
        // Greyed out while on its way there, so it doesn't go in twice.
        enabled: !coming,
      ),
      item(
        Icons.edit_note_rounded,
        'Download & edit',
        () => ref
            .read(downloadProvider.notifier)
            .add(
              video.url,
              video.title,
              thumbnail: video.thumbnail,
              edit: true,
            ),
        enabled: download == null || download.failed,
      ),
      item(
        Icons.open_in_new_rounded,
        'Open on $site',
        () => openUrl(video.url),
      ),
    ];

    /// The same menu at the mouse, as in the library. Over the whole
    /// window, so a click anywhere closes it, the player bar too.
    Future<void> showAt(Offset position) async {
      final screen =
          Overlay.of(context, rootOverlay: true).context.findRenderObject()!
              as RenderBox;
      final action = await showMenu(
        context: context,
        useRootNavigator: true,
        position: RelativeRect.fromRect(
          screen.globalToLocal(position) & Size.zero,
          Offset.zero & screen.size,
        ),
        items: menu,
      );
      action?.call();
    }

    final hint = waiting
        ? 'Getting the song. Click to stop'
        : ready
        ? 'Ready: plays at once, without downloading'
        : 'Play without downloading';
    final downloadButton = _DownloadButton(
      urls: urls,
      title: video.title,
      thumbnail: video.thumbnail,
    );
    final queueButton = IconButton(
      tooltip: coming || queued ? 'In the queue' : 'Add to queue',
      // Off, but as a sign that it worked.
      disabledColor: colors.primary,
      icon: Icon(
        coming || queued
            ? Icons.playlist_add_check_rounded
            : Icons.playlist_add_rounded,
      ),
      onPressed: coming || queued ? null : () => _queue(context, ref, video),
    );
    final moreButton = PopupMenuButton<VoidCallback>(
      tooltip: 'More',
      icon: const Icon(Icons.more_vert_rounded),
      // As quiet as the buttons beside it.
      iconColor: colors.onSurfaceVariant,
      useRootNavigator: true,
      onSelected: (action) => action(),
      itemBuilder: (_) => menu,
    );
    if (widget.compact) {
      return _compact(
        downloadButton: downloadButton,
        queueButton: queueButton,
        moreButton: moreButton,
        hint: hint,
        waiting: waiting,
        progress: progress == 0 ? null : progress,
        ready: ready,
        playing: playing,
        onTap: waiting ? online.stop : () => _play(context, ref),
        onMenu: showAt,
      );
    }
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.medium),
        hoverColor: colors.onSurface.withValues(alpha: 0.06),
        onTap: waiting ? online.stop : () => _play(context, ref),
        onSecondaryTapUp: (details) => showAt(details.globalPosition),
        child: Padding(
          padding: _rowPadding,
          child: Row(
            children: [
              Tooltip(
                message: hint,
                child: VideoThumbnail(
                  url: video.thumbnail,
                  width: _pictureWidth,
                  duration: video.duration,
                  child: waiting
                      ? _Ring(value: progress == 0 ? null : progress)
                      : _PlayMark(ready: ready),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      video.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall?.copyWith(
                        color: playing ? colors.primary : null,
                      ),
                    ),
                    const SizedBox(height: 4),
                    // The state first: a long channel name may be cut off.
                    Text.rich(
                      TextSpan(
                        children: [
                          if (waiting)
                            TextSpan(
                              text: 'Getting the song… · ',
                              style: accent,
                            )
                          else if (ready)
                            TextSpan(text: 'Ready · ', style: accent),
                          TextSpan(text: kind),
                          if (video.channel.isNotEmpty)
                            TextSpan(text: ' · ${video.channel}'),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.merge(quiet),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _Buttons([downloadButton, queueButton, moreButton]),
            ],
          ),
        ),
      ),
    );
  }
}

/// Buttons at the end of a row. A click on one that is off (already in the
/// queue) or just beside one must not play the row instead.
class _Buttons extends StatelessWidget {
  const _Buttons(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () {},
    child: Row(mainAxisSize: MainAxisSize.min, children: children),
  );
}

/// Downloads the song at the first of [urls] into the library, and shows
/// how far that is; a check only once it's there. After a failure it can be
/// clicked again.
class _DownloadButton extends ConsumerWidget {
  const _DownloadButton({
    required this.urls,
    required this.title,
    this.thumbnail,
  });

  final Set<String> urls;
  final String title;
  final String? thumbnail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final job = [for (final url in urls) ref.watch(downloadOfProvider(url))]
        .nonNulls
        .firstOrNull;
    final downloads = ref.read(downloadProvider.notifier);
    if (job == null || job.failed) {
      return IconButton(
        tooltip: job == null ? 'Download' : "Couldn't download. Try again",
        icon: const Icon(Icons.download_rounded),
        onPressed: () => job == null
            ? downloads.add(urls.first, title, thumbnail: thumbnail)
            : downloads.retry(job),
      );
    }
    final progress = job.progress ?? 0;
    return IconButton(
      tooltip: job.done
          ? 'Downloaded'
          : job.waiting
          ? 'Waiting to download'
          : 'Downloading ${(progress * 100).round()}%',
      disabledColor: context.colors.primary,
      onPressed: null,
      icon: job.done
          ? const Icon(Icons.check_rounded)
          : job.waiting
          ? const Icon(Icons.schedule_rounded)
          : SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                value: progress == 0 ? null : progress,
              ),
            ),
    );
  }
}

/// Puts [video] in the queue, or with [next] right after the playing song,
/// and says so. It is fetched straight away, to be there at its turn.
Future<void> _queue(
  BuildContext context,
  WidgetRef ref,
  VideoResult video, {
  bool next = false,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  showToast(messenger, next ? 'Will play next' : 'Added to the queue');
  try {
    await ref.read(onlineQueueProvider.notifier).add(video, next: next);
  } catch (error) {
    if (!messenger.mounted) return;
    showToast(
      messenger,
      failureMessage('Couldn\'t get "${video.title}".', error),
    );
  }
}

/// A play sign on the picture; in the accent when it plays at once.
class _PlayMark extends StatelessWidget {
  const _PlayMark({required this.ready});

  final bool ready;

  @override
  Widget build(BuildContext context) => _Disc(
    child: Icon(
      Icons.play_arrow_rounded,
      size: 24,
      color: ready ? context.colors.primary : Colors.white,
    ),
  );
}

/// How far a song being fetched is; [value] null while that isn't known.
class _Ring extends StatelessWidget {
  const _Ring({required this.value});

  final double? value;

  @override
  Widget build(BuildContext context) => _Disc(
    child: SizedBox.square(
      dimension: 20,
      child: CircularProgressIndicator(strokeWidth: 2.5, value: value),
    ),
  );
}

/// Dark, so what's on it shows on any picture.
class _Disc extends StatelessWidget {
  const _Disc({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.black.withValues(alpha: 0.65),
      ),
      child: child,
    ),
  );
}

/// A video's picture at 16:9, rounded, with its length in the corner; a
/// plain tile until it loads or when there's none.
class VideoThumbnail extends StatelessWidget {
  const VideoThumbnail({
    super.key,
    required this.url,
    required this.width,
    this.duration,
    this.square = false,
    this.child,
  });

  final String? url;
  final double width;
  final Duration? duration;

  /// The middle of the picture, as a cover.
  final bool square;

  /// Over the picture, e.g. a play sign.
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final placeholder = ColoredBox(
      color: colors.onSurface.withValues(alpha: 0.08),
      // Not under what lies over the picture.
      child: child != null
          ? null
          : Center(
              child: Icon(
                Icons.music_note_rounded,
                size: width / 5,
                color: colors.onSurfaceVariant,
              ),
            ),
    );
    final pixels =
        (width * (square ? 16 / 9 : 1) * MediaQuery.devicePixelRatioOf(context))
            .round();
    return ClipRRect(
      borderRadius: BorderRadius.circular(square ? Radii.small : Radii.medium),
      child: SizedBox(
        width: width,
        height: square ? width : width * 9 / 16,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (url case final url?)
              Image.network(
                url,
                fit: BoxFit.cover,
                cacheWidth: pixels,
                errorBuilder: (_, _, _) => placeholder,
                loadingBuilder: (_, child, progress) =>
                    progress == null ? child : placeholder,
              )
            else
              placeholder,
            ?child,
            if (duration case final duration?)
              Positioned(
                right: 4,
                bottom: 4,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 1,
                    ),
                    child: Text(
                      formatDuration(duration),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
