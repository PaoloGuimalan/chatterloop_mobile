import 'dart:async';

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/reusables/widgets/feed_autoplay.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_glyph.dart';
import 'package:chatterloop_app/core/reusables/widgets/post_video_widget.dart';
import 'package:chatterloop_app/core/ui/cl_alerts.dart';
import 'package:chatterloop_app/models/post_models/post_preview_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:video_player/video_player.dart';
import 'package:visibility_detector/visibility_detector.dart';

typedef SceneViewerState = ({bool anonymous, Duration position});

const double _railGlyphSize = 26;
final _captionWhitespace = RegExp(r'\s+');

/// A Scene's video and overlays. PostCard supplies the stock author and post
/// actions, and the fullscreen host supplies the stock comments section.
class SceneItem extends StatefulWidget {
  const SceneItem({
    super.key,
    required this.post,
    required this.header,
    required this.onOpen,
    required this.onComment,
    required this.onReact,
    required this.onChooseReaction,
    required this.onShare,
    required this.onSave,
    required this.anonymous,
    required this.onIdentityChanged,
    this.options,
    this.onBack,
    this.reactionGlyph,
    this.fullscreen = false,
    this.commentsOpen = false,
    this.showEngagement = true,
    this.autoplay = false,
    this.startsUnmuted = false,
    this.onPlaybackChanged,
    this.start,
  });

  final PostPreview post;
  final Widget header;
  final Widget Function(ValueChanged<bool>? onMenuVisibilityChanged)? options;
  final VoidCallback? onBack;
  final ValueChanged<SceneViewerState>? onOpen;
  final ValueChanged<SceneViewerState>? onComment;
  final VoidCallback? onReact;
  final VoidCallback? onChooseReaction;
  final VoidCallback onShare;
  final VoidCallback? onSave;
  final bool anonymous;
  final ValueChanged<bool> onIdentityChanged;
  final String? reactionGlyph;
  final bool fullscreen;
  final bool commentsOpen;
  final bool showEngagement;
  final bool autoplay;
  final bool startsUnmuted;
  final ValueChanged<bool>? onPlaybackChanged;
  final SceneViewerState? start;

  @override
  State<SceneItem> createState() => _SceneItemState();
}

