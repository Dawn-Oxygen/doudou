import 'package:flutter/material.dart';

import '../models/collection_folder.dart';
import '../models/video_post.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/post_grid.dart';
import '../widgets/ui_kit.dart';
import 'cloud_collection_screen.dart';
import 'video_feed_screen.dart';

Future<void> showCollectionScreen(BuildContext context) {
  return Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const CollectionScreen()));
}

Future<CollectionFolder?> showCreateFolderDialog(
  BuildContext context,
  AppController controller,
) async {
  final name = await _promptName(context, title: '新建收藏夹');
  if (name == null || name.isEmpty) return null;
  return controller.createFolder(name);
}

Future<void> showRenameFolderDialog(
  BuildContext context,
  AppController controller,
  CollectionFolder folder,
) async {
  final name = await _promptName(
    context,
    title: '重命名收藏夹',
    initial: folder.name,
  );
  if (name == null || name.isEmpty) return;
  await controller.renameFolder(folder.id, name);
}

Future<String?> _promptName(
  BuildContext context, {
  required String title,
  String initial = '',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _NamePromptDialog(title: title, initial: initial),
  );
}

class _NamePromptDialog extends StatefulWidget {
  const _NamePromptDialog({required this.title, this.initial = ''});

  final String title;
  final String initial;

  @override
  State<_NamePromptDialog> createState() => _NamePromptDialogState();
}

class _NamePromptDialogState extends State<_NamePromptDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 20,
        decoration: const InputDecoration(labelText: '名称'),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}

class CollectionScreen extends StatelessWidget {
  const CollectionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final folders = controller.folders;
    return Scaffold(
      appBar: AppBar(
        title: const Text('收藏夹'),
        actions: [
          IconButton(
            onPressed: () => showCloudFoldersScreen(context),
            icon: const Icon(Icons.cloud_outlined),
            tooltip: '抖音云端收藏夹',
          ),
          IconButton(
            onPressed: () => showCreateFolderDialog(context, controller),
            icon: const Icon(Icons.create_new_folder_outlined),
            tooltip: '新建收藏夹',
          ),
        ],
      ),
      body: folders.isEmpty
          ? _EmptyFolders(
              onCreate: () => showCreateFolderDialog(context, controller),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: folders.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final folder = folders[index];
                final posts = controller.folderPosts(folder.id);
                final cover = posts.isEmpty ? '' : posts.first.coverUrl;
                return SurfaceCard(
                  padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
                  onTap: () => _openFolder(context, folder),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                        child: SizedBox(
                          width: 64,
                          height: 64,
                          child: PostCover(url: cover),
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
                            const SizedBox(height: 5),
                            Row(
                              children: [
                                IconPill(
                                  icon: Icons.collections_bookmark_rounded,
                                  label: '${posts.length} 个作品',
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: '管理收藏夹',
                        onSelected: (value) async {
                          if (value == 'rename') {
                            await showRenameFolderDialog(
                              context,
                              controller,
                              folder,
                            );
                          } else if (value == 'delete') {
                            await _confirmDelete(context, controller, folder);
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'rename', child: Text('重命名')),
                          PopupMenuItem(value: 'delete', child: Text('删除')),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }

  void _openFolder(BuildContext context, CollectionFolder folder) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            _FolderPostsScreen(folderId: folder.id, title: folder.name),
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    AppController controller,
    CollectionFolder folder,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除收藏夹'),
        content: Text('确定删除「${folder.name}」吗？夹内作品仍会保留在“我的收藏”中。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.deleteFolder(folder.id);
    }
  }
}

const _newFolderChoice = '__new_folder__';

class _FolderPostsScreen extends StatelessWidget {
  const _FolderPostsScreen({required this.folderId, required this.title});

  final String folderId;
  final String title;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final posts = controller.folderPosts(folderId);
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text('$title · ${posts.length}')),
      body: posts.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.folder_open_rounded,
                      size: 46,
                      color: colors.outline,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '收藏夹还是空的\n在作品「更多」菜单里选择“收藏到收藏夹”',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        height: 1.5,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
                  child: Row(
                    children: [
                      Icon(
                        Icons.touch_app_outlined,
                        size: 16,
                        color: colors.outline,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '长按作品可移动或移除',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: PostGrid(
                    posts: posts,
                    onLongPress: (index) =>
                        _showPostActions(context, controller, posts, index),
                  ),
                ),
              ],
            ),
    );
  }

  Future<void> _showPostActions(
    BuildContext context,
    AppController controller,
    List<VideoPost> posts,
    int index,
  ) async {
    final post = posts[index];
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                child: SizedBox(
                  width: 46,
                  height: 46,
                  child: PostCover(url: post.coverUrl),
                ),
              ),
              title: Text(
                post.description.isEmpty ? '无描述' : post.description,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(post.author.nickname),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.play_circle_outline_rounded),
              title: const Text('查看作品'),
              onTap: () => Navigator.pop(sheetContext, 'open'),
            ),
            ListTile(
              leading: const Icon(Icons.folder_copy_outlined),
              title: const Text('移动到其他收藏夹'),
              subtitle: const Text('移动后会从当前收藏夹移出'),
              onTap: () => Navigator.pop(sheetContext, 'move'),
            ),
            ListTile(
              leading: const Icon(Icons.remove_circle_outline_rounded),
              title: const Text('从本收藏夹移除'),
              subtitle: const Text('作品仍保留在“我的收藏”'),
              onTap: () => Navigator.pop(sheetContext, 'remove'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted || action == null) return;
    if (action == 'open') {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoFeedScreen(posts: posts, initialIndex: index),
        ),
      );
      return;
    }
    if (action == 'remove') {
      await controller.removeFromFolder(folderId, post.id);
      if (context.mounted) showAppSnackBar(context, '已从「$title」移除');
      return;
    }
    await _moveToAnotherFolder(context, controller, post);
  }

