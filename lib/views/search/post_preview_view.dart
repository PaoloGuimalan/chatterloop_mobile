import 'package:chatterloop_app/core/reusables/widgets/community_identity_toggle.dart';
// The post screen: one post in full, with its reactions, comments and share.
//
// Reached from an Explore content card today, and from the newsfeed once that
// ships - which is why almost nothing lives here. The post itself is [PostCard]
// and the thread is [PostComments]; this screen only fetches the post, hosts
// those two, and keeps its own copy of the post in step with what PostCard
// reports. A feed row will do the same with the same widgets.
//
// The whole screen is one `surface` sheet - white in light mode, the card
// colour in dark. Header, post and comments all sit on it, so there is no seam
// under the AppBar and no floating-card outline around the post. Everything
// that needs to stand out against it (the comment box) uses `input` instead.
//
// The composer is DOCKED to the bottom of the viewport rather than sitting at
// the end of the comment list, matching the conversation screen's input - a
// comment box you have to scroll to find isn't a comment box.

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/feed_api.dart';
import 'package:chatterloop_app/core/requests/newsfeed_api.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_card.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_comments.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/scene_item.dart';
import 'package:chatterloop_app/models/post_models/newsfeed_models.dart';
import 'package:chatterloop_app/models/post_models/post_preview_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:chatterloop_app/core/requests/community_api.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/utils/post_updates.dart';
import 'dart:async';

class PostPreviewScreen extends StatefulWidget {
  final String postId;

  final bool sceneViewer;
  final bool openComments;
  final SceneViewerState? sceneStart;

  const PostPreviewScreen({
    super.key,
    required this.postId,
    this.sceneViewer = false,
    this.openComments = false,
    this.sceneStart,
  });

  @override
  State<PostPreviewScreen> createState() => _PostPreviewScreenState();
}

class _PostPreviewScreenState extends State<PostPreviewScreen> {
  final GlobalKey<PostCommentsState> _commentsKey =
      GlobalKey<PostCommentsState>();
  final ScrollController _scrollController = ScrollController();

  /// Shared with [PostComments]: it sets this when Reply is tapped, the docked
  /// composer below reads it.
  final ValueNotifier<PostComment?> _replyTarget =
      ValueNotifier<PostComment?>(null);

  /// Shared with [PostComments] the same way: it fills this from the post's
  /// live stream, the indicator above the docked composer reads it.
  final ValueNotifier<List<CommentTyper>> _typers =
      ValueNotifier<List<CommentTyper>>(const []);

  PostPreview? _post;
  bool _isLoading = true;
  bool _anonymousComment = false;
  late bool _sceneCommentsOpen;
  bool _useSceneStart = true;
  int _generation = 0;
  StreamSubscription? _identitySubscription;
  late String _actor;
  void _accessChanged() {
    if (_post?.community != null) {
      PostUpdates.instance.clear();
      _load();
    }
  }

  @override
  void initState() {
    super.initState();
    _actor = appStore.state.userAuth.user.entityId;
    _sceneCommentsOpen = widget.openComments;
    _identitySubscription = appStore.onChange.listen((_) {
      final actor = appStore.state.userAuth.user.entityId;
      if (actor != _actor) {
        _actor = actor;
        _useSceneStart = false;
        _load();
      }
    });
    communityChanges.addListener(_accessChanged);
    _load();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _identitySubscription?.cancel();
    communityChanges.removeListener(_accessChanged);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _replyTarget.dispose();
    _typers.dispose();
    super.dispose();
  }

