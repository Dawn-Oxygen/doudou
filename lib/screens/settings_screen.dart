import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/app_preferences.dart';
import '../services/douyin_web_api.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/import_video_sheet.dart';
import '../widgets/login_sheet.dart';
import '../widgets/ui_kit.dart';

/// 宽屏下设置采用左右分栏（参考 PiliPlus 的 SettingLayout）。
const double _wideLayoutMinWidth = 840;

Future<void> showSettingsScreen(BuildContext context) {
  return Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
}

/// 设置页输入框统一采用 M3 outlined text field：透明填充 + 1dp 描边 + 4dp 圆角，
/// 聚焦时描边变为 2dp primary，避免大面积灰底填充在列表里显得突兀。
InputDecoration _settingsFieldDecoration(
  BuildContext context, {
  required String labelText,
  String? hintText,
  Widget? prefixIcon,
  String? helperText,
  int? helperMaxLines,
}) {
  final colors = Theme.of(context).colorScheme;
  OutlineInputBorder outline({Color? color, double width = 1}) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppTheme.radiusXSmall),
      borderSide: BorderSide(color: color ?? colors.outline, width: width),
    );
  }

  return InputDecoration(
    filled: false,
    labelText: labelText,
    hintText: hintText,
    prefixIcon: prefixIcon,
    helperText: helperText,
    helperMaxLines: helperMaxLines,
    border: outline(),
    enabledBorder: outline(),
    focusedBorder: outline(color: colors.primary, width: 2),
    errorBorder: outline(color: colors.error),
    focusedErrorBorder: outline(color: colors.error, width: 2),
  );
}

/// 设置分类：主页只展示分类入口，具体设置项放在二级页。
enum SettingsCategory {
  appearance('外观设置', '主题模式、主题颜色、动态取色、应用字号、沉浸模式', Icons.palette_outlined),
  playback(
    '播放设置',
    '自动播放、自动连播、单条循环、记忆进度、默认倍速、画面适配、弹幕样式',
    Icons.play_circle_outline_rounded,
  ),
  layout('内容与布局', '启动页、网格密度、作品作者与时间', Icons.grid_view_outlined),
  records('记录与隐私', '观看历史、搜索历史、恢复默认设置', Icons.history_rounded),
  account('账号与登录', '扫码登录、Cookie 登录、抖音网页登录、退出登录', Icons.account_circle_outlined),
  network('接口设置', '接口地址、连接测试、代理与签名说明', Icons.cloud_outlined),
  maintenance(
    '清理与维护',
    '刷新推荐流、导入作品、屏蔽记录、播放进度',
    Icons.cleaning_services_outlined,
  ),
  about('关于', '版本信息、使用说明、免责声明、抖音网页版', Icons.info_outline);

  const SettingsCategory(this.title, this.subtitle, this.icon);

  final String title;
  final String subtitle;
  final IconData icon;
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  SettingsCategory _category = SettingsCategory.appearance;

  void _openCategory(SettingsCategory category, {required bool wide}) {
    if (wide) {
      setState(() => _category = category);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsCategoryPage(category: category),
      ),
    );
  }

  Future<void> _openSettingsSearch({required bool wide}) async {
    final entry = await Navigator.of(context).push<_SettingsSearchEntry>(
      MaterialPageRoute<_SettingsSearchEntry>(
        builder: (_) => const _SettingsSearchPage(),
      ),
    );
    if (entry == null || !mounted) return;
    if (wide) {
      setState(() => _category = entry.category);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsCategoryPage(category: entry.category),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= _wideLayoutMinWidth;
        final colors = Theme.of(context).colorScheme;
        return Scaffold(
          appBar: AppBar(title: Text(wide ? _category.title : '设置')),
          body: wide
              ? Row(
                  children: [
                    SizedBox(
                      width: constraints.maxWidth * 0.4,
                      child: _SettingsCategoryList(
                        selected: _category,
                        onTap: (category) =>
                            _openCategory(category, wide: true),
                        onSearch: () => _openSettingsSearch(wide: true),
                      ),
                    ),
                    VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: colors.outlineVariant,
                    ),
                    Expanded(child: _SettingsDetail(category: _category)),
                  ],
                )
              : _SettingsCategoryList(
                  onTap: (category) => _openCategory(category, wide: false),
                  onSearch: () => _openSettingsSearch(wide: false),
                ),
        );
      },
    );
  }
}

/// 窄屏下的设置分类二级页。
class SettingsCategoryPage extends StatelessWidget {
  const SettingsCategoryPage({super.key, required this.category});

  final SettingsCategory category;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(category.title)),
      body: _SettingsDetail(category: category),
    );
  }
}

class _SettingsCategoryList extends StatelessWidget {
  const _SettingsCategoryList({
    this.selected,
    required this.onTap,
    required this.onSearch,
  });

  final SettingsCategory? selected;
  final ValueChanged<SettingsCategory> onTap;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final titleStyle = theme.textTheme.bodyLarge!;
    final subtitleStyle = theme.textTheme.bodyMedium!.copyWith(
      color: colors.onSurfaceVariant,
    );
    return CustomScrollView(
      key: const ValueKey('settings_list'),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: SearchBar(
              key: const ValueKey('settings_search'),
              hintText: '搜索设置项',
              leading: const Icon(Icons.search_rounded),
              onTap: onSearch,
              elevation: const WidgetStatePropertyAll(0),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          sliver: SliverToBoxAdapter(
            child: SurfaceCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (var i = 0; i < SettingsCategory.values.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        thickness: 1,
                        indent: 16,
                        endIndent: 16,
                        color: colors.outlineVariant,
                      ),
                    Builder(
                      builder: (context) {
                        final category = SettingsCategory.values[i];
                        final selectedCategory = selected == category;
                        final foreground = selectedCategory
                            ? colors.onSecondaryContainer
                            : colors.onSurface;
                        return ListTile(
                          key: ValueKey('settings_category_${category.name}'),
                          selected: selectedCategory,
                          selectedTileColor: colors.secondaryContainer,
                          iconColor: selectedCategory
                              ? colors.onSecondaryContainer
                              : colors.onSurfaceVariant,
                          textColor: foreground,
                          leading: Icon(category.icon),
                          title: Text(
                            category.title,
                            style: titleStyle.copyWith(color: foreground),
                          ),
                          subtitle: Text(
                            category.subtitle,
                            style: subtitleStyle.copyWith(
                              color: selectedCategory
                                  ? colors.onSecondaryContainer
                                  : colors.onSurfaceVariant,
                            ),
                          ),
                          onTap: () => onTap(category),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 8),
        ),
      ],
    );
  }
}

class _SettingsSearchEntry {
  const _SettingsSearchEntry({
    required this.id,
    required this.category,
    required this.title,
    required this.keywords,
  });

