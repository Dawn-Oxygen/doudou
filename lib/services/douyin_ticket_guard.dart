import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// 抖音 Web 端 `bd-ticket-guard` 票据签名。
///
/// 口径对齐 douyin-tv 的 `TicketGuard`：登录前生成 P-256 密钥并写入
/// `bd_ticket_guard_client_data` Cookie；登录过程中从响应头/ Cookie 捕获
/// `bd-ticket-guard-server-data`（含 ticket 与 ts_sign）；登录完成后把票据
/// 与 `sessionid` 指纹绑定。后续每个请求用私钥对
/// `ticket=...&path=...&timestamp=...` 做 ECDSA-SHA256 签名，结果以
/// `bd-ticket-guard-client-data` 头携带。没有票据时退回只发公钥头。
class DouyinTicketGuard {
  DouyinTicketGuard();

  static const clientCookieName = 'bd_ticket_guard_client_data';
  static const serverCookieName = 'bd_ticket_guard_server_data';
  static const _serverDataHeader = 'bd-ticket-guard-server-data';
  static const _webDomainCookieName = 'bd_ticket_guard_client_web_domain';

  static final ECCurve_prime256v1 _curve = ECCurve_prime256v1();

  BigInt? _privateD;
  String _publicPoint = '';
  Map<String, dynamic>? _pending;
  Map<String, dynamic>? _ticket;

  bool get hasTicket => _ticket != null;
  bool get hasPending => _pending != null;

  /// 已绑定票据是否属于 [cookieHeader] 里的当前登录会话。
  bool matchesSession(String cookieHeader) {
    final ticket = _ticket;
    if (ticket == null) return false;
    final session = sessionFingerprint(cookieHeader);
    return session.isNotEmpty && session == '${ticket['session'] ?? ''}';
  }

  /// 清空已绑定票据但保留密钥，用于切换账号时丢弃旧会话票据。
  void clearTicket() {
    _ticket = null;
    _pending = null;
  }

  /// 当前客户端公钥（未压缩点，Base64，65 字节 `0x04 || X || Y`）。
  String get publicPoint {
    _ensureKey();
    return _publicPoint;
  }

  /// 登录前准备客户端密钥，并重置上一次登录残留的票据。
  ///
  /// 返回需要写入 Cookie 的键值，调用方负责合并进请求 Cookie。
  Map<String, String> prepareLogin() {
    _pending = null;
    _ticket = null;
    _ensureKey();
    return clientCookies;
  }

  /// 需要随 Cookie 发送的客户端公钥数据。
  Map<String, String> get clientCookies {
    final point = publicPoint;
    if (point.isEmpty) return const {};
    final data = <String, Object>{
      'bd-ticket-guard-version': 2,
      'bd-ticket-guard-iteration-version': 1,
      'bd-ticket-guard-ree-public-key': point,
      'bd-ticket-guard-web-version': 2,
    };
    return {
      clientCookieName: Uri.encodeComponent(
        base64Encode(utf8.encode(jsonEncode(data))),
      ),
      _webDomainCookieName: '2',
    };
  }

  /// 从响应中捕获服务端票据。
  ///
  /// [allowCookie] 为 true 时会读取 Cookie 里的 `bd_ticket_guard_server_data`
  /// 作为兜底（扫码登录流程使用）；手动粘贴 Cookie 登录时只认本次响应头，
  /// 避免把旧浏览器密钥签发的票据错误绑定到当前进程的新密钥上。
  void capture(
    Map<String, String> headers,
    Map<String, String> cookies, {
    bool allowCookie = false,
  }) {
    final header = _headerValue(headers, _serverDataHeader);
    var data = _parseServerData(header);
    if (data == null && allowCookie) {
      data = _parseServerData(cookies[serverCookieName]);
    }
    if (data != null) _pending = data;
  }

  /// 把待绑定票据与当前登录会话绑定；[cookieHeader] 需包含 sessionid。
  bool bindSession(String cookieHeader) {
    final data = _pending;
    if (data == null) return false;
    final session = sessionFingerprint(cookieHeader);
    if (session.isEmpty) return false;
    final ticket = '${data['ticket'] ?? ''}';
    final tsSign = '${data['ts_sign'] ?? ''}';
    if (ticket.isEmpty || tsSign.isEmpty) return false;
    _ticket = {'ticket': ticket, 'ts_sign': tsSign, 'session': session};
    _pending = null;
    return true;
  }