  /// The comment list is a plain Column inside this screen's scroll view, so
  /// paging is driven from here rather than by a nested scrollable.
  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 280) {
      _commentsKey.currentState?.loadMore();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _post = null;
      _isLoading = true;
      _anonymousComment = false;
      _replyTarget.value = null;
      _typers.value = [];
    });
    final result = await FeedApi().getPostPreviewRequest(widget.postId);
    if (!mounted || generation != _generation) return;
    setState(() {
      _post = result;
      if (result?.isScene == true && result?.community?.canInteract == true) {
        _anonymousComment =
            (_useSceneStart ? widget.sceneStart?.anonymous : null) ??
                result?.entityReactionIsAnonymous ??
                false;
      }
      _isLoading = false;
    });
  }

  /// Re-read the post's reaction tallies after somebody ELSE reacted.
  ///
  /// Only `reactions` is replaced - `entityReaction` is the viewer's own
  /// choice, which somebody else reacting cannot change. A full _load() would
  /// also rebuild the media and caption for a change to one number.
  Future<void> _refreshReactionTotals() async {
    final post = _post;
    if (post == null) return;

    final totals =
        await NewsfeedApi().getPostReactionTotalsRequest(post.postId);
    if (!mounted) return;

    setState(() => _post = _post?.copyWith(reactions: totals));
  }

  Future<void> _refresh() async {
    await Future.wait([
      _load(),
      _commentsKey.currentState?.reload() ?? Future<void>.value(),
    ]);
  }

  void _scrollToComments() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      _scrollController.position.maxScrollExtent,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  void _setAnonymousComment(bool value) =>
      setState(() => _anonymousComment = value);

  Widget _comments(PostPreview post) => PostComments(
        key: _commentsKey,
        postId: post.postId,
        community: post.community,
        commentAnonymously: _anonymousComment,
        replyTarget: _replyTarget,
        realtime: true,
        typers: _typers,
        onPostReaction: _refreshReactionTotals,
        onCountChanged: (delta) => setState(() {
          final current = _post;
          if (current != null) {
            _post =
                current.copyWith(commentsCount: current.commentsCount + delta);
          }
        }),
      );

  List<Widget> _commentComposer(PostPreview post) => [
        CommentTypingIndicator(typers: _typers),
        if (post.community?.canInteract == true)
          CommunityIdentityToggle(
            title: 'Comment anonymously',
            subtitle:
                _anonymousComment ? 'Anonymous member' : 'Your current profile',
            value: _anonymousComment,
            onChanged: _setAnonymousComment,
          ),
        if (post.community == null || post.community!.canInteract)
          ValueListenableBuilder<PostComment?>(
            valueListenable: _replyTarget,
            builder: (context, replyingTo, _) => CommentComposer(
              key: ValueKey(
                  '${post.community?.entityId}:$_actor:$_anonymousComment'),
              community: post.community,
              isAnonymous: _anonymousComment,
              onSubmitAttachment: post.community == null
                  ? null
                  : (text, attachment, token) async =>
                      await _commentsKey.currentState?.submitComment(text,
                          attachment: attachment, authToken: token) ??
                      false,
              replyingToName: replyingTo?.author.displayName,
              mentionHandle: replyMentionHandleFor(replyingTo),
              onCancelReply: () => _replyTarget.value = null,
              onTyping: () => _commentsKey.currentState?.broadcastTyping(),
              onSubmit: (text) async {
                await _commentsKey.currentState?.submitComment(text);
              },
            ),
          ),
      ];

  void _closeSceneComments() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _sceneCommentsOpen = false;
      _replyTarget.value = null;
      _typers.value = [];
    });
  }

  void _toggleSceneComments() {
    if (_sceneCommentsOpen) {
      _closeSceneComments();
    } else {
      setState(() => _sceneCommentsOpen = true);
    }
  }

  void _backFromScene() {
    FocusManager.instance.primaryFocus?.unfocus();
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      GoRouter.maybeOf(context)?.go('/');
    }
  }

  void _postDeleted() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      setState(() => _post = null);
    }
  }

  Widget _sceneViewer(PostPreview post, CLPalette p) => LayoutBuilder(
        builder: (context, bounds) => TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: _sceneCommentsOpen ? 1 : 0),
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeInOut,
          child: _sceneCommentsPanel(post, p),
          builder: (context, progress, comments) => Column(
            children: [
              Expanded(
                child: PostCard(
                  post: post,
                  sceneFullscreen: true,
                  onSceneBack: _backFromScene,
                  sceneCommentsOpen: _sceneCommentsOpen,
                  sceneStart: _useSceneStart ? widget.sceneStart : null,
                  sceneAnonymous: _anonymousComment,
                  onSceneIdentityChanged: _setAnonymousComment,
                  onComment: _toggleSceneComments,
                  onChanged: (updated) => setState(() => _post = updated),
                  onDeleted: _postDeleted,
                ),
              ),
              if (progress > 0)
                ClipRect(
                  child: Align(
                    alignment: Alignment.topCenter,
                    heightFactor: progress,
                    child: SizedBox(
                      height: bounds.maxHeight * .7,
                      child: ExcludeSemantics(
                        excluding: !_sceneCommentsOpen,
                        child: IgnorePointer(
                          ignoring: !_sceneCommentsOpen,
                          child: comments,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );

  Widget _sceneCommentsPanel(PostPreview post, CLPalette p) => ColoredBox(
      color: p.surface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text('Comments',
                      style: TextStyle(
                          fontSize: CLType.title,
                          fontWeight: FontWeight.w700,
                          color: p.text)),
                ),
                IconButton(
                  tooltip: 'Close comments',
                  onPressed: _closeSceneComments,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: p.border),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () =>
                  _commentsKey.currentState?.reload() ?? Future<void>.value(),
              child: ListView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(vertical: 6),
                children: [_comments(post)],
              ),
            ),
          ),
          ..._commentComposer(post),
        ],
      ));

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final post = _post;
    final scene = post?.isScene == true || widget.sceneViewer;
    if (scene) {
      final usable =
          post?.isScene == true && post?.isHiddenCommunityPost != true;
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: PopScope(
          canPop: !_sceneCommentsOpen || _isLoading || !usable,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _sceneCommentsOpen && usable) _closeSceneComments();
          },
          child: CLScreen(
            backgroundColor: const Color(0xFF101419),
            body: _isLoading
                ? Center(child: CircularProgressIndicator(color: p.brand))
                : usable
                    ? _sceneViewer(post!, p)
                    : const Center(
                        child: Text('Scene unavailable',
                            style: TextStyle(color: Colors.white)),
                      ),
          ),
        ),
      );
    }

    return CLScreen(
      backgroundColor: p.surface,
      appBar: AppBar(
        title: const Text("Post"),
        // Matched to the body so the header doesn't read as its own slab.
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        // Android tints a scrolled-under AppBar by default, which would
        // reintroduce exactly the contrast this is avoiding.
        scrolledUnderElevation: 0,
        elevation: 0,
      ),
      body: _isLoading
          ? Center(child: CircularProgressIndicator(color: p.brand))
          : post == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: CLEmptyState(
                      icon: Icons.article_outlined,
                      iconBg: p.surface2,
                      iconColor: p.text2,
                      iconBorderColor: p.border,
                      title: "Post unavailable",
                      // Broken by hand at the comma: as one run it wrapped on
                      // a phone with "it." alone on the second line.
                      subtitle:
                          "It may have been deleted,\nor you may not have access to it.",
                    ),
                  ),
                )
              : Column(
                  children: [
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: _refresh,
                        child: ListView(
                          controller: _scrollController,
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.zero,
                          children: [
                            PostCard(
                              post: post,
                              // No onOpen: this IS the post's own screen.
                              onComment: _scrollToComments,
                              onChanged: (updated) =>
                                  setState(() => _post = updated),
                              onDeleted: _postDeleted,
                            ),
                            Divider(height: 1, color: p.border),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                            ),
                            _comments(post),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                            ),
                          ],
                        ),
                      ),
                    ),
                    ..._commentComposer(post),
                  ],
                ),
    );
  }
}