  final String id;
  final SettingsCategory category;
  final String title;
  final String keywords;
}

const _settingsSearchEntries = <_SettingsSearchEntry>[
  _SettingsSearchEntry(
    id: 'theme_mode',
    category: SettingsCategory.appearance,
    title: '主题模式',
    keywords: '外观 浅色 深色 跟随系统 夜间 暗黑',
  ),
  _SettingsSearchEntry(
    id: 'dynamic_color',
    category: SettingsCategory.appearance,
    title: '动态取色',
    keywords: '主题色 封面 颜色 动态',
  ),
  _SettingsSearchEntry(
    id: 'color',
    category: SettingsCategory.appearance,
    title: '主题颜色',
    keywords: '配色 种子色 品牌色 绿色 红色 蓝色 紫色 主题色',
  ),
  _SettingsSearchEntry(
    id: 'text_scale',
    category: SettingsCategory.appearance,
    title: '应用字号',
    keywords: '字体 字号 大小 缩放 显示',
  ),
  _SettingsSearchEntry(
    id: 'immersive_mode',
    category: SettingsCategory.appearance,
    title: '沉浸模式',
    keywords: '全屏 隐藏 顶栏 导航 沉浸',
  ),
  _SettingsSearchEntry(
    id: 'auto_play',
    category: SettingsCategory.playback,
    title: '自动播放',
    keywords: '播放 自动',
  ),
  _SettingsSearchEntry(
    id: 'auto_play_next',
    category: SettingsCategory.playback,
    title: '自动连播',
    keywords: '连播 下一条 自动',
  ),
  _SettingsSearchEntry(
    id: 'loop_playback',
    category: SettingsCategory.playback,
    title: '单条循环',
    keywords: '循环 重复 单曲',
  ),
  _SettingsSearchEntry(
    id: 'resume_playback',
    category: SettingsCategory.playback,
    title: '记忆播放进度',
    keywords: '进度 续播 继续播放 记忆',
  ),
  _SettingsSearchEntry(
    id: 'playback_speed',
    category: SettingsCategory.playback,
    title: '默认播放速度',
    keywords: '倍速 速度',
  ),
  _SettingsSearchEntry(
    id: 'video_fit',
    category: SettingsCategory.playback,
    title: '画面适配',
    keywords: '比例 裁剪 填充 完整显示 画面',
  ),
  _SettingsSearchEntry(
    id: 'danmaku_scale',
    category: SettingsCategory.playback,
    title: '弹幕字号',
    keywords: '弹幕 字号 字体 大小 视频 滚动',
  ),
  _SettingsSearchEntry(
    id: 'danmaku_opacity',
    category: SettingsCategory.playback,
    title: '弹幕不透明度',
    keywords: '弹幕 透明度 不透明 清晰 遮挡 视频',
  ),
  _SettingsSearchEntry(
    id: 'startup',
    category: SettingsCategory.layout,
    title: '启动页',
    keywords: '首页 我的 启动 初始',
  ),
  _SettingsSearchEntry(
    id: 'grid',
    category: SettingsCategory.layout,
    title: '网格密度',
    keywords: '网格 密度 列数 布局 卡片 紧凑 宽松',
  ),
  _SettingsSearchEntry(
    id: 'show_post_details',
    category: SettingsCategory.layout,
    title: '显示作品作者与时间',
    keywords: '作者 时间 作品 详情',
  ),
  _SettingsSearchEntry(
    id: 'record_watch_history',
    category: SettingsCategory.records,
    title: '记录观看历史',
    keywords: '记录 历史 观看 隐私',
  ),
  _SettingsSearchEntry(
    id: 'record_search_history',
    category: SettingsCategory.records,
    title: '记录搜索历史',
    keywords: '记录 历史 搜索 隐私',
  ),
  _SettingsSearchEntry(
    id: 'reset_defaults',
    category: SettingsCategory.records,
    title: '恢复默认设置',
    keywords: '重置 恢复 默认 还原',
  ),
  _SettingsSearchEntry(
    id: 'scan_login',
    category: SettingsCategory.account,
    title: '扫码登录',
    keywords: '登录 扫码 二维码 Cookie 账号',
  ),
  _SettingsSearchEntry(
    id: 'cookie_login',
    category: SettingsCategory.account,
    title: 'Cookie 登录',
    keywords: '登录 Cookie 账号 凭证',
  ),
  _SettingsSearchEntry(
    id: 'logout',
    category: SettingsCategory.account,
    title: '退出登录',
    keywords: '退出 登出 账号 注销',
  ),
  _SettingsSearchEntry(
    id: 'base_url',
    category: SettingsCategory.network,
    title: '接口地址',
    keywords: '接口 代理 地址 服务器 网络',
  ),
  _SettingsSearchEntry(
    id: 'connect',
    category: SettingsCategory.network,
    title: '保存并测试连接',
    keywords: '连接 测试 网络 接口 保存',
  ),
  _SettingsSearchEntry(
    id: 'api_notes',
    category: SettingsCategory.network,
    title: '接口说明',
    keywords: '接口 API 签名 a_bogus 风控 说明',
  ),
  _SettingsSearchEntry(
    id: 'refresh_feed',
    category: SettingsCategory.maintenance,
    title: '刷新推荐流',
    keywords: '刷新 推荐 首页 重新加载',
  ),
  _SettingsSearchEntry(
    id: 'import_video',
    category: SettingsCategory.maintenance,
    title: '导入抖音作品',
    keywords: '导入 链接 分享 文案 解析 播放 外部',
  ),
  _SettingsSearchEntry(
    id: 'clear_hidden',
    category: SettingsCategory.maintenance,
    title: '清除屏蔽记录',
    keywords: '清除 屏蔽 不感兴趣 黑名单',
  ),
  _SettingsSearchEntry(
    id: 'clear_progress',
    category: SettingsCategory.maintenance,
    title: '清除播放进度',
    keywords: '清除 播放进度 进度 观看',
  ),
  _SettingsSearchEntry(
    id: 'open_douyin_web',
    category: SettingsCategory.about,
    title: '打开抖音网页版',
    keywords: '抖音 网页版 官网 打开 网页',
  ),
  _SettingsSearchEntry(
    id: 'help',
    category: SettingsCategory.about,
    title: '使用说明',
    keywords: '帮助 说明 教程 代理 签名',
  ),
  _SettingsSearchEntry(
    id: 'disclaimer',
    category: SettingsCategory.about,
    title: '第三方只读客户端',
    keywords: '免责声明 声明 版权 协议 第三方 关于',
  ),
];

class _SettingsSearchPage extends StatefulWidget {
  const _SettingsSearchPage();

