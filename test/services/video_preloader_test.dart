import 'dart:async';

import 'package:doudou/models/video_post.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/services/video_preloader.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart'
    as platform_interface;

VideoPost _video(String id) => VideoPost(
  id: id,
  description: '作品 $id',
  author: VideoAuthor(id: 'author-$id', nickname: '作者', avatarUrl: ''),
  coverUrl: '',
  videoUrl: 'https://video.example.test/$id.mp4',
  webUrl: '',
  likeCount: 0,
  commentCount: 0,
  shareCount: 0,
  collectCount: 0,
  duration: const Duration(seconds: 10),
);

VideoPost _image(String id) => VideoPost(
  id: id,
  description: '图文 $id',
  author: VideoAuthor(id: 'author-$id', nickname: '作者', avatarUrl: ''),
  coverUrl: '',
  videoUrl: '',
  webUrl: '',
  likeCount: 0,
  commentCount: 0,
  shareCount: 0,
  collectCount: 0,
  duration: Duration.zero,
  images: ['https://image.example.test/$id.jpg'],
);

class _FakeVideoPlayerPlatform extends platform_interface.VideoPlayerPlatform {
  final sources = <int, platform_interface.DataSource>{};
  final streams = <int, StreamController<platform_interface.VideoEvent>>{};
  final calls = <(String, int, Object?)>[];
  final disposed = <int>[];
  final positions = <int, Duration>{};
  bool autoInitialize = true;
  int failPlays = 0;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(
    platform_interface.VideoCreationOptions options,
  ) async {
    final id = sources.length;
    sources[id] = options.dataSource;
    streams[id] = StreamController<platform_interface.VideoEvent>(
      onCancel: () async {},
    );
    if (autoInitialize) initializePlayer(id);
    return id;
  }

  void initializePlayer(int id) {
    streams[id]!.add(
      platform_interface.VideoEvent(
        eventType: platform_interface.VideoEventType.initialized,
        duration: const Duration(seconds: 10),
        size: const Size(1920, 1080),
      ),
    );
  }

  @override
  Stream<platform_interface.VideoEvent> videoEventsFor(int playerId) =>
      streams[playerId]!.stream;

  @override
  Future<void> dispose(int playerId) async {
    disposed.add(playerId);
  }

  @override
  Future<void> play(int playerId) async {
    calls.add(('play', playerId, null));
    if (failPlays > 0) {
      failPlays -= 1;
      throw Exception('play blocked');
    }
  }

