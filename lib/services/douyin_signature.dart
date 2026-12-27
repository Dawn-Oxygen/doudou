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

  /// 网页端当前使用的 a_bogus（bdms 1.0.1.19-fix.01）。
  ///
  /// 所有接口（GET/POST）统一使用该版本：签名覆盖完整 query，POST 的
  /// 表单 body 也参与签名。算法对齐 MyDouyin `internal/sign/abogus.go`。
  String signRequest(
    String query,
    String body,
    String userAgent, {
    int? now,
    int Function(int)? nextInt,
  }) => _WebAbogus.sign(
    query,
    body,
    userAgent,
    now: now ?? _clock(),
    nextInt: nextInt,
  );

  /// 兼容旧调用：写接口签名统一走 [signRequest]，表单参与签名。
  String signForm(String query, String form, String userAgent) =>
      signRequest(query, form, userAgent);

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

/// 网页端 a_bogus（bdms 1.0.1.19-fix.01）。
///
/// 端口自 MyDouyin `internal/sign/abogus.go`（Apache-2.0，原始算法来自
/// Evil0ctal/Douyin_TikTok_Download_API 的 bdms 1.0.1.19-fix.01）。
/// 签名覆盖完整 query 与 POST 表单 body，输出为自定义字符表的 base64。
class _WebAbogus {
  const _WebAbogus._();

  static const _salt = 'dhzx';
  static const _payloadKey = 0xD3;
  static const _pageId = 6241;
  static const _aid = 6383;
  static const _fortnightEpoch = 1721836800000;
  static const _alphabetS3 =
      'ckdp1h4ZKsUB80/Mfvw36XIgR25+WQAlEi7NLboqYTOPuzmFjJnryx9HVGDaStCe';
  static const _alphabetS4 =
      'Dkdpgh2ZmsQB80/MfvV36XI1R45-WUAlEixNLwoqYTOPuzKFjJnry79HbGcaStCe';
  static const _browserInfo = '1920|947|1920|1032|1920|1032|1920|1080|Win32';
  static const _noiseMasks = [0x91, 0x42, 0x2C];
  static const _dataMasks = [0x6E, 0xBD, 0xD3];
  static const _fieldOrder = [
    34, 44, 56, 61, 73, 29, 70, 45, 35, 49, 38, 66, 51, 68, 28, 48, 64, 47, //
    30, 71, 26, 55, 31, 69, 59, 40, 62, 63, 27, 72, 41, 74, 57, 52, 42, 39, //
    33, 67, 53, 43, 65, 46, 36, 24, 60, 32, 79, 80, 84, 85,
  ];
  static final Random _rng = Random.secure();

  static String sign(
    String query,
    String body,
    String userAgent, {
    int? now,
    int Function(int)? nextInt,
  }) {
    final rng = nextInt ?? _nextInt;
    final timestamp = now ?? DateTime.now().millisecondsSinceEpoch;
    final fields = _fields(query, body, timestamp, userAgent);

    final version = <int>[
      ..._maskPair(rng, 1, 0, -1, -1),
      ..._maskPair(rng, 1, 0, _probeNoise(rng), (rng(255) & 0x4D) | 0xB2),
    ];
    var checksum = 0;
    for (final b in version) {
      checksum ^= b & 0xFF;
    }
    final plain = <int>[];
    for (final index in _fieldOrder) {
      final value = (fields[index] ?? 0) & 0xFF;
      checksum ^= value;
      plain.add(value);
    }
    final info = _jsBytes(_browserInfo);
    plain.addAll(info);
    final tail = _jsBytes('${(timestamp + 3) & 0xFF},');
    plain.addAll(tail);
    plain.add(checksum & 0xFF);

    final header = _maskPair(rng, 3, 82, -1, rng(40));
    final frame = _expandNoise(rng, plain);
    final sealed = _rc4(const [_payloadKey], [...version, ...frame]);
    return _b64([...header, ...sealed], _alphabetS4);
  }

  static int _nextInt(int max) => _rng.nextInt(max);

