import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;

import '../core/layout.dart';
import '../core/theme.dart';
import '../core/utils/song_filter.dart';
import '../providers/browse_provider.dart';
import '../providers/download_provider.dart';
import '../providers/library_provider.dart';
import '../providers/online_search_provider.dart';
import '../services/downloader.dart';
import '../widgets/collection_header.dart';
import '../widgets/cover_art.dart';
import '../widgets/empty_state.dart';
import '../widgets/glass.dart';
import '../widgets/online_results.dart';
import '../widgets/shelf.dart';
import '../widgets/song_list.dart';
import '../widgets/search_highlight.dart';
import '../widgets/sort_sheet.dart';
import 'album_screen.dart';
import 'library_settings_screen.dart';

part 'library/empty_library.dart';
part 'library/search_matches.dart';
part 'library/view_chips.dart';

/// All songs with search and sort, or a welcome screen when the library is
/// still empty.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => LibraryScreenState();
}

class LibraryScreenState extends ConsumerState<LibraryScreen> {
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();

  /// While pulling to refresh, its own spinner is the only one shown.
  bool _refreshing = false;

  _View _view = _View.songs;

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// Focuses the search field (Ctrl+F); the list scrolls to show it.
  void startSearch() => _searchFocus.requestFocus();

  @override
  void initState() {
    super.initState();
    // Tabs are built when first shown: when a search (Ctrl+F, the search
    // button) is what brought the library up, open its field now.
    if (ref.read(searchRequestProvider) > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) startSearch();
      });
    }
  }

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    try {
      await ref.read(libraryProvider.notifier).rescan();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  void _clearSearch() {
    _searchController.clear();
    ref.read(librarySearchProvider.notifier).set('');
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(searchRequestProvider, (_, _) {
      if (ref.read(allSongsProvider).value?.isNotEmpty ?? false) startSearch();
    });
    final library = ref.watch(libraryProvider);
    // Hidden folders don't count: hiding everything is not an empty library.
    final hasSongs = ref.watch(
      allSongsProvider.select((songs) => songs.value?.isNotEmpty ?? false),
    );
    final visibleSongs = ref.watch(visibleSongsProvider);
    final totalSongs = ref.watch(
      songsProvider.select((songs) => songs.value?.length ?? 0),
    );
    final sort = ref.watch(librarySortProvider);
    final query = ref.watch(librarySearchProvider);
    final scanning = library.isScanning
        ? const PreferredSize(
            preferredSize: Size.fromHeight(2),
            child: LinearProgressIndicator(minHeight: 2),
          )
        : null;

    if (!hasSongs) {
      return Scaffold(
        appBar: AppBar(title: const Text('Library'), bottom: scanning),
        body: EmptyLibrary(isScanning: library.isScanning),
      );
    }

    final searching = query.trim().isNotEmpty;
    // On a laptop the table's column headers sort; this button is only
    // for the orders without a column (folder, size, random), and says so:
    // a bare arrow looked like a second way to do the same.
    final sortButton = context.isWideLayout
        ? TextButton.icon(
            onPressed: () => showSortSheet(context),
            icon: const Icon(Icons.swap_vert_rounded),
            label: const Text('More sorting'),
          )
        : TextButton.icon(
            onPressed: () => showSortSheet(context),
            icon: const Icon(Icons.swap_vert_rounded),
            label: Text(sort.by.label),
          );
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ViewChips(
          selected: _view,
          onSelect: (view) => setState(() => _view = view),
        ),
        if (_view == _View.songs && searching) _GroupedMatches(query: query),
      ],
    );

    const noMatch = EmptyState(
      icon: Icons.search_off_rounded,
      title: 'No songs match',
      hint: 'Try another word, or check the hidden folders in Settings.',
    );
    final online = searching && _canSearchOnline;

    if (_view != _View.songs) {
      return Scaffold(
        body: CustomScrollView(
          slivers: [
            SearchSliverAppBar(
              title: const Text('Library'),
              search: _searchField(),
              keepSearch: query.isNotEmpty,
            ),
            SliverToBoxAdapter(child: header),
            SliverEnter(
              key: ValueKey(_view),
              sliver: switch (_view) {
                _View.albums => _albumGrid(query),
                _View.artists => _artistGrid(query),
                _ => _folderList(query),
              },
            ),
            SliverToBoxAdapter(
              child: SizedBox(height: MediaQuery.paddingOf(context).bottom),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      body: SearchHighlight(
        query: query,
        child: SongList(
          title: 'Library',
          from: searching ? 'Search “${query.trim()}”' : null,
          appBarActions: [sortButton, const SizedBox(width: 8)],
          songs: visibleSongs,
          countLabel: searching
              ? songCountLabel(visibleSongs.length, totalSongs)
              : songsAndLength(visibleSongs),
          empty: online
              ? null
              : searching
              ? noMatch
              : const AllSongsHidden(),
          // In the footer when there's more to search below it: the empty
          // view takes the whole page.
          footer: online
              ? _OnlineMatches(
                  query: query.trim(),
                  nothingHere: visibleSongs.isEmpty ? noMatch : null,
                )
              : null,
          scanning: library.isScanning && !_refreshing,
          onRefresh: _refresh,
          letterOf: sort.by.isText ? (song) => sortLetter(song, sort)! : null,
          // Laptop table: a column header orders by it, again reverses.
          sort: sort,
          onSort: (by) => ref
              .read(librarySortProvider.notifier)
              .set(
                sort.by == by
                    ? sort.copyWith(reversed: !sort.reversed)
                    : sort.copyWith(by: by, reversed: false),
              ),
          floatingHeader: _searchField(),
          keepFloatingHeader: query.isNotEmpty,
          header: header,
          enter: true,
        ),
      ),
    );
  }

  /// Slides back in as soon as the list is scrolled back a little, so
  /// searching is in reach from anywhere; it searches whichever chip is
  /// chosen.
  Widget _searchField() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
    child: TextField(
      controller: _searchController,
      focusNode: _searchFocus,
      textInputAction: TextInputAction.search,
      onTapOutside: (_) => _searchFocus.unfocus(),
      decoration: InputDecoration(
        hintText: switch (_view) {
          _View.songs => 'Search songs, artists, albums',
          _View.albums => 'Search albums',
          _View.artists => 'Search artists',
          _View.folders => 'Search folders',
        },
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        prefixIcon: const Icon(Icons.search_rounded),
        border: _pill,
        enabledBorder: _pill,
        focusedBorder: _pill,
        suffixIcon: ListenableBuilder(
          listenable: _searchController,
          builder: (context, _) => _searchController.text.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: 'Clear',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: _clearSearch,
                ),
        ),
      ),
      onChanged: ref.read(librarySearchProvider.notifier).set,
      // Enter goes on to YouTube at once.
      onSubmitted: (text) {
        if (_view != _View.songs || !_canSearchOnline) return;
        ref.read(onlineSearchProvider.notifier).searchOnce(text);
        // Enter lets go of the field; the next words should go in it. Not
        // on a phone, where the keyboard would stay over the results.
        if (defaultTargetPlatform == TargetPlatform.windows) {
          _searchFocus.requestFocus();
        }
      },
    ),
  );

  Widget _albumGrid(String query) {
    final albums = [
      for (final album in ref.watch(albumsProvider))
        if (matchesSearch('${album.name}\n${album.artist}', query)) album,
    ];
    if (albums.isEmpty) return _nothing('No albums', 'albums');
    return CoverGrid(
      itemCount: albums.length,
      maxCardWidth: 180,
      itemBuilder: (size, i) => AlbumCard(album: albums[i], size: size),
    );
  }

  Widget _artistGrid(String query) {
    final artists = [
      for (final artist in ref.watch(artistsProvider))
        if (matchesSearch(artist.name, query)) artist,
    ];
    if (artists.isEmpty) return _nothing('No artists', 'artists');
    return CoverGrid(
      itemCount: artists.length,
      maxCardWidth: 130,
      lines: 1,
      titleLines: 2,
      itemBuilder: (size, i) =>
          ArtistCard(artist: artists[i], size: size, titleLines: 2),
    );
  }

  Widget _folderList(String query) {
    final hidden = ref.watch(hiddenFoldersProvider);
    final folders = [
      for (final MapEntry(key: path, value: count)
          in ref.watch(songFoldersProvider).entries)
        if (!hidden.contains(path) && matchesSearch(path, query))
          (path: path, count: count),
    ];
    if (folders.isEmpty) return _nothing('No folders', 'folders');
    return SliverList.builder(
      itemCount: folders.length,
      itemBuilder: (context, i) {
        final folder = folders[i];
        return ListTile(
          leading: const SizedBox.square(
            dimension: 52,
            child: Icon(Icons.folder_outlined),
          ),
          title: Text(
            p.basename(folder.path),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${folder.count} ${folder.count == 1 ? 'song' : 'songs'} · '
            '${p.dirname(folder.path)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: context.colors.onSurfaceVariant),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () =>
              Navigator.of(context).push(FolderScreen.route(folder.path)),
        );
      },
    );
  }

  Widget _nothing(String title, String what) => SliverFillRemaining(
    hasScrollBody: false,
    child: EmptyState(
      icon: Icons.search_off_rounded,
      title: title,
      hint: ref.read(librarySearchProvider).trim().isEmpty
          ? 'Songs need $what tags to show up here.'
          : 'Try another word.',
    ),
  );
}

const _pill = OutlineInputBorder(
  borderRadius: BorderRadius.all(Radius.circular(Radii.pill)),
  borderSide: BorderSide.none,
);

/// "12 songs", or "3 of 12 songs" while a search hides some.
String songCountLabel(int visible, int total) {
  final noun = total == 1 ? 'song' : 'songs';
  return visible == total ? '$total $noun' : '$visible of $total $noun';
}
