import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_preferences.dart';
import '../models/im_models.dart';
import '../models/live_room.dart';
import '../models/remote_collection.dart';
import '../models/trending_board.dart';
import '../models/video_post.dart';
import '../services/cookie_parser.dart';
import '../services/cover_color.dart';
import '../services/douyin_im_api.dart';
import '../services/douyin_live_api.dart';
import '../services/douyin_web_api.dart';
import '../services/mobile_page_bridge.dart';
import '../services/video_orientation.dart';

class AppController extends ChangeNotifier {
  AppController({
    DouyinWebApi? api,
    DouyinImApi? im,
    CoverColorExtractor? coverColors,
  }) : api = api ?? DouyinWebApi(),
       // ignore: prefer_initializing_formals
       _im = im,
       _injectedCoverColors = coverColors {
    this.api.onUserCookieChanged = _handleRenewedCookie;
  }

  /// 服务端在响应 Set-Cookie 中续期登录 Cookie 时同步落盘，避免下次重启拿旧会话被踢。
  void _handleRenewedCookie(String renewed) {
    if (_userCookie.isEmpty || renewed.isEmpty || renewed == _userCookie) {
      return;
    }
    _userCookie = renewed;
    unawaited(_preferences?.setString('douyin_cookie', renewed));
  }

  final DouyinWebApi api;
  final DouyinImApi? _im;
  final CoverColorExtractor? _injectedCoverColors;
  CoverColorExtractor? _coverColorExtractor;
  late final DouyinImApi im = _im ?? DouyinImApi(api);
  late final DouyinLiveApi liveApi = DouyinLiveApi(api);
  final List<ImConversation> _conversations = <ImConversation>[];
  final List<ImConversation> _foldedConversations = <ImConversation>[];
  final List<DouyinNotice> _notices = <DouyinNotice>[];
  final List<LiveRoom> _liveRooms = <LiveRoom>[];
  bool _loadingConversations = false;
  bool _loadingNotices = false;
  bool _loadingLive = false;
  bool _loadingMoreLive = false;
  String? _conversationsError;
  String? _noticesError;
  String? _liveError;
  bool _conversationsLoaded = false;
  int _unreadMessages = 0;
  int _unreadNotices = 0;
  int _noticeGroup = 700;
  int _noticeMaxTime = 0;
  bool _noticesHasMore = false;
  bool _loadingMoreNotices = false;
  final List<VideoPost> _posts = <VideoPost>[];
  final List<VideoPost> _followingPosts = <VideoPost>[];
  final Set<String> _imported = <String>{};
  final Set<String> _hiddenPosts = <String>{};
  final Set<String> _hiddenAuthors = <String>{};
  final Map<String, int> _progress = <String, int>{};

  /// 仅缓存本次登录会话中写接口已确认的状态；不持久化，也不代表未登录状态。
  final Map<String, bool> _confirmedLiked = <String, bool>{};
  final Map<String, bool> _confirmedSaved = <String, bool>{};
  final Map<String, int> _confirmedLikeCounts = <String, int>{};
  final Map<String, int> _confirmedCollectCounts = <String, int>{};
  final Map<String, int> _confirmedFollowStatus = <String, int>{};

  /// 正在提交点赞 / 收藏的作品，避免连点重复发送同一个写请求。
  final Set<String> _likingIds = <String>{};
  final Set<String> _savingIds = <String>{};
  String? _interactionError;

  /// 本机已读标记：会话 id → 已读到的最后一条消息 id。
  ///
  /// 抖音 Web 私信接口没有公开的已读上报命令，这里在本机保持已读，
  /// 直到出现比标记更新的消息才恢复未读。
  final Map<String, String> _readMarks = <String, String>{};

  /// 会话「消息免打扰 / 置顶聊天」的本机覆盖：Web 接口没有对应写方法，
  /// 用户切换后保存在本机并覆盖服务端 settingExt 的默认值。
  final Map<String, bool> _mutedOverrides = <String, bool>{};
  final Map<String, bool> _pinnedOverrides = <String, bool>{};
  final List<VideoPost> _history = <VideoPost>[];
  final List<VideoPost> _watchLater = <VideoPost>[];
  final List<String> _searchHistory = <String>[];
  static const _historyLimit = 100;
  static const _watchLaterLimit = 200;
  static const _searchHistoryLimit = 10;
  static const _progressLimit = 200;
  TrendingBoard _trendingBoard = TrendingBoard.empty;
  SharedPreferences? _preferences;
  int _navigationIndex = 0;

  /// 是否处于「横屏全屏看视频」模式（锁定横向 + 隐藏底部导航与顶栏）。
  bool _videoLandscape = false;
  int _feedResetTick = 0;
  bool _busy = false;
  bool _loadingTrending = false;
  String? _trendingError;
  bool _loadingFeed = false;
  bool _loadingMoreFeed = false;
  bool _loadingFollowing = false;
  bool _loadingMoreFollowing = false;
  bool _followingLoaded = false;

