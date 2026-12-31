import 'dart:convert';
import 'dart:io';

import 'package:doudou/services/downloader_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late Directory tempDir;
  late List<HttpHeaders> seen;

  setUp(() async {
    seen = [];
    tempDir = await Directory.systemTemp.createTemp('doudou_dl_test');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  });

  tearDown(() async {
    await server.close(force: true);
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('断点续传：已有 .part 时带 Range 只拉剩余字节并合并', () async {
    final payload = List<int>.generate(2000, (i) => i % 251);
    final half = payload.length ~/ 2;
    server.listen((request) async {
      seen.add(request.headers);
      final range = request.headers.value(HttpHeaders.rangeHeader);
      final response = request.response;
      if (range != null && range.startsWith('bytes=')) {
        final start = int.parse(range.substring(6).split('-').first);
        response.statusCode = HttpStatus.partialContent;
        final rest = payload.sublist(start);
        response.contentLength = rest.length;
        response.add(rest);
      } else {
        response.contentLength = payload.length;
        response.add(payload);
      }
      await response.close();
    });

    // 预置半截 .part 文件模拟上次中断。
    final partFile = File(
      '${tempDir.path}${Platform.pathSeparator}clip.mp4.part',
    );
    await partFile.writeAsBytes(payload.sublist(0, half));

    final progress = <double>[];
    final result = await downloadMedia(
      url: 'http://${server.address.address}:${server.port}/clip.mp4',
      fileName: 'clip.mp4',
      resolveDirectory: () async => tempDir,
      onProgress: progress.add,
    );

    expect(result.location, endsWith('clip.mp4'));
    expect(await File(result.location).readAsBytes(), payload);
    expect(await partFile.exists(), isFalse);
    expect(
      seen.single.value(HttpHeaders.rangeHeader),
      'bytes=$half-',
      reason: '续传请求应只请求 .part 之后的内容',
    );
    expect(progress, isNotEmpty);
    expect(progress.last, 1);
  });

  test('服务端忽略 Range 返回 200 时从头覆盖写入', () async {
    final payload = utf8.encode('full-content-again');
    server.listen((request) async {
      seen.add(request.headers);
      request.response.statusCode = HttpStatus.ok;
      request.response.contentLength = payload.length;
      request.response.add(payload);
      await request.response.close();
    });
    final partFile = File(
      '${tempDir.path}${Platform.pathSeparator}clip.mp4.part',
    );
    await partFile.writeAsBytes([1, 2, 3, 4]);

    final result = await downloadMedia(
      url: 'http://${server.address.address}:${server.port}/clip.mp4',
      fileName: 'clip.mp4',
      resolveDirectory: () async => tempDir,
    );

    expect(await File(result.location).readAsBytes(), payload);
    expect(seen.single.value(HttpHeaders.rangeHeader), 'bytes=4-');
    expect(await partFile.exists(), isFalse);
  });
}
