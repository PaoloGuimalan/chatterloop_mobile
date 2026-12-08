// Creating a post: the inline trigger card that sits above a profile's feed,
// and the composer it opens. Flutter counterpart of webapp's PostsContainer
// composer row + NewPostModal.
//
// WHO SEES THE TRIGGER is the caller's call, and the two profile screens differ:
// a person's profile shows it to the owner and to any visitor who may see the
// profile at all (canView), a page's shows it only to an admin. Neither rule
// lives here - this widget is handed a decision, not a profile.
//
// TAGGING is the one thing the composer itself is opinionated about. Writing on
// someone's profile is not "posting to their wall": there is no such thing
// server-side. It creates a post of YOUR own that TAGS them, which is exactly
// what web does by seeding NewPostModal's taggedEntities with the profile owner
// when `isViewingOtherProfile`. The composer takes an optional [autoTag] and
// pre-selects it - removable like any other tag, and the picker stays fully
// usable either way. Opened from your own profile, or anywhere else, it starts
// empty.

import 'package:chatterloop_app/core/requests/community_api.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/models/user_models/community_model.dart';

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/requests/newsfeed_api.dart';
import 'package:chatterloop_app/core/requests/profile_api.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_composer_screen.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_tagging.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/community_destination_picker.dart';
import 'package:chatterloop_app/core/reusables/widgets/post_video_widget.dart';
import 'package:chatterloop_app/core/utils/upload_limits.dart';
import 'package:chatterloop_app/models/post_models/newsfeed_models.dart';
import 'package:chatterloop_app/models/user_models/search_result_model.dart';
import 'package:chatterloop_app/core/ui/cl_alerts.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:go_router/go_router.dart';

/// What the composer is being used for.
///
/// Mirrors web, where changing an avatar or cover is a POST like any other -
/// it just carries content_type "profile"/"cover_photo", which makes Node's
/// /createpost write user_account.profile/.coverphoto AND file the post. That
/// is why a changed picture shows up in the feed at all.
///
/// The two media modes are deliberately narrower than a normal post: ONE image
/// (a second avatar is meaningless), no tagging, and the picked file shown at
/// full width so you can see what you are about to publish as your face.
enum ComposerMode { post, profilePhoto, coverPhoto }

extension ComposerModeX on ComposerMode {
  bool get isMedia => this != ComposerMode.post;

  /// The value Node branches on. Null for a normal post, which derives its own.
  String? get contentType => switch (this) {
        ComposerMode.post => null,
        ComposerMode.profilePhoto => 'profile',
        ComposerMode.coverPhoto => 'cover_photo',
      };

  String get title => switch (this) {
        ComposerMode.post => 'Create a post',
        ComposerMode.profilePhoto => 'Change profile picture',
        ComposerMode.coverPhoto => 'Change cover photo',
      };

  String get submitLabel => switch (this) {
        ComposerMode.post => 'Post',
        _ => 'Save',
      };
}

/// The icon for a post's privacy status, or null when there is nothing worth
/// showing.
///
IconData? postPrivacyIcon(String status) {
  if (status == 'connections') return Icons.group;
  // "custom" is a real server value with no composer chip yet (it needs an
  // allow-list picker). It IS restricted, so it gets the closest honest icon
  // rather than falling through to nothing.
  if (status == 'custom') return Icons.groups_outlined;
  return composerAudienceIcon(status);
}

/// Whether [entityId] is the identity you are currently posting AS.
///
/// The one test for "is this profile mine", and deliberately the only one.
/// Administering a page is NOT the same as being it: while you're acting as
/// your personal account, your own page is another entity like any other - you
/// can't publish as it, and writing on it tags it, exactly as a stranger's
/// would. Switch to the page and the same profile becomes yours. That is also
/// what the SERVER does with the post: the author is resolved from the acting
/// entity in the token, so a composer that decided otherwise would just be
/// lying about where the post was going to land.
///
/// Compared on ENTITY id rather than username or account id, because that is
/// the id that follows an entity switch - the same rule the post and comment
/// options menus use for ownership.
bool isActingEntity(String entityId) =>
    entityId.isNotEmpty && appStore.state.userAuth.user.entityId == entityId;

