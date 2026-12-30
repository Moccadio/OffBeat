part of '../library_screen.dart';

// What a search finds besides songs: artists and albums, and YouTube.

/// Artists and albums whose name matches the search, above the songs, so
/// one tap opens their page.
class _GroupedMatches extends ConsumerWidget {
  const _GroupedMatches({required this.query});

  final String query;

  static const _most = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artists = ref
        .watch(artistsProvider)
        .where((artist) => matchesSearch(artist.name, query))
        .take(_most)
        .toList();
    final albums = ref
        .watch(albumsProvider)
        .where((album) => matchesSearch(album.name, query))
        .take(_most)
        .toList();
    if (artists.isEmpty && albums.isEmpty) return const SizedBox.shrink();

    final textTheme = Theme.of(context).textTheme;
    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Text(title, style: textTheme.titleMedium),
    );
    Widget row({
      required String? coverPath,
      required String name,
      required String detail,
      required bool round,
      required Route<void> route,
    }) => ListTile(
      contentPadding: const EdgeInsets.only(left: 16, right: 12),
      leading: CoverArt(
        coverPath: coverPath,
        title: name,
        size: 52,
        borderRadius: round ? 26 : Radii.small,
      ),
      title: Text.rich(
        highlightedSpan(context, name, query: query),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        detail,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: context.colors.onSurfaceVariant),
      ),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => Navigator.of(context).push(route),
    );
    String count(List<Object> songs) =>
        '${songs.length} ${songs.length == 1 ? 'song' : 'songs'}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (artists.isNotEmpty) ...[
          section('Artists'),
          for (final artist in artists)
            row(
              coverPath: artist.coverPath,
              name: artist.name,
              detail: count(artist.songs),
              round: true,
              route: ArtistScreen.route(artist.name),
            ),
        ],
        if (albums.isNotEmpty) ...[
          section('Albums'),
          for (final album in albums)
            row(
              coverPath: album.coverPath,
              name: album.name,
              detail: '${album.artist} · ${count(album.songs)}',
              round: false,
              route: AlbumScreen.route(album.name),
            ),
        ],
        section('Songs'),
      ],
    );
  }
}

/// The same words on YouTube, under the library's own songs. By itself only
/// when the library has nothing ([nothingHere] is set), and once the typing
/// stops: it takes some seconds and the internet, and most searches here are
/// for a song that's there. Else with a click, or Enter.
class _OnlineMatches extends ConsumerStatefulWidget {
  const _OnlineMatches({required this.query, this.nothingHere});

  final String query;

  /// Says the library has no match; shown until YouTube is searched.
  final Widget? nothingHere;

  @override
  ConsumerState<_OnlineMatches> createState() => _OnlineMatchesState();
}

class _OnlineMatchesState extends ConsumerState<_OnlineMatches> {
  /// Runs out when the typing has stopped.
  Timer? _typing;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void didUpdateWidget(_OnlineMatches old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query ||
        (old.nothingHere == null) != (widget.nothingHere == null)) {
      _wait();
    }
  }

  @override
  void dispose() {
    _typing?.cancel();
    super.dispose();
  }

  void _wait() {
    _typing?.cancel();
    _typing = null;
    // A single letter isn't a song yet.
    if (widget.nothingHere == null || widget.query.length < 2) return;
    _typing = Timer(const Duration(seconds: 1), () {
      setState(() => _typing = null);
      ref.read(onlineSearchProvider.notifier).searchOnce(widget.query);
    });
  }

  @override
  Widget build(BuildContext context) {
    final query = widget.query;
    final results = ref.watch(
      onlineSearchProvider.select((s) => s.text == query ? s.results : null),
    );
    final status = ref.watch(downloadProvider.select((s) => s.status));
    final link = isLink(query);
    final missing = widget.nothingHere != null;
    final loading = results == null ? _typing != null : results.isLoading;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (loading)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
              title: Text(link ? 'Looking up the link…' : 'Searching YouTube…'),
              subtitle: status == null
                  ? missing && !link
                        ? const Text('Not in your library')
                        : null
                  : Text('$status This happens once.'),
            )
          else if (results == null) ...[
            ?widget.nothingHere,
            const Divider(indent: 16, endIndent: 16),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: Icon(
                link ? Icons.link_rounded : Icons.travel_explore_rounded,
              ),
              title: Text(
                link ? 'Look up this link' : 'Search YouTube for “$query”',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () =>
                  ref.read(onlineSearchProvider.notifier).search(query),
            ),
          ] else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Text(
                link
                    ? 'From the link'
                    : missing
                    ? 'Not in your library · from YouTube'
                    : 'On YouTube',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const OnlineResults(compact: true),
          ],
        ],
      ),
    );
  }
}

/// Where yt-dlp runs (services/downloader.dart).
bool get _canSearchOnline =>
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.android;
