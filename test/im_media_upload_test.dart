import 'dart:convert';
import 'dart:typed_data';

import 'package:doudou/models/im_models.dart';
import 'package:doudou/services/douyin_im_api.dart';
import 'package:doudou/services/douyin_im_media.dart';
import 'package:doudou/services/douyin_signature.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _UploadApi extends DouyinWebApi {
  _UploadApi({this.uid = '10001'})
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  final String uid;
  Map<String, dynamic> config = _defaultConfig();

  @override
  Future<Map<String, dynamic>> fetchImUploadConfig() async => config;

  @override
  Future<String> resolveSelfUid() async => uid;
}

Map<String, dynamic> _defaultConfig() => {
  'status_code': 0,
  'public_image_config': {
    'access_key_id': 'AK-PUBLIC',
    'secret_access_key': 'SK-PUBLIC',
    'session_token': 'TOKEN-PUBLIC',
    'space_name': 'space-public',
    'expire_at': 1893456000,
  },
  'inner_image_config': {
    'access_key_id': 'AK-INNER',
    'secret_access_key': 'SK-INNER',
    'session_token': 'TOKEN-INNER',
    'space_name': 'space-inner',
    'expire_at': 1893456000,
  },
  'public_file_config': {
    'access_key_id': 'AK-FILE',
    'secret_access_key': 'SK-FILE',
    'session_token': 'TOKEN-FILE',
    'space_name': 'space-file',
    'expire_at': 1893456000,
  },
};