/// The audience a new post starts with.
///
/// A private profile defaults to contacts-only, which is what the server would
/// apply anyway when the field is absent (post_visibility.default_privacy_status_for) -
/// mirrored here so the composer shows what will actually happen instead of
/// claiming "Public" and being overridden. Posting AS A PAGE always starts
/// public: profile privacy is a person-level setting and a realm has none.
String defaultPostPrivacy() {
  final user = appStore.state.userAuth.user;
  final actingAsRealm = user.activeEntity?.type == "realm";
  return user.isPrivate && !actingAsRealm ? 'connections' : 'public';
}

/// Opens the full-screen composer. Resolves true once a post has been created.
Future<bool> showCreatePostSheet(
  BuildContext context, {
  /// Pre-selected tag - the profile being visited. Null on your own profile
  /// and anywhere outside a profile.
  SearchResultUser? autoTag,
  Community? community,
  ProfileApi? profileApi,

  /// Opens straight into the media picker, like web's "Photo" button.
  bool withMedia = false,

  /// Normal post, or an avatar/cover change - see [ComposerMode].
  ComposerMode mode = ComposerMode.post,
}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  final result = await Navigator.of(context, rootNavigator: true).push<bool>(
    MaterialPageRoute(
      builder: (_) => _CreatePostScreen(
        autoTag: autoTag,
        community: community,
        profileApi: profileApi,
        withMedia: withMedia,
        mode: mode,
      ),
    ),
  );
  return result == true;
}

/// A file chosen but not yet uploaded.
class PendingMedia {
  PendingMedia(
      {required this.path,
      required this.name,
      required this.size,
      this.mimeType});
  final String path;
  final String name;
  final int size;

  /// What the gallery said it is, when it said - its copies are not always
  /// named with the original extension.
  final String? mimeType;

  bool get isVideo =>
      (mimeType?.startsWith('video/') ?? false) ||
      RegExp(r'\.(mp4|mov|avi|mkv|webm|m4v|3gp)$').hasMatch(name.toLowerCase());

  /// What /posts/upload wants in `referenceMediaTypes`, and what comes back as
  /// the reference's media type.
  String get mediaType => isVideo ? 'video' : 'image';
}

class _CreatePostScreen extends StatefulWidget {
  final SearchResultUser? autoTag;
  final Community? community;
  final ProfileApi? profileApi;
  final bool withMedia;
  final ComposerMode mode;

  const _CreatePostScreen({
    this.autoTag,
    this.community,
    this.profileApi,
    this.withMedia = false,
    this.mode = ComposerMode.post,
  });

  @override
  State<_CreatePostScreen> createState() => _CreatePostScreenState();
}

class _CreatePostScreenState extends State<_CreatePostScreen> {
  final TextEditingController _caption = TextEditingController();
  final List<PendingMedia> _media = [];

  late List<SearchResultUser> _tagged =
      widget.autoTag == null ? const [] : [widget.autoTag!];
  late String _privacy = defaultPostPrivacy();

  bool _posting = false;
  bool _pickingMedia = false;
  late Community? _community = widget.community;
  bool _anonymous = false;
  final _author = appStore.state.userAuth.user;
  int _submissionEpoch = 0;
  bool _accessBlocked = false;

  bool _canSubmit(int epoch) {
    if (!mounted ||
        ModalRoute.of(context)?.isActive != true ||
        _accessBlocked ||
        epoch != _submissionEpoch) {
      return false;
    }
    if (_author.entityId == appStore.state.userAuth.user.entityId) return true;
    finishPostComposer(context, false);
    return false;
  }

  void _accessChanged() {
    if (_community == null) return;
    _submissionEpoch++;
    setState(() {
      _accessBlocked = true;
      _posting = false;
      _progress = '';
    });
  }

  void _setDestination(Community? destination) {
    if (_posting || widget.autoTag != null) return;
    if (_author.entityId != appStore.state.userAuth.user.entityId ||
        destination?.entityId == _community?.entityId) {
      return;
    }
    setState(() {
      _community = destination;
      _anonymous = false;
    });
  }