  @override
  State<_SettingsSearchPage> createState() => _SettingsSearchPageState();
}

class _SettingsSearchPageState extends State<_SettingsSearchPage> {
  final _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<_SettingsSearchEntry> get _results {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return _settingsSearchEntries;
    return _settingsSearchEntries
        .where((entry) {
          final haystack =
              '${entry.title} ${entry.category.title} ${entry.category.subtitle} ${entry.keywords}'
                  .toLowerCase();
          return haystack.contains(query);
        })
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final results = _results;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        titleSpacing: 12,
        title: SearchBar(
          key: const ValueKey('settings_search_field'),
          controller: _controller,
          elevation: const WidgetStatePropertyAll(0),
          autoFocus: true,
          textInputAction: TextInputAction.search,
          onChanged: (value) => setState(() => _query = value),
          hintText: '搜索设置项',
          leading: const Icon(Icons.search_rounded),
          trailing: [
            if (_query.isNotEmpty)
              IconButton(
                tooltip: '清空',
                onPressed: () {
                  _controller.clear();
                  setState(() => _query = '');
                },
                icon: const Icon(Icons.close_rounded),
              ),
          ],
        ),
      ),
      body: results.isEmpty
          ? Center(
              child: Text(
                '没有找到相关设置',
                key: const ValueKey('settings_search_empty'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            )
          : ListView.builder(
              key: const ValueKey('settings_search_results'),
              padding: const EdgeInsets.only(top: 4, bottom: 24),
              itemCount: results.length,
              itemBuilder: (context, index) {
                final entry = results[index];
                return ListTile(
                  key: ValueKey('settings_search_result_${entry.id}'),
                  leading: Icon(entry.category.icon),
                  title: Text(entry.title, style: theme.textTheme.bodyLarge),
                  subtitle: Text(
                    entry.category.title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  onTap: () => Navigator.of(context).pop(entry),
                );
              },
            ),
    );
  }
}

class _SettingsDetail extends StatefulWidget {
  const _SettingsDetail({required this.category});

  final SettingsCategory category;

  @override
  State<_SettingsDetail> createState() => _SettingsDetailState();
}

class _SettingsDetailState extends State<_SettingsDetail> {
  final _baseUrlController = TextEditingController();
  final _cookieController = TextEditingController();
  bool _baseUrlInitialized = false;
  String? _baseUrlError;
  String? _baseUrlSuccess;
  String? _cookieError;
  String? _cookieSuccess;
  bool _webviewBusy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_baseUrlInitialized) return;
    _baseUrlInitialized = true;
    _baseUrlController.text = AppScope.of(context).baseUrl;
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _cookieController.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    setState(() {
      _baseUrlError = null;
      _baseUrlSuccess = null;
    });
    final controller = AppScope.of(context);
    try {
      final label = await controller.connect(baseUrl: _baseUrlController.text);
      if (!mounted) return;
      setState(() {
        _baseUrlController.text = controller.baseUrl;
        _baseUrlSuccess = '连接成功：$label';
      });
    } on DouyinApiException catch (error) {
      if (mounted) setState(() => _baseUrlError = error.message);
    } catch (_) {
      if (mounted) setState(() => _baseUrlError = '无法连接接口，请检查地址与网络');
    }
  }

  Future<void> _loginWithCookie() async {
    setState(() {
      _cookieError = null;
      _cookieSuccess = null;
    });
    final controller = AppScope.of(context);
    try {
      final label = await controller.loginWithCookie(_cookieController.text);
      if (!mounted) return;
      _cookieController.clear();
      setState(() => _cookieSuccess = label);
    } on DouyinApiException catch (error) {
      if (mounted) setState(() => _cookieError = error.message);
    } catch (_) {
      if (mounted) setState(() => _cookieError = 'Cookie 验证失败，请检查内容与网络');
    }
  }

  Future<void> _openWebViewLogin() async {
    setState(() {
      _webviewBusy = true;
      _cookieError = null;
      _cookieSuccess = null;
    });
    try {
      final completed = await AppScope.of(context).openInAppWebLogin();
      if (!mounted) return;
      setState(() {
        _cookieSuccess = completed
            ? '已返回；若内置网页已完成登录，新的抖音网页会话已同步保存'
            : '已关闭内置抖音网页窗口';
      });
    } catch (error) {
      if (mounted) setState(() => _cookieError = '打开内置抖音网页失败：$error');
    } finally {
      if (mounted) setState(() => _webviewBusy = false);
    }
  }

  Future<void> _logout() async {
    setState(() {
      _cookieError = null;
      _cookieSuccess = null;
    });
    await AppScope.of(context).logout();
    if (!mounted) return;
    setState(() => _cookieSuccess = '已退出 Cookie 登录，恢复匿名会话');
  }

