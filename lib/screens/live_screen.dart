import 'package:flutter/material.dart';

import '../models/live_room.dart';
import '../models/video_post.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/ui_kit.dart';
import 'live_room_screen.dart';

Future<void> showLiveScreen(BuildContext context) {
  return Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const LiveScreen()));
}

class LiveScreen extends StatefulWidget {
  const LiveScreen({super.key});

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  final _scroll = ScrollController();
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.of(context).loadLive();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 600) {
      AppScope.of(context).loadMoreLive();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final rooms = controller.liveRooms;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Text('直播'),
            const SizedBox(width: 10),
            const IconPill(
              icon: Icons.sensors_rounded,
              label: '实时',
              color: AppTheme.like,
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: controller.loadingLive
                ? null
                : () => controller.loadLive(refresh: true),
            tooltip: '刷新直播',
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => controller.loadLive(refresh: true),
        child: _buildBody(context, controller, rooms),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AppController controller,
    List<LiveRoom> rooms,
  ) {
    if (controller.loadingLive && rooms.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          SizedBox(height: 180),
          LoadingState(label: '正在连接直播间…'),
        ],
      );
    }
    if (controller.liveError != null && rooms.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const SizedBox(height: 80),
          ErrorState(
            message: controller.liveError!,
            onRetry: () => controller.loadLive(refresh: true),
          ),
        ],
      );
    }
    if (rooms.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          SizedBox(height: 80),
          EmptyState(
            icon: Icons.live_tv_rounded,
            title: '暂时没有推荐的直播',
            message: '稍后刷新，或先去刷一会儿推荐视频。',
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final padding = ((width - 1200) / 2).clamp(12.0, double.infinity);
        final columns = width >= 1000
            ? 4
            : width >= 760
            ? 3
            : 2;
        return GridView.builder(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(padding, 12, padding, 28),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: .78,
          ),
          itemCount: rooms.length + (controller.loadingMoreLive ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= rooms.length) {
              return const Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              );
            }
            return _LiveCard(room: rooms[index]);
          },
        );
      },
    );
  }
}

class _LiveCard extends StatelessWidget {
  const _LiveCard({required this.room});

  final LiveRoom room;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showLiveRoomScreen(context, room),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  PostCover(url: room.cover),
                  const Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.center,
                          end: Alignment.bottomCenter,
                          colors: [AppTheme.transparent, AppTheme.overlayScrim],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 8,
                    top: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.like,
                        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.sensors_rounded,
                            size: 12,
                            color: AppTheme.onOverlay,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            '直播中',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: AppTheme.onOverlay),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: CoverBadge(
                      icon: Icons.person_rounded,
                      label: formatCount(room.viewers),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
              child: Text(
                room.title.isEmpty ? '${room.nickname}的直播间' : room.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: Row(
                children: [
                  NetworkAvatar(url: room.avatar, size: 20),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      room.nickname.isEmpty ? '抖音主播' : room.nickname,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
