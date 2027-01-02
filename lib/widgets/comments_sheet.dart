import 'dart:async';

import 'package:flutter/material.dart';

import '../models/danmaku.dart';
import '../theme/app_theme.dart';
import '../models/video_post.dart';
import '../screens/author_screen.dart';
import '../screens/settings_screen.dart';
import '../services/douyin_web_api.dart';
import '../state/app_controller.dart';
import 'common.dart';
import 'douyin_emoji_picker.dart';
import 'image_viewer.dart';
import 'login_sheet.dart';

/// 评论排序方式；接口只返回固定顺序，排序作用于已加载的评论。
enum _CommentSort {
  hot('最热'),
  latest('最新');

  const _CommentSort(this.label);

  final String label;
}

/// 当前回复目标：`root` 是顶层评论，`target` 是实际被回复的评论（楼中楼时不同于 root）。
class _ReplyTarget {
  const _ReplyTarget({required this.root, required this.target});

  final PostComment root;
  final PostComment target;

  bool get isReply => target.id != root.id;
}

Future<void> showCommentsSheet(BuildContext context, VideoPost post) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: .78,
      child: CommentsSheet(post: post),
    ),
  );
}

class CommentsSheet extends StatefulWidget {
  const CommentsSheet({super.key, required this.post});

  final VideoPost post;