  Future<void> _resetPreferences() async {
    final controller = AppScope.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('settings_reset_dialog'),
        scrollable: true,
        title: const Text('恢复默认设置？'),
        content: const Text(
          '恢复启动页、播放设置、主题模式、颜色、字号、网格密度、作者与时间显示及记录开关。\n\n'
          '不会更改 Cookie、接口、个人资料、收藏或已有历史记录。',
        ),
        actions: [
          TextButton(
            key: const ValueKey('settings_reset_cancel'),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('settings_reset_confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await controller.resetPreferences();
    if (mounted) showAppSnackBar(context, '已恢复默认设置');
  }

  Future<void> _refreshFeed() async {
    final controller = AppScope.of(context);
    await controller.loadFeed(force: true);
    if (!mounted) return;
    showAppSnackBar(context, controller.feedError ?? '推荐流已刷新');
  }

  Future<void> _importVideo() => showImportVideoSheet(context);

  Future<void> _clearHidden() async {
    await AppScope.of(context).clearHidden();
    if (!mounted) return;
    showAppSnackBar(context, '屏蔽记录已清空，推荐流将重新展示');
  }

  Future<void> _clearProgress() async {
    await AppScope.of(context).clearAllProgress();
    if (!mounted) return;
    showAppSnackBar(context, '播放进度已清空');
  }

  Future<void> _openDouyinWeb() async {
    final uri = Uri.parse('https://www.douyin.com');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final items = switch (widget.category) {
      SettingsCategory.appearance => _appearanceItems(controller),
      SettingsCategory.playback => _playbackItems(controller),
      SettingsCategory.layout => _layoutItems(controller),
      SettingsCategory.records => _recordsItems(controller),
      SettingsCategory.account => _accountItems(controller),
      SettingsCategory.network => _networkItems(controller),
      SettingsCategory.maintenance => _maintenanceItems(controller),
      SettingsCategory.about => _aboutItems(context),
    };
    return ListView(
      key: ValueKey('settings_detail_${widget.category.name}'),
      padding: EdgeInsets.only(
        top: 8,
        bottom: MediaQuery.paddingOf(context).bottom + 24,
      ),
      children: items,
    );
  }

  /// 把一组设置项包进 M3 分组卡片：surfaceContainerLow 底、12dp 圆角，
  /// 卡片内各项之间用 16dp 内缩的 1dp 分隔线隔开。
  Widget _settingsSection(List<Widget> children) {
    final colors = Theme.of(context).colorScheme;
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(
          Divider(
            height: 1,
            thickness: 1,
            indent: 16,
            endIndent: 16,
            color: colors.outlineVariant,
          ),
        );
      }
      rows.add(children[i]);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: SurfaceCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        ),
      ),
    );
  }

  List<Widget> _appearanceItems(AppController controller) {
    final preferences = controller.preferences;
    final colors = Theme.of(context).colorScheme;
    return [
      _settingsSection([
        _SettingSelectItem<ThemeMode>(
          key: const ValueKey('settings_theme_mode'),
          icon: Icons.brightness_6_outlined,
          title: '主题模式',
          currentLabel: _themeModeLabel(controller.themeMode),
          note: '采用 Material Design 3 色调，深色模式同样适用于视频流外的所有页面。',
          value: controller.themeMode,
          options: [
            const _SettingOption(
              value: ThemeMode.system,
              id: 'system',
              label: '跟随系统',
            ),
            const _SettingOption(
              value: ThemeMode.light,
              id: 'light',
              label: '浅色',
            ),
            const _SettingOption(
              value: ThemeMode.dark,
              id: 'dark',
              label: '深色',
            ),
          ],
          optionKeyPrefix: 'settings_theme_mode',
          onSelected: controller.setThemeMode,
        ),
        _SettingSwitchItem(
          key: const ValueKey('settings_dynamic_color'),
          icon: Icons.auto_awesome_rounded,
          title: '动态取色',
          subtitle: '根据当前播放视频的封面自动生成主题色；取色失败时回退到上面的主题颜色。',
          value: preferences.dynamicColor,
          onChanged: (value) => controller.updatePreferences(
            controller.preferences.copyWith(dynamicColor: value),
          ),
        ),
        _SettingSelectItem<AppColor>(
          key: const ValueKey('settings_color'),
          icon: Icons.color_lens_outlined,
          title: '主题颜色',
          currentLabel: preferences.color.label,
          value: preferences.color,
          trailing: preferences.dynamicColor
              ? Icon(Icons.color_lens_rounded, color: colors.primary)
              : _ColorDot(color: preferences.color.seed, size: 20),
          options: [
            for (final color in AppColor.values)
              _SettingOption(
                value: color,
                id: color.name,
                label: color.label,
                swatch: color.seed,
              ),
          ],
          optionKeyPrefix: 'settings_color',
          onSelected: (color) => controller.updatePreferences(
            controller.preferences.copyWith(color: color),
          ),
        ),
      ]),
      _settingsSection([
        _SettingSelectItem<double>(
          key: const ValueKey('settings_text_scale'),
          icon: Icons.format_size_rounded,
          title: '应用字号',
          currentLabel: '${(preferences.textScale * 100).round()}%',
          note: '应用字号会叠加系统字号设置，不会替代系统的无障碍字号。',
          value: preferences.textScale,
          options: [
            for (final scale in AppPreferences.textScales)
              _SettingOption(
                value: scale,
                id: '${(scale * 100).round()}',
                label: '${(scale * 100).round()}%',
              ),
          ],
          optionKeyPrefix: 'settings_text_scale',
          onSelected: (scale) => controller.updatePreferences(
            controller.preferences.copyWith(textScale: scale),
          ),
        ),
        _SettingSwitchItem(
          key: const ValueKey('settings_immersive_mode'),
          icon: Icons.fullscreen_rounded,
          title: '沉浸模式',
          subtitle: '首页只保留视频标题，隐藏顶栏、操作按钮和底部导航；可用右上角按钮退出。',
          value: preferences.immersiveMode,
          onChanged: (value) => controller.updatePreferences(
            controller.preferences.copyWith(immersiveMode: value),
          ),
        ),
      ]),
    ];
  }

  List<Widget> _playbackItems(AppController controller) {
    final preferences = controller.preferences;
    return [
      _settingsSection([
        _SettingSwitchItem(
          key: const ValueKey('settings_auto_play'),
          icon: Icons.play_circle_outline_rounded,
          title: '自动播放',
          subtitle: '进入作品或切换作品时自动播放。',
          value: preferences.autoPlay,
          onChanged: (value) => controller.updatePreferences(
            controller.preferences.copyWith(autoPlay: value),
          ),
        ),
        _SettingSwitchItem(
          key: const ValueKey('settings_auto_play_next'),
          icon: Icons.skip_next_rounded,
          title: '自动连播',
          subtitle: '播放结束后自动进入下一条作品。',
          value: preferences.autoPlayNext,
          onChanged: (value) => controller.updatePreferences(
            controller.preferences.copyWith(autoPlayNext: value),
          ),
        ),
        _SettingSwitchItem(
          key: const ValueKey('settings_loop_playback'),
          icon: Icons.repeat_rounded,
          title: '单条循环',
          subtitle: preferences.autoPlayNext
              ? '自动连播已开启，当前不会单条循环。'
              : '关闭后播完停留在本条作品，不会自动跳到下一条。',
          value: preferences.loopPlayback,
          onChanged: preferences.autoPlayNext
              ? null
              : (value) => controller.updatePreferences(
                  controller.preferences.copyWith(loopPlayback: value),
                ),
        ),
        _SettingSwitchItem(
          key: const ValueKey('settings_resume_playback'),
          icon: Icons.history_rounded,
          title: '记忆播放进度',
          subtitle: '重新打开作品时从上次观看位置继续播放。',
          value: preferences.resumePlayback,
          onChanged: (value) => controller.updatePreferences(
            controller.preferences.copyWith(resumePlayback: value),
          ),
        ),
      ]),
      _settingsSection([
        _SettingSelectItem<double>(
          key: const ValueKey('settings_playback_speed'),
          icon: Icons.speed_rounded,
          title: '默认播放速度',
          currentLabel: '${preferences.playbackSpeed}×',
          note: '这里只设置播放默认值；播放器默认有声，长按菜单仍可调整声音、倍速与播放源。',
          value: preferences.playbackSpeed,
          options: [
            for (final speed in AppPreferences.playbackSpeeds)
              _SettingOption(value: speed, id: '$speed', label: '$speed×'),
          ],
          optionKeyPrefix: 'settings_playback_speed',
          onSelected: (speed) => controller.updatePreferences(
            controller.preferences.copyWith(playbackSpeed: speed),
          ),
        ),
        _SettingSelectItem<VideoFit>(
          key: const ValueKey('settings_video_fit'),
          icon: Icons.aspect_ratio_rounded,
          title: '画面适配',
          currentLabel: preferences.videoFit.label,
          note: '智能适配会在手机竖屏里完整显示横屏视频，其余情况铺满屏幕；完整显示始终保留全部画面，裁剪填充则始终铺满。',
          value: preferences.videoFit,
          options: [
            for (final fit in VideoFit.values)
              _SettingOption(value: fit, id: fit.name, label: fit.label),
          ],
          optionKeyPrefix: 'settings_video_fit',
          onSelected: (fit) => controller.updatePreferences(
            controller.preferences.copyWith(videoFit: fit),
          ),
        ),
      ]),
      _settingsSection([
        _SettingSelectItem<DanmakuScale>(
          key: const ValueKey('settings_danmaku_scale'),
          icon: Icons.subtitles_rounded,
          title: '弹幕字号',
          currentLabel: preferences.danmakuScale.label,
          note: '只影响播放器里滚动显示的弹幕文字大小，不影响普通字幕与评论。',
          value: preferences.danmakuScale,
          options: [
            for (final scale in DanmakuScale.values)
              _SettingOption(value: scale, id: scale.name, label: scale.label),
          ],
          optionKeyPrefix: 'settings_danmaku_scale',
          onSelected: (scale) => controller.updatePreferences(
            controller.preferences.copyWith(danmakuScale: scale),
          ),
        ),
        _SettingSelectItem<DanmakuOpacity>(
          key: const ValueKey('settings_danmaku_opacity'),
          icon: Icons.opacity_rounded,
          title: '弹幕不透明度',
          currentLabel: preferences.danmakuOpacity.label,
          note: '越不透明越容易看清文字，越透明越不遮挡画面。',
          value: preferences.danmakuOpacity,
          options: [
            for (final opacity in DanmakuOpacity.values)
              _SettingOption(
                value: opacity,
                id: opacity.name,
                label: opacity.label,
              ),
          ],
          optionKeyPrefix: 'settings_danmaku_opacity',
          onSelected: (opacity) => controller.updatePreferences(
            controller.preferences.copyWith(danmakuOpacity: opacity),
          ),
        ),
      ]),
    ];
  }

  List<Widget> _layoutItems(AppController controller) {
    final preferences = controller.preferences;
    return [
      _settingsSection([
        _SettingSelectItem<HomeLayout>(
          key: const ValueKey('settings_home_layout'),
          icon: Icons.dashboard_rounded,
          title: '首页布局',
          currentLabel: preferences.homeLayout.label,
          note: '全屏滑动为上下整屏切换；双栏瀑布流按封面比例两列排布，适合快速浏览。首页顶栏也可一键切换。',
          value: preferences.homeLayout,
          options: [
            for (final layout in HomeLayout.values)
              _SettingOption(
                value: layout,
                id: layout.name,
                label: layout.label,
              ),
          ],
          optionKeyPrefix: 'settings_home_layout',
          onSelected: (layout) => controller.updatePreferences(
            controller.preferences.copyWith(homeLayout: layout),
          ),
        ),
        _SettingSelectItem<StartupPage>(
          key: const ValueKey('settings_startup'),
          icon: Icons.start_rounded,
          title: '启动页',
          currentLabel: preferences.startupPage.label,
          note: '下次启动应用时生效，不会立即切换当前页面。',
          value: preferences.startupPage,
          options: [
            for (final page in StartupPage.values)
              _SettingOption(value: page, id: page.name, label: page.label),
          ],
          optionKeyPrefix: 'settings_startup',
          onSelected: (page) => controller.updatePreferences(
            controller.preferences.copyWith(startupPage: page),
          ),
        ),
      ]),
      _settingsSection([
        _SettingSelectItem<GridDensity>(
          key: const ValueKey('settings_grid'),
          icon: Icons.grid_view_rounded,
          title: '网格密度',
          currentLabel: preferences.gridDensity.label,
          note: '作品网格按屏幕宽度自适应调整列数，密度决定卡片的宽松程度。',
          value: preferences.gridDensity,
          options: [
            for (final density in GridDensity.values)
              _SettingOption(
                value: density,
                id: density.name,
                label: density.label,
              ),
          ],
          optionKeyPrefix: 'settings_grid',
          onSelected: (density) => controller.updatePreferences(
            controller.preferences.copyWith(gridDensity: density),
          ),
        ),
        _SettingSwitchItem(
          key: const ValueKey('settings_show_post_details'),
          icon: Icons.person_outline_rounded,
          title: '显示作品作者与时间',
          value: preferences.showPostDetails,
          onChanged: (value) => controller.updatePreferences(
            controller.preferences.copyWith(showPostDetails: value),
          ),
        ),
      ]),
    ];
  }

  List<Widget> _recordsItems(AppController controller) {
    final preferences = controller.preferences;
    return [
      _settingsSection([
        _SettingSwitchItem(
          key: const ValueKey('settings_record_watch_history'),
          icon: Icons.history_toggle_off_rounded,
          title: '记录观看历史',
          subtitle: '关闭只停止新增，不删除已有观看记录，也不影响抖音端的记录。',
          value: preferences.recordWatchHistory,
          onChanged: (value) => controller.updatePreferences(
            controller.preferences.copyWith(recordWatchHistory: value),
          ),
        ),
        _SettingSwitchItem(
          key: const ValueKey('settings_record_search_history'),
          icon: Icons.search_rounded,
          title: '记录搜索历史',
          subtitle: '关闭只停止新增，不删除已有搜索记录。',
          value: preferences.recordSearchHistory,
          onChanged: (value) => controller.updatePreferences(
            controller.preferences.copyWith(recordSearchHistory: value),
          ),
        ),
      ]),
      _settingsSection([
        _SettingActionItem(
          key: const ValueKey('settings_reset_defaults'),
          icon: Icons.settings_backup_restore_rounded,
          title: '恢复默认设置',
          subtitle:
              '恢复启动页、播放设置、主题模式、颜色、字号、网格、作者与时间显示及记录开关；\n'
              '不会更改 Cookie、接口、个人资料、收藏或已有历史。',
          onTap: _resetPreferences,
        ),
      ]),
    ];
  }

  List<Widget> _accountItems(AppController controller) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final subtitleStyle = theme.textTheme.bodyMedium!.copyWith(
      color: colors.onSurfaceVariant,
    );
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: SurfaceCard(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: controller.hasCookie
                      ? colors.secondaryContainer
                      : colors.surfaceContainerHighest,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  controller.hasCookie
                      ? Icons.lock_open_rounded
                      : Icons.lock_outline_rounded,
                  size: 22,
                  color: controller.hasCookie
                      ? colors.onSecondaryContainer
                      : colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      controller.hasCookie ? '已使用 Cookie 登录' : '当前为匿名会话',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '登录后可读取私信、通知、搜索结果，并同步点赞 / 收藏 / 关注。Cookie 仅保存在本机。',
                      style: subtitleStyle,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      _settingsSection([
        _SettingActionItem(
          key: const ValueKey('settings_scan_login'),
          icon: Icons.qr_code_2_rounded,
          title: controller.hasCookie ? '重新扫码登录' : '扫码登录',
          subtitle: '使用抖音 App 扫码，最省事；登录 Cookie 只保存在本机。',
          onTap: () => showLoginSheet(context),
        ),
        if (controller.inAppPageBridge != null)
          _SettingActionItem(
            key: const ValueKey('settings_webview_login'),
            icon: Icons.public_rounded,
            title: _webviewBusy ? '正在打开抖音网页…' : '抖音网页登录与验证',
            subtitle: 'App 内点赞、收藏、评论、直播发言通过内置抖音网页签名；登录或滑块验证可在此完成。',
            onTap: _webviewBusy ? null : _openWebViewLogin,
            trailing: _webviewBusy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
          ),
      ]),
      _settingsSection([
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('settings_cookie_field'),
                controller: _cookieController,
                minLines: 1,
                maxLines: 3,
                decoration: _settingsFieldDecoration(
                  context,
                  labelText: '抖音 Cookie',
                  hintText: 'ttwid=...; sessionid=...; msToken=...',
                  prefixIcon: const Icon(Icons.key_rounded),
                  helperText: '不要使用来源不明的 Cookie，也不要提交给不可信的代理。',
                  helperMaxLines: 2,
                ),
              ),
              if (_cookieError != null) ...[
                const SizedBox(height: 12),
                _StatusBanner(text: _cookieError!, error: true),
              ],
              if (_cookieSuccess != null) ...[
                const SizedBox(height: 12),
                _StatusBanner(text: _cookieSuccess!, error: false),
              ],
              const SizedBox(height: 16),
            ],
          ),
        ),
        _SettingActionItem(
          key: const ValueKey('settings_cookie_login'),
          icon: Icons.login_rounded,
          title: controller.busy ? '正在验证…' : 'Cookie 登录',
          subtitle: '验证并保存上面的 Cookie，也可粘贴从浏览器复制的内容。',
          onTap: controller.busy ? null : _loginWithCookie,
          trailing: controller.busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : null,
        ),
      ]),
      if (controller.hasCookie)
        _settingsSection([
          _SettingActionItem(
            key: const ValueKey('settings_accounts'),
            icon: Icons.manage_accounts_rounded,
            title: '账号档案',
            subtitle: '在本机保存多份登录 Cookie，一键切换账号；仅存储在本机。',
            onTap: () => _showAccountSwitchSheet(context),
          ),
          _SettingActionItem(
            key: const ValueKey('settings_logout'),
            icon: Icons.logout_rounded,
            title: '退出登录',
            subtitle: '清除本机保存的 Cookie，恢复匿名会话。',
            onTap: controller.busy ? null : _logout,
          ),
        ]),
    ];
  }

  List<Widget> _networkItems(AppController controller) {
    final theme = Theme.of(context);
    return [
      _settingsSection([
        ListTile(
          leading: const Icon(Icons.cloud_done_outlined),
          title: Text('当前接口', style: theme.textTheme.bodyLarge),
          subtitle: Text(
            controller.connectionLabel,
            style: theme.textTheme.bodyMedium!.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _baseUrlController,
                keyboardType: TextInputType.url,
                decoration: _settingsFieldDecoration(
                  context,
                  labelText: '接口地址',
                  hintText: DouyinWebApi.defaultBaseUrl,
                  prefixIcon: const Icon(Icons.link_rounded),
                  helperText:
                      '默认直连抖音。Web 端需填写自建代理：转发 /aweme/v1/web/*、'
                      '/ttwid/union/register/、/webid 与 /media?url=（注入抖音 Referer）。',
                  helperMaxLines: 3,
                ),
              ),
              if (_baseUrlError != null) ...[
                const SizedBox(height: 12),
                _StatusBanner(text: _baseUrlError!, error: true),
              ],
              if (_baseUrlSuccess != null) ...[
                const SizedBox(height: 12),
                _StatusBanner(text: _baseUrlSuccess!, error: false),
              ],
              const SizedBox(height: 16),
            ],
          ),
        ),
        _SettingActionItem(
          key: const ValueKey('settings_connect'),
          icon: Icons.wifi_tethering_rounded,
          title: controller.busy ? '正在测试连接…' : '保存并测试连接',
          subtitle: '保存上面的接口地址并测试是否可用。',
          onTap: controller.busy ? null : _connect,
          trailing: controller.busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : null,
        ),
      ]),
      _settingsSection([
        const _SettingActionItem(
          icon: Icons.info_outline_rounded,
          title: '接口说明',
          subtitle:
              '抖抖直接请求抖音 Web 接口（aweme/v1/web），启动时建立匿名会话并为每个请求生成 a_bogus 签名。'
              '浏览推荐无需登录；评论区等能力需要额外的 Cookie 登录。\n'
              '匿名接口只提供公开内容的只读能力，可能触发抖音风控。请合理控制请求频率，并遵守平台服务条款。',
        ),
      ]),
    ];
  }

  List<Widget> _maintenanceItems(AppController controller) {
    return [
      _settingsSection([
        _SettingActionItem(
          key: const ValueKey('settings_refresh_feed'),
          icon: Icons.refresh_rounded,
          title: '刷新推荐流',
          subtitle: '重新拉取抖音推荐内容',
          onTap: _refreshFeed,
        ),
        _SettingActionItem(
          key: const ValueKey('settings_import_video'),
          icon: Icons.download_for_offline_outlined,
          title: '导入抖音作品',
          subtitle: '粘贴视频链接或分享文案，解析后加入推荐流顶部',
          onTap: _importVideo,
        ),
      ]),
      _settingsSection([
        _SettingActionItem(
          key: const ValueKey('settings_clear_hidden'),
          icon: Icons.visibility_off_outlined,
          title: '清除屏蔽记录',
          subtitle: controller.hiddenCount == 0
              ? '当前没有不感兴趣或已屏蔽的作者'
              : '已屏蔽 ${controller.hiddenPosts.length} 条作品、${controller.hiddenAuthors.length} 位作者',
          enabled: controller.hiddenCount > 0,
          onTap: controller.hiddenCount > 0 ? _clearHidden : null,
        ),
        _SettingActionItem(
          key: const ValueKey('settings_clear_progress'),
          icon: Icons.history_toggle_off_rounded,
          title: '清除播放进度',
          subtitle: controller.progressCount == 0
              ? '当前没有记住的播放进度'
              : '已记住 ${controller.progressCount} 条作品的观看位置',
          enabled: controller.progressCount > 0,
          onTap: controller.progressCount > 0 ? _clearProgress : null,
        ),
      ]),
    ];
  }

  List<Widget> _aboutItems(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: SurfaceCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          child: Column(
            children: [
              const AppIcon(size: 88),
              const SizedBox(height: 14),
              Text('抖抖 1.0.0', style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Flutter · Material Design 3',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      _settingsSection([
        _SettingActionItem(
          key: const ValueKey('settings_open_douyin_web'),
          icon: Icons.open_in_new_rounded,
          title: '打开抖音网页版',
          subtitle: 'www.douyin.com',
          onTap: _openDouyinWeb,
        ),
        const _SettingActionItem(
          icon: Icons.rocket_launch_outlined,
          title: '使用说明',
          subtitle:
              '1. Android、iOS 与桌面端可直接连接抖音，无需额外配置。\n'
              '2. Web 构建受浏览器 CORS 限制，直连会被拦截；自建代理需要转发 /aweme/v1/web/*、/ttwid/union/register/、/webid、/media、/imapi、/live 与 /passport，并在服务端注入匿名 Cookie 与抖音 Referer。\n'
              '3. 抖音调整签名算法后，需要同步更新 lib/services/douyin_signature.dart。',
        ),
        const _SettingActionItem(
          icon: Icons.verified_user_outlined,
          title: '第三方只读客户端',
          subtitle:
              '抖抖与抖音官方无隶属关系。请遵守内容版权、平台服务条款和当地法律法规，不要向不可信的第三方代理提交私人 Cookie。',
        ),
      ]),
    ];
  }
}