  /// What the progress line says while a post is going out. Uploads run one
  /// file at a time, so on a slow connection this is the difference between
  /// "it's working" and "it's stuck".
  String _progress = '';
  double? _uploadProgress;

  @override
  void initState() {
    super.initState();
    communityChanges.addListener(_accessChanged);
    if (widget.withMedia) {
      // After the first frame: the picker is a platform channel, and firing it
      // during build races the opening route's transition.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pickMedia();
      });
    }
  }

  @override
  void dispose() {
    _submissionEpoch++;
    communityChanges.removeListener(_accessChanged);
    _caption.dispose();
    super.dispose();
  }

  Future<void> _pickMedia() async {
    if (_pickingMedia || _posting) return;
    setState(() => _pickingMedia = true);
    final rejected = <String>[];
    try {
      final picker = ImagePicker();
      final List<XFile> picked;
      if (widget.mode.isMedia) {
        final image = await picker.pickImage(source: ImageSource.gallery);
        picked = [if (image != null) image];
      } else {
        picked = await picker.pickMultipleMedia();
      }
      final additions = <PendingMedia>[];
      final paths = _media.map((item) => item.path).toSet();
      for (final file in picked) {
        final size = await file.length();
        if (size > UploadLimits.of(UploadFeature.postMedia).maxBytes) {
          rejected.add(file.name);
          continue;
        }
        if (!paths.add(file.path)) continue;
        additions.add(PendingMedia(
            path: file.path,
            name: file.name,
            size: size,
            mimeType: file.mimeType));
      }
      if (!mounted ||
          _author.entityId != appStore.state.userAuth.user.entityId) {
        return;
      }
      if (additions.isNotEmpty) {
        setState(() {
          if (widget.mode.isMedia) _media.clear();
          _media.addAll(additions);
        });
      }
      if (rejected.isNotEmpty) {
        _toast(
          'Skipped ${rejected.length} file(s) over ${UploadLimits.of(UploadFeature.postMedia).label}',
          type: CLAlertType.warning,
        );
      }
    } catch (_) {
      if (mounted) _toast("Couldn't open your gallery");
    } finally {
      if (mounted) setState(() => _pickingMedia = false);
    }
  }

  void _toast(String message, {CLAlertType type = CLAlertType.error}) {
    CLAlerts.show(message, type: type);
  }

  Future<void> _post() async {
    final caption = _caption.text.trim();
    if (widget.mode.isMedia && _media.isEmpty) {
      _toast("Choose a photo first", type: CLAlertType.warning);
      return;
    }
    if (!widget.mode.isMedia && caption.isEmpty && _media.isEmpty) {
      _toast("Write a caption or add a photo first", type: CLAlertType.warning);
      return;
    }
    if (_posting || _pickingMedia || _accessBlocked) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final submissionEpoch = _submissionEpoch;
    setState(() {
      _posting = true;
      _progress = 'Checking membership…';
      _uploadProgress = null;
    });
    if (_author.entityId != appStore.state.userAuth.user.entityId) {
      finishPostComposer(context, false);
      return;
    }
    final token = await ApiClient.instance.readToken();
    if (!_canSubmit(submissionEpoch)) return;
    if (_community != null) {
      try {
        final current =
            await CommunityApi(authToken: token).detail(_community!.realmId);
        if (!_canSubmit(submissionEpoch)) return;
        if (!current.isMember ||
            current.capabilities.values["can_submit_posts"] == false ||
            _author.entityId != appStore.state.userAuth.user.entityId) {
          if (!mounted) return;
          finishPostComposer(context, false);
          return;
        }
      } catch (_) {
        if (mounted) finishPostComposer(context, false);
        return;
      }
    }

    setState(() {
      _posting = true;
      _progress =
          _media.isEmpty ? 'Posting…' : 'Uploading 1 of ${_media.length}…';
    });

    // Media first: the post carries the resulting CDN urls, so a failed upload
    // has to abort before anything is created rather than publishing a post
    // that's missing half its photos.
    final uploaded = <PostMediaReference>[];
    for (var i = 0; i < _media.length; i++) {
      if (!_canSubmit(submissionEpoch)) return;
      final pending = _media[i];
      if (mounted) {
        setState(() {
          _progress = 'Uploading ${i + 1} of ${_media.length} attachments';
          _uploadProgress = null;
        });
      }
      final result =
          await (widget.profileApi ?? ProfileApi()).uploadMediaRequest(
        pending.path,
        pending.mediaType,
        action: 'post',
        authToken: token,
        onProgress: (value) {
          if (_canSubmit(submissionEpoch)) {
            setState(() => _uploadProgress = value.clamp(0.0, 1.0).toDouble());
          }
        },
        context: _community == null
            ? null
            : {
                'community_entity_id': _community!.entityId,
                'is_anonymous': _anonymous
              },
      );
      if (!_canSubmit(submissionEpoch)) return;
      if (result == null) {
        if (!mounted) return;
        setState(() {
          _posting = false;
          _progress = '';
        });
        // Already reported by the request (reportedAction).
        return;
      }
      uploaded.add(PostMediaReference(
        url: result.url,
        fileName: result.fileName,
        mediaType: result.mediaType,
      ));
    }

    if (!_canSubmit(submissionEpoch)) return;
    setState(() {
      _progress = 'Posting…';
      _uploadProgress = null;
    });

    final ok = await NewsfeedApi(authToken: token).createPostRequest(
      caption: caption,
      communityEntityId: _community?.entityId,
      isAnonymous: _community == null ? null : _anonymous,
      media: uploaded,
      // Deduped: the auto-tagged profile owner is in this list like any other
      // entity, and the picker can't add them twice, but the server takes the
      // list at face value.
      // No tagging in a media mode - web sends an empty list for these too.
      taggedEntityIds: widget.mode.isMedia
          ? const []
          : _tagged.map((entity) => entity.entityId).toSet().toList(),
      privacy: _privacy,
      // What turns this from "a photo post" into an account update.
      contentType: widget.mode.contentType,
    );
    if (!mounted || ModalRoute.of(context)?.isActive != true) return;

    if (!ok) {
      setState(() {
        _posting = false;
        _progress = '';
      });
      // Already reported by the request (reportedAction).
      return;
    }
    finishPostComposer(context, true);
  }

  void _removeTag(SearchResultUser entity) {
    setState(() => _tagged =
        _tagged.where((item) => item.entityId != entity.entityId).toList());
  }

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final photoMode = widget.mode.isMedia;
    final canPost = !_accessBlocked &&
        !_pickingMedia &&
        (_media.isNotEmpty || (!photoMode && _caption.text.trim().isNotEmpty));
    return PostComposerScreen(
      title: widget.mode.title,
      submitLabel: _posting ? 'Posting…' : widget.mode.submitLabel,
      author: _author,
      privacy: _privacy,
      community: _community,
      anonymous: _anonymous,
      showDestinationSummary: !photoMode,
      onAnonymousChanged: (value) => setState(() => _anonymous = value),
      busy: _posting,
      status: _posting ? _progress : null,
      progress: _uploadProgress,
      notice: _accessBlocked
          ? 'Community access changed. Reopen the composer to continue.'
          : null,
      onSubmit: canPost ? _post : null,
      onAudienceChanged: (value) => setState(() => _privacy = value),
      destination: photoMode || widget.autoTag != null
          ? null
          : (intro) => PostComposerDestination(
                intro: intro,
                selected: _community,
                taggedEntityIds:
                    _tagged.map((entity) => entity.entityId).toList(),
                enabled: !_posting,
                onChanged: _setDestination,
              ),
      tags: photoMode
          ? null
          : TagEntityPicker(
              communityEntityId: _community?.entityId,
              selected: _tagged,
              enabled: !_posting,
              onChanged: (value) => setState(() => _tagged = value),
            ),
      tagCount: _tagged.length,
      write: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (photoMode) ...[
            if (_media.isNotEmpty) ...[
              _profileMediaPreview(context),
              const SizedBox(height: 10),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: IntrinsicWidth(
                child: CLBtn(
                  label: _media.isEmpty ? 'Choose a photo' : 'Change photo',
                  variant: CLBtnVariant.outline,
                  iconL: Icons.add_photo_alternate_outlined,
                  onPressed: _posting || _pickingMedia ? null : _pickMedia,
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          PostComposerCaption(
            controller: _caption,
            optional: photoMode,
            enabled: !_posting,
            onChanged: (_) => setState(() {}),
          ),
          if (!photoMode) ...[
            const SizedBox(height: 16),
            if (_media.isEmpty)
              _AddMediaCard(
                  onTap: _posting || _pickingMedia ? null : _pickMedia)
            else ...[
              Text(
                  _media.length == 1
                      ? '1 attachment'
                      : '${_media.length} attachments',
                  style: TextStyle(
                      color: p.text,
                      fontSize: CLType.sectionTitle,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              _attachmentGrid(),
            ],
            if (_tagged.isNotEmpty) ...[
              const SizedBox(height: 13),
              PostTagChips(
                  selected: _tagged, onRemove: _posting ? null : _removeTag),
            ],
          ],
        ],
      ),
    );
  }

  Widget _attachmentGrid() => LayoutBuilder(
        builder: (context, constraints) {
          const gap = 8.0;
          // Floor to avoid floating-point rounding wrapping the third item.
          final width = ((constraints.maxWidth - 2 * gap) / 3).floorToDouble();
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final item in _media)
                PostMediaPreviewTile(
                  key: ValueKey(item.path),
                  item: item,
                  width: width,
                  onRemove: _posting || _pickingMedia
                      ? null
                      : () => setState(() => _media.remove(item)),
                ),
              _AddMediaCard(
                width: width,
                onTap: _posting || _pickingMedia ? null : _pickMedia,
              ),
            ],
          );
        },
      );

  Widget _profileMediaPreview(BuildContext context) {
    final p = cl(context);
    final cover = widget.mode == ComposerMode.coverPhoto;
    final image = CLNetworkImage(
      src: _media.single.path,
      isLocal: true,
      width: double.infinity,
      height: double.infinity,
      fit: BoxFit.cover,
      errorBuilder: (_) => Center(
        child: Icon(Icons.broken_image_outlined, size: 26, color: p.text3),
      ),
    );
    return CLCard(
      padding: const EdgeInsets.all(16),
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (cover)
            ClipRRect(
              borderRadius: BorderRadius.circular(CLRadii.sm),
              child: AspectRatio(aspectRatio: 3, child: image),
            )
          else
            SizedBox.square(dimension: 188, child: ClipOval(child: image)),
          if (!_posting && !_pickingMedia)
            Positioned(
              right: 4,
              top: 4,
              child: _RemoveComposerMedia(
                tooltip: 'Remove photo',
                onPressed: () => setState(_media.clear),
              ),
            ),
        ],
      ),
    );
  }
}

