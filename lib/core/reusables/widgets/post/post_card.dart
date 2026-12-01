// One post: author header, caption, link preview, attachments, reaction tally
// and the action bar. The Flutter counterpart of webapp's PostItem.
//
// THIS is the unit the newsfeed will repeat. It is deliberately presentational
// plus self-contained interaction: it owns the optimistic reaction update
// (because that has to feel instant and the owner shouldn't have to
// re-implement it per surface) but nothing else. It does not fetch the post,
// does not own comments, and does not know whether it's alone on a screen or
// one row of a list.
//
// A feed row and the post screen therefore differ only in what they pass:
//
//   feed row     PostCard(post: ..., onOpen: () => push('/post/<id>'))
//   post screen  PostCard(post: ..., onOpen: null) + PostComments below it

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/newsfeed_api.dart';
import 'package:chatterloop_app/core/requests/community_api.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/requests/feed_api.dart';
import 'package:chatterloop_app/core/reusables/widgets/link_preview_card.dart';
import 'package:chatterloop_app/core/reusables/widgets/community_name.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_attachments.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_composer.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_options.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_reactions.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_send.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_share.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_tagging.dart';
import 'package:chatterloop_app/core/utils/date_words.dart';
import 'package:chatterloop_app/core/utils/hashtags.dart';
import 'package:chatterloop_app/core/utils/post_updates.dart';
import 'package:chatterloop_app/models/post_models/post_preview_model.dart';
import 'package:chatterloop_app/models/user_models/community_model.dart';
import 'package:chatterloop_app/core/ui/cl_alerts.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class PostCard extends StatefulWidget {
  final PostPreview post;

  /// Called with the updated post after any local change (a reaction), so the
  /// owner can keep its own copy - a feed's list item, or the screen's state.
  final ValueChanged<PostPreview>? onChanged;

  /// Marks this as a ROW rather than the post's own screen, and says where
  /// "open the post" goes. Null on the screen itself, where there is nowhere
  /// further to go.
  ///
  /// It no longer makes the body tappable - only the comment affordances open
  /// a post now, so that tapping a video plays it and tapping a link follows
  /// it, rather than either navigating away. What this still decides is what
  /// differs between a row and a screen: the caption clamps in a row.
  final VoidCallback? onOpen;

  /// Where the comment action goes - the ONLY route from a row into the post.
  /// Null renders the count as plain text.
  final VoidCallback? onComment;

  /// Fired after the options menu deletes this post. A feed drops the row; the
  /// post screen pops. Null hides nothing - the menu still offers Delete, it
  /// just leaves the caller to notice, so surfaces that can react pass this.
  final VoidCallback? onDeleted;

  /// False hides the reaction summary and the react/comment/share row while
  /// keeping the full body (header/caption/media).
  ///
  /// Separate from [showOptions] because the two are not the same question. A
  /// nested shared post wants neither. An ARCHIVED post wants no engagement -
  /// nobody else can see it, so there is no one to react - but very much
  /// wants its options: Unarchive lives there, and without it the archive is
  /// a screen you cannot act on.
  final bool showEngagement;

  /// False hides the ⋯ menu. Only a nested shared post does this: its options
  /// belong to the original, which the reader can open in its own right.
  final bool showOptions;

  /// Current nesting depth when rendering shared-post recursion.
  final int sharedDepth;

  /// Safety cap against accidental cyclic share chains.
  final int maxSharedDepth;

  const PostCard({
    super.key,
    required this.post,
    this.onChanged,
    this.onOpen,
    this.onComment,
    this.onDeleted,
    this.showEngagement = true,
    this.showOptions = true,
    this.sharedDepth = 0,
    this.maxSharedDepth = 6,
  });

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  bool _reactionBusy = false;
  bool _communityUnavailable = false;
  PostPreview? _validatedPost;
  int _accessGeneration = 0;
  Future<void> _communityChanged() async {
    if (widget.post.readOnly) return;
    if (widget.post.community == null) {
      _syncSharedPostFuture();
      if (mounted) setState(() {});
      return;
    }
    final generation = ++_accessGeneration;
    final actor = appStore.state.userAuth.user.entityId;
    setState(() {
      _communityUnavailable = true;
      _validatedPost = null;
    });
    final fresh = await FeedApi().getPostPreviewRequest(widget.post.postId);
    if (!mounted ||
        generation != _accessGeneration ||
        actor != appStore.state.userAuth.user.entityId) {
      return;
    }
    setState(() {
      _validatedPost = fresh;
      _communityUnavailable = fresh == null;
    });
  }

  Future<PostPreview?>? _sharedPostFuture;
  String? _sharedPostId;

  @override
  void initState() {
    super.initState();
    PostUpdates.instance.addListener(_postUpdated);
    communityChanges.addListener(_communityChanged);
    communityPostChanges.addListener(_postStateChanged);
    _syncSharedPostFuture();
  }

  void _postUpdated() {
    if (mounted) setState(() {});
  }

  void _postStateChanged() {
    final change = communityPostChanges.value;
    if (change?.postId == widget.post.postId ||
        change?.postId == widget.post.sharedPostId) {
      _communityChanged();
    }
  }

  @override
  void dispose() {
    PostUpdates.instance.removeListener(_postUpdated);
    communityChanges.removeListener(_communityChanged);
    communityPostChanges.removeListener(_postStateChanged);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant PostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post != widget.post) _validatedPost = null;

    if (oldWidget.post.postId != widget.post.postId ||
        oldWidget.post.isShared != widget.post.isShared ||
        oldWidget.post.sharedPostId != widget.post.sharedPostId) {
      _syncSharedPostFuture();
    }
  }

  void _syncSharedPostFuture() {
    final sharedId = widget.post.sharedPostId;
    if (widget.post.isShared &&
        sharedId != null &&
        sharedId.isNotEmpty &&
        widget.sharedDepth < widget.maxSharedDepth) {
      _sharedPostId = sharedId;
      _sharedPostFuture = FeedApi().getPostPreviewRequest(sharedId);
      return;
    }

    _sharedPostId = null;
    _sharedPostFuture = null;
  }

  PostPreview get _post =>
      PostUpdates.instance.resolve(_validatedPost ?? widget.post);

  Future<void> _react() async {
    if (_reactionBusy) return;
    if (_post.community != null && !_post.community!.canInteract) {
      CLAlerts.show('Join this community to react.');
      return;
    }
    final original = _post;
    final actor = appStore.state.userAuth.user.entityId;
    bool? identity;
    final communityChoice = _post.community == null
        ? null
        : await showCommunityReactionPicker(context,
            currentEmojiId: _post.entityReaction,
            currentIsAnonymous: _post.entityReactionIsAnonymous);
    if (!mounted) return;
    final picked = _post.community == null
        ? await showReactionPicker(context,
            currentEmojiId: _post.entityReaction)
        : communityChoice?.emoji;
    identity = communityChoice?.isAnonymous;
    final token = await ApiClient.instance.readToken();
    if (actor != appStore.state.userAuth.user.entityId) return;
    if (picked == null || !mounted) return;

    final method = identity != null && _post.entityReaction != null
        ? ReactionMethod.swap
        : reactionMethodFor(
            currentEmojiId: _post.entityReaction,
            tappedEmojiId: picked.emojiId,
          );
    final removing = method == ReactionMethod.remove;

    final optimistic = _post.copyWith(
      reactions: applyReactionLocally(
        current: _post.reactions,
        // Both sides are emoji IDS - that's what the server's tallies are
        // keyed by, and what entity_reaction holds.
        previousEmojiId: _post.entityReaction,
        nextEmojiId: removing ? null : picked.emojiId,
      ),
      entityReaction: removing ? null : picked.emojiId,
      clearEntityReaction: removing,
      entityReactionIsAnonymous: identity,
    );

    setState(() => _reactionBusy = true);
    widget.onChanged?.call(optimistic);

    final ok = await NewsfeedApi(authToken: token).setPostReactionRequest(
      postId: _post.postId,
      emojiId: picked.emojiId,
      method: method,
      isAnonymous: identity,
    );
    if (!mounted || actor != appStore.state.userAuth.user.entityId) return;
    setState(() => _reactionBusy = false);

    if (!ok) {
      // Roll back to exactly what was on screen before the tap.
      widget.onChanged?.call(original);
      return;
    }

    if (original.community != null) {
      final fresh = await FeedApi().getPostPreviewRequest(original.postId);
      if (!mounted || actor != appStore.state.userAuth.user.entityId) return;
      if (fresh == null) {
        communityChanges.value++;
      } else {
        widget.onChanged?.call(fresh);
      }
      return;
    }
    // Reconcile against the server once it has accepted: another viewer may
    // have reacted in the meantime, and the optimistic arithmetic only knew
    // about this device's change.
    final totals =
        await NewsfeedApi().getPostReactionTotalsRequest(_post.postId);
    if (!mounted || totals.isEmpty) return;
    widget.onChanged?.call(optimistic.copyWith(reactions: totals));
  }

  /// Share offers both ways to share - to your feed, or into your chats - as
  /// webapp's SharePostButton does. "Send in message" reports its own outcome
  /// (post_send.dart); the feed repost is confirmed here as it always was.
  Future<void> _share() async {
    if (_post.community?.isPrivate == true) {
      if (!_post.community!.isMember) {
        CLAlerts.show('Only members of this community can open this post.');
        return;
      }
      // Private sources can only be reposted inside the same community.
      final shared = await showSharePostSheet(context, post: _post);
      if (mounted && shared) {
        CLAlerts.show('Shared in ${_post.community!.name}',
            type: CLAlertType.success);
      }
      return;
    }
    final choice = await showShareOptionsSheet(context);
    if (!mounted || choice == null) return;

    if (choice == ShareChoice.inMessage) {
      await showSendPostSheet(context, post: _post);
      return;
    }
    if (choice == ShareChoice.toMoment) {
      context.push('/moments/new', extra: _post);
      return;
    }

    final shared = await showSharePostSheet(context, post: _post);
    if (!mounted || !shared) return;
    CLAlerts.show("Shared to your feed", type: CLAlertType.success);
  }

  Widget _sharedUnavailableCard(CLPalette p, {String? label}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(CLRadii.md),
        border: Border.all(color: p.border),
      ),
      child: Text(
        label ?? 'Original shared post is unavailable.',
        style: TextStyle(fontSize: CLType.caption, color: p.text3),
      ),
    );
  }

  Widget _sharedPostCard(CLPalette p) {
    final future = _sharedPostFuture;
    if (widget.sharedDepth >= widget.maxSharedDepth) {
      return _sharedUnavailableCard(
        p,
        label: 'Nested shared post limit reached.',
      );
    }

    if (future == null || _sharedPostId == null) {
      return _sharedUnavailableCard(p);
    }

    return FutureBuilder<PostPreview?>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: p.surface2,
              borderRadius: BorderRadius.circular(CLRadii.md),
              border: Border.all(color: p.border),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: p.brand,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  'Loading shared post...',
                  style: TextStyle(fontSize: CLType.caption, color: p.text3),
                ),
              ],
            ),
          );
        }

        final shared = snapshot.data;
        if (shared == null) return _sharedUnavailableCard(p);

        return ClipRRect(
          borderRadius: BorderRadius.circular(CLRadii.md),
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(CLRadii.md),
              border: Border.all(color: p.border),
            ),
            child: PostCard(
              post: _post.readOnly ? shared.copyWith(readOnly: true) : shared,
              onOpen: () => context.push('/post/${shared.postId}'),
              showEngagement: false,
              showOptions: false,
              sharedDepth: widget.sharedDepth + 1,
              maxSharedDepth: widget.maxSharedDepth,
            ),
          ),
        );
      },
    );
  }

  void _openAuthor() {
    final author = _post.author;
    if (!author.canOpenProfile) return;
    context.push(author.isCommunity
        ? '/communities/${Uri.encodeComponent(author.realmId ?? author.handle)}'
        : author.isRealm
            ? '/realm/${author.handle}'
            : '/user/${author.handle}');
  }

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    if (_communityUnavailable ||
        (_post.isHiddenCommunityPost && !_post.readOnly)) {
      return const Padding(
          padding: EdgeInsets.all(14),
          child: Text('Community post unavailable',
              style: TextStyle(fontSize: CLType.body)));
    }
    final post = _post;
    final privacyIcon = postPrivacyIcon(post.effectivePrivacyStatus);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Row(
            children: [
              InkWell(
                onTap: post.author.canOpenProfile ? _openAuthor : null,
                borderRadius: BorderRadius.circular(CLRadii.pill),
                child: CLAvatar(
                  id: post.author.entityId,
                  entityId: post.author.presenceEntityId,
                  name: post.author.displayName,
                  src: post.author.profile,
                  kind: post.author.type,
                  size: 38,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Author + "is with A, B and C" as ONE wrapping sentence.
                    // Spans, not a Row of widgets: a Row can't wrap mid-phrase,
                    // so a couple of tagged names would either overflow or push
                    // the author's own name to an ellipsis.
                    Text.rich(
                      TextSpan(children: [
                        if (post.author.isCommunity)
                          ...communityNameSpans(
                            context,
                            Community(
                                realmId:
                                    post.author.realmId ?? post.author.handle,
                                entityId: post.author.entityId,
                                name: post.author.displayName,
                                isVerified: post.author.isVerified),
                            style: TextStyle(
                                fontSize: CLType.title,
                                fontWeight: FontWeight.w700,
                                color: p.text),
                            scaleWithParagraph: true,
                            onTap:
                                post.author.canOpenProfile ? _openAuthor : null,
                          )
                        else
                          TextSpan(
                            text: post.author.displayName,
                            style: TextStyle(
                              fontSize: CLType.title,
                              fontWeight: FontWeight.w700,
                              color: p.text,
                            ),
                            recognizer: post.author.canOpenProfile
                                ? (TapGestureRecognizer()..onTap = _openAuthor)
                                : null,
                          ),
                        if (post.author.isVerified && !post.author.isCommunity)
                          const TextSpan(text: "\u00A0\u2060"),
                        if (post.author.isVerified && !post.author.isCommunity)
                          TextSpan(
                            text: String.fromCharCode(Icons.verified.codePoint),
                            style: TextStyle(
                              fontFamily: Icons.verified.fontFamily,
                              package: Icons.verified.fontPackage,
                              fontSize: 14,
                              color: p.brand,
                            ),
                          ),
                        // "Marisse changed profile picture" - web puts this
                        // right after the name, before any tagging summary.
                        // These posts ARE the account update; the server writes
                        // the avatar and files the post in one go.
                        if (post.isProfilePicturePost || post.isCoverPhotoPost)
                          TextSpan(
                            text: post.isProfilePicturePost
                                ? " changed profile picture"
                                : " changed cover photo",
                            style: TextStyle(
                                fontSize: CLType.title, color: p.text2),
                          ),
                        ...postDestinationSpans(
                          context,
                          post,
                          baseStyle:
                              TextStyle(fontSize: CLType.title, color: p.text2),
                          linkColor: p.text,
                          scaleCommunityWithParagraph: true,
                        ),
                      ]),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (post.datePosted != null ||
                        post.isArchived ||
                        privacyIcon != null) ...[
                      const SizedBox(height: 2),
                      GestureDetector(
                        onTap: post.author.canOpenProfile ? _openAuthor : null,
                        // Spans rather than a Row for the same reason the line
                        // above uses them: "2h ago + Archived" has to be able
                        // to wrap, and a Row can't.
                        child: Text.rich(
                          TextSpan(
                            style: TextStyle(
                                fontSize: CLType.caption, color: p.text3),
                            children: [
                              // Before the date, at the same size as the
                              // Archived marker beside it - an icon on its own,
                              // since a word for every post's audience would be
                              // noise on the common case (public).
                              if (privacyIcon != null) ...[
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  // A step up from the 12 it shares this line
                                  // with: the archived marker has a WORD next
                                  // to it, so it reads at any size, while this
                                  // one has to carry its whole meaning alone.
                                  child: Icon(privacyIcon,
                                      size: 15, color: p.text3),
                                ),
                                // Same dot the Archived marker uses, so the
                                // three parts of this line separate the same
                                // way rather than one of them just sitting
                                // next to the date.
                                if (post.datePosted != null)
                                  const TextSpan(text: " · "),
                              ],
                              if (post.datePosted != null)
                                TextSpan(text: timeSince(post.datePosted!)),
                              if (post.isEdited)
                                const TextSpan(text: ' · Edited'),
                              // Archiving doesn't remove the row from the
                              // author's own profile, so without this the
                              // menu's only feedback would be the label
                              // flipping to "Unarchive" next time it's opened.
                              if (post.isArchived) ...[
                                if (post.datePosted != null)
                                  const TextSpan(text: " \u00B7 "),
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 3),
                                    child: Icon(Icons.archive_outlined,
                                        size: 12, color: p.text3),
                                  ),
                                ),
                                const TextSpan(text: "Archived"),
                              ],
                            ],
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.showOptions && !post.readOnly)
                PostOptionsButton(
                  post: post,
                  onChanged: widget.onChanged,
                  onDeleted: widget.onDeleted,
                ),
            ],
          ),
        ),
        if (post.caption.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            // Deliberately NOT a tap target for opening the post. The comment
            // affordances are the only way in - so a tap anywhere else in a row
            // (a link, a video, a tagged name) does what it looks like it does
            // instead of navigating away mid-gesture.
            child: GestureDetector(
              child: Text.rich(
                TextSpan(
                  // hashtagifySpans rather than linkifySpans: it linkifies
                  // everything that is not a hashtag, so URLs behave exactly
                  // as before and #tags become tappable on top of that.
                  children: hashtagifySpans(
                    post.caption,
                    TextStyle(
                        fontSize: CLType.title, height: 1.45, color: p.text),
                    hashtagColor: p.brand,
                    onHashtagTap: (name) => openHashtagTopic(context, name),
                  ),
                ),
                // A feed row clamps; the post screen shows the lot.
                maxLines: widget.onOpen == null ? null : 6,
                overflow: widget.onOpen == null
                    ? TextOverflow.clip
                    : TextOverflow.ellipsis,
              ),
            ),
          ),
        if (post.isShared)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: _sharedPostCard(p),
          ),
        if (post.linkPreview != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: LinkPreviewCard(preview: post.linkPreview),
          ),
        // A shared post's own references are a pointer to the original, not
        // media - PostAttachments filters those out, so this is safe to call
        // unconditionally and renders nothing for a share.
        if (displayableReferences(post.references).isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            // Plays in place wherever it appears, feed row included - a video
            // you have to open a screen to watch isn't a feed. Safe to do in
            // both at once because the row and the screen share ONE controller
            // per url; see SharedVideoControllers.
            child: PostAttachments(references: post.references),
          ),
        if (widget.showEngagement && !post.readOnly)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: Row(
              children: [
                ReactionSummary(reactions: post.reactions, onTap: _react),
                const Spacer(),
                if (post.commentsCount > 0)
                  InkWell(
                    onTap: widget.onComment ?? widget.onOpen,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        "${post.commentsCount} ${post.commentsCount == 1 ? 'comment' : 'comments'}",
                        style: TextStyle(
                          fontSize: CLType.caption,
                          color: p.text3,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (widget.showEngagement && !post.readOnly)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Divider(height: 1, color: p.border),
          ),
        if (widget.showEngagement && !post.readOnly)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                if (post.community?.canInteract ?? true)
                  Expanded(
                    child: _PostAction(
                      // Reacting reads as the primary action, so it shows WHICH
                      // reaction is yours rather than a generic thumb.
                      icon: Icons.emoji_emotions_outlined,
                      glyph: ReactionPalette.glyphFor(post.entityReaction),
                      label: post.entityReaction != null ? "Reacted" : "React",
                      active: post.entityReaction != null,
                      onTap: _reactionBusy ? null : _react,
                    ),
                  ),
                Expanded(
                  child: _PostAction(
                    icon: Icons.mode_comment_outlined,
                    label: "Comment",
                    onTap: widget.onComment ?? widget.onOpen,
                  ),
                ),
                Expanded(
                  child: _PostAction(
                    // Webapp uses Phosphor's PiShareFat: a solid arrow pointing
                    // right, NOT Material's share-node glyph (the three connected
                    // dots, which on Android reads as "open the OS share sheet" -
                    // a different action from sharing to your feed). A mirrored
                    // reply arrow is Material's nearest equivalent.
                    icon: Icons.reply,
                    mirrorIcon: true,
                    label: "Share",
                    onTap: _share,
                  ),
                ),
              ],
            ),
          ),
        if (!widget.showEngagement) const SizedBox(height: 12),
      ],
    );
  }
}

class _PostAction extends StatelessWidget {
  final IconData icon;

  /// Replaces [icon] when set - the emoji the viewer actually reacted with.
  final String? glyph;

  /// Flips [icon] horizontally - what turns a reply arrow into a share arrow.
  final bool mirrorIcon;
  final String label;
  final bool active;
  final VoidCallback? onTap;

  const _PostAction({
    required this.icon,
    this.glyph,
    this.mirrorIcon = false,
    required this.label,
    this.active = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final color = active ? p.brand : p.text2;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(CLRadii.sm),
      child: Opacity(
        opacity: onTap == null ? 0.55 : 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (glyph != null)
                Text(glyph!, style: const TextStyle(fontSize: 16))
              else if (mirrorIcon)
                Transform.flip(
                  flipX: true,
                  child: Icon(icon, size: 18, color: color),
                )
              else
                Icon(icon, size: 18, color: color),
              const SizedBox(width: 6),
              // Flexible so the label ellipsizes rather than overflowing: the
              // three actions split the row evenly, and the slot narrows with
              // anything wrapping the card (PostItem's border) or at a large
              // text scale. Same reason CLMiniBtn's label is flexible.
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: CLType.label,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
