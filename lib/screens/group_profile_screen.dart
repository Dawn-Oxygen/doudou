import 'dart:async';

import 'package:flutter/material.dart';

import '../models/im_models.dart';
import '../models/video_post.dart';
import '../services/douyin_im_api.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/ui_kit.dart';
import 'author_screen.dart';

Future<void> showGroupProfileScreen(
  BuildContext context,
  ImConversation conversation,
) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => GroupProfileScreen(conversation: conversation),
    ),
  );
}

/// 群聊资料页：群头像、群名、群公告/简介、群主与成员列表。
///
/// 数据来自会话详情的 core_info 与首页参与者；成员昵称/头像按 sec_uid
/// 逐个补拉用户资料，失败时退回「抖音用户」与占位头像。
class GroupProfileScreen extends StatefulWidget {
  const GroupProfileScreen({super.key, required this.conversation});

  final ImConversation conversation;

  @override
  State<GroupProfileScreen> createState() => _GroupProfileScreenState();
}

class _GroupProfileScreenState extends State<GroupProfileScreen> {
  late ImConversation _conversation = widget.conversation;
  final Map<String, VideoAuthor> _profiles = {};
  final Set<String> _failedProfiles = {};
  bool _refreshing = false;
  bool _loadingProfiles = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    var conversation = _conversation;
    try {
      final fresh = await AppScope.of(context).im.refresh(conversation);
      conversation = fresh.copyWith(
        lastMessage: widget.conversation.lastMessage,
        remark: widget.conversation.remark,
      );
    } on DouyinImException {
      // 刷新失败时继续展示缓存里的群资料。
    } catch (_) {
      // 同上，网络异常不阻塞页面。
    }
    if (!mounted) return;
    setState(() {
      _conversation = conversation;
      _refreshing = false;
    });
    await _loadProfiles();
  }

  Future<void> _loadProfiles() async {
    if (_loadingProfiles) return;
    final pending = _conversation.participants
        .where(
          (member) =>
              member.secUid.isNotEmpty &&
              !_profiles.containsKey(member.secUid) &&
              !_failedProfiles.contains(member.secUid),
        )
        .map((member) => member.secUid)
        .toSet()
        .toList();
    if (pending.isEmpty) return;
    setState(() => _loadingProfiles = true);
    final api = AppScope.of(context).api;
    final results = await Future.wait(
      pending.map((secUid) async {
        try {
          return MapEntry(secUid, await api.fetchUserProfile(secUid));
        } catch (_) {
          return MapEntry<String, VideoAuthor?>(secUid, null);
        }
      }),
    );
    if (!mounted) return;
    setState(() {
      for (final entry in results) {
        final profile = entry.value;
        if (profile == null) {
          _failedProfiles.add(entry.key);
        } else {
          _profiles[entry.key] = profile;
        }
      }
      _loadingProfiles = false;
    });
  }

  String _memberName(ImParticipant member) {
    final profile = _profiles[member.secUid];
    if (profile != null && profile.nickname.isNotEmpty) return profile.nickname;
    if (member.uid == _conversation.ownerUid &&
        _conversation.secOwner.isNotEmpty) {
      final owner = _profiles[_conversation.secOwner];
      if (owner != null && owner.nickname.isNotEmpty) return owner.nickname;
    }
    return '抖音用户';
  }

  bool _isOwner(ImParticipant member) {
    if (_conversation.ownerUid > BigInt.zero) {
      return member.uid == _conversation.ownerUid;
    }
    return _conversation.secOwner.isNotEmpty &&
        member.secUid == _conversation.secOwner;
  }

  void _openMember(ImParticipant member) {
    final profile = _profiles[member.secUid];
    if (member.secUid.isEmpty) return;
    final author =
        profile ??
        VideoAuthor(
          id: member.secUid,
          uid: '${member.uid}',
          nickname: _memberName(member),
          avatarUrl: '',
          webUrl: 'https://www.douyin.com/user/${member.secUid}',
        );
    unawaited(showAuthorScreen(context, author));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final conversation = _conversation;
    final members = conversation.participants;
    final total = conversation.memberCount;
    final avatar = conversation.displayAvatar;
    final name = conversation.name.isNotEmpty ? conversation.name : '群聊';
    return Scaffold(
      appBar: AppBar(title: const Text('群聊资料')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            HeroCard(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
              child: Column(
                children: [
                  NetworkAvatar(url: avatar, size: 72),
                  const SizedBox(height: 14),
                  Text(
                    name,
                    key: const ValueKey('group_profile_name'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    total > 0 ? '$total 位成员' : '群聊',
                    key: const ValueKey('group_profile_count'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (_refreshing) ...[
                    const SizedBox(height: 10),
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ],
                ],
              ),
            ),
            if (conversation.notice.isNotEmpty) ...[
              const SizedBox(height: 16),
              SectionHeader(title: '群公告', icon: Icons.campaign_outlined),
              const SizedBox(height: 8),
              SurfaceCard(
                child: Text(
                  conversation.notice,
                  key: const ValueKey('group_profile_notice'),
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                ),
              ),
            ],
            if (conversation.desc.isNotEmpty &&
                conversation.desc != conversation.notice) ...[
              const SizedBox(height: 16),
              SectionHeader(title: '群简介', icon: Icons.info_outline_rounded),
              const SizedBox(height: 8),
              SurfaceCard(
                child: Text(
                  conversation.desc,
                  key: const ValueKey('group_profile_desc'),
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                ),
              ),
            ],
            const SizedBox(height: 20),
            SectionHeader(
              title: '群成员',
              subtitle: total > 0 ? '共 $total 人' : null,
              icon: Icons.groups_rounded,
            ),
            const SizedBox(height: 8),
            if (members.isEmpty)
              SurfaceCard(
                child: Text(
                  '抖音没有返回群成员列表',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              )
            else
              SurfaceCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (var i = 0; i < members.length; i++) ...[
                      if (i > 0)
                        const Divider(height: 1, indent: 68, endIndent: 12),
                      _MemberTile(
                        member: members[i],
                        name: _memberName(members[i]),
                        avatarUrl:
                            _profiles[members[i].secUid]?.avatarUrl ?? '',
                        isOwner: _isOwner(members[i]),
                        loading:
                            members[i].secUid.isNotEmpty &&
                            !_profiles.containsKey(members[i].secUid) &&
                            !_failedProfiles.contains(members[i].secUid),
                        onTap: members[i].secUid.isEmpty
                            ? null
                            : () => _openMember(members[i]),
                      ),
                    ],
                  ],
                ),
              ),
            if (members.isNotEmpty && total > members.length) ...[
              const SizedBox(height: 8),
              Text(
                '仅显示最近活跃的 ${members.length} 位成员（共 $total 人）',
                key: const ValueKey('group_profile_more_hint'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MemberTile extends StatelessWidget {
  const _MemberTile({
    required this.member,
    required this.name,
    required this.avatarUrl,
    required this.isOwner,
    required this.loading,
    this.onTap,
  });

  final ImParticipant member;
  final String name;
  final String avatarUrl;
  final bool isOwner;
  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return InkWell(
      key: ValueKey('group_member_${member.uid}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            NetworkAvatar(url: avatarUrl, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyLarge,
              ),
            ),
            if (isOwner)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: colors.secondaryContainer,
                  borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                ),
                child: Text(
                  '群主',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSecondaryContainer,
                  ),
                ),
              )
            else if (loading)
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.onSurfaceVariant,
                ),
              ),
            if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: colors.onSurfaceVariant,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
