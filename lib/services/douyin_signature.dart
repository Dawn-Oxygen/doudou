import 'dart:convert';
import 'dart:math';

/// Dart 版抖音 Web 端 `a_bogus` 签名。
///
/// 算法与 2026-10 可用的 JS 实现保持逐字节一致：
/// SM3 + RC4 + 自定义 base64 表，输出长度固定 164。
class DouyinSigner {
  DouyinSigner({double Function()? random, int Function()? clock})
    : _random = random ?? _nextRandom,
      _clock = clock ?? _nowMs;

  static final Random _rng = Random();
  static double _nextRandom() => _rng.nextDouble();
  static int _nowMs() => DateTime.now().millisecondsSinceEpoch;

  final double Function() _random;
  final int Function() _clock;

  static const _windowEnv =
      '1536|747|1536|834|0|30|0|0|1536|834|1536|864|1525|747|24|24|Win32';
  static const _s3 =
      'ckdp1h4ZKsUB80/Mfvw36XIgR25+WQAlEi7NLboqYTOPuzmFjJnryx9HVGDaStCe';
  static const _s4 =
      'Dkdpgh2ZmsQB80/MfvV36XI1R45-WUAlEixNLwoqYTOPuzKFjJnry79HbGcaStCe';

  /// 作品/用户/评论列表等接口使用的签名参数。
  String signDetail(String query, String userAgent) =>
      _sign(query, userAgent, const [0, 1, 14]);

  /// 二级评论接口使用的签名参数。
  String signReply(String query, String userAgent) =>
      _sign(query, userAgent, const [0, 1, 8]);

  /// 新版 a_bogus（bdms 1.0.1.20），写接口需要把表单一起参与签名。
  ///
  /// 端口自 Amor5207/douyin-tv 的 Abogus.java（GPL-3.0）。
  String signForm(String query, String form, String userAgent) =>
      _U88Bogus.generate(query, form, userAgent);

  String _sign(String query, String userAgent, List<int> args) {
    final random = _generateRandomStr();
    final body = _generateRc4BbStr(query, userAgent, args);
    return '${_resultEncrypt('$random$body', _s4)}=';
  }

  String _generateRandomStr() {
    final list = <int>[
      ..._generRandom(_random() * 10000, const [3, 45]),
      ..._generRandom(_random() * 10000, const [1, 0]),
      ..._generRandom(_random() * 10000, const [1, 5]),
    ];
    return String.fromCharCodes(list);
  }

  List<int> _generRandom(double random, List<int> option) {
    final r = random.toInt();
    return [
      (r & 255 & 170) | (option[0] & 85),
      (r & 255 & 85) | (option[0] & 170),
      ((r >> 8) & 255 & 170) | (option[1] & 85),
      ((r >> 8) & 255 & 85) | (option[1] & 170),
    ];
  }

