import 'dart:convert';
import 'dart:typed_data';

import 'package:doudou/services/douyin_ticket_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';

ECSignature _parseDer(Uint8List der) {
  var pos = 0;
  expect(der[pos++], 0x30);
  var len = der[pos++];
  if ((len & 0x80) != 0) {
    final count = len & 0x7f;
    len = 0;
    for (var i = 0; i < count; i++) {
      len = (len << 8) | der[pos++];
    }
  }
  BigInt readInt() {
    expect(der[pos++], 0x02);
    final size = der[pos++];
    final bytes = der.sublist(pos, pos + size);
    pos += size;
    var value = BigInt.zero;
    for (final byte in bytes) {
      value = (value << 8) | BigInt.from(byte);
    }
    return value;
  }

  final r = readInt();
  final s = readInt();
  return ECSignature(r, s);
}

void main() {
  test('票据绑定后按路径生成可通过公钥校验的 ECDSA 签名', () {
    final guard = DouyinTicketGuard();
    final cookies = guard.prepareLogin();
    final clientCookie = Uri.decodeComponent(
      cookies[DouyinTicketGuard.clientCookieName]!,
    );
    final clientJson = jsonDecode(
      utf8.decode(base64Decode(clientCookie)),
    ) as Map<String, dynamic>;
    expect(clientJson['bd-ticket-guard-version'], 2);
    expect(clientJson['bd-ticket-guard-web-version'], 2);
    expect(clientJson['bd-ticket-guard-ree-public-key'], guard.publicPoint);
    expect(base64Decode(guard.publicPoint), hasLength(65));

    final serverData = Uri.encodeComponent(
      base64Encode(
        utf8.encode(jsonEncode({'ticket': 'ticket-1', 'ts_sign': 'ts.2.xyz'})),
      ),
    );
    guard.capture({'bd-ticket-guard-server-data': serverData}, const {});
    // 尚未绑定会话时只发送公钥头。
    expect(
      guard
          .headersFor('/x', sessionCookie: 'sessionid=abc')
          .containsKey('bd-ticket-guard-client-data'),
      isFalse,
    );
    expect(guard.bindSession('sessionid=abc'), isTrue);

    final path = '/aweme/v1/web/commit/item/digg/';
    final wrongSession = guard.headersFor(
      path,
      sessionCookie: 'sessionid=other',
    );
    expect(wrongSession.containsKey('bd-ticket-guard-client-data'), isFalse);

    final signed = guard.headersFor(path, sessionCookie: 'sessionid=abc');
    expect(signed['bd-ticket-guard-web-version'], '2');
    expect(signed['bd-ticket-guard-web-sign-type'], '0');
    final payload = jsonDecode(
      utf8.decode(base64Decode(signed['bd-ticket-guard-client-data']!)),
    ) as Map<String, dynamic>;
    expect(payload['ts_sign'], 'ts.2.xyz');
    expect(payload['req_content'], 'ticket,path,timestamp');
    expect(payload['req_sign'], isA<String>());

    final message = utf8.encode(
      'ticket=ticket-1&path=$path&timestamp=${payload['timestamp']}',
    );
    final signature = _parseDer(base64Decode(payload['req_sign'] as String));
    final curve = ECCurve_prime256v1();
    final point = curve.curve.decodePoint(base64Decode(guard.publicPoint))!;
    final verifier = ECDSASigner(SHA256Digest())
      ..init(false, PublicKeyParameter<ECPublicKey>(ECPublicKey(point, curve)));
    expect(
      verifier.verifySignature(Uint8List.fromList(message), signature),
      isTrue,
    );
    final tampered = utf8.encode(
      'ticket=ticket-1&path=/other&timestamp=${payload['timestamp']}',
    );
    expect(
      verifier.verifySignature(Uint8List.fromList(tampered), signature),
      isFalse,
    );
  });

  test('票据状态可导出恢复，ts.1 使用 web-version 1', () {
    final guard = DouyinTicketGuard();
    guard.prepareLogin();
    guard.capture({
      'bd-ticket-guard-server-data': base64Encode(
        utf8.encode(jsonEncode({'ticket': 'ticket-2', 'ts_sign': 'ts.1.abc'})),
      ),
    }, const {});
    expect(guard.bindSession('sessionid=def'), isTrue);
    final state = guard.exportState();
    expect(state, isNotEmpty);

    final restored = DouyinTicketGuard();
    expect(restored.importState(state), isTrue);
    final headers = restored.headersFor(
      '/aweme/v1/web/aweme/collect/',
      sessionCookie: 'sessionid=def',
    );
    expect(headers['bd-ticket-guard-web-version'], '1');
    expect(headers['bd-ticket-guard-client-data'], isNotEmpty);
    expect(
      restored
          .headersFor('/x', sessionCookie: 'sessionid=other')
          .containsKey('bd-ticket-guard-client-data'),
      isFalse,
    );
  });

  test('异常票据数据会被安全忽略', () {
    final guard = DouyinTicketGuard();
    expect(guard.importState('not-json'), isFalse);
    guard.capture({'bd-ticket-guard-server-data': '!!!'}, const {});
    expect(guard.bindSession('sessionid=x'), isFalse);
    expect(
      guard
          .headersFor('/x', sessionCookie: 'sessionid=x')
          .containsKey('bd-ticket-guard-client-data'),
      isFalse,
    );
  });
}
