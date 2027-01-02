import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/danmaku.dart';
import '../models/im_models.dart';
import '../models/video_post.dart';
import '../services/douyin_im_api.dart';
import '../services/im_media_picker.dart';
import '../services/video_cover_generator.dart';
import '../services/douyin_web_api.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/douyin_emoji_text.dart';
import '../widgets/im_emoji_panel.dart';
import '../widgets/ui_kit.dart';
import 'author_screen.dart';
import 'group_profile_screen.dart';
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
  const ImChatScreen({
    super.key,
    required this.conversation,
    this.mediaPicker,
    this.videoCoverGenerator,
  });

  final ImConversation conversation;

  /// 测试可注入的媒体选择器；默认使用系统文件选择器。
  final ImMediaPicker? mediaPicker;

  /// 测试可注入的视频封面生成器；默认按平台自动抽帧。
  final ImVideoCoverGenerator? videoCoverGenerator;

  @override
  State<ImChatScreen> createState() => _ImChatScreenState();
}

class _ImChatScreenState extends State<ImChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  final _messages = <ImMessage>[];
  final Map<String, Uint8List> _localMedia = <String, Uint8List>{};
  late ImConversation _conversation = widget.conversation;
  VideoAuthor? _peer;
  String _selfAvatar = '';
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _sending = false;
  bool _preparingCover = false;
  BigInt _next = BigInt.zero;
  String? _error;
  bool _emojiOpen = false;
  ImEmojiTab _emojiTab = ImEmojiTab.interactive;
  List<DouyinEmoji> _emojis = const [];
  List<DouyinDynamicEmoji> _dynamicEmojis = const [];
  Map<String, String> _emojiUrls = const {};
  String? _emojiError;
  bool _emojiLoading = false;
  List<DouyinSticker> _favoriteStickers = const [];
  List<DouyinSticker> _gifStickers = const [];
  bool _favoriteLoading = false;
  bool _gifLoading = false;
  String? _favoriteError;
  String? _gifError;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _focus.addListener(_onFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadPeer();
      _loadSelf();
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

  Future<void> _loadFavorites({bool force = false}) async {
    if (_favoriteLoading) return;
    if (_favoriteStickers.isNotEmpty && !force) return;
    setState(() {
      _favoriteLoading = true;
      _favoriteError = null;
    });
    try {
      final page = await AppScope.of(context).api.fetchFavoriteStickers();
      if (!mounted) return;
      setState(() {
        _favoriteStickers = page.items;
        _favoriteError = null;
      });
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(
        () =>
            _favoriteError = error.message.isEmpty ? '收藏表情加载失败' : error.message,
      );
    } catch (_) {
      if (mounted) setState(() => _favoriteError = '收藏表情加载失败');
    } finally {
      if (mounted) setState(() => _favoriteLoading = false);
    }
  }

  Future<void> _loadGifs({bool force = false}) async {
    if (_gifLoading) return;
    if (_gifStickers.isNotEmpty && !force) return;
    setState(() {
      _gifLoading = true;
      _gifError = null;
    });
    try {
      final items = await AppScope.of(context).api.fetchTrendingStickers();
      if (!mounted) return;
      setState(() {
        _gifStickers = items;
        _gifError = null;
      });
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(
        () => _gifError = error.message.isEmpty ? 'GIF 表情加载失败' : error.message,
      );
    } catch (_) {
      if (mounted) setState(() => _gifError = 'GIF 表情加载失败');
    } finally {
      if (mounted) setState(() => _gifLoading = false);
    }
  }

  void _ensureTabData(ImEmojiTab tab) {
    switch (tab) {
      case ImEmojiTab.interactive:
      case ImEmojiTab.emoji:
        if (_emojis.isEmpty && _dynamicEmojis.isEmpty) {
          unawaited(_loadEmojis(force: true));
        }
      case ImEmojiTab.favorites:
        if (_favoriteStickers.isEmpty) unawaited(_loadFavorites());
      case ImEmojiTab.gif:
        if (_gifStickers.isEmpty) unawaited(_loadGifs());
    }
  }

  void _toggleEmoji([ImEmojiTab? tab]) {
    final opening = !_emojiOpen || (tab != null && _emojiTab != tab);
    if (opening) {
      setState(() {
        _emojiOpen = true;
        if (tab != null) _emojiTab = tab;
      });
      _focus.unfocus();
      _ensureTabData(_emojiTab);
    } else {
      setState(() => _emojiOpen = false);
      _focus.requestFocus();
    }
  }

  void _onEmojiTabChanged(ImEmojiTab tab) {
    if (_emojiTab == tab) return;
    setState(() => _emojiTab = tab);
    _ensureTabData(tab);
  }

  void _retryEmojis() {
    setState(() => _emojiError = null);
    unawaited(_loadEmojis(force: true));
  }

  void _retryFavorites() {
    setState(() => _favoriteError = null);
    unawaited(_loadFavorites(force: true));
  }

  void _retryGifs() {
    setState(() => _gifError = null);
    unawaited(_loadGifs(force: true));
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

  Future<void> _loadSelf() async {
    try {
      final author = await AppScope.of(context).api.fetchSelfProfile();
      if (!mounted || author.avatarUrl.isEmpty) return;
      setState(() => _selfAvatar = author.avatarUrl);
    } catch (_) {
      // 自己的头像只用于气泡旁装饰，失败时退回占位头像。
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
    if (text.isEmpty || _sending || _preparingCover) return;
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

  /// 选择并发送图片 / 视频私信（先上传到 ImageX/VOD，再以消息类型 27 / 30 发送）。
  Future<void> _showMediaSheet() async {
    if (_sending) return;
    final kind = await showModalBottomSheet<ImMediaKind>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const ValueKey('im_media_pick_image'),
              leading: const Icon(Icons.image_outlined),
              title: const Text('发送图片'),
              subtitle: const Text('支持 JPG / PNG / GIF / WebP'),
              onTap: () => Navigator.pop(sheetContext, ImMediaKind.image),
            ),
            ListTile(
              key: const ValueKey('im_media_pick_video'),
              leading: const Icon(Icons.videocam_outlined),
              title: const Text('发送视频'),
              subtitle: const Text('自动提取视频画面作为封面'),
              onTap: () => Navigator.pop(sheetContext, ImMediaKind.video),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (kind == null || !mounted) return;
    final picker = widget.mediaPicker ?? pickImMedia;
    PickedImMedia? picked;
    try {
      picked = await picker(kind);
    } catch (_) {
      if (mounted) showAppSnackBar(context, '读取文件失败，请重试');
      return;
    }
    if (picked == null || picked.bytes.isEmpty || !mounted) return;
    final media = picked;
    if (kind == ImMediaKind.image) {
      if (media.bytes.length > 20 * 1024 * 1024) {
        showAppSnackBar(context, '图片超过 20MB，暂不支持发送');
        return;
      }
      await _sendMediaMessage(
        type: 27,
        content: <String, Object?>{
          'aweType': 2702,
          'cover_width': 0,
          'cover_height': 0,
        },
        localPreview: media.bytes,
        send: (controller) => controller.im.sendImage(
          _conversation,
          media.bytes,
          fileName: media.name,
        ),
      );
      return;
    }
    if (media.bytes.length > 200 * 1024 * 1024) {
      showAppSnackBar(context, '视频超过 200MB，暂不支持发送');
      return;
    }
    setState(() => _preparingCover = true);
    Uint8List? coverBytes;
    try {
      coverBytes = await (widget.videoCoverGenerator ?? generateVideoCover)(
        media.bytes,
        media.name,
      );
    } catch (_) {
      coverBytes = null;
    }
    if (!mounted) return;
    setState(() => _preparingCover = false);
    var coverName = 'cover.jpg';
    if (coverBytes == null || coverBytes.isEmpty) {
      if (mounted) {
        showAppSnackBar(context, '自动生成视频封面失败，请手动选择一张封面图');
      }
      final cover = await _pickVideoCover(picker);
      if (cover == null || cover.bytes.isEmpty || !mounted) return;
      coverBytes = cover.bytes;
      coverName = cover.name;
    }
    final preview = coverBytes;
    await _sendMediaMessage(
      type: 30,
      content: <String, Object?>{
        'aweType': 800,
        'itemId': '',
        'cover_url': '',
        'content_title': '',
      },
      localPreview: preview,
      send: (controller) => controller.im.sendVideo(
        _conversation,
        media.bytes,
        coverBytes: preview,
        fileName: media.name,
        coverName: coverName,
      ),
    );
  }

  Future<PickedImMedia?> _pickVideoCover(ImMediaPicker picker) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.videocam_outlined),
        title: const Text('选择视频封面'),
        content: const Text('自动提取封面失败，请从相册选择一张图片作为封面。抖音 PC 端发送视频消息需要封面图。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('im_video_cover_confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('选择封面'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return null;
    try {
      return await picker(ImMediaKind.image);
    } catch (_) {
      if (mounted) showAppSnackBar(context, '读取封面图片失败，请重试');
      return null;
    }
  }

  Future<void> _sendMediaMessage({
    required int type,
    required Map<String, Object?> content,
    required Uint8List localPreview,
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
      _emojiOpen = false;
      _localMedia[clientId] = localPreview;
      _messages.insert(0, optimistic);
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
        _localMedia.remove(clientId);
      });
      showAppSnackBar(
        context,
        error.message.isEmpty ? '发送失败，请稍后重试' : error.message,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _messages.removeWhere((message) => message.clientId == clientId);
        _localMedia.remove(clientId);
      });
      showAppSnackBar(context, '发送失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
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

  /// 收藏表情 / 热门 GIF 直接以表情消息（类型 5、aweType 501）发送。
  Future<void> _sendSticker(DouyinSticker sticker) async {
    if (_sending) return;
    await _sendMessage(
      type: 5,
      content: sticker.toMessageContent(),
      send: (controller) => controller.im.sendSticker(sticker, _conversation),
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
    return _conversation.displayAvatar;
  }

  /// 单聊点顶栏进入对方抖音主页；群聊进入群聊资料页。
  void _openPeerProfile() {
    if (_conversation.isGroup) {
      unawaited(showGroupProfileScreen(context, _conversation));
      return;
    }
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
      backgroundColor: colors.surface,
      appBar: AppBar(
        titleSpacing: 0,
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        title: _buildChatHeader(colors),
        actions: [
          IconButton(
            key: const ValueKey('im_chat_more'),
            onPressed: _showChatMenu,
            tooltip: '更多',
            icon: const Icon(Icons.more_horiz_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(child: _buildMessages(colors)),
            _buildComposer(colors),
            if (_emojiOpen)
              ImEmojiPanel(
                tab: _emojiTab,
                onTabChanged: _onEmojiTabChanged,
                interactive: _dynamicEmojis,
                emojis: _emojis,
                favorites: _favoriteStickers,
                gifs: _gifStickers,
                emojisLoading: _emojiLoading,
                emojisError: _emojiError,
                favoritesLoading: _favoriteLoading,
                favoritesError: _favoriteError,
                gifsLoading: _gifLoading,
                gifsError: _gifError,
                onInteractiveSelected: (emoji) =>
                    unawaited(_sendDynamicEmoji(emoji)),
                onEmojiSelected: _insertEmoji,
                onFavoriteSelected: (sticker) =>
                    unawaited(_sendSticker(sticker)),
                onGifSelected: (sticker) => unawaited(_sendSticker(sticker)),
                onRetryEmojis: _retryEmojis,
                onRetryFavorites: _retryFavorites,
                onRetryGifs: _retryGifs,
                height: (MediaQuery.sizeOf(context).height * .42).clamp(
                  220.0,
                  320.0,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showChatMenu() async {
    final colors = Theme.of(context).colorScheme;
    var conversation = _conversation;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: colors.surfaceContainerLow,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          String? syncHint;
          Future<void> update({bool? muted, bool? pinned}) async {
            final next = conversation.copyWith(muted: muted, pinned: pinned);
            setSheetState(() => conversation = next);
            if (mounted) setState(() => _conversation = next);
            final controller = AppScope.of(context);
            var synced = true;
            if (muted != null) {
              synced =
                  await controller.setConversationMuted(next, muted) && synced;
            }
            if (pinned != null) {
              synced =
                  await controller.setConversationPinned(next, pinned) &&
                  synced;
            }
            if (!sheetContext.mounted) return;
            setSheetState(() {
              syncHint = synced
                  ? null
                  : controller.hasCookie
                  ? '已在本机生效，但未能同步到抖音，请稍后重试'
                  : '未登录抖音，仅在本机生效';
            });
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ChatMenuCard(
                    child: Column(
                      children: [
                        SwitchListTile(
                          key: const ValueKey('im_menu_mute'),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                          ),
                          title: const Text('消息免打扰'),
                          value: conversation.muted,
                          onChanged: (value) => unawaited(update(muted: value)),
                        ),
                        const Divider(height: 1, indent: 16, endIndent: 16),
                        SwitchListTile(
                          key: const ValueKey('im_menu_pin'),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                          ),
                          title: const Text('置顶聊天'),
                          value: conversation.pinned,
                          onChanged: (value) =>
                              unawaited(update(pinned: value)),
                        ),
                      ],
                    ),
                  ),
                  if (syncHint != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        syncHint!,
                        key: const ValueKey('im_menu_sync_hint'),
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.error),
                      ),
                    ),
                  const SizedBox(height: 12),
                  _ChatMenuCard(
                    child: ListTile(
                      key: const ValueKey('im_menu_report'),
                      title: const Text('举报'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        unawaited(_showReportDialog());
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showReportDialog() async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.flag_outlined),
        title: const Text('举报该会话'),
        content: const Text(
          '当前版本只能查看聊天记录，暂不支持在应用内提交举报。请在抖音 App 中打开该会话，通过右上角菜单完成举报。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Widget _buildChatHeader(ColorScheme colors) {
    final isGroup = _conversation.isGroup;
    final canOpenProfile = isGroup || _conversation.peerSecUid.isNotEmpty;
    final header = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        NetworkAvatar(url: _avatar, size: 32),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            _title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
      ],
    );
    if (!canOpenProfile) return header;
    return Tooltip(
      message: isGroup ? '查看群聊资料' : '查看对方主页',
      child: InkWell(
        onTap: _openPeerProfile,
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: header,
        ),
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
    final me = AppScope.of(context).im.myUid;
    // 已读回执只标在最新一条自己发出的消息下（与抖音一致）。
    final newestMineIndex = _messages.indexWhere(
      (item) =>
          item.serverId > BigInt.zero &&
          item.sender > BigInt.zero &&
          item.sender == me,
    );
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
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
        final mine = message.sender > BigInt.zero && message.sender == me;
        return Column(
          children: [
            if (showTime) _TimeDivider(message: message),
            _MessageBubble(
              message: message,
              mine: mine,
              peerName: _title,
              peerAvatar: _avatar,
              selfAvatar: _selfAvatar,
              emojis: _emojiUrls,
              localBytes: _localMedia[message.clientId],
              onOpenVideo: (itemId) => _openVideo(context, itemId),
              showReadReceipt: index == newestMineIndex,
            ),
          ],
        );
      },
    );
  }

  Widget _buildComposer(ColorScheme colors) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.fromLTRB(16, 2, 2, 2),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(AppTheme.radiusPill),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      style: theme.textTheme.bodyLarge,
                      decoration: InputDecoration(
                        hintText: '发送消息',
                        hintStyle: theme.textTheme.bodyLarge?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                        isDense: true,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 12,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('im_media_button'),
                    onPressed: _sending || _preparingCover
                        ? null
                        : _showMediaSheet,
                    tooltip: _preparingCover ? '正在生成视频封面…' : '发送图片或视频',
                    visualDensity: VisualDensity.compact,
                    color: colors.onSurfaceVariant,
                    icon: _preparingCover
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.add_photo_alternate_outlined),
                  ),
                  IconButton(
                    key: const ValueKey('im_emoji_sticker_button'),
                    onPressed: () => _toggleEmoji(ImEmojiTab.favorites),
                    tooltip: '收藏表情',
                    visualDensity: VisualDensity.compact,
                    color: colors.onSurfaceVariant,
                    icon: const Icon(Icons.collections_bookmark_outlined),
                  ),
                  IconButton(
                    key: const ValueKey('im_emoji_button'),
                    onPressed: () => _toggleEmoji(ImEmojiTab.interactive),
                    tooltip: _emojiOpen ? '收起表情' : '表情',
                    visualDensity: VisualDensity.compact,
                    color: colors.onSurfaceVariant,
                    icon: Icon(
                      _emojiOpen ? Icons.keyboard_rounded : Icons.mood_outlined,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            onPressed: _sending ? null : _send,
            tooltip: '发送',
            style: IconButton.styleFrom(
              minimumSize: const Size(48, 48),
              backgroundColor: colors.primary,
              foregroundColor: colors.onPrimary,
              disabledBackgroundColor: colors.surfaceContainerHighest,
              disabledForegroundColor: colors.onSurfaceVariant,
            ),
            icon: _sending
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.onPrimary,
                    ),
                  )
                : const Icon(Icons.arrow_upward_rounded),
          ),
        ],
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(
        _formatChatTime(message.createdAt),
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}

String _formatChatTime(DateTime date) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(date.year, date.month, date.day);
  final diff = today.difference(day).inDays;
  final time =
      '${date.hour.toString().padLeft(2, '0')}:'
      '${date.minute.toString().padLeft(2, '0')}';
  if (diff == 0) return time;
  if (diff == 1) return '昨天 $time';
  if (date.year == now.year) return '${date.month}月${date.day}日 $time';
  return '${date.year}年${date.month}月${date.day}日 $time';
}

class _ChatMenuCard extends StatelessWidget {
  const _ChatMenuCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.mine,
    required this.peerName,
    required this.peerAvatar,
    required this.selfAvatar,
    required this.emojis,
    required this.onOpenVideo,
    this.localBytes,
    this.showReadReceipt = false,
  });

  final ImMessage message;
  final bool mine;
  final String peerName;
  final String peerAvatar;
  final String selfAvatar;
  final Map<String, String> emojis;
  final ValueChanged<String> onOpenVideo;

  /// 刚选中、正在上传的图片或视频封面本地预览。
  final Uint8List? localBytes;
  final bool showReadReceipt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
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
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.4,
              ),
            ),
          ),
        ),
      );
    }
    final bubbleColor = mine
        ? colors.primaryContainer
        : colors.surfaceContainerHigh;
    final textColor = mine ? colors.onPrimaryContainer : colors.onSurface;
    final isSticker = body is ImStickerBody;
    final isCard = body is ImImageBody || body is ImVideoBody;
    final child = switch (body) {
      ImTextBody(:final text) => DouyinEmojiText(
        text: text,
        emojis: emojis,
        style: theme.textTheme.bodyLarge?.copyWith(
          height: 1.45,
          color: textColor,
        ),
      ),
      ImStickerBody(:final url) =>
        url.isEmpty
            ? Text('[表情]', style: TextStyle(color: textColor))
            : Image.network(
                url,
                width: 118,
                height: 118,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) =>
                    Text('[表情]', style: TextStyle(color: textColor)),
              ),
      ImImageBody(:final url) =>
        url.isEmpty
            ? (localBytes != null
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(
                        AppTheme.radiusMedium,
                      ),
                      child: Image.memory(
                        localBytes!,
                        width: 190,
                        fit: BoxFit.cover,
                      ),
                    )
                  : Text('[图片]', style: TextStyle(color: textColor)))
            : ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                child: Image.network(
                  url,
                  width: 190,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) =>
                      Text('[图片]', style: TextStyle(color: textColor)),
                ),
              ),
      ImVideoBody(:final cover, :final title, :final itemId) => InkWell(
        onTap: () => onOpenVideo(itemId),
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        child: SizedBox(
          width: 190,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                child: AspectRatio(
                  aspectRatio: 4 / 3,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (cover.isNotEmpty)
                        Image.network(
                          cover,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              ColoredBox(color: colors.surfaceContainerHighest),
                        )
                      else if (localBytes != null)
                        Image.memory(localBytes!, fit: BoxFit.cover)
                      else
                        ColoredBox(color: colors.surfaceContainerHighest),
                      Center(
                        child: Icon(
                          Icons.play_circle_fill_rounded,
                          size: 42,
                          color: AppTheme.onOverlay.withValues(alpha: .9),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (title.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(color: textColor),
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

    final Widget avatarWidget;
    if (!mine || selfAvatar.isNotEmpty) {
      avatarWidget = NetworkAvatar(
        url: mine ? selfAvatar : peerAvatar,
        size: 34,
      );
    } else {
      avatarWidget = CircleAvatar(
        radius: 17,
        backgroundColor: colors.primaryContainer,
        child: Icon(
          Icons.person_rounded,
          size: 19,
          color: colors.onPrimaryContainer,
        ),
      );
    }

    final content = isSticker
        ? child
        : Container(
            constraints: const BoxConstraints(maxWidth: 420),
            padding: isCard
                ? const EdgeInsets.all(6)
                : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: bubbleColor,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(18),
                topRight: const Radius.circular(18),
                bottomLeft: Radius.circular(mine ? 18 : 6),
                bottomRight: Radius.circular(mine ? 6 : 18),
              ),
            ),
            child: child,
          );

    final row = Row(
      mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!mine) ...[avatarWidget, const SizedBox(width: 8)],
        Flexible(child: content),
        if (mine) ...[const SizedBox(width: 8), avatarWidget],
      ],
    );

    if (!showReadReceipt) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: isSticker ? 6 : 5),
        child: row,
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 5, bottom: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          row,
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.only(right: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                NetworkAvatar(url: peerAvatar, size: 14),
                const SizedBox(width: 4),
                Text(
                  '已读',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
