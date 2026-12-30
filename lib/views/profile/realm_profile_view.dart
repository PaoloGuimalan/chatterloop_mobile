import 'widgets/submissions_feed.dart';
import 'package:chatterloop_app/views/calendar/profile_events_view.dart';
// Read-only profile for a page/realm - the counterpart to
// user_profile_view.dart, and deliberately built on the same ProfileHeader
// hero so the two read as one screen with different content rather than two
// designs. Mirrors webapp's RealmProfile.tsx.
//
// The posts feed below the header is ProfileFeed - the same widget the user
// profile uses, because /api/newsfeed/profile/<handle>/ resolves a realm SLUG
// and an account USERNAME identically and returns the same paginated shape.

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/contacts_api.dart';
import 'package:chatterloop_app/core/requests/conversations_api.dart';
import 'package:chatterloop_app/core/requests/profile_api.dart';
import 'package:chatterloop_app/core/requests/settings_api.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_composer.dart';
import 'package:chatterloop_app/core/reusables/widgets/report_sheet.dart';
import 'package:chatterloop_app/core/utils/sse_events.dart';
import 'package:chatterloop_app/models/user_models/realm_model.dart';
import 'package:chatterloop_app/models/user_models/search_result_model.dart';
import 'package:chatterloop_app/views/profile/widgets/profile_feed.dart';
import 'package:chatterloop_app/views/profile/widgets/profile_feed_switcher.dart';
import 'package:chatterloop_app/views/profile/widgets/saved_posts_feed.dart';
import 'package:chatterloop_app/views/profile/widgets/profile_header.dart';
import 'package:chatterloop_app/core/reusables/widgets/confirm_dialog.dart';
import 'package:chatterloop_app/views/moments/moment_archive.dart';
import 'package:chatterloop_app/core/ui/cl_alerts.dart';
import 'package:flutter/material.dart';
import 'package:chatterloop_app/views/communities/community_profile_view.dart';
import 'package:go_router/go_router.dart';

class RealmProfileScreen extends StatefulWidget {
  final String slug;
  const RealmProfileScreen({super.key, required this.slug});

  @override
  State<RealmProfileScreen> createState() => _RealmProfileScreenState();
}

class _RealmProfileScreenState extends State<RealmProfileScreen> {
  RealmProfile? _realm;
  bool _isLoading = true;

  /// Held separately from [_realm] so the button can flip immediately on tap
  /// and the count can move with it, without refetching the whole profile.
  bool _isFollowing = false;
  bool _isConnectionActionLoading = false;
  int _followers = 0;
  bool _isUpdatingFollow = false;
  bool _isOpeningMessage = false;

  /// The feed is a section of this screen's scroll view, so paging is driven
  /// from here - see ProfileFeed.
  final ScrollController _scrollController = ScrollController();
  final GlobalKey<ProfileFeedState> _feedKey = GlobalKey<ProfileFeedState>();

  /// Separate keys: the archive is the same widget with one flag flipped, but
  /// it holds its own list state and sharing a key would hand it whatever the
  /// posts feed had already paged.
  final GlobalKey<ProfileFeedState> _archiveKey = GlobalKey<ProfileFeedState>();
  final GlobalKey<SubmissionsFeedState> _submissionsKey =
      GlobalKey<SubmissionsFeedState>();
  final GlobalKey<SavedPostsFeedState> _savesKey =
      GlobalKey<SavedPostsFeedState>();

  /// Which of Posts / Saved / Archived this page's feed column shows.
  ProfileFeedMode _feedMode = ProfileFeedMode.posts;

  @override
  void initState() {
    super.initState();
    _load();
    _scrollController.addListener(_onScroll);
    profileRelationshipUpdates.addListener(_onRelationshipUpdate);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    profileRelationshipUpdates.removeListener(_onRelationshipUpdate);
    super.dispose();
  }

