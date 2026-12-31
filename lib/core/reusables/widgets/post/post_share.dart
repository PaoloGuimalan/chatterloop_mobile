// Feed reposts keep the original post as a reference. Chat and Moment shares
// use their own entry points from the share menu.
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/reusables/widgets/event_announcement_card.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/core/requests/feed_api.dart';
import 'package:chatterloop_app/core/requests/newsfeed_api.dart';
import 'package:chatterloop_app/core/reusables/widgets/link_preview_card.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_attachments.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_card.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_composer_screen.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_tagging.dart';
import 'package:chatterloop_app/core/ui/cl_alerts.dart';
import 'package:chatterloop_app/core/utils/date_words.dart';
import 'package:chatterloop_app/models/post_models/post_preview_model.dart';
import 'package:chatterloop_app/models/user_models/community_model.dart';
import 'package:chatterloop_app/models/user_models/search_result_model.dart';
import 'package:flutter/material.dart';

import 'community_destination_picker.dart';

/// Opens the full-screen share composer. Resolves true after a repost.
Future<bool> showSharePostSheet(
  BuildContext context, {
  PostPreview? post,
  CalendarEvent? event,
}) async {
  assert((post == null) != (event == null));
  // The destination policy depends on the route that opened the composer.
  final allowCommunity = communityDestinationAllowed(context);
  FocusManager.instance.primaryFocus?.unfocus();
  final result = await Navigator.of(context, rootNavigator: true).push<bool>(
    MaterialPageRoute(
      builder: (_) => _SharePostScreen(
          post: post, event: event, allowCommunity: allowCommunity),
    ),
  );
  return result == true;
}

class _SharePostScreen extends StatefulWidget {
  const _SharePostScreen(
      {required this.post, required this.event, required this.allowCommunity});

  final PostPreview? post;
  final CalendarEvent? event;
  final bool allowCommunity;

  @override
  State<_SharePostScreen> createState() => _SharePostScreenState();
}

class _SharePostScreenState extends State<_SharePostScreen> {
  final _caption = TextEditingController();
  final _author = appStore.state.userAuth.user;
  String _privacy = 'public';
  bool _sharing = false;
  List<SearchResultUser> _tagged = const [];
  bool _anonymous = false;
  late final _privateSource =
      widget.post?.community?.isPrivate == true ? widget.post?.community : null;
  late Community? _community = widget.allowCommunity ? _privateSource : null;

  bool get _canShare =>
      _privateSource == null || _community?.entityId == _privateSource.entityId;
  bool get _sameActor =>
      _author.entityId == appStore.state.userAuth.user.entityId;

  void _setDestination(Community? destination) {
    if (_sharing ||
        !_sameActor ||
        destination?.entityId == _community?.entityId ||
        _privateSource != null) {
      return;
    }
    setState(() {
      _community = destination;
      _anonymous = false;
    });
  }

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  void _removeTag(SearchResultUser entity) {
    setState(() => _tagged =
        _tagged.where((item) => item.entityId != entity.entityId).toList());
  }

