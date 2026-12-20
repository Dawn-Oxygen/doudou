import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../models/danmaku.dart';
import '../models/im_models.dart';
import '../models/live_room.dart';
import '../models/remote_collection.dart';
import '../models/topic_info.dart';
import '../models/trending_board.dart';
import '../models/video_post.dart';
import 'douyin_signature.dart';

class DouyinApiException implements Exception {
  const DouyinApiException(this.code, this.message, {this.retryAfter});

  final String code;
  final String message;
  final int? retryAfter;

  @override
  String toString() => message;
}

class CommentPage {
  const CommentPage({
    required this.items,
    required this.cursor,
    required this.hasMore,
  });

  final List<PostComment> items;
  final String? cursor;
  final bool hasMore;
}

class VideoPage {
  const VideoPage({
    required this.items,
    required this.cursor,
    required this.hasMore,
    this.searchId = '',
    this.backtrace = '',
  });

  final List<VideoPost> items;
  final String? cursor;
  final bool hasMore;

  /// 搜索接口下发的翻页票据；后续页必须原样带回。
  final String searchId;
  final String backtrace;
}

class _CachedSearchPage {
  const _CachedSearchPage(this.page, this.at);

  final VideoPage page;
  final DateTime at;
}

class AuthorPage {
  const AuthorPage({
    required this.items,
    required this.cursor,
    required this.hasMore,
  });

  final List<VideoAuthor> items;
  final String? cursor;
  final bool hasMore;
}

class RemoteCollectionPage {
  const RemoteCollectionPage({
    required this.items,
    required this.cursor,
    required this.hasMore,
  });

  final List<RemoteCollection> items;
  final String? cursor;
  final bool hasMore;
}

/// 直接访问抖音 Web 端 `aweme/v1/web` 接口。
///
/// 通过 ttwid / msToken / webid 建立匿名会话，并为每个请求生成
/// `a_bogus` 签名；不需要登录、API Key 或第三方服务端。
class DouyinWebApi {
  DouyinWebApi({http.Client? client, DouyinSigner? signer, String? userAgent})
    : _client = client ?? http.Client(),
      _signer = signer ?? DouyinSigner(),
      _userAgent = userAgent ?? defaultUserAgent;

  static const defaultBaseUrl = 'https://www.douyin.com';
  static const defaultUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static const _ttwidRegisterUrl =
      'https://ttwid.bytedance.com/ttwid/union/register/';
  static const _webidUrl =
      'https://mcs.zijieapi.com/webid?aid=6383&sdk_version=5.1.18_zip'
      '&device_platform=web';

  /// 与 Windows / Chrome 131 的 UA 保持一致的公共参数。
  ///
  /// 写接口与搜索会对参数指纹和 UA 做一致性校验，版本号、屏幕尺寸、
  /// 核心数等字段必须成套使用，不能混搭不同客户端版本。
  static const _commonParams = <String, String>{
    'device_platform': 'webapp',
    'aid': '6383',
    'channel': 'channel_pc_web',
    'pc_client_type': '1',
    'version_code': '190500',
    'version_name': '19.5.0',
    'cookie_enabled': 'true',
    'screen_width': '1536',
    'screen_height': '864',
    'browser_language': 'zh-CN',
    'browser_platform': 'Win32',
    'browser_name': 'Chrome',
    'browser_version': '131.0.0.0',
    'browser_online': 'true',
    'engine_name': 'Blink',
    'engine_version': '131.0.0.0',
    'os_name': 'Windows',
    'os_version': '10',
    'cpu_core_num': '16',
    'device_memory': '8',
    'platform': 'PC',
    'downlink': '10',
    'effective_type': '4g',
    'round_trip_time': '50',
  };

  static final Random _random = Random();

  final http.Client _client;
  final DouyinSigner _signer;
  final String _userAgent;
  final Map<String, String> _cookies = {};
  final Map<String, String> _userCookies = {};
  String _userCookieRaw = '';
  String _baseUrl = defaultBaseUrl;
  String _webid = '';
  bool _sessionReady = false;
  Future<void>? _sessionTask;
  final Map<String, String> _uidCache = {};

  String get baseUrl => _baseUrl;
  bool get isDefaultBase => _baseUrl == defaultBaseUrl;
  bool get isWebOrigin {
    if (!kIsWeb) return false;
    final origin = Uri.base.origin;
    return origin != 'null' && _baseUrl == origin;
  }

  bool get hasSession => _sessionReady;
  bool get hasUserCookie => _userCookies.isNotEmpty;
  String get userCookie => _userCookieRaw;
  String get userAgent => _userAgent;

  /// 当前会话的完整 Cookie（含 ttwid / msToken / s_v_web_id），供 passport / IM 复用。
  String get sessionCookie => _cookies.entries
      .where((entry) => entry.value.isNotEmpty)
      .map((entry) => '${entry.key}=${entry.value}')
      .join('; ');
  String get msToken => _cookies['msToken'] ?? '';
  String get verifyFp => _cookies['s_v_web_id'] ?? '';

  /// 私信、直播与扫码登录在 Web 端都要经同源代理转发，才能避开 CORS 与 Cookie 域限制。
  bool get usesSameOriginProxy => kIsWeb && !isDefaultBase;
  String get imOrigin =>
      usesSameOriginProxy ? '$_baseUrl/imapi' : 'https://imapi.douyin.com';
  String get liveOrigin =>
      usesSameOriginProxy ? '$_baseUrl/live' : 'https://live.douyin.com';
  String get passportOrigin =>
      usesSameOriginProxy ? _baseUrl : 'https://www.douyin.com';

  /// 使用用户从浏览器复制的 Cookie 建立会话，可获得评论区等登录态能力。
  void setUserCookie(String cookie) {
    final parsed = <String, String>{};
    for (final part in cookie.split(';')) {
      final index = part.indexOf('=');
      if (index <= 0) continue;
      final key = part.substring(0, index).trim();
      final value = part.substring(index + 1).trim();
      if (key.isEmpty || value.isEmpty) continue;
      parsed[key] = value;
    }
    if (parsed.isEmpty) {
      throw const DouyinApiException(
        'INVALID_COOKIE',
        'Cookie 格式不正确，请粘贴浏览器中 www.douyin.com 的完整 Cookie',
      );
    }
    _userCookies
      ..clear()
      ..addAll(parsed);
    _userCookieRaw = cookie.trim();
    _resetSession();
  }

  void clearUserCookie() {
    if (_userCookies.isEmpty && _userCookieRaw.isEmpty) return;
    _userCookies.clear();
    _userCookieRaw = '';
    _resetSession();
  }

  void _resetSession() {
    _sessionReady = false;
    _sessionTask = null;
    _cookies.clear();
    _webid = '';
  }

  /// 浏览器无法为媒体请求设置 Referer，Web 端经代理转发才能播放。
  String playbackUrl(String url, {bool viaProxy = false}) {
    if (!viaProxy || isDefaultBase || url.isEmpty) return url;
    if (url.startsWith('$_baseUrl/')) return url;
    return '$_baseUrl/media?url=${Uri.encodeComponent(url)}';
  }

