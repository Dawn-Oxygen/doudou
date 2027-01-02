import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'douyin_im_api.dart';
import 'douyin_web_api.dart';

/// 私信富媒体（图片 / 视频）上传。
///
/// 协议对齐抖音 PC IM 网页端：
/// 1. `/aweme/v1/web/im/upload/config/v2` 取 ImageX/VOD STS 凭证；
/// 2. VOD `ApplyUploadInner` 申请 TOS 上传节点（AWS4-HMAC-SHA256 签名）；
/// 3. 把字节直传 TOS（≤3MB 单次，大文件分片 init/transfer/finish）；
/// 4. VOD `CommitUploadInner` 提交并拿加密后的 oid / skey / md5；
/// 5. 生成图片（aweType 2702/2703）或视频消息 content，交给 IM 发送命令。
class DouyinImMediaUploader {
  DouyinImMediaUploader(
    this._web, {
    http.Client? client,
    DateTime Function()? clock,
  }) : _client = client ?? http.Client(),
       _clock = clock ?? DateTime.now;

  final DouyinWebApi _web;
  final http.Client _client;
  final DateTime Function() _clock;

  static const _vodHost = 'vod.bytedanceapi.com';
  static const _vodVersion = '2020-11-19';
  static const _vodService = 'vod';
  static const _region = 'cn-north-1';
  static const _directUploadMax = 3 * 1024 * 1024;
  static const _minPartSize = 5 * 1024 * 1024;

  /// 上传一张图片，返回可直接发送的图片消息 content。
  Future<Map<String, dynamic>> uploadImage(
    Uint8List bytes, {
    String fileName = 'image.jpg',
  }) async {
    if (bytes.isEmpty) {
      throw const DouyinImException('UPLOAD_EMPTY', '图片内容为空');
    }
    final config = await _loadConfig();
    final userId = await _resolveUserId();
    final sts = _stsFrom(config['public_image_config'], 'public_image_config');
    final gif = _isGif(bytes, fileName);
    final policy = gif
        ? <String, dynamic>{
            'policy-set': 'still',
            'still-width': '480',
            'still-height': '480',
          }
        : <String, dynamic>{'policy-set': 'check,thumb,medium,large'};
    final actions = [
      {
        'name': 'Encryption',
        'input': {
          'Config': {'copies': 'cipher_v2'},
        },
        'PolicyParams': policy,
      },
    ];
    final node = await _applyUpload(sts, 'image', bytes.length, userId);
    await _uploadSource(node, bytes, userId);
    final item = await _commitUpload(sts, node, actions);
    return _buildImageContent(item, bytes, gif);
  }

  /// 上传视频与封面图，返回可直接发送的视频消息 content。
  ///
  /// PC IM 的视频消息需要封面：封面走 inner_image_config 的空间名 +
  /// public_image_config 的 STS 凭证（与网页端一致）。
  Future<Map<String, dynamic>> uploadVideo(
    Uint8List videoBytes, {
    required Uint8List coverBytes,
    String fileName = 'video.mp4',
    String coverName = 'cover.jpg',
  }) async {
    if (videoBytes.isEmpty || coverBytes.isEmpty) {
      throw const DouyinImException('UPLOAD_EMPTY', '视频或封面内容为空');
    }
    final config = await _loadConfig();
    final userId = await _resolveUserId();
    final publicSts = _stsFrom(
      config['public_image_config'],
      'public_image_config',
    );
    final innerCfg = _stsFrom(
      config['inner_image_config'],
      'inner_image_config',
    );
    final innerSts = _ResolvedSts(
      accessKeyId: publicSts.accessKeyId,
      secretAccessKey: publicSts.secretAccessKey,
      sessionToken: publicSts.sessionToken,
      spaceName: innerCfg.spaceName,
    );

    final coverNode = await _applyUpload(
      innerSts,
      'image',
      coverBytes.length,
      userId,
    );
    await _uploadSource(coverNode, coverBytes, userId);
    final coverItem = await _commitUpload(innerSts, coverNode, null);
    final coverUri = _plainUri(coverItem);

    final videoActions = [
      {
        'name': 'Encryption',
        'input': {
          'Config': {'copies': 'cipher_v2', 'aes_chunk_size': '524288'},
        },
        'PolicyParams': {'policy-set': 'medium'},
      },
    ];
    final videoNode = await _applyUpload(
      publicSts,
      'video',
      videoBytes.length,
      userId,
    );
    await _uploadSource(videoNode, videoBytes, userId);
    final item = await _commitUpload(publicSts, videoNode, videoActions);
    final enc = _map(item['Encryption']);
    final extra = _map(enc['Extra']);
    final meta = _map(item['VideoMeta'] ?? item['SourceInfo']);
    final tkey = _text(enc['Uri']);
    final videoMd5 = _text(enc['SourceMd5']);
    final skey = _text(enc['SecretKey']);
    if (tkey.isEmpty || videoMd5.isEmpty || skey.isEmpty) {
      throw const DouyinImException('UPLOAD_EMPTY', '视频上传完成但未拿到视频地址，请稍后重试');
    }
    final posterOid = _firstText([extra['thumb_uri'], coverUri]);
    return {
      'video': {'tkey': tkey, 'md5': videoMd5, 'skey': skey},
      'poster': {
        'oid': posterOid,
        'md5': _text(extra['thumb_md5']),
        'skey': _text(extra['thumb_secret']),
      },
      'height': _intOf(meta['Height']),
      'width': _intOf(meta['Width']),
      'check_pics': coverUri.isEmpty ? <Object>[] : [coverUri],
    };
  }

