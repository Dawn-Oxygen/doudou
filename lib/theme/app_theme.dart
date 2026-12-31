import 'package:flutter/material.dart';

/// 抖抖的 Material Design 3 主题。
///
/// 以品牌色为种子色生成完整色彩角色；排版、形状、组件状态严格遵循
/// Material 3 基线规范（type scale / shape scale / state layer），
/// 各页面只使用主题提供的语义角色，避免视觉漂移。
class AppTheme {
  const AppTheme._();

  static const seed = Color(0xFFFE2C55);
  static const accent = Color(0xFF25F4EE);
  static const like = Color(0xFFFE2C55);
  static const collect = Color(0xFFFFC24B);

  /// 内置中文字体；必须显式应用到合并后的 TextTheme，避免被 Roboto 覆盖。
  static const fontFamily = 'NotoSansSC';

  /// 品牌分层表面：深色为炭墨底，浅色为暖灰底 + 纯白卡片。
  static const lightSurface = Color(0xFFF2F2F7);
  static const darkSurface = Color(0xFF0D1110);

  /// Material 3 形状刻度：extra-small(4) / small(8) / medium(12)
  /// / large(16) / extra-large(28)。
  static const radiusXSmall = 4.0;
  static const radiusSmall = 8.0;
  static const radiusMedium = 12.0;
  static const radiusLarge = 16.0;
  static const radiusXLarge = 28.0;

  /// 胶囊 / 全圆角形状（M3 stadium shape）。
  static const radiusPill = 999.0;

  /// Material 3 间距刻度（4dp 基准网格）。
  static const spaceXs = 4.0;
  static const spaceSm = 8.0;
  static const spaceMd = 12.0;
  static const spaceLg = 16.0;
  static const spaceXl = 24.0;
  static const space2xl = 32.0;

  /// 视频/直播等媒体浮层统一使用的遮罩与前景色。
  static const transparent = Color(0x00000000);
  static const mediaSurface = Colors.black;
  static const overlayScrim = Color(0x8A000000);
  static const overlayScrimStrong = Color(0xD9000000);
  static const overlaySurface = Color(0x52000000);
  static const onOverlay = Colors.white;
  static const onOverlayVariant = Color(0xB3FFFFFF);
  static const onOverlayDisabled = Color(0x61FFFFFF);
  static const overlayOutline = Color(0x1FFFFFFF);

  static const fast = Duration(milliseconds: 160);
  static const normal = Duration(milliseconds: 260);
  static const slow = Duration(milliseconds: 420);

  static ThemeData light({Color seedColor = seed}) =>
      _build(Brightness.light, seedColor);

  static ThemeData dark({Color seedColor = seed}) =>
      _build(Brightness.dark, seedColor);

