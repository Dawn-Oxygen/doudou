import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/douyin_web_api.dart';
import '../state/app_controller.dart';

/// 导入抖音作品：粘贴视频链接或分享文案，解析后插入推荐流顶部。
Future<void> showImportVideoSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const ImportVideoSheet(),
  );
}

class ImportVideoSheet extends StatefulWidget {
  const ImportVideoSheet({super.key});

  @override
  State<ImportVideoSheet> createState() => _ImportVideoSheetState();
}

class _ImportVideoSheetState extends State<ImportVideoSheet> {
  final _textController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    final url = _textController.text.trim();
    if (url.isEmpty) {
      setState(() => _error = '请先粘贴抖音视频链接或分享文案');
      return;
    }
    setState(() => _error = null);
    final app = AppScope.of(context);
    try {
      final count = await app.importVideo(url);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(
        SnackBar(content: Text('解析成功，已加载 $count 条可播放作品，返回首页即可观看')),
      );
    } on DouyinApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '网络连接失败，请稍后重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final busy = AppScope.of(context).busy;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        24,
        0,
        24,
        MediaQuery.viewInsetsOf(context).bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('导入抖音作品', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text(
            '粘贴视频链接或完整分享文案，直接通过抖音 Web 接口解析作品和相关推荐。',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            key: const ValueKey('import_video_field'),
            controller: _textController,
            minLines: 2,
            maxLines: 4,
            autofocus: true,
            decoration: InputDecoration(
              hintText: 'https://www.douyin.com/video/…',
              errorText: _error,
              prefixIcon: const Icon(Icons.link_rounded),
              suffixIcon: IconButton(
                onPressed: () async {
                  final data = await Clipboard.getData(Clipboard.kTextPlain);
                  _textController.text = data?.text ?? '';
                },
                icon: const Icon(Icons.content_paste_rounded),
                tooltip: '从剪贴板粘贴',
              ),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const ValueKey('import_video_submit'),
              onPressed: busy ? null : _import,
              icon: busy
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.onPrimary,
                      ),
                    )
                  : const Icon(Icons.download_rounded),
              label: Text(busy ? '正在解析，可能需要几十秒…' : '解析并播放'),
            ),
          ),
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close_rounded, size: 18),
            label: const Text('取消'),
          ),
        ],
      ),
    );
  }
}