Uint8List _pngBytes({int width = 640, int height = 480}) {
  final bytes = Uint8List(32);
  bytes.setRange(0, 8, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  bytes[12] = 0x49; // I
  bytes[13] = 0x48; // H
  bytes[14] = 0x44; // D
  bytes[15] = 0x52; // R
  ByteData.sublistView(bytes).setUint32(16, width);
  ByteData.sublistView(bytes).setUint32(20, height);
  return bytes;
}

Uint8List _gifBytes({int width = 120, int height = 90}) {
  final bytes = Uint8List(20);
  bytes.setRange(0, 6, utf8.encode('GIF89a'));
  bytes[6] = width & 0xFF;
  bytes[7] = width >> 8;
  bytes[8] = height & 0xFF;
  bytes[9] = height >> 8;
  return bytes;
}

List<int> _varint(int value) {
  final out = <int>[];
  var current = value;
  do {
    var byte = current & 0x7F;
    current >>= 7;
    if (current != 0) byte |= 0x80;
    out.add(byte);
  } while (current != 0);
  return out;
}

List<int> _fieldInt(int field, int value) => [
  ..._varint(field << 3),
  ..._varint(value),
];

List<int> _fieldBytes(int field, List<int> data) => [
  ..._varint((field << 3) | 2),
  ..._varint(data.length),
  ...data,
];

Map<int, List<Object>> _decode(List<int> data) {
  final fields = <int, List<Object>>{};
  var offset = 0;
  int readVarint() {
    var result = 0;
    var shift = 0;
    while (true) {
      final byte = data[offset++];
      result |= (byte & 0x7F) << shift;
      if (byte & 0x80 == 0) return result;
      shift += 7;
    }
  }

  while (offset < data.length) {
    final key = readVarint();
    final field = key >> 3;
    final wire = key & 7;
    if (field <= 0) break;
    if (wire == 0) {
      fields.putIfAbsent(field, () => []).add(readVarint());
    } else if (wire == 2) {
      final length = readVarint();
      fields
          .putIfAbsent(field, () => [])
          .add(data.sublist(offset, offset + length));
      offset += length;
    } else {
      break;
    }
  }
  return fields;
}

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// 模拟 VOD / TOS 服务，记录所有请求并返回可解析的上传结果。
MockClient _mediaServer(List<http.Request> captured) =>
    MockClient((request) => _mediaResponse(request, captured));

Future<http.Response> _mediaResponse(
  http.Request request,
  List<http.Request> captured,
) async {
  {
    captured.add(request);
    final host = request.url.host;
    if (host == 'vod.bytedanceapi.com') {
      final action = request.url.queryParameters['Action'];
      if (action == 'ApplyUploadInner') {
        final fileType = request.url.queryParameters['FileType'];
        final space = request.url.queryParameters['SpaceName'];
        final isVideo = fileType == 'video';
        return _json({
          'ResponseMetadata': {'RequestId': 'req-1'},
          'Result': {
            'InnerUploadAddress': {
              'UploadNodes': [
                {
                  'UploadHost': 'tos.example.com',
                  'StoreInfos': [
                    {
                      'StoreUri': isVideo
                          ? 'tos-vod/video-1'
                          : 'tos-vod/image-1',
                      'Auth': isVideo ? 'AUTH-VIDEO' : 'AUTH-IMAGE',
                      'UploadID': isVideo ? 'UP-VIDEO' : 'UP-IMAGE',
                    },
                  ],
                  'SessionKey': '$space-${isVideo ? 'video' : 'image'}',
                  'UploadHeader': {'x-tos-meta': '1'},
                },
              ],
            },
          },
        });
      }
      if (action == 'CommitUploadInner') {
        final body = jsonDecode(utf8.decode(request.bodyBytes)) as Map;
        final sessionKey = '${body['SessionKey']}';
        final functions = body['Functions'] as List? ?? const [];
        final encrypted = functions.isNotEmpty;
        if (sessionKey.endsWith('-video')) {
          return _json({
            'Result': {
              'Results': [
                {
                  'Encryption': {
                    'Uri': 'tos-video-uri',
                    'SourceMd5': 'video-md5',
                    'SecretKey': 'video-skey',
                    'Extra': {
                      'thumb_uri': '',
                      'thumb_md5': '',
                      'thumb_secret': '',
                    },
                  },
                  'VideoMeta': {'Width': 1280, 'Height': 720},
                },
              ],
            },
          });
        }
        if (sessionKey.startsWith('space-inner')) {
          // 视频封面：无 Functions，只取 Uri。
          return _json({
            'Result': {
              'Results': [
                {
                  'Encryption': {'Uri': 'cover-uri'},
                },
              ],
            },
          });
        }
        return _json({
          'Result': {
            'Results': [
              {
                'Encryption': {
                  'Uri': encrypted ? 'tos-image-uri' : 'raw-image-uri',
                  'SourceMd5': 'image-md5',
                  'SecretKey': 'image-skey',
                  'Extra': {
                    'img_width': '800',
                    'img_height': '600',
                    'img_size': '1234',
                  },
                },
              },
            ],
          },
        });
      }
      return _json({'Result': {}});
    }
    if (host == 'tos.example.com') {
      if (request.url.queryParameters['phase'] == 'init') {
        return _json({
          'code': 2000,
          'data': {'uploadid': 'UPLOAD-ID-1'},
        });
      }
      return _json({'code': 2000});
    }
    return http.Response('{}', 404);
  }
}

void main() {
  test('图片上传走配置、VOD 签名、TOS 直传并生成图片消息 content', () async {
    final captured = <http.Request>[];
    final client = _mediaServer(captured);
    final web = _UploadApi();
    final uploader = DouyinImMediaUploader(web, client: client);
    final bytes = _pngBytes(width: 640, height: 480);

    final content = await uploader.uploadImage(bytes, fileName: 'photo.png');

    expect(content['aweType'], 2702);
    expect(content['from_gallery'], 1);
    expect(content['cover_width'], 800);
    expect(content['cover_height'], 600);
    expect(content['check_pics'], isEmpty);
    expect(content['md5'], 'image-md5');
    expect(content['resource_url'], {
      'oid': 'tos-image-uri',
      'skey': 'image-skey',
      'data_size': 1234,
      'md5': 'image-md5',
    });

    expect(captured, hasLength(3));
    final apply = captured[0];
    expect(apply.method, 'GET');
    expect(apply.url.host, 'vod.bytedanceapi.com');
    expect(apply.url.queryParameters['Action'], 'ApplyUploadInner');
    expect(apply.url.queryParameters['Version'], '2020-11-19');
    expect(apply.url.queryParameters['SpaceName'], 'space-public');
    expect(apply.url.queryParameters['FileType'], 'image');
    expect(apply.url.queryParameters['IsInner'], '1');
    expect(apply.url.queryParameters['NeedFallback'], 'true');
    expect(apply.url.queryParameters['FileSize'], '${bytes.length}');
    expect(
      apply.headers['authorization'],
      startsWith('AWS4-HMAC-SHA256 Credential=AK-PUBLIC/'),
    );
    expect(apply.headers['x-amz-security-token'], 'TOKEN-PUBLIC');
    expect(
      apply.headers['authorization'],
      contains('SignedHeaders=x-amz-date;x-amz-security-token'),
    );

    final tos = captured[1];
    expect(tos.method, 'POST');
    expect(
      tos.url.toString(),
      'https://tos.example.com/upload/v1/tos-vod/image-1',
    );
    expect(tos.headers['authorization'], 'AUTH-IMAGE');
    expect(tos.headers['x-storage-u'], '10001');
    expect(tos.headers['content-crc32'], matches(RegExp(r'^[0-9a-f]{8}$')));
    expect(tos.headers['x-tos-meta'], '1');
    expect(tos.bodyBytes, bytes);

    final commit = captured[2];
    expect(commit.method, 'POST');
    expect(commit.url.queryParameters['Action'], 'CommitUploadInner');
    expect(
      commit.headers['authorization'],
      startsWith('AWS4-HMAC-SHA256 Credential=AK-PUBLIC/'),
    );
    expect(commit.headers['authorization'], contains('x-amz-content-sha256'));
    final body = jsonDecode(utf8.decode(commit.bodyBytes)) as Map;
    expect(body['SessionKey'], 'space-public-image');
    final functions = body['Functions'] as List;
    expect(functions.single['name'], 'Encryption');
    expect(functions.single['PolicyParams'], {
      'policy-set': 'check,thumb,medium,large',
    });
  });

  test('GIF 图片使用 2703 与 still 处理策略', () async {
    final captured = <http.Request>[];
    final uploader = DouyinImMediaUploader(
      _UploadApi(),
      client: _mediaServer(captured),
    );
    final content = await uploader.uploadImage(_gifBytes(), fileName: 'a.gif');
    expect(content['aweType'], 2703);
    final commit = captured.last;
    final body = jsonDecode(utf8.decode(commit.bodyBytes)) as Map;
    expect((body['Functions'] as List).single['PolicyParams'], {
      'policy-set': 'still',
      'still-width': '480',
      'still-height': '480',
    });
  });

  test('视频上传先传封面再传视频，并生成视频消息 content', () async {
    final captured = <http.Request>[];
    final uploader = DouyinImMediaUploader(
      _UploadApi(),
      client: _mediaServer(captured),
    );
    final video = Uint8List.fromList(List<int>.filled(64, 1));
    final cover = _pngBytes();
    final content = await uploader.uploadVideo(
      video,
      coverBytes: cover,
      fileName: 'clip.mp4',
    );

    expect(content['video'], {
      'tkey': 'tos-video-uri',
      'md5': 'video-md5',
      'skey': 'video-skey',
    });
    expect(content['poster']['oid'], 'cover-uri');
    expect(content['width'], 1280);
    expect(content['height'], 720);
    expect(content['check_pics'], ['cover-uri']);

    final applies = captured
        .where(
          (r) =>
              r.url.host == 'vod.bytedanceapi.com' &&
              r.url.queryParameters['Action'] == 'ApplyUploadInner',
        )
        .toList();
    expect(applies, hasLength(2));
    expect(applies[0].url.queryParameters['FileType'], 'image');
    expect(applies[0].url.queryParameters['SpaceName'], 'space-inner');
    expect(applies[1].url.queryParameters['FileType'], 'video');
    expect(applies[1].url.queryParameters['SpaceName'], 'space-public');
    // 封面沿用 public_image_config 的 STS 凭证、只替换空间名。
    expect(
      applies[0].headers['authorization'],
      startsWith('AWS4-HMAC-SHA256 Credential=AK-PUBLIC/'),
    );

    final commits = captured
        .where(
          (r) =>
              r.url.host == 'vod.bytedanceapi.com' &&
              r.url.queryParameters['Action'] == 'CommitUploadInner',
        )
        .toList();
    expect(commits, hasLength(2));
    final coverCommit = jsonDecode(utf8.decode(commits[0].bodyBytes)) as Map;
    expect(coverCommit['Functions'], isEmpty);
    expect(coverCommit['SessionKey'], 'space-inner-image');
    final videoCommit = jsonDecode(utf8.decode(commits[1].bodyBytes)) as Map;
    expect(videoCommit['SessionKey'], 'space-public-video');
    final functions = videoCommit['Functions'] as List;
    expect(functions.single['input']['Config'], {
      'copies': 'cipher_v2',
      'aes_chunk_size': '524288',
    });
    expect(functions.single['PolicyParams'], {'policy-set': 'medium'});
  });

  test('私信发送图片以消息类型 27 提交上传后的 content', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      if (request.url.host == 'imapi.douyin.com') {
        captured.add(request);
        return http.Response.bytes([
          ..._fieldInt(3, 0),
          ..._fieldBytes(6, _fieldBytes(100, _fieldInt(1, 888))),
        ], 200);
      }
      return _mediaResponse(request, captured);
    });
    final web = _UploadApi()
      ..setUserCookie('ttwid=user-ttwid; sessionid=user-session');
    final im = DouyinImApi(web, client: client);
    final conversation = ImConversation(
      id: '0:1:111:222',
      shortId: BigInt.from(99),
      type: 1,
      ticket: 'ticket-1',
    );

    final serverId = await im.sendImage(
      conversation,
      _pngBytes(),
      fileName: 'photo.png',
    );

    expect(serverId, BigInt.from(888));
    final send = captured.last;
    expect(send.url.path, '/v1/message/send');
    final top = _decode(send.bodyBytes);
    final wrapper = _decode(top[8]!.first as List<int>);
    final message = _decode(wrapper[100]!.first as List<int>);
    expect(message[1]!.single, utf8.encode('0:1:111:222'));
    expect(message[6]!.single, 27);
    final content =
        jsonDecode(utf8.decode(message[4]!.single as List<int>)) as Map;
    expect(content['aweType'], 2702);
    expect(content['resource_url']['oid'], 'tos-image-uri');
  });

  test('没有账号 UID 时上传失败并给出可操作提示', () async {
    final captured = <http.Request>[];
    final uploader = DouyinImMediaUploader(
      _UploadApi(uid: ''),
      client: _mediaServer(captured),
    );
    await expectLater(
      uploader.uploadImage(_pngBytes()),
      throwsA(
        isA<DouyinImException>()
            .having((e) => e.code, 'code', 'UPLOAD_UID')
            .having((e) => e.message, 'message', contains('当前账号信息')),
      ),
    );
    expect(captured, isEmpty);
  });

  test('上传配置请求 im/upload/config/v2 并带聊天页 referer 与版本参数', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {'set-cookie': 'ttwid=test-ttwid; Path=/'},
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/im/upload/config/v2') {
        return _json({
          'status_code': 0,
          'public_image_config': {'a': 1},
        });
      }
      return http.Response('{}', 404);
    });
    final api = DouyinWebApi(
      client: client,
      signer: DouyinSigner(random: () => 0.5, clock: () => 1793923200000),
    );
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    final config = await api.fetchImUploadConfig();
    expect(config['public_image_config'], {'a': 1});
    final request = captured.firstWhere(
      (item) => item.url.path == '/aweme/v1/web/im/upload/config/v2',
    );
    expect(request.url.queryParameters['version_code'], '170400');
    expect(request.url.queryParameters['update_version_code'], '170400');
    expect(request.headers['referer'], 'https://www.douyin.com/chat?isPopup=1');
  });

  test('大文件走分片上传：沿用 UploadID 直接 transfer → finish', () async {
    final captured = <http.Request>[];
    final uploader = DouyinImMediaUploader(
      _UploadApi(),
      client: _mediaServer(captured),
    );
    final big = Uint8List(3 * 1024 * 1024 + 100);
    await uploader.uploadImage(big, fileName: 'big.png');
    final tos = captured.where((r) => r.url.host == 'tos.example.com').toList();
    // ApplyUploadInner 已返回 UploadID，因此直接 transfer → finish。
    expect(tos, hasLength(2));
    expect(tos[0].url.queryParameters['phase'], 'transfer');
    expect(tos[0].url.queryParameters['uploadid'], 'UP-IMAGE');
    expect(tos[0].url.queryParameters['part_number'], '1');
    expect(tos[0].url.queryParameters['part_offset'], '0');
    expect(tos[0].bodyBytes.length, big.length);
    final crc = tos[0].headers['content-crc32']!;
    expect(crc, matches(RegExp(r'^[0-9a-f]{8}$')));

    expect(tos[1].url.queryParameters['phase'], 'finish');
    expect(tos[1].url.queryParameters['uploadid'], 'UP-IMAGE');
    expect(utf8.decode(tos[1].bodyBytes), '1:$crc');
  });
}