  static Map<int, int> _fields(
    String query,
    String body,
    int now,
    String userAgent,
  ) {
    final queryDigest = _digestTwice(query);
    final bodyDigest = _digestTwice(body);
    final uaDigest = _sm3(
      utf8.encode(
        _b64(_rc4(const [0, 1, 14], _jsBytes(userAgent.trim())), _alphabetS3),
      ),
    );
    final fields = <int, int>{
      24: 41,
      26: ((now - _fortnightEpoch) ~/ (1000 * 60 * 60 * 24 * 14)) & 0xFF,
      27: 6,
      28: 3,
      35: 1,
      36: 0,
      38: 0x21,
      39: 0,
      66: 3,
    };
    final info = _jsBytes(_browserInfo);
    fields[79] = info.length & 0xFF;
    fields[80] = (info.length >> 8) & 0xFF;
    final tail = _jsBytes('${(now + 3) & 0xFF},');
    fields[84] = tail.length & 0xFF;
    fields[85] = (tail.length >> 8) & 0xFF;

    void le(int first, int value, int count) {
      for (var i = 0; i < count; i++) {
        fields[first + i] = (value >> (8 * i)) & 0xFF;
      }
    }

    le(29, now, 6);
    le(44, 14, 4);
    le(40, 0, 4);
    le(60, now - 1, 6);
    le(67, _pageId, 4);
    le(71, _aid, 4);

    void chain(
      List<int> digest,
      List<int> slots,
      int i0,
      int i1,
      List<int> canary,
    ) {
      fields[slots[0]] = digest[i0];
      fields[slots[1]] = digest[i1];
      fields[slots[2]] = _canaryOf(digest, canary[1], canary[0], canary[2]);
    }

    chain(queryDigest, const [48, 49, 51], 9, 18, const [3, 11, 12]);
    chain(bodyDigest, const [52, 53, 55], 10, 19, const [4, 8, 9]);
    chain(uaDigest, const [56, 57, 59], 11, 21, const [5, 12, 13]);
    return fields;
  }

  static List<int> _digestTwice(String text) {
    final first = _sm3(utf8.encode('$text$_salt'));
    return _sm3(first);
  }

  static List<int> _sm3(List<int> data) => _Sm3().sum(data);

  static int _canaryOf(
    List<int> digest,
    int sentinel,
    int offset,
    int fallback,
  ) {
    for (var i = offset; i < digest.length; i++) {
      if (digest[i] != sentinel) return digest[i];
    }
    return fallback & 0xFF;
  }

  static int _probeNoise(int Function(int) rng) {
    var value = rng(240);
    if (value > 109) value += value % 2 + 1;
    return value & 0xFF;
  }

  static List<int> _maskPair(
    int Function(int) rng,
    int a,
    int b,
    int low,
    int high,
  ) {
    final noise = rng(65535);
    if (low < 0) low = noise & 0xFF;
    if (high < 0) high = (noise >> 8) & 0xFF;
    final l = low & 0xFF;
    final h = high & 0xFF;
    return [
      (l & 0xAA) | (a & 0x55),
      (l & 0x55) | (a & 0xAA),
      (h & 0xAA) | (b & 0x55),
      (h & 0x55) | (b & 0xAA),
    ];
  }

  static List<int> _expandNoise(int Function(int) rng, List<int> body) {
    final out = <int>[];
    for (var offset = 0; offset < body.length; offset += 3) {
      final end = offset + 3 < body.length ? offset + 3 : body.length;
      final group = body.sublist(offset, end);
      if (group.length < 3) {
        out.add(group[0]);
        if (group.length > 1 && group[1] != 0) out.add(group[1]);
        continue;
      }
      final noise = rng(1000) & 0xFF;
      for (var i = 0; i < 3; i++) {
        out.add((noise & _noiseMasks[i]) | (group[i] & _dataMasks[i]));
      }
      out.add(
        (group[0] & _noiseMasks[0]) |
            (group[1] & _noiseMasks[1]) |
            (group[2] & _noiseMasks[2]),
      );
    }
    return out;
  }

  static List<int> _rc4(List<int> key, List<int> data) {
    final box = List<int>.generate(256, (i) => 255 - i);
    var j = 0;
    for (var i = 0; i < 256; i++) {
      j = (j * box[i] + j + (key[i % key.length] & 0xFF)) % 256;
      final temp = box[i];
      box[i] = box[j];
      box[j] = temp;
    }
    final out = List<int>.filled(data.length, 0);
    var i = 0;
    j = 0;
    for (var n = 0; n < data.length; n++) {
      i = (i + 1) % 256;
      j = (j + box[i]) % 256;
      final temp = box[i];
      box[i] = box[j];
      box[j] = temp;
      out[n] = data[n] ^ box[(box[i] + box[j]) % 256];
    }
    return out;
  }

  static String _b64(List<int> data, String alphabet) {
    final out = StringBuffer();
    for (var offset = 0; offset < data.length; offset += 3) {
      final end = offset + 3 < data.length ? offset + 3 : data.length;
      final chunk = data.sublist(offset, end);
      final b0 = chunk[0] & 0xFF;
      final b1 = chunk.length > 1 ? chunk[1] & 0xFF : 0;
      final b2 = chunk.length > 2 ? chunk[2] & 0xFF : 0;
      final value = (b0 << 16) | (b1 << 8) | b2;
      for (var i = 0; i <= chunk.length; i++) {
        final shift = 18 - 6 * i;
        out.write(alphabet[(value >> shift) & 0x3F]);
      }
    }
    while (out.length % 4 != 0) {
      out.write('=');
    }
    return out.toString();
  }

  static List<int> _jsBytes(String value) {
    final out = <int>[];
    for (final unit in value.codeUnits) {
      if ((unit & 0xFF00) != 0) out.add((unit >> 8) & 0xFF);
      out.add(unit & 0xFF);
    }
    return out;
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
