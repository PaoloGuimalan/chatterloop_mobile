import 'dart:async';

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/redux/state.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/newsfeed_api.dart';
import 'package:chatterloop_app/core/reusables/widgets/paginated_scroll.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_composer.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_item.dart';
import 'package:chatterloop_app/models/post_models/post_preview_model.dart';
import 'package:chatterloop_app/views/moments/moments_strip.dart';
import 'package:dio/dio.dart';
import 'package:chatterloop_app/core/reusables/widgets/popular_topics.dart';
import 'package:go_router/go_router.dart';
import 'package:chatterloop_app/models/user_models/popular_topic_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_redux/flutter_redux.dart';
import 'package:visibility_detector/visibility_detector.dart';

/// Bumped when the Home tab is tapped while the newsfeed is already showing.
///
/// A ValueNotifier rather than a callback registry or a redux action: exactly
/// one widget cares, it is either mounted or it isn't, and the value carries no
/// meaning beyond "again" - which is why it is a counter. A bool would coalesce
/// two taps into one, and re-tapping Home is precisely the gesture someone
/// repeats.
final ValueNotifier<int> newsfeedRefreshRequests = ValueNotifier<int>(0);

class NewsfeedView extends StatefulWidget {
  const NewsfeedView({super.key});

  @override
  State<NewsfeedView> createState() => _NewsfeedViewState();
}

