import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_preferences.dart';
import '../models/collection_folder.dart';
import '../models/im_models.dart';
import '../models/live_room.dart';
import '../models/trending_board.dart';
import '../models/video_post.dart';
import '../services/cookie_parser.dart';
import '../services/cover_color.dart';
import '../services/douyin_im_api.dart';
import '../services/douyin_live_api.dart';
import '../services/douyin_web_api.dart';

class AppController extends ChangeNotifier {
  AppController({
    DouyinWebApi? api,
    DouyinImApi? im,
    CoverColorExtractor? coverColors,
  }) : api = api ?? DouyinWebApi(),
       // ignore: prefer_initializing_formals
       _im = im,
       _injectedCoverColors = coverColors;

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
  final List<VideoPost> _posts = <VideoPost>[];
  final List<VideoPost> _followingPosts = <VideoPost>[];
  final Set<String> _imported = <String>{};
  final Set<String> _liked = <String>{};
  final Set<String> _saved = <String>{};
  final Set<String> _following = <String>{};
  final Set<String> _hiddenPosts = <String>{};
  final Set<String> _hiddenAuthors = <String>{};
  final Map<String, int> _progress = <String, int>{};

  /// 本机已读标记：会话 id → 已读到的最后一条消息 id。
  ///
  /// 抖音 Web 私信接口没有公开的已读上报命令，这里在本机保持已读，
  /// 直到出现比标记更新的消息才恢复未读。
  final Map<String, String> _readMarks = <String, String>{};
  final Map<String, VideoPost> _likedSnapshots = <String, VideoPost>{};
  final Map<String, VideoPost> _savedSnapshots = <String, VideoPost>{};
  final List<VideoPost> _history = <VideoPost>[];
  final List<String> _searchHistory = <String>[];
  final List<CollectionFolder> _folders = <CollectionFolder>[];
  int _folderSeq = 0;
  static const _historyLimit = 100;
  static const _searchHistoryLimit = 10;
  static const _progressLimit = 200;
  TrendingBoard _trendingBoard = TrendingBoard.empty;
  SharedPreferences? _preferences;
  int _navigationIndex = 0;
  bool _busy = false;
  bool _loadingTrending = false;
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
  String _profileName = '抖音访客';
  String _profileBio = '用抖抖，发现值得停留的瞬间。';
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
  List<Map<String, dynamic>> get trending => _trendingBoard.hotWords;
  List<Map<String, dynamic>> get risingTrending => _trendingBoard.risingWords;
  int get navigationIndex => _navigationIndex;
  String get connectionLabel => _connectionLabel;
  String get baseUrl => api.baseUrl;
  ThemeMode get themeMode => themeModeNotifier.value;
  String get profileName => _profileName;
  String get profileBio => _profileBio;
  Set<String> get saved => Set.unmodifiable(_saved);
  List<VideoPost> get likedPosts => _collected(_liked, _likedSnapshots);
  List<VideoPost> get savedPosts => _collected(_saved, _savedSnapshots);
  List<VideoPost> get historyPosts => List.unmodifiable(_history);
  List<String> get searchHistory => List.unmodifiable(_searchHistory);
  List<CollectionFolder> get folders => List.unmodifiable(_folders);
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
        _userCookie = cookie;
        _connectionLabel = 'Cookie 登录 · 待连接';
      } on DouyinApiException {
        await preferences.remove('douyin_cookie');
      }
    }
    await preferences.remove('dtk_base_url');
    await preferences.remove('dtk_api_key');
    _liked.addAll(preferences.getStringList('liked_posts') ?? const []);
    _saved.addAll(preferences.getStringList('saved_posts') ?? const []);
    _following.addAll(
      preferences.getStringList('following_authors') ?? const [],
    );
    _hiddenPosts.addAll(preferences.getStringList('hidden_posts') ?? const []);
    _hiddenAuthors.addAll(
      preferences.getStringList('hidden_authors') ?? const [],
    );
    _progress.addAll(_readProgress(preferences));
    _readMarks.addAll(_readStringMap(preferences, 'im_read_marks'));
    for (final post in _readPosts(preferences, 'liked_snapshots')) {
      _likedSnapshots[post.id] = post;
      _liked.add(post.id);
    }
    for (final post in _readPosts(preferences, 'saved_snapshots')) {
      _savedSnapshots[post.id] = post;
      _saved.add(post.id);
    }
    _history.addAll(_readPosts(preferences, 'history_posts'));
    _searchHistory.addAll(
      preferences.getStringList('search_history') ?? const [],
    );
    _folders.addAll(_readFolders(preferences, 'collection_folders'));
    _profileName = preferences.getString('profile_name') ?? _profileName;
    _profileBio = preferences.getString('profile_bio') ?? _profileBio;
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

  Future<void> saveProfile({required String name, required String bio}) async {
    _profileName = name;
    _profileBio = bio;
    notifyListeners();
    await _preferences?.setString('profile_name', name);
    await _preferences?.setString('profile_bio', bio);
  }

  void setNavigationIndex(int value) {
    if (_navigationIndex == value) return;
    _navigationIndex = value;
    notifyListeners();
  }

  bool isLiked(VideoPost post) => _liked.contains(post.id);
  bool isSaved(VideoPost post) => _saved.contains(post.id);
  bool isFollowing(VideoPost post) => _following.contains(post.author.id);

  Future<bool> toggleLike(VideoPost post) async {
    final liked = _toggle(_liked, post.id);
    if (liked) {
      _likedSnapshots[post.id] = post;
    } else {
      _likedSnapshots.remove(post.id);
    }
    notifyListeners();
    await _persistSet('liked_posts', _liked);
    await _persistPosts('liked_snapshots', _likedSnapshots.values);
    if (!hasCookie || post.id.isEmpty) return true;
    try {
      await api.likePost(post.id, liked);
      return true;
    } catch (_) {
      // 写接口被风控或未确认时回滚，避免本地显示已点赞而服务端没有生效。
      if (liked) {
        _liked.remove(post.id);
        _likedSnapshots.remove(post.id);
      } else {
        _liked.add(post.id);
        _likedSnapshots[post.id] = post;
      }
      notifyListeners();
      await _persistSet('liked_posts', _liked);
      await _persistPosts('liked_snapshots', _likedSnapshots.values);
      return false;
    }
  }

  Future<bool> toggleSave(VideoPost post) async {
    final previousFolders = List<CollectionFolder>.of(_folders);
    final removed = !_toggle(_saved, post.id);
    if (!removed) {
      _savedSnapshots[post.id] = post;
    } else {
      _savedSnapshots.remove(post.id);
      for (var index = 0; index < _folders.length; index++) {
        final folder = _folders[index];
        if (!folder.postIds.contains(post.id)) continue;
        _folders[index] = folder.copyWith(
          postIds: folder.postIds.where((id) => id != post.id).toList(),
        );
      }
    }
    notifyListeners();
    await _persistSet('saved_posts', _saved);
    await _persistPosts('saved_snapshots', _savedSnapshots.values);
    if (removed) await _persistFolders();
    if (!hasCookie || post.id.isEmpty) return true;
    try {
      await api.collectPost(post.id, !removed);
      return true;
    } catch (_) {
      if (removed) {
        _saved.add(post.id);
        _savedSnapshots[post.id] = post;
        _folders
          ..clear()
          ..addAll(previousFolders);
      } else {
        _saved.remove(post.id);
        _savedSnapshots.remove(post.id);
      }
      notifyListeners();
      await _persistSet('saved_posts', _saved);
      await _persistPosts('saved_snapshots', _savedSnapshots.values);
      await _persistFolders();
      return false;
    }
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

  VideoPost? postById(String id) {
    if (id.isEmpty) return null;
    for (final post in _likedSnapshots.values) {
      if (post.id == id) return post;
    }
    for (final post in _savedSnapshots.values) {
      if (post.id == id) return post;
    }
    for (final post in _history) {
      if (post.id == id) return post;
    }
    for (final post in _posts) {
      if (post.id == id) return post;
    }
    return null;
  }

  Future<CollectionFolder> createFolder(String name) async {
    // 时间戳在部分平台上精度不足，追加自增序号避免同一毫秒内创建出重复 ID。
    final folder = CollectionFolder(
      id: 'folder_${DateTime.now().microsecondsSinceEpoch}_${_folderSeq++}',
      name: name.trim(),
    );
    _folders.add(folder);
    notifyListeners();
    await _persistFolders();
    return folder;
  }

  Future<void> renameFolder(String folderId, String name) async {
    final index = _folders.indexWhere((folder) => folder.id == folderId);
    if (index < 0 || name.trim().isEmpty) return;
    _folders[index] = _folders[index].copyWith(name: name.trim());
    notifyListeners();
    await _persistFolders();
  }

  Future<void> deleteFolder(String folderId) async {
    _folders.removeWhere((folder) => folder.id == folderId);
    notifyListeners();
    await _persistFolders();
  }

  Future<void> saveToFolder(String folderId, VideoPost post) async {
    final index = _folders.indexWhere((folder) => folder.id == folderId);
    if (index < 0) return;
    final folder = _folders[index];
    if (!folder.postIds.contains(post.id)) {
      _folders[index] = folder.copyWith(postIds: [post.id, ...folder.postIds]);
    }
    if (!_saved.contains(post.id)) {
      _saved.add(post.id);
      _savedSnapshots[post.id] = post;
      await _persistSet('saved_posts', _saved);
      await _persistPosts('saved_snapshots', _savedSnapshots.values);
    }
    notifyListeners();
    await _persistFolders();
  }

  Future<void> removeFromFolder(String folderId, String postId) async {
    final index = _folders.indexWhere((folder) => folder.id == folderId);
    if (index < 0) return;
    final folder = _folders[index];
    _folders[index] = folder.copyWith(
      postIds: folder.postIds.where((id) => id != postId).toList(),
    );
    notifyListeners();
    await _persistFolders();
  }

  bool isInFolder(String folderId, String postId) {
    for (final folder in _folders) {
      if (folder.id == folderId) return folder.postIds.contains(postId);
    }
    return false;
  }

  List<VideoPost> folderPosts(String folderId) {
    for (final folder in _folders) {
      if (folder.id != folderId) continue;
      return folder.postIds
          .map(postById)
          .whereType<VideoPost>()
          .toList(growable: false);
    }
    return const [];
  }

  Future<bool> toggleFollow(VideoPost post) =>
      toggleAuthorFollow(post.author.id);

  bool isFollowingAuthor(String authorId) =>
      authorId.isNotEmpty && _following.contains(authorId);

  Future<bool> toggleAuthorFollow(String authorId) async {
    if (authorId.isEmpty) return false;
    final following = _toggle(_following, authorId);
    await _persistSet('following_authors', _following);
    notifyListeners();
    if (!hasCookie) return true;
    try {
      await api.followAuthor('', authorId, following);
      return true;
    } catch (_) {
      // 服务端未确认时回滚本地状态，避免刷新后关注按钮与实际不一致。
      if (following) {
        _following.remove(authorId);
      } else {
        _following.add(authorId);
      }
      await _persistSet('following_authors', _following);
      notifyListeners();
      return false;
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
      unawaited(loadFeed(force: true));
      return label;
    } finally {
      _setBusy(false);
    }
  }

  Future<String> loginWithCookie(String cookie) async {
    final previous = _userCookie;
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
      _connectionLabel = _readyLabel;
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
      rethrow;
    } finally {
      _setBusy(false);
    }
  }

  Future<void> logout() async {
    api.clearUserCookie();
    _userCookie = '';
    await _preferences?.remove('douyin_cookie');
    _connectionLabel = api.isDefaultBase ? '抖音 Web 接口 · 免登录' : '自定义代理 · 待连接';
    _resetFollowingFeed();
    _conversations.clear();
    _foldedConversations.clear();
    _notices.clear();
    _conversationsLoaded = false;
    _conversationsError = null;
    _noticesError = null;
    _unreadMessages = 0;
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

  /// 关注视频流使用登录 Cookie 请求抖音接口；未登录时由首页回退到本机关注作者。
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
      notifyListeners();
      return _posts.length;
    } finally {
      _setBusy(false);
    }
  }

  Future<void> clearInteractions() async {
    _liked.clear();
    _saved.clear();
    _following.clear();
    _likedSnapshots.clear();
    _savedSnapshots.clear();
    for (var index = 0; index < _folders.length; index++) {
      _folders[index] = _folders[index].copyWith(postIds: const []);
    }
    await _preferences?.remove('liked_posts');
    await _preferences?.remove('saved_posts');
    await _preferences?.remove('following_authors');
    await _preferences?.remove('liked_snapshots');
    await _preferences?.remove('saved_snapshots');
    await _persistFolders();
    notifyListeners();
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
        final item = _applyReadMark(conversation);
        if (item.isFolded) {
          folded.add(item);
        } else if (!item.hiddenInMainList) {
          visible.add(item);
        }
      }
      _pruneReadMarks(list);
      await _applyConversationRemarks(visible);
      await _applyConversationRemarks(folded);
      _conversations
        ..clear()
        ..addAll(visible);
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

  Future<void> markConversationRead(ImConversation conversation) async {
    final mark = conversation.lastMessage?.id ?? '';
    if (_readMarks[conversation.id] != mark) {
      _readMarks[conversation.id] = mark;
      await _persistReadMarks();
    }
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

  /// 通知中心。
  Future<void> loadNotices({bool force = false}) async {
    if (_loadingNotices) return;
    if (!hasCookie) {
      _notices.clear();
      _noticesError = '通知需要先登录抖音 Cookie';
      notifyListeners();
      return;
    }
    if (_notices.isNotEmpty && !force) return;
    _loadingNotices = true;
    _noticesError = null;
    notifyListeners();
    try {
      _notices
        ..clear()
        ..addAll(await api.fetchNotices());
    } on DouyinApiException catch (error) {
      _noticesError = error.message;
    } catch (_) {
      _noticesError = '通知加载失败，请稍后重试';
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
    notifyListeners();
    try {
      _trendingBoard = await api.fetchTrending();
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

  Future<void> _persistFolders() async {
    final encoded = jsonEncode(
      _folders.map((folder) => folder.toJson()).toList(),
    );
    await _preferences?.setString('collection_folders', encoded);
  }

  Future<void> _persistProgress() async {
    await _preferences?.setString('playback_progress', jsonEncode(_progress));
  }

  Future<void> _persistReadMarks() async {
    await _preferences?.setString('im_read_marks', jsonEncode(_readMarks));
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

  List<CollectionFolder> _readFolders(
    SharedPreferences preferences,
    String key,
  ) {
    final raw = preferences.getString(key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return list
          .whereType<Map<String, dynamic>>()
          .map(CollectionFolder.fromJson)
          .where((folder) => folder.id.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  List<VideoPost> _collected(
    Set<String> ids,
    Map<String, VideoPost> snapshots,
  ) {
    final result = <VideoPost>[];
    for (final entry in snapshots.entries.toList().reversed) {
      if (ids.contains(entry.key)) result.add(entry.value);
    }
    final known = result.map((post) => post.id).toSet();
    for (final post in _posts) {
      if (ids.contains(post.id) && known.add(post.id)) result.add(post);
    }
    return List.unmodifiable(result);
  }

  bool _toggle(Set<String> target, String id) {
    if (target.add(id)) return true;
    target.remove(id);
    return false;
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
