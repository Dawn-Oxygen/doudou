import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/app_preferences.dart';
import '../services/douyin_web_api.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/login_sheet.dart';

Future<void> showSettingsScreen(BuildContext context) {
  return Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _baseUrlController = TextEditingController();
  final _cookieController = TextEditingController();
  bool _initialized = false;
  String? _error;
  String? _success;
  String? _cookieError;
  String? _cookieSuccess;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    _baseUrlController.text = AppScope.of(context).baseUrl;
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _cookieController.dispose();
    super.dispose();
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

  Future<void> _logout() async {
    setState(() {
      _cookieError = null;
      _cookieSuccess = null;
    });
    await AppScope.of(context).logout();
    if (!mounted) return;
    setState(() => _cookieSuccess = '已退出 Cookie 登录，恢复匿名会话');
  }

  Future<void> _connect() async {
    setState(() {
      _error = null;
      _success = null;
    });
    final controller = AppScope.of(context);
    try {
      final label = await controller.connect(baseUrl: _baseUrlController.text);
      if (!mounted) return;
      setState(() {
        _baseUrlController.text = controller.baseUrl;
        _success = '连接成功：$label';
      });
    } on DouyinApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '无法连接接口，请检查地址与网络');
    }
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

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final preferences = controller.preferences;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('接口与设置')),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final horizontalPadding = ((constraints.maxWidth - 840) / 2)
              .clamp(16.0, double.infinity)
              .toDouble();
          return ListView(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              4,
              horizontalPadding,
              32,
            ),
            children: [
              _SettingsSection(
                title: '启动与导航',
                icon: Icons.start_rounded,
                children: [
                  Text('启动页', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final page in StartupPage.values)
                        ChoiceChip(
                          key: ValueKey('settings_startup_${page.name}'),
                          showCheckmark: true,
                          label: Text(page.label),
                          selected: preferences.startupPage == page,
                          onSelected: (_) => controller.updatePreferences(
                            controller.preferences.copyWith(startupPage: page),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '下次启动应用时生效，不会立即切换当前页面。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _SettingsSection(
                title: '外观',
                icon: Icons.palette_outlined,
                children: [
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final labelSize =
                          theme.textTheme.labelLarge?.fontSize ?? 14;
                      final scaledLabelSize = MediaQuery.textScalerOf(context)
                          .scale(labelSize);
                      final showIcons =
                          constraints.maxWidth >= 400 &&
                          constraints.maxWidth >= scaledLabelSize * 12 + 180;
                      final vertical =
                          constraints.maxWidth < scaledLabelSize * 12 + 72;
                      return SegmentedButton<ThemeMode>(
                        // Flutter 未同步更新展开状态，切换方向时需要重建布局对象。
                        key: ValueKey(
                          'settings_theme_mode_${vertical ? 'vertical' : 'horizontal'}',
                        ),
                        showSelectedIcon: false,
                        direction: vertical ? Axis.vertical : Axis.horizontal,
                        expandedInsets: vertical ? null : EdgeInsets.zero,
                        style: const ButtonStyle(
                          padding: WidgetStatePropertyAll(
                            EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                          ),
                        ),
                        segments: [
                          ButtonSegment(
                            value: ThemeMode.system,
                            label: const Text('跟随系统'),
                            icon: showIcons
                                ? const Icon(Icons.brightness_auto_outlined)
                                : null,
                          ),
                          ButtonSegment(
                            value: ThemeMode.light,
                            label: const Text('浅色'),
                            icon: showIcons
                                ? const Icon(Icons.light_mode_outlined)
                                : null,
                          ),
                          ButtonSegment(
                            value: ThemeMode.dark,
                            label: const Text('深色'),
                            icon: showIcons
                                ? const Icon(Icons.dark_mode_outlined)
                                : null,
                          ),
                        ],
                        selected: {controller.themeMode},
                        onSelectionChanged: (value) =>
                            controller.setThemeMode(value.first),
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '采用 Material Design 3 色调，深色模式同样适用于视频流外的所有页面。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text('主题颜色', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final color in AppColor.values)
                        ChoiceChip(
                          key: ValueKey('settings_color_${color.name}'),
                          showCheckmark: true,
                          label: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ExcludeSemantics(
                                child: Container(
                                  width: 18,
                                  height: 18,
                                  decoration: BoxDecoration(
                                    color: color.seed,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: colors.outline),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(child: Text(color.label)),
                            ],
                          ),
                          selected: preferences.color == color,
                          onSelected: (_) => controller.updatePreferences(
                            controller.preferences.copyWith(color: color),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  SwitchListTile(
                    key: const ValueKey('settings_dynamic_color'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('动态取色'),
                    subtitle: const Text('根据当前播放视频的封面自动生成主题色；取色失败时回退到上面的主题颜色。'),
                    value: preferences.dynamicColor,
                    onChanged: (value) => controller.updatePreferences(
                      controller.preferences.copyWith(dynamicColor: value),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text('应用字号', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final scale in AppPreferences.textScales)
                        ChoiceChip(
                          key: ValueKey(
                            'settings_text_scale_${(scale * 100).round()}',
                          ),
                          showCheckmark: true,
                          label: Text('${(scale * 100).round()}%'),
                          selected: preferences.textScale == scale,
                          onSelected: (_) => controller.updatePreferences(
                            controller.preferences.copyWith(textScale: scale),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '应用字号会叠加系统字号设置，不会替代系统的无障碍字号。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SwitchListTile(
                    key: const ValueKey('settings_immersive_mode'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('沉浸模式'),
                    subtitle: const Text('首页只保留视频标题，隐藏顶栏、操作按钮和底部导航；可用右上角按钮退出。'),
                    value: preferences.immersiveMode,
                    onChanged: (value) => controller.updatePreferences(
                      controller.preferences.copyWith(immersiveMode: value),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _SettingsSection(
                title: '播放',
                icon: Icons.play_circle_outline_rounded,
                children: [
                  SwitchListTile(
                    key: const ValueKey('settings_auto_play'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('自动播放'),
                    subtitle: const Text('进入作品或切换作品时自动播放。'),
                    value: preferences.autoPlay,
                    onChanged: (value) => controller.updatePreferences(
                      controller.preferences.copyWith(autoPlay: value),
                    ),
                  ),
                  SwitchListTile(
                    key: const ValueKey('settings_loop_playback'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('单条循环'),
                    subtitle: Text(
                      preferences.autoPlayNext
                          ? '自动连播已开启，当前不会单条循环。'
                          : '关闭后播完停留在本条作品，不会自动跳到下一条。',
                    ),
                    value: preferences.loopPlayback,
                    onChanged: preferences.autoPlayNext
                        ? null
                        : (value) => controller.updatePreferences(
                            controller.preferences.copyWith(
                              loopPlayback: value,
                            ),
                          ),
                  ),
                  SwitchListTile(
                    key: const ValueKey('settings_auto_play_next'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('自动连播'),
                    subtitle: const Text('播放结束后自动进入下一条作品。'),
                    value: preferences.autoPlayNext,
                    onChanged: (value) => controller.updatePreferences(
                      controller.preferences.copyWith(autoPlayNext: value),
                    ),
                  ),
                  SwitchListTile(
                    key: const ValueKey('settings_resume_playback'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('记忆播放进度'),
                    subtitle: const Text('重新打开作品时从上次观看位置继续播放。'),
                    value: preferences.resumePlayback,
                    onChanged: (value) => controller.updatePreferences(
                      controller.preferences.copyWith(resumePlayback: value),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text('默认播放速度', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final speed in AppPreferences.playbackSpeeds)
                        ChoiceChip(
                          key: ValueKey('settings_playback_speed_$speed'),
                          showCheckmark: true,
                          label: Text('$speed×'),
                          selected: preferences.playbackSpeed == speed,
                          onSelected: (_) => controller.updatePreferences(
                            controller.preferences.copyWith(
                              playbackSpeed: speed,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text('画面适配', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final fit in VideoFit.values)
                        ChoiceChip(
                          key: ValueKey('settings_video_fit_${fit.name}'),
                          showCheckmark: true,
                          label: Text(fit.label),
                          selected: preferences.videoFit == fit,
                          onSelected: (_) => controller.updatePreferences(
                            controller.preferences.copyWith(videoFit: fit),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '智能适配会在手机竖屏里完整显示横屏视频，其余情况铺满屏幕；完整显示始终保留全部画面，裁剪填充则始终铺满。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '这里只设置播放默认值；播放器默认有声，长按菜单仍可调整声音、倍速与播放源。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _SettingsSection(
                title: '作品布局',
                icon: Icons.grid_view_outlined,
                children: [
                  Text('网格密度', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final density in GridDensity.values)
                        ChoiceChip(
                          key: ValueKey('settings_grid_${density.name}'),
                          showCheckmark: true,
                          label: Text(density.label),
                          selected: preferences.gridDensity == density,
                          onSelected: (_) => controller.updatePreferences(
                            controller.preferences.copyWith(
                              gridDensity: density,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '作品网格按屏幕宽度自适应调整列数，密度决定卡片的宽松程度。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    key: const ValueKey('settings_show_post_details'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('显示作品作者与时间'),
                    value: preferences.showPostDetails,
                    onChanged: (value) => controller.updatePreferences(
                      controller.preferences.copyWith(showPostDetails: value),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _SettingsSection(
                title: '本机记录',
                icon: Icons.history_rounded,
                children: [
                  SwitchListTile(
                    key: const ValueKey('settings_record_watch_history'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('记录观看历史'),
                    value: preferences.recordWatchHistory,
                    onChanged: (value) => controller.updatePreferences(
                      controller.preferences.copyWith(
                        recordWatchHistory: value,
                      ),
                    ),
                  ),
                  SwitchListTile(
                    key: const ValueKey('settings_record_search_history'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('记录搜索历史'),
                    value: preferences.recordSearchHistory,
                    onChanged: (value) => controller.updatePreferences(
                      controller.preferences.copyWith(
                        recordSearchHistory: value,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '关闭记录只停止新增，不删除已有观看或搜索历史，也不影响抖音端的记录。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const Divider(height: 32),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      key: const ValueKey('settings_reset_defaults'),
                      onPressed: _resetPreferences,
                      child: const Text('恢复默认设置', textAlign: TextAlign.center),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '恢复启动页、播放设置、主题模式、颜色、字号、网格、作者与时间显示及记录开关；'
                    '不会更改 Cookie、接口、个人资料、收藏或已有历史。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _SettingsSection(
                title: '抖音接口',
                icon: Icons.cloud_outlined,
                children: [
                  Text(
                    controller.connectionLabel,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '抖抖直接请求抖音 Web 接口（aweme/v1/web），启动时建立匿名会话并为每个请求生成 a_bogus 签名。浏览推荐无需登录；评论区等能力需要额外的 Cookie 登录。',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: _baseUrlController,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: '接口地址',
                      hintText: DouyinWebApi.defaultBaseUrl,
                      prefixIcon: Icon(Icons.link_rounded),
                      helperText:
                          '默认直连抖音。Web 端需填写自建代理：转发 /aweme/v1/web/*、'
                          '/ttwid/union/register/、/webid 与 /media?url=（注入抖音 Referer）。',
                      helperMaxLines: 3,
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    _StatusBanner(text: _error!, error: true),
                  ],
                  if (_success != null) ...[
                    const SizedBox(height: 12),
                    _StatusBanner(text: _success!, error: false),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: controller.busy ? null : _connect,
                      icon: controller.busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.wifi_tethering_rounded),
                      label: Text(controller.busy ? '正在测试连接…' : '保存并测试连接'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '匿名接口只提供公开内容的只读能力，可能触发抖音风控。请合理控制请求频率，并遵守平台服务条款。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _SettingsSection(
                title: '账号与 Cookie',
                icon: Icons.cookie_outlined,
                children: [
                  Row(
                    children: [
                      Icon(
                        controller.hasCookie
                            ? Icons.lock_open_rounded
                            : Icons.lock_outline_rounded,
                        size: 20,
                        color: controller.hasCookie
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          controller.hasCookie ? '已使用 Cookie 登录' : '当前为匿名会话',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '扫码登录最省事；也可以从浏览器复制 Cookie。登录后可读取私信、通知、搜索结果，并同步点赞 / 收藏 / 关注。Cookie 仅保存在本机。',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: () => showLoginSheet(context),
                      icon: const Icon(Icons.qr_code_2_rounded, size: 19),
                      label: Text(controller.hasCookie ? '重新扫码登录' : '扫码登录'),
                    ),
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: _cookieController,
                    minLines: 1,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: '抖音 Cookie',
                      hintText: 'ttwid=...; sessionid=...; msToken=...',
                      prefixIcon: Icon(Icons.key_rounded),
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
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final buttonWidth =
                          controller.hasCookie && constraints.maxWidth >= 400
                          ? (constraints.maxWidth - 10) / 2
                          : constraints.maxWidth;
                      return Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          SizedBox(
                            width: buttonWidth,
                            child: FilledButton.icon(
                              onPressed: controller.busy
                                  ? null
                                  : _loginWithCookie,
                              icon: controller.busy
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.login_rounded),
                              label: Text(
                                controller.busy ? '正在验证…' : 'Cookie 登录',
                              ),
                            ),
                          ),
                          if (controller.hasCookie)
                            SizedBox(
                              width: buttonWidth,
                              child: OutlinedButton.icon(
                                onPressed: controller.busy ? null : _logout,
                                icon: const Icon(Icons.logout_rounded),
                                label: const Text('退出登录'),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _SettingsSection(
                title: '使用说明',
                icon: Icons.rocket_launch_outlined,
                children: [
                  Text(
                    '1. Android、iOS 与桌面端可直接连接抖音，无需额外配置。\n'
                    '2. Web 构建受浏览器 CORS 限制，直连会被拦截；自建代理需要转发 /aweme/v1/web/*、/ttwid/union/register/、/webid、/media、/imapi、/live 与 /passport，并在服务端注入匿名 Cookie 与抖音 Referer。\n'
                    '3. 抖音调整签名算法后，需要同步更新 lib/services/douyin_signature.dart。',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final uri = Uri.parse('https://www.douyin.com');
                      if (await canLaunchUrl(uri)) {
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      }
                    },
                    icon: const Icon(Icons.open_in_new_rounded),
                    label: const Text('打开抖音网页版'),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _SettingsSection(
                title: '内容与其他',
                icon: Icons.tune_rounded,
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.refresh_rounded),
                    title: const Text('刷新推荐流'),
                    subtitle: const Text('重新拉取抖音推荐内容'),
                    onTap: () async {
                      await controller.loadFeed(force: true);
                      if (!context.mounted) return;
                      showAppSnackBar(
                        context,
                        controller.feedError ?? '推荐流已刷新',
                      );
                    },
                  ),
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.cleaning_services_outlined),
                    title: const Text('清除本机互动记录'),
                    subtitle: const Text('清空点赞、收藏和关注列表，不影响接口配置'),
                    onTap: () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (dialogContext) => AlertDialog(
                          title: const Text('清除互动记录？'),
                          content: const Text('点赞、收藏与关注记录会从本机删除，此操作无法撤销。'),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, false),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, true),
                              child: const Text('清除'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed != true || !context.mounted) return;
                      await controller.clearInteractions();
                      if (context.mounted) {
                        showAppSnackBar(context, '本机互动记录已清空');
                      }
                    },
                  ),
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.visibility_off_outlined),
                    title: const Text('清除屏蔽记录'),
                    subtitle: Text(
                      controller.hiddenCount == 0
                          ? '当前没有不感兴趣或已屏蔽的作者'
                          : '已屏蔽 ${controller.hiddenPosts.length} 条作品、${controller.hiddenAuthors.length} 位作者',
                    ),
                    enabled: controller.hiddenCount > 0,
                    onTap: () async {
                      await controller.clearHidden();
                      if (context.mounted) {
                        showAppSnackBar(context, '屏蔽记录已清空，推荐流将重新展示');
                      }
                    },
                  ),
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.history_toggle_off_rounded),
                    title: const Text('清除播放进度'),
                    subtitle: Text(
                      controller.progressCount == 0
                          ? '当前没有记住的播放进度'
                          : '已记住 ${controller.progressCount} 条作品的观看位置',
                    ),
                    enabled: controller.progressCount > 0,
                    onTap: () async {
                      await controller.clearAllProgress();
                      if (context.mounted) {
                        showAppSnackBar(context, '播放进度已清空');
                      }
                    },
                  ),
                  const Divider(),
                  const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.verified_user_outlined),
                    title: Text('第三方只读客户端'),
                    subtitle: Text(
                      '抖抖与抖音官方无隶属关系。请遵守内容版权、平台服务条款和当地法律法规，不要向不可信的第三方代理提交私人 Cookie。',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: Text(
                      '抖抖 1.0.0 · Flutter · Material Design 3',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) => Material(
        color: colors.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
          side: BorderSide(color: colors.outlineVariant),
        ),
        child: Padding(
          padding: EdgeInsets.all(constraints.maxWidth >= 600 ? 22 : 16),
          child: DefaultTextStyle.merge(
            style: theme.textTheme.bodyMedium,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                      ),
                      child: Icon(
                        icon,
                        color: colors.onPrimaryContainer,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(title, style: theme.textTheme.titleMedium),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ...children,
              ],
            ),
          ),
        ),
      ),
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
