import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:http/http.dart' as http;

import 'douyin_web_api.dart';

/// 从作品封面提取一个适合作为 Material 3 种子色的主色。
class CoverColorExtractor {
  CoverColorExtractor(this._api, {http.Client? client})
    : _client = client ?? http.Client();

  final DouyinWebApi _api;
  final http.Client _client;

  Future<ui.Color?> extract(String coverUrl) async {
    if (coverUrl.isEmpty) return null;
    try {
      // Web 端经同源代理取图，避免封面 CDN 的 CORS 限制；原生端直接请求。
      final url = _api.playbackUrl(coverUrl, viaProxy: true);
      final response = await _client
          .get(
            Uri.parse(url),
            headers: kIsWeb
                ? const {}
                : {
                    'Referer': 'https://www.douyin.com/',
                    'User-Agent': _api.userAgent,
                  },
          )
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200 || response.bodyBytes.length < 256) {
        return null;
      }
      final codec = await ui.instantiateImageCodec(
        response.bodyBytes,
        targetWidth: 32,
        targetHeight: 32,
      );
      try {
        final frame = await codec.getNextFrame();
        final image = frame.image;
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        if (data == null) return null;
        return dominantSeedColor(data.buffer.asUint8List());
      } finally {
        codec.dispose();
      }
    } catch (_) {
      // 封面下载或解码失败时保持当前主题色。
      return null;
    }
  }

  void close() => _client.close();
}

/// 从 RGBA 像素中找出占比最高的彩色色相，并生成一个鲜明的种子色。
@visibleForTesting
ui.Color? dominantSeedColor(Uint8List pixels) {
  final buckets = List<_HueBucket>.generate(24, (_) => _HueBucket());
  var totalWeight = 0.0;
  for (var index = 0; index + 3 < pixels.length; index += 4) {
    final alpha = pixels[index + 3];
    if (alpha < 200) continue;
    final r = pixels[index] / 255;
    final g = pixels[index + 1] / 255;
    final b = pixels[index + 2] / 255;
    final max = math.max(r, math.max(g, b));
    final min = math.min(r, math.min(g, b));
    final delta = max - min;
    // 跳过过暗、过亮和接近灰白的像素。
    if (max < .12 || max > .97 || delta < .06) continue;
    final saturation = delta / max;
    if (saturation < .12) continue;
    double hue;
    if (max == r) {
      hue = 60 * (((g - b) / delta) % 6);
    } else if (max == g) {
      hue = 60 * (((b - r) / delta) + 2);
    } else {
      hue = 60 * (((r - g) / delta) + 4);
    }
    if (hue < 0) hue += 360;
    final weight = saturation * (.4 + max * .6);
    buckets[(hue / 15).floor().clamp(0, 23)].add(r, g, b, weight);
    totalWeight += weight;
  }
  if (totalWeight <= 0) return null;
  var best = buckets.first;
  for (final bucket in buckets) {
    if (bucket.weight > best.weight) best = bucket;
  }
  // 颜色过于分散时，说明封面没有明显主色，退回手动主题色。
  if (best.weight < totalWeight * .06 || best.weight < 2) return null;
  final red = (best.red / best.weight * 255).round().clamp(0, 255);
  final green = (best.green / best.weight * 255).round().clamp(0, 255);
  final blue = (best.blue / best.weight * 255).round().clamp(0, 255);
  final hsv = _rgbToHsv(red, green, blue);
  // 提高饱和度并收敛明度，保证生成的 M3 色板足够鲜明、深浅模式都可读。
  return _hsvToColor(hsv.$1, hsv.$2.clamp(.45, .9), hsv.$3.clamp(.4, .68));
}

class _HueBucket {
  double weight = 0;
  double red = 0;
  double green = 0;
  double blue = 0;

  void add(double r, double g, double b, double value) {
    weight += value;
    red += r * value;
    green += g * value;
    blue += b * value;
  }
}

(double, double, double) _rgbToHsv(int red, int green, int blue) {
  final r = red / 255;
  final g = green / 255;
  final b = blue / 255;
  final max = math.max(r, math.max(g, b));
  final min = math.min(r, math.min(g, b));
  final delta = max - min;
  var hue = 0.0;
  if (delta > 0) {
    if (max == r) {
      hue = 60 * (((g - b) / delta) % 6);
    } else if (max == g) {
      hue = 60 * (((b - r) / delta) + 2);
    } else {
      hue = 60 * (((r - g) / delta) + 4);
    }
  }
  if (hue < 0) hue += 360;
  final saturation = max == 0 ? 0.0 : delta / max;
  return (hue, saturation, max);
}

ui.Color _hsvToColor(double hue, double saturation, double value) {
  final chroma = value * saturation;
  final x = chroma * (1 - ((hue / 60) % 2 - 1).abs());
  final m = value - chroma;
  final (r, g, b) = switch ((hue / 60).floor() % 6) {
    0 => (chroma, x, 0.0),
    1 => (x, chroma, 0.0),
    2 => (0.0, chroma, x),
    3 => (0.0, x, chroma),
    4 => (x, 0.0, chroma),
    _ => (chroma, 0.0, x),
  };
  return ui.Color.fromARGB(
    255,
    ((r + m) * 255).round(),
    ((g + m) * 255).round(),
    ((b + m) * 255).round(),
  );
}