  /// Refresh when the OTHER side answers a request involving this page - a
  /// contact accept/decline, a removal, or a follow-request approval.
  ///
  /// A Connection is entity<->entity, so a page has the same relationship
  /// lifecycle a person does and goes just as stale: without this, "Requested"
  /// keeps reading "Requested" after it was accepted, and a removal leaves
  /// "Connected" on screen, until a manual pull-to-refresh. The user profile
  /// has listened to this since it was added; the realm screen never did,
  /// which is the whole gap.
  ///
  /// Matched against THIS realm's entity id, because the event names the other
  /// party and reacting to an unaddressed one would reload whatever screen
  /// happened to be open. It arrives from two SSE events - `contactslist` and
  /// `profile_relationship_updated` - both published after commit, so a
  /// refetch on it reads settled rows.
  void _onRelationshipUpdate() {
    final changed = profileRelationshipUpdates.value;
    if (changed == null || changed.entityId.isEmpty) return;
    if (_realm?.entityId != changed.entityId) return;
    _load();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 400) {
      // Whichever list is on screen; the other two aren't built, so their
      // currentState is null and this is a no-op for them.
      switch (_feedMode) {
        case ProfileFeedMode.posts:
          _feedKey.currentState?.loadMore();
        case ProfileFeedMode.saves:
          _savesKey.currentState?.loadMore();
        case ProfileFeedMode.archives:
          _archiveKey.currentState?.loadMore();
        case ProfileFeedMode.submissions:
          _submissionsKey.currentState?.loadMore();
      }
    }
  }

  Future<void> _load() async {
    final result = await ProfileApi().getRealmProfileRequest(widget.slug);
    if (!mounted) return;
    setState(() {
      _realm = result;
      _isFollowing = result?.isFollower ?? false;
      _followers = result?.followersCount ?? 0;
      _isLoading = false;
    });
  }

  /// Pull-to-refresh: the page payload AND whichever list is showing.
  ///
  /// Both, because they go stale independently - a follower count moves
  /// without the feed changing, and vice versa - and a gesture that visibly
  /// refreshed half the screen would just invite a second pull.
  ///
  /// Concurrent, so the spinner lasts as long as the slower request rather
  /// than their sum. _load only ever clears _isLoading, so the content stays
  /// put instead of dropping back to the skeleton.
  Future<void> _refresh() async {
    final realm = _realm;
    final feed = switch (realm != null && isActingEntity(realm.entityId)
        ? _feedMode
        : ProfileFeedMode.posts) {
      ProfileFeedMode.posts => _feedKey.currentState?.reload(),
      ProfileFeedMode.saves => _savesKey.currentState?.reload(),
      ProfileFeedMode.archives => _archiveKey.currentState?.reload(),
      ProfileFeedMode.submissions => _submissionsKey.currentState?.reload(),
    };
    await Future.wait([_load(), feed ?? Future<void>.value()]);
  }

  /// entity_id is the canonical contact target - the endpoint resolves it
  /// directly, so a page is as valid a target as a person.
  Future<void> _addRealmContact() async {
    final r = _realm;
    if (r == null || _isConnectionActionLoading) return;
    setState(() => _isConnectionActionLoading = true);
    final ok = await ContactsApi().requestContactRequest(r.entityId);
    if (!mounted) return;
    setState(() => _isConnectionActionLoading = false);
    if (ok) await _load();
  }

  Future<void> _acceptRealmConnection() async {
    final r = _realm;
    if (r == null || r.connectionId == null || _isConnectionActionLoading) {
      return;
    }
    setState(() => _isConnectionActionLoading = true);
    final ok = await ContactsApi().acceptContactRequest(
        connectionId: r.connectionId!, entityId: r.entityId);
    if (!mounted) return;
    setState(() => _isConnectionActionLoading = false);
    if (ok) await _load();
  }

  /// Unfriend an established connection with this page. Confirms first for
  /// the same reason the user profile does: removing is destructive, silent,
  /// and the button sits right beside Follow.
  Future<void> _removeRealmConnection() async {
    final r = _realm;
    if (r == null || r.connectionId == null) return;
    final p = cl(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text('Remove ${r.name}?',
            style: TextStyle(color: p.text, fontSize: CLType.screenTitle)),
        content: Text(
          "You'll both be removed from each other's contacts. Following is separate and won't change.",
          style: TextStyle(color: p.text2, fontSize: CLType.body),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('Cancel', style: TextStyle(color: p.text2))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: TextButton.styleFrom(foregroundColor: p.pink),
              child: const Text('Remove')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await _respondToRealmConnection("remove");
  }

  /// "remove" withdraws a request I sent, "decline" rejects one sent to me.
  Future<void> _respondToRealmConnection(String action) async {
    final r = _realm;
    if (r == null || r.connectionId == null || _isConnectionActionLoading) {
      return;
    }
    setState(() => _isConnectionActionLoading = true);
    final ok = await ContactsApi().declineContactRequest(
        connectionId: r.connectionId!, entityId: r.entityId, action: action);
    if (!mounted) return;
    setState(() => _isConnectionActionLoading = false);
    if (ok) await _load();
  }

  Future<void> _toggleFollow() async {
    final realm = _realm;
    if (realm == null || _isUpdatingFollow) return;

    final wasFollowing = _isFollowing;

    // Only the unfollow direction asks: following back costs nothing and
    // undoes itself with the same button.
    if (wasFollowing) {
      final confirmed = await confirmUnfollow(
        context,
        name: realm.name,
        isRealm: true,
        realmNoun: realm.type,
      );
      if (!confirmed || !mounted) return;
    }

    // Optimistic: following is cheap and reversible, and waiting on the round
    // trip makes the button feel broken.
    setState(() {
      _isUpdatingFollow = true;
      _isFollowing = !wasFollowing;
      _followers += wasFollowing ? -1 : 1;
    });

    final ok = await ProfileApi()
        // A realm is never private, so a follow of one is always
        // established - there is no pending state to carry here.
        .setEntityFollowRequest(entityId: realm.entityId, follow: !wasFollowing)
        .then((r) => r.ok);

    if (!mounted) return;
    setState(() {
      _isUpdatingFollow = false;
      if (!ok) {
        _isFollowing = wasFollowing;
        _followers += wasFollowing ? 1 : -1;
      }
    });

    if (!ok && mounted) {
      // Already reported by the request (reportedAction).
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_realm?.type == 'community') {
      return CommunityProfileView(id: _realm!.id);
    }
    final p = cl(context);
    final realm = _realm;

    return CLScreen(
      backgroundColor: p.bg,
      // Same treatment as user_profile_view: transparent bar extended behind
      // the body so the back button floats over the cover photo, instead of a
      // hard header strip pushing the cover down. The two screens have to
      // match here or switching between them visibly jumps.
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: p.surface,
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withValues(alpha: 0.15), blurRadius: 6),
              ],
            ),
            child: Icon(Icons.arrow_back, size: 18, color: p.text),
          ),
          onPressed: () => context.pop(),
        ),
        actions: [
          if (!_isLoading && realm != null && !isActingEntity(realm.entityId))
            _moreMenu(p, realm),
        ],
      ),
      // Wraps every state: a page that failed to load is exactly where
      // pulling to retry earns its keep, so the error is a ListView rather
      // than a Center - there has to be something to pull on.
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: _isLoading
            ? const SingleChildScrollView(
                physics: AlwaysScrollableScrollPhysics(),
                child: ProfileHeaderSkeleton())
            : realm == null
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      SizedBox(
                          height: MediaQuery.of(context).size.height * 0.25),
                      CLEmptyState(
                        icon: Icons.error_outline,
                        iconBg: p.surface2,
                        iconColor: p.text3,
                        title: "Couldn't load this page",
                        subtitle: "It may have been removed.",
                      ),
                    ],
                  )
                : SingleChildScrollView(
                    controller: _scrollController,
                    // Without this a short page cannot be dragged at all, so
                    // the gesture would be missing on exactly the pages with
                    // the least on them.
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: Column(
                      children: [
                        ProfileHeader(
                          id: realm.id,
                          entityId: realm.entityId,
                          displayName: realm.name,
                          username: realm.slug ?? realm.id,
                          avatarSrc: realm.profile,
                          coverSrc: realm.coverPhoto,
                          isBadged: realm.isVerified,
                          type: realm.type,
                          // Same rule as everywhere else: you can change a
                          // page's picture when you ARE the page, not when you
                          // merely administer it. The server agrees - its
                          // profile/cover update branches on the ACTING entity's
                          // type and writes community_realm for a realm, so
                          // acting as your personal account would have changed
                          // YOUR avatar from the page's own profile screen.
                          onChangeAvatar: isActingEntity(realm.entityId)
                              ? () =>
                                  _changeRealmMedia(ComposerMode.profilePhoto)
                              : null,
                          onChangeCover: isActingEntity(realm.entityId)
                              ? () => _changeRealmMedia(ComposerMode.coverPhoto)
                              : null,
                          actions: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: CLSpacing.contentGutter),
                            child: _actions(p, realm),
                          ),
                        ),
                        const SizedBox(height: 10),
                        _details(p, realm),
                        const SizedBox(height: 16),
                        if (realm.type == 'page')
                          ProfileEventsWidget(entityId: realm.entityId),
                        // A page is an entity like any other here. NOT gated on
                        // is_admin: administering a page isn't being it. While
                        // you're acting as your personal account this profile is
                        // someone else's, so the composer pre-tags it and the
                        // post lands on YOUR feed - which is what the server
                        // would do anyway, since it resolves the author from the
                        // acting entity. Switch to the page and the same
                        // composer publishes as the page. See isActingEntity.
                        if (realm.entityId.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: CLSpacing.contentGutter),
                            child: ProfileComposerCard.forProfile(
                              profile: _realmAsTag(realm),
                              ownPlaceholder: "Publish a post",
                              onPosted: () => _feedKey.currentState?.reload(),
                            ),
                          ),
                        // Saved and Archived are the ACTING entity's lists,
                        // not this page's - PostSave is keyed on entity, and the
                        // profile endpoint swaps its handle filter for
                        // Q(entity=entity) when archive=true. So they are only
                        // this page's while you ARE this page. Administering it
                        // from your own account is not enough: that would list
                        // your personal saves under the page's name.
                        if (isActingEntity(realm.entityId))
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                                CLSpacing.contentGutter,
                                0,
                                CLSpacing.contentGutter,
                                10),
                            child: ProfileFeedSwitcher(
                              active: _feedMode,
                              onChanged: (mode) =>
                                  setState(() => _feedMode = mode),
                            ),
                          ),
                        // Guarded rather than trusting _feedMode alone: it lives
                        // as long as this State does, and switching entity while
                        // the page is open must not leave someone else's saves
                        // on screen.
                        switch (isActingEntity(realm.entityId)
                            ? _feedMode
                            : ProfileFeedMode.posts) {
                          // Keyed on the slug, which is what the endpoint
                          // resolves; realm.id is the fallback the header
                          // already uses when a realm has no slug.
                          ProfileFeedMode.posts => ProfileFeed(
                              key: _feedKey,
                              handle: realm.slug ?? realm.id,
                              title:
                                  isActingEntity(realm.entityId) ? "" : "Posts",
                              emptyMessage:
                                  "${realm.name} hasn't posted anything yet.",
                            ),
                          ProfileFeedMode.submissions => SubmissionsFeed(
                              key: _submissionsKey,
                              ownerEntityId: realm.entityId),
                          ProfileFeedMode.saves =>
                            SavedPostsFeed(key: _savesKey),
                          // Archived feed posts, or the page's expired
                          // Moments (the archive endpoint is the ACTING
                          // entity's - here, this page).
                          ProfileFeedMode.archives => ProfileArchiveTabs(
                              feed: ProfileFeed(
                                key: _archiveKey,
                                handle: realm.slug ?? realm.id,
                                archive: true,
                                title: "",
                                emptyMessage:
                                    "Posts this page archives are hidden from its "
                                    "profile and kept here.",
                              ),
                            ),
                        },
                        const SizedBox(height: 24),
                      ],
                    ),
                  ),
      ),
    );
  }

  /// Report this realm. Sends target_type "realm" with the ENTITY id, which is
  /// what the endpoint resolves the responsible entity from - the same call a
  /// profile or a post report makes, only with a different target.
  ///
  /// The heading follows the realm's own type: this screen renders pages,
  /// servers, groups and channels alike, and "Report this page" on a server
  /// would just be wrong.
  void _openReportSheet(RealmProfile realm) {
    showReportSheet(
      context,
      targetType: ReportTargetType.realm,
      targetId: realm.entityId,
      title: 'Report this ${realm.type == 'page' ? 'page' : realm.type}',
    );
  }

  /// Block a PAGE. Offered only for pages (see [_moreMenu]) - blocking a
  /// server or group you're a member of would leave the membership behind and
  /// mean something quite different from "stop showing me this".
  ///
  /// Confirmed first, like the user profile's block: the server tears down
  /// follows, connections and pending invites in both directions.
  Future<void> _blockRealm(RealmProfile realm) async {
    final p = cl(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text('Block ${realm.name}?',
            style: TextStyle(color: p.text, fontSize: CLType.screenTitle)),
        content: Text(
          "You'll stop seeing this page's posts, you'll unfollow it, and it "
          "won't be able to reach you.",
          style: TextStyle(color: p.text2, fontSize: CLType.body),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('Cancel', style: TextStyle(color: p.text2))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: TextButton.styleFrom(foregroundColor: p.pink),
              child: const Text('Block')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final result = await SettingsApi().blockAccount(realm.entityId);
    if (!mounted) return;
    CLAlerts.show(
        result.message ??
            (result.ok ? 'Page blocked' : 'Could not block this page'),
        type: result.ok ? CLAlertType.success : CLAlertType.warning);
    if (result.ok && mounted) {
      // Leave the now-blocked page, same as the user profile does.
      context.pop();
    }
  }

  /// The ⋯ in the app bar. Never shown while you ARE this realm - the server
  /// would reject both actions anyway.
  Widget _moreMenu(CLPalette p, RealmProfile realm) {
    final isPage = realm.type == 'page';
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: PopupMenuButton<String>(
        tooltip: 'More',
        color: p.surface,
        onSelected: (v) {
          if (v == 'report') _openReportSheet(realm);
          if (v == 'block') _blockRealm(realm);
        },
        itemBuilder: (context) => [
          PopupMenuItem(
            value: 'report',
            child: Row(children: [
              Icon(Icons.report, size: 18, color: p.pink),
              const SizedBox(width: 10),
              Text('Report', style: TextStyle(color: p.pink)),
            ]),
          ),
          if (isPage)
            PopupMenuItem(
              value: 'block',
              child: Row(children: [
                Icon(Icons.block, size: 18, color: p.pink),
                const SizedBox(width: 10),
                Text('Block', style: TextStyle(color: p.pink)),
              ]),
            ),
        ],
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: p.surface,
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withValues(alpha: 0.15), blurRadius: 6),
            ],
          ),
          child: Icon(Icons.more_vert, size: 18, color: p.text),
        ),
      ),
    );
  }

  /// Opens the composer in avatar/cover mode for this PAGE.
  ///
  /// Identical to the user profile's version, and deliberately the same code
  /// path: the server decides which table to write from the acting entity's
  /// type, so the client does not need a realm-specific request at all.
  Future<void> _changeRealmMedia(ComposerMode mode) async {
    final saved = await showCreatePostSheet(context, mode: mode);
    if (!saved || !mounted) return;
    await _load();
    _feedKey.currentState?.reload();
  }

  /// This page as a tag chip for the composer - the same shape the user
  /// profile passes, which is what lets one rule cover both kinds.
  ///
  /// `type: "realm"` is what makes the picker render it as a page and the
  /// placeholder read "page" rather than "wall"; the entity id is what the
  /// server matches `tagging.users` on, identically for people and pages.
  SearchResultUser _realmAsTag(RealmProfile realm) => SearchResultUser(
        id: realm.id,
        entityId: realm.entityId,
        username: realm.slug ?? "",
        firstName: realm.name,
        middleName: "",
        lastName: "",
        profile: realm.profile,
        hasConnection: false,
        connectionAccomplished: false,
        isActionByEntity: false,
        type: "realm",
        realmType: realm.type,
      );

  /// Sits in the same slot the user profile fills with Add Contact / Message,
  /// so the two screens line up.
  Widget _actions(CLPalette p, RealmProfile realm) {
    // "This is me" is the ACTING entity being this page - not administering it.
    // An admin on their personal account is just another visitor here and gets
    // the ordinary Follow/Message actions, which is what they'd actually want:
    // following your own page from your own account is a real thing to do, and
    // messaging it is how the page's inbox gets tested.
    if (isActingEntity(realm.entityId)) {
      // Not "you manage this page" any more - that was about is_admin. This
      // says what is actually true now: you ARE the page, which is why there
      // is nothing here to follow or message.
      //
      // Deliberately no Manage button beside it: managing lives in the user
      // menu, where "Settings" becomes "Manage realm" while you are acting as
      // the page. One entry that follows the acting entity everywhere beats a
      // second one that only exists while you happen to be standing on the
      // page's own profile.
      return CLBtn(
        label: "You're posting as this page",
        variant: CLBtnVariant.outline,
        block: true,
        onPressed: null,
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (realm.capabilities.allows('can_manage') ||
            realm.capabilities.allows('can_manage_roles') ||
            realm.capabilities.allows('can_manage_permissions') ||
            (realm.capabilities.values.isEmpty && realm.isAdmin)) ...[
          CLBtn(
              label: 'Manage realm',
              iconL: Icons.tune,
              variant: CLBtnVariant.outline,
              block: true,
              onPressed: () => context
                  .push('/realm/${Uri.encodeComponent(realm.id)}/manage')),
          const SizedBox(height: 8),
        ],
        // FIRST, above Follow. Reaching a page is the thing most visitors come
        // for, and it is the one action that is always available - Follow and
        // the connection action both change meaning with state, this does not.
        //
        // PAGES only: this screen is not page-exclusive, being reached by slug
        // from contacts, post authors, comments and tagging, and it renders any
        // realm. /m/crtc would happily open a "single" conversation with a
        // GROUP's entity, which should not exist - a group is already a
        // conversation.
        if (realm.type == 'page') ...[
          CLBtn(
            label: _isOpeningMessage ? "Opening…" : "Message",
            // The same glyph the Messages tab uses in the bottom nav
            // (home_tab_scaffold's branch 1), so "message" looks like one
            // thing across the app. Filled, not `forum_outlined`.
            iconL: Icons.forum,
            // primary (the CLBtn default), matching the user profile's Message
            // button exactly. `soft` renders brandSoft-on-brand, which is a
            // pale blue in BOTH themes - it reads as disabled next to the
            // solid buttons around it.
            block: true,
            onPressed: _isOpeningMessage ? null : () => _openMessage(realm),
          ),
          const SizedBox(height: 8),
        ],
        CLBtn(
          label: _isFollowing ? "Following" : "Follow",
          iconL: _isFollowing ? Icons.check : Icons.add,
          variant: _isFollowing ? CLBtnVariant.outline : CLBtnVariant.primary,
          block: true,
          onPressed: _isUpdatingFollow ? null : _toggleFollow,
        ),
        const SizedBox(height: 8),
        _connectionAction(realm),
      ],
    );
  }

  /// Opens a direct conversation with the page.
  ///
  /// UNCONDITIONAL, unlike the user profile's equivalent, which short-circuits
  /// to an existing connection's conversation first and gates on `canView` for
  /// a private profile. Neither applies here: a page has an inbox precisely so
  /// people who are NOT connected to it can reach it, and a page has no
  /// private mode to protect. So this always get-or-creates.
  ///
  /// /m/crtc is entity-generic - it takes two entity ids, refuses only a
  /// conversation with yourself, and returns the existing conversation when
  /// there already is one - so a realm entity needs nothing special. Acting AS
  /// this page never reaches here: that case returns early in _actions.
  Future<void> _openMessage(RealmProfile realm) async {
    if (_isOpeningMessage) return;
    setState(() => _isOpeningMessage = true);

    final conversationId = await ConversationsApi()
        .createInitialConversationRequest(realm.entityId);
    if (!mounted) return;
    setState(() => _isOpeningMessage = false);

    if (conversationId != null) {
      context.push('/conversation/$conversationId');
      return;
    }

    // Already reported by the request (reportedAction).
  }

  /// A Connection is entity<->entity, so a page can be a contact just like a
  /// person. Same state machine the user profile uses: settled first, then
  /// WHO asked - initiator withdraws, receiver answers.
  Widget _connectionAction(RealmProfile realm) {
    if (realm.connectionAccomplished == true) {
      return CLBtn(
        label: _isConnectionActionLoading ? "Removing…" : "Connected",
        iconL: Icons.how_to_reg,
        variant: CLBtnVariant.outline,
        block: true,
        onPressed: _isConnectionActionLoading ? null : _removeRealmConnection,
      );
    }

    if (!realm.hasConnection) {
      return CLBtn(
        label: _isConnectionActionLoading ? "Sending…" : "Add Contact",
        iconL: Icons.person_add_alt,
        variant: CLBtnVariant.soft,
        block: true,
        onPressed: _isConnectionActionLoading ? null : _addRealmContact,
      );
    }

    if (realm.isConnectionInitiator == true) {
      return CLBtn(
        label: _isConnectionActionLoading ? "Cancelling…" : "Cancel Request",
        variant: CLBtnVariant.danger,
        block: true,
        onPressed: _isConnectionActionLoading
            ? null
            : () => _respondToRealmConnection("remove"),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Expanded(
          child: CLBtn(
            label: _isConnectionActionLoading ? "…" : "Accept",
            block: true,
            onPressed:
                _isConnectionActionLoading ? null : _acceptRealmConnection,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: CLBtn(
            label: "Decline",
            variant: CLBtnVariant.outline,
            block: true,
            onPressed: _isConnectionActionLoading
                ? null
                : () => _respondToRealmConnection("decline"),
          ),
        ),
      ],
    );
  }

  /// Description and follower count, in the same card language the user
  /// profile uses for gender/joined/birthdate.
  Widget _details(CLPalette p, RealmProfile realm) {
    final description = realm.description;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: CLSpacing.contentGutter),
      child: CLCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (description != null && description.isNotEmpty) ...[
              Text(description,
                  style: TextStyle(
                      color: p.text, fontSize: CLType.body, height: 1.4)),
              const SizedBox(height: 12),
            ],
            _infoRow(p, Icons.people_alt_outlined,
                "$_followers follower${_followers == 1 ? '' : 's'}"),
            const SizedBox(height: 4),
            _infoRow(p, Icons.workspace_premium_outlined,
                realm.type == "page" ? "Page" : realm.type),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(CLPalette p, IconData icon, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Icon(icon, size: 19, color: p.text2),
            const SizedBox(width: 8),
            Flexible(
              child: Text(value,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: p.text,
                      fontSize: CLType.title,
                      fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
}