const _attachmentHeight = 115.0;

class _AddMediaCard extends StatelessWidget {
  const _AddMediaCard({this.width, this.onTap});
  final double? width;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(CLRadii.md),
      side: BorderSide(color: p.border2),
    );
    return SizedBox(
      height: _attachmentHeight,
      width: width ?? double.infinity,
      child: Material(
        color: p.surface2,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.add,
                    size: 29, color: onTap == null ? p.text3 : p.brand),
                const SizedBox(height: 5),
                Flexible(
                  child: Text('Add photo/video',
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: onTap == null ? p.text3 : p.text2,
                          fontSize: CLType.meta,
                          fontWeight: FontWeight.w500)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PostMediaPreviewTile extends StatelessWidget {
  const PostMediaPreviewTile({
    super.key,
    required this.item,
    required this.onRemove,
    this.width = _attachmentHeight,
  });

  final PendingMedia item;
  final VoidCallback? onRemove;
  final double width;

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final video = item.isVideo;
    final sizeMb = (item.size / (1024 * 1024)).toStringAsFixed(1);
    return Semantics(
      container: true,
      label: '${video ? 'Video' : 'Photo'} · $sizeMb MB',
      child: SizedBox(
        width: width,
        height: _attachmentHeight,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(CLRadii.md),
              child: ColoredBox(
                color: p.surface2,
                child: video
                    ? VideoFirstFrame(
                        source: item.path,
                        isLocalFile: true,
                        showPlayBadge: false)
                    : CLNetworkImage(
                        src: item.path,
                        isLocal: true,
                        fit: BoxFit.cover,
                        errorBuilder: (_) => Center(
                            child: Icon(Icons.broken_image_outlined,
                                size: 22, color: p.text3)),
                      ),
              ),
            ),
            if (video)
              Positioned(
                left: 8,
                bottom: 8,
                child: ExcludeSemantics(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(CLRadii.xs),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                      child: Row(children: [
                        Icon(Icons.play_arrow, color: Colors.white, size: 14),
                        SizedBox(width: 3),
                        Text('Video',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: CLType.caption,
                                fontWeight: FontWeight.w600)),
                      ]),
                    ),
                  ),
                ),
              ),
            if (onRemove != null)
              Positioned(
                right: 4,
                top: 4,
                child: _RemoveComposerMedia(
                    tooltip: video ? 'Remove video' : 'Remove photo',
                    onPressed: onRemove!),
              ),
          ],
        ),
      ),
    );
  }
}