String _themeModeLabel(ThemeMode mode) => switch (mode) {
  ThemeMode.system => '跟随系统',
  ThemeMode.light => '浅色',
  ThemeMode.dark => '深色',
};

class _SettingOption<T> {
  const _SettingOption({
    required this.value,
    required this.id,
    required this.label,
    this.swatch,
  });

  final T value;
  final String id;
  final String label;
  final Color? swatch;
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({required this.color, this.size = 20});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Theme.of(context).colorScheme.outline),
        ),
      ),
    );
  }
}

/// 开关项：整行可点，使用 M3 Switch 默认尺寸与触控热区。
class _SettingSwitchItem extends StatelessWidget {
  const _SettingSwitchItem({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final enabled = onChanged != null;
    final disabledColor = colors.onSurface.withValues(alpha: .38);
    return ListTile(
      leading: Icon(
        icon,
        color: enabled ? colors.onSurfaceVariant : disabledColor,
      ),
      title: Text(
        title,
        style: theme.textTheme.bodyLarge?.copyWith(
          color: enabled ? colors.onSurface : disabledColor,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: enabled ? colors.onSurfaceVariant : disabledColor,
              ),
            ),
      trailing: Switch(
        value: value,
        onChanged: enabled ? (next) => onChanged!(next) : null,
      ),
      onTap: enabled ? () => onChanged!(!value) : null,
    );
  }
}

/// 选择项：当前值显示在副标题，点击后弹出单选列表，选中即生效。
class _SettingSelectItem<T> extends StatelessWidget {
  const _SettingSelectItem({
    super.key,
    required this.icon,
    required this.title,
    required this.currentLabel,
    this.note,
    required this.value,
    required this.options,
    required this.optionKeyPrefix,
    required this.onSelected,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String currentLabel;
  final String? note;
  final T value;
  final List<_SettingOption<T>> options;
  final String optionKeyPrefix;
  final ValueChanged<T> onSelected;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListTile(
      leading: Icon(icon),
      title: Text(title, style: theme.textTheme.bodyLarge),
      subtitle: Text(
        note == null ? '当前：$currentLabel' : '当前：$currentLabel\n$note',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: colors.onSurfaceVariant,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (trailing != null) ...[trailing!, const SizedBox(width: 4)],
          Icon(Icons.expand_more_rounded, color: colors.onSurfaceVariant),
        ],
      ),
      onTap: () => showDialog<void>(
        context: context,
        builder: (_) => _SettingSelectDialog<T>(
          title: title,
          value: value,
          options: options,
          optionKeyPrefix: optionKeyPrefix,
          onSelected: onSelected,
        ),
      ),
    );
  }
}

class _SettingSelectDialog<T> extends StatelessWidget {
  const _SettingSelectDialog({
    required this.title,
    required this.value,
    required this.options,
    required this.optionKeyPrefix,
    required this.onSelected,
  });

