import 'package:doudou/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('应用内标志与系统图标共用颜色、比例和圆角', (tester) async {
    for (final compact in [false, true]) {
      await tester.pumpWidget(MaterialApp(home: AppLogo(compact: compact)));
      final size = compact ? 34.0 : 40.0;
      final container = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(AppLogo),
              matching: find.byType(Container),
            )
            .first,
      );
      final decoration = container.decoration! as BoxDecoration;
      expect(decoration.color, AppLogo.backgroundColor);
      expect(
        decoration.borderRadius,
        BorderRadius.circular(size * AppLogo.cornerRatio),
      );
      expect(container.constraints?.maxWidth, size);
      final paint = tester.widget<CustomPaint>(
        find
            .descendant(
              of: find.byType(AppLogo),
              matching: find.byType(CustomPaint),
            )
            .first,
      );
      expect(paint.size, Size.square(size));
      expect((paint.painter! as MonogramD).color, AppLogo.foregroundColor);
    }
  });
}
