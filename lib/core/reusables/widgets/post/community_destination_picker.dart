import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/requests/community_api.dart';
import 'package:chatterloop_app/models/user_models/community_model.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:go_router/go_router.dart';
import 'post_composer_screen.dart';
import 'post_tagging.dart';

bool communityDestinationAllowed(BuildContext context) {
  if (CommunityPostScope.of(context) != null) return true;
  final segments = GoRouter.maybeOf(context)
          ?.routeInformationProvider
          .value
          .uri
          .pathSegments ??
      [];
  final actor = appStore.state.userAuth.user;
  if (segments.length >= 2 && segments.first == 'user') {
    return !actor.isActingAsEntity && segments[1] == actor.username;
  }
  if (segments.length >= 2 && segments.first == 'realm') {
    return segments[1] == actor.activeEntity?.slug;
  }
  return segments.isEmpty || segments.first != 'bot';
}

class PostComposerDestination extends StatefulWidget {
  const PostComposerDestination({
    super.key,
    required this.intro,
    required this.selected,
    required this.taggedEntityIds,
    required this.enabled,
    required this.onChanged,
    this.privateSource,
  });

  final PostComposerIntroBuilder intro;
  final Community? selected;
  final List<String> taggedEntityIds;
  final bool enabled;
  final ValueChanged<Community?> onChanged;
  final Community? privateSource;

  @override
  State<PostComposerDestination> createState() =>
      _PostComposerDestinationState();
}

class _PostComposerDestinationState extends State<PostComposerDestination> {
  Future<List<Community>>? _choices;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    if (widget.privateSource == null) _choices = _discover();
    communityChanges.addListener(_refresh);
  }

  @override
  void didUpdateWidget(covariant PostComposerDestination oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.privateSource == null &&
        (oldWidget.privateSource != null ||
            !listEquals(oldWidget.taggedEntityIds, widget.taggedEntityIds))) {
      _choices = _discover();
    }
  }

  @override
  void dispose() {
    communityChanges.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (widget.privateSource == null) {
      final choices = _discover();
      setState(() {
        _choices = choices;
      });
    }
  }

  Future<List<Community>> _discover() async {
    final generation = ++_generation;
    final taggedEntityIds = widget.taggedEntityIds;
    final token = await ApiClient.instance.readToken();
    final api = CommunityApi(authToken: token);
    final choices = <Community>[];
    var page = 1;
    do {
      final result = await api.discover(
          joined: true, page: page++, taggedEntityIds: taggedEntityIds);
      choices.addAll(result.results.where((community) =>
          community.isMember &&
          community.capabilities.values['can_submit_posts'] != false));
      if (!result.hasNext) break;
    } while (mounted && generation == _generation);
    return choices;
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.privateSource;
    if (source != null) {
      return _content([_communityChoice(source, fixed: true)]);
    }
    return FutureBuilder<List<Community>>(
      future: _choices,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return _content([const _DestinationSkeleton()], showTimeline: false);
        }
        if (snapshot.hasError) {
          return _content([
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Couldn’t load your communities.'),
              trailing: TextButton(
                onPressed: widget.enabled ? _refresh : null,
                child: const Text('Retry'),
              ),
            ),
          ], showTimeline: false);
        }
        return _content([
          PostComposerChoice(
            title: 'Your timeline',
            subtitle: 'Post to your profile',
            icon: Icons.home_outlined,
            selected: widget.selected == null,
            onTap: widget.enabled ? () => widget.onChanged(null) : null,
          ),
          for (final community in snapshot.requireData)
            _communityChoice(community),
        ]);
      },
    );
  }

  Widget _content(List<Widget> choices, {bool showTimeline = true}) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          widget.intro(showTimeline),
          const PostComposerHeading('Post in'),
          const SizedBox(height: 10),
          ...choices,
        ],
      );

  Widget _communityChoice(Community community, {bool fixed = false}) =>
      PostComposerChoice(
        title: community.name,
        subtitle:
            community.isPrivate ? 'Private community' : 'Public community',
        icon: Icons.groups_outlined,
        selected: widget.selected?.entityId == community.entityId,
        onTap:
            widget.enabled && !fixed ? () => widget.onChanged(community) : null,
      );
}

class _DestinationSkeleton extends StatelessWidget {
  const _DestinationSkeleton();

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: 'Loading post destinations',
        liveRegion: true,
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, width) in const [110.0, 144.0, 128.0].indexed)
              PostComposerChoice.skeleton(
                key: ValueKey('post-destination-skeleton-$index'),
                lineWidth: width,
              ),
          ],
        ),
      );
}
