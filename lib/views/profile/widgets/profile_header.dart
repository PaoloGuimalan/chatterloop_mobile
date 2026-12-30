// Shared profile hero section - cover photo, overlapping avatar, name/badge,
// email, username, an actions slot (screen-specific buttons), and an info
// card (gender/joined/birthdate). Mirrors webapp's Profile.tsx hero
// (ProfileCoverContainer + ProfilePicContainer + the name/info block) minus
// the Diary card and Posts/Saves/Archives feed tabs - this app doesn't have
// those features yet, so this widget is display-only by design, not a
// trimmed-down version of something that's supposed to do more.

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/models/user_models/search_result_model.dart';
import 'package:chatterloop_app/views/moments/profile_ephemeral.dart';
import 'package:flutter/material.dart';

const double _coverHeight = 170;
const double _avatarSize = 108;

IconData _genderIcon(String gender) => switch (gender) {
      "Male" => Icons.male,
      "Female" => Icons.female,
      _ => Icons.transgender,
    };

/// Same shape as ProfileHeader (cover + overlapping avatar + name/username
/// lines), shown while the profile request is still in flight - instead of
/// a bare spinner over an otherwise blank page.
class ProfileHeaderSkeleton extends StatelessWidget {
  const ProfileHeaderSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.bottomCenter,
          children: [
            const CLSkeleton(
              width: double.infinity,
              height: _coverHeight,
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(20)),
            ),
            Positioned(
              bottom: -(_avatarSize / 2),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                    shape: BoxShape.circle, color: cl(context).bg),
                child: CLSkeleton(
                  width: _avatarSize,
                  height: _avatarSize,
                  borderRadius: BorderRadius.circular(_avatarSize / 2),
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: _avatarSize / 2 + 14),
        const CLSkeleton(width: 160, height: 18),
        const SizedBox(height: 10),
        const CLSkeleton(width: 110, height: 13),
        const SizedBox(height: 24),
      ],
    );
  }
}

class ProfileHeader extends StatelessWidget {
  /// Gradient seed. NOT the presence key - see [entityId].
  final String id;

  /// The profile's entity, for the avatar's presence marker. Null for a
  /// subject that has none.
  final String? entityId;
  final String displayName;
  final String username;
  final String? email;
  final String? avatarSrc;
  final String? coverSrc;

  /// Camera buttons on the avatar and the cover. Null hides both.
  ///
  /// The OWNER's own profile only - web gates the same affordance on
  /// `authentication.user.userID === userID`. Passing a handler is the whole
  /// permission check as far as this widget is concerned; deciding it is the
  /// screen's job, since only it knows whose profile this is.
  final VoidCallback? onChangeAvatar;
  final VoidCallback? onChangeCover;
  final bool isBadged;

  /// Private profile - shows a lock beside the name, mirroring the webapp.
  /// Purely an indicator; whether content is actually withheld is `canView`,
  /// which the screen handles.
  final bool isPrivate;
  final String? gender;
  final String? joinedLabel;
  final String? birthdateLabel;
  final ProfileConnectionStats? connectionStats;
  final Widget? actions;
  final bool online;
  final double bottomSpacing;

  final String? type;

  const ProfileHeader({
    super.key,
    required this.id,
    this.entityId,
    required this.displayName,
    required this.username,
    this.email,
    this.avatarSrc,
    this.coverSrc,
    this.onChangeAvatar,
    this.onChangeCover,
    this.isBadged = false,
    this.isPrivate = false,
    this.gender,
    this.joinedLabel,
    this.birthdateLabel,
    this.connectionStats,
    this.actions,
    this.online = false,
    this.bottomSpacing = CLSpacing.profileSectionGap,
    this.type,
  });

  Widget _coverPlaceholder(CLPalette p) => Container(
        width: double.infinity,
        height: _coverHeight,
        color: p.surface2,
      );