  /// 由种子色生成主题色板，并用影院级炭绿分层替换默认中性色
  /// （深色：深炭绿黑；浅色：暖灰底 + 纯白卡片）。
  static ColorScheme colorScheme(Color seedColor, Brightness brightness) {
    final base = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: brightness,
    );
    if (brightness == Brightness.dark) {
      return base.copyWith(
        surface: darkSurface,
        onSurface: const Color(0xFFF4F6F5),
        onSurfaceVariant: const Color(0xFFBFC8C4),
        surfaceContainerLowest: const Color(0xFF080B0A),
        surfaceContainerLow: const Color(0xFF141A17),
        surfaceContainer: const Color(0xFF191F1D),
        surfaceContainerHigh: const Color(0xFF232B28),
        surfaceContainerHighest: const Color(0xFF2E3833),
        surfaceDim: const Color(0xFF0A0E0C),
        surfaceBright: const Color(0xFF2E3833),
        outline: const Color(0xFF8A938F),
        outlineVariant: const Color(0xFF3A423D),
        inverseSurface: const Color(0xFFE3E8E5),
        onInverseSurface: const Color(0xFF121614),
      );
    }
    return base.copyWith(
      surface: lightSurface,
      onSurface: const Color(0xFF1C1C1E),
      onSurfaceVariant: const Color(0xFF55555A),
      surfaceContainerLowest: const Color(0xFFFFFFFF),
      surfaceContainerLow: const Color(0xFFFFFFFF),
      surfaceContainer: const Color(0xFFF2F3F5),
      surfaceContainerHigh: const Color(0xFFE7E8EC),
      surfaceContainerHighest: const Color(0xFFDDDFE4),
      surfaceDim: const Color(0xFFE3E3E8),
      surfaceBright: const Color(0xFFFFFFFF),
      outline: const Color(0xFF8A8A8E),
      outlineVariant: const Color(0xFFD8D9DE),
      inverseSurface: const Color(0xFF2C2C2E),
      onInverseSurface: const Color(0xFFF2F2F7),
    );
  }

  static ThemeData _build(Brightness brightness, Color seedColor) {
    final scheme = colorScheme(seedColor, brightness);
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: fontFamily,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      splashFactory: InkSparkle.splashFactory,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.macOS: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
        },
      ),
    );
    final text = _textTheme(base.textTheme, scheme);
    final shapeSmall = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusSmall),
    );
    final shapeMedium = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusMedium),
    );
    final shapeXLarge = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusXLarge),
    );
    final pill = const StadiumBorder();

    return base.copyWith(
      textTheme: text,
      primaryTextTheme: _textTheme(
        base.primaryTextTheme,
        scheme,
      ).apply(bodyColor: scheme.onPrimary, displayColor: scheme.onPrimary),
      iconTheme: IconThemeData(size: 24, color: scheme.onSurfaceVariant),
      scaffoldBackgroundColor: scheme.surface,
      canvasColor: scheme.surface,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        // M3 小号顶栏滚动后使用 level 3 的表面色调抬升。
        scrolledUnderElevation: 3,
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: scheme.surfaceTint,
        titleTextStyle: text.titleLarge,
        toolbarHeight: 64,
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 80,
        elevation: 0,
        backgroundColor: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        // M3 导航栏：选中指示器为 secondary container，
        // 图标落在 on-secondary-container，标签使用 on-surface。
        indicatorColor: scheme.secondaryContainer,
        indicatorShape: pill,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 24,
            color: states.contains(WidgetState.selected)
                ? scheme.onSecondaryContainer
                : scheme.onSurfaceVariant,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => text.labelMedium!.copyWith(
            color: states.contains(WidgetState.selected)
                ? scheme.onSurface
                : scheme.onSurfaceVariant,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: scheme.surface,
        elevation: 0,
        indicatorColor: scheme.secondaryContainer,
        indicatorShape: pill,
        selectedIconTheme: IconThemeData(color: scheme.onSecondaryContainer),
        unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
        selectedLabelTextStyle: text.labelMedium?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w500,
        ),
        unselectedLabelTextStyle: text.labelMedium?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
      // M3 elevated card：surface container low + level 1 阴影。
      cardTheme: CardThemeData(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        color: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 1,
        shape: shapeMedium,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        space: 1,
        thickness: 1,
      ),
      // M3 filter/choice chip：8dp 圆角，选中态用 secondary container。
      chipTheme: ChipThemeData(
        shape: shapeSmall,
        labelStyle: text.labelLarge,
        backgroundColor: scheme.surfaceContainerLow,
        selectedColor: scheme.secondaryContainer,
        secondaryLabelStyle: text.labelLarge?.copyWith(
          color: scheme.onSecondaryContainer,
          fontWeight: FontWeight.w500,
        ),
        checkmarkColor: scheme.onSecondaryContainer,
        side: BorderSide(color: scheme.outlineVariant),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        showCheckmark: true,
      ),
      // M3 search bar：56dp 高、全圆角、surface container high。
      searchBarTheme: SearchBarThemeData(
        constraints: const BoxConstraints(minHeight: 56),
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 16),
        ),
        textStyle: WidgetStatePropertyAll(text.bodyLarge),
        hintStyle: WidgetStatePropertyAll(
          text.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusXLarge),
          ),
        ),
      ),
      // M3 filled text field：顶部 4dp 圆角、surface container highest 填充，
      // 底部 1dp 激活指示线（聚焦时 2dp primary），错误态使用 error 角色。
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest,
        border: const UnderlineInputBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(radiusXSmall),
          ),
        ),
        enabledBorder: UnderlineInputBorder(
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(radiusXSmall),
          ),
          borderSide: BorderSide(color: scheme.onSurfaceVariant),
        ),
        disabledBorder: UnderlineInputBorder(
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(radiusXSmall),
          ),
          borderSide: BorderSide(
            color: scheme.onSurface.withValues(alpha: .38),
          ),
        ),
        focusedBorder: UnderlineInputBorder(
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(radiusXSmall),
          ),
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
        errorBorder: UnderlineInputBorder(
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(radiusXSmall),
          ),
          borderSide: BorderSide(color: scheme.error),
        ),
        focusedErrorBorder: UnderlineInputBorder(
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(radiusXSmall),
          ),
          borderSide: BorderSide(color: scheme.error, width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        hintStyle: text.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
        labelStyle: text.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
        floatingLabelStyle: text.labelMedium?.copyWith(color: scheme.primary),
        helperStyle: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        errorStyle: text.bodySmall?.copyWith(color: scheme.error),
        prefixIconColor: scheme.onSurfaceVariant,
        suffixIconColor: scheme.onSurfaceVariant,
      ),
      // M3 按钮：40dp 高，全圆角，label large(500)；
      // 通过 MaterialTapTargetSize.padded 保证 48dp 触控热区。
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 40),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          shape: pill,
          elevation: 0,
          textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w500),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 40),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          shape: pill,
          side: BorderSide(color: scheme.outline),
          textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w500),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(64, 40),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: pill,
          textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w500),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(40, 40),
          shape: const CircleBorder(),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(48, 40)),
          shape: const WidgetStatePropertyAll(StadiumBorder()),
          side: WidgetStatePropertyAll(BorderSide(color: scheme.outline)),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? scheme.secondaryContainer
                : Colors.transparent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? scheme.onSecondaryContainer
                : scheme.onSurfaceVariant,
          ),
          textStyle: WidgetStatePropertyAll(
            text.labelLarge?.copyWith(fontWeight: FontWeight.w500),
          ),
        ),
      ),
      listTileTheme: ListTileThemeData(
        shape: shapeMedium,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        iconColor: scheme.onSurfaceVariant,
        titleTextStyle: text.bodyLarge,
        subtitleTextStyle: text.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant,
          height: 1.4,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: shapeXLarge,
        titleTextStyle: text.headlineSmall,
        contentTextStyle: text.bodyMedium?.copyWith(height: 1.55),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        showDragHandle: true,
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(radiusXLarge),
          ),
        ),
        dragHandleColor: scheme.onSurfaceVariant,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        showCloseIcon: true,
        closeIconColor: scheme.onInverseSurface,
        backgroundColor: scheme.inverseSurface,
        elevation: 3,
        contentTextStyle: text.bodyMedium?.copyWith(
          color: scheme.onInverseSurface,
        ),
        // M3 snackbar 使用 4dp 圆角。
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusXSmall),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusXSmall),
        ),
        textStyle: text.labelLarge,
        elevation: 3,
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainer),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radiusXSmall),
            ),
          ),
          elevation: const WidgetStatePropertyAll(3),
        ),
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        textStyle: text.labelLarge,
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainer),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radiusXSmall),
            ),
          ),
          elevation: const WidgetStatePropertyAll(3),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: scheme.primary,
        unselectedLabelColor: scheme.onSurfaceVariant,
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: scheme.outlineVariant,
        labelStyle: text.titleSmall?.copyWith(fontWeight: FontWeight.w500),
        unselectedLabelStyle: text.titleSmall?.copyWith(
          fontWeight: FontWeight.w500,
        ),
        indicator: UnderlineTabIndicator(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
          borderSide: BorderSide(color: scheme.primary, width: 3),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearMinHeight: 4,
        linearTrackColor: scheme.surfaceContainerHighest,
        // M3 2024 外观：圆角端点、轨道缺口、由外向内描边。
        // ignore: deprecated_member_use
        year2023: false,
        strokeWidth: 4,
        strokeAlign: CircularProgressIndicator.strokeAlignInside,
        strokeCap: StrokeCap.round,
        trackGap: 3,
        circularTrackPadding: EdgeInsets.zero,
      ),
      // M3 slider：4dp 圆角轨道、10dp 滑块与 20dp 状态层。
      sliderTheme: SliderThemeData(
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.surfaceContainerHighest,
        secondaryActiveTrackColor: scheme.primary.withValues(alpha: .5),
        thumbColor: scheme.primary,
        overlayColor: scheme.primary.withValues(alpha: .12),
        trackHeight: 4,
        trackShape: const RoundedRectSliderTrackShape(),
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 10,
          elevation: 0,
          pressedElevation: 0,
        ),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(radiusXSmall),
        ),
        textStyle: text.bodySmall?.copyWith(color: scheme.onInverseSurface),
        waitDuration: const Duration(milliseconds: 500),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
        ),
      ),
      badgeTheme: BadgeThemeData(
        backgroundColor: scheme.error,
        textColor: scheme.onError,
        textStyle: text.labelSmall,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primaryContainer,
        foregroundColor: scheme.onPrimaryContainer,
        elevation: 3,
        focusElevation: 4,
        hoverElevation: 4,
        highlightElevation: 3,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLarge),
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: scheme.primary,
        selectionColor: scheme.primary.withValues(alpha: .3),
        selectionHandleColor: scheme.primary,
      ),
      bottomAppBarTheme: BottomAppBarThemeData(
        color: scheme.surfaceContainer,
        elevation: 3,
        height: 80,
        surfaceTintColor: Colors.transparent,
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 1,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.horizontal(
            right: Radius.circular(radiusLarge),
          ),
        ),
      ),
      expansionTileTheme: ExpansionTileThemeData(
        textColor: scheme.onSurface,
        collapsedTextColor: scheme.onSurface,
        iconColor: scheme.onSurfaceVariant,
        collapsedIconColor: scheme.onSurfaceVariant,
        backgroundColor: scheme.surface,
        collapsedBackgroundColor: scheme.surface,
      ),
    );
  }

  /// Material 3 基线排版：字号与字重沿用官方 type scale
  /// （display/headline/title/body 为 Regular，label 为 Medium），
  /// 强调依靠字号与语义色，而不是加粗。
  static TextTheme _textTheme(TextTheme base, ColorScheme scheme) {
    // ThemeData 的 textTheme 只带颜色，几何尺寸由 Typography 提供；
    // 这里先合并 M3 基线字号，保证主题自身就是完整可用的排版系统。
    final resolved = Typography.material2021().englishLike
        .merge(base)
        .apply(fontFamily: fontFamily);

    TextStyle? style(TextStyle? source, {required FontWeight weight}) =>
        source?.copyWith(color: scheme.onSurface, fontWeight: weight);

    return resolved.copyWith(
      displayLarge: style(resolved.displayLarge, weight: FontWeight.w400),
      displayMedium: style(resolved.displayMedium, weight: FontWeight.w400),
      displaySmall: style(resolved.displaySmall, weight: FontWeight.w400),
      headlineLarge: style(resolved.headlineLarge, weight: FontWeight.w400),
      headlineMedium: style(resolved.headlineMedium, weight: FontWeight.w400),
      headlineSmall: style(resolved.headlineSmall, weight: FontWeight.w400),
      titleLarge: style(resolved.titleLarge, weight: FontWeight.w400),
      titleMedium: style(resolved.titleMedium, weight: FontWeight.w500),
      titleSmall: style(resolved.titleSmall, weight: FontWeight.w500),
      bodyLarge: style(resolved.bodyLarge, weight: FontWeight.w400),
      bodyMedium: style(resolved.bodyMedium, weight: FontWeight.w400),
      bodySmall: style(resolved.bodySmall, weight: FontWeight.w400),
      labelLarge: style(resolved.labelLarge, weight: FontWeight.w500),
      labelMedium: style(resolved.labelMedium, weight: FontWeight.w500),
      labelSmall: style(resolved.labelSmall, weight: FontWeight.w500),
    );
  }
}