class _SceneItemState extends State<SceneItem> with WidgetsBindingObserver {
  String? get _source => widget.post.sceneVideo?.reference;
  String? _heldSource;
  VideoPlayerController? _controller;
  int _loadGeneration = 0;
  bool _loading = false;
  bool _reportedPlaying = false;
  bool _expanded = false;
  ScrollController? _captionScroll;
  late bool _muted;
  bool _pausedByUser = false;
  VideoVisibility _visibility = VideoVisibility.hidden;
  Duration _position = Duration.zero;
  Duration? _scrubbing;
  bool _wasPlaying = false;
  bool _routeWasCurrent = true;
  bool _appActive = true;
  bool _optionsMenuOpen = false;
  bool? _feedAllowed;
  bool _feedAutoplaying = false;
  bool get _canPlay => _routeWasCurrent && _appActive;
  bool get _autoplays => widget.fullscreen || widget.autoplay;
  late final _visibilityKey = ObjectKey(this);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appActive = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _muted = !_autoplays && !widget.startsUnmuted;
    _position = widget.start?.position ?? Duration.zero;
    if (widget.fullscreen) _scheduleAutoplay();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
    _updateRoutePlayback(routeCurrent, TickerMode.valuesOf(context).enabled);
    final feedAllowed = FeedAutoplay.allowedOf(context);
    if (_feedAllowed != feedAllowed) {
      _feedAllowed = feedAllowed;
      if (feedAllowed == false && _feedAutoplaying) {
        _feedAutoplaying = false;
        _wasPlaying = false;
        unawaited(_controller?.pause());
      } else if (feedAllowed == true) {
        _scheduleAutoplay();
      }
    }
  }

  void _onOptionsMenuVisibilityChanged(bool open) {
    if (!mounted) return;
    _optionsMenuOpen = open;
    _updateRoutePlayback(ModalRoute.of(context)?.isCurrent ?? true,
        TickerMode.valuesOf(context).enabled);
  }

  void _updateRoutePlayback(bool routeCurrent, bool tickerEnabled) {
    final current = (routeCurrent || _optionsMenuOpen) && tickerEnabled;
    if (_routeWasCurrent && !current) unawaited(_controller?.pause());
    if (!_routeWasCurrent && current) _scheduleAutoplay();
    _routeWasCurrent = current;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    if (_appActive) {
      _scheduleAutoplay();
    } else {
      unawaited(_controller?.pause());
    }
  }

  @override
  void didUpdateWidget(covariant SceneItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.sceneVideo?.reference != _source) {
      _releaseVideo();
      _position = Duration.zero;
      _scrubbing = null;
      _pausedByUser = false;
      _scheduleAutoplay();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    VisibilityDetectorController.instance.forget(_visibilityKey);
    _captionScroll?.dispose();
    _releaseVideo();
    super.dispose();
  }

  void _releaseVideo() {
    _loadGeneration++;
    _loading = false;
    final controller = _controller;
    _controller = null;
    _reportedPlaying = false;
    _feedAutoplaying = false;
    controller?.removeListener(_videoChanged);
    final source = _heldSource;
    _heldSource = null;
    if (source != null) {
      SharedVideoControllers.release(source, isLocalFile: false);
    }
  }

  void _videoChanged() {
    final value = _controller?.value;
    if (!mounted || value == null) return;
    setState(() => _position = value.position);
    if (_reportedPlaying != value.isPlaying) {
      _reportedPlaying = value.isPlaying;
      widget.onPlaybackChanged?.call(_reportedPlaying);
    }
  }

  Duration get _duration {
    final loaded = _controller?.value.duration;
    return loaded != null && loaded > Duration.zero
        ? loaded
        : widget.post.sceneDuration ?? Duration.zero;
  }

  SceneViewerState get _start => (
        anonymous: widget.anonymous,
        position: _scrubbing ?? _position,
      );

  Future<VideoPlayerController?> _loadVideo({bool showError = true}) async {
    if (_controller != null) return _controller;
    final source = _source;
    if (_loading || source == null) return null;
    final generation = ++_loadGeneration;
    setState(() => _loading = true);
    try {
      final entry = SharedVideoControllers.acquire(source, isLocalFile: false);
      _heldSource = source;
      await entry.ready;
      if (!mounted || generation != _loadGeneration) return null;
      final controller = entry.controller;
      await controller.setVolume(_muted ? 0 : 1);
      if (!mounted || generation != _loadGeneration) return null;
      final position = _position.inMilliseconds
          .clamp(0, controller.value.duration.inMilliseconds);
      await controller.seekTo(Duration(milliseconds: position));
      if (!mounted || generation != _loadGeneration) return null;
      setState(() => _controller = controller..addListener(_videoChanged));
      return controller;
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(_releaseVideo);
        SharedVideoControllers.evict(source, isLocalFile: false);
        if (showError) CLAlerts.show("Couldn't play this Scene.");
      }
      return null;
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  void _openViewer() {
    unawaited(_controller?.pause());
    widget.onOpen?.call(_start);
  }

  void _onVisibilityChanged(VisibilityInfo info) {
    if (!mounted) return;
    final fraction = info.visibleFraction;
    final visibility = fraction <= 0
        ? VideoVisibility.hidden
        : fraction > .5
            ? VideoVisibility.watching
            : VideoVisibility.partly;
    if (_visibility == visibility) return;
    _visibility = visibility;
    if (visibility == VideoVisibility.hidden && _heldSource != null) {
      if (_routeWasCurrent) unawaited(_controller?.pause());
      setState(_releaseVideo);
      return;
    }
    unawaited(_autoplay());
  }

  void _scheduleAutoplay() {
    if (!_autoplays) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_autoplay()));
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool get _shouldAutoplay =>
      mounted &&
      _autoplays &&
      _canPlay &&
      (widget.fullscreen ||
          (_feedAllowed ?? (_visibility == VideoVisibility.watching))) &&
      !_pausedByUser &&
      _scrubbing == null;

  Future<void> _autoplay() async {
    if (!_shouldAutoplay) return;
    final controller = await _loadVideo(showError: false);
    if (controller == null || !_shouldAutoplay || _controller != controller) {
      return;
    }
    final volume = _muted ? 0.0 : 1.0;
    if (controller.value.volume != volume) await controller.setVolume(volume);
    if (_shouldAutoplay &&
        _controller == controller &&
        !controller.value.isPlaying) {
      _feedAutoplaying = !widget.fullscreen && _feedAllowed == true;
      await controller.play();
    }
  }

  Future<void> _playPause() async {
    final controller = await _loadVideo();
    if (!mounted ||
        !_canPlay ||
        controller == null ||
        _controller != controller) {
      return;
    }
    if (controller.value.isPlaying) {
      _pausedByUser = true;
      await controller.pause();
    } else {
      _feedAutoplaying = false;
      _pausedByUser = false;
      if (controller.value.position >= controller.value.duration) {
        await controller.seekTo(Duration.zero);
      }
      if (mounted && _canPlay && _controller == controller) {
        await controller.play();
      }
    }
  }

  void _mute() {
    setState(() => _muted = !_muted);
    unawaited(_controller?.setVolume(_muted ? 0 : 1));
  }

  void _scrubTo(double x, double width) {
    final ratio = (x / width).clamp(0.0, 1.0);
    setState(() => _scrubbing =
        Duration(milliseconds: (_duration.inMilliseconds * ratio).round()));
  }

  void _beginScrub(double x, double width) {
    _wasPlaying = _controller?.value.isPlaying ?? false;
    if (_wasPlaying) unawaited(_controller?.pause());
    _scrubTo(x, width);
  }

  Future<void> _commitScrub() async {
    final at = _scrubbing;
    if (at == null) return;
    final resume = _wasPlaying;
    setState(() {
      _position = at;
      _scrubbing = null;
      _wasPlaying = false;
    });
    // Scrubbing a poster records the timestamp for the player when it opens.
    final controller = widget.fullscreen ? await _loadVideo() : _controller;
    if (!mounted || controller == null) return;
    await controller.seekTo(at);
    if (resume && mounted && _canPlay && _controller == controller) {
      await controller.play();
    }
  }

  Duration _offset(Duration position, int seconds) => Duration(
      milliseconds: (position.inMilliseconds + seconds * 1000)
          .clamp(0, _duration.inMilliseconds));

  void _skip(int seconds) {
    _wasPlaying = _controller?.value.isPlaying ?? false;
    setState(() => _scrubbing = _offset(_position, seconds));
    unawaited(_commitScrub());
  }

  static String _clock(Duration value) {
    final seconds = value.inSeconds;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  Widget _seekBar(Color accent) {
    final duration = _duration;
    final at = _scrubbing ?? _position;
    final progress = duration > Duration.zero
        ? (at.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    final meter = Align(
      alignment: Alignment.bottomCenter,
      child: SizedBox(
        height: _scrubbing == null ? 2 : 4,
        width: double.infinity,
        child: ColoredBox(
          color: Colors.white38,
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: progress,
            child: ColoredBox(color: accent),
          ),
        ),
      ),
    );
    if (widget.commentsOpen || duration == Duration.zero) return meter;
    return LayoutBuilder(
      builder: (context, box) => Semantics(
        slider: true,
        label: 'Seek Scene',
        value: '${_clock(at)} of ${_clock(duration)}',
        increasedValue: '${_clock(_offset(at, 5))} of ${_clock(duration)}',
        decreasedValue: '${_clock(_offset(at, -5))} of ${_clock(duration)}',
        onIncrease: () => _skip(5),
        onDecrease: () => _skip(-5),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (e) {
            _beginScrub(e.localPosition.dx, box.maxWidth);
            unawaited(_commitScrub());
          },
          onHorizontalDragStart: (e) =>
              _beginScrub(e.localPosition.dx, box.maxWidth),
          onHorizontalDragUpdate: (e) =>
              _scrubTo(e.localPosition.dx, box.maxWidth),
          onHorizontalDragEnd: (_) => unawaited(_commitScrub()),
          onHorizontalDragCancel: () => unawaited(_commitScrub()),
          child: Stack(
            fit: StackFit.expand,
            children: [
              meter,
              if (_scrubbing != null)
                Positioned(
                  left: 16,
                  bottom: 8,
                  child: Text(
                    '${_clock(at)} / ${_clock(duration)}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: CLType.caption,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _poster(BoxFit fit) {
    final poster = widget.post.scenePosterUrl;
    return poster == null || poster.isEmpty
        ? const SizedBox.expand()
        : Image.network(
            poster,
            fit: fit,
            errorBuilder: (context, error, trace) => const SizedBox.expand(),
          );
  }

  Widget _video(BoxFit fit) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return _poster(fit);
    }
    final size = controller.value.size;
    if (size.isEmpty) return _poster(fit);
    return FittedBox(
      fit: fit,
      clipBehavior: Clip.hardEdge,
      child: SizedBox.fromSize(size: size, child: VideoPlayer(controller)),
    );
  }

  Widget _identity() {
    final viewer = appStore.state.userAuth.user;
    final avatar = CLAvatar(
      id: widget.anonymous ? null : viewer.activeAvatarSeed,
      name: widget.anonymous ? 'Anonymous member' : viewer.activeDisplayName,
      src: widget.anonymous ? null : viewer.activeAvatarSrc,
      kind: widget.anonymous ? 'anonymous' : viewer.activeEntity?.type,
      size: 36,
    );
    if (widget.post.community?.canInteract != true) return avatar;
    return PopupMenuButton<bool>(
      tooltip: 'Interaction identity',
      padding: EdgeInsets.zero,
      initialValue: widget.anonymous,
      onSelected: widget.onIdentityChanged,
      itemBuilder: (_) => const [
        PopupMenuItem<bool>(value: false, child: Text('Your current profile')),
        PopupMenuItem<bool>(value: true, child: Text('Anonymous member')),
      ],
      child: SizedBox(
        width: 52,
        height: 48,
        child: Stack(
          alignment: Alignment.center,
          children: [
            avatar,
            Positioned(
              right: 7,
              bottom: 5,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: cl(context).surface,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.expand_more_rounded,
                    color: cl(context).text, size: 15),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _caption() {
    final caption = widget.post.caption;
    if (caption.isEmpty) return const SizedBox.shrink();
    const style = TextStyle(
      color: Colors.white,
      fontSize: CLType.title,
      height: 1.35,
      shadows: [Shadow(color: Colors.black87, blurRadius: 6)],
    );
    final collapsed = Text(
      caption.replaceAll(_captionWhitespace, ' ').trim(),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    if (!widget.fullscreen) return collapsed;

    return LayoutBuilder(builder: (context, bounds) {
      final measure = TextPainter(
        text: TextSpan(text: caption, style: style),
        maxLines: 2,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: bounds.maxWidth);
      final canExpand = measure.didExceedMaxLines;
      measure.dispose();
      final scroll = _expanded && canExpand
          ? _captionScroll ??= ScrollController(keepScrollOffset: false)
          : null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (scroll != null)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .3,
              ),
              child: RawScrollbar(
                controller: scroll,
                thumbVisibility: true,
                thumbColor: Colors.white38,
                thickness: 3,
                radius: const Radius.circular(3),
                child: SingleChildScrollView(
                  controller: scroll,
                  padding: const EdgeInsetsDirectional.only(end: 10),
                  child: Text(caption, style: style),
                ),
              ),
            )
          else
            collapsed,
          if (canExpand)
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  _expanded ? 'See less' : 'See more',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: CLType.caption,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
        ],
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = cl(context);
    final playing = _controller?.value.isPlaying ?? false;
    final post = widget.post;
    final fit = widget.fullscreen ? BoxFit.contain : BoxFit.cover;
    final overlays = !widget.commentsOpen;
    final engagement = widget.showEngagement && !post.readOnly;
    final hidePlaybackControls = playing;
    final body = Material(
      color: const Color(0xFF101419),
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.hardEdge,
        children: [
          _video(fit),
          if (overlays)
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xCC070D17),
                    Colors.transparent,
                    Colors.transparent,
                    Color(0xD9070D17),
                  ],
                  stops: [0, .27, .57, 1],
                ),
              ),
            ),
          if (!widget.fullscreen && widget.onOpen != null)
            Semantics(
              button: true,
              label: 'Open Scene by ${post.author.displayName}',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _openViewer,
              ),
            ),
          if (hidePlaybackControls)
            Center(
              child: Semantics(
                container: true,
                label: 'Pause Scene',
                button: true,
                onTap: _playPause,
                customSemanticsActions: post.sceneHasAudio
                    ? {
                        CustomSemanticsAction(
                          label: _muted ? 'Unmute Scene' : 'Mute Scene',
                        ): _mute,
                      }
                    : null,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: _playPause,
                  child: const SizedBox.square(dimension: 60),
                ),
              ),
            ),
          if (!hidePlaybackControls)
            Center(
              child: _loading
                  ? const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : IconButton(
                      tooltip: playing ? 'Pause Scene' : 'Play Scene',
                      onPressed: _source == null ? null : _playPause,
                      color: Colors.white,
                      iconSize: 44,
                      icon: Icon(playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded),
                    ),
            ),
          if (post.sceneHasAudio && !hidePlaybackControls)
            Align(
              alignment: Alignment.center,
              child: SizedBox(
                height: 126,
                width: 42,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: IconButton(
                    tooltip: _muted ? 'Unmute Scene' : 'Mute Scene',
                    onPressed: _mute,
                    color: Colors.white,
                    iconSize: 18,
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints.tightFor(width: 42, height: 38),
                    icon: Icon(_muted
                        ? Icons.volume_off_outlined
                        : Icons.volume_up_outlined),
                  ),
                ),
              ),
            ),
          if (widget.fullscreen && widget.onBack != null)
            Positioned(
              left: 8,
              top: MediaQuery.paddingOf(context).top + 8,
              child: IconButton(
                tooltip: 'Back',
                onPressed: widget.onBack,
                color: Colors.white,
                icon: const Icon(Icons.arrow_back_rounded,
                    size: 27,
                    shadows: [Shadow(color: Colors.black87, blurRadius: 4)]),
              ),
            ),
          if (overlays && widget.options != null)
            Positioned(
              right: 8,
              top: (widget.fullscreen ? MediaQuery.paddingOf(context).top : 0) +
                  8,
              width: 44,
              height: 44,
              child: widget.options!(
                  widget.fullscreen ? _onOptionsMenuVisibilityChanged : null),
            ),
          if (overlays && !widget.fullscreen)
            Positioned(
              left: 16,
              right: widget.options == null ? 16 : 60,
              top: 14,
              child: widget.header,
            ),
          if (overlays)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 140),
              left: 16,
              right: engagement ? 66 : 16,
              bottom: _scrubbing == null ? 20 : 36,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.fullscreen) ...[
                    widget.header,
                    if (post.caption.isNotEmpty) const SizedBox(height: 6),
                  ],
                  if (post.caption.isNotEmpty) _caption(),
                ],
              ),
            ),
          if (engagement)
            Positioned(
              right: 8,
              bottom: 16,
              width: 52,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  if (overlays && (post.community?.canInteract ?? true))
                    _SceneAction(
                      label: 'React',
                      count: post.reactionTotal,
                      onTap: widget.onReact,
                      onLongPress: widget.onChooseReaction,
                      icon: widget.reactionGlyph == null
                          ? const PostGlyph.react(
                              color: Colors.white, size: _railGlyphSize)
                          : Text(widget.reactionGlyph!,
                              style: const TextStyle(fontSize: 24, height: 1)),
                    ),
                  _SceneAction(
                    key: const ValueKey('scene-comments'),
                    label: widget.commentsOpen ? 'Hide comments' : 'Comments',
                    count: post.commentsCount,
                    onTap: widget.onComment == null
                        ? null
                        : () => widget.onComment!.call(_start),
                    icon: const PostGlyph.comment(
                        color: Colors.white, size: _railGlyphSize),
                  ),
                  if (overlays) ...[
                    _SceneAction(
                      label: 'Share',
                      count: post.sharesCount,
                      onTap: widget.onShare,
                      icon: const PostGlyph.share(
                          color: Colors.white, size: _railGlyphSize),
                    ),
                    _SceneAction(
                      label: post.isSaved ? 'Unsave Scene' : 'Save Scene',
                      count: post.savesCount,
                      onTap: widget.onSave,
                      icon: Icon(
                        post.isSaved
                            ? Icons.bookmark_rounded
                            : Icons.bookmark_border_rounded,
                        color: Colors.white,
                        size: _railGlyphSize,
                      ),
                    ),
                    SizedBox(height: 48, child: Center(child: _identity())),
                  ],
                ],
              ),
            ),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: _scrubbing == null ? 18 : 30,
            child: _seekBar(colors.brand),
          ),
        ],
      ),
    );
    if (widget.fullscreen) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: _source == null ? null : _playPause,
        child: body,
      );
    }
    return AspectRatio(
      aspectRatio: 2 / 3,
      child: !widget.autoplay && _heldSource == null
          ? body
          : VisibilityDetector(
              key: _visibilityKey,
              onVisibilityChanged: _onVisibilityChanged,
              child: body,
            ),
    );
  }
}

class _SceneAction extends StatelessWidget {
  const _SceneAction({
    super.key,
    required this.label,
    required this.count,
    required this.icon,
    required this.onTap,
    this.onLongPress,
  });

  final String label;
  final int count;
  final Widget icon;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '$label, $count',
        button: true,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: SizedBox.square(
            dimension: 48,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox.square(
                    dimension: _railGlyphSize, child: Center(child: icon)),
                const SizedBox(height: 2),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '$count',
                      style: const TextStyle(
                        fontSize: CLType.meta,
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