  Widget _infoRow(CLPalette p, IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(icon, size: 19, color: p.text2),
          const SizedBox(width: 8),
          Flexible(
            child: Text.rich(
                TextSpan(children: [
                  if (label.isNotEmpty) TextSpan(text: '$label '),
                  TextSpan(
                      text: value,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ]),
                style: TextStyle(color: p.text, fontSize: CLType.title),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }

  Widget _infoCard(List<Widget> rows) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: CLSpacing.contentGutter),
      child: CLCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: rows,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final hasInfoCard = (gender != null && gender!.isNotEmpty) ||
        joinedLabel != null ||
        birthdateLabel != null;
    final stats = connectionStats;
    final mutual = stats?.mutualConnectionCount;

    return Column(
      children: [
        // Tall enough to CONTAIN the avatar's overhang.
        //
        // The avatar used to be positioned at bottom:-(size/2), hanging outside
        // the Stack - and Flutter does not hit-test anything drawn outside its
        // parent's bounds, so the whole lower half of the avatar (including the
        // camera badge on its corner) was visible but untappable. clipBehavior
        // .none makes it VISIBLE, not interactive; that distinction is the bug.
        SizedBox(
          height: _coverHeight + _avatarSize / 2 + 4,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ClipRRect(
                  borderRadius:
                      const BorderRadius.vertical(bottom: Radius.circular(20)),
                  child: (coverSrc != null &&
                          coverSrc!.isNotEmpty &&
                          coverSrc != "none")
                      ? CLNetworkImage(
                          src: coverSrc!,
                          width: double.infinity,
                          height: _coverHeight,
                          errorBuilder: (_) => _coverPlaceholder(p),
                        )
                      : _coverPlaceholder(p),
                ),
              ),
              if (onChangeCover != null)
                // The cover's bottom-LEFT corner. Top-right was under your
                // thought, which comes down over the avatar's upper right
                // and grows up over the cover from there; top-left is the
                // screen's floating back button.
                Positioned(
                  left: 12,
                  // 12px above the cover's bottom edge: the Stack runs on
                  // past the cover by the avatar's overhang.
                  bottom: _avatarSize / 2 + 4 + 12,
                  child: _MediaEditButton(
                    onTap: onChangeCover!,
                    tooltip: "Change cover photo",
                  ),
                ),
              Positioned(
                top: _coverHeight - _avatarSize / 2,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration:
                        BoxDecoration(shape: BoxShape.circle, color: p.bg),
                    child: Stack(
                      children: [
                        entityId == null || entityId!.isEmpty
                            ? CLAvatar(
                                id: id,
                                entityId: entityId,
                                name: displayName,
                                src: avatarSrc,
                                size: _avatarSize,
                                online: online)
                            : ProfileMomentAvatar(
                                entityId: entityId!,
                                size: _avatarSize,
                                child: CLAvatar(
                                    id: id,
                                    entityId: entityId,
                                    name: displayName,
                                    src: avatarSrc,
                                    size: _avatarSize,
                                    online: online),
                              ),
                        if (onChangeAvatar != null)
                          // INSIDE the avatar's own box, not hanging off its
                          // corner - same hit-testing rule as above.
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: _MediaEditButton(
                              onTap: onChangeAvatar!,
                              tooltip: "Change profile picture",
                              compact: true,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              // The live thought, above-right of the avatar (design 2h).
              // Drawn after the avatar so it sits on top; inside the Stack's
              // bounds (over the cover) so it stays tappable.
              if (entityId != null && entityId!.isNotEmpty)
                // Anchored by its BOTTOM-LEFT, just right of the avatar's
                // centre line: a short thought used to be centred in a wide
                // slot and drifted away from the picture it belongs to.
                Positioned(
                  left: 0,
                  right: 0,
                  // The tail tip 45% of the way down the avatar, so the bubble
                  // comes down over its upper right and its lower edge sits
                  // just above the middle - like the Messages rail. With the
                  // tip on the top edge it floated clear of the face, which
                  // on this side of the circle is lower than the box's top.
                  // Anchored by the bottom, a longer thought grows up over
                  // the cover, not further down the face.
                  bottom: _avatarSize * 0.55,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Expanded(child: SizedBox.shrink()),
                      Expanded(
                        child: Padding(
                          padding:
                              const EdgeInsets.only(left: _avatarSize * 0.22),
                          child: Align(
                            alignment: Alignment.bottomLeft,
                            child: ProfileThoughtBubble(entityId: entityId!),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        // Just breathing room now - the overhang is inside the SizedBox above
        // rather than hanging past it, so this no longer reserves space for it.
        const SizedBox(height: 14),
        Padding(
          padding:
              const EdgeInsets.symmetric(horizontal: CLSpacing.contentGutter),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  displayName.isEmpty ? username : displayName,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: p.text,
                      fontSize: CLType.screenTitle,
                      fontWeight: FontWeight.w800),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ...clEntityMarkers(context,
                  isVerified: isBadged,
                  badgeSize: 18,
                  gap: 5,
                  isPage: type == "page"),
              if (type == "community")
                Padding(
                    padding: const EdgeInsets.only(left: 5),
                    child:
                        Icon(Icons.groups_outlined, size: 17, color: p.text3)),
              if (isPrivate) ...[
                const SizedBox(width: 5),
                Icon(Icons.lock, size: 16, color: p.text2),
              ],
            ],
          ),
        ),
        if (email != null && email!.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(email!,
              style: TextStyle(color: p.text2, fontSize: CLType.bodySm)),
        ],
        const SizedBox(height: 2),
        if (username.isNotEmpty)
          Text("@$username",
              style: TextStyle(color: p.text2, fontSize: CLType.bodySm)),
        if (actions != null) ...[
          SizedBox(height: type == 'community' ? 10 : 16),
          actions!,
        ],
        if (hasInfoCard) ...[
          const SizedBox(height: 16),
          _infoCard([
            if (gender != null && gender!.isNotEmpty)
              _infoRow(p, _genderIcon(gender!), "", gender!),
            if (joinedLabel != null)
              _infoRow(p, Icons.access_time, "Joined", joinedLabel!),
            if (birthdateLabel != null)
              _infoRow(p, Icons.cake_outlined, "Born in", birthdateLabel!),
          ]),
        ],
        if (stats != null) ...[
          SizedBox(height: hasInfoCard ? CLSpacing.profileSectionGap : 16),
          Semantics(
            container: true,
            label: 'Contact and follower counts',
            child: _infoCard([
              _infoRow(
                p,
                Icons.contacts_outlined,
                'Connected with',
                '${stats.connectionCount} '
                    '${stats.connectionCount == 1 ? 'contact' : 'contacts'}',
              ),
              _infoRow(
                p,
                Icons.person_add_alt,
                'Followed by',
                '${stats.followerCount} '
                    '${stats.followerCount == 1 ? 'profile' : 'profiles'}',
              ),
              if (mutual != null)
                _infoRow(p, Icons.groups_outlined, 'You share',
                    '$mutual ${mutual == 1 ? 'contact' : 'contacts'}'),
            ]),
          ),
        ],
        SizedBox(height: bottomSpacing),
      ],
    );
  }
}

/// The camera affordance on a profile's avatar and cover.
///
/// Its own scrim, because it sits on whatever photo the user chose - a bare
/// icon disappears against a light one.
class _MediaEditButton extends StatelessWidget {
  final VoidCallback onTap;
  final String tooltip;
  final bool compact;

  const _MediaEditButton({
    required this.onTap,
    required this.tooltip,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: p.surface,
        shape: CircleBorder(side: BorderSide(color: p.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.all(compact ? 6 : 8),
            child: Icon(Icons.photo_camera_outlined,
                size: compact ? 16 : 18, color: p.text2),
          ),
        ),
      ),
    );
  }
}
