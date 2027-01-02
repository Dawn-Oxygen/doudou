import 'dart:async';
import 'dart:convert';

import 'package:doudou/models/im_models.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/services/douyin_im_api.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoPost _post(String id) => VideoPost(
  id: id,
  description: '作品 $id',
  author: VideoAuthor(id: 'author-$id', nickname: '作者', avatarUrl: ''),
  coverUrl: 'https://example.com/$id.jpg',
  videoUrl: 'https://example.com/$id.mp4',
  webUrl: 'https://www.douyin.com/video/$id',
  likeCount: 1,
  commentCount: 0,
  shareCount: 0,
  collectCount: 0,
  duration: const Duration(seconds: 10),
);

AppController _controller() => AppController(
  api: DouyinWebApi(client: MockClient((_) async => http.Response('{}', 404))),
);

class _FeedApi extends DouyinWebApi {
  _FeedApi() : super(client: MockClient((_) async => http.Response('{}', 404)));

  var _next = 0;

  @override
  Future<VideoPage> fetchFeed({int count = 12}) async {
    return VideoPage(
      items: [for (var i = 0; i < 2; i++) _post('p${_next++}')],
      cursor: null,
      hasMore: true,
    );
  }
}

class _FollowingApi extends DouyinWebApi {
  _FollowingApi()
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  var _next = 0;

  @override
  Future<VideoPage> fetchFeed({int count = 12}) async {
    return const VideoPage(items: [], cursor: null, hasMore: false);
  }

  @override
  Future<VideoPage> fetchFollowingFeed({String? cursor, int count = 12}) async {
    _next++;
    return VideoPage(
      items: [_post('following-$_next')],
      cursor: '$_next',
      hasMore: true,
    );
  }
}

class _InteractionApi extends DouyinWebApi {
  _InteractionApi()
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  final List<(String, bool)> likes = [];
  final List<(String, bool, int)> collects = [];
  final List<String> likeReferers = [];
  final List<String> collectReferers = [];
  final List<(String, String, bool)> follows = [];
  Future<void>? likeGate;
  Object? likeError;
  Object? collectError;
  Object? followError;

  @override
  Future<void> warmUp() async {}

  @override
  Future<VideoPage> fetchFeed({int count = 12}) async =>
      const VideoPage(items: [], cursor: null, hasMore: false);

  @override
  Future<void> likePost(
    String awemeId,
    bool like, {
    String referer = '',
  }) async {
    likes.add((awemeId, like));
    likeReferers.add(referer);
    final gate = likeGate;
    if (gate != null) await gate;
    if (likeError != null) throw likeError!;
  }

  @override
  Future<void> collectPost(
    String awemeId,
    bool collect, {
    int awemeType = 0,
    String referer = '',
  }) async {
    collects.add((awemeId, collect, awemeType));
    collectReferers.add(referer);
    if (collectError != null) throw collectError!;
  }

  @override
  Future<int> followAuthor(String userId, String secUid, bool follow) async {
    follows.add((userId, secUid, follow));
    if (followError != null) throw followError!;
    return follow ? 2 : 0;
  }
}

VideoPost _serverPost(
  String id, {
  bool liked = false,
  bool saved = false,
  int followStatus = 0,
  int likeCount = 10,
  bool image = false,
  int awemeType = 0,
}) => VideoPost(
  id: id,
  description: '作品 $id',
  author: VideoAuthor(
    id: 'author-$id',
    uid: 'uid-$id',
    nickname: '作者',
    avatarUrl: '',
    followStatus: followStatus,
  ),
  coverUrl: '',
  videoUrl: image ? '' : 'https://example.com/$id.mp4',
  webUrl: 'https://www.douyin.com/video/$id',
  likeCount: likeCount,
  commentCount: 0,
  shareCount: 0,
  collectCount: 0,
  duration: const Duration(seconds: 10),
  kind: image ? 'images' : 'video',
  images: image ? ['https://example.com/$id.jpg'] : const [],
  awemeType: awemeType,
  liked: liked,
  saved: saved,
);

Future<AppController> _loggedInController(_InteractionApi api) async {
  SharedPreferences.setMockInitialValues({
    'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
  });
  final controller = AppController(api: api);
  await controller.init();
  addTearDown(controller.dispose);
  return controller;
}

