// "is with A, B and C" - the tagged-entity summary in a post header, and the
// picker that puts them there.
//
// Flutter counterpart of webapp's TaggingSummary, with the same rules: at most
// three named, the rest collapsed into "and N others" so a heavily-tagged post
// can't blow out the header. Tagged entities are users AND pages, so both the
// summary and the picker treat them identically - which is also why the payload
// key is a plain list of ENTITY ids.

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/reusables/widgets/community_name.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_composer_screen.dart';
import 'package:chatterloop_app/core/requests/search_api.dart';
import 'package:chatterloop_app/models/post_models/post_preview_model.dart';
import 'package:chatterloop_app/models/user_models/search_result_model.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// How many tagged entities are named before the rest collapse.
const int _kMaxNamedTags = 3;

class CommunityPostScope extends InheritedWidget {
  final String entityId;
  const CommunityPostScope(
      {super.key, required this.entityId, required super.child});

  static String? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<CommunityPostScope>()
      ?.entityId;

  @override
  bool updateShouldNotify(CommunityPostScope oldWidget) =>
      entityId != oldWidget.entityId;
}

/// A destination is a PostTag, but is not an ordinary "is with" tag.
List<InlineSpan> postDestinationSpans(
  BuildContext context,
  PostPreview post, {
  required TextStyle baseStyle,
  required Color linkColor,
  bool scaleCommunityWithParagraph = false,
}) {
  final community = post.community;
  final tags = community == null
      ? post.tagged.where((tag) => !tag.isCommunity).toList()
      : post.tagged
          .where(
              (tag) => !tag.isCommunity && tag.entityId != community.entityId)
          .toList();
  return [
    ...taggingSummarySpans(context, tags,
        baseStyle: baseStyle, linkColor: linkColor),
    if (community != null &&
        post.author.entityId != community.entityId &&
        CommunityPostScope.of(context) != community.entityId) ...[
      TextSpan(
          text: tags.isEmpty ? ' posted in ' : ' · posted in ',
          style: baseStyle),
      TextSpan(
          children: communityNameSpans(context, community,
              scaleWithParagraph: scaleCommunityWithParagraph,
              onTap: () => context.push(
                  '/communities/${Uri.encodeComponent(community.realmId)}'),
              style: baseStyle.copyWith(
                  fontWeight: FontWeight.w700, color: linkColor))),
    ],
  ];
}

/// Inline spans for "is with A, B and C", to be appended after the author's
/// name in the header's Text.rich.
///
/// Spans rather than widgets so the whole header wraps as ONE sentence - a Row
/// of chips would break mid-phrase and can't share a line with the name.
List<InlineSpan> taggingSummarySpans(
  BuildContext context,
  List<PostPreviewAuthor> tagged, {
  required TextStyle baseStyle,
  required Color linkColor,
}) {
  if (tagged.isEmpty) return const [];

  final named = tagged.take(_kMaxNamedTags).toList();
  final remaining = tagged.length - named.length;
  final spans = <InlineSpan>[TextSpan(text: " is with ", style: baseStyle)];

  for (var i = 0; i < named.length; i++) {
    if (i > 0) {
      // "A, B and C" - the last separator is "and" only when nothing is being
      // collapsed after it, otherwise it reads "A, B and 2 others".
      final isLastNamed = i == named.length - 1 && remaining == 0;
      spans.add(TextSpan(text: isLastNamed ? " and " : ", ", style: baseStyle));
    }
    final entity = named[i];
    spans.add(TextSpan(
      text: entity.displayName,
      style: baseStyle.copyWith(fontWeight: FontWeight.w700, color: linkColor),
      recognizer: TapGestureRecognizer()
        ..onTap = () {
          if (entity.handle.isEmpty) return;
          context.push(switch (entity.type) {
            'realm' => '/realm/${entity.handle}',
            'bot' => '/bot/${entity.handle}',
            _ => '/user/${entity.handle}',
          });
        },
    ));
    if (entity.isVerified) {
      spans.add(const TextSpan(text: "\u00A0\u2060"));
      spans.add(TextSpan(
        text: String.fromCharCode(Icons.verified.codePoint),
        style: TextStyle(
          fontFamily: Icons.verified.fontFamily,
          package: Icons.verified.fontPackage,
          fontSize: 13,
          color: linkColor,
        ),
      ));
    }
    // A tagged PAGE, marked the same way the member lists and inbox rows
    // mark one. Muted, like the bot glyph below: it is a fact about the
    // entity, not part of the link.
    if (entity.isRealm) {
      spans.add(const TextSpan(text: " ⁠"));
      spans.add(TextSpan(
        text: String.fromCharCode(Icons.flag_outlined.codePoint),
        style: TextStyle(
          fontFamily: Icons.flag_outlined.fontFamily,
          package: Icons.flag_outlined.fontPackage,
          fontSize: 13,
          color: baseStyle.color,
        ),
      ));
    }
    // Says "software", never the verified glyph above - and in the muted
    // colour, since it is a fact about the entity rather than a link.
    if (entity.type == 'bot') {
      spans.add(const TextSpan(text: "\u00A0\u2060"));
      spans.add(TextSpan(
        text: String.fromCharCode(Icons.smart_toy.codePoint),
        style: TextStyle(
          fontFamily: Icons.smart_toy.fontFamily,
          package: Icons.smart_toy.fontPackage,
          fontSize: 13,
          color: baseStyle.color,
        ),
      ));
    }
  }

  if (remaining > 0) {
    spans.add(TextSpan(
      text: " and $remaining other${remaining > 1 ? 's' : ''}",
      style: baseStyle,
    ));
  }
  return spans;
}

