import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/downloader.dart';
import 'download_provider.dart';
import 'online_play_provider.dart';

/// What was looked for on YouTube, or the link pasted, and what was found;
/// [results] is null before the first search.
typedef OnlineSearchState = ({
  String text,
  AsyncValue<List<VideoResult>>? results,
});

/// The search on the internet, shared by the Download page and the
/// Library's search. Kept here, so the results are still there when coming
/// back to the page.
final onlineSearchProvider = NotifierProvider<OnlineSearch, OnlineSearchState>(
  OnlineSearch.new,
);

class OnlineSearch extends Notifier<OnlineSearchState> {
  /// Counts the searches: only the last one's results are shown.
  var _last = 0;

  @override
  OnlineSearchState build() => (text: '', results: null);

  /// [search], unless [text] is what is being searched or was found.
  Future<void> searchOnce(String text) async {
    final there = state.text == text.trim() && state.results != null;
    if (!there || state.results!.hasError) await search(text);
  }

  /// Searches YouTube for [text], or looks up the song when it's a link.
  /// The first results are fetched, to play at once.
  Future<void> search(String text) async {
    text = text.trim();
    if (text.isEmpty) return;
    final search = ++_last;
    final online = ref.read(onlinePlayProvider.notifier);
    final downloads = ref.read(downloadProvider.notifier);
    // The results on the page go, and so does what was fetched for them.
    online.prepare(const []);
    state = (text: text, results: const AsyncLoading());
    final results = await AsyncValue.guard(
      () async => isLink(text)
          ? [await downloads.lookUp(text)]
          : await downloads.search(text),
    );
    if (!ref.mounted || search != _last) return;
    state = (text: text, results: results);
    if (results case AsyncData(:final value)) online.prepare(value);
  }
}