  String _generateRc4BbStr(String query, String userAgent, List<int> args) {
    final sm3 = _Sm3();
    final startTime = _clock();
    final queryDigest = sm3.sum(sm3.sum(utf8.encode('${query}cus')));
    final cusDigest = sm3.sum(sm3.sum(utf8.encode('cus')));
    final uaDigest = sm3.sum(
      utf8.encode(
        _resultEncrypt(
          _rc4Encrypt(userAgent, String.fromCharCodes([0, 1, args[2]])),
          _s3,
        ),
      ),
    );
    final endTime = _clock();

    final b = List<int>.filled(73, 0);
    b[8] = 3;
    b[10] = endTime;
    b[15] = 6241;
    b[16] = startTime;
    b[18] = 44;
    b[19] = 0;

    b[20] = (_toInt32(startTime) >> 24) & 255;
    b[21] = (_toInt32(startTime) >> 16) & 255;
    b[22] = (_toInt32(startTime) >> 8) & 255;
    b[23] = _toInt32(startTime) & 255;
    b[24] = startTime ~/ 4294967296;
    b[25] = startTime ~/ 1099511627776;

    b[26] = (args[0] >> 24) & 255;
    b[27] = (args[0] >> 16) & 255;
    b[28] = (args[0] >> 8) & 255;
    b[29] = args[0] & 255;

    b[30] = (args[1] ~/ 256) & 255;
    b[31] = args[1] % 256;
    b[32] = (args[1] >> 24) & 255;
    b[33] = (args[1] >> 16) & 255;

    b[34] = (args[2] >> 24) & 255;
    b[35] = (args[2] >> 16) & 255;
    b[36] = (args[2] >> 8) & 255;
    b[37] = args[2] & 255;

    b[38] = queryDigest[21];
    b[39] = queryDigest[22];
    b[40] = cusDigest[21];
    b[41] = cusDigest[22];
    b[42] = uaDigest[23];
    b[43] = uaDigest[24];

    b[44] = (_toInt32(endTime) >> 24) & 255;
    b[45] = (_toInt32(endTime) >> 16) & 255;
    b[46] = (_toInt32(endTime) >> 8) & 255;
    b[47] = _toInt32(endTime) & 255;
    b[48] = 3;
    b[49] = endTime ~/ 4294967296;
    b[50] = endTime ~/ 1099511627776;

    b[51] = 6241;
    b[52] = (6241 >> 24) & 255;
    b[53] = (6241 >> 16) & 255;
    b[54] = (6241 >> 8) & 255;
    b[55] = 6241 & 255;

    b[56] = 6383;
    b[57] = 6383 & 255;
    b[58] = (6383 >> 8) & 255;
    b[59] = (6383 >> 16) & 255;
    b[60] = (6383 >> 24) & 255;

    final windowEnv = _windowEnv.codeUnits;
    b[64] = windowEnv.length;
    b[65] = b[64] & 255;
    b[66] = (b[64] >> 8) & 255;

    b[69] = 0;
    b[70] = 0;
    b[71] = 0;

    b[72] =
        b[18] ^
        b[20] ^
        b[26] ^
        b[30] ^
        b[38] ^
        b[40] ^
        b[42] ^
        b[21] ^
        b[27] ^
        b[31] ^
        b[35] ^
        b[39] ^
        b[41] ^
        b[43] ^
        b[22] ^
        b[28] ^
        b[32] ^
        b[36] ^
        b[23] ^
        b[29] ^
        b[33] ^
        b[37] ^
        b[44] ^
        b[45] ^
        b[46] ^
        b[47] ^
        b[48] ^
        b[49] ^
        b[50] ^
        b[24] ^
        b[25] ^
        b[52] ^
        b[53] ^
        b[54] ^
        b[55] ^
        b[57] ^
        b[58] ^
        b[59] ^
        b[60] ^
        b[65] ^
        b[66] ^
        b[70] ^
        b[71];

    final bb = <int>[
      b[18],
      b[20],
      b[52],
      b[26],
      b[30],
      b[34],
      b[58],
      b[38],
      b[40],
      b[53],
      b[42],
      b[21],
      b[27],
      b[54],
      b[55],
      b[31],
      b[35],
      b[57],
      b[39],
      b[41],
      b[43],
      b[22],
      b[28],
      b[32],
      b[60],
      b[36],
      b[23],
      b[29],
      b[33],
      b[37],
      b[44],
      b[45],
      b[59],
      b[46],
      b[47],
      b[48],
      b[49],
      b[50],
      b[24],
      b[25],
      b[65],
      b[66],
      b[70],
      b[71],
      ...windowEnv,
      b[72],
    ];
    return _rc4Encrypt(String.fromCharCodes(bb), String.fromCharCode(121));
  }

  String _resultEncrypt(String longStr, String alphabet) {
    const mask0 = 16515072;
    const mask1 = 258048;
    const mask2 = 4032;
    final out = StringBuffer();
    final total = (longStr.length * 4 + 2) ~/ 3;
    for (var i = 0; i < total; i++) {
      final longInt = _getLongInt(i ~/ 4, longStr);
      switch (i % 4) {
        case 0:
          out.write(alphabet[(longInt & mask0) >> 18]);
        case 1:
          out.write(alphabet[(longInt & mask1) >> 12]);
        case 2:
          out.write(alphabet[(longInt & mask2) >> 6]);
        default:
          out.write(alphabet[longInt & 63]);
      }
    }
    return out.toString();
  }

  static int _getLongInt(int round, String longStr) {
    final start = round * 3;
    int at(int index) => index < longStr.length ? longStr.codeUnitAt(index) : 0;
    return (at(start) << 16) | (at(start + 1) << 8) | at(start + 2);
  }

  static String _rc4Encrypt(String plaintext, String key) {
    final s = List<int>.generate(256, (i) => i);
    var j = 0;
    for (var i = 0; i < 256; i++) {
      j = (j + s[i] + key.codeUnitAt(i % key.length)) % 256;
      final tmp = s[i];
      s[i] = s[j];
      s[j] = tmp;
    }
    var i = 0;
    j = 0;
    final out = StringBuffer();
    for (var k = 0; k < plaintext.length; k++) {
      i = (i + 1) % 256;
      j = (j + s[i]) % 256;
      final tmp = s[i];
      s[i] = s[j];
      s[j] = tmp;
      out.writeCharCode(s[(s[i] + s[j]) % 256] ^ plaintext.codeUnitAt(k));
    }
    return out.toString();
  }