class PostTagChips extends StatelessWidget {
  const PostTagChips({super.key, required this.selected, this.onRemove});

  final List<SearchResultUser> selected;
  final ValueChanged<SearchResultUser>? onRemove;

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final entity in selected)
            InputChip(
              key: ValueKey('post-tag-${entity.entityId}'),
              avatar: _avatar(entity, 21),
              showCheckmark: false,
              label: _name(context, entity, compact: true),
              deleteButtonTooltipMessage: 'Remove ${_displayName(entity)}',
              onDeleted: onRemove == null ? null : () => onRemove!(entity),
              deleteIcon: Icon(Icons.close, size: 14, color: p.text2),
              backgroundColor: p.surface2,
              side: BorderSide(color: p.border2),
              shape: const StadiumBorder(),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
        ],
      ),
    );
  }
}

String _displayName(SearchResultUser entity) =>
    entity.displayName.isEmpty ? entity.username : entity.displayName;

const _tagResultAvatarSize = 35.0;
const _tagResultMinHeight = 52.0;
const _tagResultVerticalPadding = 6.0;
const _tagResultTitleGap = 10.0;
const _tagResultSpacing = 4.0;

Widget _avatar(SearchResultUser entity, double size) => CLAvatar(
      id: entity.entityId,
      entityId: entity.entityId,
      name: _displayName(entity),
      src: entity.profile,
      size: size,
      kind: entity.type,
    );

TextStyle _tagNameStyle(BuildContext context, {bool compact = false}) =>
    TextStyle(
      color: cl(context).text,
      fontSize: compact ? CLType.caption : CLType.title,
      fontWeight: FontWeight.w600,
    );

TextStyle _tagHandleStyle(BuildContext context) =>
    TextStyle(color: cl(context).text2, fontSize: CLType.caption);

Widget _name(BuildContext context, SearchResultUser entity,
    {bool compact = false}) {
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(
        child: Text(
          _displayName(entity),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _tagNameStyle(context, compact: compact),
        ),
      ),
      ...clEntityMarkers(
        context,
        isVerified: entity.isVerified,
        isPage: entity.isRealm,
        isBot: entity.type == 'bot',
        badgeSize: compact ? 12 : 14,
        kindSize: compact ? 11 : 13,
      ),
    ],
  );
}

class TagEntityPicker extends StatefulWidget {
  const TagEntityPicker({
    super.key,
    required this.selected,
    required this.onChanged,
    this.communityEntityId,
    this.enabled = true,
    this.expandEmpty = true,
  });

  final String? communityEntityId;
  final List<SearchResultUser> selected;
  final ValueChanged<List<SearchResultUser>> onChanged;
  final bool enabled;
  final bool expandEmpty;

  @override
  State<TagEntityPicker> createState() => _TagEntityPickerState();
}

class _TagEntityPickerState extends State<TagEntityPicker> {
  final _controller = TextEditingController();
  List<SearchResultUser> _results = const [];
  bool _searching = false;
  int _generation = 0;