class _RemoveComposerMedia extends StatelessWidget {
  const _RemoveComposerMedia({required this.tooltip, required this.onPressed});
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: const Icon(Icons.close, size: 17),
        style: IconButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: Colors.black54,
          minimumSize: const Size.square(35),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );
}

/// The card above a profile's feed that opens the composer.
///
/// A trigger, not an editor: tapping the field opens the composer rather than
/// typing in place, because the real composer needs the keyboard, the media
/// list, the tag picker and the audience row at once - the same reason web's
/// row only focuses to open its modal.
class ProfileComposerCard extends StatelessWidget {
  /// Avatar shown on the row - the ACTING entity's, since that's who the post
  /// will be from, not the profile being viewed.
  final String? avatarId;
  final String? avatarName;
  final String? avatarSrc;

  /// "Share your thoughts…" on your own, "Write on X's wall…" on someone
  /// else's - web's exact split.
  final String placeholder;

  /// Preselects the visited profile in the composer.
  final SearchResultUser? autoTag;
  final Community? community;

  /// Fired after a post is created, so the feed below reloads.
  final VoidCallback onPosted;

  /// Adds the Moments shortcut to the acting identity's composer.
  final bool showMoment;

  const ProfileComposerCard({
    super.key,
    this.avatarId,
    this.avatarName,
    this.avatarSrc,
    required this.placeholder,
    this.autoTag,
    this.community,
    required this.onPosted,
    this.showMoment = false,
  });

