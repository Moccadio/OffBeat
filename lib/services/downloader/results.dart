part of '../downloader.dart';

// What yt-dlp found: its output read into songs to list, and their tags.

/// One video found: its link, and what to show for it.
typedef VideoResult = ({
  String url,
  String title,
  String channel,
  Duration? duration,

  /// A small picture of the video, to tell versions apart.
  String? thumbnail,
});

/// Just the song: "Official Audio", or a "- Topic" channel (YouTube
/// Music's own uploads). Anything else is a video, which may have an intro
/// or noise.
bool isAudioOnly(VideoResult r) =>
    r.channel.endsWith(' - Topic') ||
    RegExp(
      r'official\s+audio|audio\s+only',
      caseSensitive: false,
    ).hasMatch(r.title);

/// The videos in yt-dlp's flat search output.
List<VideoResult> parseSearch(String json) {
  final entries = (jsonDecode(json) as Map<String, dynamic>)['entries'];
  if (entries is! List) return const [];
  return [
    for (final entry in entries.cast<Map<String, dynamic>>())
      if (entry['id'] case final String id)
        (
          url: entry['url'] as String? ?? 'https://www.youtube.com/watch?v=$id',
          title: entry['title'] as String? ?? id,
          channel:
              entry['channel'] as String? ?? entry['uploader'] as String? ?? '',
          duration: _seconds(entry['duration']),
          thumbnail: _thumbnail(entry['thumbnails']),
        ),
  ];
}

/// The song at [link], from yt-dlp's details of it. Its own address rather
/// than [link], which may be a short one: the same song found by searching
/// is then known to be the same.
VideoResult resultFromInfo(Map<String, dynamic> info, String link) => (
  url: info['webpage_url'] as String? ?? link,
  title: info['title'] as String? ?? link,
  channel: info['channel'] as String? ?? info['uploader'] as String? ?? '',
  duration: _seconds(info['duration']),
  thumbnail: _thumbnail(info['thumbnails']) ?? info['thumbnail'] as String?,
);

/// Whether [text] is an address, not words to search for.
bool isLink(String text) =>
    RegExp(r'^https?://\S+$', caseSensitive: false).hasMatch(text.trim());

/// Where the song at [url] is from, for "Playing from".
String siteOf(String url) {
  final host = Uri.tryParse(url)?.host.replaceFirst(RegExp(r'^(www|m)\.'), '');
  return switch (host) {
    null || '' => 'the internet',
    'youtube.com' || 'music.youtube.com' || 'youtu.be' => 'YouTube',
    'soundcloud.com' => 'SoundCloud',
    final host => host,
  };
}

Duration? _seconds(Object? value) =>
    value is num ? Duration(seconds: value.round()) : null;

/// The thumbnail closest to 360 px wide: sharp in a list, quick to load.
String? _thumbnail(Object? thumbnails) {
  if (thumbnails is! List) return null;
  String? best;
  var off = 1 << 30;
  for (final t in thumbnails.whereType<Map<String, dynamic>>()) {
    final url = t['url'];
    if (url is! String) continue;
    final width = t['width'];
    final distance = width is num ? (width - 360).abs().toInt() : 1 << 29;
    if (distance < off) {
      off = distance;
      best = url;
    }
  }
  return best;
}

/// [results] with the plain song first: "Official Audio" or a "- Topic"
/// channel (YouTube Music's own uploads), then the rest as YouTube had
/// them. Music videos have intros and noise.
List<VideoResult> rankResults(List<VideoResult> results) => [
  ...results.where(isAudioOnly),
  ...results.where((r) => !isAudioOnly(r)),
];

/// "45.3%" from a progress line, as 0..1; null for other lines.
double? parsePercent(String line) {
  final match = RegExp(r'(\d+(?:\.\d+)?)%').firstMatch(line);
  if (match == null) return null;
  return (double.parse(match[1]!) / 100).clamp(0.0, 1.0);
}

/// "(Official Video)", "[Lyrics]" and the like in a video's title.
final _extra = RegExp(
  r'\s*[\(\[]([^\)\]]*(?:official|video|audio|lyrics?|mv|m/v|hd|4k)'
  r'[^\)\]]*)[\)\]]',
  caseSensitive: false,
);

/// What [tagsFromInfo] leaves out of the title, to tell results of the same
/// song apart: "Lyrics", "Official Video". Null when there's nothing.
String? versionOf(VideoResult video) =>
    _extra.firstMatch(video.title)?[1]?.trim() ??
    (video.channel.endsWith(' - Topic') ? 'Official Audio' : null);

/// Title, artist and album for a downloaded video: the song's own details
/// when the site has them (YouTube Music does), else "Artist - Title" in
/// the video's title, else the channel. Bracketed extras like
/// "(Official Video)" are dropped.
({String title, String? artist, String? album}) tagsFromInfo(
  Map<String, dynamic> info,
) {
  String? text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
  String clean(String s) => s.replaceAll(_extra, '').trim();

  final artists = info['artists'];
  final artist =
      (artists is List && artists.isNotEmpty ? text(artists.first) : null) ??
      text(info['artist']) ??
      text(info['creator']);
  final album = text(info['album']);
  if (text(info['track']) case final track?) {
    return (title: clean(track), artist: artist, album: album);
  }
  final title = clean(text(info['title']) ?? 'Download');
  final dash = RegExp(r'^(.+?)\s+[-–—]\s+(.+)$').firstMatch(title);
  final channel = (text(info['channel']) ?? text(info['uploader']))
      ?.replaceFirst(RegExp(r'\s*-\s*Topic$'), '');
  if (artist == null && dash != null) {
    // Some artists write "Title - Artist" on their own channel.
    final first = dash[2]!.split(RegExp(r',|&|/|\s(ft|feat|x)\b')).first;
    if (channel != null &&
        (_sameName(dash[2]!, channel) || _sameName(first, channel))) {
      return (title: dash[1]!.trim(), artist: dash[2]!.trim(), album: album);
    }
    return (title: dash[2]!.trim(), artist: dash[1]!.trim(), album: album);
  }
  return (title: title, artist: artist ?? channel, album: album);
}

/// Whether [channel] is that of the artist [name]: "Linkin Park",
/// "LinkinParkVEVO", "Linkin Park Official".
bool _sameName(String name, String channel) {
  String bare(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
  final artist = bare(name);
  return artist.isNotEmpty &&
      bare(channel).replaceFirst(
            RegExp(r'(vevo|official|officialchannel|music)$'),
            '',
          ) ==
          artist.replaceFirst(RegExp(r'music$'), '');
}
