import 'package:flutter/material.dart';

import '../models/remote_collection.dart';
import '../services/douyin_web_api.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/ui_kit.dart';
import 'remote_posts_screen.dart';
import 'settings_screen.dart';

Future<bool> _ensureCookie(BuildContext context) async {
  if (AppScope.of(context).hasCookie) return true;
  showAppSnackBar(context, '读取云端数据需要先在设置中登录 Cookie');
  await showSettingsScreen(context);
  return false;
}

Future<void> showCloudHistoryScreen(BuildContext context) async {
  if (!await _ensureCookie(context) || !context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => RemotePostsScreen(
        title: '云端观看历史',
        loader: (controller, cursor) =>
            controller.api.fetchWatchHistory(cursor: cursor),
        emptyText: '云端还没有观看记录\n在抖音上看过的作品会出现在这里',
        header: const _CloudNote('来自抖音账号的云端观看记录'),
      ),
    ),
  );
}

Future<void> showCloudFoldersScreen(BuildContext context) async {
  if (!await _ensureCookie(context) || !context.mounted) return;
  await Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const _CloudFoldersScreen()));
}

class _CloudNote extends StatelessWidget {
  const _CloudNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
      child: Row(
        children: [
          Icon(Icons.cloud_outlined, size: 18, color: colors.primary),
          const SizedBox(width: 7),
          Text(text, style: Theme.of(context).textTheme.titleSmall),
        ],
      ),
    );
  }
}

class _CloudFoldersScreen extends StatefulWidget {
  const _CloudFoldersScreen();

  @override
  State<_CloudFoldersScreen> createState() => _CloudFoldersScreenState();
}

class _CloudFoldersScreenState extends State<_CloudFoldersScreen> {
  final _scrollController = ScrollController();
  List<RemoteCollection> _folders = const [];
  String? _cursor;
  String? _error;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.extentAfter < 400) _loadMore();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await AppScope.of(context).api.fetchCollectionFolders();
      if (!mounted) return;
      setState(() {
        _folders = page.items;
        _cursor = page.cursor;
        _hasMore = page.hasMore;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '收藏夹加载失败，请检查网络后重试';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await AppScope.of(context).api
          .fetchCollectionFolders(cursor: _cursor);
      if (!mounted) return;
      setState(() {
        final known = _folders.map((folder) => folder.id).toSet();
        _folders = [
          ..._folders,
          ...page.items.where((folder) => known.add(folder.id)),
        ];
        _cursor = page.cursor;
        _hasMore = page.hasMore;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
    }
  }

  Future<void> _createFolder() async {
    var name = '';
    var isPublic = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('新建收藏夹'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const ValueKey('cloud_folder_name'),
                autofocus: true,
                maxLength: 30,
                decoration: const InputDecoration(hintText: '收藏夹名称'),
                onChanged: (value) => name = value,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('公开收藏夹'),
                subtitle: const Text('关闭时仅自己可见'),
                value: isPublic,
                onChanged: (value) => setDialogState(() => isPublic = value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const ValueKey('cloud_folder_confirm'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('创建'),
            ),
          ],
        ),
      ),
    );
    final clean = name.trim();
    if (ok != true || clean.isEmpty || !mounted) return;
    try {
      final folder = await AppScope.of(context).api
          .createCollectionFolder(clean, public: isPublic);
      if (!mounted) return;
      showAppSnackBar(context, '已新建收藏夹「${folder.name}」');
      await _load();
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        error.message.isEmpty ? '新建收藏夹失败，请稍后重试' : error.message,
      );
    } catch (_) {
      if (!mounted) return;
      showAppSnackBar(context, '新建收藏夹失败，请稍后重试');
    }
  }

  void _openFolder(RemoteCollection folder) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RemotePostsScreen(
          title: folder.name,
          loader: (controller, cursor) =>
              controller.api.fetchCollectionVideos(folder.id, cursor: cursor),
          emptyText: '这个收藏夹还没有作品\n或抖音未开放该收藏夹的读取权限',
          header: const _CloudNote('收藏夹内的云端作品'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text('抖音收藏夹${_folders.isEmpty ? '' : ' · ${_folders.length}'}'),
        actions: [
          IconButton(
            key: const ValueKey('cloud_folder_new'),
            onPressed: _createFolder,
            icon: const Icon(Icons.create_new_folder_outlined),
            tooltip: '新建收藏夹',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (_loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: ErrorState(message: _error!, onRetry: _load),
              )
            else if (_folders.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.folder_copy_outlined,
                  title: '账号还没有云端收藏夹',
                  message: '在抖音 App 中创建后会显示在这里',
                ),
              )
            else ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.folder_copy_outlined,
                        size: 18,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 7),
                      Text(
                        '来自抖音的云端收藏夹',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const Spacer(),
                      if (_loadingMore)
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverList.separated(
                  itemCount: _folders.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final folder = _folders[index];
                    return SurfaceCard(
                      onTap: () => _openFolder(folder),
                      padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(
                              AppTheme.radiusMedium,
                            ),
                            child: SizedBox(
                              width: 64,
                              height: 64,
                              child: PostCover(url: folder.coverUrl),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  folder.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                const SizedBox(height: 6),
                                IconPill(
                                  icon: Icons.playlist_play_rounded,
                                  label: '${folder.count} 个作品',
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: colors.onSurfaceVariant,
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