  /// The composer with NO profile context - the newsfeed.
  ///
  /// Nothing to be "on", so nothing to pre-tag and no wall to write on: it is
  /// simply your own composer, wearing the acting entity's face.
  factory ProfileComposerCard.forActingEntity({
    Key? key,
    required String placeholder,
    required VoidCallback onPosted,
    bool showMoment = false,
    Community? community,
  }) {
    final user = appStore.state.userAuth.user;
    final acting = user.activeEntity;
    return ProfileComposerCard(
      key: key,
      avatarId: user.entityId,
      avatarName: acting?.name ?? user.personalDisplayName,
      avatarSrc: acting?.profile ?? user.profile,
      placeholder: placeholder,
      onPosted: onPosted,
      showMoment: showMoment,
      community: community,
    );
  }

  /// The composer for a profile - person or page, one rule for both.
  ///
  /// [profile] is the profile being VIEWED, in the shape the tag picker
  /// speaks. Whether it counts as "yours" is decided by [isActingEntity]
  /// alone, and everything else follows from that: your own profile gets the
  /// plain placeholder and no pre-selected tag, anyone else's pre-tags them.
  ///
  /// The row always wears the ACTING entity's face, because that is who the
  /// post will be from - never the profile being looked at.
  factory ProfileComposerCard.forProfile({
    Key? key,
    required SearchResultUser profile,
    required VoidCallback onPosted,

    /// What the field says on your own profile. Differs by kind - a person
    /// shares a thought, a page publishes.
    String ownPlaceholder = "Share your thoughts…",
  }) {
    final user = appStore.state.userAuth.user;
    final acting = user.activeEntity;
    final own = isActingEntity(profile.entityId);
    final name =
        profile.displayName.isEmpty ? profile.username : profile.displayName;

    return ProfileComposerCard(
      key: key,
      avatarId: user.entityId,
      avatarName: acting?.name ?? user.personalDisplayName,
      avatarSrc: acting?.profile ?? user.profile,
      placeholder: own
          ? ownPlaceholder
          : profile.isRealm
              ? "Write on $name's page…"
              : "Write on $name's wall…",
      // Your own profile pre-tags nobody; everyone else's pre-tags them. See
      // the file header for why writing on a profile is a tag, not a wall post.
      autoTag: own ? null : profile,
      showMoment: own,
      onPosted: onPosted,
    );
  }