  Future<void> _share() async {
    if (_sharing || !_canShare) return;
    if (!_sameActor) {
      CLAlerts.show('Your profile changed. Reopen the share composer.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _sharing = true);
    final token = await ApiClient.instance.readToken();
    if (!mounted || ModalRoute.of(context)?.isActive != true) return;
    if (!_sameActor) {
      setState(() => _sharing = false);
      return;
    }

    final community = _community;
    final ok = await NewsfeedApi(authToken: token).sharePostRequest(
      postId: widget.post?.postId,
      sharedEvent: widget.event?.shareReference,
      caption: _caption.text.trim(),
      privacy: community == null
          ? _privacy
          : community.isPrivate
              ? 'private'
              : 'public',
      taggedEntityIds: _tagged.map((entity) => entity.entityId).toList(),
      communityEntityId: community?.entityId,
      isAnonymous: community == null ? null : _anonymous,
    );
    if (!mounted || ModalRoute.of(context)?.isActive != true) return;
    if (ok && _sameActor) {
      finishPostComposer(context, true);
    } else {
      setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    return PostComposerScreen(
      title: widget.event == null ? 'Share post' : 'Share event',
      submitLabel: _sharing ? 'Sharing…' : 'Share',
      author: _author,
      privacy: _privacy,
      community: _community,
      anonymous: _anonymous,
      showDestinationSummary: widget.allowCommunity,
      onAnonymousChanged: (value) => setState(() => _anonymous = value),
      busy: _sharing,
      status: _sharing ? 'Sharing…' : null,
      notice:
          _canShare ? null : 'Open the community to share this private post.',
      onSubmit: _canShare ? _share : null,
      onAudienceChanged:
          _canShare ? (value) => setState(() => _privacy = value) : null,
      destination: widget.allowCommunity
          ? (intro) => PostComposerDestination(
                intro: intro,
                selected: _community,
                taggedEntityIds:
                    _tagged.map((entity) => entity.entityId).toList(),
                privateSource: _privateSource,
                enabled: !_sharing,
                onChanged: _setDestination,
              )
          : null,
      tags: _canShare
          ? TagEntityPicker(
              communityEntityId: _community?.entityId,
              selected: _tagged,
              enabled: !_sharing,
              onChanged: (next) => setState(() => _tagged = next),
            )
          : null,
      tagCount: _tagged.length,
      write: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PostComposerCaption(
              controller: _caption,
              optional: true,
              enabled: _canShare && !_sharing),
          if (_tagged.isNotEmpty) ...[
            const SizedBox(height: 13),
            PostTagChips(
                selected: _tagged, onRemove: _sharing ? null : _removeTag),
          ],
          const SizedBox(height: 18),
          Text(widget.event == null ? 'Post to share' : 'Event to share',
              style: TextStyle(
                  color: p.text,
                  fontSize: CLType.sectionTitle,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          if (widget.event case final event?)
            EventAnnouncementCard(event: event, showActions: false)
          else
            _SharedPostPreviewRecursive(post: widget.post!),
        ],
      ),
    );
  }
}

class _SharedPostPreviewRecursive extends StatefulWidget {
  final PostPreview post;
  final int depth;
  final int maxDepth;

  const _SharedPostPreviewRecursive({
    required this.post,
    this.depth = 0,
    this.maxDepth = 6,
  });

  @override
  State<_SharedPostPreviewRecursive> createState() =>
      _SharedPostPreviewRecursiveState();
}

class _SharedPostPreviewRecursiveState
    extends State<_SharedPostPreviewRecursive> {
  Future<PostPreview?>? _sharedFuture;

  @override
  void initState() {
    super.initState();
    _syncSharedFuture();
  }

  @override
  void didUpdateWidget(covariant _SharedPostPreviewRecursive oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.postId != widget.post.postId ||
        oldWidget.post.sharedPostId != widget.post.sharedPostId ||
        oldWidget.post.isShared != widget.post.isShared ||
        oldWidget.depth != widget.depth) {
      _syncSharedFuture();
    }
  }

  void _syncSharedFuture() {
    final sharedId = widget.post.sharedPostId;
    if (widget.post.isShared &&
        sharedId != null &&
        sharedId.isNotEmpty &&
        widget.depth < widget.maxDepth) {
      _sharedFuture = FeedApi().getPostPreviewRequest(sharedId);
      return;
    }
    _sharedFuture = null;
  }

  Widget _unavailable(String text) {
    final p = cl(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(CLRadii.md),
        border: Border.all(color: p.border),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: CLType.caption, color: p.text3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final post = widget.post;
    if (post.isScene) {
      return PostCard(
        post: post.copyWith(readOnly: true),
        showEngagement: false,
        showOptions: false,
      );
    }
    final audience = switch (post.effectivePrivacyStatus) {
      'public' => 'Public',
      'connections' => 'Connections',
      'private' => post.community == null ? 'Only me' : 'Members only',
      _ => 'Limited audience',
    };
    final metadata = [
      if (post.datePosted case final posted?) timeSinceShort(posted),
      audience,
    ].join(' · ');

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(CLRadii.md),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              CLAvatar(
                id: post.author.entityId,
                entityId: post.author.presenceEntityId,
                name: post.author.displayName,
                src: post.author.profile,
                kind: post.author.type,
                size: 34,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                        child: Text(
                          post.author.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: CLType.title,
                              fontWeight: FontWeight.w700,
                              color: p.text),
                        ),
                      ),
                      ...clEntityMarkers(
                        context,
                        isVerified: post.author.isVerified,
                        isPage: post.author.isPage,
                        isBot: post.author.type == 'bot',
                      ),
                    ]),
                    const SizedBox(height: 2),
                    Text(
                      metadata,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontSize: CLType.caption, color: p.text2),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (post.community != null) ...[
            const SizedBox(height: 4),
            Text.rich(TextSpan(
                children: postDestinationSpans(context, post,
                    baseStyle:
                        TextStyle(fontSize: CLType.caption, color: p.text2),
                    linkColor: p.text))),
          ],
          if (post.caption.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              post.caption,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: CLType.title,
                height: 1.42,
                color: p.text,
              ),
            ),
          ],
          if (post.contentType == 'event') ...[
            const SizedBox(height: 10),
            EventAnnouncementCard(event: post.event, showActions: false),
          ],
          if (post.linkPreview != null) ...[
            const SizedBox(height: 10),
            LinkPreviewCard(preview: post.linkPreview),
          ],
          if (displayableReferences(post.references).isNotEmpty) ...[
            const SizedBox(height: 10),
            // The repost preview uses video thumbnails.
            PostAttachments(references: post.references, playInline: false),
          ],
          if (post.isShared) ...[
            const SizedBox(height: 10),
            Builder(
              builder: (_) {
                if (widget.depth >= widget.maxDepth) {
                  return _unavailable('Nested shared post limit reached.');
                }
                final future = _sharedFuture;
                if (future == null) {
                  return _unavailable('Original shared post is unavailable.');
                }
                return FutureBuilder<PostPreview?>(
                  future: future,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return _unavailable('Loading shared post...');
                    }
                    final nested = snapshot.data;
                    if (nested == null) {
                      return _unavailable(
                          'Original shared post is unavailable.');
                    }
                    return _SharedPostPreviewRecursive(
                      post: nested,
                      depth: widget.depth + 1,
                      maxDepth: widget.maxDepth,
                    );
                  },
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
