import 'package:flutter/material.dart';

import 'dart:async';

import '../models/im_models.dart';
import '../models/video_post.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/comments_sheet.dart';
import '../widgets/common.dart';
import '../widgets/login_sheet.dart';
import '../widgets/ui_kit.dart';
import 'author_screen.dart';
import 'im_chat_screen.dart';
import 'video_feed_screen.dart';

class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final TabController _tabs = TabController(length: 2, vsync: this)
    ..addListener(_onTabChanged);
  AppController? _controller;
  bool _lastHasCookie = false;
  bool _loadedOnce = false;
  int _lastNavigationIndex = -1;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppScope.of(context);
    if (identical(controller, _controller)) return;
    _controller?.removeListener(_onControllerChanged);
    _controller = controller;
    _lastHasCookie = controller.hasCookie;
    _lastNavigationIndex = controller.navigationIndex;
    controller.addListener(_onControllerChanged);
    if (!_loadedOnce && controller.navigationIndex == 1) {
      _loadedOnce = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadCurrent());
    }
    _syncRefreshTimer();
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller?.removeListener(_onControllerChanged);
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_controller?.navigationIndex == 1) _loadCurrent(force: true);
      _syncRefreshTimer();
    } else {
      _refreshTimer?.cancel();
      _refreshTimer = null;
    }
  }

  /// 停留在私信列表时定时刷新，避免长时间显示旧会话。
  void _syncRefreshTimer() {
    final controller = _controller;
    final active =
        controller != null &&
        controller.hasCookie &&
        controller.navigationIndex == 1 &&
        _tabs.index == 0;
    if (!active) {
      _refreshTimer?.cancel();
      _refreshTimer = null;
      return;
    }
    _refreshTimer ??= Timer.periodic(const Duration(seconds: 60), (_) {
      _loadCurrent(force: true);
    });
  }

  void _onControllerChanged() {
    final controller = _controller;
    if (controller == null) return;
    if (controller.hasCookie != _lastHasCookie) {
      _lastHasCookie = controller.hasCookie;
      if (controller.hasCookie) _loadCurrent(force: true);
    }
    final navigationIndex = controller.navigationIndex;
    if (navigationIndex != _lastNavigationIndex) {
      final previous = _lastNavigationIndex;
      _lastNavigationIndex = navigationIndex;
      if (navigationIndex == 1 && previous != 1) {
        _loadedOnce = true;
        _loadCurrent(force: true);
      }
    }
    _syncRefreshTimer();
  }

  void _onTabChanged() {
    if (_tabs.indexIsChanging) return;
    _syncRefreshTimer();
    _loadCurrent(force: true);
  }

  Future<void> _loadCurrent({bool force = false}) async {
    if (!mounted) return;
    final controller = AppScope.of(context);
    if (!controller.hasCookie) return;
    if (_tabs.index == 0) {
      unawaited(controller.loadNoticeUnread());
      await controller.loadConversations(force: force);
    } else {
      // 先读未读数，有未读时同一请求带上 is_mark_read=1 标为已读。
      await controller.loadNoticeUnread();
      if (!mounted) return;
      await controller.loadNotices(
        force: force,
        markRead: controller.unreadNotices > 0,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Text('消息'),
            if (controller.unreadTotal > 0) ...[
              const SizedBox(width: AppTheme.spaceSm),
              CountBadge(count: controller.unreadTotal),
            ],
          ],
        ),
        actions: [
          IconButton(
            onPressed: controller.hasCookie
                ? () => _loadCurrent(force: true)
                : () => showLoginSheet(context),
            tooltip: controller.hasCookie ? '刷新消息' : '登录',
            icon: Icon(
              controller.hasCookie
                  ? Icons.refresh_rounded
                  : Icons.login_rounded,
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TabBar(
              controller: _tabs,
              tabs: [
                const Tab(text: '私信'),
                Tab(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('通知'),
                      if (controller.unreadNotices > 0) ...[
                        const SizedBox(width: AppTheme.spaceSm),
                        CountBadge(count: controller.unreadNotices),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      body: controller.hasCookie
          ? TabBarView(
              controller: _tabs,
              children: [
                _ConversationList(controller: controller),
                _NoticeList(controller: controller),
              ],
            )
          : EmptyState(
              icon: Icons.forum_outlined,
              title: '登录后查看私信与通知',
              message: '抖抖只在本机保存登录 Cookie，用于读取会话、回复消息与同步通知。',
              actions: [
                FilledButton.icon(
                  onPressed: () => showLoginSheet(context),
                  icon: const Icon(Icons.qr_code_2_rounded),
                  label: const Text('扫码登录'),
                ),
                OutlinedButton.icon(
                  onPressed: () => showLoginSheet(context),
                  icon: const Icon(Icons.cookie_outlined),
                  label: const Text('粘贴 Cookie'),
                ),
              ],
            ),
      bottomNavigationBar: controller.hasCookie
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  '第三方只读客户端 · 登录凭证仅保存在本机',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
    );
  }
}

class _ConversationList extends StatelessWidget {
  const _ConversationList({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final hasFolded = controller.foldedConversations.isNotEmpty;
    final isEmpty = controller.conversations.isEmpty && !hasFolded;
    if (controller.loadingConversations && isEmpty) {
      return const LoadingState(label: '正在读取私信会话…');
    }
    if (controller.conversationsError != null && isEmpty) {
      return ErrorState(
        message: controller.conversationsError!,
        onRetry: () => controller.loadConversations(force: true),
        actions: [
          TextButton.icon(
            onPressed: () => showLoginSheet(context),
            icon: const Icon(Icons.login_rounded),
            label: const Text('重新登录'),
          ),
        ],
      );
    }
    if (isEmpty) {
      return const EmptyState(
        icon: Icons.mark_chat_unread_outlined,
        title: '还没有私信会话',
        message: '在抖音 App 里和好友聊过天后，会话会出现在这里。',
      );
    }
    final itemCount = controller.conversations.length + (hasFolded ? 1 : 0);
    return RefreshIndicator(
      onRefresh: () => controller.loadConversations(force: true),
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        itemCount: itemCount,
        separatorBuilder: (_, _) => const SizedBox(height: 4),
        itemBuilder: (context, index) {
          if (hasFolded && index == 0) {
            return _FoldedChatsEntry(controller: controller);
          }
          final conversation =
              controller.conversations[index - (hasFolded ? 1 : 0)];
          return _ConversationTile(
            conversation: conversation,
            controller: controller,
          );
        },
      ),
    );
  }
}

/// 折叠群聊入口：与主会话列表分开显示。
class _FoldedChatsEntry extends StatelessWidget {
  const _FoldedChatsEntry({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final unread = controller.foldedUnread;
    return Material(
      color: AppTheme.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const FoldedChatsScreen()),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  color: colors.secondaryContainer,
                  borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
                ),
                child: Icon(
                  Icons.folder_special_rounded,
                  color: colors.onSecondaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '折叠的群聊',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${controller.foldedConversations.length} 个会话',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (unread > 0) ...[
                CountBadge(count: unread),
                const SizedBox(width: 6),
              ],
              Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// 折叠群聊列表。
class FoldedChatsScreen extends StatelessWidget {
  const FoldedChatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final conversations = controller.foldedConversations;
    return Scaffold(
      appBar: AppBar(title: const Text('折叠的群聊')),
      body: conversations.isEmpty
          ? const EmptyState(
              icon: Icons.folder_open_rounded,
              title: '没有折叠的群聊',
              message: '在抖音里折叠的群聊会显示在这里。',
            )
          : RefreshIndicator(
              onRefresh: () => controller.loadConversations(force: true),
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                itemCount: conversations.length,
                separatorBuilder: (_, _) => const SizedBox(height: 4),
                itemBuilder: (context, index) => _ConversationTile(
                  conversation: conversations[index],
                  controller: controller,
                ),
              ),
            ),
    );
  }
}

class _ConversationTile extends StatefulWidget {
  const _ConversationTile({
    required this.conversation,
    required this.controller,
  });

  final ImConversation conversation;
  final AppController controller;

  @override
  State<_ConversationTile> createState() => _ConversationTileState();
}

class _ConversationTileState extends State<_ConversationTile> {
  VideoAuthor? _peer;
  bool _loading = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ensurePeer();
  }

  Future<void> _ensurePeer() async {
    final conversation = widget.conversation;
    if (_loading || conversation.isGroup || conversation.peerSecUid.isEmpty) {
      return;
    }
    final controller = widget.controller;
    final cached = controller.cachedPeerProfile(conversation.peerSecUid);
    if (cached != null) {
      _peer = cached;
      return;
    }
    _loading = true;
    try {
      final peer = await controller.fetchPeerProfile(conversation.peerSecUid);
      if (!mounted) return;
      setState(() => _peer = peer);
    } catch (_) {
      // 资料只用于展示，失败时保留默认头像与“私信”。
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final conversation = widget.conversation;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final name = conversation.remark.isNotEmpty
        ? conversation.remark
        : conversation.name.isNotEmpty
        ? conversation.name
        : (_peer?.nickname.isNotEmpty == true
              ? _peer!.nickname
              : conversation.displayName);
    final avatar = _peer?.avatarUrl.isNotEmpty == true
        ? _peer!.avatarUrl
        : conversation.displayAvatar;
    final last = conversation.lastMessage;
    return Material(
      color: AppTheme.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        onTap: () async {
          await showImChatScreen(context, conversation);
          await widget.controller.loadConversations(force: true);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: conversation.unread > 0
                            ? colors.primary
                            : AppTheme.transparent,
                        width: 2,
                      ),
                    ),
                    child: NetworkAvatar(url: avatar, size: 50),
                  ),
                  if (conversation.unread > 0)
                    Positioned(
                      right: -2,
                      top: -2,
                      child: CountBadge(count: conversation.unread),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (conversation.pinned)
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Icon(
                              Icons.push_pin_rounded,
                              size: 14,
                              color: colors.primary,
                            ),
                          ),
                        if (conversation.isGroup)
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Icon(
                              Icons.groups_rounded,
                              size: 15,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: conversation.unread > 0
                                  ? FontWeight.w500
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (last != null)
                          Text(
                            formatRelativeTime(last.createdAt),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        if (conversation.muted)
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Icon(
                              Icons.notifications_off_rounded,
                              size: 13,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        Expanded(
                          child: Text(
                            conversation.preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: conversation.unread > 0
                                  ? colors.onSurface
                                  : colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoticeList extends StatefulWidget {
  const _NoticeList({required this.controller});

  final AppController controller;

  @override
  State<_NoticeList> createState() => _NoticeListState();
}

class _NoticeListState extends State<_NoticeList> {
  final _scrollController = ScrollController();

  AppController get controller => widget.controller;

  static const _groups = <(int, String)>[
    (700, '全部'),
    (2, '评论'),
    (3, '点赞'),
    (401, '粉丝'),
    (601, '@我'),
  ];

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.extentAfter < 400 &&
        controller.noticesHasMore &&
        !controller.loadingMoreNotices) {
      unawaited(controller.loadMoreNotices());
    }
  }

  Future<void> _openNotice(BuildContext context, DouyinNotice notice) async {
    final awemeId = notice.awemeId;
    if (awemeId.isNotEmpty) {
      try {
        final post = await controller.api.fetchPost(
          'https://www.douyin.com/video/$awemeId',
        );
        if (!context.mounted) return;
        final navigator = Navigator.of(context);
        unawaited(
          navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => VideoFeedScreen(posts: [post]),
            ),
          ),
        );
        if (notice.opensComments) {
          // 评论 / @我 类通知直接拉起对应作品的评论区。
          await showCommentsSheet(context, post);
        }
        return;
      } catch (_) {
        if (!context.mounted) return;
        showAppSnackBar(context, '对应作品暂时无法打开，已改为查看对方主页');
      }
    }
    final secUid = notice.secUid;
    if (secUid.isEmpty || !context.mounted) return;
    await showAuthorScreen(
      context,
      VideoAuthor(
        id: secUid,
        uid: notice.userId,
        nickname: notice.actorName.isNotEmpty ? notice.actorName : notice.title,
        avatarUrl: notice.avatar,
        webUrl: 'https://www.douyin.com/user/$secUid',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groupBar = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
      child: Row(
        children: [
          for (final (group, label) in _groups) ...[
            ChoiceChip(
              key: ValueKey('notice_group_$group'),
              label: Text(label),
              selected: controller.noticeGroup == group,
              showCheckmark: false,
              onSelected: (_) {
                if (controller.noticeGroup == group) return;
                unawaited(controller.loadNotices(group: group, force: true));
              },
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );

    Widget body;
    if (controller.loadingNotices && controller.notices.isEmpty) {
      body = const LoadingState(label: '正在读取通知…');
    } else if (controller.noticesError != null && controller.notices.isEmpty) {
      body = ErrorState(
        message: controller.noticesError!,
        onRetry: () => controller.loadNotices(force: true),
      );
    } else if (controller.notices.isEmpty) {
      body = const EmptyState(
        icon: Icons.notifications_none_rounded,
        title: '暂时没有新通知',
        message: '点赞、评论和关注提醒会显示在这里。',
      );
    } else {
      body = RefreshIndicator(
        onRefresh: () => controller.loadNotices(force: true),
        child: ListView.separated(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          itemCount:
              controller.notices.length + (controller.noticesHasMore ? 1 : 0),
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            if (index == controller.notices.length) {
              return Center(
                child: controller.loadingMoreNotices
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : TextButton(
                        key: const ValueKey('notice_load_more'),
                        onPressed: () =>
                            unawaited(controller.loadMoreNotices()),
                        child: const Text('加载更多'),
                      ),
              );
            }
            final notice = controller.notices[index];
            final openable =
                notice.awemeId.isNotEmpty || notice.secUid.isNotEmpty;
            final colors = Theme.of(context).colorScheme;
            return SurfaceCard(
              onTap: openable ? () => _openNotice(context, notice) : null,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NetworkAvatar(url: notice.avatar, size: 42),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                notice.title.isEmpty ? '抖音通知' : notice.title,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ),
                            if (notice.createdAt != null)
                              Text(
                                formatRelativeTime(notice.createdAt),
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                          ],
                        ),
                        if (notice.content.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(
                            notice.content,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (openable) ...[
                    const SizedBox(width: 4),
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      );
    }

    return Column(
      children: [
        groupBar,
        Expanded(child: body),
      ],
    );
  }
}
