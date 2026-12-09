import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/reusables/widgets/community_identity_toggle.dart';
import 'package:chatterloop_app/models/user_models/community_model.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:flutter/material.dart';

const _audiences = [
  ('public', 'Public', 'Anyone can see this post', Icons.public),
  (
    'connections',
    'Connections',
    'Only your connections can see this post',
    Icons.people_outline
  ),
  ('private', 'Only me', 'Only you can see this post', Icons.lock_outline),
];

IconData? composerAudienceIcon(String privacy) {
  for (final option in _audiences) {
    if (option.$1 == privacy) return option.$4;
  }
  return null;
}

void finishPostComposer(BuildContext context, bool result) {
  final route = ModalRoute.of<bool>(context);
  final navigator = route?.navigator;
  if (route == null || navigator == null || !route.isActive) return;
  if (route.isCurrent) {
    navigator.pop(result);
  } else {
    navigator.removeRoute(route, result);
  }
}

enum _ComposerTab {
  write('Write', Icons.edit_note_outlined),
  audience('Audience', Icons.public),
  destination('Post in', Icons.groups_outlined),
  tags('Tags', Icons.person_add_alt_1_outlined),
  location('Location', Icons.location_on_outlined);

  const _ComposerTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

typedef PostComposerIntroBuilder = Widget Function(bool showTimeline);

/// Shared presentation for new posts, reposts, and profile media updates.
/// Each caller still owns its draft, eligibility rules, and publishing.
class PostComposerScreen extends StatefulWidget {
  const PostComposerScreen({
    super.key,
    required this.title,
    required this.submitLabel,
    required this.author,
    required this.write,
    required this.privacy,
    this.onSubmit,
    this.onAudienceChanged,
    this.destination,
    this.tags,
    this.tagCount = 0,
    this.community,
    this.anonymous = false,
    this.onAnonymousChanged,
    this.showDestinationSummary = true,
    this.busy = false,
    this.status,
    this.progress,
    this.notice,
    this.singlePage = false,
    this.onCancelSubmission,
  });

  final String title;
  final String submitLabel;
  final UserAccount author;
  final Widget write;
  final String privacy;
  final VoidCallback? onSubmit;
  final ValueChanged<String>? onAudienceChanged;
  final Widget Function(PostComposerIntroBuilder intro)? destination;
  final Widget? tags;
  final int tagCount;
  final Community? community;
  final bool anonymous;
  final ValueChanged<bool>? onAnonymousChanged;
  final bool showDestinationSummary;
  final bool busy;
  final String? status;
  final double? progress;
  final String? notice;
  final bool singlePage;
  final VoidCallback? onCancelSubmission;

  @override
  State<PostComposerScreen> createState() => _PostComposerScreenState();
}

class _PostComposerScreenState extends State<PostComposerScreen> {
  _ComposerTab _active = _ComposerTab.write;
  final _visited = {_ComposerTab.write};

  bool _available(_ComposerTab tab) => switch (tab) {
        _ComposerTab.write => true,
        _ComposerTab.audience =>
          widget.community == null && widget.onAudienceChanged != null,
        _ComposerTab.destination => widget.destination != null,
        _ComposerTab.tags => widget.tags != null,
        _ComposerTab.location => false,
      };

  @override
  void didUpdateWidget(covariant PostComposerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_available(_active)) _active = _ComposerTab.write;
  }

