import 'dart:typed_data';

import 'package:doudou/services/cover_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _pixels(List<(int, int, int)> colors) {
  final bytes = Uint8List(colors.length * 4);
  for (var index = 0; index < colors.length; index++) {
    final (red, green, blue) = colors[index];
    final offset = index * 4;
    bytes[offset] = red;
    bytes[offset + 1] = green;
    bytes[offset + 2] = blue;
    bytes[offset + 3] = 255;
  }
  return bytes;
}

void main() {
  group('封面取色', () {
    test('红色主导的封面得到红色种子', () {
      final color = dominantSeedColor(
        _pixels([
          ...List.filled(60, (210, 40, 40)),
          ...List.filled(4, (40, 40, 200)),
        ]),
      );
      expect(color, isNotNull);
      final hsv = HSVColor.fromColor(color!);
      expect(hsv.hue < 15 || hsv.hue > 345, isTrue);
      expect(hsv.saturation, greaterThanOrEqualTo(.45));
      expect((color.a * 255).round(), 255);
    });

    test('蓝色主导的封面得到蓝色种子', () {
      final color = dominantSeedColor(
        _pixels([
          ...List.filled(50, (30, 70, 210)),
          ...List.filled(10, (220, 60, 60)),
        ]),
      );
      expect(color, isNotNull);
      final hsv = HSVColor.fromColor(color!);
      expect(hsv.hue, inInclusiveRange(205, 245));
    });

    test('灰白或全透明封面没有可用主色', () {
      expect(
        dominantSeedColor(_pixels(List.filled(64, (128, 128, 128)))),
        isNull,
      );
      expect(dominantSeedColor(Uint8List(64 * 4)), isNull);
    });
  });
}