  @override
  Future<void> pause(int playerId) async {
    calls.add(('pause', playerId, null));
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {
    calls.add(('loop', playerId, looping));
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    calls.add(('speed', playerId, speed));
  }

  @override
  Future<void> setVolume(int playerId, double volume) async {
    calls.add(('volume', playerId, volume));
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    positions[playerId] = position;
    calls.add(('seek', playerId, position));
  }

  @override
  Future<Duration> getPosition(int playerId) async =>
      positions[playerId] ?? Duration.zero;

  @override
  Widget buildViewWithOptions(platform_interface.VideoViewOptions options) =>
      SizedBox(key: ValueKey('fake_video_${options.playerId}'));

  Future<void> close() async {
    for (final stream in streams.values) {
      if (!stream.isClosed) await stream.close();
    }
  }
}

Future<void> _waitUntil(
  bool Function() condition, {
  int attempts = 250,
}) async {
  for (var i = 0; i < attempts; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  fail('等待条件超时');
}

int _playerIdFor(String uri) {
  for (final entry in _platform.sources.entries) {
    if (entry.value.uri == uri) return entry.key;
  }
  fail('没有找到地址为 $uri 的播放器');
}

late _FakeVideoPlayerPlatform _platform;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late platform_interface.VideoPlayerPlatform originalPlatform;

  setUp(() {
    originalPlatform = platform_interface.VideoPlayerPlatform.instance;
    _platform = _FakeVideoPlayerPlatform();
    platform_interface.VideoPlayerPlatform.instance = _platform;
  });

  tearDown(() async {
    try {
      await _platform.close();
    } finally {
      platform_interface.VideoPlayerPlatform.instance = originalPlatform;
    }
  });

  test('只为后续 ahead 条视频预热，预热完成后可按源交接控制器', () async {
    final api = DouyinWebApi(
      client: MockClient((_) async => http.Response('', 404)),
    );
    addTearDown(api.close);
    final preloader = VideoPreloader(
      api: api,
      ahead: 2,
      primeDuration: const Duration(milliseconds: 10),
    );
    final posts = [_video('p0'), _video('p1'), _video('p2'), _video('p3')];
    preloader.update(posts, 0);

    await _waitUntil(
      () => preloader.isReady('p1') && preloader.isReady('p2'),
    );
    expect(preloader.entryCount, 2);
    expect(_platform.sources, hasLength(2));
    expect(
      _platform.sources.values.map((source) => source.uri).toSet(),
      {posts[1].videoUrl, posts[2].videoUrl},
    );
    expect(_platform.sources.values.first.httpHeaders, videoRequestHeaders);

    final p1Id = _playerIdFor(posts[1].videoUrl);
    final p1Calls = _platform.calls
        .where((call) => call.$2 == p1Id)
        .map((call) => (call.$1, call.$3))
        .toList();
    expect(p1Calls, [
      ('loop', false),
      ('volume', 1.0),
      ('pause', null),
      ('volume', 0.0),
      ('play', null),
      ('speed', 1.0),
      ('pause', null),
      ('seek', Duration.zero),
      ('volume', 1.0),
    ]);
    expect(_platform.positions[p1Id], Duration.zero);

    final ready = preloader.takeReady(posts[1], posts[1].videoUrl);
    expect(ready, isNotNull);
    expect(ready!.value.isInitialized, isTrue);
    expect(ready.value.isPlaying, isFalse);
    expect(preloader.entryCount, 1);
    expect(preloader.takeReady(posts[1], posts[1].videoUrl), isNull);

    final p2Id = _playerIdFor(posts[2].videoUrl);
    preloader.update(posts, 2);
    await _waitUntil(() => _platform.disposed.contains(p2Id));
    await _waitUntil(() => preloader.isReady('p3'));
    expect(_platform.disposed, isNot(contains(p1Id)));

    await ready.dispose();
    preloader.dispose();
    await _waitUntil(
      () => _platform.disposed.length == _platform.sources.length,
    );
  });

  test('跳过图文作品，只预热有播放源的视频', () async {
    final api = DouyinWebApi(
      client: MockClient((_) async => http.Response('', 404)),
    );
    addTearDown(api.close);
    final preloader = VideoPreloader(
      api: api,
      ahead: 2,
      primeDuration: Duration.zero,
    );
    final posts = [_video('p0'), _image('p1'), _video('p2')];
    preloader.update(posts, 0);

    await _waitUntil(() => preloader.isReady('p2'));
    expect(_platform.sources, hasLength(1));
    expect(_platform.sources.values.single.uri, posts[2].videoUrl);
    expect(preloader.entryCount, 1);
    expect(preloader.isReady('p1'), isFalse);

    preloader.dispose();
    await _waitUntil(() => _platform.disposed.length == 1);
  });

  test('预热连续失败两次后放弃该作品，不再重复创建', () async {
    _platform.failPlays = 100;
    final api = DouyinWebApi(
      client: MockClient((_) async => http.Response('', 404)),
    );
    addTearDown(api.close);
    final preloader = VideoPreloader(
      api: api,
      ahead: 1,
      primeDuration: const Duration(milliseconds: 2),
    );
    final posts = [_video('p0'), _video('p1')];
    preloader.update(posts, 0);
    await _waitUntil(() => _platform.disposed.length == 1);
    expect(preloader.entryCount, 0);
    expect(preloader.isReady('p1'), isFalse);

    preloader.update(posts, 0);
    await _waitUntil(() => _platform.disposed.length == 2);
    expect(_platform.sources, hasLength(2));

    preloader.update(posts, 0);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(_platform.sources, hasLength(2));
    expect(preloader.entryCount, 0);
  });

  test('dispose 在预热过程中释放已创建的控制器', () async {
    final api = DouyinWebApi(
      client: MockClient((_) async => http.Response('', 404)),
    );
    addTearDown(api.close);
    final preloader = VideoPreloader(
      api: api,
      ahead: 1,
      primeDuration: const Duration(milliseconds: 40),
    );
    preloader.update([_video('p0'), _video('p1')], 0);
    await _waitUntil(() => _platform.sources.isNotEmpty);

    preloader.dispose();
    await _waitUntil(() => _platform.disposed.length == 1);
    expect(preloader.entryCount, 0);
  });
}