  void _show(_ComposerTab tab) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _active = tab;
      _visited.add(tab);
    });
  }

  (String, String, String, IconData) get _audience => _audiences.firstWhere(
        (option) => option.$1 == widget.privacy,
        orElse: () => _audiences.first,
      );

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    return CLScreen(
      backgroundColor: p.surface,
      appBar: AppBar(
        centerTitle: false,
        leadingWidth: 48,
        titleSpacing: 4,
        leading: const BackButton(),
        title: Text(widget.title),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: CLBtn(
              label: widget.submitLabel,
              size: CLBtnSize.sm,
              onPressed: widget.busy ? null : widget.onSubmit,
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: p.border),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            children: [
              Expanded(
                child: widget.singlePage
                    ? _singlePage(context)
                    : IndexedStack(
                        index: _active.index,
                        children: [
                          for (final tab in _ComposerTab.values)
                            if (_visited.contains(tab) && _available(tab))
                              ExcludeFocus(
                                excluding: tab != _active || widget.busy,
                                child: _tabContent(context, tab),
                              )
                            else
                              const SizedBox.shrink(),
                        ],
                      ),
              ),
              if (!widget.singlePage && widget.community != null) ...[
                Divider(height: 1, color: p.border),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _anonymousToggle(),
                ),
              ],
              if (!widget.singlePage) _toolbar(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _anonymousToggle() => CommunityIdentityToggle(
        title: 'Post anonymously',
        subtitle: widget.anonymous ? 'Anonymous member' : _authorName,
        value: widget.anonymous,
        onChanged: widget.busy ? null : widget.onAnonymousChanged,
      );

  Widget _singlePage(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.status case final status?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _submissionStatus(context, status),
                  if (widget.onCancelSubmission != null)
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                        onPressed: widget.onCancelSubmission,
                        child: const Text('Cancel'),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
              child: ExcludeFocus(
                excluding: widget.busy,
                child: IgnorePointer(
                  ignoring: widget.busy,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _intro(context, showTimeline: false),
                      widget.write,
                      if (widget.destination case final destination?) ...[
                        const SizedBox(height: 18),
                        destination((_) => const SizedBox.shrink()),
                      ],
                      if (widget.community != null) ...[
                        const SizedBox(height: 8),
                        _anonymousToggle(),
                      ],
                      if (_available(_ComposerTab.audience)) ...[
                        const SizedBox(height: 18),
                        _panel(context, _ComposerTab.audience),
                      ],
                      if (widget.tags case final tags?) ...[
                        const SizedBox(height: 18),
                        tags,
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );

  Widget _tabContent(BuildContext context, _ComposerTab tab) {
    final panel = IgnorePointer(
      ignoring: widget.busy,
      child: TickerMode(enabled: tab == _active, child: _panel(context, tab)),
    );
    if (tab == _ComposerTab.tags) {
      return CustomScrollView(
        key: PageStorageKey(tab),
        primary: false,
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
              child: _intro(context),
            ),
          ),
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: panel,
            ),
          ),
        ],
      );
    }
    return ListView(
      key: PageStorageKey(tab),
      primary: false,
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
      children: [if (tab != _ComposerTab.destination) _intro(context), panel],
    );
  }

  Widget _intro(BuildContext context, {bool showTimeline = true}) {
    final p = cl(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _identity(context, showTimeline: showTimeline),
        const SizedBox(height: 18),
        if (widget.notice case final notice?) ...[
          Text(notice, style: TextStyle(color: p.text2, fontSize: CLType.body)),
          const SizedBox(height: 12),
        ],
        if (!widget.singlePage && widget.status != null)
          _submissionStatus(context, widget.status!),
      ],
    );
  }

  Widget _submissionStatus(BuildContext context, String status) {
    final p = cl(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(status,
              style: TextStyle(
                  color: p.text,
                  fontSize: CLType.title,
                  fontWeight: FontWeight.w600)),
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: widget.progress,
          minHeight: 4,
          backgroundColor: p.brandSoft,
          borderRadius: BorderRadius.circular(CLRadii.pill),
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  String get _authorName => widget.author.activeDisplayName.trim().isEmpty
      ? 'My profile'
      : widget.author.activeDisplayName;

  Widget _identity(BuildContext context, {required bool showTimeline}) {
    final p = cl(context);
    final community = widget.community;
    final anonymous = community != null && widget.anonymous;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (anonymous)
          CircleAvatar(
            radius: 21,
            backgroundColor: p.brandSoft,
            child: Icon(Icons.person_outline, color: p.brand),
          )
        else
          CLAvatar(
            id: widget.author.activeAvatarSeed,
            name: _authorName,
            src: widget.author.activeAvatarSrc,
            size: 42,
            kind: widget.author.activeEntity?.type,
          ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(anonymous ? 'Anonymous member' : _authorName,
                  style: TextStyle(
                      color: p.text,
                      fontSize: CLType.sectionTitle,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 7,
                runSpacing: 5,
                children: [
                  if (widget.showDestinationSummary &&
                      (showTimeline || community != null))
                    _summary(
                        context,
                        community?.name ?? 'Your timeline',
                        community == null
                            ? Icons.home_outlined
                            : Icons.groups_outlined),
                  _summary(
                    context,
                    community == null
                        ? _audience.$2
                        : community.isPrivate
                            ? 'Members only'
                            : 'Public community',
                    community == null
                        ? _audience.$4
                        : community.isPrivate
                            ? Icons.lock_outline
                            : Icons.public,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _summary(BuildContext context, String label, IconData icon) {
    final p = cl(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(CLRadii.pill),
        border: Border.all(color: p.border),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 15, color: p.text2),
        const SizedBox(width: 5),
        Flexible(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: p.text2,
                    fontSize: CLType.caption,
                    fontWeight: FontWeight.w600))),
      ]),
    );
  }

  Widget _panel(BuildContext context, _ComposerTab tab) => switch (tab) {
        _ComposerTab.write => widget.write,
        _ComposerTab.tags => widget.tags!,
        _ComposerTab.destination => widget.destination!(
            (showTimeline) => _intro(context, showTimeline: showTimeline)),
        _ComposerTab.audience => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const PostComposerHeading('Who can see this post?'),
              const SizedBox(height: 10),
              for (final option in _audiences)
                PostComposerChoice(
                  title: option.$2,
                  subtitle: option.$3,
                  icon: option.$4,
                  selected: widget.privacy == option.$1,
                  onTap: widget.busy
                      ? null
                      : () => widget.onAudienceChanged!(option.$1),
                ),
            ],
          ),
        _ComposerTab.location => const SizedBox.shrink(),
      };

  Widget _toolbar(BuildContext context) {
    final p = cl(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(5, 6, 5, 6),
      decoration:
          BoxDecoration(border: Border(top: BorderSide(color: p.border))),
      child: Row(children: [
        for (final tab in _ComposerTab.values)
          Expanded(
              child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1),
            child: _tab(context, tab),
          )),
      ]),
    );
  }

  Widget _tab(BuildContext context, _ComposerTab tab) {
    final p = cl(context);
    final enabled = !widget.busy && _available(tab);
    final selected = enabled && _active == tab;
    final onTap = enabled ? () => _show(tab) : null;
    final color = !enabled
        ? Color.alphaBlend(p.text3.withValues(alpha: .72), p.surface)
        : selected
            ? p.brand
            : p.text2;
    final icon = tab == _ComposerTab.audience
        ? widget.community == null
            ? _audience.$4
            : Icons.lock_outline
        : tab.icon;
    final hasCount = tab == _ComposerTab.tags && enabled && widget.tagCount > 0;
    return Semantics(
      label: hasCount ? 'Tags, ${widget.tagCount} selected' : tab.label,
      button: true,
      enabled: enabled,
      selected: selected,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: selected ? p.brandSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(CLRadii.sm),
        child: InkWell(
          key: ValueKey('post-composer-tab-${tab.name}'),
          borderRadius: BorderRadius.circular(CLRadii.sm),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 55),
            child:
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Stack(clipBehavior: Clip.none, children: [
                Icon(icon, size: 22, color: color),
                if (hasCount)
                  Positioned(
                    top: -3,
                    right: -9,
                    child: Container(
                      constraints:
                          const BoxConstraints(minWidth: 15, minHeight: 15),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                          color: p.brand,
                          borderRadius: BorderRadius.circular(CLRadii.pill)),
                      child: Text(widget.tagCount.toString(),
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: CLType.meta,
                              height: 1,
                              fontWeight: FontWeight.w700)),
                    ),
                  ),
              ]),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(tab.label,
                    maxLines: 1,
                    style: TextStyle(
                        color: color,
                        fontSize: CLType.caption,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w600)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class PostComposerHeading extends StatelessWidget {
  const PostComposerHeading(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Text(text,
      style: TextStyle(
          color: cl(context).text,
          fontSize: CLType.screenTitle,
          fontWeight: FontWeight.w700));
}

class PostComposerCaption extends StatelessWidget {
  const PostComposerCaption({
    super.key,
    required this.controller,
    required this.optional,
    required this.enabled,
    this.onChanged,
  });
  final TextEditingController controller;
  final bool optional;
  final bool enabled;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(CLRadii.md),
      borderSide: BorderSide(color: p.border),
    );
    return TextField(
      controller: controller,
      minLines: optional ? 3 : 4,
      maxLines: null,
      enabled: enabled,
      onChanged: onChanged,
      textCapitalization: TextCapitalization.sentences,
      style: TextStyle(color: p.text, fontSize: CLType.title, height: 1.5),
      decoration: InputDecoration(
        hintText:
            optional ? 'Add a caption (optional)' : 'What’s on your mind?',
        hintStyle: TextStyle(color: p.text2),
        filled: true,
        fillColor: p.surface2,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        border: border,
        enabledBorder: border,
        disabledBorder: border,
      ),
    );
  }
}

