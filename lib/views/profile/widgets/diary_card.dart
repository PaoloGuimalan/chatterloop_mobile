// The diary summary shown on the signed-in account's own profile.

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/diary_api.dart';
import 'package:chatterloop_app/core/utils/date_words.dart';
import 'package:chatterloop_app/models/diary_models/diary_models.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class ProfileDiaryCard extends StatefulWidget {
  const ProfileDiaryCard({super.key});

  @override
  State<ProfileDiaryCard> createState() => _ProfileDiaryCardState();
}

class _ProfileDiaryCardState extends State<ProfileDiaryCard> {
  DiaryTotal? _total;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final result = await DiaryApi().getDiaryTotal();
    if (!mounted) return;
    setState(() {
      _total = result;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = cl(context);

    if (!_isLoading && _total == null) return const SizedBox.shrink();

    final total = _total;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CLSpacing.contentGutter,
        0,
        CLSpacing.contentGutter,
        CLSpacing.profileSectionGap,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(CLRadii.md),
        onTap: () => context.push('/diary'),
        child: CLCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: p.brandSoft,
                      borderRadius: BorderRadius.circular(CLRadii.sm),
                    ),
                    child: Icon(Icons.menu_book_outlined,
                        size: 17, color: p.brand),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text("Diary",
                        style: TextStyle(
                            color: p.text,
                            fontSize: CLType.title,
                            fontWeight: FontWeight.w800)),
                  ),
                  Icon(Icons.chevron_right, size: 20, color: p.text3),
                ],
              ),
              const SizedBox(height: 12),
              if (_isLoading)
                const CLSkeleton(width: 150, height: 13)
              else ...[
                Row(
                  children: [
                    Icon(Icons.article_outlined, size: 14, color: p.text3),
                    const SizedBox(width: 6),
                    Text(
                      "${total!.totalEntries} "
                      "${total.totalEntries == 1 ? 'entry' : 'entries'}",
                      style: TextStyle(
                          color: p.text,
                          fontSize: CLType.bodySm,
                          fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                if (total.latestEntry != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(Icons.schedule, size: 14, color: p.text3),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          "Last written ${timeSince(total.latestEntry!)}",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              TextStyle(color: p.text2, fontSize: CLType.label),
                        ),
                      ),
                    ],
                  ),
                ],
                if (total.topTags.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text("Writes most about",
                      style:
                          TextStyle(color: p.text3, fontSize: CLType.caption)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: total.topTags
                        .map((t) => CLChip(label: t.name))
                        .toList(),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}
