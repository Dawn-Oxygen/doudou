import 'dart:convert';

import 'package:doudou/models/live_room.dart';
import 'package:doudou/models/remote_collection.dart';
import 'package:doudou/services/douyin_signature.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String _cookieHeader(Map<String, String> cookies) =>
    base64Encode(utf8.encode(jsonEncode(cookies)));

Map<String, dynamic> _aweme() => {
  'aweme_id': '7372484719360687401',
  'desc': '真实作品',
  'create_time': 1714000000,
  'author': {
    'sec_uid': 'author-sec-uid',
    'nickname': '创作者',
    'avatar_thumb': {
      'url_list': ['https://example.com/avatar.jpg'],
    },
  },
  'video': {
    'play_addr': {
      'url_list': ['https://example.com/video.mp4'],
    },
    'cover': {
      'url_list': ['https://example.com/cover.jpg'],
    },
    'duration': 12000,
  },
  'statistics': {'digg_count': 10, 'comment_count': 2},
};

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

DouyinWebApi _api(http.Client client) {
  final api = DouyinWebApi(
    client: client,
    signer: DouyinSigner(random: () => 0.5, clock: () => 1793923200000),
  );
  api.writeRetryDelay = Duration.zero;
  // 现有用例覆盖直连写实现细节；生产默认禁用由 risk_guard_test 单独断言。
  api.allowUnsafeDirectWrites = true;
  return api;
}