  Future<Map<String, dynamic>> _loadConfig() async {
    Map<String, dynamic> data;
    try {
      data = await _web.fetchImUploadConfig();
    } on DouyinApiException catch (error) {
      throw DouyinImException(error.code, error.message);
    }
    for (final name in const ['public_image_config', 'inner_image_config']) {
      final node = _map(data[name]);
      if (node.isEmpty) {
        throw DouyinImException('UPLOAD_CONFIG', '获取上传配置失败（缺少 $name），请稍后重试');
      }
    }
    return data;
  }

  Future<String> _resolveUserId() async {
    final uid = (await _web.resolveSelfUid()).trim();
    if (uid.isEmpty) {
      throw const DouyinImException('UPLOAD_UID', '没有获取到当前账号信息，请稍后重试');
    }
    return uid;
  }

  _ResolvedSts _stsFrom(Object? raw, String name) {
    final node = _map(raw);
    String pick(List<String> keys) {
      for (final key in keys) {
        final value = node[key];
        if (value == null) continue;
        final text = '$value';
        if (text.isNotEmpty && text != '0') return text;
      }
      return '';
    }

    final sts = _ResolvedSts(
      accessKeyId: pick(['access_key_id', 'AccessKeyID', 'AccessKeyId']),
      secretAccessKey: pick(['secret_access_key', 'SecretAccessKey']),
      sessionToken: pick(['session_token', 'SessionToken']),
      spaceName: pick(['space_name', 'SpaceName']),
    );
    if (sts.accessKeyId.isEmpty ||
        sts.secretAccessKey.isEmpty ||
        sts.sessionToken.isEmpty ||
        sts.spaceName.isEmpty) {
      throw DouyinImException('UPLOAD_CONFIG', '上传凭证不完整（$name），请稍后重试');
    }
    return sts;
  }

  Future<_UploadNode> _applyUpload(
    _ResolvedSts sts,
    String fileType,
    int size,
    String userId,
  ) async {
    final query = <MapEntry<String, String>>[
      const MapEntry('Action', 'ApplyUploadInner'),
      const MapEntry('Version', _vodVersion),
      MapEntry('SpaceName', sts.spaceName),
      MapEntry('FileType', fileType),
      const MapEntry('IsInner', '1'),
      const MapEntry('NeedFallback', 'true'),
      MapEntry('FileSize', '$size'),
    ];
    final data = await _vodRequest('GET', query, sts: sts);
    final result = _map(data['Result']);
    final inner = _map(result['InnerUploadAddress']);
    final nodes = inner['UploadNodes'];
    final nodeMap = nodes is List && nodes.isNotEmpty
        ? _map(nodes.first)
        : <String, dynamic>{};
    final stores = nodeMap['StoreInfos'];
    final store = stores is List && stores.isNotEmpty
        ? _map(stores.first)
        : <String, dynamic>{};
    final uploadHost = _text(nodeMap['UploadHost']);
    final storeUri = _text(store['StoreUri']);
    final auth = _text(store['Auth']);
    if (uploadHost.isEmpty || storeUri.isEmpty || auth.isEmpty) {
      throw DouyinImException('UPLOAD_APPLY', '申请上传地址失败（$fileType），请稍后重试');
    }
    final headers = <String, String>{};
    final rawHeaders = _map(nodeMap['UploadHeader']);
    for (final entry in rawHeaders.entries) {
      headers[entry.key] = _text(entry.value);
    }
    return _UploadNode(
      uploadHost: uploadHost,
      storeUri: storeUri,
      auth: auth,
      uploadId: _text(store['UploadID']),
      sessionKey: _text(nodeMap['SessionKey']),
      uploadHeader: headers,
    );
  }