  /// 后台请求可能在 dispose 之后才返回，届时不应再通知监听者。
  bool _disposed = false;
  bool _followingHasMore = true;
  String? _followingCursor;
  String? _followingError;
  String? _feedError;
  String _connectionLabel = '抖音 Web 接口 · 免登录';
  String _userCookie = '';
  final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.system);
  final preferencesNotifier = ValueNotifier<AppPreferences>(
    const AppPreferences(),
  );
  final dynamicSeedNotifier = ValueNotifier<Color?>(null);
  final Map<String, Color?> _coverColorCache = <String, Color?>{};
  String? _dynamicCoverUrl;
  int _dynamicCoverRequest = 0;

  AppPreferences get preferences => preferencesNotifier.value;

  /// 当前生效的主题种子色：动态取色开启且已取到封面色时优先使用。
  Color get themeSeedColor {
    final dynamicSeed = dynamicSeedNotifier.value;
    if (preferences.dynamicColor && dynamicSeed != null) return dynamicSeed;
    return preferences.color.seed;
  }

  List<VideoPost> get posts => List.unmodifiable(_posts);
  bool get busy => _busy;
  bool get hasCookie => _userCookie.isNotEmpty;
  bool get loadingFeed => _loadingFeed;
  bool get loadingMoreFeed => _loadingMoreFeed;
  List<VideoPost> get followingPosts => List.unmodifiable(_followingPosts);
  bool get loadingFollowing => _loadingFollowing;
  bool get loadingMoreFollowing => _loadingMoreFollowing;
  bool get followingLoaded => _followingLoaded;
  bool get followingHasMore => _followingHasMore;
  String? get followingError => _followingError;
  String? get feedError => _feedError;
  bool get loadingTrending => _loadingTrending;
  String? get trendingError => _trendingError;
  List<Map<String, dynamic>> get trending => _trendingBoard.hotWords;
  List<Map<String, dynamic>> get risingTrending => _trendingBoard.risingWords;
  int get navigationIndex => _navigationIndex;

  /// 每次导入外部作品后递增，首页据此切回「推荐」并滚到第一条。
  int get feedResetTick => _feedResetTick;
  String get connectionLabel => _connectionLabel;
  String get baseUrl => api.baseUrl;
  ThemeMode get themeMode => themeModeNotifier.value;
  String? get interactionError => _interactionError;
  List<VideoPost> get historyPosts => List.unmodifiable(_history);
  List<VideoPost> get watchLaterPosts => List.unmodifiable(_watchLater);
  List<String> get searchHistory => List.unmodifiable(_searchHistory);
  bool get hasHistory => _history.isNotEmpty;
  Set<String> get hiddenPosts => Set.unmodifiable(_hiddenPosts);
  Set<String> get hiddenAuthors => Set.unmodifiable(_hiddenAuthors);
  int get hiddenCount => _hiddenPosts.length + _hiddenAuthors.length;
  int get progressCount => _progress.length;
  List<ImConversation> get conversations => List.unmodifiable(_conversations);
  List<ImConversation> get foldedConversations =>
      List.unmodifiable(_foldedConversations);
  int get foldedUnread => _foldedConversations.fold(
    0,
    (total, conversation) => total + conversation.unread,
  );
  int get _totalUnread => [
    ..._conversations,
    ..._foldedConversations,
  ].fold(0, (total, conversation) => total + conversation.unread);
  int get unreadMessages => _unreadMessages;
  bool get loadingConversations => _loadingConversations;
  bool get conversationsLoaded => _conversationsLoaded;
  String? get conversationsError => _conversationsError;
  List<DouyinNotice> get notices => List.unmodifiable(_notices);
  bool get loadingNotices => _loadingNotices;
  String? get noticesError => _noticesError;
  int get unreadNotices => _unreadNotices;

  /// 底部「消息」与侧边栏角标：私信未读 + 通知未读。
  int get unreadTotal => _unreadMessages + _unreadNotices;
  int get noticeGroup => _noticeGroup;
  bool get noticesHasMore => _noticesHasMore;
  bool get loadingMoreNotices => _loadingMoreNotices;
  List<LiveRoom> get liveRooms => List.unmodifiable(_liveRooms);
  bool get loadingLive => _loadingLive;
  bool get loadingMoreLive => _loadingMoreLive;
  String? get liveError => _liveError;

  String get _readyLabel => hasCookie
      ? 'Cookie 登录 · 已连接'
      : api.isDefaultBase
      ? '抖音 Web 接口 · 已连接'
      : api.isWebOrigin
      ? 'Web 同源代理 · 已连接'
      : '自定义代理 · 已连接';

  Future<void> init() async {
    _preferences = await SharedPreferences.getInstance();
    final preferences = _preferences!;
    final proxy = preferences.getString('douyin_proxy');
    if (proxy != null && proxy.isNotEmpty) {
      try {
        api.configure(baseUrl: proxy);
        _connectionLabel = api.isDefaultBase
            ? '抖音 Web 接口 · 免登录'
            : '自定义代理 · 待连接';
      } on DouyinApiException {
        await preferences.remove('douyin_proxy');
      }
    } else if (kIsWeb &&
        (Uri.base.scheme == 'http' || Uri.base.scheme == 'https') &&
        Uri.base.origin != 'null') {
      // 浏览器直连抖音会被 CORS 拦截；Web 预览默认走同源代理。
      api.configure(baseUrl: Uri.base.origin);
      _connectionLabel = 'Web 同源代理 · 待连接';
    }
    final cookie = preferences.getString('douyin_cookie') ?? '';
    if (cookie.isNotEmpty) {
      try {
        api.setUserCookie(cookie);
        api.restoreTicketGuardState(
          preferences.getString('douyin_ticket_guard'),
        );
        _userCookie = cookie;
        _connectionLabel = 'Cookie 登录 · 待连接';
      } on DouyinApiException {
        await preferences.remove('douyin_cookie');
      }
    }
    await preferences.remove('dtk_base_url');
    await preferences.remove('dtk_api_key');
    await preferences.remove('profile_name');
    await preferences.remove('profile_bio');
    // 旧版本本机互动记录与本地收藏夹一律清除，不再恢复或展示。
    for (final key in const [
      'liked_posts',
      'saved_posts',
      'following_authors',
      'liked_snapshots',
      'saved_snapshots',
      'collection_folders',
    ]) {
      await preferences.remove(key);
    }
    _hiddenPosts.addAll(preferences.getStringList('hidden_posts') ?? const []);
    _hiddenAuthors.addAll(
      preferences.getStringList('hidden_authors') ?? const [],
    );
    _progress.addAll(_readProgress(preferences));
    _readMarks.addAll(_readStringMap(preferences, 'im_read_marks'));
    _mutedOverrides.addAll(_readBoolMap(preferences, 'im_muted_overrides'));
    _pinnedOverrides.addAll(_readBoolMap(preferences, 'im_pinned_overrides'));
    _history.addAll(_readPosts(preferences, 'history_posts'));
    _loadAccounts(preferences);
    _watchLater.addAll(_readPosts(preferences, 'watch_later_posts'));
    _searchHistory.addAll(
      preferences.getStringList('search_history') ?? const [],
    );
    themeModeNotifier.value = switch (preferences.getString('theme_mode')) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    final rawPreferences = preferences.getString('app_preferences');
    if (rawPreferences != null) {
      try {
        final decoded = jsonDecode(rawPreferences);
        if (decoded is Map<String, dynamic>) {
          preferencesNotifier.value = AppPreferences.fromJson(decoded);
        }
      } on FormatException {
        await preferences.remove('app_preferences');
      }
    }
    _navigationIndex = this.preferences.startupPage.navigationIndex;
    unawaited(_warmUp());
    unawaited(loadFeed());
  }

  Future<void> _warmUp() async {
    try {
      await api.warmUp();
    } catch (_) {
      // 预热失败不阻塞启动，首屏请求会再次尝试建立会话。
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (themeMode == mode) return;
    themeModeNotifier.value = mode;
    notifyListeners();
    await _preferences?.setString('theme_mode', mode.name);
  }

  Future<void> updatePreferences(AppPreferences value) async {
    if (!value.dynamicColor) {
      _dynamicCoverUrl = null;
      dynamicSeedNotifier.value = null;
    }
    preferencesNotifier.value = value;
    notifyListeners();
    await _preferences?.setString(
      'app_preferences',
      jsonEncode(value.toJson()),
    );
  }

  /// 从当前播放作品的封面提取主题色；仅在动态取色开启时生效。
  Future<void> updateDynamicColorFromPost(VideoPost? post) async {
    if (!preferences.dynamicColor) {
      _dynamicCoverUrl = null;
      return;
    }
    final url = post?.coverUrl ?? '';
    if (url.isEmpty || url == _dynamicCoverUrl) return;
    _dynamicCoverUrl = url;
    final request = ++_dynamicCoverRequest;
    if (_coverColorCache.containsKey(url)) {
      final cached = _coverColorCache[url];
      if (cached != null && request == _dynamicCoverRequest) {
        dynamicSeedNotifier.value = cached;
      }
      return;
    }
    final extractor = _coverColorExtractor ??=
        _injectedCoverColors ?? CoverColorExtractor(api);
    final color = await extractor.extract(url);
    if (_disposed) return;
    if (_coverColorCache.length >= 80) _coverColorCache.clear();
    _coverColorCache[url] = color;
    if (request != _dynamicCoverRequest || !preferences.dynamicColor) return;
    if (color != null) dynamicSeedNotifier.value = color;
  }

  Future<void> resetPreferences() async {
    preferencesNotifier.value = const AppPreferences();
    themeModeNotifier.value = ThemeMode.system;
    _dynamicCoverUrl = null;
    dynamicSeedNotifier.value = null;
    notifyListeners();
    await _preferences?.remove('app_preferences');
    await _preferences?.remove('theme_mode');
  }

  bool get videoLandscape => _videoLandscape;

  /// 切换横屏全屏看视频：锁定横向并进入沉浸式，退出时恢复竖屏与系统栏。
  Future<void> setVideoLandscape(bool enabled) async {
    if (_videoLandscape == enabled) return;
    _videoLandscape = enabled;
    notifyListeners();
    await applyVideoLandscape(enabled);
  }

  void setNavigationIndex(int value) {
    if (_navigationIndex == value) return;
    _navigationIndex = value;
    // 离开首页时一并退出横屏全屏，避免其他页面缺少底部导航。
    if (value != 0 && _videoLandscape) {
      _videoLandscape = false;
      unawaited(applyVideoLandscape(false));
    }
    notifyListeners();
  }

  bool isLiked(VideoPost post) =>
      hasCookie && (_confirmedLiked[post.id] ?? post.liked);

  bool isSaved(VideoPost post) =>
      hasCookie && (_confirmedSaved[post.id] ?? post.saved);

  bool isFollowing(VideoPost post) =>
      isFollowingAuthor(post.author.id, followStatus: post.author.followStatus);

  bool isFollowingAuthor(String authorId, {int followStatus = 0}) =>
      hasCookie &&
      authorId.isNotEmpty &&
      (_confirmedFollowStatus[authorId] ?? followStatus) != 0;

  /// 服务端 `digg_count` 已包含当前账号的点赞，只有写接口确认后才增减计数。
  int likeCountOf(VideoPost post) => hasCookie
      ? (_confirmedLikeCounts[post.id] ?? post.likeCount)
      : post.likeCount;

  /// 服务端 `collect_count` 同样已包含当前账号的收藏，收藏/取消确认后才增减。
  int collectCountOf(VideoPost post) => hasCookie
      ? (_confirmedCollectCounts[post.id] ?? post.collectCount)
      : post.collectCount;

  Future<bool> toggleLike(VideoPost post) async {
    if (!hasCookie) {
      _interactionError = '请先登录抖音后再点赞';
      notifyListeners();
      return false;
    }
    if (post.id.isEmpty) {
      _interactionError = '作品标识缺失，无法点赞';
      notifyListeners();
      return false;
    }
    // 上一次点赞请求还没确认时忽略连点，避免把同一个写请求发两次。
    if (_likingIds.contains(post.id)) return true;
    final target = !isLiked(post);
    _likingIds.add(post.id);
    try {
      await api.likePost(
        post.id,
        target,
        referer: post.webUrl.isNotEmpty ? post.webUrl : '',
      );
      _confirmedLiked[post.id] = target;
      final nextCount = likeCountOf(post) + (target ? 1 : -1);
      _confirmedLikeCounts[post.id] = nextCount < 0 ? 0 : nextCount;
      _interactionError = null;
      notifyListeners();
      return true;
    } catch (error) {
      _interactionError = _interactionMessage(error, '点赞失败，请稍后重试');
      notifyListeners();
      return false;
    } finally {
      _likingIds.remove(post.id);
    }
  }

  Future<bool> toggleSave(VideoPost post) async {
    if (!hasCookie) {
      _interactionError = '请先登录抖音后再收藏';
      notifyListeners();
      return false;
    }
    if (post.id.isEmpty) {
      _interactionError = '作品标识缺失，无法收藏';
      notifyListeners();
      return false;
    }
    if (_savingIds.contains(post.id)) return true;
    final target = !isSaved(post);
    _savingIds.add(post.id);
    try {
      await api.collectPost(
        post.id,
        target,
        awemeType: post.collectAwemeType,
        referer: post.webUrl.isNotEmpty ? post.webUrl : '',
      );
      _confirmedSaved[post.id] = target;
      final nextCount = collectCountOf(post) + (target ? 1 : -1);
      _confirmedCollectCounts[post.id] = nextCount < 0 ? 0 : nextCount;
      _interactionError = null;
      notifyListeners();
      return true;
    } catch (error) {
      _interactionError = _interactionMessage(error, '收藏失败，请稍后重试');
      notifyListeners();
      return false;
    } finally {
      _savingIds.remove(post.id);
    }
  }

  /// 把作品以私信卡片转发给已有会话的好友。
  Future<BigInt> sharePostToConversation(
    VideoPost post,
    ImConversation conversation,
  ) async {
    if (!hasCookie) {
      throw const DouyinApiException('LOGIN_REQUIRED', '转发作品需要先登录 Cookie');
    }
    if (post.id.isEmpty) {
      throw const DouyinApiException('SHARE_INVALID', '作品标识缺失，无法转发');
    }
    try {
      return await im.sendAwemeShare(post, conversation);
    } on DouyinImException catch (error) {
      throw DouyinApiException(error.code, error.message);
    }
  }

  Future<bool> toggleFollow(VideoPost post) => toggleAuthorFollow(
    post.author.id,
    uid: post.author.uid,
    followStatus: post.author.followStatus,
  );

  Future<bool> toggleAuthorFollow(
    String authorId, {
    String uid = '',
    int followStatus = 0,
  }) async {
    if (!hasCookie) {
      _interactionError = '请先登录抖音后再关注';
      notifyListeners();
      return false;
    }
    if (authorId.isEmpty) {
      _interactionError = '作者标识缺失，无法关注';
      notifyListeners();
      return false;
    }
    final target = (_confirmedFollowStatus[authorId] ?? followStatus) == 0;
    try {
      final status = await api.followAuthor(uid, authorId, target);
      _confirmedFollowStatus[authorId] = status;
      _interactionError = null;
      notifyListeners();
      return true;
    } catch (error) {
      _interactionError = _interactionMessage(error, '关注失败，请稍后重试');
      notifyListeners();
      return false;
    }
  }

  String _interactionMessage(Object error, String fallback) =>
      error is DouyinApiException ? error.message : fallback;

  void _clearConfirmedInteractions() {
    _confirmedLiked.clear();
    _confirmedSaved.clear();
    _confirmedLikeCounts.clear();
    _confirmedCollectCounts.clear();
    _confirmedFollowStatus.clear();
    _likingIds.clear();
    _savingIds.clear();
    _interactionError = null;
  }

  Future<void> recordHistory(VideoPost post) async {
    if (!preferences.recordWatchHistory || post.id.isEmpty) return;
    if (_history.isNotEmpty && _history.first.id == post.id) return;
    _history.removeWhere((item) => item.id == post.id);
    _history.insert(0, post);
    if (_history.length > _historyLimit) {
      _history.removeRange(_historyLimit, _history.length);
    }
    notifyListeners();
    await _persistPosts('history_posts', _history);
  }

  Future<void> clearHistory() async {
    if (_history.isEmpty) return;
    _history.clear();
    notifyListeners();
    await _preferences?.remove('history_posts');
  }

  /// 稍后再看：纯本地队列， Newest 在前，不与服务端同步。
  Future<void> toggleWatchLater(VideoPost post) async {
    if (post.id.isEmpty) return;
    final exists = _watchLater.any((item) => item.id == post.id);
    if (exists) {
      _watchLater.removeWhere((item) => item.id == post.id);
    } else {
      _watchLater.insert(0, post);
      if (_watchLater.length > _watchLaterLimit) {
        _watchLater.removeRange(_watchLaterLimit, _watchLater.length);
      }
    }
    notifyListeners();
    await _persistPosts('watch_later_posts', _watchLater);
  }

  bool isWatchLater(String postId) =>
      _watchLater.any((item) => item.id == postId);

  Future<void> removeWatchLater(String postId) async {
    final before = _watchLater.length;
    _watchLater.removeWhere((item) => item.id == postId);
    if (_watchLater.length == before) return;
    notifyListeners();
    await _persistPosts('watch_later_posts', _watchLater);
  }

  Future<void> clearWatchLater() async {
    if (_watchLater.isEmpty) return;
    _watchLater.clear();
    notifyListeners();
    await _preferences?.remove('watch_later_posts');
  }

  Future<void> rememberSearch(String keyword) async {
    if (!preferences.recordSearchHistory) return;
    final query = keyword.trim();
    if (query.isEmpty) return;
    _searchHistory
      ..remove(query)
      ..insert(0, query);
    if (_searchHistory.length > _searchHistoryLimit) {
      _searchHistory.removeRange(_searchHistoryLimit, _searchHistory.length);
    }
    notifyListeners();
    await _preferences?.setStringList(
      'search_history',
      _searchHistory.toList(growable: false),
    );
  }

  Future<void> clearSearchHistory() async {
    if (_searchHistory.isEmpty) return;
    _searchHistory.clear();
    notifyListeners();
    await _preferences?.remove('search_history');
  }

  /// 删除单条搜索历史；删完后同步本地存储。
  Future<void> removeSearchHistory(String keyword) async {
    final query = keyword.trim();
    if (query.isEmpty || !_searchHistory.remove(query)) return;
    notifyListeners();
    if (_searchHistory.isEmpty) {
      await _preferences?.remove('search_history');
    } else {
      await _preferences?.setStringList(
        'search_history',
        _searchHistory.toList(growable: false),
      );
    }
  }

  // ---------- 播放进度记忆 ----------

  /// 上次观看到的毫秒位置；没有记录时返回 null。
  int? progressOf(String postId) => postId.isEmpty ? null : _progress[postId];

  Future<void> saveProgress(
    String postId, {
    required Duration position,
    required Duration duration,
  }) async {
    if (postId.isEmpty || !preferences.resumePlayback) return;
    final ms = position.inMilliseconds;
    // 开头几秒不值得记；接近结尾视为看完，直接清掉记录。
    if (ms < 3000) return;
    if (duration.inMilliseconds > 0 && ms >= duration.inMilliseconds - 5000) {
      await clearProgress(postId);
      return;
    }
    final previous = _progress[postId];
    if (previous != null && (ms - previous).abs() < 1000) return;
    _progress[postId] = ms;
    if (_progress.length > _progressLimit) {
      _progress.remove(_progress.keys.first);
    }
    await _persistProgress();
  }

  Future<void> clearProgress(String postId) async {
    if (postId.isEmpty || _progress.remove(postId) == null) return;
    await _persistProgress();
  }

  Future<void> clearAllProgress() async {
    if (_progress.isEmpty) return;
    _progress.clear();
    notifyListeners();
    await _preferences?.remove('playback_progress');
  }

  // ---------- 不感兴趣 / 屏蔽 ----------

  bool isHidden(VideoPost post) =>
      _hiddenPosts.contains(post.id) ||
      (post.author.id.isNotEmpty && _hiddenAuthors.contains(post.author.id));

  bool isAuthorHidden(String authorId) =>
      authorId.isNotEmpty && _hiddenAuthors.contains(authorId);

  Future<void> hidePost(VideoPost post, {bool alsoAuthor = false}) async {
    if (post.id.isEmpty) return;
    // 登录态下把「不感兴趣」上报抖音（MyDouyin MarkNotInterested）；失败不影响本地隐藏。
    if (hasCookie) unawaited(_reportNotInterested(post.id));
    _hiddenPosts.add(post.id);
    if (alsoAuthor && post.author.id.isNotEmpty) {
      _hiddenAuthors.add(post.author.id);
    }
    _posts.removeWhere(isHidden);
    _followingPosts.removeWhere(isHidden);
    notifyListeners();
    await _persistSet('hidden_posts', _hiddenPosts);
    if (alsoAuthor) await _persistSet('hidden_authors', _hiddenAuthors);
    // 屏蔽后列表可能过短，自动补一些新作品。
    if (_posts.length < 3) unawaited(loadMoreFeed());
  }

  Future<void> _reportNotInterested(String postId) async {
    try {
      await api.markNotInterested(postId);
    } catch (_) {
      // 反馈上报失败时保留本地隐藏，用户无感知。
    }
  }

  /// 把作品收藏到指定抖音收藏夹：未收藏时先收藏，再移入目标收藏夹。
  Future<void> saveToCollectionFolder(
    VideoPost post,
    RemoteCollection folder,
  ) async {
    if (!hasCookie) {
      throw const DouyinApiException('LOGIN_REQUIRED', '收藏到收藏夹需要先登录 Cookie');
    }
    if (post.id.isEmpty || !folder.isUsable) {
      throw const DouyinApiException('COLLECT_FOLDER_INVALID', '作品或收藏夹信息不完整');
    }
    if (!isSaved(post)) {
      await api.collectPost(
        post.id,
        true,
        awemeType: post.collectAwemeType,
        referer: post.webUrl.isNotEmpty ? post.webUrl : '',
      );
      _confirmedSaved[post.id] = true;
      final nextCount = collectCountOf(post) + 1;
      _confirmedCollectCounts[post.id] = nextCount;
      notifyListeners();
    }
    await api.moveToCollectionFolder(post.id, folder);
  }

  Future<void> unhidePost(String postId) async {
    if (postId.isEmpty || !_hiddenPosts.remove(postId)) return;
    await _persistSet('hidden_posts', _hiddenPosts);
  }

  Future<void> unhideAuthor(String authorId) async {
    if (authorId.isEmpty || !_hiddenAuthors.remove(authorId)) return;
    await _persistSet('hidden_authors', _hiddenAuthors);
  }

  Future<void> clearHidden() async {
    if (hiddenCount == 0) return;
    _hiddenPosts.clear();
    _hiddenAuthors.clear();
    notifyListeners();
    await _preferences?.remove('hidden_posts');
    await _preferences?.remove('hidden_authors');
  }

  Future<String> connect({required String baseUrl}) async {
    _setBusy(true);
    try {
      api.configure(baseUrl: baseUrl);
      final label = await api.checkConnection();
      _resetFollowingFeed();
      if (api.isDefaultBase) {
        await _preferences?.remove('douyin_proxy');
      } else {
        await _preferences?.setString('douyin_proxy', api.baseUrl);
      }
      _connectionLabel = _readyLabel;
      _clearConfirmedInteractions();
      unawaited(loadFeed(force: true));
      return label;
    } finally {
      _setBusy(false);
    }
  }

  Future<String> loginWithCookie(String cookie) async {
    final previous = _userCookie;
    final previousTicket = api.exportTicketGuardState();
    _setBusy(true);
    try {
      final normalized = extractCookie(cookie);
      if (normalized == null) {
        throw const DouyinApiException(
          'INVALID_COOKIE',
          '没有从粘贴内容中识别到 Cookie，请复制 www.douyin.com 的请求头或 cURL',
        );
      }
      api.setUserCookie(normalized);
      final label = await api.checkLogin();
      _userCookie = normalized;
      await _preferences?.setString('douyin_cookie', _userCookie);
      final ticketState = api.exportTicketGuardState();
      if (ticketState.isNotEmpty) {
        await _preferences?.setString('douyin_ticket_guard', ticketState);
      } else {
        await _preferences?.remove('douyin_ticket_guard');
      }
      await _upsertAccount(normalized);
      _connectionLabel = _readyLabel;
      _clearConfirmedInteractions();
      _resetFollowingFeed();
      unawaited(loadFeed(force: true));
      return label;
    } catch (_) {
      _userCookie = previous;
      if (previous.isEmpty) {
        api.clearUserCookie();
      } else {
        api.setUserCookie(previous);
      }
      api.resetTicketGuard();
      if (previousTicket.isNotEmpty) {
        api.restoreTicketGuardState(previousTicket);
      }
      rethrow;
    } finally {
      _setBusy(false);
    }
  }

  // ---------------------------------------------------------------------------
  // 多账号档案：本地保存多份登录 Cookie，支持一键切换（纯本机存储）。
  // ---------------------------------------------------------------------------

  /// 一份已保存的账号档案；[id] 取 Cookie 的 sessionid，作为唯一键。
  static SavedAccount parseSavedAccount(Map<String, dynamic> json) =>
      SavedAccount(
        id: json['id'] is String ? json['id'] as String : '',
        label: json['label'] is String ? json['label'] as String : '',
        cookie: json['cookie'] is String ? json['cookie'] as String : '',
      );

  List<SavedAccount> _accounts = <SavedAccount>[];

  List<SavedAccount> get savedAccounts => List.unmodifiable(_accounts);

  /// 当前登录账号对应的档案 id；未在档案中的登录态返回空串。
  String get activeAccountId {
    final session = api.sessionCookieMap()['sessionid'] ??
        api.sessionCookieMap()['sessionid_ss'] ??
        '';
    return session;
  }

  Future<void> _persistAccounts() async {
    final encoded = jsonEncode(
      _accounts
          .map((account) => {
                'id': account.id,
                'label': account.label,
                'cookie': account.cookie,
              })
          .toList(growable: false),
    );
    await _preferences?.setString('douyin_accounts', encoded);
  }

  void _loadAccounts(SharedPreferences preferences) {
    final raw = preferences.getString('douyin_accounts');
    if (raw == null || raw.isEmpty) return;
    try {
      final list = jsonDecode(raw);
      if (list is! List) return;
      _accounts = list
          .whereType<Map<String, dynamic>>()
          .map(parseSavedAccount)
          .where((account) => account.id.isNotEmpty && account.cookie.isNotEmpty)
          .toList();
    } catch (_) {
      _accounts = <SavedAccount>[];
    }
  }

  /// 把 Cookie 加入档案（已存在时仅刷新 Cookie，不动备注名）。
  Future<SavedAccount> _upsertAccount(String cookie) async {
    final session = api.sessionCookieMap()['sessionid'] ??
        api.sessionCookieMap()['sessionid_ss'] ??
        '';
    if (session.isEmpty) {
      throw const DouyinApiException(
        'ACCOUNT_ID_MISSING',
        'Cookie 里没有 sessionid，无法保存账号档案',
      );
    }
    final index = _accounts.indexWhere((account) => account.id == session);
    if (index >= 0) {
      _accounts[index] = _accounts[index].withCookie(cookie);
    } else {
      _accounts = [
        ..._accounts,
        SavedAccount(id: session, label: '', cookie: cookie),
      ];
    }
    await _persistAccounts();
    return _accounts[index >= 0 ? index : _accounts.length - 1];
  }

  /// 修改档案备注名；空备注回落到 sessionid 尾号。
  Future<void> renameAccount(String id, String label) async {
    final index = _accounts.indexWhere((account) => account.id == id);
    if (index < 0) return;
    _accounts[index] = _accounts[index].withLabel(label);
    await _persistAccounts();
    notifyListeners();
  }

  /// 删除账号档案；正在登录的档案不允许删除。
  Future<void> removeAccount(String id) async {
    if (id == activeAccountId) {
      throw const DouyinApiException(
        'ACCOUNT_ACTIVE',
        '该账号正在登录，请先切换到其他账号再删除',
      );
    }
    _accounts = _accounts.where((account) => account.id != id).toList();
    await _persistAccounts();
    notifyListeners();
  }

  /// 切换到已保存的账号：先保存当前登录态，再复用 Cookie 登录校验链路。
  Future<String> switchToAccount(SavedAccount account) async {
    if (account.id == activeAccountId) return _connectionLabel;
    if (_userCookie.isNotEmpty) {
      try {
        await _upsertAccount(_userCookie);
      } on DouyinApiException {
        // 当前 Cookie 缺 sessionid 时跳过保存，直接尝试切换。
      }
    }
    return loginWithCookie(account.cookie);
  }

  /// 打开（或置前）宿主机上的真实抖音窗口，用于扫码登录或在同一环境过滑块验证。
  Future<bool> openDouyinWindow({String url = 'https://www.douyin.com/'}) {
    return api.openDouyinPageWindow(url: url);
  }

  /// 从已打开的抖音窗口同步 Cookie 并完成登录校验。
  Future<String> syncLoginFromDouyinWindow() async {
    final cookies = await api.pullPageWindowCookies();
    final session = cookies['sessionid'] ?? cookies['sessionid_ss'] ?? '';
    if (session.isEmpty) {
      throw const DouyinApiException(
        'NO_SESSION_IN_WINDOW',
        '抖音窗口里还没有登录凭证，请先在该窗口扫码登录后再点同步',
      );
    }
    final raw = cookies.entries
        .where((entry) => entry.value.isNotEmpty)
        .map((entry) => '${entry.key}=${entry.value}')
        .join('; ');
    return loginWithCookie(raw);
  }

  DouyinMobilePageBridge? _inAppBridge;
  DouyinMobilePageBridge? get inAppPageBridge {
    final bridge = api.mobilePageBridge;
    if (bridge != null && !identical(_inAppBridge, bridge)) {
      _inAppBridge = bridge;
      bridge.onCookiesExported = _adoptInAppWebCookies;
    }
    return bridge;
  }

  /// 把内置抖音 WebView 弹窗里完成登录后的 Cookie 持久化为 App 的登录会话。
  void _adoptInAppWebCookies(Map<String, String> cookies) {
    final session =
        (cookies['sessionid'] ?? '').isNotEmpty ||
        (cookies['sessionid_ss'] ?? '').isNotEmpty;
    if (!session) return;
    final incomingSid = cookies['sessionid'] ?? cookies['sessionid_ss'] ?? '';
    final currentSid =
        api.sessionCookieMap()['sessionid'] ??
        api.sessionCookieMap()['sessionid_ss'] ??
        '';
    if (hasCookie && incomingSid == currentSid) return;
    final raw = cookies.entries
        .where((entry) => entry.key.isNotEmpty && entry.value.isNotEmpty)
        .map((entry) => '${entry.key}=${entry.value}')
        .join('; ');
    try {
      api.setUserCookie(raw);
      _userCookie = api.userCookie;
      unawaited(_preferences?.setString('douyin_cookie', _userCookie));
      final ticketState = api.exportTicketGuardState();
      if (ticketState.isNotEmpty) {
        unawaited(_preferences?.setString('douyin_ticket_guard', ticketState));
      } else {
        unawaited(_preferences?.remove('douyin_ticket_guard'));
      }
      _connectionLabel = _readyLabel;
      _clearConfirmedInteractions();
      _resetFollowingFeed();
      notifyListeners();
    } on DouyinApiException {
      // Cookie 无效时忽略，不把当前登录态改坏。
    }
  }

  Future<bool> openInAppWebLogin() async {
    final bridge = inAppPageBridge;
    if (bridge == null || !bridge.isSupported) return false;
    return bridge.presentPage(cookies: api.sessionCookieMap());
  }

  Future<void> logout() async {
    api.clearUserCookie();
    _userCookie = '';
    await _preferences?.remove('douyin_cookie');
    await _preferences?.remove('douyin_ticket_guard');
    _connectionLabel = api.isDefaultBase ? '抖音 Web 接口 · 免登录' : '自定义代理 · 待连接';
    _clearConfirmedInteractions();
    _resetFollowingFeed();
    _conversations.clear();
    _foldedConversations.clear();
    _mutedOverrides.clear();
    _pinnedOverrides.clear();
    await _preferences?.remove('im_muted_overrides');
    await _preferences?.remove('im_pinned_overrides');
    _notices.clear();
    _conversationsLoaded = false;
    _conversationsError = null;
    _noticesError = null;
    _unreadMessages = 0;
    _unreadNotices = 0;
    _noticeGroup = 700;
    _noticeMaxTime = 0;
    _noticesHasMore = false;
    _loadingMoreNotices = false;
    notifyListeners();
    unawaited(loadFeed(force: true));
  }

  Future<void> loadFeed({bool force = false}) async {
    if (_loadingFeed) return;
    if (_posts.isNotEmpty && !force && _feedError == null) return;
    _loadingFeed = true;
    _feedError = null;
    notifyListeners();
    const feedTarget = 12;
    final collected = <String, VideoPost>{};
    DouyinApiException? apiError;
    for (var round = 0; round < 6; round++) {
      try {
        final page = await api.fetchFeed(count: feedTarget);
        for (final post in page.items) {
          if (isHidden(post)) continue;
          collected.putIfAbsent(post.id, () => post);
        }
        if (collected.length >= feedTarget || page.items.isEmpty) break;
      } on DouyinApiException catch (error) {
        apiError = error;
        break;
      } catch (_) {
        break;
      }
    }
    if (collected.isEmpty) {
      _feedError = apiError?.message ?? '推荐流加载失败，请检查网络后重试';
      _loadingFeed = false;
      notifyListeners();
      return;
    }
    final imported = _posts
        .where((post) => _imported.contains(post.id))
        .toList(growable: false);
    final known = imported.map((post) => post.id).toSet();
    _posts
      ..clear()
      ..addAll(imported)
      ..addAll(collected.values.where((post) => known.add(post.id)));
    _connectionLabel = _readyLabel;
    _loadingFeed = false;
    notifyListeners();
  }

  /// 匿名推荐接口没有翻页游标，每次只返回 1~2 条；滑到列表底部时
  /// 持续请求多轮并去重追加，实现无限推荐流。
  Future<void> loadMoreFeed() async {
    if (_loadingFeed || _loadingMoreFeed) return;
    _loadingMoreFeed = true;
    final known = _posts.map((post) => post.id).toSet();
    var added = 0;
    var emptyRounds = 0;
    for (var round = 0; round < 8 && added < 6; round++) {
      try {
        final page = await api.fetchFeed(count: 12);
        var fresh = 0;
        for (final post in page.items) {
          if (!known.add(post.id)) continue;
          if (isHidden(post)) continue;
          _posts.add(post);
          fresh++;
        }
        added += fresh;
        emptyRounds = fresh == 0 ? emptyRounds + 1 : 0;
        if (page.items.isEmpty || emptyRounds >= 2) break;
      } catch (_) {
        break;
      }
    }
    _loadingMoreFeed = false;
    if (added > 0) {
      _connectionLabel = _readyLabel;
      notifyListeners();
    }
  }

  /// 关注视频流只使用登录 Cookie 请求抖音接口，不提供本地关注回退。
  Future<void> loadFollowingFeed({bool force = false}) async {
    if (_loadingFollowing) return;
    if (!hasCookie) {
      _followingError = '关注视频流需要先登录 Cookie';
      _followingLoaded = false;
      notifyListeners();
      return;
    }
    if (_followingLoaded && !force && _followingError == null) return;
    _loadingFollowing = true;
    _followingError = null;
    notifyListeners();
    try {
      final page = await api.fetchFollowingFeed();
      _followingPosts
        ..clear()
        ..addAll(page.items.where((post) => !isHidden(post)));
      _followingCursor = page.cursor;
      _followingHasMore = page.hasMore;
      _followingLoaded = true;
      _connectionLabel = _readyLabel;
    } on DouyinApiException catch (error) {
      _followingError = error.message;
    } catch (_) {
      _followingError = '关注视频流加载失败，请稍后重试';
    } finally {
      _loadingFollowing = false;
      notifyListeners();
    }
  }

  Future<void> loadMoreFollowing() async {
    if (!hasCookie ||
        _loadingFollowing ||
        _loadingMoreFollowing ||
        !_followingHasMore) {
      return;
    }
    _loadingMoreFollowing = true;
    notifyListeners();
    try {
      final page = await api.fetchFollowingFeed(cursor: _followingCursor);
      final known = _followingPosts.map((post) => post.id).toSet();
      _followingPosts.addAll(
        page.items.where((post) => known.add(post.id) && !isHidden(post)),
      );
      _followingCursor = page.cursor;
      _followingHasMore = page.hasMore;
    } catch (_) {
      _followingHasMore = false;
    } finally {
      _loadingMoreFollowing = false;
      notifyListeners();
    }
  }

  void _resetFollowingFeed() {
    _followingPosts.clear();
    _followingCursor = null;
    _followingHasMore = true;
    _followingLoaded = false;
    _followingError = null;
    _loadingFollowing = false;
    _loadingMoreFollowing = false;
  }

  Future<int> importVideo(String url) async {
    _setBusy(true);
    try {
      final post = await api.fetchPost(url);
      _imported.add(post.id);
      _posts.removeWhere((item) => item.id == post.id);
      _posts.insert(0, post);
      notifyListeners();
      try {
        final related = await api.fetchRelated(post);
        for (final item in related) {
          if (!_posts.any((existing) => existing.id == item.id)) {
            _posts.add(item);
          }
        }
      } on DouyinApiException {
        // 主作品已解析成功，相关推荐失败不影响播放。
      }
      _navigationIndex = 0;
      _feedResetTick += 1;
      notifyListeners();
      return _posts.length;
    } finally {
      _setBusy(false);
    }
  }

  Future<CommentPage> comments(VideoPost post, {String? cursor}) {
    return api.fetchComments(post, cursor: cursor);
  }

  Future<PostComment?> publishComment(
    VideoPost post,
    String text, {
    String? replyId,
    String? replyToReplyId,
  }) {
    return api.publishComment(
      post.id,
      text,
      replyId: replyId,
      replyToReplyId: replyToReplyId,
    );
  }

  final Map<String, VideoAuthor> _peerProfiles = {};

  /// 私信会话头像所需的对端资料，按 sec_uid 缓存，避免滚动时重复请求。
  VideoAuthor? cachedPeerProfile(String secUid) =>
      secUid.isEmpty ? null : _peerProfiles[secUid];

  Future<VideoAuthor> fetchPeerProfile(String secUid) async {
    final cached = _peerProfiles[secUid];
    if (cached != null) return cached;
    final author = await api.fetchUserProfile(secUid);
    _peerProfiles[secUid] = author;
    return author;
  }

  /// 批量加载单聊好友备注；失败时保留昵称，不影响会话列表。
  Future<void> _applyConversationRemarks(
    List<ImConversation> conversations,
  ) async {
    final secUids = conversations
        .where((item) => item.type == 1 && item.peerSecUid.isNotEmpty)
        .map((item) => item.peerSecUid)
        .toSet()
        .toList(growable: false);
    if (secUids.isEmpty) return;
    try {
      final users = await api.fetchImUserInfos(secUids);
      final remarks = {
        for (final user in users)
          if (user.secUid.isNotEmpty && user.remarkName.isNotEmpty)
            user.secUid: user.remarkName,
      };
      if (remarks.isEmpty) return;
      for (var index = 0; index < conversations.length; index++) {
        final remark = remarks[conversations[index].peerSecUid];
        if (remark != null) {
          conversations[index] = conversations[index].copyWith(remark: remark);
        }
      }
    } catch (_) {
      // 备注是辅助信息，接口失败时按昵称显示。
    }
  }

  /// 私信会话列表。
  Future<void> loadConversations({bool force = false}) async {
    if (_loadingConversations) return;
    if (!hasCookie) {
      _conversations.clear();
      _conversationsLoaded = false;
      _conversationsError = '私信需要先登录抖音 Cookie';
      _unreadMessages = 0;
      notifyListeners();
      return;
    }
    if (_conversationsLoaded && !force) return;
    _loadingConversations = true;
    _conversationsError = null;
    notifyListeners();
    try {
      final list = await im.loadConversations();
      final visible = <ImConversation>[];
      final folded = <ImConversation>[];
      for (final conversation in list) {
        final item = _applyConversationFlags(_applyReadMark(conversation));
        if (item.isFolded) {
          folded.add(item);
        } else if (!item.hiddenInMainList) {
          visible.add(item);
        }
      }
      _pruneReadMarks(list);
      await _applyConversationRemarks(visible);
      await _applyConversationRemarks(folded);
      // 置顶会话排在最前，其余保持服务端顺序。
      _conversations
        ..clear()
        ..addAll(visible.where((item) => item.pinned))
        ..addAll(visible.where((item) => !item.pinned));
      _foldedConversations
        ..clear()
        ..addAll(folded);
      _unreadMessages = _totalUnread;
      _conversationsLoaded = true;
    } on DouyinImException catch (error) {
      _conversationsError = error.message;
    } catch (_) {
      _conversationsError = '私信列表加载失败，请稍后重试';
    } finally {
      _loadingConversations = false;
      notifyListeners();
    }
  }

  /// 在会话列表里查找与指定作者的私信；本地没有缓存时强制刷新一次。
  Future<ImConversation?> findConversationWith(String secUid) async {
    final target = secUid.trim();
    if (target.isEmpty) return null;
    ImConversation? match() {
      for (final list in [_conversations, _foldedConversations]) {
        for (final item in list) {
          if (item.type == 1 && item.peerSecUid == target) return item;
        }
      }
      return null;
    }

    final cached = match();
    if (cached != null) return cached;
    await loadConversations(force: true);
    return match();
  }

  /// 打开或主动发起与某位作者的私信会话。
  ///
  /// 已有会话直接返回；没有时解析对方的数字 uid，用官方 609 创建单聊。
  Future<ImConversation> startConversationWith(VideoAuthor author) async {
    if (!hasCookie) {
      throw const DouyinImException('NO_LOGIN', '私信需要先登录抖音 Cookie');
    }
    final existing = await findConversationWith(author.id);
    if (existing != null) return existing;
    var uid = author.uid.trim();
    if (uid.isEmpty) {
      uid = (await api.resolveUserId(author.id)).trim();
    }
    final peer = BigInt.tryParse(uid);
    if (peer == null || peer <= BigInt.zero) {
      throw const DouyinImException('TARGET', '没有获取到对方的用户 ID，暂时无法发起私信');
    }
    final created = await im.createConversation(peerUid: peer);
    final conversation = created.copyWith(
      name: created.name.isEmpty ? author.nickname : created.name,
      avatar: created.avatar.isEmpty ? author.avatarUrl : created.avatar,
      peerSecUid: author.id,
      peerUid: peer,
    );
    _conversations.removeWhere((item) => item.id == conversation.id);
    _conversations.insert(0, conversation);
    notifyListeners();
    return conversation;
  }

  /// 已读标记只覆盖标记时的最后一条消息；出现新消息时自动失效。
  ImConversation _applyReadMark(ImConversation conversation) {
    final marked = _readMarks[conversation.id];
    if (marked == null) return conversation;
    final lastId = conversation.lastMessage?.id ?? '';
    if (lastId.isNotEmpty && lastId != marked) {
      _readMarks.remove(conversation.id);
      unawaited(_persistReadMarks());
      return conversation;
    }
    if (conversation.unread == 0) return conversation;
    return conversation.copyWith(readBadge: conversation.badge);
  }

  /// 清理已经不在会话列表里的已读标记，避免本地记录无限增长。
  void _pruneReadMarks(Iterable<ImConversation> conversations) {
    final ids = conversations.map((item) => item.id).toSet();
    final before = _readMarks.length;
    _readMarks.removeWhere((id, _) => !ids.contains(id));
    if (_readMarks.length != before) unawaited(_persistReadMarks());
  }

  ImConversation _applyConversationFlags(ImConversation conversation) {
    final muted = _mutedOverrides[conversation.id];
    final pinned = _pinnedOverrides[conversation.id];
    if (muted == null && pinned == null) return conversation;
    return conversation.copyWith(
      muted: muted ?? conversation.muted,
      pinned: pinned ?? conversation.pinned,
    );
  }

  void _replaceConversation(ImConversation conversation) {
    for (final list in [_conversations, _foldedConversations]) {
      final index = list.indexWhere((item) => item.id == conversation.id);
      if (index >= 0) list[index] = conversation;
    }
    final ordered = <ImConversation>[
      ..._conversations.where((item) => item.pinned),
      ..._conversations.where((item) => !item.pinned),
    ];
    _conversations
      ..clear()
      ..addAll(ordered);
  }

  /// 切换会话「消息免打扰」：先本机生效，再同步到抖音服务端。
  ///
  /// 返回是否已同步到服务端；离线或未登录时保留本机覆盖，返回 false。
  Future<bool> setConversationMuted(
    ImConversation conversation,
    bool muted,
  ) async {
    if (conversation.id.isEmpty) return false;
    _mutedOverrides[conversation.id] = muted;
    _replaceConversation(conversation.copyWith(muted: muted));
    notifyListeners();
    await _preferences?.setString(
      'im_muted_overrides',
      jsonEncode(_mutedOverrides),
    );
    if (!hasCookie) return false;
    try {
      await im.setConversationSetting(conversation, muted: muted);
      // 同步成功后以服务端为准，移除本机覆盖避免压住其他设备的修改。
      _mutedOverrides.remove(conversation.id);
      await _preferences?.setString(
        'im_muted_overrides',
        jsonEncode(_mutedOverrides),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 切换会话「置顶聊天」：本机立即重排，再同步到抖音服务端。
  ///
  /// 返回是否已同步到服务端；失败时保留本机覆盖，返回 false。
  Future<bool> setConversationPinned(
    ImConversation conversation,
    bool pinned,
  ) async {
    if (conversation.id.isEmpty) return false;
    _pinnedOverrides[conversation.id] = pinned;
    _replaceConversation(conversation.copyWith(pinned: pinned));
    notifyListeners();
    await _preferences?.setString(
      'im_pinned_overrides',
      jsonEncode(_pinnedOverrides),
    );
    if (!hasCookie) return false;
    try {
      await im.setConversationSetting(conversation, pinned: pinned);
      _pinnedOverrides.remove(conversation.id);
      await _preferences?.setString(
        'im_pinned_overrides',
        jsonEncode(_pinnedOverrides),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> markConversationRead(ImConversation conversation) async {
    final mark = conversation.lastMessage?.id ?? '';
    if (_readMarks[conversation.id] != mark) {
      _readMarks[conversation.id] = mark;
      await _persistReadMarks();
    }
    // 同步向抖音推进服务端 read_index（MyDouyin MarkChatRead）；失败保留本机已读。
    if (hasCookie) unawaited(_reportConversationRead(conversation));
    var changed = false;
    for (final list in [_conversations, _foldedConversations]) {
      final index = list.indexWhere((item) => item.id == conversation.id);
      if (index < 0) continue;
      final current = list[index];
      if (current.unread == 0) continue;
      list[index] = current.copyWith(readBadge: current.badge);
      changed = true;
    }
    if (!changed) return;
    _unreadMessages = _totalUnread;
    notifyListeners();
  }

  Future<void> _reportConversationRead(ImConversation conversation) async {
    try {
      await im.markConversationRead(conversation);
    } catch (_) {
      // 服务端已读上报失败不影响本机已读状态。
    }
  }

  /// 通知中心。[group] 为 null 时沿用当前分组，切换分组会强制重载。
  Future<void> loadNotices({
    bool force = false,
    int? group,
    bool markRead = false,
  }) async {
    if (_loadingNotices) return;
    final targetGroup = group ?? _noticeGroup;
    final groupChanged = targetGroup != _noticeGroup;
    _noticeGroup = targetGroup;
    if (!hasCookie) {
      _notices.clear();
      _noticesError = '通知需要先登录抖音 Cookie';
      _unreadNotices = 0;
      notifyListeners();
      return;
    }
    if (!groupChanged && _notices.isNotEmpty && !force && !markRead) return;
    _loadingNotices = true;
    _noticesError = null;
    notifyListeners();
    try {
      final page = await api.fetchNoticesPage(
        group: _noticeGroup,
        markRead: markRead,
      );
      _notices
        ..clear()
        ..addAll(page.items);
      _noticeMaxTime = page.maxTime;
      _noticesHasMore = page.hasMore;
      if (markRead) _unreadNotices = 0;
    } on DouyinApiException catch (error) {
      _noticesError = error.message;
    } catch (_) {
      _noticesError = '通知加载失败，请稍后重试';
    } finally {
      _loadingNotices = false;
      notifyListeners();
    }
  }

  /// 加载当前分组的下一页通知（游标为上一页响应的 `max_time`）。
  Future<void> loadMoreNotices() async {
    if (_loadingNotices || _loadingMoreNotices) return;
    if (!_noticesHasMore || !hasCookie) return;
    _loadingMoreNotices = true;
    notifyListeners();
    try {
      final page = await api.fetchNoticesPage(
        group: _noticeGroup,
        maxTime: _noticeMaxTime,
      );
      final known = _notices.map((item) => item.id).toSet();
      _notices.addAll(page.items.where((item) => known.add(item.id)));
      _noticeMaxTime = page.maxTime;
      _noticesHasMore = page.hasMore;
    } catch (_) {
      // 翻页失败保留当前列表，下次滚动到底部再试。
    } finally {
      _loadingMoreNotices = false;
      notifyListeners();
    }
  }

  /// 未读通知总数，用于底部「消息」与通知页签角标；失败时静默忽略。
  Future<void> loadNoticeUnread() async {
    if (!hasCookie) {
      if (_unreadNotices != 0) {
        _unreadNotices = 0;
        notifyListeners();
      }
      return;
    }
    try {
      final total = await api.fetchNoticeUnreadCount();
      if (total == _unreadNotices) return;
      _unreadNotices = total;
      notifyListeners();
    } catch (_) {
      // 角标只是提示，读取失败不影响通知列表。
    }
  }

  /// 把当前分组通知标记为已读（服务端 is_mark_read=1），并同步列表与角标。
  Future<void> markNoticesRead() async {
    if (!hasCookie || _unreadNotices == 0) return;
    if (_loadingNotices) return;
    _loadingNotices = true;
    notifyListeners();
    try {
      final page = await api.fetchNoticesPage(
        group: _noticeGroup,
        markRead: true,
      );
      _notices
        ..clear()
        ..addAll(page.items);
      _noticeMaxTime = page.maxTime;
      _noticesHasMore = page.hasMore;
      _unreadNotices = 0;
      _noticesError = null;
    } on DouyinApiException catch (error) {
      _noticesError = error.message;
    } catch (_) {
      // 标记已读失败时保留未读角标，下次进入再试。
    } finally {
      _loadingNotices = false;
      notifyListeners();
    }
  }

  /// 直播推荐列表。
  Future<void> loadLive({bool refresh = false}) async {
    if (_loadingLive) return;
    if (!refresh && _liveRooms.isNotEmpty) return;
    _loadingLive = true;
    _liveError = null;
    notifyListeners();
    try {
      final rooms = await liveApi.feed(count: 18, refresh: refresh);
      if (refresh) _liveRooms.clear();
      final known = _liveRooms.map((room) => room.id).toSet();
      _liveRooms.addAll(rooms.where((room) => known.add(room.id)));
    } on DouyinApiException catch (error) {
      _liveError = error.message;
    } catch (_) {
      _liveError = '直播列表加载失败，请稍后重试';
    } finally {
      _loadingLive = false;
      notifyListeners();
    }
  }

  Future<void> loadMoreLive() async {
    if (_loadingLive || _loadingMoreLive) return;
    _loadingMoreLive = true;
    notifyListeners();
    try {
      final rooms = await liveApi.feed(count: 12);
      final known = _liveRooms.map((room) => room.id).toSet();
      _liveRooms.addAll(rooms.where((room) => known.add(room.id)));
    } catch (_) {
      // 翻页失败不打断已有列表。
    } finally {
      _loadingMoreLive = false;
      notifyListeners();
    }
  }

  Future<void> loadTrending({bool force = false}) async {
    if (_loadingTrending || (trending.isNotEmpty && !force)) return;
    _loadingTrending = true;
    _trendingError = null;
    notifyListeners();
    try {
      _trendingBoard = await api.fetchTrending();
    } on DouyinApiException catch (error) {
      _trendingError = error.message;
      rethrow;
    } catch (_) {
      _trendingError = '热榜暂时无法加载，请检查网络';
      rethrow;
    } finally {
      _loadingTrending = false;
      notifyListeners();
    }
  }

  Future<void> _persistSet(String key, Set<String> value) async {
    await _preferences?.setStringList(key, value.toList(growable: false));
  }

  Future<void> _persistPosts(String key, Iterable<VideoPost> posts) async {
    final encoded = jsonEncode(posts.map((post) => post.toJson()).toList());
    await _preferences?.setString(key, encoded);
  }

  Future<void> _persistProgress() async {
    await _preferences?.setString('playback_progress', jsonEncode(_progress));
  }

  Future<void> _persistReadMarks() async {
    await _preferences?.setString('im_read_marks', jsonEncode(_readMarks));
  }

  Map<String, bool> _readBoolMap(SharedPreferences preferences, String key) {
    final raw = preferences.getString(key);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final result = <String, bool>{};
      for (final entry in decoded.entries) {
        if (entry.key is String && entry.value is bool) {
          result[entry.key as String] = entry.value as bool;
        }
      }
      return result;
    } on FormatException {
      return const {};
    }
  }

  Map<String, String> _readStringMap(
    SharedPreferences preferences,
    String key,
  ) {
    final raw = preferences.getString(key);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final result = <String, String>{};
      for (final entry in decoded.entries) {
        final entryKey = entry.key;
        final value = entry.value;
        if (entryKey is String && value is String) {
          result[entryKey] = value;
        }
      }
      return result;
    } catch (_) {
      return const {};
    }
  }

  Map<String, int> _readProgress(SharedPreferences preferences) {
    final raw = preferences.getString('playback_progress');
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final result = <String, int>{};
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is num && value > 0) {
          result[key] = value.toInt();
        }
      }
      return result;
    } catch (_) {
      return const {};
    }
  }

  List<VideoPost> _readPosts(SharedPreferences preferences, String key) {
    final raw = preferences.getString(key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return list
          .whereType<Map<String, dynamic>>()
          .map(VideoPost.fromSnapshot)
          .where((post) => post.id.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  void _setBusy(bool value) {
    _busy = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    api.close();
    _coverColorExtractor?.close();
    dynamicSeedNotifier.dispose();
    themeModeNotifier.dispose();
    preferencesNotifier.dispose();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }
}

/// 已保存的账号档案：一份登录 Cookie 的本地快照。
class SavedAccount {
  const SavedAccount({
    required this.id,
    required this.label,
    required this.cookie,
  });

  /// Cookie 的 sessionid，作为档案唯一键。
  final String id;

  /// 用户备注名；为空时 UI 回落到 sessionid 尾号展示。
  final String label;
  final String cookie;

  SavedAccount withCookie(String newCookie) => SavedAccount(
        id: id,
        label: label,
        cookie: newCookie,
      );

  SavedAccount withLabel(String newLabel) => SavedAccount(
        id: id,
        label: newLabel.trim(),
        cookie: cookie,
      );

  /// 展示名：备注优先，否则用 sessionid 尾 6 位。
  String get displayName =>
      label.isNotEmpty ? label : (id.length > 6 ? '…${id.substring(id.length - 6)}' : id);
}

class AppScope extends InheritedNotifier<AppController> {
  const AppScope({
    super.key,
    required AppController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope is missing from the widget tree');
    return scope!.notifier!;
  }
}
