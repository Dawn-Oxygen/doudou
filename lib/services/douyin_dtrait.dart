import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// 生成抖音 passport 请求使用的 `x-tt-session-dtrait` 环境指纹。
///
/// 结构与 Amor5207/douyin-tv 的 Dtrait.java 一致：
/// `d0_<RSA(key||iv)>_<AES-CBC(payload)>`。服务端只校验密文结构，
/// 因此载荷使用固定的公开模板，每次只更换随机 key / iv。
class DouyinDtrait {
  const DouyinDtrait._();

  static const _modulus =
      'e3e76fbd8eee33ea2973e9cb1bf0ee992785a3b6957089b52cefa6508ad6a6b4'
      '733f46b51a9110e2ab4ef4c45ffe5c04231dfcfb8059e17386cdebd5b6e52f7c'
      '839413b013b505bb14a25fe4f9d22c223afe4d2f9751422d44959843faa8f26b'
      '223678cd7a2a8b7cae359fb5a1d6d103ffc61e07204b2cb268bab3c239295865'
      'e8b8c626bd8b12a6993f7efd8458006cb4f37159ae0438109a75350f917350ef'
      'a34110ff71cdf252db4c220efd684bfbcabeb494a567099dace4901bea41b6c0'
      'a956d015317f0cf8a4a69bba653ea51885ef24a0ab79e1621c0daa2bab52d7c4'
      '965475bd011cf5fa98c1d5ea88218b68856a53d81e34382e0ef2d55e0409db89';

  static const _payload =
      '["str_14",3419490229],["str_15",2525084665],["str_16",785994595],'
      '["str_19",2910269993],["str_29",3870149837],["str_27",2802661099],'
      '["str_28",1068634537],["str_30",140181531],["str_31",4255047500],'
      '["str_32",3927047830],["str_3",3757789876],["str_2",2861649864],'
      '["str_11",2990008912],["str_12",4273337803],["str_33",4255047500],'
      '["str_34",3530670207]';

  static final Random _random = Random.secure();

  static String? build() {
    try {
      final key = Uint8List.fromList(
        List<int>.generate(16, (_) => _random.nextInt(256)),
      );
      final iv = Uint8List.fromList(
        List<int>.generate(16, (_) => _random.nextInt(256)),
      );
      final publicKey = RSAPublicKey(
        BigInt.parse(_modulus, radix: 16),
        BigInt.parse('010001', radix: 16),
      );
      final rsa = PKCS1Encoding(RSAEngine())
        ..init(true, PublicKeyParameter<RSAPublicKey>(publicKey));
      final wrapped = rsa.process(Uint8List.fromList([...key, ...iv]));

      final aes =
          PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()))
            ..init(
              true,
              PaddedBlockCipherParameters<CipherParameters?, CipherParameters?>(
                ParametersWithIV<KeyParameter>(KeyParameter(key), iv),
                null,
              ),
            );
      final body = aes.process(
        Uint8List.fromList(
          utf8.encode('[${_payload.replaceAll('],[', '],[')}]'),
        ),
      );
      return 'd0_${base64Encode(wrapped)}_${base64Encode(body)}';
    } catch (_) {
      return null;
    }
  }
}
