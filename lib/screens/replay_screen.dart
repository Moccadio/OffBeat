import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/theme.dart';
import '../models/song.dart';
import '../providers/player_provider.dart';
import '../providers/replay_provider.dart';
import '../services/share_image.dart';
import '../widgets/cover_art.dart';
import '../widgets/cover_backdrop.dart';
import '../widgets/mesh_backdrop.dart';

part 'replay/charts.dart';
part 'replay/moments.dart';
part 'replay/replay_card.dart';
part 'replay/summary.dart';

/// A month's or year's listening told as full-screen cards, one number at a
/// time, with the top song playing behind. Each card moves on by itself; tap
/// the right side to skip ahead, the left side to go back, hold to pause.
/// Every card can be shared as a picture.
class ReplayScreen extends ConsumerStatefulWidget {
  const ReplayScreen({super.key, required this.period});

  final ReplayPeriod period;

  static Route<void> route(ReplayPeriod period) => PageRouteBuilder(
    pageBuilder: (_, _, _) => ReplayScreen(period: period),
    transitionsBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );

  @override
  ConsumerState<ReplayScreen> createState() => _ReplayScreenState();
}

class _ReplayScreenState extends ConsumerState<ReplayScreen>
    with SingleTickerProviderStateMixin {
  late final _timer =
      AnimationController(vsync: this, duration: const Duration(seconds: 6))
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed) _go(1);
        });
  int _card = 0;
  int _cardCount = 1;

  /// Kept from the start: the clip is stopped in [dispose], where ref is gone.
  late final _clip = ref.read(clipPlayerProvider);
  Song? _clipOf;
  bool _sound = true;

  /// What a shared card is a picture of: the backdrop and the card, not
  /// the bars and buttons over them.
  final _shot = GlobalKey();

  @override
  void initState() {
    super.initState();
    _timer.forward();
  }

  @override
  void dispose() {
    _timer.dispose();
    _clip?.stop();
    super.dispose();
  }

  /// The top song behind the story, once it is known; again if it changes.
  void _playClip(Song song) {
    if (!_sound || _clipOf == song) return;
    _clipOf = song;
    // After the frame: starting it pauses the queue, which mustn't happen
    // while this builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _sound && _clipOf == song) _clip?.play(song);
    });
  }

  void _toggleSound(Song song) {
    setState(() => _sound = !_sound);
    if (_sound) {
      _playClip(song);
    } else {
      _clipOf = null;
      _clip?.stop();
    }
  }

  void _shareCard(Replay replay) {
    _timer.stop();
    shareBoundaryImage(
      _shot,
      fileName: 'offbeat-replay-${_card + 1}.png',
      text: 'My ${replay.label} on OffBeat',
    );
  }

  /// Set once the story is leaving, so a tap during its fade (or the last
  /// card's timer) doesn't close what lies under it too.
  bool _closing = false;

  void _close() {
    if (_closing) return;
    _closing = true;
    _timer.stop();
    Navigator.of(context).pop();
  }

  void _go(int step) {
    if (_closing) return;
    final next = _card + step;
    if (next >= _cardCount) {
      _close();
      return;
    }
    setState(() => _card = next.clamp(0, _cardCount - 1));
    _timer.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    // ← and → move between cards here, instead of seeking in the song.
    onKeyEvent: (node, event) {
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }
      final step = switch (event.logicalKey) {
        LogicalKeyboardKey.arrowRight => 1,
        LogicalKeyboardKey.arrowLeft => -1,
        _ => 0,
      };
      if (step == 0) return KeyEventResult.ignored;
      _go(step);
      return KeyEventResult.handled;
    },
    child: _story(context),
  );

  Widget _story(BuildContext context) {
    final replay = ref.watch(replayProvider(widget.period));
    if (replay == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Nothing played yet')),
      );
    }
    final cards = _cards(context, replay);
    _cardCount = cards.length;
    final card = _card.clamp(0, cards.length - 1);
    final topSong = replay.topSongs.first.$1;
    _playClip(topSong);

    final shown = cards[card];
    final backdrop = MeshBackdrop(
      coverPath: (shown is _Card ? shown.cover : null) ?? topSong.coverPath,
      veil: 0.55,
    );
    final muted = context.colors.onSurface.withValues(alpha: 0.8);
    // The bars and buttons lie straight on the cover's colors: full
    // strength, not the faded grey buttons have by default.
    final onCover = context.colors.onSurface;
    final story = LayoutBuilder(
      builder: (context, box) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (details) =>
            _go(details.localPosition.dx < box.maxWidth / 3 ? -1 : 1),
        onLongPressStart: (_) => _timer.stop(),
        onLongPressEnd: (_) => _timer.forward(),
        child: Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                key: _shot,
                child: Stack(
                  children: [
                    Positioned.fill(child: backdrop),
                    SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 48),
                        child: Column(
                          children: [
                            Expanded(
                              child: _cardView(context, cards[card], card),
                            ),
                            _DancingBars(playing: _sound),
                            // Says where a shared card is from.
                            Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SvgPicture.asset(
                                    'assets/logo/offbeat.svg',
                                    width: 14,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    'OffBeat · ${replay.label} Replay',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(color: muted),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  // One bar per card, the current one filling up.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
                    child: Row(
                      children: [
                        for (var i = 0; i < cards.length; i++)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                              ),
                              child: AnimatedBuilder(
                                animation: _timer,
                                builder: (context, _) =>
                                    LinearProgressIndicator(
                                      value: i < card
                                          ? 1
                                          : i == card
                                          ? _timer.value
                                          : 0,
                                      minHeight: 3,
                                      borderRadius: BorderRadius.circular(2),
                                      backgroundColor: onCover.withValues(
                                        alpha: 0.3,
                                      ),
                                    ),
                              ),
                            ),
                          ),
                        IconButton(
                          color: onCover,
                          tooltip: _sound ? 'Mute' : 'Play music',
                          icon: Icon(
                            _sound
                                ? Icons.volume_up_rounded
                                : Icons.volume_off_rounded,
                          ),
                          onPressed: () => _toggleSound(topSong),
                        ),
                        IconButton(
                          color: onCover,
                          tooltip: 'Share this card',
                          icon: const Icon(Icons.ios_share_rounded),
                          onPressed: () => _shareCard(replay),
                        ),
                        IconButton(
                          color: onCover,
                          tooltip: 'Close',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: _close,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    final size = MediaQuery.sizeOf(context);
    if (size.width <= size.height || size.width < 700) {
      return Scaffold(body: story);
    }
    // A wide window: the story in a tall frame in the middle, as stories
    // show on a computer, its colors dimmed around it, with buttons beside
    // it for the mouse.
    return Scaffold(
      body: Stack(
        children: [
          // Still, unlike the story's own: one moving backdrop is enough.
          Positioned.fill(
            child: CoverBackdrop(
              coverPath: replay.topSongs.first.$1.coverPath,
              fullScreen: true,
            ),
          ),
          Positioned.fill(
            child: ColoredBox(color: Colors.black.withValues(alpha: 0.35)),
          ),
          SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton.filledTonal(
                      tooltip: 'Previous',
                      iconSize: 28,
                      icon: const Icon(Icons.chevron_left_rounded),
                      onPressed: card == 0 ? null : () => _go(-1),
                    ),
                    const SizedBox(width: 24),
                    AspectRatio(
                      aspectRatio: 9 / 16,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(Radii.large),
                        child: MediaQuery.removePadding(
                          context: context,
                          removeTop: true,
                          child: story,
                        ),
                      ),
                    ),
                    const SizedBox(width: 24),
                    IconButton.filledTonal(
                      tooltip: card == cards.length - 1 ? 'Close' : 'Next',
                      iconSize: 28,
                      icon: const Icon(Icons.chevron_right_rounded),
                      onPressed: () => _go(1),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _cardView(BuildContext context, Widget card, int index) =>
      AnimatedSwitcher(
        duration: context.motion(const Duration(milliseconds: 400)),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween(begin: 0.96, end: 1.0).animate(animation),
            child: child,
          ),
        ),
        child: KeyedSubtree(
          key: ValueKey(index),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(32, 16, 32, 16),
            // A card shrinks to fit rather than spilling over when the
            // phone's text is set large.
            child: LayoutBuilder(
              builder: (context, box) => Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(width: box.maxWidth, child: card),
                ),
              ),
            ),
          ),
        ),
      );

  /// The closing card, to share as a picture.
  final _summary = GlobalKey();

  /// A picture of your own music on every card, the top song last but one,
  /// then a summary to share.
  List<Widget> _cards(BuildContext context, Replay replay) {
    final text = Theme.of(context).textTheme;
    final colors = context.colors;
    // Stronger than onSurfaceVariant: these words sit on the cover's colors.
    final muted = colors.onSurface.withValues(alpha: 0.8);
    final (topSong, topPlays) = replay.topSongs.first;
    final time = _time(replay.time);
    final nonstop = replay.time.inHours >= 24
        ? 'That\'s ${_count(replay.time.inDays, 'day')} and '
              '${_count(replay.time.inHours % 24, 'hour')} nonstop'
        : null;

    Widget title(String words) =>
        Text(words, textAlign: TextAlign.center, style: text.titleLarge);
    Widget big(String words) => Text(
      words,
      textAlign: TextAlign.center,
      style: text.displayMedium?.copyWith(
        color: colors.primary,
        fontWeight: FontWeight.w800,
      ),
    );
    Widget quiet(String words) => Text(
      words,
      textAlign: TextAlign.center,
      style: text.titleMedium?.copyWith(color: muted),
    );
    // Each card in its own colors: the cover of what it tells.
    String? cover(int rank) =>
        replay.topSongs[rank.clamp(0, replay.topSongs.length - 1)].$1.coverPath;
    final facts = [
      _plays(replay.plays),
      _count(replay.songCount, 'song'),
      if (replay.artistCount > 0) _count(replay.artistCount, 'artist'),
      if (replay.days > 0) _count(replay.days, 'day'),
    ].join(' · ');

    return [
      // Opener: the covers you played most, then the time.
      _Card(
        cover: cover(0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Collage(songs: [for (final (song, _) in replay.topSongs) song]),
            const SizedBox(height: 28),
            title('Your ${replay.label} Replay'),
            const SizedBox(height: 8),
            _CountUp(to: replay.time, builder: (shown) => big(_time(shown))),
            if (nonstop != null) ...[
              const SizedBox(height: 4),
              _Reveal(order: 2, child: quiet(nonstop)),
            ],
            const SizedBox(height: 8),
            _Reveal(order: 3, child: quiet(facts)),
          ],
        ),
      ),
      // When you listen, once there are a few days to tell.
      if (replay.days >= 3)
        _Card(
          cover: cover(1),
          child: _Clock(byHour: replay.byHour, byWeekday: replay.byWeekday),
        ),
      if (replay.topArtist case (final artist, final plays))
        _Card(
          cover: replay.topArtistCover,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              title('Your top artist'),
              const SizedBox(height: 24),
              CoverArt(
                coverPath: replay.topArtistCover,
                title: artist,
                size: 200,
                borderRadius: 100,
              ),
              const SizedBox(height: 24),
              Text(
                artist,
                textAlign: TextAlign.center,
                style: text.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              quiet(
                '${_plays(plays)} · ${_count(replay.topArtistSongs, 'song')}',
              ),
            ],
          ),
        ),
      if (replay.topSongs.length > 1)
        _Card(
          cover: cover(2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title('Your top songs'),
              const SizedBox(height: 16),
              // From the bottom up: number one comes last.
              for (final (i, (song, plays)) in replay.topSongs.indexed)
                _Reveal(
                  order: replay.topSongs.length - i,
                  child: _SongRow(
                    rank: i + 1,
                    song: song,
                    detail: _plays(plays),
                  ),
                ),
            ],
          ),
        ),
      if (replay.newSongs.isNotEmpty)
        _Card(
          cover: replay.newSongs.first.coverPath,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: title('New to you')),
              const SizedBox(height: 4),
              Center(
                child: quiet(
                  '${_count(replay.newSongs.length, 'song')} you played '
                  'for the first time',
                ),
              ),
              const SizedBox(height: 16),
              for (final (i, song) in replay.newSongs.take(4).indexed)
                _Reveal(
                  order: i + 1,
                  child: _SongRow(song: song, detail: song.artist),
                ),
            ],
          ),
        ),
      if (_moments(replay) case final moments when moments.length >= 2)
        _Card(
          cover: (replay.onRepeat?.$1 ?? replay.topSongs.last.$1).coverPath,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: title('Your ${replay.label} in moments')),
              const SizedBox(height: 20),
              for (final (i, moment) in moments.indexed)
                _Reveal(order: i + 1, child: moment),
            ],
          ),
        ),
      _Card(
        cover: cover(0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            title('Your song of ${replay.label}'),
            const SizedBox(height: 24),
            CoverArt(
              coverPath: topSong.coverPath,
              title: topSong.title,
              artist: topSong.artist,
              size: 220,
              borderRadius: Radii.large,
            ),
            const SizedBox(height: 24),
            Text(
              topSong.title,
              textAlign: TextAlign.center,
              style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            quiet('${topSong.artist} · ${_plays(topPlays)}'),
          ],
        ),
      ),
      // The summary, one picture to share.
      _Card(
        cover: cover(0),
        panel: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Summary(
              shotKey: _summary,
              replay: replay,
              time: time,
              facts: facts,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () {
                _timer.stop();
                shareBoundaryImage(
                  _summary,
                  fileName: 'offbeat-replay.png',
                  text: 'My ${replay.label} on OffBeat',
                );
              },
              icon: const Icon(Icons.ios_share_rounded),
              label: const Text('Share'),
            ),
          ],
        ),
      ),
    ];
  }
}