  Future<void> _moveToAnotherFolder(
    BuildContext context,
    AppController controller,
    VideoPost post,
  ) async {
    final targets = [
      for (final folder in controller.folders)
        if (folder.id != folderId) folder,
    ];
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  Text(
                    '移动到收藏夹',
                    style: Theme.of(sheetContext).textTheme.titleMedium,
                  ),
                  const Spacer(),
                  Text(
                    targets.isEmpty ? '暂无其他收藏夹' : '${targets.length} 个可选',
                    style: Theme.of(sheetContext).textTheme.bodySmall?.copyWith(
                      color: Theme.of(sheetContext)
                          .colorScheme
                          .onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (targets.isNotEmpty)
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final folder in targets)
                      ListTile(
                        leading: const Icon(Icons.folder_outlined),
                        title: Text(folder.name),
                        subtitle: Text(
                          '${controller.folderPosts(folder.id).length} 个作品',
                        ),
                        onTap: () => Navigator.pop(sheetContext, folder.id),
                      ),
                  ],
                ),
              ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.create_new_folder_outlined),
              title: const Text('新建收藏夹并移动'),
              onTap: () => Navigator.pop(sheetContext, _newFolderChoice),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!context.mounted || choice == null) return;
    var targetId = choice;
    if (choice == _newFolderChoice) {
      final created = await showCreateFolderDialog(context, controller);
      if (created == null) return;
      targetId = created.id;
    }
    await controller.saveToFolder(targetId, post);
    await controller.removeFromFolder(folderId, post.id);
    if (!context.mounted) return;
    var targetName = '收藏夹';
    for (final folder in controller.folders) {
      if (folder.id != targetId) continue;
      targetName = folder.name;
      break;
    }
    showAppSnackBar(context, '已移动到「$targetName」');
  }
}

class _EmptyFolders extends StatelessWidget {
  const _EmptyFolders({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.collections_bookmark_outlined,
      title: '还没有收藏夹',
      message: '按主题整理收藏的作品，找起来更快。',
      actions: [
        FilledButton.tonalIcon(
          onPressed: onCreate,
          icon: const Icon(Icons.create_new_folder_outlined),
          label: const Text('新建收藏夹'),
        ),
      ],
    );
  }
}
