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

void main() {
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

  test('点赞与收藏保留作品快照', () async {
    final controller = _controller();
    addTearDown(controller.dispose);
    final post = _post('a');

    await controller.toggleLike(post);
    expect(controller.likedPosts.single.id, 'a');
    expect(controller.isLiked(post), isTrue);

    await controller.toggleLike(post);
    expect(controller.likedPosts, isEmpty);

    await controller.toggleSave(post);
    expect(controller.savedPosts.single.id, 'a');
    expect(controller.isSaved(post), isTrue);

    await controller.toggleSave(post);
    expect(controller.savedPosts, isEmpty);
  });

  test('收藏夹支持新建、收藏、重命名与删除', () async {
    final controller = _controller();
    addTearDown(controller.dispose);
    final post = _post('a');

    final folder = await controller.createFolder('  教程  ');
    expect(folder.name, '教程');
    expect(controller.folders, hasLength(1));

    await controller.saveToFolder(folder.id, post);
    expect(controller.isInFolder(folder.id, post.id), isTrue);
    expect(controller.folderPosts(folder.id).single.id, 'a');
    expect(controller.isSaved(post), isTrue);

    await controller.renameFolder(folder.id, '新名字');
    expect(controller.folders.single.name, '新名字');

    await controller.toggleSave(post);
    expect(controller.folderPosts(folder.id), isEmpty);

    final second = await controller.createFolder('第二个');
    await controller.saveToFolder(second.id, post);
    await controller.deleteFolder(second.id);
    expect(controller.folders.map((item) => item.name), ['新名字']);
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
}