  Future<void> _uploadSource(
    _UploadNode node,
    Uint8List bytes,
    String userId,
  ) async {
    final base = _tosBase(node);
    if (bytes.length <= _directUploadMax) {
      await _tosPost(base, _tosHeaders(node, userId, _crc32Hex(bytes)), bytes);
      return;
    }
    var uploadId = node.uploadId;
    if (uploadId.isEmpty) {
      final init = await _tosPost(
        '$base?uploadmode=part&phase=init',
        _tosHeaders(node, userId, ''),
        Uint8List(0),
      );
      uploadId = _text(_map(init['data'])['uploadid']);
      if (uploadId.isEmpty) {
        throw const DouyinImException('UPLOAD_INIT', '大文件上传初始化失败，请稍后重试');
      }
    }
    final partSize = bytes.length >= 500 * 1024 * 1024
        ? 10 * 1024 * 1024
        : bytes.length >= 100 * 1024 * 1024
        ? 5 * 1024 * 1024
        : _minPartSize;
    final crcList = <String>[];
    final encId = Uri.encodeComponent(uploadId);
    var offset = 0;
    var partNo = 1;
    while (offset < bytes.length) {
      var end = offset + partSize;
      if (end > bytes.length) end = bytes.length;
      final chunk = Uint8List.sublistView(bytes, offset, end);
      final crc = _crc32Hex(chunk);
      await _tosPost(
        '$base?uploadid=$encId&part_number=$partNo&phase=transfer&part_offset=$offset',
        _tosHeaders(node, userId, crc),
        chunk,
      );
      crcList.add(crc);
      offset = end;
      partNo++;
    }
    final merge = [
      for (var i = 0; i < crcList.length; i++) '${i + 1}:${crcList[i]}',
    ].join(',');
    await _tosPost(
      '$base?uploadmode=part&phase=finish&uploadid=$encId',
      _tosHeaders(node, userId, ''),
      Uint8List.fromList(utf8.encode(merge)),
    );
  }

  /// Web 预览经本机预览服务代理上传（避开 VOD / TOS 的 CORS 限制）。
  String _tosBase(_UploadNode node) {
    final path = '/upload/v1/${node.storeUri}';
    if (_web.usesSameOriginProxy) {
      return '${_web.baseUrl}/tos/${node.uploadHost}$path';
    }
    return 'https://${node.uploadHost}$path';
  }

  Map<String, String> _tosHeaders(_UploadNode node, String userId, String crc) {
    return {
      'authorization': node.auth,
      'referer': 'https://www.douyin.com/',
      'user-agent': _web.userAgent,
      'x-storage-u': Uri.encodeComponent(userId),
      'content-type': 'application/octet-stream',
      'accept': '*/*',
      'accept-language': 'zh-CN',
      'origin': 'https://www.douyin.com',
      'sec-fetch-dest': 'empty',
      'sec-fetch-mode': 'cors',
      'sec-fetch-site': 'cross-site',
      if (crc.isNotEmpty) 'content-crc32': crc,
      ...node.uploadHeader,
    };
  }

