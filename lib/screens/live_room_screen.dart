import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/live_room.dart';
import '../models/video_post.dart';
import '../services/live_chat_api.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/live_player.dart';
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _startChat());
  }

  @override
  void dispose() {
    _chatSubscription?.cancel();
    _chat?.close();
    super.dispose();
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
                  bottom: 104,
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
                  child: Row(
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
                                  style: Theme.of(context).textTheme.bodySmall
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
                  child: _LiveSidePanel(room: room, messages: _chatMessages),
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
  const _LiveSidePanel({required this.room, required this.messages});

  final LiveRoom room;
  final List<LiveChatMessage> messages;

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
              Text(
                '公开聊天只读展示；发言与设备票据相关，请前往抖音 App。',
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