  final String title;
  final T value;
  final List<_SettingOption<T>> options;
  final String optionKeyPrefix;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    void select(T next) {
      onSelected(next);
      Navigator.of(context).pop();
    }

    return AlertDialog(
      clipBehavior: Clip.antiAlias,
      title: Text(title),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
      content: RadioGroup<T>(
        groupValue: value,
        onChanged: (next) {
          if (next != null) select(next);
        },
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in options)
                ListTile(
                  key: ValueKey('${optionKeyPrefix}_${option.id}'),
                  dense: true,
                  leading: IgnorePointer(child: Radio<T>(value: option.value)),
                  title: option.swatch == null
                      ? Text(option.label, style: theme.textTheme.bodyLarge)
                      : Row(
                          children: [
                            _ColorDot(color: option.swatch!),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                option.label,
                                style: theme.textTheme.bodyLarge,
                              ),
                            ),
                          ],
                        ),
                  onTap: () => select(option.value),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 普通操作项。
class _SettingActionItem extends StatelessWidget {
  const _SettingActionItem({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.trailing,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tappable = enabled && onTap != null;
    final inactiveColor = colors.onSurface.withValues(alpha: .38);
    // 只有不可用的项才降透明度；纯说明项（无 onTap）按普通 M3 list item 呈现，仅不带前进箭头。
    final titleColor = enabled ? colors.onSurface : inactiveColor;
    final supportingColor = enabled ? colors.onSurfaceVariant : inactiveColor;
    return ListTile(
      leading: Icon(
        icon,
        color: enabled ? colors.onSurfaceVariant : inactiveColor,
      ),
      title: Text(
        title,
        style: theme.textTheme.bodyLarge?.copyWith(color: titleColor),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: supportingColor,
              ),
            ),
      trailing:
          trailing ??
          (tappable
              ? Icon(
                  Icons.chevron_right_rounded,
                  color: colors.onSurfaceVariant,
                )
              : null),
      onTap: tappable ? onTap : null,
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.text, required this.error});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = error
        ? colors.onErrorContainer
        : colors.onTertiaryContainer;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: error ? colors.errorContainer : colors.tertiaryContainer,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
      ),
      child: IconTheme.merge(
        data: IconThemeData(color: foreground),
        child: DefaultTextStyle.merge(
          style: theme.textTheme.bodyMedium?.copyWith(color: foreground),
          child: Row(
            children: [
              Icon(
                error ? Icons.error_outline : Icons.check_circle_outline,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(text)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 账号档案弹层：列出本机保存的登录 Cookie，支持切换、重命名与删除。
Future<void> _showAccountSwitchSheet(BuildContext context) async {
  final colors = Theme.of(context).colorScheme;
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      final controller = AppScope.of(sheetContext);
      final accounts = controller.savedAccounts;
      final activeId = controller.activeAccountId;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Text(
                  accounts.isEmpty
                      ? '还没有账号档案，下次 Cookie 登录成功后会自动保存'
                      : '已保存 ${accounts.length} 个账号，点击即可切换',
                  style: Theme.of(sheetContext).textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                ),
              ),
              if (accounts.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Icon(
                    Icons.manage_accounts_rounded,
                    size: 40,
                    color: colors.onSurfaceVariant,
                  ),
                )
              else
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    children: [
                      for (final account in accounts)
                        ListTile(
                          key: ValueKey('account_${account.id}'),
                          leading: Icon(
                            account.id == activeId
                                ? Icons.check_circle_rounded
                                : Icons.account_circle_outlined,
                            color: account.id == activeId
                                ? colors.primary
                                : colors.onSurfaceVariant,
                          ),
                          title: Text(
                            account.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            account.id == activeId
                                ? '当前登录'
                                : 'sessionid 尾号 ${account.id.length > 4 ? account.id.substring(account.id.length - 4) : account.id}',
                            style: Theme.of(sheetContext).textTheme.bodySmall,
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                key: ValueKey('account_rename_${account.id}'),
                                tooltip: '重命名',
                                icon: const Icon(Icons.edit_outlined, size: 20),
                                onPressed: () =>
                                    _renameAccount(sheetContext, account),
                              ),
                              if (account.id != activeId)
                                IconButton(
                                  key: ValueKey('account_remove_${account.id}'),
                                  tooltip: '删除档案',
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    size: 20,
                                    color: colors.error,
                                  ),
                                  onPressed: () =>
                                      _removeAccount(sheetContext, account),
                                ),
                            ],
                          ),
                          onTap: account.id == activeId
                              ? null
                              : () => _switchAccount(sheetContext, account),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> _switchAccount(
  BuildContext sheetContext,
  SavedAccount account,
) async {
  // await 之后再查 InheritedWidget 会触发 lint，这里提前取好引用。
  final navigator = Navigator.of(sheetContext);
  final controller = AppScope.of(sheetContext);
  final messenger = ScaffoldMessenger.of(sheetContext);
  final confirmed = await showDialog<bool>(
    context: sheetContext,
    builder: (dialogContext) => AlertDialog(
      title: const Text('切换到该账号？'),
      content: Text(
        '将使用档案里的 Cookie 登录「${account.displayName}」，'
        '当前登录态会先自动存入档案。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('切换'),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  navigator.pop();
  try {
    await controller.switchToAccount(account);
    messenger.showSnackBar(
      SnackBar(content: Text('已切换到「${account.displayName}」')),
    );
  } catch (error) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          error is DouyinApiException ? error.message : '切换失败，请稍后重试',
        ),
      ),
    );
  }
}

Future<void> _renameAccount(
  BuildContext sheetContext,
  SavedAccount account,
) async {
  final controller = AppScope.of(sheetContext);
  final nameController = TextEditingController(text: account.label);
  final confirmed = await showDialog<bool>(
    context: sheetContext,
    builder: (dialogContext) => AlertDialog(
      title: const Text('重命名账号'),
      content: TextField(
        controller: nameController,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: '备注名',
          hintText: '例如：工作号、生活号',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('保存'),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  await controller.renameAccount(account.id, nameController.text);
}

Future<void> _removeAccount(
  BuildContext sheetContext,
  SavedAccount account,
) async {
  final controller = AppScope.of(sheetContext);
  final messenger = ScaffoldMessenger.of(sheetContext);
  final confirmed = await showDialog<bool>(
    context: sheetContext,
    builder: (dialogContext) => AlertDialog(
      title: const Text('删除该档案？'),
      content: Text(
        '只删除本机保存的「${account.displayName}」Cookie 快照，'
        '不影响抖音账号本身。',
      ),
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
  if (confirmed != true) return;
  try {
    await controller.removeAccount(account.id);
    messenger.showSnackBar(const SnackBar(content: Text('档案已删除')));
  } catch (error) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          error is DouyinApiException ? error.message : '删除失败，请稍后重试',
        ),
      ),
    );
  }
}