  void configure({required String baseUrl}) {
    var normalized = baseUrl.trim();
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    if (normalized.isEmpty) normalized = defaultBaseUrl;
    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        !uri.hasScheme ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty) {
      throw const DouyinApiException('INVALID_URL', '请输入有效的 HTTP(S) 接口地址');
    }
    if (normalized == _baseUrl) return;
    _baseUrl = normalized;
    _resetSession();
  }

  Uri get _ttwidUri => isDefaultBase
      ? Uri.parse(_ttwidRegisterUrl)
      : Uri.parse('$_baseUrl/ttwid/union/register/');

  Uri get _webidUri => Uri.parse(
    isDefaultBase
        ? _webidUrl
        : '$_baseUrl/webid?aid=6383&sdk_version=5.1.18_zip'
              '&device_platform=web',
  );

  /// 启动时提前建立匿名会话，缩短首屏推荐等待时间。
  Future<void> warmUp() => _ensureSession();

  Future<String> checkConnection() async {
    final page = await fetchFeed(count: 2);
    if (page.items.isEmpty) {
      throw const DouyinApiException('EMPTY_FEED', '匿名会话已建立，但抖音没有返回推荐内容，请稍后重试');
    }
    return '匿名会话可用 · 已获取 ${page.items.length} 条推荐';
  }

  /// 评论区对匿名会话返回空响应，用它验证 Cookie 是否真正生效。
  Future<String> checkLogin() async {
    if (!hasUserCookie) {
      throw const DouyinApiException('INVALID_COOKIE', '请先填写抖音 Cookie');
    }
    final page = await fetchFeed(count: 6);
    if (page.items.isEmpty) {
      throw const DouyinApiException('EMPTY_FEED', '登录后仍没有返回推荐内容');
    }
    final target = page.items.firstWhere(
      (post) => post.commentCount > 0,
      orElse: () => page.items.first,
    );
    try {
      final comments = await fetchComments(target);
      return 'Cookie 已生效 · 可读取评论区（${comments.items.length} 条）';
    } catch (_) {
      // 评论区可能触发独立风控，推荐流正常即视为登录成功。
      return 'Cookie 已生效 · 登录成功';
    }
  }

  Future<VideoPage> fetchFeed({int count = 12}) async {
    final data = await _get('/aweme/v1/web/tab/feed/', {
      'count': '$count',
      'refresh_index': '1',
      'video_type_select': '1',
    });
    return VideoPage(
      items: _postsFrom(data),
      cursor: null,
      hasMore: data['has_more'] == true || _int(data['has_more']) == 1,
    );
  }

  /// 综合搜索作品，翻页使用 offset 游标。
  ///
  /// 按 douyin-tv 的实测口径：`general/search/single` + `aweme_general`
  /// + `normal_search` 最稳；首屏带筛选配置，翻页原样带回 `search_id`
  /// 与 `backtrace`。搜索是风控最敏感的接口，命中风控时熔断冷却，
  /// 不再混打 `search/item`（该垂类接口极易弹滑块）。
  /// [sortType] 0 综合 / 1 最多点赞 / 2 最新；[publishTime] 0 不限 / 1 一天内 / 7 一周内 / 180 半年内。
  Future<VideoPage> searchVideos(
    String keyword, {
    String? cursor,
    int count = 20,
    int sortType = 0,
    int publishTime = 0,
    String searchChannel = 'aweme_general',
    String searchId = '',
    String backtrace = '',
  }) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) {
      return const VideoPage(items: [], cursor: null, hasMore: false);
    }
    final offset = cursor ?? '0';
    final cacheKey =
        '${hasUserCookie ? 'u' : 'g'}:$trimmed|$offset|$searchChannel'
        '|$sortType|$publishTime|$searchId';
    final cached = _searchCache[cacheKey];
    if (cached != null &&
        DateTime.now().difference(cached.at) < const Duration(minutes: 10)) {
      return cached.page;
    }
    await _ensureSession();
    await _throttleSearch();
    final hasFilter = sortType != 0 || publishTime != 0;
    final uifid =
        _cookies['UIFID'] ??
        _cookies['UIFID_TEMP'] ??
        _userCookies['UIFID'] ??
        _userCookies['UIFID_TEMP'] ??
        '';
    final verifyFp = _ensureVerifyFp();
    final params = <String, String>{
      'keyword': trimmed,
      'offset': offset,
      'count': '$count',
      'search_channel': searchChannel,
      'search_source': 'normal_search',
      'query_correct_type': '1',
      'is_filter_search': hasFilter ? '1' : '0',
      'sort_type': '$sortType',
      'publish_time': '$publishTime',
      'filter_duration': '0',
      'enable_history': '1',
      'from_group_id': '',
      'need_filter_settings': offset == '0' ? '1' : '0',
      'list_type': 'single',
      'disable_rs': '0',
      if (searchChannel == 'aweme_general')
        'pc_search_top_1_params': '{"enable_ai_search_top_1":1}',
      if (uifid.isNotEmpty) 'uifid': uifid,
      if (verifyFp.isNotEmpty) 'verifyFp': verifyFp,
      if (verifyFp.isNotEmpty) 'fp': verifyFp,
      if (searchId.isNotEmpty) 'search_id': searchId,
      if (backtrace.isNotEmpty) 'backtrace': backtrace,
    };

    final data = await _searchGet(
      '/aweme/v1/web/general/search/single/',
      params,
      referer:
          'https://www.douyin.com/search/${Uri.encodeComponent(trimmed)}'
          '?type=general',
    );
    if (_isVerifyCheck(data)) {
      _enterSearchCooldown();
      throw _verifyCheckError();
    }
    final page = _parseSearchPage(data, offset);
    if (page.items.isNotEmpty) {
      _searchBlockStreak = 0;
      if (_searchCache.length >= 24) {
        _searchCache.remove(_searchCache.keys.first);
      }
      _searchCache[cacheKey] = _CachedSearchPage(page, DateTime.now());
    }
    return page;
  }

  DouyinApiException _verifyCheckError() => const DouyinApiException(
    'VERIFY_CHECK',
    '抖音要求搜索人机验证：请点击「去抖音网页验证」完成验证后再重试',
  );

  /// 搜索专用请求：把空响应、HTTP 403 与滑块头都视为风控，而不是登录问题。
  Future<Map<String, dynamic>> _searchGet(
    String path,
    Map<String, String> params, {
    String? referer,
  }) async {
    try {
      return await _get(path, params, referer: referer, riskAware: true);
    } on DouyinApiException catch (error) {
      if (error.code == 'VERIFY_CHECK') _enterSearchCooldown();
      rethrow;
    }
  }

  DateTime? _searchLastAt;
  DateTime? _searchBlockedUntil;
  int _searchBlockStreak = 0;
  final Map<String, _CachedSearchPage> _searchCache = {};

  /// 风控冷却：60 → 120 → 180 秒；游客态同时轮换指纹，避免继续绑定旧滑块。
  void _enterSearchCooldown() {
    _searchBlockStreak = (_searchBlockStreak + 1).clamp(1, 3);
    _searchBlockedUntil = DateTime.now().add(
      Duration(seconds: 60 * _searchBlockStreak),
    );
    if (!hasUserCookie) {
      _cookies['s_v_web_id'] = _randomVerifyFp();
    }
  }

  /// 两次搜索至少间隔 3 秒，并加入随机抖动；冷却期内直接拒绝。
  Future<void> _throttleSearch() async {
    final now = DateTime.now();
    final blocked = _searchBlockedUntil;
    if (blocked != null && now.isBefore(blocked)) {
      final seconds = blocked.difference(now).inSeconds.clamp(1, 180);
      throw DouyinApiException(
        'SEARCH_COOLDOWN',
        '搜索验证冷却中，请 $seconds 秒后再试',
        retryAfter: seconds,
      );
    }
    final last = _searchLastAt;
    if (last != null) {
      final gap =
          const Duration(milliseconds: 3000) +
          Duration(milliseconds: _random.nextInt(900));
      final wait = gap - now.difference(last);
      if (wait > Duration.zero) await Future<void>.delayed(wait);
    }
    _searchLastAt = DateTime.now();
  }

  bool _isVerifyCheck(Map<String, dynamic> data) {
    final status = _int(data['status_code']);
    if (status == 8 || status == 2154 || status == 10000) return true;
    final info = data['search_nil_info'];
    if (info is! Map) return false;
    const riskyTypes = {
      'verify_check',
      'verify_code',
      'risk_control',
      'captcha',
    };
    return riskyTypes.contains('${info['search_nil_type'] ?? ''}') ||
        '${info['search_nil_item'] ?? ''}' == 'verify_check';
  }

  VideoPage _parseSearchPage(Map<String, dynamic> data, String offset) {
    final posts = <VideoPost>[];
    final seen = <String>{};
    void collect(Object? rows) {
      if (rows is! List) return;
      for (final row in rows) {
        if (row is! Map<String, dynamic>) continue;
        final post = VideoPost.tryParse(
          row['aweme_info'] ?? row['aweme'] ?? row,
        );
        if (post == null || post.id.isEmpty) continue;
        if (seen.add(post.id)) posts.add(post);
      }
    }

    for (final key in ['data', 'search_item_list', 'aweme_list', 'data_list']) {
      collect(data[key]);
    }
    // 兼容 data 为 {data_list: [...], cursor, has_more} 的旧结构。
    final nested = data['data'];
    if (nested is Map<String, dynamic>) {
      collect(nested['data_list']);
      collect(nested['data']);
    }
    final biz = data['business_config'];
    final nextPage = biz is Map<String, dynamic> ? biz['next_page'] : null;
    final meta = nextPage is Map<String, dynamic> ? nextPage : null;
    final nestedMeta = nested is Map<String, dynamic> ? nested : null;
    final start = int.tryParse(offset) ?? 0;
    final reported = _int(
      meta?['cursor'] ??
          meta?['offset'] ??
          data['cursor'] ??
          nestedMeta?['cursor'],
    );
    final hasMore = _int(
      meta?['has_more'] ??
          (biz is Map ? biz['has_more'] : null) ??
          data['has_more'] ??
          nestedMeta?['has_more'],
    );
    final logPb = data['log_pb'];
    final extra = data['extra'];
    final searchId = _text(
      meta?['search_id'] ??
          (logPb is Map ? logPb['impr_id'] : null) ??
          (extra is Map ? extra['logid'] : null),
    );
    final backtrace = _text(meta?['backtrace']);
    return VideoPage(
      items: posts,
      cursor: posts.isEmpty
          ? null
          : '${reported > 0 ? reported : start + posts.length}',
      hasMore: hasMore == 1,
      searchId: searchId,
      backtrace: backtrace,
    );
  }

  /// 搜索用户主页；需要登录 Cookie。
  Future<List<VideoAuthor>> searchUsers(
    String keyword, {
    String? cursor,
    int count = 20,
  }) async {
    _requireLogin('搜索用户');
    await _throttleSearch();
    final data = await _searchGet('/aweme/v1/web/search/item/', {
      'keyword': keyword.trim(),
      'offset': cursor ?? '0',
      'count': '$count',
      'search_channel': 'aweme_user_web',
      'search_source': 'normal_search',
      'query_correct_type': '1',
      'is_filter_search': '0',
    });
    if (_isVerifyCheck(data)) {
      _enterSearchCooldown();
      throw _verifyCheckError();
    }
    final rows = data['user_list'];
    if (rows is! List) return const [];
    final seen = <String>{};
    final users = <VideoAuthor>[];
    for (final row in rows) {
      if (row is! Map<String, dynamic>) continue;
      final info = _map(row['user_info'] ?? row['user']);
      final author = VideoAuthor.fromDouyin(
        info.isEmpty ? row : (info['user'] is Map ? _map(info['user']) : info),
      );
      if (author.id.isEmpty || !seen.add(author.id)) continue;
      users.add(author);
    }
    return users;
  }

  /// 搜索直播间；需要登录 Cookie。
  Future<List<LiveRoom>> searchLive(
    String keyword, {
    String? cursor,
    int count = 20,
  }) async {
    _requireLogin('搜索直播');
    await _throttleSearch();
    final data = await _searchGet('/aweme/v1/web/search/item/', {
      'keyword': keyword.trim(),
      'offset': cursor ?? '0',
      'count': '$count',
      'search_channel': 'aweme_live',
      'search_source': 'normal_search',
      'query_correct_type': '1',
      'is_filter_search': '0',
    });
    if (_isVerifyCheck(data)) {
      _enterSearchCooldown();
      throw _verifyCheckError();
    }
    final candidates = <Object?>[
      data['data'],
      data['live_list'],
      data['lives'],
      data['search_item_list'],
    ];
    final seen = <String>{};
    final rooms = <LiveRoom>[];
    void collect(Object? raw) {
      if (raw is List) {
        for (final row in raw) {
          collect(row);
        }
        return;
      }
      if (raw is! Map<String, dynamic>) return;
      if (raw['lives'] is List) {
        collect(raw['lives']);
        return;
      }
      final source = _map(raw['live_info'] ?? raw['data'] ?? raw);
      final room = LiveRoom.fromJson(source.isEmpty ? raw : source);
      if (room.isUsable && seen.add(room.id)) rooms.add(room);
    }

    for (final candidate in candidates) {
      collect(candidate);
    }
    return rooms;
  }

  /// 通知中心。
  ///
  /// [group] 取抖音真实的 `notice_group`：700 全部 / 401 粉丝 / 601 @我 /
  /// 2 评论 / 3 点赞 / 520 弹幕。默认读取全部。
  Future<List<DouyinNotice>> fetchNotices({int group = 700}) async {
    _requireLogin('读取通知');
    final data = await _get('/aweme/v1/web/notice/', {
      'is_new_notice': '1',
      'is_mark_read': '0',
      'count': '20',
      'notice_group': '$group',
      'min_time': '0',
      'max_time': '0',
    });
    final raw = data['notice_list_v2'] ?? data['notice_list'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(DouyinNotice.fromJson)
        .where((notice) => notice.id.isNotEmpty)
        .toList(growable: false);
  }

  /// 点赞 / 取消点赞。写操作需要登录 Cookie，并通过新版 a_bogus 签名。
  ///
  /// 网页端写接口的 query 只放公共参数、业务参数放表单；同时带
  /// `x-secsdk-csrf-token: DOWNGRADE` 标记绕过页面脚本的 CSRF 校验。
  Future<void> likePost(String awemeId, bool like) async {
    _requireLogin('点赞');
    if (like) {
      await _post(
        '/aweme/v1/web/commit/item/digg/',
        const {},
        form: {'aweme_id': awemeId, 'item_type': '0', 'type': '1'},
        write: true,
      );
      return;
    }
    try {
      await _post(
        '/aweme/v1/web/cancel/item/digg/multi/',
        const {},
        form: {'aweme_ids': awemeId, 'item_type_map': '{"$awemeId":0}'},
        write: true,
      );
    } on DouyinApiException {
      // 少数账号仍走旧版 digg 接口传 type=0 取消点赞，作为兜底再试一次。
      await _post(
        '/aweme/v1/web/commit/item/digg/',
        const {},
        form: {'aweme_id': awemeId, 'item_type': '0', 'type': '0'},
        write: true,
      );
    }
  }

  /// 收藏 / 取消收藏。
  ///
  /// 与网页端一致：业务参数放在 query，请求体留空；首选
  /// `commit/item/collect/`，失败时回退到 `aweme/collect/`。
  Future<void> collectPost(String awemeId, bool collect) async {
    _requireLogin('收藏');
    final action = collect ? '1' : '0';
    DouyinApiException? lastError;
    for (final path in const [
      '/aweme/v1/web/commit/item/collect/',
      '/aweme/v1/web/aweme/collect/',
    ]) {
      try {
        await _request(
          'POST',
          path,
          {'aweme_id': awemeId, 'action': action},
          write: true,
        );
        return;
      } on DouyinApiException catch (error) {
        lastError = error;
      }
    }
    throw lastError ??
        const DouyinApiException('COLLECT_FAILED', '收藏操作失败，请稍后重试');
  }

  /// 解析作者的数字 user_id；关注接口只接受 user_id，不接受 sec_uid。
  Future<String> _resolveUserId(String secUid) async {
    if (secUid.isEmpty) return '';
    final cached = _uidCache[secUid];
    if (cached != null && cached.isNotEmpty) return cached;
    try {
      final data = await _get('/aweme/v1/web/user/profile/other/', {
        'sec_user_id': secUid,
        'publish_video_strategy_type': '2',
        'personal_center_strategy': '1',
      });
      final user = _map(data['user'] ?? data['user_info']);
      final uid = _text(
        user['uid'] ?? user['user_id'] ?? data['uid'] ?? data['user_id'],
      );
      if (uid.isNotEmpty) _uidCache[secUid] = uid;
      return uid;
    } on DouyinApiException {
      return '';
    }
  }

  /// 关注 / 取关作者。
  Future<void> followAuthor(String userId, String secUid, bool follow) async {
    _requireLogin('关注');
    var uid = userId.trim();
    if (uid.isEmpty) uid = await _resolveUserId(secUid);
    if (uid.isEmpty) {
      throw const DouyinApiException(
        'FOLLOW_TARGET_MISSING',
        '没有获取到对方用户 ID，暂时无法关注',
      );
    }
    await _post(
      '/aweme/v1/web/commit/follow/user/',
      const {},
      form: {'user_id': uid, 'type': follow ? '1' : '0'},
      write: true,
    );
  }

  /// 发表评论或回复，返回服务端回执里的评论。
  Future<PostComment?> publishComment(
    String awemeId,
    String text, {
    String? replyId,
    String? replyToReplyId,
  }) async {
    _requireLogin('发表评论');
    final fp = _ensureVerifyFp();
    final data = await _post(
      '/aweme/v1/web/comment/publish/',
      {
        'verifyFp': fp,
        'fp': fp,
        'app_name': 'aweme',
        'enter_from': 'video_detail',
        'previous_page': 'video_detail',
      },
      write: true,
      form: {
        'aweme_id': awemeId,
        'text': text,
        'text_extra': '[]',
        'comment_send_celltime': '0',
        'comment_video_celltime': '0',
        if (replyId != null && replyId.isNotEmpty && replyId != '0') ...{
          'reply_id': replyId,
          'reply_to_reply_id': replyToReplyId == null || replyToReplyId.isEmpty
              ? '0'
              : replyToReplyId,
        },
      },
    );
    final comment = data['comment'];
    return comment is Map<String, dynamic>
        ? PostComment.fromDouyin(comment)
        : null;
  }

  void _requireLogin(String action) {
    if (!hasUserCookie) {
      throw DouyinApiException('LOGIN_REQUIRED', '$action需要先登录 Cookie');
    }
  }

  String _ensureVerifyFp() {
    final existing = _cookies['s_v_web_id'];
    if (existing != null && existing.isNotEmpty) return existing;
    final value = _randomVerifyFp();
    _cookies['s_v_web_id'] = value;
    return value;
  }

  /// 关注视频流需要登录态 Cookie，接口同时返回翻页游标。
  Future<VideoPage> fetchFollowingFeed({String? cursor, int count = 12}) async {
    if (!hasUserCookie) {
      throw const DouyinApiException('LOGIN_REQUIRED', '关注视频流需要先登录 Cookie');
    }
    final data = await _get('/aweme/v1/web/follow/feed/', {
      'count': '$count',
      'max_cursor': cursor ?? '0',
      'min_cursor': '0',
      'refresh_index': '1',
      'group_id': '0',
      'video_type_select': '1',
    });
    return VideoPage(
      items: _postsFrom(data),
      cursor: _cursorOf(data, 'max_cursor'),
      hasMore: _int(data['has_more']) == 1,
    );
  }

  /// 接受作品链接、分享文案，或直接的作品 ID。
  Future<VideoPost> fetchPost(String input) async {
    final text = input.trim();
    var awemeId = _awemeIdFrom(text);
    if (awemeId.isEmpty) {
      final url = _firstUrlIn(text);
      if (url == null) {
        throw const DouyinApiException(
          'INVALID_URL',
          '没有找到抖音链接，请粘贴完整的分享文案或作品链接',
        );
      }
      final resolved = await _resolveRedirects(url);
      awemeId = _awemeIdFrom(resolved);
    }
    if (awemeId.isEmpty) {
      throw const DouyinApiException(
        'INVALID_URL',
        '无法从链接中识别作品 ID，请确认是抖音视频分享链接',
      );
    }
    final data = await _get('/aweme/v1/web/aweme/detail/', {
      'aweme_id': awemeId,
    });
    final detail = data['aweme_detail'];
    if (detail is! Map<String, dynamic>) {
      throw const DouyinApiException(
        'CONTENT_PRIVATE',
        '这条作品可能已删除、设为私密，或需要登录后才能查看',
      );
    }
    final post = VideoPost.tryParse(detail);
    if (post == null || post.id.isEmpty || !post.hasPlayableMedia) {
      throw const DouyinApiException('UPSTREAM_CHANGED', '作品解析结果不完整');
    }
    return post;
  }

  /// 相关作品。
  ///
  /// 先用 `aweme/related`，为空或失败时用 `related/recommend` 补位，
  /// 两个接口实测都可在匿名会话下返回内容。
  Future<List<VideoPost>> fetchRelated(VideoPost post) async {
    if (post.id.isEmpty) return const [];
    final seen = <String>{post.id};
    final result = <VideoPost>[];
    void collect(Iterable<VideoPost> items) {
      for (final item in items) {
        if (!seen.add(item.id)) continue;
        result.add(item);
      }
    }

    try {
      final data = await _get('/aweme/v1/web/aweme/related/', {
        'aweme_id': post.id,
        'count': '12',
        'filterGids': post.id,
      });
      collect(_postsFrom(data));
    } on DouyinApiException {
      // 交由下面的 recommend 接口补位。
    }
    if (result.length < 6) {
      try {
        collect(await fetchRelatedRecommend(post));
      } on DouyinApiException {
        // 两个接口都不可用时，返回已取到的部分。
      }
    }
    return result;
  }

  /// 相关推荐的补充接口，与 [fetchRelated] 互为兜底。
  ///
  /// `related/recommend` 实测匿名可用，`aweme/related` 失败时用它补位。
  Future<List<VideoPost>> fetchRelatedRecommend(
    VideoPost post, {
    int count = 12,
    int refreshIndex = 1,
  }) async {
    if (post.id.isEmpty) return const [];
    final data = await _get('/aweme/v1/web/related/recommend/', {
      'related_aweme_id': post.id,
      'count': '$count',
      'refresh_index': '$refreshIndex',
    });
    // 相关推荐按作品去重，避免把当前作品自身再推回来。
    final seen = <String>{post.id};
    final result = <VideoPost>[];
    for (final item in _postsFrom(data)) {
      if (!seen.add(item.id)) continue;
      result.add(item);
    }
    return result;
  }

  /// 视频弹幕。
  ///
  /// 接口单次最多返回 50 条，而 `total` 常远大于此，所以按时间窗口分段拉取。
  /// [segmentMs] 为每段时长，默认 30 秒；[maxSegments] 限制请求次数，避免长视频
  /// 一次性发太多请求触发风控。
  Future<DanmakuPage> fetchDanmaku(
    VideoPost post, {
    int durationMs = 60000,
    int segmentMs = 30000,
    int maxSegments = 4,
  }) async {
    if (post.id.isEmpty) return const DanmakuPage(items: [], total: 0);
    final total = durationMs > 0 ? durationMs : 60000;
    final seen = <String>{};
    final items = <Danmaku>[];
    var reportedTotal = 0;
    var failed = false;

    for (var i = 0; i < maxSegments; i++) {
      final start = i * segmentMs;
      if (start >= total) break;
      final end = (start + segmentMs).clamp(0, total);
      try {
        final data = await _get('/aweme/v1/web/danmaku/get_v2/', {
          'app_name': 'aweme',
          'format': 'json',
          'group_id': post.id,
          'item_id': post.id,
          'start_time': '$start',
          'end_time': '$end',
          'duration': '$total',
        });
        reportedTotal = _int(data['total']);
        final raw = data['danmaku_list'];
        if (raw is! List) continue;
        for (final entry in raw) {
          final item = Danmaku.tryParse(entry);
          if (item == null) continue;
          // 跨分段去重：同一窗口边界上的弹幕可能重复返回。
          final key = item.id.isNotEmpty
              ? item.id
              : '${item.offsetTime}${item.text}';
          if (!seen.add(key)) continue;
          items.add(item);
        }
        // 该段没有新弹幕时，后续分段通常也是空的，提前结束。
        if (raw.isEmpty) break;
      } on DouyinApiException {
        // 某段失败不影响已取到的弹幕。
        failed = true;
        break;
      }
    }

    if (items.isEmpty && failed) {
      throw const DouyinApiException('DANMAKU_FAILED', '弹幕加载失败');
    }
    items.sort((a, b) => a.offsetTime.compareTo(b.offsetTime));
    return DanmakuPage(items: items, total: reportedTotal);
  }

  /// 搜索联想词。
  ///
  /// 匿名会话可用；关键词为空时直接返回空列表，避免无意义请求。
  Future<List<SearchSuggestion>> fetchSearchSuggestions(String keyword) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return const [];
    final data = await _get('/aweme/v1/web/search/sug/', {'keyword': trimmed});
    final raw = data['sug_list'];
    if (raw is! List) return const [];
    final seen = <String>{};
    final result = <SearchSuggestion>[];
    for (final item in raw) {
      final suggestion = SearchSuggestion.tryParse(item);
      if (suggestion == null) continue;
      if (!seen.add(suggestion.keyword)) continue;
      result.add(suggestion);
    }
    return result;
  }

  /// 抖音表情列表。
  ///
  /// 表情内容变化极少，这里缓存一份，避免评论区每次打开都重新请求。
  static List<DouyinEmoji>? _emojiCache;

  Future<List<DouyinEmoji>> fetchEmojis({bool force = false}) async {
    if (!force && _emojiCache != null) return _emojiCache!;
    final data = await _get('/aweme/v1/web/emoji/list/', const {});
    final raw = data['emoji_list'];
    final emojis = raw is List
        ? raw
              .map(DouyinEmoji.tryParse)
              .whereType<DouyinEmoji>()
              .toList(growable: false)
        : const <DouyinEmoji>[];
    if (emojis.isNotEmpty) _emojiCache = emojis;
    return emojis;
  }

  /// 私信互动/动态表情（续火花、比心、摇骰子等）。
  static List<DouyinDynamicEmoji>? _dynamicEmojiCache;

  Future<List<DouyinDynamicEmoji>> fetchDynamicEmojis({
    bool force = false,
  }) async {
    if (!force && _dynamicEmojiCache != null) return _dynamicEmojiCache!;
    final verifyFp = _ensureVerifyFp();
    final data = await _get(
      '/aweme/v1/web/im/strategy/config',
      {
        'app_id': '1128',
        'publish_video_strategy_type': '2',
        'scenes': '["interactive_resources"]',
        if (verifyFp.isNotEmpty) 'verifyFp': verifyFp,
        if (verifyFp.isNotEmpty) 'fp': verifyFp,
      },
      // 该接口按 IM 客户端参数下发互动表情，Web 默认的 aid 与版本号需覆盖。
      commonOverrides: const {
        'aid': '1128',
        'version_code': '170400',
        'version_name': '17.4.0',
      },
    );
    final now = DateTime.now();
    final emojis = DouyinDynamicEmoji.parseConfig(data)
        .where((emoji) => emoji.isAvailableAt(now))
        .toList(growable: false);
    if (emojis.isNotEmpty) _dynamicEmojiCache = emojis;
    return emojis;
  }

  /// 私信联系人资料（含抖音备注）。
  ///
  /// 官方私信页通过 `im/user/info` 批量读取，`remark_name` 即好友备注；
  /// 单次最多传 50 个 sec_uid。
  Future<List<ImUserInfo>> fetchImUserInfos(List<String> secUids) async {
    final unique = <String>{};
    for (final secUid in secUids) {
      final trimmed = secUid.trim();
      if (trimmed.isNotEmpty) unique.add(trimmed);
    }
    if (unique.isEmpty) return const [];
    _requireLogin('读取联系人备注');
    final list = unique.toList(growable: false);
    final users = <ImUserInfo>[];
    for (var start = 0; start < list.length; start += 50) {
      final end = start + 50 < list.length ? start + 50 : list.length;
      final data = await _post(
        '/aweme/v1/web/im/user/info/',
        {'version_code': '170400'},
        form: {'sec_user_ids': jsonEncode(list.sublist(start, end))},
      );
      final raw = data['data'];
      if (raw is! List) continue;
      for (final item in raw) {
        final user = ImUserInfo.tryParse(item);
        if (user != null) users.add(user);
      }
    }
    return users;
  }

  Future<VideoAuthor> fetchUserProfile(String secUid) async {
    if (secUid.isEmpty) {
      throw const DouyinApiException('NOT_FOUND', '缺少作者标识，无法打开主页');
    }
    final data = await _get('/aweme/v1/web/user/profile/other/', {
      'sec_user_id': secUid,
      'publish_video_strategy_type': '2',
      'personal_center_strategy': '1',
    });
    final user = _map(data['user'] ?? data['user_info'] ?? data);
    final author = VideoAuthor.fromDouyin(user);
    if (!author.isUsable) {
      throw const DouyinApiException('NOT_FOUND', '没有获取到作者资料');
    }
    return author;
  }

  /// 读取当前 Cookie 对应账号的资料，用于打开账号自己的喜欢列表。
  Future<VideoAuthor> fetchSelfProfile() async {
    if (!hasUserCookie) {
      throw const DouyinApiException('LOGIN_REQUIRED', '读取账号资料需要先登录 Cookie');
    }
    final data = await _get('/aweme/v1/web/user/profile/self/', const {});
    final user = _map(data['user'] ?? data['user_info'] ?? data);
    final author = VideoAuthor.fromDouyin(user);
    if (!author.isUsable) {
      throw const DouyinApiException('LOGIN_REQUIRED', 'Cookie 可能已失效，请重新登录');
    }
    return author;
  }

  Future<VideoPage> fetchUserPosts(
    String secUid, {
    String? cursor,
    int count = 18,
  }) async {
    if (secUid.isEmpty) {
      return const VideoPage(items: [], cursor: null, hasMore: false);
    }
    final data = await _get('/aweme/v1/web/aweme/post/', {
      'sec_user_id': secUid,
      'count': '$count',
      'max_cursor': cursor ?? '0',
      'locate_query': 'false',
      'show_live_replay_strategy': '1',
      'need_time_list': '1',
      'time_list_query': '0',
      'publish_video_strategy_type': '2',
    });
    return VideoPage(
      items: _postsFrom(data),
      cursor: _cursorOf(data, 'max_cursor'),
      hasMore: _int(data['has_more']) == 1,
    );
  }

  /// 喜欢列表。读取自己时需要登录 Cookie；公开账号可能允许匿名读取。
  ///
  /// 抖音对该接口的连续请求很敏感，常以 200 空响应触发风控；
  /// 参考 douyin-tv 的做法：带 verifyFp/fp、去掉 webid，并退避重试。
  Future<VideoPage> fetchUserLiked(
    String secUid, {
    String? cursor,
    int count = 18,
  }) async {
    if (secUid.isEmpty) {
      return const VideoPage(items: [], cursor: null, hasMore: false);
    }
    final verifyFp = _userCookies['s_v_web_id'] ?? '';
    final params = <String, String>{
      'sec_user_id': secUid,
      'count': '$count',
      'max_cursor': cursor ?? '0',
      'min_cursor': '0',
      if (verifyFp.isNotEmpty) 'verifyFp': verifyFp,
      if (verifyFp.isNotEmpty) 'fp': verifyFp,
    };
    final referer =
        'https://www.douyin.com/user/${Uri.encodeComponent(secUid)}'
        '?showTab=like';
    const waits = [500, 800, 1200, 1500];
    for (var attempt = 0; ; attempt++) {
      try {
        final data = await _get(
          '/aweme/v1/web/aweme/favorite/',
          params,
          includeWebid: false,
          referer: referer,
        );
        return VideoPage(
          items: _postsFrom(data),
          cursor: _cursorOf(data, 'max_cursor'),
          hasMore: _int(data['has_more']) == 1,
        );
      } on DouyinApiException catch (error) {
        // 登录态下的空响应属于可重试的风控抖动。
        final retryable = error.code == 'LOGIN_REQUIRED' && hasUserCookie;
        if (!retryable || attempt >= waits.length) rethrow;
        await Future<void>.delayed(Duration(milliseconds: waits[attempt]));
      }
    }
  }

  /// 关注或粉丝列表。粉丝列表首屏需要 source_type=2，后续翻页使用 1。
  Future<AuthorPage> fetchUserRelations(
    String secUid, {
    bool followers = false,
    String? cursor,
    int count = 20,
  }) async {
    if (secUid.isEmpty) {
      return const AuthorPage(items: [], cursor: null, hasMore: false);
    }
    final firstPage = cursor == null || cursor == '0';
    final data = await _get(
      followers
          ? '/aweme/v1/web/user/follower/list/'
          : '/aweme/v1/web/user/following/list/',
      {
        'sec_user_id': secUid,
        'count': '$count',
        'max_time': cursor ?? '0',
        'source_type': followers ? (firstPage ? '2' : '1') : '1',
        'offset': '0',
      },
    );
    return AuthorPage(
      items: _authorsFrom(data, followers: followers),
      cursor: _cursorOf(data, 'max_time'),
      hasMore: _int(data['has_more']) == 1,
    );
  }

  /// 账号的“全部收藏”。抖音 Web 端使用 POST 表单传 count 与 cursor。
  Future<VideoPage> fetchCollectedPosts({
    String? cursor,
    int count = 18,
  }) async {
    if (!hasUserCookie) {
      throw const DouyinApiException('LOGIN_REQUIRED', '读取收藏需要先登录 Cookie');
    }
    final data = await _post(
      '/aweme/v1/web/aweme/listcollection/',
      {'publish_video_strategy_type': '2'},
      form: {'count': '$count', 'cursor': cursor ?? '0'},
    );
    return VideoPage(
      items: _postsFrom(data),
      cursor: _cursorOf(data, 'cursor'),
      hasMore: _int(data['has_more']) == 1,
    );
  }

  /// 账号在抖音里创建的收藏夹（不含默认的“全部收藏”）。
  Future<RemoteCollectionPage> fetchCollectionFolders({
    String? cursor,
    int count = 20,
  }) async {
    if (!hasUserCookie) {
      throw const DouyinApiException('LOGIN_REQUIRED', '读取收藏夹需要先登录 Cookie');
    }
    final data = await _get('/aweme/v1/web/collects/list/', {
      'count': '$count',
      'cursor': cursor ?? '0',
    });
    return RemoteCollectionPage(
      items: _collectionsFrom(data),
      cursor: _cursorOf(data, 'cursor'),
      hasMore: _int(data['has_more']) == 1,
    );
  }

  Future<VideoPage> fetchCollectionVideos(
    String collectsId, {
    String? cursor,
    int count = 18,
  }) async {
    if (collectsId.isEmpty) {
      return const VideoPage(items: [], cursor: null, hasMore: false);
    }
    if (!hasUserCookie) {
      throw const DouyinApiException('LOGIN_REQUIRED', '读取收藏夹需要先登录 Cookie');
    }
    final data = await _get('/aweme/v1/web/collects/video/list/', {
      'collects_id': collectsId,
      'count': '$count',
      'cursor': cursor ?? '0',
    });
    return VideoPage(
      items: _postsFrom(data),
      cursor: _cursorOf(data, 'cursor'),
      hasMore: _int(data['has_more']) == 1,
    );
  }

  /// 云端观看历史。只读接口，不会修改或清除账号里的历史记录。
  Future<VideoPage> fetchWatchHistory({String? cursor, int count = 20}) async {
    if (!hasUserCookie) {
      throw const DouyinApiException('LOGIN_REQUIRED', '读取云端历史需要先登录 Cookie');
    }
    final data = await _get('/aweme/v1/web/history/read/', {
      'count': '$count',
      'max_cursor': cursor ?? '0',
      'directory': '0',
      'category': '0',
      'status': '-1',
    });
    return VideoPage(
      items: _postsFrom(data),
      cursor: _cursorOf(data, 'max_cursor'),
      hasMore: _int(data['has_more']) == 1,
    );
  }

  /// 话题资料对匿名会话开放，可用于在未登录时展示话题介绍与热度。
  Future<TopicInfo> fetchTopic(String topicId) async {
    if (topicId.isEmpty) {
      throw const DouyinApiException('NOT_FOUND', '缺少话题标识');
    }
    final data = await _get('/aweme/v1/web/challenge/detail/', {
      'ch_id': topicId,
    });
    final topic = TopicInfo.fromDouyin(_map(data['ch_info'] ?? data));
    if (!topic.isUsable) {
      throw const DouyinApiException('NOT_FOUND', '没有获取到话题信息');
    }
    return topic;
  }

  /// 话题作品列表与搜索相同，需要登录 Cookie 才能读取。
  Future<VideoPage> fetchTopicVideos(
    String topicId, {
    String? cursor,
    int count = 18,
  }) async {
    if (topicId.isEmpty) {
      return const VideoPage(items: [], cursor: null, hasMore: false);
    }
    if (!hasUserCookie) {
      throw const DouyinApiException('LOGIN_REQUIRED', '话题作品列表需要先登录 Cookie');
    }
    final data = await _get('/aweme/v1/web/challenge/aweme/', {
      'ch_id': topicId,
      'count': '$count',
      'cursor': cursor ?? '0',
      'sort_type': '0',
    });
    return VideoPage(
      items: _postsFrom(data),
      cursor: _cursorOf(data, 'cursor'),
      hasMore: _int(data['has_more']) == 1,
    );
  }

  Future<MusicInfo> fetchMusic(String musicId) async {
    if (musicId.isEmpty) {
      throw const DouyinApiException('NOT_FOUND', '缺少音乐标识');
    }
    final data = await _get('/aweme/v1/web/music/detail/', {
      'music_id': musicId,
    });
    final music = _map(data['music_info'] ?? data);
    final info = MusicInfo.fromDouyin(music);
    if (info.id.isEmpty) {
      throw const DouyinApiException('NOT_FOUND', '没有获取到音乐信息');
    }
    return info;
  }

  Future<VideoPage> fetchMusicPosts(
    String musicId, {
    String? cursor,
    int count = 18,
  }) async {
    if (musicId.isEmpty) {
      return const VideoPage(items: [], cursor: null, hasMore: false);
    }
    final data = await _get('/aweme/v1/web/music/aweme/', {
      'music_id': musicId,
      'count': '$count',
      'cursor': cursor ?? '0',
    });
    return VideoPage(
      items: _postsFrom(data),
      cursor: _cursorOf(data, 'cursor'),
      hasMore: _int(data['has_more']) == 1,
    );
  }

  Future<CommentPage> fetchComments(VideoPost post, {String? cursor}) async {
    final data = await _get('/aweme/v1/web/comment/list/', {
      'aweme_id': post.id,
      'cursor': cursor ?? '0',
      'count': '20',
      'item_type': '0',
    });
    return _commentPage(data);
  }

  Future<CommentPage> fetchCommentReplies(
    PostComment comment, {
    VideoPost? post,
    String? cursor,
  }) async {
    final data = await _get('/aweme/v1/web/comment/list/reply/', {
      'item_id': post?.id ?? '',
      'comment_id': comment.id,
      'cursor': cursor ?? '0',
      'count': '20',
      'item_type': '0',
    }, reply: true);
    return _commentPage(data);
  }

  Future<TrendingBoard> fetchTrending() async {
    final data = await _get('/aweme/v1/web/hot/search/list/', {
      'detail_list': '1',
      'source': '6',
      'board_type': '0',
      'board_sub_type': '',
    }, signed: false);
    final board = _map(data['data'] ?? data);
    final activeTime = _text(board['active_time']);
    final trendingDesc = _text(board['trending_desc']);
    return TrendingBoard(
      hotWords: _trendingItems(
        board['word_list'] ?? data['word_list'],
        activeTime: activeTime,
        trendingDesc: trendingDesc,
      ),
      risingWords: _trendingItems(
        board['trending_list'] ?? data['trending_list'],
        activeTime: activeTime,
        trendingDesc: trendingDesc,
      ),
    );
  }

  List<Map<String, dynamic>> _trendingItems(
    dynamic items, {
    required String activeTime,
    required String trendingDesc,
  }) {
    if (items is! List) return const [];
    return [
      for (var index = 0; index < items.length; index++)
        if (items[index] is Map<String, dynamic>)
          _trendingItem(
            items[index] as Map<String, dynamic>,
            index,
            activeTime: activeTime,
            trendingDesc: trendingDesc,
          ),
    ];
  }

  Map<String, dynamic> _trendingItem(
    Map<String, dynamic> item,
    int index, {
    String activeTime = '',
    String trendingDesc = '',
  }) {
    final word = _text(item['word'] ?? item['sentence'] ?? item['title']);
    return {
      ...item,
      'rank': _int(item['position']) > 0 ? _int(item['position']) : index + 1,
      'word': word,
      'title': word,
      'hot_value': _int(item['hot_value']),
      'video_count': _int(item['video_count']),
      'discuss_video_count': _int(item['discuss_video_count']),
      'label_url': _text(item['label_url']),
      'active_time': activeTime,
      'trending_desc': trendingDesc,
      'cover': mediaUrl(item['word_cover'] ?? item['cover']),
      'web_url': 'https://www.douyin.com/search/${Uri.encodeComponent(word)}',
    };
  }

  /// 热榜词条的相关视频，匿名会话即可读取；offset 游标翻页。
  Future<VideoPage> fetchHotVideos(
    String word, {
    String? cursor,
    int count = 12,
  }) async {
    final trimmed = word.trim();
    if (trimmed.isEmpty) {
      return const VideoPage(items: [], cursor: null, hasMore: false);
    }
    final data = await _get('/aweme/v1/web/hot/search/video/list/', {
      'hotword': trimmed,
      'offset': cursor ?? '0',
      'count': '$count',
    });
    final posts = _postsFrom(data);
    final start = int.tryParse(cursor ?? '') ?? 0;
    final reported = _int(data['cursor']);
    return VideoPage(
      items: posts,
      cursor: posts.isEmpty
          ? null
          : '${reported > 0 ? reported : start + posts.length}',
      hasMore: _int(data['has_more']) == 1,
    );
  }

  CommentPage _commentPage(Map<String, dynamic> data) {
    final items = data['comments'] ?? data['items'];
    return CommentPage(
      items: (items is List ? items : const [])
          .whereType<Map<String, dynamic>>()
          .map(PostComment.fromDouyin)
          .toList(growable: false),
      cursor: _cursorOf(data, 'cursor'),
      hasMore: _int(data['has_more']) == 1,
    );
  }

  List<VideoPost> _postsFrom(Map<String, dynamic> data) {
    final nested = _map(data['data']);
    final candidates = <dynamic>[
      data['aweme_list'],
      data['aweme_details'],
      data['data'],
      nested['aweme_list'],
      nested['data'],
    ];
    for (final candidate in candidates) {
      if (candidate is! List) continue;
      final posts = candidate
          .map(VideoPost.tryParse)
          .whereType<VideoPost>()
          .where((item) => item.id.isNotEmpty && item.hasPlayableMedia)
          .toList(growable: false);
      if (posts.isNotEmpty) return posts;
    }
    return const [];
  }

  List<VideoAuthor> _authorsFrom(
    Map<String, dynamic> data, {
    required bool followers,
  }) {
    final nested = _map(data['data']);
    final candidates = <dynamic>[
      followers ? data['followers'] : data['followings'],
      data['user_list'],
      data['users'],
      data['data'],
      nested[followers ? 'followers' : 'followings'],
      nested['user_list'],
    ];
    for (final candidate in candidates) {
      if (candidate is! List) continue;
      final authors = candidate
          .map((item) {
            if (item is! Map<String, dynamic>) return null;
            final user = _map(item['user'] ?? item['user_info'] ?? item);
            final author = VideoAuthor.fromDouyin(user);
            return author.isUsable ? author : null;
          })
          .whereType<VideoAuthor>()
          .toList(growable: false);
      if (authors.isNotEmpty) return authors;
    }
    return const [];
  }

  List<RemoteCollection> _collectionsFrom(Map<String, dynamic> data) {
    final nested = _map(data['data']);
    final candidates = <dynamic>[
      data['collects'],
      data['collect_list'],
      data['collection_list'],
      data['data'],
      nested['collects'],
      nested['collect_list'],
      nested['collection_list'],
      nested['data'],
    ];
    for (final candidate in candidates) {
      if (candidate is! List) continue;
      final collections = candidate
          .whereType<Map<String, dynamic>>()
          .map(RemoteCollection.fromDouyin)
          .where((item) => item.isUsable)
          .toList(growable: false);
      if (collections.isNotEmpty) return collections;
    }
    return const [];
  }

  Future<Map<String, dynamic>> _get(
    String path,
    Map<String, String> params, {
    bool reply = false,
    bool signed = true,
    bool includeWebid = true,
    bool riskAware = false,
    String? referer,
    Map<String, String>? commonOverrides,
  }) {
    return _request(
      'GET',
      path,
      params,
      reply: reply,
      signed: signed,
      includeWebid: includeWebid,
      riskAware: riskAware,
      referer: referer,
      commonOverrides: commonOverrides,
    );
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, String> params, {
    Map<String, String>? form,
    bool write = false,
  }) {
    return _request('POST', path, params, form: form, write: write);
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path,
    Map<String, String> params, {
    bool reply = false,
    bool signed = true,
    bool includeWebid = true,
    bool riskAware = false,
    bool write = false,
    String? referer,
    Map<String, String>? form,
    Map<String, String>? commonOverrides,
  }) async {
    if (signed) await _ensureSession();
    final query = StringBuffer();
    void append(String key, String value) {
      if (query.isNotEmpty) query.write('&');
      query
        ..write(Uri.encodeComponent(key))
        ..write('=')
        ..write(Uri.encodeComponent(value));
    }

    for (final entry in {
      ...params,
      ..._commonParams,
      ...?commonOverrides,
    }.entries) {
      append(entry.key, entry.value);
    }
    if (signed) {
      final msToken = _cookies['msToken'] ?? _randomToken(120);
      _cookies['msToken'] = msToken;
      append('msToken', msToken);
      if (includeWebid && _webid.isNotEmpty) append('webid', _webid);
    }
    final baseQuery = query.toString();
    final formBody = form == null ? '' : Uri(queryParameters: form).query;
    var url = '$_baseUrl$path?$baseQuery';
    if (signed) {
      // 写接口需要把表单一起参与 a_bogus 签名，读接口只签 query。
      final aBogus = form == null
          ? (reply
                ? _signer.signReply(baseQuery, _userAgent)
                : _signer.signDetail(baseQuery, _userAgent))
          : _signer.signForm(baseQuery, formBody, _userAgent);
      url = '$url&a_bogus=${Uri.encodeComponent(aBogus)}';
    } else if (_sessionReady) {
      final msToken = _cookies['msToken'];
      if (msToken != null && msToken.isNotEmpty) {
        url = '$url&msToken=${Uri.encodeComponent(msToken)}';
      }
    }

    final headers = _headers();
    if (referer != null) headers['Referer'] = referer;
    if (write) {
      // 网页端由安全 SDK 为写接口附带 CSRF 降档标记；直接发请求时手动带上。
      headers['x-secsdk-csrf-token'] = 'DOWNGRADE';
    }
    late http.Response response;
    if (method == 'POST') {
      headers['Content-Type'] = 'application/x-www-form-urlencoded';
      response = await _client
          .post(Uri.parse(url), headers: headers, body: formBody)
          .timeout(const Duration(seconds: 30));
    } else {
      response = await _client
          .get(Uri.parse(url), headers: headers)
          .timeout(const Duration(seconds: 30));
    }
    final issuedToken = response.headers['x-ms-token'];
    if (issuedToken != null && issuedToken.isNotEmpty) {
      // 抖音会下发会话级 msToken，后续请求沿用可降低风控概率。
      _cookies['msToken'] = issuedToken;
    }
    final verifyDecision =
        response.headers['x-tt-verify-passport-decision'] ?? '';
    final bdturing = response.headers['x-vc-bdturing-parameters'] ?? '';
    final hasRiskHeader = verifyDecision.isNotEmpty || bdturing.isNotEmpty;
    if (riskAware && bdturing.isNotEmpty) {
      // 搜索风控会带滑块参数，即使 HTTP 状态是 200 也不能当正常结果。
      throw _verifyCheckError();
    }
    if (response.statusCode == 403 || response.statusCode == 429) {
      if (riskAware) throw _verifyCheckError();
      throw DouyinApiException(
        'RISK_CONTROL',
        write
            ? '抖音拒绝了本次操作（HTTP ${response.statusCode}），可能触发风控，请稍后重试'
            : '抖音拒绝了本次请求（HTTP ${response.statusCode}），请稍后重试或更换网络',
        retryAfter: 30,
      );
    }
    if (response.statusCode != 200) {
      throw DouyinApiException(
        'HTTP_${response.statusCode}',
        '抖音接口请求失败（HTTP ${response.statusCode}）',
      );
    }
    final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (bodyText.trim().isEmpty) {
      // 搜索/写接口静默风控常见返回 200 + 空响应体，不能误判成登录失效。
      if (riskAware) throw _verifyCheckError();
      if (write) {
        throw DouyinApiException(
          'WRITE_UNCONFIRMED',
          hasRiskHeader
              ? '操作被抖音要求人机验证，请稍后在抖音网页完成验证再试'
              : '抖音未确认本次操作（可能触发风控或登录已过期），请稍后重试',
        );
      }
      throw DouyinApiException(
        'LOGIN_REQUIRED',
        hasUserCookie
            ? '抖音返回了空响应，Cookie 可能已过期，请重新登录'
            : '该接口需要登录后才能读取，请先在设置中填入抖音 Cookie',
      );
    }
    Map<String, dynamic> envelope;
    try {
      envelope = jsonDecode(bodyText) as Map<String, dynamic>;
    } on FormatException {
      if (write) {
        throw DouyinApiException(
          'WRITE_UNCONFIRMED',
          hasRiskHeader
              ? '操作被抖音要求人机验证，请稍后在抖音网页完成验证再试'
              : '抖音未确认本次操作，请稍后重试',
        );
      }
      throw const DouyinApiException(
        'UPSTREAM_CHANGED',
        '抖音返回了无法识别的内容，接口可能已变更',
      );
    } on TypeError {
      if (write) {
        throw DouyinApiException(
          'WRITE_UNCONFIRMED',
          hasRiskHeader
              ? '操作被抖音要求人机验证，请稍后在抖音网页完成验证再试'
              : '抖音未确认本次操作，请稍后重试',
        );
      }
      throw const DouyinApiException(
        'UPSTREAM_CHANGED',
        '抖音返回了无法识别的内容，接口可能已变更',
      );
    }
    final statusCode = _int(envelope['status_code']);
    if (statusCode != 0) {
      if (riskAware &&
          (statusCode == 8 || statusCode == 2154 || statusCode == 10000)) {
        throw _verifyCheckError();
      }
      if (write && hasRiskHeader) {
        throw const DouyinApiException(
          'VERIFY_CHECK',
          '操作被抖音风控拦截，请稍后在抖音网页完成验证再试',
        );
      }
      throw DouyinApiException(
        'UPSTREAM_$statusCode',
        write
            ? '操作未成功（${_statusMessage(statusCode)}），请稍后重试'
            : _statusMessage(statusCode),
      );
    }
    return envelope;
  }

  Map<String, String> _headers() {
    final cookie = StringBuffer();
    for (final entry in _cookies.entries) {
      if (entry.value.isEmpty) continue;
      if (cookie.isNotEmpty) cookie.write('; ');
      cookie
        ..write(entry.key)
        ..write('=')
        ..write(entry.value);
    }
    final uifid =
        _cookies['UIFID'] ??
        _cookies['UIFID_TEMP'] ??
        _userCookies['UIFID'] ??
        _userCookies['UIFID_TEMP'] ??
        '';
    return {
      'User-Agent': _userAgent,
      'Referer': 'https://www.douyin.com/?recommend=1',
      'Accept': 'application/json, text/plain, */*',
      'Accept-Language': 'zh-CN,zh;q=0.9',
      'x-tt-argus': '1',
      'Origin': 'https://www.douyin.com',
      'sec-fetch-site': 'same-origin',
      'sec-fetch-mode': 'cors',
      'sec-fetch-dest': 'empty',
      'sec-ch-ua-platform': '"Windows"',
      'sec-ch-ua-mobile': '?0',
      'sec-ch-ua':
          '"Not/A)Brand";v="8", "Chromium";v="131", "Google Chrome";v="131"',
      if (cookie.isNotEmpty) 'Cookie': cookie.toString(),
      if (_userCookieRaw.isNotEmpty) 'x-douyin-cookie': _userCookieRaw,
      if (uifid.isNotEmpty) 'uifid': uifid,
    };
  }

  Future<void> _ensureSession({bool force = false}) async {
    if (!force && _sessionReady) return;
    if (_sessionTask != null) return _sessionTask!;
    _sessionTask = _bootstrap().whenComplete(() => _sessionTask = null);
    return _sessionTask!;
  }

  Future<void> _bootstrap() async {
    _sessionReady = false;
    _cookies.clear();
    if (_userCookies['ttwid'] == null) {
      final ttwid = await _registerTtwid();
      if (ttwid.isEmpty) {
        throw const DouyinApiException('SESSION_FAILED', '无法建立抖音匿名会话，请检查网络后重试');
      }
      _cookies['ttwid'] = ttwid;
    }
    _cookies.addAll(_userCookies);
    final msToken = _userCookies['msToken'] ?? '';
    if (msToken.isEmpty) {
      _cookies['msToken'] = _randomToken(120);
    }
    // 网页端每个请求都会带 s_v_web_id / UIFID；缺失时补一个稳定指纹，
    // 搜索等敏感接口缺它更容易被判定为异常会话。
    if ((_cookies['s_v_web_id'] ?? '').isEmpty) {
      _cookies['s_v_web_id'] = _randomVerifyFp();
    }
    if ((_cookies['UIFID'] ?? '').isEmpty &&
        (_cookies['UIFID_TEMP'] ?? '').isEmpty) {
      _cookies['UIFID_TEMP'] = _randomHex(80);
    }
    _webid = await _fetchWebid();
    _sessionReady = true;
  }

  Future<String> _registerTtwid() async {
    try {
      final response = await _client
          .post(
            _ttwidUri,
            headers: {
              'User-Agent': _userAgent,
              'Content-Type': 'application/json',
              'Referer': 'https://www.douyin.com/',
            },
            body: jsonEncode({
              'region': 'cn',
              'aid': 1768,
              'needFid': false,
              'service': 'www.ixigua.com',
              'migrate_info': {'ticket': '', 'source': 'node'},
              'cbUrlProtocol': 'https',
              'union': true,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw DouyinApiException(
          'SESSION_FAILED',
          kIsWeb
              ? '匿名会话代理不可用（HTTP ${response.statusCode}），请使用项目自带 Web 启动服务或填写可用代理'
              : '建立抖音会话失败（HTTP ${response.statusCode}），请稍后重试',
        );
      }
      final cookieHeader = response.headers['set-cookie'] ?? '';
      final match = RegExp(r'ttwid=([^;,\s]+)').firstMatch(cookieHeader);
      if (match != null) return match.group(1)!;
      final body = utf8.decode(response.bodyBytes, allowMalformed: true);
      final fromBody = RegExp(r'ttwid=([^;,\s"]+)').firstMatch(body);
      return fromBody?.group(1) ?? '';
    } on TimeoutException {
      throw const DouyinApiException('TIMEOUT', '建立抖音会话超时，请稍后重试');
    } catch (error) {
      if (error is DouyinApiException) rethrow;
      throw DouyinApiException(
        'SESSION_FAILED',
        kIsWeb
            ? '无法建立抖音匿名会话：Web 端需要通过同源代理访问抖音，请检查代理服务是否已启动'
            : '无法建立抖音匿名会话：$error',
      );
    }
  }

  Future<String> _fetchWebid() async {
    try {
      final response = await _client
          .post(
            _webidUri,
            headers: {
              'User-Agent': _userAgent,
              'Content-Type': 'application/json',
              'Referer': 'https://www.douyin.com/',
            },
            body: jsonEncode({
              'app_id': 6383,
              'referer': 'https://www.douyin.com/',
              'url': 'https://www.douyin.com/',
              'user_agent': _userAgent,
              'user_unique_id': '',
            }),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return '';
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is Map<String, dynamic>) {
        return _text(data['web_id']);
      }
    } catch (_) {
      // webid 不是必需项，失败时退回纯 ttwid + msToken 会话。
    }
    return '';
  }

  Future<String> _resolveRedirects(String url) async {
    final parsed = Uri.tryParse(url);
    if (parsed == null) return url;
    // 浏览器不允许脚本绕过短链域名的 CORS，Web 端交由同源代理展开。
    if (kIsWeb && !isDefaultBase) {
      try {
        final response = await _client
            .get(
              Uri.parse('$_baseUrl/resolve')
                  .replace(queryParameters: {'url': parsed.toString()}),
            )
            .timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) {
          final data = jsonDecode(utf8.decode(response.bodyBytes));
          if (data is Map<String, dynamic>) {
            final resolved = _text(data['url']);
            if (resolved.isNotEmpty) return resolved;
          }
        }
      } catch (error) {
        throw DouyinApiException('NETWORK', '解析短链接失败：$error');
      }
    }
    var current = parsed;
    for (var hop = 0; hop < 6; hop++) {
      late http.StreamedResponse response;
      try {
        final request = http.Request('GET', current)
          ..followRedirects = false
          ..headers.addAll({
            'User-Agent': _userAgent,
            'Accept': 'text/html,application/xhtml+xml',
          });
        response = await _client
            .send(request)
            .timeout(const Duration(seconds: 15));
      } catch (error) {
        throw DouyinApiException('NETWORK', '解析短链接失败：$error');
      }
      await response.stream.drain<void>();
      final location = response.headers['location'];
      final redirected =
          response.statusCode >= 300 && response.statusCode < 400;
      if (redirected && location != null && location.isNotEmpty) {
        current = current.resolve(location);
        continue;
      }
      return current.toString();
    }
    return current.toString();
  }

  static String _awemeIdFrom(String text) {
    final patterns = [
      RegExp(r'/(?:video|note|share/video|share/note)/(\d{8,})'),
      RegExp(r'[?&](?:modal_id|aweme_id|item_id)=(\d{8,})'),
      RegExp(r'^\s*(\d{15,})\s*$'),
    ];
    for (final pattern in patterns) {
      final match = pattern.firstMatch(text);
      if (match != null) return match.group(1)!;
    }
    return '';
  }

  static String? _firstUrlIn(String text) {
    final match = RegExp(r'https?://[^\s，,。；;、]+').firstMatch(text);
    return match?.group(0);
  }

  static String _statusMessage(int statusCode) {
    return switch (statusCode) {
      8 => '抖音拒绝了本次请求，可能触发了访问限制，请稍后重试',
      2154 => '抖音要求完成安全验证，请稍后重试',
      2483 => '该内容需要登录 Cookie 才能读取，请先在设置中登录',
      5 => '抖音接口参数异常，请稍后重试',
      _ => '抖音接口返回异常（status_code $statusCode）',
    };
  }

  static String? _cursorOf(Map<String, dynamic> data, String key) {
    final value = data[key] ?? data['cursor'];
    final text = _text(value);
    return text.isEmpty || text == '0' ? null : text;
  }

  static String _randomToken(int length) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789=';
    final buffer = StringBuffer();
    for (var i = 0; i < length; i++) {
      buffer.write(chars[_random.nextInt(chars.length)]);
    }
    return buffer.toString();
  }

  /// 生成网页端的 `s_v_web_id` 指纹（verify_8_8_4_4_11）。
  static String _randomVerifyFp() {
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    String block(int length) => List.generate(
      length,
      (_) => chars[_random.nextInt(chars.length)],
    ).join();
    return 'verify_${block(8)}_${block(8)}_${block(4)}_${block(4)}_${block(11)}';
  }

  static String _randomHex(int length) {
    const chars = '0123456789abcdef';
    return List.generate(
      length,
      (_) => chars[_random.nextInt(chars.length)],
    ).join();
  }

  void close() => _client.close();
}

Map<String, dynamic> _map(dynamic value) {
  return value is Map<String, dynamic> ? value : <String, dynamic>{};
}

String _text(dynamic value) => value?.toString() ?? '';

int _int(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}