  static int _toInt32(int value) {
    final masked = value & 0xFFFFFFFF;
    return masked >= 0x80000000 ? masked - 0x100000000 : masked;
  }
}

/// 新版 a_bogus（bdms 1.0.1.20）签名。
///
/// 与旧版 SM3+RC4 不同：新版把 query 与 form 一起做成 96 字节 u88 载荷，
/// 再经随机字节混淆后 RC4。写接口（点赞、收藏、评论）需要这一版签名。
class _U88Bogus {
  const _U88Bogus._();

  static const _s3 =
      'ckdp1h4ZKsUB80/Mfvw36XIgR25+WQAlEi7NLboqYTOPuzmFjJnryx9HVGDaStCe';
  static const _s4 =
      'Dkdpgh2ZmsQB80/MfvV36XI1R45-WUAlEixNLwoqYTOPuzKFjJnry79HbGcaStCe';
  static const _salt = 'dhzx';
  static const _aid = 6383;
  static const _pageId = 41079;
  static const _env = '1536|747|1536|864|1536|834|1536|864|Win32';
  static const _tlist = <int>[
    34, 44, 56, 61, 73, 29, 70, 45, 35, 49, //
    38, 66, 51, 68, 28, 48, 64, 47, 30, 71, //
    26, 55, 31, 69, 59, 40, 62, 63, 27, 72, //
    41, 74, 57, 52, 42, 39, 33, 67, 53, 43, //
    65, 46, 36, 24, 60, 32, 79, 80, 84, 85,
  ];
  static final Random _rng = Random.secure();

