part of '../downloader.dart';

// What goes wrong downloading, in words for the user.

/// Something went wrong downloading; [message] is shown as it is.
class DownloadException implements Exception, UserFacingError, DetailedError {
  const DownloadException(this.message, {this.details, this.mayWork = false});

  /// Asking YouTube again, perhaps in another way, may still work.
  final bool mayWork;

  @override
  final String message;

  @override
  final String? details;

  @override
  String toString() => message;
}

/// Whether yt-dlp failed, by its output, as YouTube turned it away or had
/// no audio for the app it posed as; not when the video or the internet is
/// the trouble.
bool refused(String stderr) => RegExp(
  r'^ERROR:.*(HTTP Error 403|format is not available|not a bot)',
  multiLine: true,
).hasMatch(stderr);

/// Why yt-dlp failed, from its "ERROR:" lines, in words for the user.
/// Its own text is often technical (`<urlopen error …>` and the like),
/// so only known cases get their own sentence.
String errorOf(String stderr) {
  final error = const LineSplitter()
      .convert(stderr)
      .where((l) => l.startsWith('ERROR:'))
      .join('\n')
      .toLowerCase();
  bool has(List<String> words) => words.any(error.contains);

  if (has([
    'getaddrinfo',
    'urlopen error',
    'transporterror',
    'timed out',
    'connection',
    'network is unreachable',
    'name resolution',
  ])) {
    // "[generic]" is a site yt-dlp doesn't know: more likely a mistyped or
    // dead address than no internet.
    return has(['[generic]'])
        ? "This address couldn't be reached. Check the link, and your internet."
        : offlineReason;
  }
  if (has([
    'sign in to confirm your age',
    'age-restricted',
    'age restricted',
  ])) {
    return "This video is age-restricted, so it can't be downloaded.";
  }
  if (has(['private video', 'unavailable', 'not available', 'removed'])) {
    return "This video isn't available.";
  }
  if (has(['unsupported url', 'is not a valid url'])) {
    return "This site isn't supported. Try a link from YouTube, SoundCloud "
        'or another music or video site.';
  }
  if (has(['http error 403', 'http error 429', 'sign in to confirm'])) {
    return 'YouTube refused the download. Try again later.';
  }
  return 'Check the link and your internet, then try again.';
}
