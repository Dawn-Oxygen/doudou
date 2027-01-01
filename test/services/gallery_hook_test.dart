import 'dart:convert';
import 'dart:io';

import 'package:doudou/services/download_result.dart';
import 'package:doudou/services/downloader_io.dart';
import 'package:flutter_test/flutter_test.dart';

/// 不初始化 TestWidgetsFlutterBinding，让本地 HttpServer 走真实 socket
/// （binding 初始化后所有 HTTP 请求被拦截返回 400）。
void main() {
  late HttpServer server;
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('doudou_gallery_test');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  });

  tearDown(() async {
    await server.close(force: true);
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('默认路径不挂接相册：宿主平台上 savedToGallery 为 false', () async {
    server.listen(
      (request) => request.response
        ..add(utf8.encode('video-bytes'))
        ..close(),
    );
    final result = await downloadMedia(
      url: 'http://${server.address.address}:${server.port}/clip.mp4',
      fileName: 'clip.mp4',
      resolveDirectory: () async => tempDir,
    );
    expect(result.savedToGallery, isFalse, reason: '默认无 hook、宿主非移动平台');
    expect(await File(result.location).exists(), isTrue);
  });

  test('相册写入成功：标记 savedToGallery 并删除源文件', () async {
    server.listen(
      (request) => request.response
        ..add(utf8.encode('video-bytes'))
        ..close(),
    );
    final calls = <(String, bool)>[];
    final target = File('${tempDir.path}${Platform.pathSeparator}clip2.mp4');
    final result = await downloadMedia(
      url: 'http://${server.address.address}:${server.port}/clip2.mp4',
      fileName: 'clip2.mp4',
      resolveDirectory: () async => tempDir,
      saveToGalleryHook: (path, {required bool isVideo}) async {
        calls.add((path, isVideo));
        return true;
      },
    );
    expect(result.savedToGallery, isTrue);
    expect(calls.single.$2, isTrue, reason: 'mp4 应识别为视频');
    expect(calls.single.$1, target.path);
    expect(await target.exists(), isFalse, reason: '相册写入成功后清理源文件');
    expect(result.location.endsWith('clip2.mp4'), isTrue);
  });

  test('相册写入失败：保留源文件且不标记', () async {
    server.listen(
      (request) => request.response
        ..add(utf8.encode('bytes'))
        ..close(),
    );
    final result = await downloadMedia(
      url: 'http://${server.address.address}:${server.port}/p.jpg',
      fileName: 'p.jpg',
      resolveDirectory: () async => tempDir,
      saveToGalleryHook: (path, {required bool isVideo}) async => false,
    );
    expect(result.savedToGallery, isFalse);
    expect(await File(result.location).exists(), isTrue);
  });

  test('相册写入抛异常：保留源文件且不影响下载结果', () async {
    server.listen(
      (request) => request.response
        ..add(utf8.encode('bytes'))
        ..close(),
    );
    final result = await downloadMedia(
      url: 'http://${server.address.address}:${server.port}/p.png',
      fileName: 'p.png',
      resolveDirectory: () async => tempDir,
      saveToGalleryHook: (path, {required bool isVideo}) async {
        throw StateError('boom');
      },
    );
    expect(result.savedToGallery, isFalse);
    expect(await File(result.location).exists(), isTrue);
  });

  test('DownloadResult 默认值：savedToGallery 为 false', () {
    const result = DownloadResult(location: 'x');
    expect(result.savedToGallery, isFalse);
    expect(const DownloadResult(location: 'x', savedToGallery: true).savedToGallery, isTrue);
  });
}