class _NewsfeedViewState extends State<NewsfeedView>
    with WidgetsBindingObserver {
  final ScrollController _scrollController = ScrollController();
  final List<PostPreview> _posts = [];

  String? _nextCursor;
  CancelToken? _request;
  bool _loadError = false;
  bool _cursorExpired = false;
  bool _isLoading = true;
  bool _isLoadingMore = false;

  @override
  void initState() {
    super.initState();
    _fetch();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addObserver(this);
    newsfeedRefreshRequests.addListener(_onRefreshRequested);
  }

  void _onRefreshRequested() {
    _fetch();
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  @override
  void dispose() {
    _request?.cancel();
    newsfeedRefreshRequests.removeListener(_onRefreshRequested);
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  /// Views are banked locally the moment a row is seen, but the only thing that
  /// carries them to the server is a feed request - and this screen makes one
  /// per launch unless the user pages or refreshes. A feed with one post has
  /// neither, so without a flush of its own nothing you looked at this session
  /// is ever recorded, and the server keeps serving the same row back because
  /// its NewsfeedIndex entry is only deleted when a view arrives.
  ///
  /// Both triggers below are moments the user has stopped reading, so the
  /// durations sent are complete rather than half-measured.
  void _flushPendingViews() {
    unawaited(() async {
      // Let the rows close their open sessions first. They react to the same
      // two moments this does, and whichever observer is registered first
      // wins - snapshotting ahead of them would send the 0.5 entry credit and
      // leave the actual dwell behind, filing two engagement logs for one read.
      await Future<void>.delayed(const Duration(milliseconds: 350));
      await NewsfeedApi().flushPendingViewsRequest();
    }());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Leaving the app. Best-effort - if the process dies before the request
    // lands the entries are still on disk and go out on the next launch's
    // first fetch, which is the case this can't improve on.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _flushPendingViews();
    }
  }

  void _onScroll() {
    final cursor = _nextCursor;
    if (cursor == null ||
        _posts.isEmpty ||
        _request != null ||
        _loadError ||
        !_scrollController.hasClients) {
      return;
    }
    if (_scrollController.position.extentAfter <= 400) _fetch(cursor: cursor);
  }

  Future<void> _fetch({String? cursor}) async {
    final loadMore = cursor != null;
    if (loadMore && (_request != null || _posts.isEmpty)) return;

    _request?.cancel();
    final request = CancelToken();
    _request = request;
    final entityId = appStore.state.userAuth.user.entityId;
    setState(() {
      _isLoading = !loadMore;
      _isLoadingMore = loadMore;
      _loadError = false;
      _cursorExpired = false;
      if (!loadMore) {
        _posts.clear();
        _nextCursor = null;
      }
    });

    try {
      final api = NewsfeedApi();
      var after = cursor;
      NewsfeedPage result;
      String? next;
      do {
        result =
            await api.getNewsfeedRequest(cursor: after, cancelToken: request);
        if (!mounted ||
            _request != request ||
            appStore.state.userAuth.user.entityId != entityId) {
          return;
        }
        next = result.nextCursor == after ? null : result.nextCursor;
        after = next;
        // Parsing skips malformed cards. Resolve a usable first page before
        // showing the empty state when there is still a continuation.
      } while (!loadMore && result.posts.isEmpty && next != null);
      int added = 0;
      setState(() {
        added = appendDistinctPosts(_posts, result.posts);
        _nextCursor = next;
      });
      if (next != null && _posts.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              !_scrollController.hasClients ||
              _nextCursor != next) {
            return;
          }
          // Content that adds no scroll extent needs no extra user gesture.
          if (added == 0 || _scrollController.position.maxScrollExtent <= 0) {
            _onScroll();
          }
        });
      }
    } catch (error) {
      if (!mounted ||
          _request != request ||
          appStore.state.userAuth.user.entityId != entityId) {
        return;
      }
      setState(() {
        _loadError = true;
        _cursorExpired =
            error is DioException && error.response?.statusCode == 410;
      });
    } finally {
      if (mounted && _request == request) {
        _request = null;
        setState(() {
          _isLoading = false;
          _isLoadingMore = false;
        });
      }
    }
  }

  Future<void> _refresh() {
    // The Moments board reloads with the feed.
    EphemeralEvents.moments.value++;
    return _fetch();
  }

  /// The acting entity this feed's contents belong to.
  ///
  /// A page has its OWN feed - its own NewsfeedIndex bucket, its own follows,
  /// its own trending pool - and the server resolves all of that from the
  /// token's acting entity. But this screen lives in a shell branch whose
  /// initState runs once per launch, and HomeTabScaffold's switch handling
  /// re-inits messages, contacts, notifications and presence WITHOUT touching
  /// the feed. So after switching, the feed kept asking nothing and showing
  /// whatever the previous identity had - empty, if the switch happened before
  /// the first load.
  String? _lastEntityId;

  void _openTopic(PopularTopic topic) {
    context.push('/topics/${Uri.encodeComponent(topic.slug)}');
  }

  @override
  Widget build(BuildContext context) {
    return StoreConnector<AppState, String>(
      distinct: true,
      converter: (store) => store.state.userAuth.user.entityId,
      builder: (context, entityId) {
        if (_lastEntityId != null && _lastEntityId != entityId) {
          // After the frame: this runs during build, and _fetch calls
          // setState.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _onRefreshRequested();
          });
        }
        _lastEntityId = entityId;
        return _feed();
      },
    );
  }

  Widget _feed() {
    final isEmpty = !_isLoading && !_loadError && _posts.isEmpty;

    return VisibilityDetector(
      // The other flush trigger: switching tabs, or pushing any screen over
      // the feed. An IndexedStack branch that isn't selected doesn't paint,
      // so this reports hidden for a tab switch just as it does for a push.
      key: const Key('newsfeed-screen'),
      onVisibilityChanged: (info) {
        if (info.visibleFraction == 0) _flushPendingViews();
      },
      child: RefreshIndicator(
        onRefresh: _refresh,
        // Slivers rather than a ListView so the three bodies below - skeletons,
        // empty card, posts - are each their own sliver rather than branches
        // inside one children list.
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              // No bottom padding: ProfileComposerCard already carries a 10
              // bottom margin of its own, so anything here is ADDED to it - a
              // second 10 put the feed 20 below the composer while the empty
              // card sat at the same 20, both further down than either wanted.
              // Zero here leaves the composer's own margin as the whole gap,
              // which is the one number both branches below inherit.
              padding: const EdgeInsets.fromLTRB(
                CLSpacing.contentGutter,
                12,
                CLSpacing.contentGutter,
                0,
              ),
              // The same composer the profiles use. No autoTag: this is your
              // own feed, not someone's profile, so there is nobody to tag by
              // default.
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const MomentsStrip(),
                    ProfileComposerCard.forActingEntity(
                      placeholder: "Share your thoughts…",
                      onPosted: _refresh,
                      showMoment: true,
                    ),
                  ],
                ),
              ),
            ),
            if (_isLoading)
              const SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  CLSpacing.contentGutter,
                  0,
                  CLSpacing.contentGutter,
                  24,
                ),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    children: [PostItemSkeleton(), PostItemSkeleton()],
                  ),
                ),
              )
            else if (isEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  CLSpacing.contentGutter,
                  0,
                  CLSpacing.contentGutter,
                  24,
                ),
                // Sized to its CONTENT, not to the viewport. An earlier version
                // used SliverFillRemaining to make the card fill the screen,
                // which stretched it on a tall phone and left a growing band of
                // dead white between the last topic and the button at its foot.
                // A card that ends where its content ends reads as finished;
                // one padded out to the fold reads as still loading.
                sliver: SliverToBoxAdapter(
                  child: _EmptyFeed(onTopicTap: _openTopic),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  CLSpacing.contentGutter,
                  0,
                  CLSpacing.contentGutter,
                  24,
                ),
                // No separators - PostItem already carries its own card margin,
                // and adding spacing here would double it and leave a dead band
                // between every row.
                sliver: SliverList.builder(
                  itemCount: _posts.length,
                  itemBuilder: (context, index) {
                    final post = _posts[index];
                    return PostItem(
                      post: post,
                      autoplayScene: true,
                      // Including your own. Their NewsfeedIndex rows are
                      // drained by a view arriving like anyone else's, and
                      // nothing else drains them - skip them and your own post
                      // is pinned to the top of your feed forever.
                      trackOwnPosts: true,
                      onChanged: (updated) => setState(() {
                        for (var i = 0; i < _posts.length; i++) {
                          if (_posts[i].postId == updated.postId) {
                            _posts[i] = updated;
                          }
                        }
                      }),
                      onDeleted: () => setState(() => _posts
                          .removeWhere((entry) => entry.postId == post.postId)),
                    );
                  },
                ),
              ),
            if (_posts.isNotEmpty && _isLoadingMore)
              const SliverToBoxAdapter(child: CLLoadMoreIndicator()),
            if (_loadError)
              SliverToBoxAdapter(
                child: Center(
                  child: TextButton(
                    onPressed: _cursorExpired
                        ? _onRefreshRequested
                        : () => _fetch(cursor: _nextCursor),
                    child: Text(_cursorExpired ? 'Refresh feed' : 'Try again'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The feed with nothing in it - design 2b.
///
/// ONE state, not two. The topics used to be a permanent card between the
/// composer and the feed, which meant an empty feed showed a half-filled topics
/// card above a half-filled "your feed is quiet" panel. Here the empty state
/// OWNS the topics: one card, holding both the fact that there is nothing and
/// something to do about it.
///
/// The other half of that rule lives in the caller: once there are posts, this
/// widget is not built at all, and topics live only in Explore. A feed with
/// something to read should not also be advertising somewhere else to read.
class _EmptyFeed extends StatelessWidget {
  final void Function(PopularTopic topic) onTopicTap;

  const _EmptyFeed({required this.onTopicTap});

  @override
  Widget build(BuildContext context) {
    final p = cl(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 26, 18, 18),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border.all(color: p.border),
        borderRadius: BorderRadius.circular(CLRadii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          CLEmptyState(
            compact: true,
            icon: Icons.inbox_outlined,
            iconBg: p.brandSoft,
            iconColor: p.brand,
            title: "You're all caught up!",
            // Names the action the topics below it are FOR. The old copy
            // ("posts from people and pages you follow show up here") described
            // a mechanism with nothing to do about it.
            subtitle:
                "Browse popular topics to find new posts and people to follow.",
          ),
          const SizedBox(height: 24),
          Container(height: 1, color: p.border),
          const SizedBox(height: 16),
          CLPopularTopics(
            limit: kPopularTopicFeedPreview,
            dividers: true,
            onTopicTap: onTopicTap,
          ),
          // Close to the last row on purpose - the button is where that list
          // continues, not a separate thing at the foot of a panel. The rows
          // carry 9 of their own padding below them, so this reads as ~21.
          const SizedBox(height: 12),
          _ExploreMoreButton(),
        ],
      ),
    );
  }
}

class _ExploreMoreButton extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final p = cl(context);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        // go, NOT push. Explore is a shell BRANCH (the header reaches it with
        // goBranch), so pushing '/search' stacked the Explore screen inside the
        // newsfeed's own navigator - it rendered, but the shell still
        // considered you on Newsfeed, with that tab lit and Back returning into
        // the feed. go switches branches, which is what tapping the header
        // search does.
        onTap: () => context.go('/search'),
        borderRadius: BorderRadius.circular(CLRadii.sm),
        child: Container(
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: p.border2),
            borderRadius: BorderRadius.circular(CLRadii.sm),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.search, size: 18, color: p.brand),
              const SizedBox(width: 8),
              Text(
                "Explore more",
                style: TextStyle(
                  color: p.brand,
                  fontSize: CLType.body,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