void main() {
  test('建立匿名会话并为推荐流请求签名', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {
            'set-cookie': 'ttwid=test-ttwid; Path=/; Domain=.bytedance.com',
          },
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/tab/feed/') {
        return _json({
          'status_code': 0,
          'aweme_list': [_aweme()],
          'has_more': 0,
        });
      }
      if (request.url.path == '/aweme/v1/web/comment/list/') {
        return _json({
          'status_code': 0,
          'comments': [
            {
              'cid': 'comment-1',
              'text': '评论',
              'digg_count': 3,
              'reply_comment_total': 1,
              'user': {'sec_uid': 'u1', 'nickname': '访客'},
              'create_time': 1714000000,
            },
          ],
          'has_more': 0,
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);

    final page = await api.fetchFeed();
    expect(page.items, hasLength(1));
    expect(page.items.single.author.nickname, '创作者');
    expect(page.items.single.videoUrl, 'https://example.com/video.mp4');

    final feed = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/tab/feed/',
    );
    expect(feed.headers['x-tt-argus'], '1');
    expect(feed.headers['cookie'], contains('ttwid=test-ttwid'));
    expect(feed.headers['cookie'], contains('msToken='));
    expect(feed.url.queryParameters['webid'], 'webid-123');
    expect(feed.url.queryParameters['device_platform'], 'webapp');
    expect(feed.url.queryParameters['a_bogus'], isNotEmpty);

    expect(
      captured.where((request) => request.url.host == 'ttwid.bytedance.com'),
      hasLength(1),
    );

    final comments = await api.fetchComments(page.items.single);
    expect(comments.items.single.text, '评论');
    expect(comments.items.single.replyCount, 1);
  });

  test('解析短链接并请求作品详情', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {'set-cookie': 'ttwid=test-ttwid'},
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.host == 'v.douyin.com') {
        return http.Response(
          '',
          302,
          headers: {
            'location': 'https://www.douyin.com/video/7372484719360687401?previous_page=app_code_link',
          },
        );
      }
      if (request.url.path == '/aweme/v1/web/aweme/detail/') {
        return _json({'status_code': 0, 'aweme_detail': _aweme()});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);

    final post = await api.fetchPost(
      '长按复制此条消息，打开抖音搜索 https://v.douyin.com/abcDEF/ 查看作品',
    );
    expect(post.id, '7372484719360687401');

    final detail = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/aweme/detail/',
    );
    expect(detail.url.queryParameters['aweme_id'], '7372484719360687401');
    expect(detail.url.queryParameters['a_bogus'], isNotEmpty);
  });

  test('私密或已删除作品返回明确错误', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {'set-cookie': 'ttwid=test-ttwid'},
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/aweme/detail/') {
        return _json({'status_code': 0, 'aweme_detail': null});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);

    expect(
      () => api.fetchPost('https://www.douyin.com/video/7372484719360687401'),
      throwsA(
        isA<DouyinApiException>().having(
          (error) => error.code,
          'code',
          'CONTENT_PRIVATE',
        ),
      ),
    );
  });

  test('热榜接口无需签名即可解析', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.path == '/aweme/v1/web/hot/search/list/') {
        return _json({
          'status_code': 0,
          'data': {
            'active_time': '2026-11-21 18:32:08',
            'trending_desc': '实时上升热点',
            'word_list': [
              {
                'word': '测试 热点',
                'hot_value': 123456,
                'position': 1,
                'video_count': 6,
                'discuss_video_count': 2,
                'label_url': 'https://example.com/label.png',
                'word_cover': {
                  'url_list': ['https://example.com/hot.jpg'],
                },
              },
            ],
            'trending_list': [
              {
                'word': '上升 热点',
                'video_count': 2,
                'word_cover': {
                  'url_list': ['https://example.com/rising.jpg'],
                },
              },
            ],
          },
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);

    final board = await api.fetchTrending();
    final trending = board.hotWords;
    expect(trending, hasLength(1));
    expect(board.risingWords, hasLength(1));
    expect(board.risingWords.single['word'], '上升 热点');
    expect(board.risingWords.single['video_count'], 2);
    expect(board.risingWords.single['cover'], 'https://example.com/rising.jpg');
    expect(trending.single['rank'], 1);
    expect(trending.single['hot_value'], 123456);
    expect(trending.single['video_count'], 6);
    expect(trending.single['label_url'], 'https://example.com/label.png');
    expect(trending.single['active_time'], '2026-11-21 18:32:08');
    expect(trending.single['trending_desc'], '实时上升热点');
    expect(trending.single['cover'], 'https://example.com/hot.jpg');
    expect(
      trending.single['web_url'],
      'https://www.douyin.com/search/%E6%B5%8B%E8%AF%95%20%E7%83%AD%E7%82%B9',
    );
    expect(captured, hasLength(1));
    expect(captured.single.url.queryParameters.containsKey('a_bogus'), isFalse);
  });

  test('Web 代理模式下转发媒体地址', () {
    final api = DouyinWebApi(
      client: MockClient((_) async => http.Response('', 404)),
    );
    addTearDown(api.close);

    const play = 'https://www.douyin.com/aweme/v1/play/?video_id=v1';
    api.configure(baseUrl: 'http://127.0.0.1:8097');
    expect(
      api.playbackUrl(play, viaProxy: true),
      'http://127.0.0.1:8097/media?url=${Uri.encodeComponent(play)}',
    );
    expect(api.playbackUrl(play, viaProxy: false), play);

    api.configure(baseUrl: '');
    expect(api.playbackUrl(play, viaProxy: true), play);
  });

  test('Cookie 登录复用用户会话且不注册匿名 ttwid', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/tab/feed/') {
        return _json({
          'status_code': 0,
          'aweme_list': [_aweme()],
        });
      }
      if (request.url.path == '/aweme/v1/web/comment/list/') {
        return _json({
          'status_code': 0,
          'comments': [
            {
              'cid': 'c1',
              'text': '登录后的评论',
              'user': {'sec_uid': 'u1', 'nickname': '用户'},
            },
          ],
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);

    api.setUserCookie(
      'ttwid=user-ttwid; sessionid=user-session; msToken=user-ms',
    );
    expect(api.hasUserCookie, isTrue);

    final page = await api.fetchFeed();
    final comments = await api.fetchComments(page.items.single);
    expect(comments.items.single.text, '登录后的评论');

    expect(
      captured.where((request) => request.url.host == 'ttwid.bytedance.com'),
      isEmpty,
    );
    final feed = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/tab/feed/',
    );
    expect(feed.headers['cookie'], contains('ttwid=user-ttwid'));
    expect(feed.headers['cookie'], contains('sessionid=user-session'));
    expect(feed.headers['x-douyin-cookie'], contains('sessionid=user-session'));
    expect(feed.url.queryParameters['msToken'], 'user-ms');
  });

  test('匿名读取受保护接口时提示登录', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {'set-cookie': 'ttwid=test-ttwid'},
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/comment/list/') {
        return http.Response('', 200);
      }
      if (request.url.path == '/aweme/v1/web/tab/feed/') {
        return _json({
          'status_code': 0,
          'aweme_list': [_aweme()],
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    final page = await api.fetchFeed();

    expect(
      () => api.fetchComments(page.items.single),
      throwsA(
        isA<DouyinApiException>().having(
          (error) => error.code,
          'code',
          'LOGIN_REQUIRED',
        ),
      ),
    );
  });

  test('解析关注流、关注/粉丝列表、喜欢列表与账号资料', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      return switch (request.url.path) {
        '/aweme/v1/web/follow/feed/' => _json({
          'status_code': 0,
          'aweme_list': [_aweme()],
          'max_cursor': '123',
          'has_more': 1,
        }),
        '/aweme/v1/web/user/following/list/' => _json({
          'status_code': 0,
          'followings': [
            {
              'user': {'sec_uid': 'following-1', 'nickname': '关注的人'},
            },
          ],
          'max_time': '999',
          'has_more': 1,
        }),
        '/aweme/v1/web/user/follower/list/' => _json({
          'status_code': 0,
          'followers': [
            {'sec_uid': 'follower-1', 'nickname': '粉丝'},
          ],
          'max_time': '888',
          'has_more': 0,
        }),
        '/aweme/v1/web/aweme/favorite/' => _json({
          'status_code': 0,
          'aweme_list': [_aweme()],
          'max_cursor': 0,
          'has_more': 0,
        }),
        '/aweme/v1/web/user/profile/self/' => _json({
          'status_code': 0,
          'user': {'sec_uid': 'self-1', 'nickname': '我'},
        }),
        _ => http.Response('{}', 404),
      };
    });
    final api = _api(client);
    addTearDown(api.close);

    api.setUserCookie(
      'ttwid=user-ttwid; sessionid=user-session; msToken=user-ms',
    );

    final following = await api.fetchFollowingFeed();
    expect(following.items.single.author.nickname, '创作者');
    expect(following.cursor, '123');
    expect(following.hasMore, isTrue);
    final followRequest = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/follow/feed/',
    );
    expect(followRequest.url.queryParameters['max_cursor'], '0');

    final relations = await api.fetchUserRelations('author-sec-uid');
    expect(relations.items.single.id, 'following-1');
    expect(relations.cursor, '999');
    expect(relations.hasMore, isTrue);

    final fans = await api.fetchUserRelations(
      'author-sec-uid',
      followers: true,
    );
    expect(fans.items.single.nickname, '粉丝');
    final fanRequests = captured
        .where(
          (request) => request.url.path == '/aweme/v1/web/user/follower/list/',
        )
        .toList();
    expect(fanRequests.single.url.queryParameters['source_type'], '2');

    await api.fetchUserRelations(
      'author-sec-uid',
      followers: true,
      cursor: '888',
    );
    expect(captured.last.url.queryParameters['source_type'], '1');

    final liked = await api.fetchUserLiked('self-1');
    expect(liked.items, hasLength(1));
    expect(liked.hasMore, isFalse);

    final self = await api.fetchSelfProfile();
    expect(self.id, 'self-1');
    expect(self.nickname, '我');
  });

  test('喜欢列表遇到空响应会退避重试，并带 verifyFp 去 webid', () async {
    final captured = <http.Request>[];
    var favoriteCalls = 0;
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {
            'set-cookie': 'ttwid=test-ttwid; Path=/; Domain=.bytedance.com',
          },
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/aweme/favorite/') {
        favoriteCalls += 1;
        // 首次模拟抖音对该接口的风控空响应。
        if (favoriteCalls == 1) return http.Response('', 200);
        return _json({
          'status_code': 0,
          'aweme_list': [_aweme()],
          'max_cursor': '9',
          'has_more': 0,
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=user; ttwid=tt; s_v_web_id=verify-fp');

    final page = await api.fetchUserLiked('self-1');
    expect(page.items, hasLength(1));
    expect(favoriteCalls, 2);
    final favorite = captured.last;
    expect(favorite.url.path, '/aweme/v1/web/aweme/favorite/');
    expect(favorite.url.queryParameters['verifyFp'], 'verify-fp');
    expect(favorite.url.queryParameters['fp'], 'verify-fp');
    expect(favorite.url.queryParameters['min_cursor'], '0');
    expect(favorite.url.queryParameters['cut_version'], '1');
    expect(favorite.url.queryParameters['publish_video_strategy_type'], '2');
    expect(favorite.url.queryParameters.containsKey('webid'), isFalse);
  });

  test('解析云端收藏、收藏夹与观看历史', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      return switch (request.url.path) {
        '/aweme/v1/web/aweme/listcollection/' => _json({
          'status_code': 0,
          'aweme_list': [_aweme()],
          'cursor': '10',
          'has_more': 1,
        }),
        '/aweme/v1/web/collects/list/' => _json({
          'status_code': 0,
          'collects': [
            {
              'collects_id': 'folder-1',
              'collects_name': '灵感',
              'aweme_count': 3,
              'cover': {
                'url_list': ['https://example.com/folder.jpg'],
              },
            },
          ],
          'cursor': '20',
          'has_more': 0,
        }),
        '/aweme/v1/web/collects/video/list/' => _json({
          'status_code': 0,
          'aweme_list': [_aweme()],
          'cursor': '0',
          'has_more': 0,
        }),
        '/aweme/v1/web/history/read/' => _json({
          'status_code': 0,
          'aweme_list': [_aweme()],
          'max_cursor': '30',
          'has_more': 1,
        }),
        _ => http.Response('{}', 404),
      };
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie(
      'ttwid=user-ttwid; sessionid=user-session; msToken=user-ms',
    );

    final collected = await api.fetchCollectedPosts();
    expect(collected.items.single.id, '7372484719360687401');
    expect(collected.cursor, '10');
    expect(collected.hasMore, isTrue);
    final collectRequest = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/aweme/listcollection/',
    );
    expect(collectRequest.method, 'POST');
    expect(
      collectRequest.url.queryParameters['publish_video_strategy_type'],
      '2',
    );
    expect(collectRequest.body, contains('cursor=0'));
    expect(collectRequest.body, contains('count=10'));

    final folders = await api.fetchCollectionFolders();
    final folder = folders.items.single;
    expect(folder.id, 'folder-1');
    expect(folder.name, '灵感');
    expect(folder.count, 3);
    expect(folder.coverUrl, 'https://example.com/folder.jpg');
    expect(folders.cursor, '20');
    expect(folders.hasMore, isFalse);

    final videos = await api.fetchCollectionVideos('folder-1');
    expect(videos.items.single.author.nickname, '创作者');
    final videoRequest = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/collects/video/list/',
    );
    expect(videoRequest.url.queryParameters['collects_id'], 'folder-1');

    final history = await api.fetchWatchHistory();
    expect(history.items.single.id, '7372484719360687401');
    expect(history.cursor, '30');
    expect(history.hasMore, isTrue);
  });

  test('搜索作品解析 data_list、游标与分页', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {
            'set-cookie': 'ttwid=test-ttwid; Path=/; Domain=.bytedance.com',
          },
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/general/search/single/') {
        return _json({
          'status_code': 0,
          'data': [
            {'type': 1, 'aweme_info': _aweme()},
            {'type': 4},
          ],
          'cursor': 20,
          'has_more': 1,
          'business_config': {
            'next_page': {
              'cursor': 20,
              'has_more': 1,
              'search_id': 'search-id-1',
              'backtrace': 'backtrace-1',
            },
          },
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=user-session');

    final page = await api.searchVideos('猫咪');
    final request = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/general/search/single/',
    );
    expect(request.url.queryParameters['keyword'], '猫咪');
    expect(request.url.queryParameters['offset'], '0');
    expect(request.url.queryParameters['count'], '10');
    expect(request.url.queryParameters['search_channel'], 'aweme_general');
    expect(request.url.queryParameters['search_source'], 'normal_search');
    expect(request.url.queryParameters['enable_history'], '1');
    expect(request.url.queryParameters['is_filter_search'], '0');
    expect(request.url.queryParameters['need_filter_settings'], '1');
    expect(request.url.queryParameters['list_type'], 'single');
    expect(request.url.queryParameters.containsKey('sort_type'), isFalse);
    expect(page.items.single.id, '7372484719360687401');
    expect(page.cursor, '20');
    expect(page.hasMore, isTrue);
    expect(page.searchId, 'search-id-1');
    expect(page.backtrace, 'backtrace-1');

    await api.searchVideos('猫咪', sortType: 2, publishTime: 7);
    final filtered = captured.lastWhere(
      (request) => request.url.path == '/aweme/v1/web/general/search/single/',
    );
    expect(filtered.url.queryParameters.containsKey('sort_type'), isFalse);
    expect(filtered.url.queryParameters['is_filter_search'], '1');
    expect(
      filtered.url.queryParameters['filter_selected'],
      '{"sort_type":"2","publish_time":"7"}',
    );
    expect(filtered.url.queryParameters['need_filter_settings'], '1');
  });

  test('搜索翻页带回 search_id 与 backtrace', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {
            'set-cookie': 'ttwid=test-ttwid; Path=/; Domain=.bytedance.com',
          },
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/general/search/single/') {
        return _json({
          'status_code': 0,
          'data': [
            {'aweme_info': _aweme()},
          ],
          'has_more': 0,
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=user-session');

    await api.searchVideos(
      '猫咪',
      cursor: '20',
      searchId: 'search-id-2',
      backtrace: 'backtrace-2',
    );
    final request = captured.lastWhere(
      (request) => request.url.path == '/aweme/v1/web/general/search/single/',
    );
    expect(request.url.queryParameters['offset'], '20');
    expect(request.url.queryParameters['search_id'], 'search-id-2');
    expect(request.url.queryParameters['backtrace'], 'backtrace-2');
    expect(request.url.queryParameters['need_filter_settings'], '0');
  });

  test('已登录搜索遇到 2483 按风控验证处理而非宣判 Cookie 失效', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      return _json({'status_code': 2483});
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=t1; sessionid=user-session');

    await expectLater(
      api.searchVideos('猫咪'),
      throwsA(
        isA<DouyinApiException>()
            .having((error) => error.code, 'code', 'VERIFY_CHECK')
            .having((error) => error.message, 'message', contains('验证')),
      ),
    );
    expect(api.hasUserCookie, isTrue);
    expect(api.userCookie, contains('sessionid=user-session'));
  });

  test('匿名搜索遇到 2483 仍明确提示需要登录 Cookie', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {
            'set-cookie': 'ttwid=test-ttwid; Path=/; Domain=.bytedance.com',
          },
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      return _json({'status_code': 2483});
    });
    final api = _api(client);
    addTearDown(api.close);

    await expectLater(
      api.searchVideos('猫咪'),
      throwsA(
        isA<DouyinApiException>()
            .having((error) => error.code, 'code', 'UPSTREAM_2483')
            .having((error) => error.message, 'message', contains('Cookie')),
      ),
    );
  });

  test('综合搜索首屏为空时回退视频搜索', () async {
    final paths = <String>[];
    final client = MockClient((request) async {
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {
            'set-cookie': 'ttwid=test-ttwid; Path=/; Domain=.bytedance.com',
          },
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      paths.add(request.url.path);
      if (request.url.path == '/aweme/v1/web/general/search/single/') {
        return _json({'status_code': 0, 'data': []});
      }
      if (request.url.path == '/aweme/v1/web/search/item/') {
        return _json({
          'status_code': 0,
          'data': [
            {'type': 1, 'aweme_info': _aweme()},
          ],
          'has_more': 0,
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=user-session');

    final page = await api.searchVideos('猫咪');
    expect(page.items.single.id, '7372484719360687401');
    expect(paths, [
      '/aweme/v1/web/general/search/single/',
      '/aweme/v1/web/search/item/',
    ]);
  });

  test('综合 verify_check 回退视频搜索并跳过后续综合请求', () async {
    var generalCalls = 0;
    var videoCalls = 0;
    final client = MockClient((request) async {
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {
            'set-cookie': 'ttwid=test-ttwid; Path=/; Domain=.bytedance.com',
          },
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/general/search/single/') {
        generalCalls += 1;
        return _json({
          'status_code': 0,
          'data': [],
          'search_nil_info': {'search_nil_type': 'verify_check'},
        });
      }
      if (request.url.path == '/aweme/v1/web/search/item/') {
        videoCalls += 1;
        return _json({
          'status_code': 0,
          'data': [
            {'type': 1, 'aweme_info': _aweme()},
          ],
          'has_more': 0,
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=user-session');

    final first = await api.searchVideos('猫咪');
    expect(first.items.single.id, '7372484719360687401');
    expect(generalCalls, 1);
    expect(videoCalls, 1);

    final second = await api.searchVideos('猫咪2');
    expect(second.items.single.id, '7372484719360687401');
    expect(generalCalls, 1);
    expect(videoCalls, 2);
  });

  test('搜索空响应按风控处理', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {
            'set-cookie': 'ttwid=test-ttwid; Path=/; Domain=.bytedance.com',
          },
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      return http.Response('', 200);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=user-session');

    await expectLater(
      api.searchVideos('猫咪'),
      throwsA(
        isA<DouyinApiException>().having(
          (error) => error.code,
          'code',
          'VERIFY_CHECK',
        ),
      ),
    );
    await expectLater(
      api.searchVideos('猫咪2'),
      throwsA(
        isA<DouyinApiException>().having(
          (error) => error.code,
          'code',
          'VERIFY_CHECK',
        ),
      ),
    );
  });

  test('搜索 status_code 2154 按风控处理', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {
            'set-cookie': 'ttwid=test-ttwid; Path=/; Domain=.bytedance.com',
          },
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      return _json({'status_code': 2154});
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=user-session');

    await expectLater(
      api.searchVideos('猫咪'),
      throwsA(
        isA<DouyinApiException>().having(
          (error) => error.code,
          'code',
          'VERIFY_CHECK',
        ),
      ),
    );
  });

  test('匿名读取话题资料并解析热度', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {
            'set-cookie': 'ttwid=test-ttwid; Path=/; Domain=.bytedance.com',
          },
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/challenge/detail/') {
        return _json({
          'status_code': 0,
          'ch_info': {
            'cid': '1583473777833997',
            'cha_name': '茶啊二中',
            'desc': '青春校园话题',
            'view_count': 8289256244,
            'user_count': 198677,
            'hashtag_profile': 'https://example.com/topic.jpg',
          },
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);

    final topic = await api.fetchTopic('1583473777833997');
    final request = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/challenge/detail/',
    );
    expect(request.url.queryParameters['ch_id'], '1583473777833997');
    expect(topic.name, '茶啊二中');
    expect(topic.description, '青春校园话题');
    expect(topic.viewCount, 8289256244);
    expect(topic.userCount, 198677);
    expect(topic.coverUrl, 'https://example.com/topic.jpg');
    expect(topic.webUrl, 'https://www.douyin.com/hashtag/1583473777833997');
    expect(api.hasUserCookie, isFalse);
  });

  test('话题作品列表匿名时提示登录且不发请求', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);

    await expectLater(
      api.fetchTopicVideos('1583473777833997'),
      throwsA(
        isA<DouyinApiException>().having(
          (error) => error.message,
          'message',
          contains('Cookie'),
        ),
      ),
    );
    expect(
      captured.where(
        (request) => request.url.path == '/aweme/v1/web/challenge/aweme/',
      ),
      isEmpty,
    );
  });

  test('登录后按游标读取话题作品', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {
            'set-cookie': 'ttwid=test-ttwid; Path=/; Domain=.bytedance.com',
          },
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/challenge/aweme/') {
        return _json({
          'status_code': 0,
          'aweme_list': [_aweme()],
          'cursor': 18,
          'has_more': 1,
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=user-session');

    final page = await api.fetchTopicVideos('1583473777833997');
    final request = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/challenge/aweme/',
    );
    expect(request.url.queryParameters['ch_id'], '1583473777833997');
    expect(request.url.queryParameters['sort_type'], '0');
    expect(page.items.single.id, '7372484719360687401');
    expect(page.cursor, '18');
    expect(page.hasMore, isTrue);
  });

  test('匿名读取热榜词条相关视频并支持游标', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {
            'set-cookie': 'ttwid=test-ttwid; Path=/; Domain=.bytedance.com',
          },
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/hot/search/video/list/') {
        return _json({
          'status_code': 0,
          'aweme_list': [_aweme()],
          'cursor': 12,
          'has_more': 1,
          'total': 20,
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);

    final page = await api.fetchHotVideos('测试热点');
    final request = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/hot/search/video/list/',
    );
    expect(request.url.queryParameters['hotword'], '测试热点');
    expect(request.url.queryParameters['offset'], '0');
    expect(request.url.queryParameters['count'], '12');
    expect(page.items.single.id, '7372484719360687401');
    expect(page.cursor, '12');
    expect(page.hasMore, isTrue);
    expect(api.hasUserCookie, isFalse);
  });

  test('拒绝空 Cookie', () {
    final api = DouyinWebApi(
      client: MockClient((_) async => http.Response('', 404)),
    );
    addTearDown(api.close);
    expect(
      () => api.setUserCookie('not-a-cookie'),
      throwsA(isA<DouyinApiException>()),
    );
  });

  test('没有 sessionid 的 Cookie 不算登录态并给出明确提示', () {
    final api = DouyinWebApi(
      client: MockClient((_) async => http.Response('', 404)),
    );
    addTearDown(api.close);
    expect(
      () => api.setUserCookie('ttwid=only-anonymous; msToken=ms'),
      throwsA(
        isA<DouyinApiException>()
            .having((error) => error.code, 'code', 'INVALID_COOKIE')
            .having((error) => error.message, 'message', contains('sessionid')),
      ),
    );
    expect(api.hasUserCookie, isFalse);
  });

  test('同源代理请求携带合并后的完整 Cookie 与参考页 Referer', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.path == '/webid') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/general/search/single/' ||
          request.url.path == '/aweme/v1/web/search/item/') {
        return _json({'status_code': 0, 'data': [], 'has_more': 0});
      }
      return http.Response('{}', 404);
    });
    final api = DouyinWebApi(client: client);
    addTearDown(api.close);
    api.configure(baseUrl: 'http://127.0.0.1:8097');
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    await api.searchVideos('猫咪');
    final request = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/general/search/single/',
    );
    final forwardedCookie = request.headers['x-douyin-cookie'] ?? '';
    expect(forwardedCookie, contains('sessionid=user-session'));
    expect(forwardedCookie, contains('s_v_web_id=verify_'));
    expect(forwardedCookie, contains('UIFID_TEMP='));
    expect(
      request.headers['x-douyin-referer'],
      startsWith('https://www.douyin.com/search/'),
    );
  });

  test('拒绝非法接口地址', () {
    final api = DouyinWebApi(
      client: MockClient((_) async => http.Response('', 200)),
    );
    addTearDown(api.close);
    expect(
      () => api.configure(baseUrl: 'ftp://example.com'),
      throwsA(isA<DouyinApiException>()),
    );
  });

  test('通知使用全部通知分组并解析互动内容', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/notice/') {
        return _json({
          'status_code': 0,
          'notice_list_v2': [
            {
              'nid': 7678882579545834530,
              'nid_str': '7678882579545834530',
              'type': 41,
              'create_time': 1787879175,
              'user_id': 851452410996249,
              'general_notice': {
                'title': '',
                'content': '',
                'schema_text': '查看详情',
              },
              'digg': {
                'merge_count': 4,
                'content': '',
                'from_user': [
                  {
                    'uid': '3353958604610730',
                    'nickname': '态度一定要合适',
                    'avatar_thumb': {
                      'url_list': ['https://example.com/like.jpg'],
                    },
                  },
                ],
                'comment': {'text': '荒野乱斗的保密协议堪比一张厕纸'},
              },
            },
            {
              'nid_str': '7674970498916926490',
              'type': 31,
              'create_time': 1786968322,
              'comment': {
                'content': '',
                'reply_comment': {'text': '回复内容'},
                'comment': {
                  'text': '其实点赞了也不会学习',
                  'user': {
                    'uid': '2377593827105991',
                    'nickname': '闭',
                    'avatar_thumb': {
                      'url_list': ['https://example.com/comment.jpg'],
                    },
                  },
                },
                'aweme': {'desc': '作品描述'},
              },
            },
            {
              'nid_str': '7674970498916926491',
              'type': 33,
              'create_time': 1786968323,
              'follow': {
                'from_user': {
                  'uid': '115900771205168',
                  'nickname': '新粉丝',
                  'avatar_thumb': {
                    'url_list': ['https://example.com/follow.jpg'],
                  },
                },
                'content': '关注了你',
              },
            },
            {
              'nid_str': '7674970498916926492',
              'type': 45,
              'create_time': 1786968324,
              'at': {
                'user_info': {
                  'uid': '1392451499079756',
                  'nickname': '乐柚',
                  'avatar_thumb': {
                    'url_list': ['https://example.com/at.jpg'],
                  },
                },
                'content': '@白糖突然想到 试试去吧',
              },
              'general_notice': {'content': '@白糖突然想到 试试去吧'},
            },
          ],
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie(
      'ttwid=user-ttwid; sessionid=user-session; msToken=user-ms',
    );

    final notices = await api.fetchNotices();
    expect(notices, hasLength(4));

    expect(notices[0].id, '7678882579545834530');
    expect(notices[0].title, '态度一定要合适 等4人赞了你的评论');
    expect(notices[0].content, '荒野乱斗的保密协议堪比一张厕纸');
    expect(notices[0].avatar, 'https://example.com/like.jpg');
    expect(notices[0].userId, '3353958604610730');
    expect(notices[0].createdAt?.millisecondsSinceEpoch, 1787879175000);

    expect(notices[1].title, '闭 回复了你的评论');
    expect(notices[1].content, '其实点赞了也不会学习');
    expect(notices[1].avatar, 'https://example.com/comment.jpg');

    expect(notices[2].title, '新粉丝 关注了你');
    expect(notices[2].content, isEmpty);
    expect(notices[2].avatar, 'https://example.com/follow.jpg');

    expect(notices[3].title, '乐柚 在评论中提到了你');
    expect(notices[3].content, '@白糖突然想到 试试去吧');
    expect(notices[3].avatar, 'https://example.com/at.jpg');

    final noticeRequest = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/notice/',
    );
    expect(noticeRequest.url.queryParameters['notice_group'], '700');
    expect(noticeRequest.url.queryParameters['is_mark_read'], '0');
  });

  test('通知支持按分组读取、服务端已读标记与未读数汇总', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/notice/') {
        return _json({'status_code': 0, 'notice_list_v2': const []});
      }
      if (request.url.path == '/aweme/v1/web/notice/count/') {
        return _json({
          'status_code': 0,
          'notice_count': [
            {'group': 700, 'count': 3},
            {'group': 960, 'count': 2},
          ],
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    await api.fetchNotices(group: 2, markRead: true);
    final readRequest = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/notice/',
    );
    expect(readRequest.url.queryParameters['notice_group'], '2');
    expect(readRequest.url.queryParameters['is_mark_read'], '1');

    final unread = await api.fetchNoticeUnreadCount();
    expect(unread, 5);
    final countRequest = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/notice/count/',
    );
    expect(countRequest.url.queryParameters['is_new_notice'], '1');
    expect(countRequest.url.queryParameters['need_social_count'], '1');
  });

  test('通知分页以 max_time 为游标，只有首页携带 is_mark_read=1', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/notice/') {
        final maxTime = request.url.queryParameters['max_time'];
        if (maxTime == '0') {
          return _json({
            'status_code': 0,
            'has_more': 1,
            'max_time': 1700000000,
            'notice_list_v2': [
              {
                'nid_str': 'n1',
                'type': 41,
                'create_time': 1700000001,
                'aweme_id': 'aweme-1',
                'digg': {
                  'from_user': [
                    {'uid': 1, 'sec_uid': 's1', 'nickname': '甲'},
                  ],
                },
              },
            ],
          });
        }
        return _json({
          'status_code': 0,
          'has_more': 0,
          'max_time': 1600000000,
          'notice_list_v2': [
            {
              'nid_str': 'n2',
              'type': 31,
              'create_time': 1690000000,
              'comment': {
                'comment': {'text': '旧评论'},
                'aweme': {'aweme_id': 'aweme-2', 'desc': '旧作品'},
              },
            },
          ],
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    final first = await api.fetchNoticesPage(group: 700, markRead: true);
    expect(first.items.single.id, 'n1');
    expect(first.items.single.awemeId, 'aweme-1');
    expect(first.maxTime, 1700000000);
    expect(first.hasMore, isTrue);

    final second = await api.fetchNoticesPage(
      group: 700,
      markRead: true,
      maxTime: first.maxTime,
    );
    expect(second.items.single.id, 'n2');
    expect(second.items.single.opensComments, isTrue);
    expect(second.hasMore, isFalse);
    expect(second.maxTime, 1600000000);

    final noticeRequests = captured
        .where((request) => request.url.path == '/aweme/v1/web/notice/')
        .toList();
    expect(noticeRequests, hasLength(2));
    expect(noticeRequests.first.url.queryParameters['max_time'], '0');
    expect(noticeRequests.first.url.queryParameters['is_mark_read'], '1');
    expect(noticeRequests.last.url.queryParameters['max_time'], '1700000000');
    expect(
      noticeRequests.last.url.queryParameters['is_mark_read'],
      '0',
      reason: '翻页请求不能重复标记已读',
    );
  });

  test('视频弹幕发送走 danmaku/post_v2：参数放 query，uid 缓存后复用', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/user/profile/self/') {
        return _json({
          'status_code': 0,
          'user': {
            'sec_uid': 'MS4wLjABAAAA-self',
            'uid': '12345',
            'nickname': '我自己',
          },
        });
      }
      if (request.url.path == '/aweme/v1/web/danmaku/post_v2/') {
        return _json({'status_code': 0});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    await api.sendDanmaku(
      'aweme-1',
      position: const Duration(seconds: 12, milliseconds: 500),
      text: ' 好看 ',
    );
    final request = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/danmaku/post_v2/',
    );
    expect(request.method, 'POST');
    expect(request.url.host, 'www-hj.douyin.com');
    expect(request.body, isEmpty);
    expect(request.url.queryParameters['item_id'], 'aweme-1');
    expect(request.url.queryParameters['offset_time'], '12500');
    expect(request.url.queryParameters['text'], '好看');
    expect(request.url.queryParameters['user_id'], '12345');
    expect(request.url.queryParameters['enter_from'], 'video_detail');
    expect(request.url.queryParameters['previous_page'], 'video_detail');
    expect(request.url.queryParameters['a_bogus'], isNotEmpty);

    // 第二次发送复用已解析的 uid，不再请求账号资料。
    await api.sendDanmaku('aweme-1', position: Duration.zero, text: '再来一条');
    expect(
      captured.where(
        (request) => request.url.path == '/aweme/v1/web/user/profile/self/',
      ),
      hasLength(1),
    );
  });

  group('直播发言 sendLiveComment', () {
    const room = LiveRoom(
      id: '7000000000000000001',
      title: '直播间',
      webRid: '615189692839',
    );

    test('走页面桥 /__douyin/page/live_comment，携带直播间与 Cookie', () async {
      final captured = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/__douyin/page/live_comment');
        captured.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode({
            'ok': true,
            'message': {'id': '999', 'nickname': '我自己', 'content': '主播好'},
          }),
          200,
          headers: {
            'content-type': 'application/json; charset=utf-8',
            'x-douyin-cookies': _cookieHeader({'ttwid': 'refreshed'}),
          },
        );
      });
      final api = _api(client);
      addTearDown(api.close);
      api.configure(baseUrl: 'http://127.0.0.1:8080');
      api.pageBridgeEnabledOverride = true;
      api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

      final sent = await api.sendLiveComment(room, ' 主播好 ');

      expect(sent.id, '999');
      expect(sent.nickname, '我自己');
      expect(sent.content, '主播好');
      expect(captured, hasLength(1));
      final body = captured.single;
      expect(body['webRid'], '615189692839');
      expect(body['roomId'], '7000000000000000001');
      expect(body['content'], '主播好');
      expect((body['cookies'] as Map)['sessionid'], 'user-session');
      // 桥回写的 Cookie 只吸收会话续期；设备指纹（ttwid）不吸收，登录 Cookie 不漂移。
      expect(api.sessionCookieMap()['ttwid'], 'user-ttwid');
    });

    test('校验登录、字数与直播间信息', () async {
      final client = MockClient((_) async => http.Response('{}', 404));
      final api = _api(client);
      addTearDown(api.close);
      api.configure(baseUrl: 'http://127.0.0.1:8080');
      api.pageBridgeEnabledOverride = true;

      await expectLater(
        () => api.sendLiveComment(room, '你好'),
        throwsA(
          isA<DouyinApiException>().having(
            (error) => error.code,
            'code',
            'LOGIN_REQUIRED',
          ),
        ),
      );
      api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

      await expectLater(
        () => api.sendLiveComment(room, '   '),
        throwsA(
          isA<DouyinApiException>().having(
            (error) => error.message,
            'message',
            '请输入 1 到 50 个字',
          ),
        ),
      );
      await expectLater(
        () => api.sendLiveComment(room, '字' * 51),
        throwsA(
          isA<DouyinApiException>().having(
            (error) => error.message,
            'message',
            '请输入 1 到 50 个字',
          ),
        ),
      );
      await expectLater(
        () => api.sendLiveComment(const LiveRoom(id: '1', title: '无房间号'), '你好'),
        throwsA(
          isA<DouyinApiException>().having(
            (error) => error.message,
            'message',
            '直播间信息还没准备好',
          ),
        ),
      );
    });

    test('非 Web 预览没有页面桥时给出明确提示且不发请求', () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls += 1;
        return http.Response('{}', 404);
      });
      final api = _api(client);
      addTearDown(api.close);
      api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

      await expectLater(
        () => api.sendLiveComment(room, '你好'),
        throwsA(
          isA<DouyinApiException>().having(
            (error) => error.code,
            'code',
            'BRIDGE_UNAVAILABLE',
          ),
        ),
      );
      expect(calls, 0);
    });
  });

  test('不感兴趣上报走 commit/dislike/item，aweme_id 同时在 query 与表单', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/commit/dislike/item/') {
        return _json({'status_code': 0});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    await api.markNotInterested('aweme-9');
    final request = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/commit/dislike/item/',
    );
    expect(request.method, 'POST');
    expect(request.url.host, 'www-hj.douyin.com');
    expect(request.url.queryParameters['aweme_id'], 'aweme-9');
    expect(Uri.splitQueryString(request.body), {'aweme_id': 'aweme-9'});
    expect(request.url.queryParameters['a_bogus'], isNotEmpty);
  });

  test('新建收藏夹与移入收藏夹走 collects/maintain 与 collects/video/move', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/collects/maintain/') {
        return _json({
          'status_code': 0,
          'collects_info': {
            'collects_id_str': '3',
            'collects_name': '海边',
            'total_number': 0,
          },
        });
      }
      if (request.url.path == '/aweme/v1/web/collects/video/move/') {
        return _json({'status_code': 0});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    final folder = await api.createCollectionFolder('海边');
    expect(folder.id, '3');
    expect(folder.name, '海边');
    final createRequest = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/collects/maintain/',
    );
    expect(createRequest.url.host, 'www-hj.douyin.com');
    expect(createRequest.url.queryParameters['action'], '1');
    expect(createRequest.url.queryParameters['collects_name'], '海边');
    expect(createRequest.url.queryParameters['secret'], '1');
    expect(createRequest.body, isEmpty);

    await api.moveToCollectionFolder('71', folder);
    final moveRequest = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/collects/video/move/',
    );
    expect(moveRequest.url.queryParameters['item_ids'], '71');
    expect(moveRequest.url.queryParameters['item_type'], '2');
    expect(moveRequest.url.queryParameters['to_collects_id'], '3');
    expect(moveRequest.url.queryParameters['collects_name'], '海边');
    expect(moveRequest.url.queryParameters['update_collects_sort'], 'true');
    expect(moveRequest.url.queryParameters['move_collects_list'], '3');
  });

  test('收藏夹改名、删除与移出作品走对应写接口', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/collects/maintain/' ||
          request.url.path == '/aweme/v1/web/collects/video/move/') {
        return _json({'status_code': 0});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');
    const folder = RemoteCollection(
      id: '3',
      name: '海边',
      count: 2,
      coverUrl: '',
      isPublic: false,
    );

    await api.renameCollectionFolder(folder, name: ' 山间 ', public: false);
    final rename = captured.last;
    expect(rename.url.host, 'www-hj.douyin.com');
    expect(rename.url.path, '/aweme/v1/web/collects/maintain/');
    expect(rename.url.queryParameters['action'], '0');
    expect(rename.url.queryParameters['collects_id'], '3');
    expect(rename.url.queryParameters['collects_name'], '山间');
    expect(rename.url.queryParameters['secret'], '1');
    expect(rename.body, isEmpty);

    await api.deleteCollectionFolder(folder);
    final deleted = captured.last;
    expect(deleted.url.path, '/aweme/v1/web/collects/maintain/');
    expect(deleted.url.queryParameters['action'], '2');
    expect(deleted.url.queryParameters['collects_id'], '3');
    expect(deleted.url.queryParameters.containsKey('collects_name'), isFalse);
    expect(deleted.url.queryParameters.containsKey('secret'), isFalse);

    await api.removeFromCollectionFolder('71', folder);
    final remove = captured.last;
    expect(remove.url.path, '/aweme/v1/web/collects/video/move/');
    expect(remove.url.queryParameters['item_ids'], '71');
    expect(remove.url.queryParameters['item_type'], '2');
    expect(remove.url.queryParameters['from_collects_id'], '3');
    expect(remove.url.queryParameters['collects_name'], '海边');
    expect(remove.url.queryParameters.containsKey('to_collects_id'), isFalse);
  });

  test('收藏夹目录与接口解析公开/私密状态', () {
    expect(
      RemoteCollection.fromDouyin({
        'collects_id_str': '1',
        'collects_name': '私密',
        'status': 1,
      }).isPublic,
      isFalse,
    );
    expect(
      RemoteCollection.fromDouyin({
        'collects_id_str': '2',
        'collects_name': '公开',
        'status': 0,
      }).isPublic,
      isTrue,
    );
    expect(
      RemoteCollection.fromDouyin({
        'collects_id_str': '3',
        'collects_name': '隐藏',
        'secret': 1,
      }).isPublic,
      isFalse,
    );
    expect(
      RemoteCollection.fromDouyin({
        'collects_id_str': '4',
        'collects_name': '默认',
      }).isPublic,
      isTrue,
    );
  });

  test('批量读取私信联系人备注', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/im/user/info/') {
        return _json({
          'status_code': 0,
          'data': [
            {
              'uid': 106887083436,
              'sec_uid': 'sec-1',
              'nickname': '圣无灵',
              'remark_name': '陈俊光',
              'avatar_thumb': {
                'url_list': ['https://example.com/remark.jpg'],
              },
              'follow_status': 2,
            },
            {'uid': '2', 'sec_uid': 'sec-2', 'nickname': '没有备注'},
          ],
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie(
      'ttwid=user-ttwid; sessionid=user-session; msToken=user-ms',
    );

    final users = await api.fetchImUserInfos(['sec-1', 'sec-2', 'sec-1', '']);
    expect(users, hasLength(2));
    expect(users.first.uid, '106887083436');
    expect(users.first.nickname, '圣无灵');
    expect(users.first.remarkName, '陈俊光');
    expect(users.first.displayName, '陈俊光');
    expect(users.first.avatar, 'https://example.com/remark.jpg');
    expect(users[1].remarkName, isEmpty);
    expect(users[1].displayName, '没有备注');

    final request = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/im/user/info/',
    );
    expect(request.method, 'POST');
    final form = Uri.splitQueryString(request.body);
    expect(jsonDecode(form['sec_user_ids']!), ['sec-1', 'sec-2']);
  });

  test('点赞写请求带 CSRF 降档头、成套公共参数且业务参数在表单', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/commit/item/digg/') {
        return _json({'status_code': 0});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie(
      'ttwid=user-ttwid; sessionid=user-session; msToken=user-ms',
    );

    await api.likePost('7372484719360687401', true);
    final request = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/commit/item/digg/',
    );
    expect(request.method, 'POST');
    expect(request.headers['x-secsdk-csrf-token'], 'DOWNGRADE');
    // 直连 HTTP 绝不发伪造 dtrait / 自制票据头（MyDouyin 实测会导致登出）。
    expect(request.headers['x-tt-session-dtrait'], isNull);
    expect(request.headers['bd-ticket-guard-version'], isNull);
    expect(request.headers['bd-ticket-guard-client-data'], isNull);
    expect(request.headers['bd-ticket-guard-ree-public-key'], isNull);
    expect(request.url.host, 'www-hj.douyin.com');
    expect(request.url.queryParameters.containsKey('aweme_id'), isFalse);
    final verifyFp = request.url.queryParameters['verifyFp']!;
    expect(verifyFp, startsWith('verify_'));
    expect(request.url.queryParameters['fp'], verifyFp);
    expect(request.headers['cookie'], contains('s_v_web_id=$verifyFp'));
    expect(request.url.queryParameters['version_code'], '170400');
    expect(request.url.queryParameters['version_name'], '17.4.0');
    expect(request.url.queryParameters['pc_client_type'], '1');
    expect(request.url.queryParameters.containsKey('screen_width'), isFalse);
    expect(request.url.queryParameters.containsKey('cpu_core_num'), isFalse);
    expect(
      request.url.queryParameters.containsKey('update_version_code'),
      isFalse,
    );
    expect(request.url.queryParameters['a_bogus'], isNotEmpty);
    expect(Uri.splitQueryString(request.body), {
      'aweme_id': '7372484719360687401',
      'item_type': '0',
      'type': '1',
    });
  });

  test('写接口优先使用服务端下发的 CSRF 令牌', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.method == 'HEAD' &&
          request.url.path == '/service/2/abtest_config/') {
        return http.Response(
          '',
          200,
          headers: {'x-ware-csrf-token': 'ignored,csrf-token-123'},
        );
      }
      if (request.url.path == '/aweme/v1/web/commit/item/digg/') {
        return _json({'status_code': 0});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie(
      'ttwid=user-ttwid; sessionid=user-session; msToken=user-ms',
    );

    await api.likePost('7372484719360687401', true);
    final request = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/commit/item/digg/',
    );
    expect(request.headers['x-secsdk-csrf-token'], 'csrf-token-123');
  });

  test('取消点赞同样走 commit/item/digg 并提交 type=0', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/commit/item/digg/') {
        return _json({'status_code': 0});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    await api.likePost('7372484719360687401', false);
    final request = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/commit/item/digg/',
    );
    expect(request.url.host, 'www-hj.douyin.com');
    expect(request.headers['x-secsdk-csrf-token'], 'DOWNGRADE');
    expect(request.url.queryParameters['version_code'], '170400');
    expect(request.url.queryParameters['version_name'], '17.4.0');
    expect(Uri.splitQueryString(request.body), {
      'aweme_id': '7372484719360687401',
      'item_type': '0',
      'type': '0',
    });
    expect(
      captured.where((request) => request.url.path.contains('cancel')),
      isEmpty,
    );
  });

  test('评论点赞走 comment/digg：参数放 query，digg_type 1/2，level 1/3', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/comment/digg') {
        return _json({'status_code': 0});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    await api.likeComment('7372484719360687401', 'c-1', true);
    await api.likeComment('7372484719360687401', 'r-1', false, reply: true);
    final requests = captured
        .where((request) => request.url.path == '/aweme/v1/web/comment/digg')
        .toList();
    expect(requests, hasLength(2));
    final like = requests.first;
    expect(like.method, 'POST');
    expect(like.url.host, 'www-hj.douyin.com');
    expect(like.body, isEmpty);
    expect(like.url.queryParameters['cid'], 'c-1');
    expect(like.url.queryParameters['aweme_id'], '7372484719360687401');
    expect(like.url.queryParameters['digg_type'], '1');
    expect(like.url.queryParameters['level'], '1');
    expect(like.url.queryParameters['channel_id'], '0');
    expect(like.url.queryParameters['app_name'], 'aweme');
    expect(like.url.queryParameters['item_type'], '0');
    expect(like.url.queryParameters['enter_from'], 'video_detail');
    expect(like.url.queryParameters['previous_page'], 'video_detail');
    expect(like.url.queryParameters['a_bogus'], isNotEmpty);
    expect(like.headers['x-secsdk-csrf-token'], 'DOWNGRADE');
    final unlike = requests.last;
    expect(unlike.url.queryParameters['cid'], 'r-1');
    expect(unlike.url.queryParameters['digg_type'], '2');
    expect(unlike.url.queryParameters['level'], '3');
  });

  test('收藏走 aweme/collect 表单并支持图文 aweme_type=68', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/aweme/collect/') {
        return _json({'status_code': 0});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    await api.collectPost('7372484719360687401', true);
    final primary = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/aweme/collect/',
    );
    expect(primary.method, 'POST');
    expect(primary.url.host, 'www-hj.douyin.com');
    expect(primary.headers['x-secsdk-csrf-token'], 'DOWNGRADE');
    expect(primary.headers['x-tt-session-dtrait'], isNull);
    expect(primary.headers['bd-ticket-guard-client-data'], isNull);
    expect(primary.url.queryParameters['verifyFp'], isNotEmpty);
    expect(primary.url.queryParameters['version_code'], '170400');
    expect(Uri.splitQueryString(primary.body), {
      'action': '1',
      'aweme_id': '7372484719360687401',
      'aweme_type': '0',
    });

    captured.clear();
    await api.collectPost('7372484719360687401', false, awemeType: 68);
    final cancel = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/aweme/collect/',
    );
    expect(Uri.splitQueryString(cancel.body), {
      'action': '0',
      'aweme_id': '7372484719360687401',
      'aweme_type': '68',
    });
    expect(
      captured.where(
        (request) => request.url.path == '/aweme/v1/web/commit/item/collect/',
      ),
      isEmpty,
    );
  });

  test('关注先解析数字 uid 再提交表单，并缓存 uid', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/user/profile/other/') {
        return _json({
          'status_code': 0,
          'user': {'uid': '123456789', 'sec_uid': 'sec-author'},
        });
      }
      if (request.url.path == '/aweme/v1/web/commit/follow/user/') {
        final form = Uri.splitQueryString(request.body);
        return _json({
          'status_code': 0,
          'follow_status': form['type'] == '1' ? 1 : 0,
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    expect(await api.followAuthor('', 'sec-author', true), 1);
    final profile = captured.firstWhere(
      (request) => request.url.path == '/aweme/v1/web/user/profile/other/',
    );
    expect(profile.url.queryParameters['sec_user_id'], 'sec-author');
    final follow = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/commit/follow/user/',
    );
    expect(follow.method, 'POST');
    // 与 MyDouyin followEndpoint 一致走主域 www.douyin.com。
    expect(follow.url.host, 'www.douyin.com');
    expect(follow.headers['x-secsdk-csrf-token'], 'DOWNGRADE');
    expect(follow.headers['x-tt-session-dtrait'], isNull);
    expect(follow.headers['referer'], 'https://www.douyin.com/user/sec-author');
    expect(follow.url.queryParameters['verifyFp'], isNotEmpty);
    expect(follow.url.queryParameters['version_code'], '170400');
    expect(Uri.splitQueryString(follow.body), {
      'user_id': '123456789',
      'type': '1',
    });

    captured.clear();
    expect(await api.followAuthor('', 'sec-author', false), 0);
    expect(
      captured.where(
        (request) => request.url.path == '/aweme/v1/web/user/profile/other/',
      ),
      isEmpty,
    );
    final unfollow = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/commit/follow/user/',
    );
    expect(Uri.splitQueryString(unfollow.body), {
      'user_id': '123456789',
      'type': '0',
    });
  });

  test('关注解析不到 uid 时抛出明确错误且不发关注请求', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/user/profile/other/') {
        return _json({'status_code': 0, 'user': <String, Object?>{}});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    await expectLater(
      api.followAuthor('', 'sec-missing', true),
      throwsA(
        isA<DouyinApiException>().having(
          (error) => error.code,
          'code',
          'FOLLOW_TARGET_MISSING',
        ),
      ),
    );
    expect(
      captured.where(
        (request) => request.url.path == '/aweme/v1/web/commit/follow/user/',
      ),
      isEmpty,
    );
  });

  test('关注缺少 uid 与 sec_uid 时抛出明确错误', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    await expectLater(
      api.followAuthor('', '', true),
      throwsA(
        isA<DouyinApiException>().having(
          (error) => error.code,
          'code',
          'FOLLOW_TARGET_MISSING',
        ),
      ),
    );
    expect(
      captured.where(
        (request) => request.url.path == '/aweme/v1/web/commit/follow/user/',
      ),
      isEmpty,
    );
  });

  test('关注响应 follow_status 与请求不一致时报错', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/commit/follow/user/') {
        return _json({'status_code': 0, 'follow_status': 0});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    await expectLater(
      api.followAuthor('123456789', 'sec-author', true),
      throwsA(
        isA<DouyinApiException>()
            .having((error) => error.code, 'code', 'FOLLOW_UNCONFIRMED')
            .having((error) => error.message, 'message', '抖音未更新关注状态'),
      ),
    );
  });

  test('关注接口 HTTP 403 给出明确拒绝提示', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/commit/follow/user/') {
        return http.Response('', 403);
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    await expectLater(
      api.followAuthor('123456789', 'sec-author', true),
      throwsA(
        isA<DouyinApiException>().having(
          (error) => error.message,
          'message',
          contains('抖音拒绝了关注操作（HTTP 403）'),
        ),
      ),
    );
    expect(
      captured.where(
        (request) => request.url.path == '/aweme/v1/web/commit/follow/user/',
      ),
      isNotEmpty,
    );
  });

  test('写接口普通空响应有限重试，评论绝不重试，风控响应头立即停手并冷却', () async {
    var diggCalls = 0;
    var commentCalls = 0;
    final client = MockClient((request) async {
      if (request.url.host == 'mcs.zijieapi.com' ||
          request.url.path == '/webid') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.method == 'HEAD' ||
          request.url.path.startsWith('/service/')) {
        return http.Response('', 200);
      }
      if (request.url.path == '/aweme/v1/web/comment/publish') {
        commentCalls += 1;
        return http.Response('', 200);
      }
      expect(request.url.path, '/aweme/v1/web/commit/item/digg/');
      diggCalls += 1;
      if (diggCalls <= 3) return http.Response('', 200);
      return http.Response(
        '',
        200,
        headers: {'x-tt-verify-passport-decision': 'verify'},
      );
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    await expectLater(
      api.likePost('7372484719360687401', true),
      throwsA(
        isA<DouyinApiException>().having(
          (error) => error.code,
          'code',
          'WRITE_UNCONFIRMED',
        ),
      ),
    );
    expect(diggCalls, 3);

    await expectLater(
      api.publishComment('7372484719360687401', 'hi'),
      throwsA(isA<DouyinApiException>()),
    );
    expect(commentCalls, 1);

    await expectLater(
      api.likePost('7372484719360687401', true),
      throwsA(
        isA<DouyinApiException>()
            .having((error) => error.code, 'code', 'VERIFY_CHECK')
            .having((error) => error.message, 'message', contains('人机验证')),
      ),
    );
    final beforeBlockedRetry = diggCalls;
    await expectLater(
      api.likePost('7372484719360687401', true),
      throwsA(
        isA<DouyinApiException>().having(
          (error) => error.code,
          'code',
          'VERIFY_COOLDOWN',
        ),
      ),
    );
    expect(diggCalls, beforeBlockedRetry);
  });

  test('拉取私信动态表情策略配置并解析筛选可用表情', () async {
    late http.Request captured;
    final client = MockClient((request) async {
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response('', 200, headers: {'set-cookie': 'ttwid=tt'});
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/im/strategy/config') {
        captured = request;
        return _json({
          'status_code': 0,
          'interactive_resource_config': {
            '互动表情-26常规（新-0902）': {
              'interactive_resources': [
                {
                  'display_name': '续火花',
                  'static_url': 'https://example.com/xuhuohua.png',
                  'static_type': 'png',
                  'animate_url': 'https://example.com/xuhuohua.png',
                  'animate_type': 'png',
                  'width': 100,
                  'height': 100,
                  'resource_type': 4,
                  'version': 2,
                  'biz_type': 1,
                  'extra': {'light_interaction': '续火花'},
                },
                {
                  'display_name': '续火花',
                  'static_url': 'https://example.com/duplicate.png',
                  'width': 100,
                  'height': 100,
                  'resource_type': 4,
                  'version': 1,
                  'biz_type': 1,
                },
                {
                  'display_name': '摇骰子',
                  'static_url': 'https://example.com/shaizi.png',
                  'static_type': 'png',
                  'animate_url': 'https://example.com/shaizi.webp',
                  'animate_type': 'webp',
                  'width': 100,
                  'height': 100,
                  'resource_type': 5,
                  'version': 2,
                  'biz_type': 1,
                  'extra': {'light_interaction': '摇骰子-轻互动能力'},
                },
                {
                  'display_name': '过期表情',
                  'static_url': 'https://example.com/expired.png',
                  'width': 100,
                  'height': 100,
                  'resource_type': 4,
                  'version': 1,
                  'biz_type': 1,
                  'visible_start_time': 1,
                  'visible_end_time': 2,
                },
              ],
            },
          },
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);

    final emojis = await api.fetchDynamicEmojis(force: true);
    expect(emojis.map((emoji) => emoji.displayName), ['续火花', '摇骰子']);
    expect(captured.url.path, '/aweme/v1/web/im/strategy/config');
    expect(captured.url.queryParameters['scenes'], '["interactive_resources"]');
    expect(captured.url.queryParameters['app_id'], '1128');
    expect(captured.url.queryParameters['aid'], '1128');
    expect(captured.url.queryParameters['version_code'], '170400');
    expect(captured.url.queryParameters['version_name'], '17.4.0');
    expect(captured.url.queryParameters['publish_video_strategy_type'], '2');
    expect(captured.url.queryParameters['device_platform'], 'webapp');
    expect(captured.url.queryParameters['a_bogus'], isNotEmpty);

    final first = emojis.first;
    expect(first.category, '互动表情-26常规（新-0902）');
    expect(first.isAvailableAt(DateTime(2026, 12, 20)), isTrue);
    final content = first.toMessageContent();
    expect(content['aweType'], 507);
    expect(content['display_name'], '续火花');
    expect(content['image_type'], 'png');
    expect(content['resource_type'], 4);
    expect(content['version'], 2);
    expect(content['biz_type'], 1);
    expect(content['extra'], {'light_interaction': '续火花'});
    final url = content['url'] as Map<String, Object?>;
    expect(url['uri'], 'https://example.com/xuhuohua.png');
    expect(url['url_list'], ['https://example.com/xuhuohua.png']);

    final second = emojis.last.toMessageContent();
    expect(second['image_type'], 'webp');
    expect((second['extra'] as Map)['light_interaction'], '摇骰子-轻互动能力');
    final secondUrl = second['url'] as Map<String, Object?>;
    expect(secondUrl['url_list'], [
      'https://example.com/shaizi.png',
      'https://example.com/shaizi.webp',
    ]);
  });

  test('读取私信收藏表情与热门 GIF：走 IM 接口并按资源列表解析', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response('', 200, headers: {'set-cookie': 'ttwid=tt'});
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/im/resource/list/aggregation/') {
        return _json({
          'status_code': 0,
          'custom_sticker_page_list': {
            'resources': [
              {
                'stickers': [
                  {
                    'display_name': '开心',
                    'id': 778899,
                    'id_str': '778899',
                    'origin_package_id': 55,
                    'animate_type': 'webp',
                    'sticker_type': 12,
                    'resource_type': 2,
                    'width': 120,
                    'height': 120,
                    'static_url': {
                      'uri': 'static/fav',
                      'url_list': ['https://example.com/fav.webp'],
                    },
                  },
                  {'display_name': '缺地址', 'id': 777},
                ],
              },
            ],
            'is_completed': false,
            'next_cursor': 50,
          },
        });
      }
      if (request.url.path == '/aweme/v1/web/im/resources/emoticon/trending') {
        return _json({
          'status_code': 0,
          'emoticon_data': {
            'stickers': [
              {
                'display_name': '猫猫',
                'single_hey_can_id': 13572468,
                'animate_type': 'gif',
                'resource_type': 2,
                'width': 200,
                'height': 200,
                'animate_url': {
                  'uri': 'gif/cat',
                  'url_list': ['https://example.com/cat.gif'],
                },
              },
            ],
          },
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);

    await expectLater(
      api.fetchFavoriteStickers(),
      throwsA(
        isA<DouyinApiException>().having(
          (error) => error.code,
          'code',
          'LOGIN_REQUIRED',
        ),
      ),
    );
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    final page = await api.fetchFavoriteStickers();
    expect(page.items.map((sticker) => sticker.name), ['开心']);
    expect(page.items.single.id, 778899);
    expect(page.items.single.packageId, 55);
    expect(page.items.single.previewUrl, 'https://example.com/fav.webp');
    expect(page.hasMore, isTrue);
    expect(page.nextCursor, 50);
    final favRequest = captured.firstWhere(
      (request) =>
          request.url.path == '/aweme/v1/web/im/resource/list/aggregation/',
    );
    expect(favRequest.url.queryParameters['app_id'], '1128');
    expect(favRequest.url.queryParameters['scenes'], 'CUSTOM_STICKER_PAGE');
    expect(favRequest.url.queryParameters['custom_cursor'], '0');
    expect(favRequest.url.queryParameters['custom_page_size'], '50');
    expect(favRequest.url.queryParameters['source'], 'CUSTOM_STICKER_PAGE');
    expect(favRequest.url.queryParameters['aid'], '1128');

    final gifs = await api.fetchTrendingStickers();
    expect(gifs.map((sticker) => sticker.name), ['猫猫']);
    expect(gifs.single.gifId, 13572468);
    expect(gifs.single.previewUrl, 'https://example.com/cat.gif');
    final gifRequest = captured.firstWhere(
      (request) =>
          request.url.path == '/aweme/v1/web/im/resources/emoticon/trending',
    );
    expect(gifRequest.url.queryParameters['cursor'], '0');
    expect(gifRequest.url.queryParameters['count'], '50');
    expect(gifRequest.url.queryParameters['groupId'], '1');
  });

  test('视频分类搜索走 search/item 接口并解析分页票据', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/search/item/') {
        return _json({
          'status_code': 0,
          'data': [
            {'type': 1, 'aweme_info': _aweme()},
          ],
          'has_more': 1,
          'business_config': {
            'next_page': {
              'cursor': 24,
              'has_more': 1,
              'search_id': 'video-search-id',
            },
          },
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    final page = await api.searchVideos('猫咪', searchChannel: 'aweme_video_web');
    final request = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/search/item/',
    );
    expect(request.url.queryParameters['search_channel'], 'aweme_video_web');
    expect(request.url.queryParameters['search_source'], 'normal_search');
    expect(request.url.queryParameters['count'], '10');
    expect(request.url.queryParameters['is_filter_search'], '0');
    expect(request.url.queryParameters['pc_search_top_1_params'], isNull);
    expect(page.items.single.id, '7372484719360687401');
    expect(page.cursor, '24');
    expect(page.hasMore, isTrue);
    expect(page.searchId, 'video-search-id');
  });

  test('用户搜索走 discover/search 并解析服务端游标与 search_id', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/discover/search/') {
        return _json({
          'status_code': 0,
          'cursor': 20,
          'has_more': 1,
          'log_pb': {'impr_id': 'user-impr-1'},
          'user_list': [
            {
              'user_info': {
                'sec_uid': 'user-sec-1',
                'uid': '123456',
                'nickname': '搜索用户',
                'signature': '个人简介',
                'unique_id': 'douyin_123',
                'follower_count': 1200,
                'avatar_thumb': {
                  'url_list': ['https://example.com/user.jpg'],
                },
              },
            },
          ],
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    final page = await api.searchUsersPage('搜索');
    final request = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/discover/search/',
    );
    expect(request.url.queryParameters['search_channel'], 'aweme_user_web');
    expect(request.url.queryParameters['search_source'], 'normal_search');
    expect(request.url.queryParameters['offset'], '0');
    expect(request.url.queryParameters['count'], '10');
    expect(
      request.url.queryParameters.containsKey('need_filter_settings'),
      isFalse,
    );
    expect(page.items.single.id, 'user-sec-1');
    expect(page.items.single.uid, '123456');
    expect(page.items.single.nickname, '搜索用户');
    expect(page.items.single.uniqueId, 'douyin_123');
    expect(page.items.single.followerCount, 1200);
    expect(page.cursor, '20');
    expect(page.hasMore, isTrue);
    expect(page.searchId, 'user-impr-1');

    final nextCaptured = <http.Request>[];
    final nextClient = MockClient((request) async {
      nextCaptured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/discover/search/') {
        return _json({'status_code': 0, 'user_list': [], 'has_more': 0});
      }
      return http.Response('{}', 404);
    });
    final nextApi = _api(nextClient);
    addTearDown(nextApi.close);
    nextApi.setUserCookie('ttwid=user-ttwid; sessionid=user-session');
    await nextApi.searchUsersPage('搜索', cursor: '20', searchId: 'user-impr-1');
    final nextRequest = nextCaptured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/discover/search/',
    );
    expect(nextRequest.url.queryParameters['offset'], '20');
    expect(nextRequest.url.queryParameters['search_id'], 'user-impr-1');
    expect(nextRequest.url.queryParameters['count'], '10');
  });

  test('直播搜索走 live/search 并展开 rawdata 房间', () async {
    final captured = <http.Request>[];
    final room = {
      'id_str': 'live-room-1',
      'title': '唱歌直播',
      'cover': {
        'url_list': ['https://example.com/live-cover.jpg'],
      },
      'owner': {
        'nickname': '主播',
        'avatar_thumb': {
          'url_list': ['https://example.com/live-avatar.jpg'],
        },
        'web_rid': '88888',
      },
      'stats': {'user_count': 3200},
      'stream_url': {
        'hls_pull_url_map': {'HD1': 'https://example.com/live.m3u8'},
        'flv_pull_url': {'HD1': 'https://example.com/live.flv'},
      },
    };
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/live/search/') {
        return _json({
          'status_code': 0,
          'cursor': 20,
          'has_more': 1,
          'log_pb': {'impr_id': 'live-impr-1'},
          'data': [
            {
              'type': 1,
              'lives': {'rawdata': jsonEncode(room)},
            },
          ],
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    final page = await api.searchLivePage('唱歌');
    final request = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/live/search/',
    );
    expect(request.url.queryParameters['search_channel'], 'aweme_live');
    expect(request.url.queryParameters['search_source'], 'normal_search');
    expect(request.url.queryParameters['offset'], '0');
    expect(request.url.queryParameters['count'], '15');
    expect(request.url.queryParameters['list_type'], 'single');
    expect(
      request.url.queryParameters.containsKey('need_filter_settings'),
      isFalse,
    );
    expect(page.items, hasLength(1));
    final item = page.items.single;
    expect(item.id, 'live-room-1');
    expect(item.title, '唱歌直播');
    expect(item.nickname, '主播');
    expect(item.webRid, '88888');
    expect(item.viewers, 3200);
    expect(item.hlsUrl, 'https://example.com/live.m3u8');
    expect(item.flvUrl, 'https://example.com/live.flv');
    expect(page.cursor, '20');
    expect(page.hasMore, isTrue);
    expect(page.searchId, 'live-impr-1');
  });

  test('音乐搜索走综合接口 aweme_music 频道并解析 music_info', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/general/search/single/') {
        return _json({
          'status_code': 0,
          'cursor': 15,
          'has_more': 1,
          'log_pb': {'impr_id': 'music-impr-1'},
          'data': [
            {
              'type': 1,
              'music_info': {
                'id_str': 'music-1',
                'title': '测试神曲',
                'author': '音乐人',
                'cover_large': {
                  'url_list': ['https://example.com/music-cover.jpg'],
                },
                'duration': 30000,
                'user_count': 52000,
                'is_original': true,
              },
            },
            // 无 music_info 的卡片应被忽略而不是报错。
            {'type': 2, 'aweme_info': _aweme()},
          ],
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    final page = await api.searchMusicPage('神曲');
    final request = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/general/search/single/',
    );
    expect(request.url.queryParameters['search_channel'], 'aweme_music');
    expect(request.url.queryParameters['list_type'], 'single');
    expect(page.items, hasLength(1));
    final music = page.items.single;
    expect(music.id, 'music-1');
    expect(music.title, '测试神曲');
    expect(music.author, '音乐人');
    expect(music.coverUrl, 'https://example.com/music-cover.jpg');
    expect(music.contentCount, 52000);
    expect(music.isOriginal, isTrue);
    expect(page.cursor, '15');
    expect(page.hasMore, isTrue);
    expect(page.searchId, 'music-impr-1');
  });

  test('合集搜索提取 aweme_mix_info 卡片并保留作品预览', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/general/search/single/') {
        return _json({
          'status_code': 0,
          'cursor': 15,
          'has_more': 0,
          'data': [
            {
              'type': 1,
              'aweme_mix_info': {
                'mix_id': 'mix-1',
                'mix_name': '旅行日记',
                'cover_url': {
                  'url_list': ['https://example.com/mix-cover.jpg'],
                },
                'total_item_count': 12,
                'author': {'sec_uid': 'sec-1', 'nickname': '合集作者'},
                'mix_items': [
                  {'aweme_info': _aweme()},
                ],
              },
            },
            // 普通作品卡片没有 mix_id，应被忽略。
            {'type': 1, 'aweme_info': _aweme()},
          ],
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    final page = await api.searchMixPage('旅行');
    final request = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/general/search/single/',
    );
    expect(request.url.queryParameters['search_channel'], 'aweme_general');
    expect(page.items, hasLength(1));
    final mix = page.items.single;
    expect(mix.id, 'mix-1');
    expect(mix.name, '旅行日记');
    expect(mix.coverUrl, 'https://example.com/mix-cover.jpg');
    expect(mix.postCount, 12);
    expect(mix.author?.nickname, '合集作者');
    expect(mix.previewPosts, hasLength(1));
    expect(page.hasMore, isFalse);
  });

  test('合集作品列表解析 mix/detail 的 aweme_list', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/mix/detail/') {
        return _json({
          'status_code': 0,
          'cursor': 20,
          'has_more': 1,
          'aweme_list': [
            {'aweme_info': _aweme()},
          ],
        });
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    final page = await api.fetchMixPosts('mix-9');
    final request = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/mix/detail/',
    );
    expect(request.url.queryParameters['mix_id'], 'mix-9');
    expect(request.url.queryParameters['cursor'], '0');
    expect(page.items, hasLength(1));
    expect(page.items.single.id, '7372484719360687401');
    expect(page.cursor, '20');
    expect(page.hasMore, isTrue);
  });

  test('直连请求即使捕获票据也不在 HTTP 层附加自制 client-data 与 dtrait 头', () async {
    final captured = <http.Request>[];
    final serverData = base64Encode(
      utf8.encode(jsonEncode({'ticket': 'ticket-1', 'ts_sign': 'ts.1.abc'})),
    );
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/tab/feed/') {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'status_code': 0,
              'aweme_list': [_aweme()],
            }),
          ),
          200,
          headers: {
            'content-type': 'application/json; charset=utf-8',
            'bd-ticket-guard-server-data': serverData,
          },
        );
      }
      if (request.url.path == '/aweme/v1/web/commit/item/digg/') {
        return _json({'status_code': 0});
      }
      return http.Response('{}', 404);
    });
    final api = _api(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    await api.fetchFeed(count: 2);
    await api.likePost('7372484719360687401', true);
    final like = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/commit/item/digg/',
    );
    expect(like.headers['bd-ticket-guard-web-version'], isNull);
    expect(like.headers['bd-ticket-guard-client-data'], isNull);
    expect(like.headers['bd-ticket-guard-web-sign-type'], isNull);
    expect(like.headers['x-tt-session-dtrait'], isNull);
    expect(like.headers['cookie'], contains('bd_ticket_guard_client_data='));
  });
}