  static String generate(String query, String form, String userAgent) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final u86 = List<int>.generate(8, (_) => _rng.nextInt(256));
    final head = <int>[
      0x01 | (_rng.nextInt(256) & 0xAA),
      0x02 | (_rng.nextInt(256) & 0x55),
      0x50 | (_rng.nextInt(256) & 0x2A),
      0x02 | (_rng.nextInt(256) & 0x15),
    ];
    final x = List<int>.generate(32, (_) => _rng.nextInt(256));
    final u88 = _buildU88(query, form, userAgent, now, u86);
    final body = _transform(u88, x);
    final plain = <int>[...u86, ...body];
    final crypt = _rc4(const [211], plain);
    return _base64Custom([...head, ...crypt], _s4);
  }

  static List<int> _buildU88(
    String query,
    String form,
    String userAgent,
    int now,
    List<int> u86,
  ) {
    final salted = query.endsWith(_salt);
    final sm3 = _Sm3();
    final u18 = sm3.sum(sm3.sum(utf8.encode(salted ? query : '$query$_salt')));
    final u19 = sm3.sum(sm3.sum(utf8.encode('$form$_salt')));
    final rc = _rc4(const [0, 129, 14], utf8.encode(userAgent.trim()));
    final uaEncode = _base64Custom(rc, _s3);
    final u21 = sm3.sum(utf8.encode(uaEncode));

    const u16 = 129;
    final ink = now - 1;
    final u = List<int>.filled(88, 0);
    u[8] = _pageId;
    u[9] = _aid;
    u[12] = 3;
    u[14] = now;
    u[16] = u16;
    u[17] = 14;
    u[22] = ink;
    u[24] = 41;
    u[26] = ((now - 1721836800000) ~/ 1000 ~/ 60 ~/ 60 ~/ 24 ~/ 14);
    u[27] = 6;
    u[28] = 3;
    u[29] = now & 255;
    u[30] = (now >> 8) & 255;
    u[31] = (now >> 16) & 255;
    u[32] = (now >> 24) & 255;
    u[33] = (now >> 32) & 255;
    u[34] = (now >> 40) & 255;
    u[35] = u16 & 255;
    u[36] = (u16 >> 8) & 255;
    u[38] = 75;
    u[39] = 0;
    u[44] = u[17] & 255;
    u[45] = (u[17] >> 8) & 255;
    u[46] = (u[17] >> 16) & 255;
    u[47] = (u[17] >> 24) & 255;
    u[48] = u18[9] & 0xFF;
    u[49] = u18[18] & 0xFF;
    u[51] = 11;
    u[52] = u19[10] & 0xFF;
    u[53] = u19[19] & 0xFF;
    u[55] = u19[4] & 0xFF;
    u[56] = u21[11] & 0xFF;
    u[57] = u21[21] & 0xFF;
    u[59] = 12;
    u[60] = ink & 255;
    u[61] = (ink >> 8) & 255;
    u[62] = (ink >> 16) & 255;
    u[63] = (ink >> 24) & 255;
    u[64] = (ink >> 32) & 255;
    u[65] = (ink >> 40) & 255;
    u[66] = u[12];
    u[67] = _pageId & 255;
    u[68] = (_pageId >> 8) & 255;
    u[69] = (_pageId >> 16) & 255;
    u[70] = (_pageId >> 24) & 255;
    u[71] = _aid & 255;
    u[72] = (_aid >> 8) & 255;
    u[73] = (_aid >> 16) & 255;
    u[74] = (_aid >> 24) & 255;

    final envCodes = _env.codeUnits;
    u[78] = envCodes.length;
    u[79] = u[78] & 255;
    u[80] = (u[78] >> 8) & 255;
    final tail = '${(now + 3) & 255},';
    final tailCodes = tail.codeUnits;
    u[83] = tailCodes.length;
    u[84] = u[83] & 255;
    u[85] = (u[83] >> 8) & 255;

    var checksum = u86[0];
    for (var i = 1; i < 8; i++) {
      checksum ^= u86[i];
    }
    for (final index in const [
      24, 26, 27, 28, 29, 30, 31, 32, 33, 34, //
      35, 36, 38, 39, 40, 41, 42, 43, 44, 45, //
      46, 47, 48, 49, 51, 52, 53, 55, 56, 57, //
      59, 60, 61, 62, 63, 64, 65, 66, 67, 68, //
      69, 70, 71, 72, 73, 74, 79, 80, 84, 85,
    ]) {
      checksum ^= u[index];
    }
    u[87] = checksum & 255;

    final out = <int>[
      for (final index in _tlist) u[index],
      ...envCodes,
      ...tailCodes,
      u[87],
    ];
    return out;
  }

  static List<int> _transform(List<int> u88, List<int> x) {
    final out = <int>[];
    var xi = 0;
    for (var i = 0; i < u88.length; i += 3) {
      if (i + 2 < u88.length) {
        final r = x[xi++] & 0xFF;
        out.add((r & 145) | (u88[i] & 110));
        out.add((r & 66) | (u88[i + 1] & 189));
        out.add((r & 44) | (u88[i + 2] & 211));
        out.add((u88[i] & 145) | (u88[i + 1] & 66) | (u88[i + 2] & 44));
      } else {
        out.add(u88[i]);
        if (i + 1 < u88.length) out.add(u88[i + 1]);
      }
    }
    return out;
  }

  static List<int> _rc4(List<int> key, List<int> text) {
    final s = List<int>.generate(256, (i) => 255 - i);
    final k = List<int>.generate(256, (i) => key[i % key.length] & 0xFF);
    var j = 0;
    for (var i = 0; i < 256; i++) {
      j = (j * s[i] + j + k[i]) % 256;
      final temp = s[i];
      s[i] = s[j];
      s[j] = temp;
    }
    final out = List<int>.filled(text.length, 0);
    var i = 0;
    j = 0;
    for (var n = 0; n < text.length; n++) {
      i = (i + 1) % 256;
      j = (j + s[i]) % 256;
      final temp = s[i];
      s[i] = s[j];
      s[j] = temp;
      out[n] = text[n] ^ s[(s[i] + s[j]) % 256];
    }
    return out;
  }

  static String _base64Custom(List<int> data, String table) {
    final buffer = StringBuffer();
    var i = 0;
    while (i < data.length) {
      final c1 = data[i++] & 0xFF;
      final has2 = i < data.length;
      final c2 = has2 ? data[i++] & 0xFF : -1;
      final has3 = i < data.length;
      final c3 = has3 ? data[i++] & 0xFF : -1;
      var cc = c1 << 16;
      if (c2 >= 0) cc |= c2 << 8;
      if (c3 >= 0) cc |= c3;
      buffer.write(table[(cc & 16515072) >> 18]);
      buffer.write(table[(cc & 258048) >> 12]);
      if (c2 >= 0) buffer.write(table[(cc & 4032) >> 6]);
      if (c3 >= 0) buffer.write(table[cc & 63]);
      if (c2 < 0) buffer.write('=');
      if (c3 < 0) buffer.write('=');
    }
    return buffer.toString();
  }
}

int _rotl(int value, int amount) {
  final r = amount % 32;
  if (r == 0) return value & 0xFFFFFFFF;
  final v = value & 0xFFFFFFFF;
  return ((v << r) | (v >> (32 - r))) & 0xFFFFFFFF;
}