  /// 为指定请求路径生成 `bd-ticket-guard-*` 头。
  ///
  /// 票据缺失或与当前 `sessionid` 不匹配时只返回公钥头，不发送无效签名。
  Map<String, String> headersFor(String path, {String sessionCookie = ''}) {
    final ticket = _ticket;
    if (ticket == null || _privateD == null) return publicHeaders;
    final tsSign = '${ticket['ts_sign'] ?? ''}';
    final ticketValue = '${ticket['ticket'] ?? ''}';
    if (tsSign.isEmpty || ticketValue.isEmpty) return publicHeaders;
    final session = sessionFingerprint(sessionCookie);
    if (session.isEmpty || session != '${ticket['session'] ?? ''}') {
      return _publicHeaders(tsSign);
    }
    final timestamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final payload = 'ticket=$ticketValue&path=$path&timestamp=$timestamp';
    final signature = _sign(payload);
    if (signature.isEmpty) return publicHeaders;
    final client = <String, Object>{
      'ts_sign': tsSign,
      'req_content': 'ticket,path,timestamp',
      'req_sign': signature,
      'timestamp': timestamp,
    };
    return {
      ..._publicHeaders(tsSign),
      'bd-ticket-guard-client-data': base64Encode(
        utf8.encode(jsonEncode(client)),
      ),
    };
  }

  /// 只包含公钥与版本信息的兜底头。
  Map<String, String> get publicHeaders => _publicHeaders('');

  /// 清空当前票据与密钥（退出登录时调用）。
  void reset() {
    _privateD = null;
    _publicPoint = '';
    _pending = null;
    _ticket = null;
  }

  /// 导出可持久化的密钥与票据状态；没有绑定票据时返回空串。
  String exportState() {
    final ticket = _ticket;
    final d = _privateD;
    if (ticket == null || d == null || _publicPoint.isEmpty) return '';
    return jsonEncode({
      'd': d.toRadixString(16).padLeft(64, '0'),
      'pub': _publicPoint,
      'ticket': ticket,
    });
  }