  Future<Map<String, dynamic>> _tosPost(
    String url,
    Map<String, String> headers,
    Uint8List body,
  ) async {
    http.Response response;
    try {
      response = await _client
          .post(Uri.parse(url), headers: headers, body: body)
          .timeout(const Duration(seconds: 120));
    } catch (_) {
      throw const DouyinImException('UPLOAD_NETWORK', '上传失败：请检查网络后重试');
    }
    if (response.statusCode != 200) {
      throw DouyinImException(
        'UPLOAD_HTTP',
        '上传失败（HTTP ${response.statusCode}），请稍后重试',
      );
    }
    final payload = _decodeJson(response.bodyBytes);
    if (payload == null) {
      throw const DouyinImException('UPLOAD_PROTOCOL', '上传服务返回了无法识别的内容');
    }
    final code = payload['code'];
    if (code != null && '$code' != '2000') {
      throw DouyinImException('UPLOAD_TOS', '上传失败（$code），请稍后重试');
    }
    return payload;
  }

  Future<Map<String, dynamic>> _commitUpload(
    _ResolvedSts sts,
    _UploadNode node,
    List<Object>? actions,
  ) async {
    final query = <MapEntry<String, String>>[
      const MapEntry('Action', 'CommitUploadInner'),
      const MapEntry('Version', _vodVersion),
      MapEntry('SpaceName', sts.spaceName),
    ];
    final body = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'SessionKey': node.sessionKey,
          'Functions': actions ?? <Object>[],
        }),
      ),
    );
    final data = await _vodRequest(
      'POST',
      query,
      sts: sts,
      body: body,
      contentType: 'text/plain;charset=UTF-8',
    );
    final result = _map(data['Result']);
    final list = result['Results'];
    if (list is List && list.isNotEmpty) return _map(list.first);
    if (result.isNotEmpty) return result;
    throw const DouyinImException('UPLOAD_COMMIT', '提交上传结果失败，请稍后重试');
  }

  Future<Map<String, dynamic>> _vodRequest(
    String method,
    List<MapEntry<String, String>> query, {
    required _ResolvedSts sts,
    Uint8List? body,
    String? contentType,
  }) async {
    final payload = body ?? Uint8List(0);
    final signed = _signVod(sts, method, query, payload);
    final queryText = _encodeQuery(query);
    final uri = Uri.parse(
      _web.usesSameOriginProxy
          ? '${_web.baseUrl}/vod/?$queryText'
          : 'https://$_vodHost/?$queryText',
    );
    final headers = <String, String>{
      'accept': '*/*',
      'accept-language': 'zh-CN',
      'origin': 'https://www.douyin.com',
      'referer': 'https://www.douyin.com/',
      'user-agent': _web.userAgent,
      'sec-fetch-dest': 'empty',
      'sec-fetch-mode': 'cors',
      'sec-fetch-site': 'cross-site',
      ...signed,
      'content-type': ?contentType,
    };
    http.Response response;
    try {
      response = method == 'GET'
          ? await _client
                .get(uri, headers: headers)
                .timeout(const Duration(seconds: 60))
          : await _client
                .post(uri, headers: headers, body: payload)
                .timeout(const Duration(seconds: 60));
    } catch (_) {
      throw const DouyinImException('UPLOAD_NETWORK', '上传失败：请检查网络后重试');
    }
    if (response.statusCode != 200) {
      throw DouyinImException(
        'UPLOAD_HTTP',
        '上传服务请求失败（HTTP ${response.statusCode}），请稍后重试',
      );
    }
    final data = _decodeJson(response.bodyBytes);
    if (data == null) {
      throw const DouyinImException('UPLOAD_PROTOCOL', '上传服务返回了无法识别的内容');
    }
    return data;
  }

  Map<String, dynamic> _buildImageContent(
    Map<String, dynamic> item,
    Uint8List bytes,
    bool gif,
  ) {
    final enc = _map(item['Encryption']);
    final extra = _map(enc['Extra']);
    final uri = _firstText([enc['Uri'], item['Uri'], item['uri']]);
    final md5 = _firstText([enc['SourceMd5'], item['SourceMd5'], item['md5']]);
    final secret = _firstText([
      enc['SecretKey'],
      item['SecretKey'],
      item['skey'],
    ]);
    if (uri.isEmpty || md5.isEmpty || secret.isEmpty) {
      throw const DouyinImException('UPLOAD_EMPTY', '图片上传完成但未拿到图片地址，请稍后重试');
    }
    final measured = _imageSize(bytes);
    final extraWidth = _intOf(extra['img_width']);
    final extraHeight = _intOf(extra['img_height']);
    final width = extraWidth > 0 ? extraWidth : measured.width;
    final height = extraHeight > 0 ? extraHeight : measured.height;
    final dataSize = _intOf(extra['img_size']);
    return {
      'resource_url': {
        'oid': uri,
        'skey': secret,
        'data_size': dataSize > 0 ? dataSize : bytes.length,
        'md5': md5,
      },
      'cover_height': height,
      'cover_width': width,
      'check_pics': <Object>[],
      'md5': md5,
      'from_gallery': 1,
      'aweType': gif ? 2703 : 2702,
    };
  }

  String _plainUri(Map<String, dynamic> item) {
    final enc = _map(item['Encryption']);
    return _firstText([enc['Uri'], item['Uri'], item['uri']]);
  }

  Map<String, String> _signVod(
    _ResolvedSts sts,
    String method,
    List<MapEntry<String, String>> query,
    Uint8List body,
  ) {
    final now = _clock().toUtc();
    String two(int value) => value.toString().padLeft(2, '0');
    final dateStamp =
        '${now.year.toString().padLeft(4, '0')}${two(now.month)}${two(now.day)}';
    final amzDate =
        '${dateStamp}T${two(now.hour)}${two(now.minute)}${two(now.second)}Z';
    final payloadHash = _sha256Hex(body);
    final signedMap = <String, String>{
      'x-amz-date': amzDate,
      'x-amz-security-token': sts.sessionToken,
      if (method == 'POST') 'x-amz-content-sha256': payloadHash,
    };
    final names = signedMap.keys.toList()..sort();
    final canonicalHeaders = names
        .map((name) => '$name:${signedMap[name]}\n')
        .join();
    final signedHeaders = names.join(';');
    final canonicalRequest = <String>[
      method,
      '/',
      _canonicalQuery(query),
      canonicalHeaders,
      signedHeaders,
      payloadHash,
    ].join('\n');
    final scope = '$dateStamp/$_region/$_vodService/aws4_request';
    final stringToSign = <String>[
      'AWS4-HMAC-SHA256',
      amzDate,
      scope,
      _sha256Hex(utf8.encode(canonicalRequest)),
    ].join('\n');
    final kDate = _hmac(utf8.encode('AWS4${sts.secretAccessKey}'), dateStamp);
    final kRegion = _hmac(kDate, _region);
    final kService = _hmac(kRegion, _vodService);
    final kSigning = _hmac(kService, 'aws4_request');
    final signature = _hex(_hmac(kSigning, stringToSign));
    return {
      'authorization':
          'AWS4-HMAC-SHA256 Credential=${sts.accessKeyId}/$scope, '
          'SignedHeaders=$signedHeaders, Signature=$signature',
      'x-amz-date': amzDate,
      'x-amz-security-token': sts.sessionToken,
      if (method == 'POST') 'x-amz-content-sha256': payloadHash,
    };
  }

  String _canonicalQuery(List<MapEntry<String, String>> query) {
    final encoded = [
      for (final entry in query)
        (key: _awsEncode(entry.key), value: _awsEncode(entry.value)),
    ];
    encoded.sort((a, b) {
      final key = a.key.compareTo(b.key);
      return key != 0 ? key : a.value.compareTo(b.value);
    });
    return encoded.map((item) => '${item.key}=${item.value}').join('&');
  }

  String _encodeQuery(List<MapEntry<String, String>> query) {
    return query
        .map(
          (entry) =>
              '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}',
        )
        .join('&');
  }

  String _awsEncode(String value) {
    const hex = '0123456789ABCDEF';
    final out = StringBuffer();
    for (final byte in utf8.encode(value)) {
      final allowed =
          (byte >= 0x41 && byte <= 0x5A) ||
          (byte >= 0x61 && byte <= 0x7A) ||
          (byte >= 0x30 && byte <= 0x39) ||
          byte == 0x2D ||
          byte == 0x5F ||
          byte == 0x2E ||
          byte == 0x7E;
      if (allowed) {
        out.writeCharCode(byte);
      } else {
        out.write('%');
        out.write(hex[byte >> 4]);
        out.write(hex[byte & 0x0F]);
      }
    }
    return out.toString();
  }

  String _sha256Hex(List<int> data) => sha256.convert(data).toString();

  List<int> _hmac(List<int> key, String message) =>
      Hmac(sha256, key).convert(utf8.encode(message)).bytes;

  String _hex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  String _crc32Hex(List<int> data) {
    var crc = 0xFFFFFFFF;
    for (final byte in data) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
      }
    }
    final value = (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
    return value.toRadixString(16).padLeft(8, '0');
  }

  bool _isGif(Uint8List bytes, String fileName) {
    final name = fileName.toLowerCase();
    if (name.endsWith('.gif')) return true;
    return bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46;
  }

  ({int width, int height}) _imageSize(Uint8List b) {
    // GIF
    if (b.length >= 10 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
      return (width: b[6] | (b[7] << 8), height: b[8] | (b[9] << 8));
    }
    // PNG
    if (b.length >= 24 &&
        b[0] == 0x89 &&
        b[1] == 0x50 &&
        b[2] == 0x4E &&
        b[3] == 0x47) {
      int be32(int offset) =>
          (b[offset] << 24) |
          (b[offset + 1] << 16) |
          (b[offset + 2] << 8) |
          b[offset + 3];
      return (width: be32(16), height: be32(20));
    }
    // JPEG：扫描 SOF 段
    if (b.length > 4 && b[0] == 0xFF && b[1] == 0xD8) {
      var i = 2;
      while (i + 9 < b.length) {
        if (b[i] != 0xFF) {
          i++;
          continue;
        }
        final marker = b[i + 1];
        if (marker == 0xD8 ||
            marker == 0x01 ||
            (marker >= 0xD0 && marker <= 0xD7)) {
          i += 2;
          continue;
        }
        if (marker == 0xDA || marker == 0xD9) break;
        if (i + 3 >= b.length) break;
        final len = (b[i + 2] << 8) | b[i + 3];
        if (len < 2) break;
        final isSof =
            (marker >= 0xC0 && marker <= 0xC3) ||
            (marker >= 0xC5 && marker <= 0xC7) ||
            (marker >= 0xC9 && marker <= 0xCB) ||
            (marker >= 0xCD && marker <= 0xCF);
        if (isSof && i + 9 <= b.length) {
          final height = (b[i + 5] << 8) | b[i + 6];
          final width = (b[i + 7] << 8) | b[i + 8];
          return (width: width, height: height);
        }
        i += 2 + len;
      }
    }
    // WebP（VP8X 扩展头）
    if (b.length >= 30 &&
        b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50 &&
        b[12] == 0x56 &&
        b[13] == 0x50 &&
        b[14] == 0x38 &&
        b[15] == 0x58) {
      final width = 1 + (b[24] | (b[25] << 8) | (b[26] << 16));
      final height = 1 + (b[27] | (b[28] << 8) | (b[29] << 16));
      return (width: width, height: height);
    }
    return (width: 0, height: 0);
  }

  Map<String, dynamic>? _decodeJson(List<int> bytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map) {
        return decoded.map((key, value) => MapEntry('$key', value));
      }
    } catch (_) {
      // 返回非 JSON 时按协议错误处理。
    }
    return null;
  }

  Map<String, dynamic> _map(Object? value) {
    if (value is Map) {
      return value.map((key, item) => MapEntry('$key', item));
    }
    return <String, dynamic>{};
  }

  String _text(Object? value) => value == null ? '' : '$value';

  String _firstText(List<Object?> values) {
    for (final value in values) {
      final text = _text(value);
      if (text.isNotEmpty && text != 'null') return text;
    }
    return '';
  }

  int _intOf(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? 0;
  }
}

class _ResolvedSts {
  const _ResolvedSts({
    required this.accessKeyId,
    required this.secretAccessKey,
    required this.sessionToken,
    required this.spaceName,
  });

  final String accessKeyId;
  final String secretAccessKey;
  final String sessionToken;
  final String spaceName;
}

class _UploadNode {
  const _UploadNode({
    required this.uploadHost,
    required this.storeUri,
    required this.auth,
    required this.uploadId,
    required this.sessionKey,
    required this.uploadHeader,
  });

  final String uploadHost;
  final String storeUri;
  final String auth;
  final String uploadId;
  final String sessionKey;
  final Map<String, String> uploadHeader;
}
