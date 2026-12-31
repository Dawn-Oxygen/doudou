import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/danmaku.dart';
import '../models/im_models.dart';
import '../models/video_post.dart';
import '../services/douyin_im_api.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/douyin_emoji_picker.dart';
import '../widgets/douyin_emoji_text.dart';
import '../widgets/ui_kit.dart';
import 'author_screen.dart';
import 'video_feed_screen.dart';

Future<List<T>?> _ignoreEmojiError<T>(Future<List<T>> future) =>
    future.then<List<T>?>((value) => value, onError: (_) => null);

Future<void> showImChatScreen(
  BuildContext context,
  ImConversation conversation,
) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ImChatScreen(conversation: conversation),
    ),
  );
}

class ImChatScreen extends StatefulWidget {
  const ImChatScreen({super.key, required this.conversation});

  final ImConversation conversation;

  @override
  State<ImChatScreen> createState() => _ImChatScreenState();
}

class _ImChatScreenState extends State<ImChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  final _messages = <ImMessage>[];
  late ImConversation _conversation = widget.conversation;
  VideoAuthor? _peer;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _sending = false;
  BigInt _next = BigInt.zero;
  String? _error;
  bool _emojiOpen = false;
  List<DouyinEmoji> _emojis = const [];
  List<DouyinDynamicEmoji> _dynamicEmojis = const [];
  Map<String, String> _emojiUrls = const {};
  String? _emojiError;
  bool _emojiLoading = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _focus.addListener(_onFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadPeer();
      _load();
      _loadEmojis();
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    _focus
      ..removeListener(_onFocus)
      ..dispose();
    super.dispose();
  }

  /// 用户点回输入框时收起表情面板，让键盘重新出现。
  void _onFocus() {
    if (_focus.hasFocus && _emojiOpen) {
      setState(() => _emojiOpen = false);
    }
  }

  Future<void> _loadEmojis({bool force = false}) async {
    if (_emojiLoading) return;
    if (_emojis.isNotEmpty && _dynamicEmojis.isNotEmpty && !force) return;
    _emojiLoading = true;
    try {
      final api = AppScope.of(context).api;
      final emojiFuture = _ignoreEmojiError(api.fetchEmojis(force: force));
      final dynamicFuture = _ignoreEmojiError(
        api.fetchDynamicEmojis(force: force),
      );
      final emojis = await emojiFuture;
      final dynamicEmojis = await dynamicFuture;
      if (!mounted) return;
      setState(() {
        if (emojis != null && emojis.isNotEmpty) _emojis = emojis;
        if (dynamicEmojis != null && dynamicEmojis.isNotEmpty) {
          _dynamicEmojis = dynamicEmojis;
        }
        _emojiUrls = {for (final emoji in _emojis) emoji.name: emoji.url};
        final empty = _emojis.isEmpty && _dynamicEmojis.isEmpty;
        if (empty) {
          _emojiError = emojis == null && dynamicEmojis == null
              ? '官方表情加载失败'
              : '暂时无法加载官方表情';
        } else {
          _emojiError = null;
        }
      });
    } finally {
      _emojiLoading = false;
    }
  }

  void _toggleEmoji() {
    final opening = !_emojiOpen;
    setState(() => _emojiOpen = opening);
    if (opening) {
      _focus.unfocus();
      if (_emojis.isEmpty && _dynamicEmojis.isEmpty) {
        unawaited(_loadEmojis(force: true));
      }
    } else {
      _focus.requestFocus();
    }
  }

  void _retryEmojis() {
    setState(() => _emojiError = null);
    unawaited(_loadEmojis(force: true));
  }

  /// 在光标处插入官方表情文本，未聚焦时追加到末尾。
  void _insertEmoji(DouyinEmoji emoji) {
    final value = _input.value;
    final text = value.text;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    _input.value = TextEditingValue(
      text: text.replaceRange(start, end, emoji.name),
      selection: TextSelection.collapsed(offset: start + emoji.name.length),
    );
  }

  Future<void> _loadPeer() async {
    final sec = _conversation.peerSecUid;
    if (sec.isEmpty) return;
    try {
      final author = await AppScope.of(context).fetchPeerProfile(sec);
      if (!mounted) return;
      setState(() {
        _peer = author;
        _conversation = _conversation.copyWith(
          name: author.nickname,
          avatar: author.avatarUrl,
        );
      });
    } catch (_) {
      // 头像昵称只是辅助信息，失败时保留会话原值。
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final controller = AppScope.of(context);
    try {
      // 部分会话（尤其群聊）从初始化接口拿不到 short_id，先补一次会话详情，
      // 否则消息接口可能返回历史的旧分页。
      if (_conversation.shortId <= BigInt.zero) {
        try {
          final fresh = await controller.im.refresh(_conversation);
          // 会话详情接口不带备注与最后一条消息，替换时保留列表里的信息。
          _conversation = fresh.copyWith(
            lastMessage: _conversation.lastMessage,
            remark: _conversation.remark,
            peerSecUid: _conversation.peerSecUid,
          );
        } catch (_) {
          // 读取历史只依赖 short_id，刷新失败时继续用当前会话尝试。
        }
      }
      final page = await controller.im.loadMessages(_conversation);
      var messages = mergeMessagesNewestFirst(page.messages);
      // 会话列表里的最后一条消息是已知的最新位置；如果首屏没有覆盖到它，
      // 以它为锚点再补拉一次最新一页，避免聊天页停在几天前。
      final anchor = _conversation.lastMessage;
      if (anchor != null &&
          anchor.index > BigInt.zero &&
          (messages.isEmpty || messages.first.index < anchor.index)) {
        try {
          final latest = await controller.im.loadMessages(
            _conversation,
            before: anchor.index + BigInt.one,
          );
          messages = mergeMessagesNewestFirst([
            ...messages,
            ...latest.messages,
          ]);
        } catch (_) {
          // 补拉失败时保留已加载的历史消息。
        }
      }
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(messages);
        _hasMore = page.hasMore;
        _next = page.next > BigInt.zero ? page.next : _oldestIndex(messages);
        _loading = false;
      });
      unawaited(controller.markConversationRead(_conversation));
    } on DouyinImException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '聊天记录加载失败，请稍后重试';
        _loading = false;
      });
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 180) _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _next <= BigInt.zero) return;
    setState(() => _loadingMore = true);
    try {
      final page = await AppScope.of(context).im
          .loadMessages(_conversation, before: _next, limit: 30);
      if (!mounted) return;
      final merged = mergeMessagesNewestFirst([..._messages, ...page.messages]);
      final added = merged.length - _messages.length;
      setState(() {
        _messages
          ..clear()
          ..addAll(merged);
        _hasMore = page.hasMore && added > 0;
        _next = page.next > BigInt.zero ? page.next : _oldestIndex(merged);
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// 当前已加载消息里最旧的会话内序号，用于服务端未返回游标时继续翻页。
  BigInt _oldestIndex(Iterable<ImMessage> messages) {
    var oldest = BigInt.zero;
    for (final message in messages) {
      if (message.index <= BigInt.zero) continue;
      if (oldest == BigInt.zero || message.index < oldest) {
        oldest = message.index;
      }
    }
    return oldest;
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() {
      _input.clear();
      _emojiOpen = false;
    });
    await _sendMessage(
      type: 7,
      content: {
        'aweType': 700,
        'type': 0,
        'richTextInfos': <Object>[],
        'text': text,
      },
      send: (controller) => controller.im.sendText(text, _conversation),
    );
  }

  /// 动态表情（续火花等）不是文字，点按后直接以表情消息发送。
  Future<void> _sendDynamicEmoji(DouyinDynamicEmoji emoji) async {
    if (_sending) return;
    await _sendMessage(
      type: 5,
      content: emoji.toMessageContent(),
      send: (controller) =>
          controller.im.sendDynamicEmoji(emoji, _conversation),
    );
  }

  Future<void> _sendMessage({
    required int type,
    required Map<String, Object?> content,
    required Future<BigInt> Function(AppController controller) send,
  }) async {
    final controller = AppScope.of(context);
    final clientId = 'local_${DateTime.now().microsecondsSinceEpoch}';
    final optimistic = ImMessage(
      serverId: BigInt.zero,
      type: type,
      sender: controller.im.myUid,
      createdMs: DateTime.now().millisecondsSinceEpoch,
      content: jsonEncode(content),
      clientId: clientId,
    );
    setState(() {
      _sending = true;
      _messages.insert(0, optimistic);
      _emojiOpen = false;
    });
    _scrollToLatest();
    try {
      try {
        final fresh = await controller.im.refresh(_conversation);
        _conversation = fresh.copyWith(
          lastMessage: _conversation.lastMessage,
          remark: _conversation.remark,
          peerSecUid: _conversation.peerSecUid,
        );
      } catch (_) {
        // 刷新票据失败不阻断发送：发送接口会从初始化接口补取票据。
      }
      final serverId = await send(controller);
      if (!mounted) return;
      final index = _messages.indexWhere(
        (message) => message.clientId == clientId,
      );
      if (index >= 0) {
        final sent = _messages[index];
        setState(() {
          _messages[index] = ImMessage(
            serverId: serverId,
            type: sent.type,
            sender: sent.sender,
            createdMs: sent.createdMs,
            content: sent.content,
            clientId: sent.clientId,
          );
        });
      }
    } on DouyinImException catch (error) {
      if (!mounted) return;
      setState(() {
        _messages.removeWhere((message) => message.clientId == clientId);
      });
      showAppSnackBar(context, error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _messages.removeWhere((message) => message.clientId == clientId);
      });
      showAppSnackBar(context, '私信发送失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _scrollToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        0,
        duration: AppTheme.normal,
        curve: Curves.easeOutCubic,
      );
    });
  }

  String get _title {
    if (_conversation.remark.isNotEmpty) return _conversation.remark;
    if (_peer != null && _peer!.nickname.isNotEmpty) return _peer!.nickname;
    if (_conversation.name.isNotEmpty) return _conversation.name;
    if (_conversation.isGroup) return '群聊';
    return '私信';
  }

  String get _avatar {
    if (_peer != null && _peer!.avatarUrl.isNotEmpty) return _peer!.avatarUrl;
    return _conversation.avatar;
  }

  /// 单聊里点顶栏头像/昵称进入对方抖音主页；群聊暂不支持。
  void _openPeerProfile() {
    if (_conversation.isGroup) return;
    final secUid = _conversation.peerSecUid;
    if (secUid.isEmpty) return;
    final peer =
        _peer ??
        VideoAuthor(
          id: secUid,
          nickname: _title,
          avatarUrl: _avatar,
          webUrl: 'https://www.douyin.com/user/$secUid',
        );
    if (peer.id.isEmpty) return;
    showAuthorScreen(context, peer);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: _buildChatHeader(colors),
        actions: [
          IconButton(
            onPressed: _loading ? null : _load,
            tooltip: '刷新聊天记录',
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: _buildMessages(colors)),
          const Divider(height: 1),
          _buildComposer(colors),
        ],
      ),
    );
  }

  Widget _buildChatHeader(ColorScheme colors) {
    final canOpenProfile =
        !_conversation.isGroup && _conversation.peerSecUid.isNotEmpty;
    final header = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          NetworkAvatar(url: _avatar, size: 36),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  _conversation.isGroup
                      ? '群聊 · ${_conversation.participants.length} 人'
                      : canOpenProfile
                      ? '抖音私信 · 点按查看主页'
                      : '抖音私信',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (!canOpenProfile) return header;
    return Tooltip(
      message: '查看对方主页',
      child: InkWell(
        onTap: _openPeerProfile,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        child: header,
      ),
    );
  }

  Widget _buildMessages(ColorScheme colors) {
    if (_loading) return const LoadingState(label: '正在读取聊天记录…');
    if (_error != null) {
      return ErrorState(
        message: _error!,
        onRetry: _load,
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.arrow_back_rounded),
            label: const Text('返回消息列表'),
          ),
        ],
      );
    }
    if (_messages.isEmpty) {
      return EmptyState(
        icon: Icons.waving_hand_rounded,
        title: '还没有聊天记录',
        message: '发送第一条消息，和对方打个招呼吧。',
        actions: [
          FilledButton.tonalIcon(
            onPressed: () => _focus.requestFocus(),
            icon: const Icon(Icons.edit_rounded),
            label: const Text('开始聊天'),
          ),
        ],
      );
    }
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
      itemCount: _messages.length + (_loadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= _messages.length) {
          return const Padding(
            padding: EdgeInsets.all(12),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        final message = _messages[index];
        final older = index + 1 < _messages.length
            ? _messages[index + 1]
            : null;
        final showTime =
            older == null ||
            (message.createdMs - older.createdMs).abs() > 5 * 60 * 1000;
        return Column(
          children: [
            if (showTime) _TimeDivider(message: message),
            _MessageBubble(
              message: message,
              mine:
                  message.sender > BigInt.zero &&
                  message.sender == AppScope.of(context).im.myUid,
              peerName: _title,
              peerAvatar: _avatar,
              emojis: _emojiUrls,
              onOpenVideo: (itemId) => _openVideo(context, itemId),
            ),
          ],
        );
      },
    );
  }

  Widget _buildComposer(ColorScheme colors) {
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
            if (_emojiOpen)
              DouyinEmojiPanel(
                emojis: _emojis,
                dynamicEmojis: _dynamicEmojis,
                error: _emojiError,
                onSelected: _insertEmoji,
                onDynamicSelected: _sendDynamicEmoji,
                onRetry: _retryEmojis,
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton(
                  onPressed: _toggleEmoji,
                  tooltip: _emojiOpen ? '键盘' : '表情',
                  icon: Icon(
                    _emojiOpen
                        ? Icons.keyboard_rounded
                        : Icons.emoji_emotions_outlined,
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: _input,
                    focusNode: _focus,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: const InputDecoration(
                      hintText: '发一条私信…',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _sending ? null : _send,
                  tooltip: '发送',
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
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '私信发送依赖抖音设备票据；若提示未授权，请在抖音 App 内完成一次私信后再试。',
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: colors.onSurfaceVariant, height: 1.4),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openVideo(BuildContext context, String itemId) async {
    if (itemId.isEmpty) return;
    final url = 'https://www.douyin.com/video/$itemId';
    try {
      final post = await AppScope.of(context).api.fetchPost(url);
      if (!context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => VideoFeedScreen(posts: [post])),
      );
    } catch (_) {
      final uri = Uri.tryParse(url);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    }
  }
}

class _TimeDivider extends StatelessWidget {
  const _TimeDivider({required this.message});

  final ImMessage message;

  @override
  Widget build(BuildContext context) {
    final date = message.createdAt;
    final now = DateTime.now();
    final sameDay =
        date.year == now.year && date.month == now.month && date.day == now.day;
    final label = sameDay
        ? '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}'
        : '${date.month}/${date.day} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.mine,
    required this.peerName,
    required this.peerAvatar,
    required this.emojis,
    required this.onOpenVideo,
  });

  final ImMessage message;
  final bool mine;
  final String peerName;
  final String peerAvatar;
  final Map<String, String> emojis;
  final ValueChanged<String> onOpenVideo;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final body = message.body;
    if (body is ImSystemBody) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(AppTheme.radiusPill),
            ),
            child: Text(
              body.text,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: colors.onSurfaceVariant, height: 1.4),
            ),
          ),
        ),
      );
    }
    final bubbleColor = mine
        ? colors.primaryContainer
        : colors.surfaceContainerHigh;
    final textColor = mine ? colors.onPrimaryContainer : colors.onSurface;
    final child = switch (body) {
      ImTextBody(:final text) => DouyinEmojiText(
        text: text,
        emojis: emojis,
        style: Theme.of(context).textTheme.bodyLarge
            ?.copyWith(height: 1.5, color: textColor),
      ),
      ImStickerBody(:final url) =>
        url.isEmpty
            ? Text('[表情]', style: TextStyle(color: textColor))
            : Image.network(
                url,
                width: 110,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) =>
                    Text('[表情]', style: TextStyle(color: textColor)),
              ),
      ImImageBody(:final url) =>
        url.isEmpty
            ? Text('[图片]', style: TextStyle(color: textColor))
            : ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                child: Image.network(
                  url,
                  width: 180,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) =>
                      Text('[图片]', style: TextStyle(color: textColor)),
                ),
              ),
      ImVideoBody(:final cover, :final title, :final itemId) => InkWell(
        onTap: () => onOpenVideo(itemId),
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        child: SizedBox(
          width: 180,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                child: AspectRatio(
                  aspectRatio: 4 / 3,
                  child: cover.isEmpty
                      ? ColoredBox(color: colors.surfaceContainerHighest)
                      : Image.network(
                          cover,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                ),
              ),
              if (title.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: textColor),
                ),
              ],
            ],
          ),
        ),
      ),
      ImUnsupportedBody() => Text(
        '[暂不支持的消息]',
        style: TextStyle(color: textColor),
      ),
      _ => Text('[消息]', style: TextStyle(color: textColor)),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: mine
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!mine) ...[
            NetworkAvatar(url: peerAvatar, size: 34),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding: body is ImImageBody || body is ImVideoBody
                  ? const EdgeInsets.all(8)
                  : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: bubbleColor,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(AppTheme.radiusLarge),
                  topRight: const Radius.circular(AppTheme.radiusLarge),
                  bottomLeft: Radius.circular(
                    mine ? AppTheme.radiusLarge : AppTheme.radiusXSmall,
                  ),
                  bottomRight: Radius.circular(
                    mine ? AppTheme.radiusXSmall : AppTheme.radiusLarge,
                  ),
                ),
              ),
              child: child,
            ),
          ),
          if (mine) ...[
            const SizedBox(width: 8),
            CircleAvatar(
              radius: 17,
              backgroundColor: colors.primary,
              child: Icon(
                Icons.person_rounded,
                size: 19,
                color: colors.onPrimary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