  @override
  State<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<CommentsSheet> {
  final _scrollController = ScrollController();
  final _publishController = TextEditingController();
  final _publishFocus = FocusNode();
  bool _sending = false;
  final _likedOverrides = <String, bool>{};
  final _likingComments = <String>{};
  final _expanded = <String>{};
  final _loadingReplies = <String>{};
  final _replies = <String, List<PostComment>>{};
  List<PostComment> _comments = const [];
  _CommentSort _sort = _CommentSort.hot;
  bool _started = false;
  String? _cursor;
  String? _error;
  bool _loading = true;
  bool _loadingMore = false;
  bool _emojiOpen = false;
  bool _hasMore = false;
  _ReplyTarget? _replyTarget;
  VideoAuthor? _self;
  bool _selfResolved = false;
  final _deletingComments = <String>{};

  /// 懒加载当前账号资料，用于判断「这条评论是不是我发的」。
  Future<void> _ensureSelf() async {
    if (_selfResolved) return;
    _selfResolved = true;
    try {
      final controller = AppScope.of(context);
      if (!controller.hasCookie) return;
      _self = await controller.api.fetchSelfProfile();
      if (mounted) setState(() {});
    } catch (_) {
      // 拿不到自身资料时只影响删除入口的显示，不影响浏览。
    }
  }

  bool _isMine(PostComment comment) {
    final self = _self;
    if (self == null) return false;
    // VideoAuthor.id 是 secUid 优先的作者标识，uid 作兜底比对。
    return (self.id.isNotEmpty && comment.author.id == self.id) ||
        (self.uid.isNotEmpty && comment.author.uid == self.uid);
  }

  /// 删除自己发表的评论：确认后调接口，成功才从本地列表移除。
  Future<void> _deleteComment(PostComment comment, {bool isReply = false}) async {
    final api = AppScope.of(context).api;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除评论？'),
        content: const Text('删除后这条评论将从作品中消失，无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('comment_delete_confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || _deletingComments.contains(comment.id)) return;
    setState(() => _deletingComments.add(comment.id));
    try {
      await api.deleteComment(widget.post.id, comment.id);
      if (!mounted) return;
      setState(() {
        _deletingComments.remove(comment.id);
        if (isReply) {
          final parent = comment.parentId;
          final remaining = _replies[parent]
              ?.where((reply) => reply.id != comment.id)
              .toList(growable: false);
          if (remaining != null) _replies[parent] = remaining;
          final updated = <PostComment>[];
          var changed = false;
          for (final item in _comments) {
            if (item.id == parent) {
              changed = true;
              updated.add(
                PostComment(
                  id: item.id,
                  text: item.text,
                  author: item.author,
                  likeCount: item.likeCount,
                  replyCount: item.replyCount > 0
                      ? item.replyCount - 1
                      : 0,
                  createdAt: item.createdAt,
                  parentId: item.parentId,
                  ipLabel: item.ipLabel,
                  textExtra: item.textExtra,
                  imageUrl: item.imageUrl,
                  stickerUrl: item.stickerUrl,
                  stickerStaticUrl: item.stickerStaticUrl,
                  liked: item.liked,
                ),
              );
            } else {
              updated.add(item);
            }
          }
          if (changed) _comments = updated;
        } else {
          _comments = _comments
              .where((item) => item.id != comment.id)
              .toList(growable: false);
        }
      });
      if (mounted) showAppSnackBar(context, '评论已删除');
    } catch (error) {
      if (!mounted) return;
      setState(() => _deletingComments.remove(comment.id));
      final message = error is DouyinApiException
          ? error.message
          : '评论删除失败，请稍后重试';
      showAppSnackBar(context, message);
    }
  }

  /// 按当前排序方式整理已加载的评论；同权重时保持接口返回顺序。
  List<PostComment> get _visibleComments {
    final indexed = <(int, PostComment)>[
      for (var i = 0; i < _comments.length; i++) (i, _comments[i]),
    ];
    switch (_sort) {
      case _CommentSort.hot:
        indexed.sort((a, b) {
          final byLikes = b.$2.likeCount.compareTo(a.$2.likeCount);
          return byLikes != 0 ? byLikes : a.$1.compareTo(b.$1);
        });
      case _CommentSort.latest:
        indexed.sort((a, b) {
          final left = a.$2.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          final right =
              b.$2.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          final byTime = right.compareTo(left);
          return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
        });
    }
    return indexed.map((entry) => entry.$2).toList(growable: false);
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _publishFocus.addListener(_onPublishFocus);
  }

  /// 用户点回输入框时收起表情面板，让键盘重新出现。
  void _onPublishFocus() {
    if (_publishFocus.hasFocus && _emojiOpen) {
      setState(() => _emojiOpen = false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // AppScope 不能在 initState 里查询，否则 debug 下会抛断言。
    if (_started) return;
    _started = true;
    _load(showLoading: false);
    // 表情表、自身资料与评论并行拉取，不阻塞首屏。
    unawaited(_loadEmojis());
    unawaited(_ensureSelf());
  }

  Future<void> _load({bool showLoading = true}) async {
    if (showLoading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      _error = null;
    }
    try {
      final page = await AppScope.of(context).comments(widget.post);
      if (!mounted) return;
      setState(() {
        _comments = page.items;
        _cursor = page.cursor;
        _hasMore = page.hasMore;
        _loading = false;
      });
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '评论加载失败，请检查网络后重试';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await AppScope.of(context)
          .comments(widget.post, cursor: _cursor);
      if (!mounted) return;
      setState(() {
        _comments = [..._comments, ...page.items];
        _cursor = page.cursor;
        _hasMore = page.hasMore;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _loadingMore = false);
        showAppSnackBar(context, '下一页评论加载失败，请稍后重试');
      }
    }
  }

  void _onScroll() {
    if (_scrollController.position.extentAfter < 240) _loadMore();
  }

  Future<void> _toggleReplies(PostComment comment) async {
    if (_expanded.contains(comment.id)) {
      setState(() => _expanded.remove(comment.id));
      return;
    }
    if (_replies.containsKey(comment.id)) {
      setState(() => _expanded.add(comment.id));
      return;
    }
    setState(() => _loadingReplies.add(comment.id));
    try {
      final page = await AppScope.of(context).api
          .fetchCommentReplies(comment, post: widget.post);
      if (!mounted) return;
      setState(() {
        _replies[comment.id] = page.items;
        _expanded.add(comment.id);
        _loadingReplies.remove(comment.id);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingReplies.remove(comment.id));
      showAppSnackBar(context, '回复加载失败，请稍后重试');
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _publishController.dispose();
    _publishFocus
      ..removeListener(_onPublishFocus)
      ..dispose();
    super.dispose();
  }

  Future<void> _publish() async {
    final text = _publishController.text.trim();
    if (text.isEmpty || _sending) return;
    final app = AppScope.of(context);
    final reply = _replyTarget;
    setState(() => _sending = true);
    try {
      final comment = await app.publishComment(
        widget.post,
        text,
        // 回复顶层评论：replyId 为目标评论；回复楼中楼：replyId 仍为主楼，
        // replyToReplyId 指向被回复的那条回复。
        replyId: reply == null
            ? null
            : (reply.isReply ? reply.root.id : reply.target.id),
        replyToReplyId: reply != null && reply.isReply ? reply.target.id : null,
      );
      if (!mounted) return;
      _publishController.clear();
      _publishFocus.unfocus();
      PostComment? pendingReply;
      final rootId = reply?.root.id ?? '';
      setState(() {
        _emojiOpen = false;
        _replyTarget = null;
        _sending = false;
        if (reply == null) {
          if (comment != null) _comments = [comment, ..._comments];
          return;
        }
        _expanded.add(rootId);
        final existing = _replies[rootId];
        if (existing == null) {
          if (comment != null) pendingReply = comment;
          return;
        }
        if (comment != null &&
            !existing.any(
              (item) => item.id.isNotEmpty && item.id == comment.id,
            )) {
          _replies[rootId] = [...existing, comment];
        }
      });
      if (reply != null) {
        if (pendingReply != null) {
          unawaited(_reloadReplies(reply.root, extra: pendingReply));
        } else if (comment == null || _replies[rootId] == null) {
          unawaited(_reloadReplies(reply.root));
        }
      } else if (comment == null) {
        unawaited(_load());
      }
      showAppSnackBar(context, reply == null ? '评论已发布' : '回复已发布');
      if (reply == null && _scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        );
      }
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() => _sending = false);
      showAppSnackBar(context, error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _sending = false);
      showAppSnackBar(context, '评论发布失败，请稍后重试');
    }
  }

  String _displayName(PostComment comment) {
    final name = comment.author.nickname.trim();
    return name.isEmpty ? '用户' : name;
  }

  void _startReply(PostComment root, PostComment target) {
    if (!AppScope.of(context).hasCookie) {
      unawaited(showLoginSheet(context));
      return;
    }
    setState(() {
      _replyTarget = _ReplyTarget(root: root, target: target);
      _emojiOpen = false;
    });
    _publishFocus.requestFocus();
  }

  void _cancelReply() {
    if (_replyTarget == null) return;
    setState(() => _replyTarget = null);
  }

  /// 回复已发出但当前楼的回复列表尚未加载时，从服务端拉取并带上新回复。
  Future<void> _reloadReplies(PostComment root, {PostComment? extra}) async {
    if (!mounted) return;
    setState(() => _loadingReplies.add(root.id));
    try {
      final page = await AppScope.of(context).api
          .fetchCommentReplies(root, post: widget.post);
      if (!mounted) return;
      final items = [...page.items];
      if (extra != null &&
          !items.any((item) => item.id.isNotEmpty && item.id == extra.id)) {
        items.add(extra);
      }
      setState(() {
        _replies[root.id] = items;
        _expanded.add(root.id);
        _loadingReplies.remove(root.id);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        if (extra != null) {
          _replies[root.id] = [...(_replies[root.id] ?? const []), extra];
        }
        _expanded.add(root.id);
        _loadingReplies.remove(root.id);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 10, 0),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                ),
                child: Icon(
                  Icons.forum_rounded,
                  size: 18,
                  color: colors.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '评论 ${formatCount(widget.post.commentCount)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              SegmentedButton<_CommentSort>(
                segments: [
                  for (final option in _CommentSort.values)
                    ButtonSegment<_CommentSort>(
                      value: option,
                      label: Text(option.label),
                    ),
                ],
                selected: {_sort},
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onSelectionChanged: (selection) =>
                    setState(() => _sort = selection.first),
              ),
              IconButton(
                onPressed: () => Navigator.maybePop(context),
                tooltip: '关闭',
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(child: _buildContent(colors)),
        const Divider(height: 1),
        _buildComposer(colors),
      ],
    );
  }

  Widget _buildComposer(ColorScheme colors) {
    final app = AppScope.of(context);
    if (!app.hasCookie) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Row(
            children: [
              Icon(
                Icons.lock_outline_rounded,
                size: 17,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '登录后可以在抖抖内发表评论',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ),
              TextButton(
                onPressed: () => showLoginSheet(context),
                child: const Text('去登录'),
              ),
            ],
          ),
        ),
      );
    }
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          8,
          12,
          8 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_replyTarget != null) _buildReplyBanner(colors),
            if (_emojiOpen)
              DouyinEmojiPanel(
                emojis: _emojis,
                error: _emojiError,
                onSelected: _insertEmoji,
                onRetry: _retryEmojis,
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton(
                  onPressed: _toggleEmojiPanel,
                  tooltip: _emojiOpen ? '键盘' : '表情',
                  icon: Icon(
                    _emojiOpen
                        ? Icons.keyboard_rounded
                        : Icons.emoji_emotions_outlined,
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: _publishController,
                    focusNode: _publishFocus,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _publish(),
                    decoration: InputDecoration(
                      hintText: _replyTarget == null
                          ? '说点什么…'
                          : '回复 @${_displayName(_replyTarget!.target)}',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _sending ? null : _publish,
                  tooltip: '发送评论',
                  icon: _sending
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.onPrimary,
                          ),
                        )
                      : const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReplyBanner(ColorScheme colors) {
    final target = _replyTarget!;
    final style = Theme.of(context).textTheme.labelLarge!;
    return Container(
      key: const ValueKey('comment_reply_banner'),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(12, 2, 2, 2),
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
      ),
      child: Row(
        children: [
          Icon(
            Icons.reply_rounded,
            size: 18,
            color: colors.onSecondaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '回复 @${_displayName(target.target)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style.copyWith(color: colors.onSecondaryContainer),
            ),
          ),
          IconButton(
            key: const ValueKey('comment_reply_cancel'),
            onPressed: _cancelReply,
            tooltip: '取消回复',
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.close_rounded,
              size: 18,
              color: colors.onSecondaryContainer,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(ColorScheme colors) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_outlined,
                size: 40,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('重新加载'),
              ),
              if (_error!.contains('Cookie')) ...[
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    showSettingsScreen(context);
                  },
                  icon: const Icon(Icons.login_rounded),
                  label: const Text('前往设置登录'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    if (_comments.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '还没有评论，来抢占沙发吧',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
        ),
      );
    }
    final comments = _visibleComments;
    return ListView.separated(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      itemCount: comments.length + (_loadingMore ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: 22),
      itemBuilder: (context, index) {
        if (index == comments.length) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(8),
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        final comment = comments[index];
        final loadingReplies = _loadingReplies.contains(comment.id);
        final expanded = _expanded.contains(comment.id);
        final replies = _replies[comment.id] ?? const <PostComment>[];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  onTap: comment.author.isUsable
                      ? () => showAuthorScreen(context, comment.author)
                      : null,
                  customBorder: const CircleBorder(),
                  child: NetworkAvatar(url: comment.author.avatarUrl, size: 38),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      InkWell(
                        onTap: comment.author.isUsable
                            ? () => showAuthorScreen(context, comment.author)
                            : null,
                        child: Text(
                          comment.author.nickname,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ),
                      const SizedBox(height: 5),
                      _buildCommentText(comment),
                      if (comment.imageUrl.isNotEmpty)
                        _buildCommentImage(
                          comment.imageUrl,
                          width: 150,
                          fit: BoxFit.cover,
                        ),
                      if (comment.stickerUrl.isNotEmpty)
                        _buildCommentImage(
                          comment.stickerUrl,
                          width: 100,
                          fit: BoxFit.contain,
                          fallbackUrl: comment.stickerStaticUrl,
                        ),
                      const SizedBox(height: 7),
                      Wrap(
                        spacing: 4,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            [
                              _commentDate(comment.createdAt),
                              if (comment.ipLabel.isNotEmpty) comment.ipLabel,
                            ].join(' · '),
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                          TextButton(
                            key: ValueKey('comment_reply_${comment.id}'),
                            onPressed: () => _startReply(comment, comment),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(44, 36),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                              textStyle: Theme.of(context)
                                  .textTheme
                                  .labelMedium,
                            ),
                            child: const Text('回复'),
                          ),
                          if (_isMine(comment))
                            TextButton(
                              key: ValueKey('comment_delete_${comment.id}'),
                              onPressed: _deletingComments.contains(comment.id)
                                  ? null
                                  : () => unawaited(_deleteComment(comment)),
                              style: TextButton.styleFrom(
                                minimumSize: const Size(44, 36),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.compact,
                                textStyle: Theme.of(context)
                                    .textTheme
                                    .labelMedium,
                              ),
                              child: Text(
                                _deletingComments.contains(comment.id)
                                    ? '删除中…'
                                    : '删除',
                                style: TextStyle(color: colors.error),
                              ),
                            ),
                        ],
                      ),
                      if (comment.replyCount > 0)
                        TextButton.icon(
                          onPressed: loadingReplies
                              ? null
                              : () => _toggleReplies(comment),
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, 30),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: loadingReplies
                              ? const SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Icon(
                                  expanded
                                      ? Icons.keyboard_arrow_up_rounded
                                      : Icons.keyboard_arrow_down_rounded,
                                  size: 17,
                                ),
                          label: Text(
                            expanded ? '收起回复' : '展开 ${comment.replyCount} 条回复',
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _buildLikeButton(comment, reply: false),
              ],
            ),
            if (expanded)
              for (final reply in replies)
                Padding(
                  padding: const EdgeInsets.only(left: 50, top: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NetworkAvatar(url: reply.author.avatarUrl, size: 26),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    reply.author.nickname,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: colors.onSurfaceVariant,
                                        ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                InkWell(
                                  key: ValueKey('comment_reply_${reply.id}'),
                                  borderRadius: BorderRadius.circular(
                                    AppTheme.radiusSmall,
                                  ),
                                  onTap: () => _startReply(comment, reply),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 1,
                                    ),
                                    child: Text(
                                      '回复',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                    ),
                                  ),
                                ),
                                if (_isMine(reply))
                                  InkWell(
                                    key: ValueKey('comment_delete_${reply.id}'),
                                    borderRadius: BorderRadius.circular(
                                      AppTheme.radiusSmall,
                                    ),
                                    onTap:
                                        _deletingComments.contains(reply.id)
                                        ? null
                                        : () => unawaited(
                                            _deleteComment(reply, isReply: true),
                                          ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 1,
                                      ),
                                      child: Text(
                                        _deletingComments.contains(reply.id)
                                            ? '删除中…'
                                            : '删除',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelMedium
                                            ?.copyWith(color: colors.error),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              reply.text,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(height: 1.4),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      _buildLikeButton(reply, reply: true, size: 16),
                    ],
                  ),
                ),
          ],
        );
      },
    );
  }

  bool _commentLiked(PostComment comment) =>
      _likedOverrides[comment.id] ?? comment.liked;

  int _commentLikeCount(PostComment comment) {
    if (_commentLiked(comment) == comment.liked) return comment.likeCount;
    final value = comment.likeCount + (_commentLiked(comment) ? 1 : -1);
    return value < 0 ? 0 : value;
  }

  /// 评论 / 回复点赞写接口；成功后才翻转本地状态，失败保留原状并提示原因。
  Future<void> _toggleCommentLike(
    PostComment comment, {
    required bool reply,
  }) async {
    final app = AppScope.of(context);
    if (!app.hasCookie) {
      unawaited(showLoginSheet(context));
      return;
    }
    if (_likingComments.contains(comment.id)) return;
    final next = !_commentLiked(comment);
    setState(() => _likingComments.add(comment.id));
    try {
      await app.api.likeComment(widget.post.id, comment.id, next, reply: reply);
      if (!mounted) return;
      setState(() => _likedOverrides[comment.id] = next);
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        error.message.isEmpty ? '评论点赞失败，请稍后重试' : error.message,
      );
    } catch (_) {
      if (!mounted) return;
      showAppSnackBar(context, '评论点赞失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _likingComments.remove(comment.id));
    }
  }

  Widget _buildLikeButton(
    PostComment comment, {
    required bool reply,
    double size = 19,
  }) {
    final colors = Theme.of(context).colorScheme;
    final liked = _commentLiked(comment);
    final busy = _likingComments.contains(comment.id);
    return InkWell(
      key: ValueKey('comment_like_${comment.id}'),
      onTap: busy
          ? null
          : () => unawaited(_toggleCommentLike(comment, reply: reply)),
      borderRadius: BorderRadius.circular(AppTheme.radiusPill),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              liked ? Icons.favorite : Icons.favorite_border,
              size: size,
              color: liked ? colors.primary : colors.onSurfaceVariant,
            ),
            const SizedBox(height: 3),
            Text(
              formatCount(_commentLikeCount(comment)),
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  /// 抖音官方表情表；[DouyinEmoji.name] 即 `[表情名]` 文本。
  List<DouyinEmoji> _emojis = const [];
  Map<String, String> _emojiUrls = const {};
  String? _emojiError;
  bool _emojiLoading = false;

  /// 拉取表情表，同时作为评论 `textExtra` 缺失时的兜底渲染来源。
  Future<void> _loadEmojis({bool force = false}) async {
    if (_emojiLoading) return;
    if (_emojis.isNotEmpty && !force) return;
    _emojiLoading = true;
    try {
      final emojis = await AppScope.of(context).api.fetchEmojis(force: force);
      if (!mounted) return;
      setState(() {
        _emojis = emojis;
        _emojiUrls = {for (final e in emojis) e.name: e.url};
        _emojiError = emojis.isEmpty ? '暂时无法加载官方表情' : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _emojiError = '官方表情加载失败');
    } finally {
      _emojiLoading = false;
    }
  }

  void _toggleEmojiPanel() {
    final opening = !_emojiOpen;
    setState(() => _emojiOpen = opening);
    if (opening) {
      _publishFocus.unfocus();
      if (_emojis.isEmpty) unawaited(_loadEmojis(force: true));
    } else {
      _publishFocus.requestFocus();
    }
  }

  void _retryEmojis() {
    setState(() => _emojiError = null);
    unawaited(_loadEmojis(force: true));
  }

  /// 在光标处插入官方表情文本，未聚焦时追加到末尾。
  void _insertEmoji(DouyinEmoji emoji) {
    final value = _publishController.value;
    final text = value.text;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    _publishController.value = TextEditingValue(
      text: text.replaceRange(start, end, emoji.name),
      selection: TextSelection.collapsed(offset: start + emoji.name.length),
    );
  }

  /// 评论图片/表情包；点击进入全屏预览，可双指缩放。
  Widget _buildCommentImage(
    String url, {
    required double width,
    required BoxFit fit,
    String fallbackUrl = '',
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: GestureDetector(
        onTap: () => showImageViewer(context, [url]),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          child: Image.network(
            url,
            width: width,
            fit: fit,
            errorBuilder: (_, _, _) {
              if (fallbackUrl.isEmpty || fallbackUrl == url) {
                return const SizedBox.shrink();
              }
              return Image.network(
                fallbackUrl,
                width: width,
                fit: fit,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildCommentText(PostComment comment) {
    final style =
        Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.45) ??
        const TextStyle(fontSize: 16, height: 1.45);
    final text = comment.text;
    final extras =
        comment.textExtra
            .where(
              (extra) =>
                  extra.isEmoji &&
                  extra.start >= 0 &&
                  extra.end <= text.length &&
                  extra.end > extra.start,
            )
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));
    if (extras.isEmpty) {
      // 没有 textExtra 时，尝试按 `[表情名]` 从表情表兜底匹配。
      final fallback = _buildTextWithEmojiTable(text, style);
      return fallback ?? Text(text, style: style);
    }
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final extra in extras) {
      if (extra.start < cursor) continue;
      if (extra.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, extra.start)));
      }
      final fallback = extra.emojiText.isNotEmpty
          ? extra.emojiText
          : text.substring(extra.start, extra.end);
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1, vertical: 2),
            child: Image.network(
              extra.emojiUrl,
              width: 22,
              height: 22,
              errorBuilder: (_, _, _) => Text(fallback, style: style),
            ),
          ),
        ),
      );
      cursor = extra.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return Text.rich(TextSpan(style: style, children: spans));
  }

  /// 用表情表把文本中的 `[表情名]` 替换为图片；没有命中时返回 null。
  Widget? _buildTextWithEmojiTable(String text, TextStyle style) {
    if (_emojiUrls.isEmpty) return null;
    final pattern = RegExp(r'\[[^\[\]]{1,12}\]');
    final matches = pattern.allMatches(text).toList();
    if (matches.isEmpty) return null;
    final spans = <InlineSpan>[];
    var cursor = 0;
    var hit = false;
    for (final match in matches) {
      final name = match.group(0)!;
      final url = _emojiUrls[name];
      if (url == null) continue;
      hit = true;
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1, vertical: 2),
            child: Image.network(
              url,
              width: 22,
              height: 22,
              errorBuilder: (_, _, _) => Text(name, style: style),
            ),
          ),
        ),
      );
      cursor = match.end;
    }
    if (!hit) return null;
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return Text.rich(TextSpan(style: style, children: spans));
  }

  String _commentDate(DateTime? date) {
    if (date == null) return '刚刚';
    final local = date.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }
}