  @override
  void didUpdateWidget(covariant TagEntityPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.communityEntityId != widget.communityEntityId) {
      _generation++;
      _controller.clear();
      _results = const [];
      _searching = false;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search(String input) async {
    final generation = ++_generation;
    final query = input.trim();
    setState(() {
      _results = const [];
      _searching = query.isNotEmpty;
    });
    if (query.isEmpty) return;

    final found = await SearchApi().searchEntitiesRequest(
      query,
      types: 'user,realm,bot',
      communityEntityId: widget.communityEntityId,
    );
    if (!mounted || generation != _generation) return;
    setState(() {
      _results = found;
      _searching = false;
    });
  }

  void _toggle(SearchResultUser entity) {
    final next = [...widget.selected];
    final index = next.indexWhere((item) => item.entityId == entity.entityId);
    if (index >= 0) {
      next.removeAt(index);
    } else {
      next.add(entity);
    }
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled;
    final selectedIds = widget.selected.map((item) => item.entityId).toSet();
    final empty = _TagSearchHint(hasQuery: _controller.text.trim().isNotEmpty);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PostComposerHeading('Tags'),
        const SizedBox(height: 10),
        ExcludeFocus(
          excluding: !enabled,
          child: IgnorePointer(
            ignoring: !enabled,
            child: CLField(
              icon: Icons.search,
              placeholder: 'Search people, pages, or bots',
              controller: _controller,
              onChanged: _search,
            ),
          ),
        ),
        if (widget.selected.isNotEmpty) ...[
          const SizedBox(height: 10),
          PostTagChips(
              selected: widget.selected, onRemove: enabled ? _toggle : null),
        ],
        const SizedBox(height: 10),
        if (_searching)
          const _TagSearchSkeleton()
        else if (_results.isEmpty)
          widget.expandEmpty ? Expanded(child: empty) : empty
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: _tagResultSpacing,
            children: [
              for (final entity in _results)
                CheckboxListTile(
                  key: ValueKey('post-tag-result-${entity.entityId}'),
                  contentPadding: EdgeInsets.zero,
                  minTileHeight: _tagResultMinHeight,
                  minVerticalPadding: _tagResultVerticalPadding,
                  horizontalTitleGap: _tagResultTitleGap,
                  visualDensity: VisualDensity.standard,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.trailing,
                  secondary: _avatar(entity, _tagResultAvatarSize),
                  title: _name(context, entity),
                  subtitle: Text('@${entity.username}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _tagHandleStyle(context)),
                  value: selectedIds.contains(entity.entityId),
                  onChanged: enabled ? (_) => _toggle(entity) : null,
                ),
            ],
          ),
      ],
    );
  }
}

class _TagSearchHint extends StatelessWidget {
  const _TagSearchHint({required this.hasQuery});

  final bool hasQuery;

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    return DecoratedBox(
      key: const ValueKey('post-tag-empty-banner'),
      decoration: BoxDecoration(
        color: p.surface2,
        border: Border.all(color: p.border),
        borderRadius: BorderRadius.circular(CLRadii.md),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: CLEmptyState(
            compact: true,
            icon: hasQuery ? Icons.search_off : Icons.person_search_outlined,
            iconBg: p.surface3,
            iconColor: p.text2,
            iconBorderColor: p.border,
            title: hasQuery ? 'No matches found' : 'Find people to tag',
            subtitle: hasQuery
                ? 'Try another name or @username.'
                : 'Search by name or @username.',
          ),
        ),
      ),
    );
  }
}

class _TagSearchSkeleton extends StatelessWidget {
  const _TagSearchSkeleton();

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: 'Searching for people, pages, and bots',
        liveRegion: true,
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: _tagResultSpacing,
          children: [
            for (var index = 0; index < 3; index++)
              ListTile(
                key: ValueKey('post-tag-skeleton-row-$index'),
                contentPadding: EdgeInsets.zero,
                minTileHeight: _tagResultMinHeight,
                minVerticalPadding: _tagResultVerticalPadding,
                horizontalTitleGap: _tagResultTitleGap,
                visualDensity: VisualDensity.standard,
                dense: true,
                leading: const CLSkeleton(
                  width: _tagResultAvatarSize,
                  height: _tagResultAvatarSize,
                  borderRadius: BorderRadius.all(
                      Radius.circular(_tagResultAvatarSize / 2)),
                ),
                title: PostComposerSkeletonLine(
                  style: _tagNameStyle(context),
                  width: 140,
                  height: 10,
                ),
                subtitle: PostComposerSkeletonLine(
                  style: _tagHandleStyle(context),
                  width: 90,
                  height: 8,
                ),
                trailing: const SizedBox.square(
                  dimension: kMinInteractiveDimension - 8,
                  child: Center(
                    child: CLSkeleton(
                      width: 18,
                      height: 18,
                      borderRadius: BorderRadius.all(Radius.circular(4)),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
}
