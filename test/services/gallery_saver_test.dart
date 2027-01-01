import 'package:doudou/services/gallery_saver.dart';
import 'package:doudou/services/gallery_saver_io.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 通道交互依赖 binding；下载挂接的真实 socket 测试在 gallery_hook_test.dart
/// （binding 会拦截 HTTP 返回 400，两者不能合并在同一套件）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('galleryMediaType：按扩展名分流', () {
    test('视频扩展名', () {
      expect(galleryMediaType('clip.mp4'), GalleryMediaType.video);
      expect(galleryMediaType('clip.MOV'), GalleryMediaType.video);
    });
    test('图片扩展名', () {
      expect(galleryMediaType('doudou_1.jpg'), GalleryMediaType.image);
      expect(galleryMediaType('doudou_2.heic'), GalleryMediaType.image);
    });
    test('无法进相册的类型返回 null', () {
      expect(galleryMediaType('notes.txt'), isNull);
      expect(galleryMediaType('noext'), isNull);
    });
  });

  group('saveToGalleryViaChannel：平台通道交互', () {
    final messenger = TestDefaultBinaryMessengerBinding
        .instance
        .defaultBinaryMessenger;

    tearDown(() {
      messenger.setMockMethodCallHandler(galleryChannel, null);
    });

    test('平台返回 true 时保存成功并携带参数', () async {
      String? seenPath;
      Object? seenVideo;
      messenger.setMockMethodCallHandler(galleryChannel, (call) async {
        expect(call.method, 'save');
        seenPath = call.arguments['path'] as String?;
        seenVideo = call.arguments['isVideo'];
        return true;
      });

      final ok = await saveToGalleryViaChannel(
        '/tmp/doudou/clip.mp4',
        isVideo: true,
      );

      expect(ok, isTrue);
      expect(seenPath, '/tmp/doudou/clip.mp4');
      expect(seenVideo, isTrue);
    });

    test('平台返回 null 时视为失败', () async {
      messenger.setMockMethodCallHandler(galleryChannel, (call) async => null);
      expect(await saveToGalleryViaChannel('a.jpg', isVideo: false), isFalse);
    });

    test('平台拒绝（PlatformException）时返回 false 不抛错', () async {
      messenger.setMockMethodCallHandler(galleryChannel, (call) async {
        throw PlatformException(code: 'denied', message: '存储权限被拒绝');
      });
      expect(await saveToGalleryViaChannel('a.mp4', isVideo: true), isFalse);
    });

    test('通道未实现（MissingPluginException）时返回 false 不抛错', () async {
      messenger.setMockMethodCallHandler(galleryChannel, null);
      expect(await saveToGalleryViaChannel('a.mp4', isVideo: true), isFalse);
    });
  });
}