  /// 恢复持久化状态；内容无效时忽略并保持当前状态。
  bool importState(String? raw) {
    if (raw == null || raw.trim().isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return false;
      final d = BigInt.tryParse('${decoded['d'] ?? ''}', radix: 16);
      final pub = '${decoded['pub'] ?? ''}';
      final ticketRaw = decoded['ticket'];
      if (d == null || d <= BigInt.zero || pub.isEmpty) return false;
      if (ticketRaw is! Map) return false;
      final ticket = <String, dynamic>{
        for (final entry in ticketRaw.entries)
          '${entry.key}': '${entry.value ?? ''}',
      };
      if ('${ticket['ticket'] ?? ''}'.isEmpty ||
          '${ticket['ts_sign'] ?? ''}'.isEmpty ||
          '${ticket['session'] ?? ''}'.isEmpty) {
        return false;
      }
      _privateD = d;
      _publicPoint = pub;
      _ticket = ticket;
      _pending = null;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 当前 Cookie 里的会话指纹：`Base64(SHA-256(sessionid))`。
  static String sessionFingerprint(String cookieHeader) {
    final cookies = <String, String>{};
    for (final part in cookieHeader.split(';')) {
      final index = part.indexOf('=');
      if (index <= 0) continue;
      final key = part.substring(0, index).trim();
      final value = part.substring(index + 1).trim();
      if (key.isEmpty || value.isEmpty) continue;
      cookies[key] = value;
    }
    final sid = (cookies['sessionid'] ?? '').isNotEmpty
        ? cookies['sessionid']!
        : (cookies['sessionid_ss'] ?? '');
    if (sid.isEmpty) return '';
    final digest = SHA256Digest()..update(utf8.encode(sid), 0, sid.length);
    final out = Uint8List(digest.digestSize);
    digest.doFinal(out, 0);
    return base64Encode(out);
  }

  Map<String, String> _publicHeaders(String tsSign) {
    final point = publicPoint;
    if (point.isEmpty) return const {};
    return {
      'bd-ticket-guard-ree-public-key': point,
      'bd-ticket-guard-version': '2',
      'bd-ticket-guard-iteration-version': '1',
      'bd-ticket-guard-web-version': tsSign.startsWith('ts.1') ? '1' : '2',
      'bd-ticket-guard-web-sign-type': '0',
    };
  }

  void _ensureKey() {
    if (_privateD != null && _publicPoint.isNotEmpty) return;
    try {
      final seed = Uint8List(32);
      final source = Random.secure();
      for (var i = 0; i < seed.length; i++) {
        seed[i] = source.nextInt(256);
      }
      final random = FortunaRandom()..seed(KeyParameter(seed));
      final generator = ECKeyGenerator()
        ..init(ParametersWithRandom(ECKeyGeneratorParameters(_curve), random));
      final pair = generator.generateKeyPair();
      final d = pair.privateKey.d;
      final q = pair.publicKey.Q;
      final x = q?.x?.toBigInteger();
      final y = q?.y?.toBigInteger();
      if (d == null || x == null || y == null) return;
      final bytes = Uint8List(65);
      bytes[0] = 0x04;
      _writeCoordinate(x, bytes, 1);
      _writeCoordinate(y, bytes, 33);
      _privateD = d;
      _publicPoint = base64Encode(bytes);
    } catch (_) {
      // 密钥生成失败时保持空公钥，调用方会退回普通请求头。
    }
  }

  String _sign(String payload) {
    final d = _privateD;
    if (d == null) return '';
    try {
      final signer = ECDSASigner(
        SHA256Digest(),
        HMac(SHA256Digest(), 64),
      )..init(true, PrivateKeyParameter<ECPrivateKey>(ECPrivateKey(d, _curve)));
      final signature = signer.generateSignature(
        Uint8List.fromList(utf8.encode(payload)),
      ) as ECSignature;
      return base64Encode(_derEncode(signature.r, signature.s));
    } catch (_) {
      return '';
    }
  }

  /// Java `SHA256withECDSA` 输出带 ASN.1 DER 包装，这里也按 DER 编码。
  static Uint8List _derEncode(BigInt r, BigInt s) {
    final rBytes = _asn1Integer(r);
    final sBytes = _asn1Integer(s);
    final body = Uint8List(rBytes.length + sBytes.length);
    body.setRange(0, rBytes.length, rBytes);
    body.setRange(rBytes.length, body.length, sBytes);
    final out = Uint8List(2 + body.length);
    out[0] = 0x30;
    out[1] = body.length;
    out.setRange(2, out.length, body);
    return out;
  }

  static Uint8List _asn1Integer(BigInt value) {
    var hex = value.toRadixString(16);
    if (hex.length.isOdd) hex = '0$hex';
    var bytes = <int>[];
    for (var i = 0; i < hex.length; i += 2) {
      bytes.add(int.parse(hex.substring(i, i + 2), radix: 16));
    }
    while (bytes.length > 1 && bytes.first == 0) {
      bytes = bytes.sublist(1);
    }
    if (bytes.isNotEmpty && (bytes.first & 0x80) != 0) {
      bytes = [0, ...bytes];
    }
    return Uint8List.fromList([0x02, bytes.length, ...bytes]);
  }

  static void _writeCoordinate(BigInt value, Uint8List out, int offset) {
    final hex = value.toRadixString(16).padLeft(64, '0');
    for (var i = 0; i < 32; i++) {
      out[offset + i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
  }

  static String _headerValue(Map<String, String> headers, String name) {
    final direct = headers[name];
    if (direct != null) return direct;
    final lower = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return '';
  }

  static Map<String, dynamic>? _parseServerData(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      var encoded = raw.trim().replaceAll('+', '%2B');
      try {
        encoded = Uri.decodeComponent(encoded);
      } catch (_) {
        // 未经过 URL 编码的 Base64 直接继续解码。
      }
      encoded = encoded.replaceAll(RegExp(r'\s+'), '');
      var normalized = encoded.replaceAll('-', '+').replaceAll('_', '/');
      final pad = (4 - normalized.length % 4) % 4;
      if (pad > 0) {
        normalized = normalized.padRight(normalized.length + pad, '=');
      }
      final decoded = utf8.decode(
        base64Decode(normalized),
        allowMalformed: true,
      );
      final data = jsonDecode(decoded);
      if (data is! Map<String, dynamic>) return null;
      if ('${data['ticket'] ?? ''}'.isEmpty ||
          '${data['ts_sign'] ?? ''}'.isEmpty) {
        return null;
      }
      return data;
    } catch (_) {
      return null;
    }
  }
}
