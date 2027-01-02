import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/live_room.dart';
import '../models/video_post.dart';
import '../services/douyin_web_api.dart';
import '../services/live_chat_api.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/live_player.dart';
import '../widgets/login_sheet.dart';
import '../widgets/ui_kit.dart';

Future<void> showLiveRoomScreen(BuildContext context, LiveRoom room) {
  return Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => LiveRoomScreen(room: room)));
}

class LiveRoomScreen extends StatefulWidget {
  const LiveRoomScreen({super.key, required this.room});

  final LiveRoom room;

  @override
  State<LiveRoomScreen> createState() => _LiveRoomScreenState();
}

class _LiveRoomScreenState extends State<LiveRoomScreen> {
  int _qualityIndex = 0;
  bool _preferFlv = false;
  late List<String> _urls = widget.room.streamUrls(preferFlv: false);
  int _reloadKey = 0;
  DouyinLiveChat? _chat;
  StreamSubscription<LiveChatMessage>? _chatSubscription;
  final List<LiveChatMessage> _chatMessages = <LiveChatMessage>[];
  final _commentController = TextEditingController();
  bool _sendingComment = false;
  bool _liking = false;
  int? _likeCount;
  bool _followingBusy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _startChat());
  }

  @override
  void dispose() {
    _chatSubscription?.cancel();
    _chat?.close();
    _commentController.dispose();
    super.dispose();
  }

  /// 在直播间发言：抖音只接受房间页同源签名——
  /// Web 预览走本机抖音窗口，App 走内置隐藏 WebView 页面桥。
  Future<void> _sendComment() async {
    final text = _commentController.text.trim();
    if (text.isEmpty || _sendingComment) return;
    final app = AppScope.of(context);
    if (!app.hasCookie) {
      unawaited(showLoginSheet(context));
      return;
    }
    final api = app.api;
    if (!api.pageBridgeAvailable && api.mobilePageBridge == null) {
      showAppSnackBar(
        context,
        '直播发言需要抖音页面签名：请在「设置 → 账号与登录 → 抖音网页登录与验证」打开内置网页登录，或使用 Web 预览配合本机抖音窗口',
      );
      return;
    }
    setState(() => _sendingComment = true);
    try {
      final sent = await app.api.sendLiveComment(widget.room, text);
      if (!mounted) return;
      _commentController.clear();
      FocusScope.of(context).unfocus();
      setState(() {
        _sendingComment = false;
        _chatMessages.insert(
          0,
          LiveChatMessage(
            id: sent.id.isEmpty
                ? 'local-${DateTime.now().millisecondsSinceEpoch}'
                : sent.id,
            nickname: sent.nickname.isEmpty ? '我' : sent.nickname,
            content: sent.content,
          ),
        );
        if (_chatMessages.length > 40) _chatMessages.removeLast();
      });
      showAppSnackBar(context, '已发送到直播间');
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() => _sendingComment = false);
      showAppSnackBar(
        context,
        error.message.isEmpty ? '直播发言失败，请稍后重试' : error.message,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _sendingComment = false);
      showAppSnackBar(context, '直播发言失败，请稍后重试');
    }
  }

  String get _hostId {
    final room = widget.room;
    if (room.ownerSecUid.isNotEmpty) return room.ownerSecUid;
    return room.ownerUid;
  }

  Future<void> _toggleFollow(AppController app) async {
    if (_followingBusy) return;
    if (!app.hasCookie) {
      await showLoginSheet(context);
      return;
    }
    final room = widget.room;
    if (_hostId.isEmpty) {
      showAppSnackBar(context, '没有获取到主播信息，暂时无法关注');
      return;
    }
    setState(() => _followingBusy = true);
    final ok = await app.toggleAuthorFollow(
      _hostId,
      uid: room.ownerUid,
      followStatus: room.followStatus,
    );
    if (!mounted) return;
    setState(() => _followingBusy = false);
    if (!ok) {
      showAppSnackBar(context, app.interactionError ?? '关注失败，请稍后重试');
    }
  }

  Future<void> _likeRoom() async {
    if (_liking) return;
    final app = AppScope.of(context);
    if (!app.hasCookie) {
      await showLoginSheet(context);
      return;
    }
    if (!app.api.pageBridgeAvailable && app.api.mobilePageBridge == null) {
      showAppSnackBar(
        context,
        '点赞直播间需要抖音页面签名：请在「设置 → 账号与登录 → 抖音网页登录与验证」打开内置网页登录，或使用 Web 预览配合本机抖音窗口',
      );
      return;
    }
    setState(() => _liking = true);
    try {
      await app.api.likeLiveRoom(widget.room);
      if (!mounted) return;
      setState(() {
        _liking = false;
        _likeCount = (_likeCount ?? widget.room.likeCount) + 1;
      });
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() => _liking = false);
      showAppSnackBar(
        context,
        error.message.isEmpty ? '点赞直播间失败，请稍后重试' : error.message,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _liking = false);
      showAppSnackBar(context, '点赞直播间失败，请稍后重试');
    }
  }

  /// 打开礼物面板：加载礼物列表 → 选择礼物与数量 → 强确认后送礼。
  Future<void> _openGiftSheet() async {
    final app = AppScope.of(context);
    if (!app.hasCookie) {
      await showLoginSheet(context);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _LiveGiftSheet(room: widget.room, onSend: _sendGift),
    );
  }

  /// 送礼物：强确认后调房间页同源签名接口。
  Future<void> _sendGift(LiveGift gift, int count) async {
    final app = AppScope.of(context);
    final cost = gift.diamondCount * count;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('确认送礼？'),
        content: Text(
          '将花费 $cost 抖币购买 $count 个「${gift.name}」赠送给主播。\n\n'
          '这是真实消费，第三方客户端无法撤回或退款。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('live_gift_confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认送礼'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await app.api.sendLiveGift(widget.room, gift, count: count);
      if (!mounted) return;
      showAppSnackBar(context, '已送出 $count 个「${gift.name}」');
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        error.message.isEmpty ? '送礼失败，请稍后重试' : error.message,
      );
    } catch (_) {
      if (!mounted) return;
      showAppSnackBar(context, '送礼失败，请稍后重试');
    }
  }

  Widget _buildFollowButton(AppController app) {
    final room = widget.room;
    final following = app.isFollowingAuthor(
      _hostId,
      followStatus: room.followStatus,
    );
    return FilledButton.icon(
      key: const ValueKey('live_follow'),
      onPressed: _followingBusy || _hostId.isEmpty
          ? null
          : () => _toggleFollow(app),
      style: FilledButton.styleFrom(
        backgroundColor: following ? AppTheme.overlayScrim : AppTheme.like,
        foregroundColor: AppTheme.onOverlay,
        disabledBackgroundColor: AppTheme.overlayScrim,
        disabledForegroundColor: AppTheme.onOverlayVariant,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        minimumSize: const Size(0, 34),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      icon: _followingBusy
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppTheme.onOverlay,
              ),
            )
          : Icon(following ? Icons.check_rounded : Icons.add_rounded, size: 16),
      label: Text(following ? '已关注' : '关注'),
    );
  }

  Widget _buildLikeButton() {
    final likes = _likeCount ?? widget.room.likeCount;
    return OutlinedButton.icon(
      key: const ValueKey('live_like'),
      onPressed: _liking ? null : _likeRoom,
      style: OutlinedButton.styleFrom(
        foregroundColor: AppTheme.onOverlay,
        disabledForegroundColor: AppTheme.onOverlayVariant,
        backgroundColor: AppTheme.overlayScrim,
        side: const BorderSide(color: AppTheme.overlayScrim),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        minimumSize: const Size(0, 34),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      icon: _liking
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppTheme.onOverlay,
              ),
            )
          : const Icon(Icons.favorite_rounded, size: 16, color: AppTheme.like),
      label: Text(likes > 0 ? '点赞 ${formatCount(likes)}' : '点赞'),
    );
  }

  Widget _buildCommentInput(BuildContext context, {bool onMedia = true}) {
    final colors = Theme.of(context).colorScheme;
    final foreground = onMedia ? AppTheme.onOverlay : colors.onSurface;
    final hintColor = onMedia
        ? AppTheme.onOverlayVariant
        : colors.onSurfaceVariant;
    final fill = onMedia
        ? AppTheme.overlayScrim
        : colors.surfaceContainerHighest;
    final busy = _sendingComment;
    return Row(
      children: [
        Expanded(
          child: TextField(
            key: const ValueKey('live_comment_input'),
            controller: _commentController,
            enabled: !busy,
            maxLength: 50,
            maxLines: 1,
            textInputAction: TextInputAction.send,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: foreground),
            decoration: InputDecoration(
              counterText: '',
              isDense: true,
              hintText: '和主播聊两句…',
              hintStyle: TextStyle(color: hintColor),
              filled: true,
              fillColor: fill,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 10,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                borderSide: const BorderSide(
                  color: AppTheme.accent,
                  width: 1.5,
                ),
              ),
            ),
            onSubmitted: (_) => _sendComment(),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filledTonal(
          key: const ValueKey('live_gift_button'),
          onPressed: _openGiftSheet,
          style: IconButton.styleFrom(
            backgroundColor: fill,
            foregroundColor: foreground,
          ),
          tooltip: '礼物',
          icon: const Icon(Icons.redeem_rounded, size: 22),
        ),
        IconButton.filled(
          key: const ValueKey('live_comment_send'),
          onPressed: busy ? null : _sendComment,
          style: IconButton.styleFrom(
            backgroundColor: AppTheme.accent,
            foregroundColor: AppTheme.mediaSurface,
            disabledBackgroundColor: AppTheme.overlayScrim,
          ),
          tooltip: '发送',
          icon: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppTheme.onOverlay,
                  ),
                )
              : const Icon(Icons.send_rounded),
        ),
      ],
    );
  }

  void _startChat() {
    if (!mounted || widget.room.id.isEmpty) return;
    final chat = DouyinLiveChat(AppScope.of(context).api);
    _chat = chat;
    _chatSubscription = chat.start(widget.room).listen((message) {
      if (!mounted) return;
      setState(() {
        _chatMessages.insert(0, message);
        if (_chatMessages.length > 40) _chatMessages.removeLast();
      });
    });
  }

  void _switchProtocol(bool preferFlv) {
    setState(() {
      _preferFlv = preferFlv;
      _qualityIndex = 0;
      _urls = widget.room.streamUrls(quality: _quality, preferFlv: preferFlv);
      _reloadKey += 1;
    });
  }

  String get _quality {
    if (_qualityIndex <= 0) return 'auto';
    final keys = widget.room.hlsMap.keys.toList();
    if (_qualityIndex - 1 < keys.length) return keys[_qualityIndex - 1];
    return 'auto';
  }

  void _cycleQuality() {
    final keys = widget.room.hlsMap.keys.toList();
    if (keys.length <= 1) return;
    setState(() {
      _qualityIndex = (_qualityIndex + 1) % (keys.length + 1);
      _urls = widget.room.streamUrls(quality: _quality, preferFlv: _preferFlv);
      _reloadKey += 1;
    });
  }

  Future<void> _openRoom() async {
    final room = widget.room;
    final url = room.webRid.isEmpty
        ? 'https://live.douyin.com/'
        : 'https://live.douyin.com/${room.webRid}';
    final uri = Uri.tryParse(url);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final theme = Theme.of(context);
    final app = AppScope.of(context);
    return Scaffold(
      backgroundColor: AppTheme.mediaSurface,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          final player = Stack(
            fit: StackFit.expand,
            children: [
              LivePlayer(
                key: ValueKey(
                  '$_reloadKey-${_urls.isEmpty ? '' : _urls.first}',
                ),
                urls: _urls,
              ),
              Positioned(
                left: 8,
                top: 0,
                child: SafeArea(
                  child: IconButton.filledTonal(
                    onPressed: () => Navigator.maybePop(context),
                    style: IconButton.styleFrom(
                      backgroundColor: AppTheme.overlaySurface,
                      foregroundColor: AppTheme.onOverlay,
                    ),
                    icon: const Icon(Icons.arrow_back_rounded),
                    tooltip: '返回',
                  ),
                ),
              ),
              if (_chatMessages.isNotEmpty)
                Positioned(
                  left: 16,
                  right: 56,
                  bottom: 200,
                  child: IgnorePointer(
                    child: GlassPanel(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final message
                              in _chatMessages.take(3).toList().reversed)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: '${message.nickname}：',
                                      style: TextStyle(
                                        color: AppTheme.accent,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    TextSpan(text: message.content),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: AppTheme.onOverlay,
                                      height: 1.4,
                                      shadows: const [
                                        Shadow(
                                          color: AppTheme.overlayScrim,
                                          blurRadius: 3,
                                        ),
                                      ],
                                    ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 16,
                child: GlassPanel(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          NetworkAvatar(url: room.avatar, size: 42),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  room.title.isEmpty
                                      ? '${room.nickname}的直播间'
                                      : room.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(color: AppTheme.onOverlay),
                                ),
                                const SizedBox(height: 3),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 2,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    const IconPill(
                                      icon: Icons.sensors_rounded,
                                      label: '直播中',
                                      color: AppTheme.like,
                                    ),
                                    Text(
                                      '${formatCount(room.viewers)} 人观看',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: AppTheme.onOverlayVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: _cycleQuality,
                            tooltip: '切换清晰度',
                            color: AppTheme.onOverlay,
                            icon: const Icon(Icons.hd_rounded),
                          ),
                          if (!kIsWeb)
                            IconButton(
                              onPressed: () => _switchProtocol(!_preferFlv),
                              tooltip: _preferFlv ? '切到 HLS' : '切到 FLV',
                              color: AppTheme.onOverlay,
                              icon: Icon(
                                _preferFlv
                                    ? Icons.swap_horiz_rounded
                                    : Icons.high_quality_rounded,
                              ),
                            ),
                          IconButton(
                            onPressed: () {
                              setState(() {
                                _urls = room.streamUrls(
                                  quality: _quality,
                                  preferFlv: _preferFlv,
                                );
                                _reloadKey += 1;
                              });
                            },
                            tooltip: '重连',
                            color: AppTheme.onOverlay,
                            icon: const Icon(Icons.refresh_rounded),
                          ),
                          IconButton(
                            onPressed: _openRoom,
                            tooltip: '在抖音打开',
                            color: AppTheme.onOverlay,
                            icon: const Icon(Icons.open_in_new_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          _buildFollowButton(app),
                          const SizedBox(width: 8),
                          _buildLikeButton(),
                          const Spacer(),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _buildCommentInput(context),
                    ],
                  ),
                ),
              ),
            ],
          );
          if (!wide) {
            return SafeArea(top: false, child: player);
          }
          return SafeArea(
            child: Row(
              children: [
                Expanded(child: player),
                Container(
                  width: 340,
                  color: theme.colorScheme.surface,
                  child: _LiveSidePanel(
                    room: room,
                    messages: _chatMessages,
                    commentInput: _buildCommentInput(context, onMedia: false),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _LiveSidePanel extends StatelessWidget {
  const _LiveSidePanel({
    required this.room,
    required this.messages,
    required this.commentInput,
  });

  final LiveRoom room;
  final List<LiveChatMessage> messages;
  final Widget commentInput;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Text('直播间', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  NetworkAvatar(url: room.avatar, size: 48),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          room.nickname.isEmpty ? '抖音主播' : room.nickname,
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${formatCount(room.viewers)} 人正在观看',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (room.title.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(room.title, style: theme.textTheme.bodyMedium),
              ],
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: () => _openRoom(),
                  icon: const Icon(Icons.open_in_new_rounded),
                  label: const Text('在抖音打开直播间'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text('实时互动', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.chat_bubble_outline_rounded,
                    size: 18,
                    color: colors.primary,
                  ),
                  const SizedBox(width: 8),
                  Text('直播聊天', style: theme.textTheme.titleSmall),
                  const Spacer(),
                  if (messages.isNotEmpty)
                    Text(
                      '${messages.length} 条',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (messages.isEmpty)
                Text(
                  '正在连接直播间聊天…',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                )
              else
                SizedBox(
                  height: 280,
                  child: ListView.builder(
                    reverse: true,
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final message = messages[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: '${message.nickname}：',
                                style: TextStyle(
                                  color: colors.primary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              TextSpan(text: message.content),
                            ],
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            height: 1.45,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 12),
              commentInput,
              const SizedBox(height: 8),
              Text(
                '发言、点赞与送礼均由抖音房间页同源签名发出：Web 预览经本机抖音窗口，App 经内置隐藏网页（需先在「设置 → 抖音网页登录与验证」登录）。送礼为真实消费，确认后无法撤回。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _openRoom() async {
    final url = room.webRid.isEmpty
        ? 'https://live.douyin.com/'
        : 'https://live.douyin.com/${room.webRid}';
    final uri = Uri.tryParse(url);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}

/// 礼物面板：加载礼物列表，选择礼物与数量后回调 [_LiveGiftSheet.onSend]。
class _LiveGiftSheet extends StatefulWidget {
  const _LiveGiftSheet({required this.room, required this.onSend});

  final LiveRoom room;
  final void Function(LiveGift gift, int count) onSend;

  @override
  State<_LiveGiftSheet> createState() => _LiveGiftSheetState();
}

class _LiveGiftSheetState extends State<_LiveGiftSheet> {
  List<LiveGift> _gifts = const [];
  String? _error;
  bool _loading = true;
  LiveGift? _selected;
  int _count = 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final gifts = await AppScope.of(context).api.fetchLiveGifts(widget.room);
      if (!mounted) return;
      setState(() {
        _gifts = gifts;
        _loading = false;
        _selected = gifts.isEmpty ? null : gifts.first;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '礼物列表加载失败，请稍后重试';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(40),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: _load,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (_gifts.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          '当前直播间没有可用礼物，或抖音未返回礼物列表',
          textAlign: TextAlign.center,
          style: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(color: colors.onSurfaceVariant),
        ),
      );
    }
    final selected = _selected;
    final cost = selected == null ? 0 : selected.diamondCount * _count;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '选择礼物',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            Flexible(
              child: GridView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 4,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  childAspectRatio: 0.82,
                ),
                itemCount: _gifts.length,
                itemBuilder: (context, index) {
                  final gift = _gifts[index];
                  final active = gift.id == selected?.id;
                  return InkWell(
                    key: ValueKey('live_gift_${gift.id}'),
                    borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                    onTap: () => setState(() {
                      _selected = gift;
                    }),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: active
                            ? colors.primaryContainer
                            : colors.surfaceContainerLow,
                        borderRadius:
                            BorderRadius.circular(AppTheme.radiusMedium),
                        border: Border.all(
                          color: active ? colors.primary : Colors.transparent,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (gift.iconUrl.isNotEmpty)
                            SizedBox(
                              width: 40,
                              height: 40,
                              child: Image.network(
                                gift.iconUrl,
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) => Icon(
                                  Icons.redeem_rounded,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            )
                          else
                            Icon(
                              Icons.redeem_rounded,
                              color: colors.onSurfaceVariant,
                            ),
                          const SizedBox(height: 4),
                          Text(
                            gift.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                          Text(
                            '${gift.diamondCount} 抖币',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (final option in const [1, 10, 66, 188])
                  ChoiceChip(
                    key: ValueKey('live_gift_count_$option'),
                    label: Text('x$option'),
                    selected: _count == option,
                    onSelected: (_) => setState(() => _count = option),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('live_gift_send'),
              onPressed: selected == null
                  ? null
                  : () {
                      Navigator.pop(context);
                      widget.onSend(selected, _count);
                    },
              icon: const Icon(Icons.redeem_rounded, size: 18),
              label: Text(
                selected == null
                    ? '选择礼物'
                    : '送出「${selected.name}」x$_count（$cost 抖币）',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