class _Sm3 {
  _Sm3() {
    _reset();
  }

  late List<int> _reg;
  final List<int> _chunk = [];
  int _size = 0;

  void _reset() {
    _reg = [
      1937774191,
      1226093241,
      388252375,
      3666478592,
      2842636476,
      372324522,
      3817729613,
      2969243214,
    ];
    _chunk.clear();
    _size = 0;
  }

  List<int> sum(List<int> data) {
    _reset();
    _write(data);
    _fill();
    for (var offset = 0; offset < _chunk.length; offset += 64) {
      _compress(_chunk.sublist(offset, offset + 64));
    }
    final out = List<int>.filled(32, 0);
    for (var i = 0; i < 8; i++) {
      var word = _reg[i];
      out[4 * i + 3] = word & 255;
      word >>= 8;
      out[4 * i + 2] = word & 255;
      word >>= 8;
      out[4 * i + 1] = word & 255;
      word >>= 8;
      out[4 * i] = word & 255;
    }
    _reset();
    return out;
  }

  void _write(List<int> data) {
    _size += data.length;
    var offset = 0;
    if (_chunk.isNotEmpty) {
      final need = 64 - _chunk.length;
      final take = data.length < need ? data.length : need;
      _chunk.addAll(data.sublist(0, take));
      offset = take;
      if (_chunk.length == 64) {
        _compress(List<int>.of(_chunk));
        _chunk.clear();
      }
    }
    while (data.length - offset >= 64) {
      _compress(data.sublist(offset, offset + 64));
      offset += 64;
    }
    if (offset < data.length) {
      _chunk.addAll(data.sublist(offset));
    }
  }

  void _fill() {
    final bits = _size * 8;
    _chunk.add(0x80);
    while (_chunk.length % 64 != 56) {
      _chunk.add(0);
    }
    for (var shift = 56; shift >= 0; shift -= 8) {
      _chunk.add((bits >> shift) & 255);
    }
  }

  void _compress(List<int> block) {
    final w = List<int>.filled(132, 0);
    for (var i = 0; i < 16; i++) {
      w[i] =
          ((block[4 * i] << 24) |
              (block[4 * i + 1] << 16) |
              (block[4 * i + 2] << 8) |
              block[4 * i + 3]) &
          0xFFFFFFFF;
    }
    for (var n = 16; n < 68; n++) {
      var a = w[n - 16] ^ w[n - 9] ^ _rotl(w[n - 3], 15);
      a = a ^ _rotl(a, 15) ^ _rotl(a, 23);
      w[n] = (a ^ _rotl(w[n - 13], 7) ^ w[n - 6]) & 0xFFFFFFFF;
    }
    for (var n = 0; n < 64; n++) {
      w[n + 68] = (w[n] ^ w[n + 4]) & 0xFFFFFFFF;
    }

    final reg = List<int>.of(_reg);
    for (var j = 0; j < 64; j++) {
      var o = (_rotl(reg[0], 12) + reg[4] + _rotl(_tj(j), j)) & 0xFFFFFFFF;
      o = _rotl(o, 7);
      final s = (o ^ _rotl(reg[0], 12)) & 0xFFFFFFFF;
      var u = _ff(j, reg[0], reg[1], reg[2]);
      u = (u + reg[3] + s + w[j + 68]) & 0xFFFFFFFF;
      var v = _gg(j, reg[4], reg[5], reg[6]);
      v = (v + reg[7] + o + w[j]) & 0xFFFFFFFF;
      reg[3] = reg[2];
      reg[2] = _rotl(reg[1], 9);
      reg[1] = reg[0];
      reg[0] = u;
      reg[7] = reg[6];
      reg[6] = _rotl(reg[5], 19);
      reg[5] = reg[4];
      reg[4] = (v ^ _rotl(v, 9) ^ _rotl(v, 17)) & 0xFFFFFFFF;
    }
    for (var i = 0; i < 8; i++) {
      _reg[i] = (_reg[i] ^ reg[i]) & 0xFFFFFFFF;
    }
  }

  static int _tj(int j) => j < 16 ? 2043430169 : 2055708042;

  static int _ff(int j, int x, int y, int z) {
    if (j < 16) return (x ^ y ^ z) & 0xFFFFFFFF;
    return ((x & y) | (x & z) | (y & z)) & 0xFFFFFFFF;
  }

  static int _gg(int j, int x, int y, int z) {
    if (j < 16) return (x ^ y ^ z) & 0xFFFFFFFF;
    return ((x & y) | (~x & z)) & 0xFFFFFFFF;
  }
}