  Future<void> _open(BuildContext context, {bool withMedia = false}) async {
    final created = await showCreatePostSheet(
      context,
      autoTag: autoTag,
      community: community,
      withMedia: withMedia,
    );
    if (created) onPosted();
  }

  Future<void> _openScene(BuildContext context) async {
    final created = await context.push<bool>('/scenes/new', extra: community);
    if (created == true && context.mounted) onPosted();
  }

  @override
  Widget build(BuildContext context) {
    final p = cl(context);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border.all(color: p.border),
        borderRadius: BorderRadius.circular(CLRadii.md),
      ),
      child: Column(
        children: [
          Row(
            children: [
              CLAvatar(
                id: avatarId,
                // Already the signed-in entity at both call sites, so the composer's
                // own avatar reads as active like every other face of yours.
                entityId: avatarId,
                name: avatarName,
                src: avatarSrc,
                size: 38,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  onTap: () => _open(context),
                  borderRadius: BorderRadius.circular(CLRadii.pill),
                  child: Container(
                    height: 38,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: p.input,
                      borderRadius: BorderRadius.circular(CLRadii.pill),
                      border: Border.all(color: p.border),
                    ),
                    child: Text(
                      placeholder,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: CLType.body, color: p.text3),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Divider(height: 1, color: p.border),
          const SizedBox(height: 4),
          Row(
            // spaceBetween puts all the slack in ONE place - between the two -
            // so each sits on its own edge.
            //
            // A Spacer here did not: Flexible and Spacer each claim half the
            // free space, but Flexible is LOOSE, so Photo renders narrower than
            // its half and the leftover falls after Post, pushing it inward.
            // Flexible stays for the label, which still has to ellipsize at a
            // large text scale rather than overflow.
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Left, like web's composer: an option you scan past on the way
              // to the field above, not a call to action competing with Post.
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      flex: 5,
                      child: _ComposerAction(
                        icon: Icons.image_outlined,
                        color: p.green,
                        label: "Photos/Videos",
                        onTap: () => _open(context, withMedia: true),
                      ),
                    ),
                    if (showMoment && community == null)
                      Flexible(
                        flex: 4,
                        child: _ComposerAction(
                          icon: Icons.timelapse_rounded,
                          color: p.brand,
                          label: "Moments",
                          onTap: () => context.push('/moments/new'),
                        ),
                      ),
                    if (autoTag == null)
                      Flexible(
                        flex: 3,
                        child: _ComposerAction(
                          icon: Icons.movie_outlined,
                          color: p.brand,
                          label: "Scenes",
                          onTap: () => _openScene(context),
                        ),
                      ),
                  ],
                ),
              ),
              CLBtn(
                label: "Post",
                size: CLBtnSize.sm,
                onPressed: () => _open(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A shortcut in the composer card.
class _ComposerAction extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  const _ComposerAction({
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(CLRadii.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: CLType.caption,
                  fontWeight: FontWeight.w600,
                  color: p.text2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
