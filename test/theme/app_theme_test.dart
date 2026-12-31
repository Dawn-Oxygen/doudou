import 'package:doudou/models/app_preferences.dart';
import 'package:doudou/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color first, Color second) {
  final a = first.computeLuminance();
  final b = second.computeLuminance();
  return (a > b ? a + .05 : b + .05) / (a > b ? b + .05 : a + .05);
}

void main() {
  group('$AppTheme', () {
    test('TextTheme 使用内置中文字体而不是 Roboto', () {
      final theme = AppTheme.light();
      expect(theme.textTheme.titleLarge?.fontFamily, AppTheme.fontFamily);
      expect(theme.textTheme.bodyMedium?.fontFamily, AppTheme.fontFamily);
      expect(theme.textTheme.labelLarge?.fontFamily, AppTheme.fontFamily);
      expect(
        theme.primaryTextTheme.bodyMedium?.fontFamily,
        AppTheme.fontFamily,
      );
    });

    for (final color in AppColor.values) {
      for (final brightness in Brightness.values) {
        test('${color.name} ${brightness.name} keeps semantic contrast', () {
          final theme = brightness == Brightness.light
              ? AppTheme.light(seedColor: color.seed)
              : AppTheme.dark(seedColor: color.seed);
          final scheme = theme.colorScheme;
          final base = ColorScheme.fromSeed(
            seedColor: color.seed,
            brightness: brightness,
          );
          expect(scheme.primary, base.primary);
          expect(scheme.secondary, base.secondary);
          expect(
            scheme.surface,
            brightness == Brightness.dark
                ? AppTheme.darkSurface
                : AppTheme.lightSurface,
          );
          for (final pair in [
            (scheme.primary, scheme.onPrimary),
            (scheme.secondaryContainer, scheme.onSecondaryContainer),
            (scheme.surface, scheme.onSurface),
            (scheme.surfaceContainerHigh, scheme.onSurfaceVariant),
          ]) {
            expect(_contrast(pair.$1, pair.$2), greaterThanOrEqualTo(4.5));
          }
        });
      }
    }
    final variants = <String, ThemeData Function()>{
      'light': AppTheme.light,
      'dark': AppTheme.dark,
    };
    for (final variant in variants.entries) {
      test(
        '${variant.key} semantic text colors meet contrast requirements',
        () {
          final theme = variant.value();
          final colors = theme.colorScheme;
          final pairs = <(Color, Color)>[
            (colors.primary, colors.onPrimary),
            (colors.primaryContainer, colors.onPrimaryContainer),
            (colors.secondary, colors.onSecondary),
            (colors.secondaryContainer, colors.onSecondaryContainer),
            (colors.tertiaryContainer, colors.onTertiaryContainer),
            (colors.errorContainer, colors.onErrorContainer),
            (colors.surface, colors.onSurface),
            (colors.surface, colors.onSurfaceVariant),
            (colors.surfaceContainerHigh, colors.onSurfaceVariant),
            (colors.inverseSurface, colors.onInverseSurface),
          ];
          for (final pair in pairs) {
            expect(_contrast(pair.$1, pair.$2), greaterThanOrEqualTo(4.5));
          }
          expect(theme.useMaterial3, isTrue);
        },
      );

      test('${variant.key} navigation and touch targets use MD3 roles', () {
        final theme = variant.value();
        final colors = theme.colorScheme;
        expect(theme.navigationBarTheme.height, 80);
        expect(
          theme.navigationBarTheme.indicatorColor,
          colors.secondaryContainer,
        );
        expect(
          theme.navigationBarTheme.iconTheme!.resolve({
            WidgetState.selected,
          })!.color,
          colors.onSecondaryContainer,
        );
        expect(
          theme.navigationBarTheme.labelTextStyle!.resolve({})!.fontSize,
          theme.textTheme.labelMedium!.fontSize,
        );
        expect(
          theme.navigationBarTheme.iconTheme!.resolve({})!.color,
          colors.onSurfaceVariant,
        );
        expect(
          theme.navigationBarTheme.labelTextStyle!.resolve({
            WidgetState.selected,
          })!.color,
          colors.onSurface,
        );
        // M3 规范：按钮高 40dp，图标按钮 40dp，触控热区由
        // MaterialTapTargetSize.padded 扩展到 48dp。
        for (final style in [
          theme.filledButtonTheme.style!,
          theme.outlinedButtonTheme.style!,
          theme.textButtonTheme.style!,
        ]) {
          expect(style.minimumSize!.resolve({}), const Size(64, 40));
        }
        expect(
          theme.iconButtonTheme.style!.minimumSize!.resolve({}),
          const Size(40, 40),
        );
        expect(theme.visualDensity, VisualDensity.standard);
        expect(theme.materialTapTargetSize, MaterialTapTargetSize.padded);
        expect(theme.cardTheme.color, colors.surfaceContainerLow);
        expect(theme.cardTheme.elevation, 1);
        expect(
          (theme.cardTheme.shape! as RoundedRectangleBorder).borderRadius,
          BorderRadius.circular(AppTheme.radiusMedium),
        );
        expect(
          theme.snackBarTheme.contentTextStyle!.color,
          colors.onInverseSurface,
        );
        expect(
          (theme.snackBarTheme.shape! as RoundedRectangleBorder).borderRadius,
          BorderRadius.circular(AppTheme.radiusXSmall),
        );
      });

      test('${variant.key} follows the Material 3 shape scale', () {
        final theme = variant.value();
        expect(
          (theme.chipTheme.shape! as RoundedRectangleBorder).borderRadius,
          BorderRadius.circular(AppTheme.radiusSmall),
        );
        expect(
          theme.chipTheme.selectedColor,
          theme.colorScheme.secondaryContainer,
        );
        expect(
          (theme.dialogTheme.shape! as RoundedRectangleBorder).borderRadius,
          BorderRadius.circular(AppTheme.radiusXLarge),
        );
        final inputBorder =
            theme.inputDecorationTheme.focusedBorder! as UnderlineInputBorder;
        expect(
          inputBorder.borderRadius,
          const BorderRadius.vertical(top: Radius.circular(4)),
        );
        expect(inputBorder.borderSide.width, 2);
        expect(
          (theme.inputDecorationTheme.enabledBorder! as UnderlineInputBorder)
              .borderSide
              .width,
          1,
        );
        expect(
          (theme.popupMenuTheme.shape! as RoundedRectangleBorder).borderRadius,
          BorderRadius.circular(4),
        );
        expect(
          theme.filledButtonTheme.style!.shape!.resolve({}),
          const StadiumBorder(),
        );
        expect(
          (theme.bottomSheetTheme.shape! as RoundedRectangleBorder)
              .borderRadius,
          const BorderRadius.vertical(
            top: Radius.circular(AppTheme.radiusXLarge),
          ),
        );
      });

      test('${variant.key} progress indicators use the 2024 M3 appearance', () {
        final theme = variant.value();
        final progress = theme.progressIndicatorTheme;
        expect(progress.strokeWidth, 4);
        expect(progress.trackGap, 3);
        expect(progress.strokeCap, StrokeCap.round);
        expect(
          progress.strokeAlign,
          CircularProgressIndicator.strokeAlignInside,
        );
        // ignore: deprecated_member_use
        expect(progress.year2023, isFalse);
        expect(progress.circularTrackPadding, EdgeInsets.zero);
      });

      test('${variant.key} typography follows the MD3 type scale', () {
        final theme = variant.value();
        // M3 基线：display/headline/title/body 为 Regular，label 为 Medium。
        for (final style in [
          theme.textTheme.displayLarge!,
          theme.textTheme.headlineSmall!,
          theme.textTheme.titleLarge!,
          theme.textTheme.bodyLarge!,
        ]) {
          expect(style.fontWeight, FontWeight.w400);
        }
        for (final style in [
          theme.textTheme.labelLarge!,
          theme.textTheme.labelMedium!,
          theme.textTheme.labelSmall!,
        ]) {
          expect(style.fontWeight, FontWeight.w500);
        }
        expect(theme.textTheme.bodyLarge!.fontSize, 16);
        expect(theme.textTheme.titleLarge!.fontSize, 22);
        expect(theme.textTheme.labelLarge!.fontSize, 14);
      });
    }
  });
}
