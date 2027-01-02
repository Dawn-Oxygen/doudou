import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/cookie_parser.dart';
import '../services/douyin_passport.dart';
import '../services/douyin_web_api.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import 'ui_kit.dart';

Future<void> showLoginSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) =>
        const FractionallySizedBox(heightFactor: .92, child: LoginSheet()),
  );
}

class LoginSheet extends StatefulWidget {
  const LoginSheet({super.key});

  @override
  State<LoginSheet> createState() => _LoginSheetState();
}

class _LoginSheetState extends State<LoginSheet> {
  final _cookieController = TextEditingController();
  DouyinPassport? _passport;
  PassportQr? _qr;
  Timer? _pollTimer;
  String? _status;
  String? _error;
  String? _cookieError;
  bool _loadingQr = false;
  bool _polling = false;
  bool _completing = false;
  bool _cookieBusy = false;
  bool _windowBusy = false;
  String? _windowStatus;
  String? _windowError;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _passport ??= DouyinPassport(AppScope.of(context).api);
      _loadQr();
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _passport?.close();
    _cookieController.dispose();
    super.dispose();
  }

  Future<void> _loadQr() async {
    if (_loadingQr || _completing) return;
    final passport = _passport;
    if (passport == null) return;
    _pollTimer?.cancel();
    setState(() {
      _loadingQr = true;
      _error = null;
      _status = '正在获取二维码…';
      _qr = null;
    });
    try {
      final qr = await passport.createQr();
      if (!mounted) return;
      setState(() {
        _qr = qr;
        _loadingQr = false;
        _status = '打开手机抖音 App，扫一扫二维码';
      });
      _schedulePoll();
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingQr = false;
        _error = error.message;
        _status = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingQr = false;
        _error = '二维码获取失败：$error';
        _status = null;
      });
    }
  }

  void _schedulePoll([Duration delay = const Duration(seconds: 2)]) {
    _pollTimer?.cancel();
    _pollTimer = Timer(delay, _poll);
  }

  Future<void> _poll() async {
    final passport = _passport;
    final qr = _qr;
    if (passport == null || qr == null || _polling || _completing) return;
    _polling = true;
    try {
      final result = await passport.check(qr.token);
      if (!mounted) return;
      switch (result.state) {
        case PassportQrState.waiting:
          setState(
            () => _status = result.message.isEmpty ? '等待手机扫码…' : result.message,
          );
          _schedulePoll();
        case PassportQrState.scanned:
          setState(() => _status = result.message);
          _schedulePoll(const Duration(milliseconds: 1600));
        case PassportQrState.expired:
          if (result.qr != null) {
            setState(() {
              _qr = result.qr;
              _status = result.message;
            });
            _schedulePoll();
          } else {
            setState(() {
              _status = result.message;
              _qr = null;
            });
            _schedulePoll(const Duration(seconds: 3));
          }
        case PassportQrState.confirmed:
          await _complete(result.redirectUrl);
      }
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() => _status = error.message);
      _schedulePoll(const Duration(seconds: 4));
    } catch (_) {
      if (!mounted) return;
      setState(() => _status = '等待登录响应…');
      _schedulePoll(const Duration(seconds: 3));
    } finally {
      _polling = false;
    }
  }

  Future<void> _complete(String redirectUrl) async {
    final passport = _passport;
    if (passport == null || _completing) return;
    _completing = true;
    _pollTimer?.cancel();
    setState(() => _status = '已确认，正在获取登录状态…');
    try {
      final cookie = await passport.complete(redirectUrl);
      if (!mounted) return;
      final controller = AppScope.of(context);
      final label = await controller.loginWithCookie(cookie);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(SnackBar(content: Text('登录成功 · $label')));
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _status = null;
        _error = error.message;
        _completing = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _status = null;
        _error = '登录完成失败：$error';
        _completing = false;
      });
    }
  }

  /// 读取剪贴板并提取 Cookie；[auto] 为 true 时不打扰用户（进入标签页自动尝试）。
  Future<void> _pasteFromClipboard({bool auto = false}) async {
    String? raw;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      raw = data?.text;
    } catch (_) {
      if (!auto && mounted) {
        setState(() => _cookieError = '无法读取剪贴板，请手动粘贴');
      }
      return;
    }
    final parsed = extractCookie(raw ?? '');
    if (!mounted) return;
    if (parsed == null) {
      if (!auto) setState(() => _cookieError = '剪贴板里没有可识别的 Cookie');
      return;
    }
    setState(() {
      _cookieController.text = parsed;
      _cookieError = null;
    });
  }

  Future<void> _loginWithCookie() async {
    final cookie = extractCookie(_cookieController.text);
    if (cookie == null) {
      setState(() => _cookieError = '未识别到 Cookie，请粘贴包含 sessionid 的内容');
      return;
    }
    _cookieController.text = cookie;
    setState(() {
      _cookieBusy = true;
      _cookieError = null;
    });
    try {
      final controller = AppScope.of(context);
      final label = await controller.loginWithCookie(cookie);
      if (!mounted) return;
      _cookieController.clear();
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(SnackBar(content: Text('登录成功 · $label')));
    } on DouyinApiException catch (error) {
      if (mounted) {
        setState(() {
          _cookieError = error.message;
          _cookieBusy = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _cookieError = 'Cookie 验证失败，请检查内容与网络';
          _cookieBusy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('登录抖音', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 6),
              Text(
                controller.hasCookie
                    ? '当前已登录。重新登录会替换本机保存的 Cookie。'
                    : '登录后可使用私信、搜索、评论与账号同步能力。',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('扫码登录')),
                  ButtonSegment(value: 1, label: Text('Cookie')),
                  ButtonSegment(value: 2, label: Text('抖音窗口')),
                ],
                selected: {_tab},
                showSelectedIcon: false,
                onSelectionChanged: (value) {
                  setState(() => _tab = value.first);
                  if (value.first == 1 &&
                      _cookieController.text.trim().isEmpty) {
                    unawaited(_pasteFromClipboard(auto: true));
                  }
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: IndexedStack(
            index: _tab,
            children: [
              _buildQr(colors),
              _buildCookie(colors),
              _buildWindow(colors),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildQr(ColorScheme colors) {
    final qr = _qr;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
      child: Column(
        children: [
          SurfaceCard(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                AnimatedSwitcher(
                  duration: AppTheme.normal,
                  child: SizedBox(
                    key: ValueKey(qr?.token ?? 'empty'),
                    width: 220,
                    height: 220,
                    child: qr == null
                        ? Center(
                            child: _loadingQr
                                ? const CircularProgressIndicator()
                                : Icon(
                                    Icons.qr_code_2_rounded,
                                    size: 74,
                                    color: colors.onSurfaceVariant,
                                  ),
                          )
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(
                              AppTheme.radiusLarge,
                            ),
                            child: Image.memory(
                              qr.imageBytes,
                              fit: BoxFit.contain,
                              gaplessPlayback: true,
                              filterQuality: FilterQuality.none,
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 16),
                AnimatedSwitcher(
                  duration: AppTheme.fast,
                  child: Text(
                    _status ?? '打开手机抖音 App 扫码',
                    key: ValueKey(_status),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: _error == null
                          ? colors.onSurfaceVariant
                          : colors.error,
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.error),
                  ),
                ],
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: _loadingQr || _completing ? null : _loadQr,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('刷新二维码'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _tab = 1),
                      icon: const Icon(Icons.content_paste_rounded),
                      label: const Text('粘贴 Cookie'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _HintRow(
            icon: Icons.phone_android_rounded,
            text: '扫码必须使用另一台已登录抖音的手机；截图后在相册选图不会被识别。',
          ),
          const SizedBox(height: 10),
          _HintRow(
            icon: Icons.lock_outline_rounded,
            text: '登录 Cookie 只保存在本机，抖抖不会上传到任何第三方服务器。',
          ),
        ],
      ),
    );
  }

  bool _usesInAppWeb() {
    final bridge = AppScope.of(context).inAppPageBridge;
    return bridge != null && bridge.isSupported;
  }

  Future<void> _openDouyinWindow() async {
    final controller = AppScope.of(context);
    if (_usesInAppWeb()) {
      setState(() {
        _windowBusy = true;
        _windowError = null;
        _windowStatus = '正在打开内置抖音网页…';
      });
      try {
        final completed = await controller.openInAppWebLogin();
        if (!mounted) return;
        final loggedIn = controller.hasCookie;
        if (completed && loggedIn) {
          final messenger = ScaffoldMessenger.of(context);
          Navigator.pop(context);
          messenger.showSnackBar(
            const SnackBar(content: Text('内置抖音网页登录态已同步保存')),
          );
          return;
        }
        setState(() {
          _windowBusy = false;
          _windowError = null;
          if (loggedIn) {
            _windowStatus = '内置抖音网页登录态已同步保存。';
          } else if (completed) {
            _windowStatus = '已关闭内置网页；未检测到登录凭证，可重新打开完成登录。';
          } else {
            _windowStatus = '已关闭内置抖音网页窗口。';
          }
        });
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _windowBusy = false;
          _windowStatus = null;
          _windowError = '打开内置抖音网页失败：$error';
        });
      }
      return;
    }
    setState(() {
      _windowBusy = true;
      _windowError = null;
      _windowStatus = '正在启动本机抖音窗口…';
    });
    try {
      final opened = await controller.openDouyinWindow();
      if (!mounted) return;
      setState(() {
        _windowBusy = false;
        if (opened) {
          _windowStatus = '请在已打开的抖音窗口中扫码登录，完成后点击「同步窗口登录态」。';
        } else {
          _windowError = '未能拉起本机抖音窗口：需使用项目自带 Web 服务在本机运行，且已安装 Edge 或 Chrome。';
          _windowStatus = null;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _windowBusy = false;
        _windowError = '启动抖音窗口失败，请稍后重试或改用扫码登录。';
        _windowStatus = null;
      });
    }
  }

  Future<void> _syncWindowLogin() async {
    setState(() {
      _windowBusy = true;
      _windowError = null;
      _windowStatus = '正在读取窗口登录态并校验…';
    });
    try {
      final controller = AppScope.of(context);
      final label = await controller.syncLoginFromDouyinWindow();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(SnackBar(content: Text('登录成功 · $label')));
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _windowBusy = false;
        _windowStatus = null;
        _windowError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _windowBusy = false;
        _windowStatus = null;
        _windowError = '同步窗口登录态失败，请确认已在窗口内完成登录后重试。';
      });
    }
  }

  Widget _buildWindow(ColorScheme colors) {
    final controller = AppScope.of(context);
    final inApp = _usesInAppWeb();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      inApp
                          ? Icons.phone_iphone_rounded
                          : Icons.verified_user_outlined,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        inApp ? 'App 内置抖音网页（推荐）' : '抖音官方窗口（最防风控）',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  inApp
                      ? '在 App 内置的抖音官方页面里扫码登录或完成滑块验证；完成后点击右上角「完成」，登录 Cookie 会自动同步保存。点赞、收藏、评论、私信和直播发言都使用这一登录态。'
                      : '在宿主机 Edge / Chrome 里打开官方抖音页面扫码登录。点赞、收藏、关注以及风控时的读取回退都在该窗口内由抖音官方安全组件完成签名，登录态最稳定。',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colors.onSurfaceVariant, height: 1.5),
                ),
                if (_windowStatus != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _windowStatus!,
                    key: const ValueKey('login_window_status'),
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.primary),
                  ),
                ],
                if (_windowError != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _windowError!,
                    key: const ValueKey('login_window_error'),
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.error),
                  ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const ValueKey('login_window_open'),
                    onPressed: _windowBusy ? null : _openDouyinWindow,
                    icon: Icon(
                      inApp ? Icons.public_rounded : Icons.open_in_new_rounded,
                    ),
                    label: Text(
                      _windowBusy
                          ? '正在处理…'
                          : inApp
                          ? (controller.hasCookie
                                ? '打开内置抖音网页'
                                : '1. 打开内置抖音网页扫码登录')
                          : '1. 打开抖音窗口扫码',
                    ),
                  ),
                ),
                if (!inApp) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: _windowBusy ? null : _syncWindowLogin,
                      icon: const Icon(Icons.sync_rounded),
                      label: const Text('2. 同步窗口登录态'),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          if (inApp) ...[
            const _HintRow(
              icon: Icons.info_outline_rounded,
              text: '手机端已改为 App 内置网页，无需在电脑上运行 Edge / Chrome 窗口；桌面浏览器窗口仅用于 Web 预览版。',
            ),
            const SizedBox(height: 10),
            const _HintRow(
              icon: Icons.lock_outline_rounded,
              text: '登录 Cookie 只保存在本机，内置网页关闭后会自动把登录态同步给抖抖。',
            ),
          ] else ...[
            const _HintRow(
              icon: Icons.info_outline_rounded,
              text: '抖音窗口由本机 Web 预览服务（tool/preview_server.js）启动；手机或其他电脑通过局域网访问时，窗口会开在运行该服务的那台电脑上。',
            ),
            const SizedBox(height: 10),
            const _HintRow(
              icon: Icons.shield_outlined,
              text: 'Cookie 只在你本机窗口与抖抖之间同步，不会上传到第三方服务器。',
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCookie(ColorScheme colors) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.cookie_outlined, color: colors.primary),
                    const SizedBox(width: 8),
                    Text(
                      '浏览器 Cookie',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '在电脑浏览器打开 douyin.com 并登录，复制 Cookie、请求头、cURL '
                  '或插件导出的 JSON 均可；粘贴后会自动提取 sessionid 等内容。',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colors.onSurfaceVariant, height: 1.5),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _cookieController,
                  minLines: 4,
                  maxLines: 8,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(height: 1.5),
                  decoration: InputDecoration(
                    hintText: '粘贴 Cookie / 请求头 / cURL / 插件 JSON',
                    errorText: _cookieError,
                    prefixIcon: const Padding(
                      padding: EdgeInsets.only(bottom: 58),
                      child: Icon(Icons.key_rounded),
                    ),
                    suffixIcon: IconButton(
                      onPressed: _pasteFromClipboard,
                      icon: const Icon(Icons.content_paste_rounded),
                      tooltip: '从剪贴板粘贴',
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _cookieBusy ? null : _loginWithCookie,
                    icon: _cookieBusy
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.onPrimary,
                            ),
                          )
                        : const Icon(Icons.login_rounded),
                    label: Text(_cookieBusy ? '正在验证…' : '使用 Cookie 登录'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _HintRow(
            icon: Icons.shield_outlined,
            text: 'Cookie 等同于账号登录凭证，请勿发给他人；退出登录后本机记录会被清除。',
          ),
        ],
      ),
    );
  }
}

class _HintRow extends StatelessWidget {
  const _HintRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: colors.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(height: 1.5, color: colors.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}