class PostComposerChoice extends StatelessWidget {
  const PostComposerChoice({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.onTap,
  }) : _skeletonWidth = null;

  const PostComposerChoice.skeleton({super.key, required double lineWidth})
      : _skeletonWidth = lineWidth,
        title = '',
        subtitle = '',
        icon = Icons.groups_outlined,
        selected = false,
        onTap = null;

  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;
  final double? _skeletonWidth;

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final lineWidth = _skeletonWidth;
    final titleStyle = TextStyle(
      color: p.text,
      fontSize: CLType.title,
      fontWeight: FontWeight.w600,
    );
    final subtitleStyle = TextStyle(color: p.text2, fontSize: CLType.caption);
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Material(
        color: selected ? p.brandSoft : p.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CLRadii.sm),
          side: BorderSide(
              color: selected ? p.brand.withValues(alpha: .28) : p.border),
        ),
        child: ListTile(
          onTap: onTap,
          selected: selected,
          leading: lineWidth == null
              ? Icon(icon, size: 21, color: selected ? p.brand : p.text2)
              : const CLSkeleton(width: 21, height: 21),
          title: lineWidth == null
              ? Text(title, style: titleStyle)
              : PostComposerSkeletonLine(
                  style: titleStyle, width: lineWidth, height: 10),
          subtitle: lineWidth == null
              ? Text(subtitle, style: subtitleStyle)
              : PostComposerSkeletonLine(
                  style: subtitleStyle, width: lineWidth * .64, height: 8),
          trailing:
              selected ? Icon(Icons.check, size: 19, color: p.brand) : null,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(CLRadii.sm)),
          dense: true,
        ),
      ),
    );
  }
}

/// Uses the row's text metrics to keep a skeleton aligned at larger text sizes.
class PostComposerSkeletonLine extends StatelessWidget {
  const PostComposerSkeletonLine({
    super.key,
    required this.style,
    required this.width,
    required this.height,
  });

  final TextStyle style;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          Text('Ag',
              maxLines: 1, style: style.copyWith(color: Colors.transparent)),
          CLSkeleton(width: width, height: height),
        ],
      );
}