class _FakeIm extends DouyinImApi {
  _FakeIm(this.conversations)
    : super(
        DouyinWebApi(client: MockClient((_) async => http.Response('{}', 404))),
      );

  final List<ImConversation> conversations;

  @override
  Future<List<ImConversation>> loadConversations({int maxPages = 8}) async =>
      conversations;
}

class _SyncingIm extends _FakeIm {
  _SyncingIm(super.conversations);

  final List<Map<String, Object?>> settingCalls = [];

  @override
  Future<void> setConversationSetting(
    ImConversation conversation, {
    bool? muted,
    bool? pinned,
  }) async {
    settingCalls.add({'id': conversation.id, 'muted': muted, 'pinned': pinned});
  }
}

class _AccountApi extends _InteractionApi {
  @override
  Future<String> checkLogin() async => '登录成功';
}

void main() {
  test('Cookie 登录自动保存账号档案并支持切换重命名与删除', () async {
    SharedPreferences.setMockInitialValues({});
    final api = _AccountApi();
    final controller = AppController(api: api);
    await controller.init();
    addTearDown(controller.dispose);

    await controller.loginWithCookie('ttwid=t1; sessionid=aaaa1111bbbb');
    expect(controller.savedAccounts, hasLength(1));
    expect(controller.activeAccountId, 'aaaa1111bbbb');

    // 再登录第二个账号，档案应有两份。
    await controller.loginWithCookie('ttwid=t2; sessionid=cccc2222dddd');
    expect(controller.savedAccounts, hasLength(2));

    // 重命名后展示名用备注。
    await controller.renameAccount('aaaa1111bbbb', '工作号');
    final renamed = controller.savedAccounts.firstWhere(
      (account) => account.id == 'aaaa1111bbbb',
    );
    expect(renamed.displayName, '工作号');

    // 当前登录中的档案不允许删除。
    await expectLater(
      controller.removeAccount('cccc2222dddd'),
      throwsA(isA<DouyinApiException>()),
    );

    // 删除非当前档案。
    await controller.removeAccount('aaaa1111bbbb');
    expect(controller.savedAccounts.map((account) => account.id), [
      'cccc2222dddd',
    ]);
  });

  test('观看历史去重并置顶', () async {
    final controller = _controller();
    addTearDown(controller.dispose);

    await controller.recordHistory(_post('a'));
    await controller.recordHistory(_post('b'));
    await controller.recordHistory(_post('a'));

    expect(controller.historyPosts.map((post) => post.id), ['a', 'b']);
    expect(controller.hasHistory, isTrue);

    await controller.clearHistory();
    expect(controller.historyPosts, isEmpty);
  });

  test('观看历史最多保留 100 条', () async {
    final controller = _controller();
    addTearDown(controller.dispose);

    for (var index = 0; index < 105; index++) {
      await controller.recordHistory(_post('p$index'));
    }

    expect(controller.historyPosts, hasLength(100));
    expect(controller.historyPosts.first.id, 'p104');
    expect(controller.historyPosts.last.id, 'p5');
  });

  test('稍后再看支持加入移除与清空', () async {
    final controller = _controller();
    addTearDown(controller.dispose);

    expect(controller.isWatchLater('a'), isFalse);
    await controller.toggleWatchLater(_post('a'));
    await controller.toggleWatchLater(_post('b'));
    // a 已在列表：再次 toggle 先移除、再 toggle 重新加入并置顶。
    await controller.toggleWatchLater(_post('a'));
    await controller.toggleWatchLater(_post('a'));

    expect(controller.watchLaterPosts.map((post) => post.id), ['a', 'b']);
    expect(controller.isWatchLater('b'), isTrue);

    await controller.removeWatchLater('b');
    expect(controller.watchLaterPosts.map((post) => post.id), ['a']);
    expect(controller.isWatchLater('b'), isFalse);

    await controller.clearWatchLater();
    expect(controller.watchLaterPosts, isEmpty);
    expect(controller.isWatchLater('a'), isFalse);
  });

  test('稍后再看跨启动持久化', () async {
    SharedPreferences.setMockInitialValues({});
    final first = AppController();
    await first.init();
    await first.toggleWatchLater(_post('keep'));
    first.dispose();

    SharedPreferences.setMockInitialValues({
      'watch_later_posts': jsonEncode([
        {..._post('keep').toJson()},
      ]),
    });
    final second = AppController();
    await second.init();
    addTearDown(second.dispose);
    expect(second.watchLaterPosts.map((post) => post.id), ['keep']);
    expect(second.isWatchLater('keep'), isTrue);
  });

  test('启动清除遗留本机互动与本地收藏夹键且不恢复状态', () async {
    SharedPreferences.setMockInitialValues({
      'liked_posts': <String>['a'],
      'saved_posts': <String>['a'],
      'following_authors': <String>['author-a'],
      'liked_snapshots': jsonEncode([_post('a').toJson()]),
      'saved_snapshots': jsonEncode([_post('a').toJson()]),
      'collection_folders': jsonEncode([
        {
          'id': 'f1',
          'name': '本地',
          'postIds': ['a'],
        },
      ]),
    });
    final controller = AppController(api: _InteractionApi());
    addTearDown(controller.dispose);

    await controller.init();

    final prefs = await SharedPreferences.getInstance();
    for (final key in const [
      'liked_posts',
      'saved_posts',
      'following_authors',
      'liked_snapshots',
      'saved_snapshots',
      'collection_folders',
    ]) {
      expect(prefs.containsKey(key), isFalse, reason: key);
    }
    final legacy = _serverPost('a', liked: true, saved: true, followStatus: 1);
    expect(controller.isLiked(legacy), isFalse);
    expect(controller.isSaved(legacy), isFalse);
    expect(controller.isFollowing(legacy), isFalse);
    expect(controller.isFollowingAuthor('author-a'), isFalse);
  });

  test('未登录时点赞、收藏、关注不发请求也不产生本地状态', () async {
    SharedPreferences.setMockInitialValues({});
    final api = _InteractionApi();
    final controller = AppController(api: api);
    addTearDown(controller.dispose);
    await controller.init();
    final post = _serverPost(
      'guest',
      liked: true,
      saved: true,
      followStatus: 1,
    );

    expect(controller.isLiked(post), isFalse);
    expect(controller.isSaved(post), isFalse);
    expect(controller.isFollowing(post), isFalse);
    expect(await controller.toggleLike(post), isFalse);
    expect(await controller.toggleSave(post), isFalse);
    expect(await controller.toggleFollow(post), isFalse);
    expect(await controller.toggleAuthorFollow(post.author.id), isFalse);
    expect(api.likes, isEmpty);
    expect(api.collects, isEmpty);
    expect(api.follows, isEmpty);
    expect(controller.isLiked(post), isFalse);
    expect(controller.interactionError, contains('请先登录'));
  });

  test('互动状态来自服务端字段，写接口确认后才更新且从不持久化', () async {
    final api = _InteractionApi();
    final controller = await _loggedInController(api);
    final post = _serverPost(
      's',
      liked: true,
      saved: false,
      followStatus: 2,
      likeCount: 50,
    );

    expect(controller.isLiked(post), isTrue);
    expect(controller.likeCountOf(post), 50, reason: 'digg_count 已包含本人点赞');
    expect(controller.isSaved(post), isFalse);
    expect(controller.isFollowing(post), isTrue);

    final gate = Completer<void>();
    api.likeGate = gate.future;
    final pending = controller.toggleLike(post);
    expect(api.likes.single, ('s', false));
    expect(controller.isLiked(post), isTrue, reason: '写接口确认前不翻转状态');
    gate.complete();
    expect(await pending, isTrue);
    expect(controller.isLiked(post), isFalse);
    expect(controller.likeCountOf(post), 49);

    api.likeError = const DouyinApiException('HTTP_403', '抖音拒绝了本次操作');
    expect(await controller.toggleLike(post), isFalse);
    expect(controller.isLiked(post), isFalse, reason: '失败时保持原状态');
    expect(controller.likeCountOf(post), 49);
    expect(controller.interactionError, '抖音拒绝了本次操作');

    final image = _serverPost('img', image: true);
    expect(await controller.toggleSave(image), isTrue);
    expect(api.collects.single, ('img', true, 68));
    expect(controller.isSaved(image), isTrue);
    api.collectError = const DouyinApiException('UPSTREAM_8', '会话失效');
    expect(await controller.toggleSave(image), isFalse);
    expect(controller.isSaved(image), isTrue, reason: '取消收藏失败时保持已收藏');

    expect(
      await controller.toggleAuthorFollow(
        post.author.id,
        uid: post.author.uid,
        followStatus: post.author.followStatus,
      ),
      isTrue,
    );
    expect(api.follows.single, ('uid-s', post.author.id, false));
    expect(controller.isFollowing(post), isFalse);
    api.followError = const DouyinApiException('FOLLOW_UNCONFIRMED', '未更新');
    expect(
      await controller.toggleAuthorFollow(
        post.author.id,
        uid: post.author.uid,
        followStatus: 0,
      ),
      isFalse,
    );
    expect(controller.isFollowing(post), isFalse);

    final prefs = await SharedPreferences.getInstance();
    for (final key in const [
      'liked_posts',
      'saved_posts',
      'following_authors',
      'liked_snapshots',
      'saved_snapshots',
    ]) {
      expect(prefs.containsKey(key), isFalse, reason: key);
    }

    await controller.logout();
    expect(controller.isLiked(post), isFalse);
    expect(controller.isSaved(image), isFalse);
    expect(controller.likeCountOf(post), post.likeCount);
  });

  test('滑到底部后继续追加推荐并去重', () async {
    final controller = AppController(api: _FeedApi());
    addTearDown(controller.dispose);

    await controller.loadFeed();
    final initial = controller.posts.length;
    expect(initial, greaterThanOrEqualTo(12));

    await controller.loadMoreFeed();
    final ids = controller.posts.map((post) => post.id).toList();
    expect(ids.length, greaterThan(initial));
    expect(ids.toSet(), hasLength(ids.length));
  });

  test('登录后读取关注视频流并支持分页', () async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final controller = AppController(api: _FollowingApi());
    addTearDown(controller.dispose);

    await controller.init();
    expect(controller.hasCookie, isTrue);

    await controller.loadFollowingFeed();
    expect(controller.followingLoaded, isTrue);
    expect(controller.followingPosts, hasLength(1));

    await controller.loadMoreFollowing();
    expect(controller.followingPosts, hasLength(2));
    expect(
      controller.followingPosts.first.id,
      isNot(controller.followingPosts.last.id),
    );
  });

  test('未登录时关注流提示先登录', () async {
    final controller = _controller();
    addTearDown(controller.dispose);

    await controller.loadFollowingFeed();
    expect(controller.followingError, contains('Cookie'));
    expect(controller.followingPosts, isEmpty);
  });

  test('已读会话刷新后保持已读，新消息恢复未读', () async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final conversations = <ImConversation>[
      ImConversation(
        id: 'single-read',
        shortId: BigInt.one,
        type: 1,
        name: '好友',
        badge: 3,
      ),
    ];
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: _FakeIm(conversations),
    );
    addTearDown(controller.dispose);
    await controller.init();
    await controller.loadConversations();
    expect(controller.conversations.single.unread, 3);

    await controller.markConversationRead(controller.conversations.single);
    expect(controller.conversations.single.unread, 0);

    // 服务端仍返回旧角标时，本机已读标记让列表保持已读。
    await controller.loadConversations(force: true);
    expect(controller.conversations.single.unread, 0);

    // 重新创建控制器后已读标记仍然生效。
    final restarted = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: _FakeIm(conversations),
    );
    addTearDown(restarted.dispose);
    await restarted.init();
    await restarted.loadConversations();
    expect(restarted.conversations.single.unread, 0);

    // 出现比标记更新的消息后恢复未读。
    conversations[0] = conversations[0].copyWith(
      lastMessage: ImMessage(
        serverId: BigInt.from(9001),
        type: 7,
        sender: BigInt.one,
        createdMs: 1700000000000,
        content: '{"aweType":700,"text":"新消息"}',
      ),
    );
    await controller.loadConversations(force: true);
    expect(controller.conversations.single.unread, 3);
  });

  test('会话免打扰与置顶覆盖服务端值，置顶排前且重启后保留', () async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final conversations = <ImConversation>[
      ImConversation(id: 'a', shortId: BigInt.one, type: 1, name: '甲'),
      ImConversation(id: 'b', shortId: BigInt.two, type: 1, name: '乙'),
    ];
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: _FakeIm(conversations),
    );
    addTearDown(controller.dispose);
    await controller.init();
    await controller.loadConversations();
    expect(controller.conversations.map((item) => item.id), ['a', 'b']);

    await controller.setConversationPinned(controller.conversations[1], true);
    expect(controller.conversations.map((item) => item.id), ['b', 'a']);
    expect(controller.conversations.first.pinned, isTrue);
    await controller.setConversationMuted(controller.conversations.first, true);

    final restarted = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: _FakeIm(conversations),
    );
    addTearDown(restarted.dispose);
    await restarted.init();
    await restarted.loadConversations();
    expect(restarted.conversations.map((item) => item.id), ['b', 'a']);
    expect(restarted.conversations.first.pinned, isTrue);
    expect(restarted.conversations.first.muted, isTrue);
  });

  test('会话免打扰与置顶同步服务端，成功后移除本机覆盖', () async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final conversations = <ImConversation>[
      ImConversation(id: 'a', shortId: BigInt.one, type: 1, name: '甲'),
      ImConversation(id: 'b', shortId: BigInt.two, type: 1, name: '乙'),
    ];
    final im = _SyncingIm(conversations);
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: im,
    );
    addTearDown(controller.dispose);
    await controller.init();
    await controller.loadConversations();

    final a = controller.conversations.firstWhere((item) => item.id == 'a');
    final b = controller.conversations.firstWhere((item) => item.id == 'b');
    expect(await controller.setConversationPinned(b, true), isTrue);
    expect(await controller.setConversationMuted(a, true), isTrue);
    expect(im.settingCalls, [
      {'id': 'b', 'muted': null, 'pinned': true},
      {'id': 'a', 'muted': true, 'pinned': null},
    ]);
    expect(controller.conversations.map((item) => item.id), ['b', 'a']);
    expect(
      controller.conversations.firstWhere((item) => item.id == 'a').muted,
      isTrue,
    );

    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('im_muted_overrides')!), isEmpty);
    expect(jsonDecode(prefs.getString('im_pinned_overrides')!), isEmpty);
  });

  test('折叠群聊单独加载并统计未读', () async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final folded = ImConversation(
      id: 'group-folded',
      shortId: BigInt.one,
      type: 2,
      name: '折叠群',
      badge: 4,
      settingExt: {'a:s_is_folded': '1'},
    );
    final visible = ImConversation(
      id: 'group-visible',
      shortId: BigInt.two,
      type: 2,
      name: '普通群',
      badge: 2,
    );
    final hidden = ImConversation(
      id: 'group-hidden',
      shortId: BigInt.from(3),
      type: 2,
      name: '其他应用群',
      coreExt: {'a:visible_app_id': '1234'},
    );
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: _FakeIm([folded, visible, hidden]),
    );
    addTearDown(controller.dispose);
    await controller.init();
    await controller.loadConversations();

    expect(
      controller.foldedConversations.map((conversation) => conversation.id),
      ['group-folded'],
    );
    expect(controller.conversations.map((conversation) => conversation.id), [
      'group-visible',
    ]);
    expect(controller.foldedUnread, 4);
    expect(controller.unreadMessages, 6);

    await controller.markConversationRead(folded);
    expect(controller.foldedUnread, 0);
    expect(controller.unreadMessages, 2);
  });

  test('收藏传真实 aweme_type 与作品 referer，取消后计数恢复且连点只发一次', () async {
    final api = _InteractionApi();
    final controller = await _loggedInController(api);
    final post = _serverPost('typed', awemeType: 61);
    expect(post.collectAwemeType, 61);

    expect(await controller.toggleSave(post), isTrue);
    expect(api.collects.single, ('typed', true, 61));
    expect(api.collectReferers.single, 'https://www.douyin.com/video/typed');
    expect(controller.collectCountOf(post), 1);

    expect(await controller.toggleSave(post), isTrue);
    expect(api.collects.last, ('typed', false, 61));
    expect(controller.collectCountOf(post), 0);
    expect(controller.isSaved(post), isFalse);

    final gate = Completer<void>();
    api.likeGate = gate.future;
    final first = controller.toggleLike(post);
    final second = controller.toggleLike(post);
    expect(api.likes, hasLength(1), reason: '提交中再次点击不应重复写接口');
    gate.complete();
    expect(await first, isTrue);
    expect(await second, isTrue, reason: '重复点击被忽略并视为已受理');
    expect(api.likes, hasLength(1));
    expect(api.likeReferers.single, 'https://www.douyin.com/video/typed');
    api.likeGate = null;
  });
}
