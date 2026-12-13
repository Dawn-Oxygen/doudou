import 'package:doudou/models/danmaku.dart';
import 'package:doudou/widgets/danmaku_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const items = [
    Danmaku(id: '1', text: '第一条弹幕', offsetTime: 0),
    Danmaku(id: '2', text: '第二条弹幕', offsetTime: 1000),
    Danmaku(id: '3', text: '未来的弹幕', offsetTime: 9000),
    Danmaku(id: '4', text: '很早的弹幕', offsetTime: 0),
  ];

  Future<void> pumpAt(WidgetTester tester, int positionMs) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [DanmakuOverlay(items: items, positionMs: positionMs)],
          ),
        ),
      ),
    );
    // 推进时钟，让浮层内部的 50ms 定时器完成一次刷新。
    await tester.pump(const Duration(milliseconds: 60));
  }

  testWidgets('播放到对应进度时显示弹幕', (tester) async {
    await pumpAt(tester, 500);
    expect(find.text('第一条弹幕'), findsOneWidget);
    expect(find.text('很早的弹幕'), findsOneWidget);
    // 尚未到出现时间的弹幕不应显示。
    expect(find.text('未来的弹幕'), findsNothing);
  });

  testWidgets('弹幕随进度横向滚动', (tester) async {
    await pumpAt(tester, 500);
    final before = tester.getTopLeft(find.text('第一条弹幕')).dx;
    await pumpAt(tester, 2500);
    final after = tester.getTopLeft(find.text('第一条弹幕')).dx;
    expect(after, lessThan(before), reason: '弹幕应向左滚动');
  });

  testWidgets('超过显示窗口后弹幕消失', (tester) async {
    await pumpAt(tester, 500);
    expect(find.text('第一条弹幕'), findsOneWidget);
    // 窗口为 5200ms，远超后应被过滤掉。
    await pumpAt(tester, 8000);
    expect(find.text('第一条弹幕'), findsNothing);
    expect(find.text('第二条弹幕'), findsNothing);
  });

  testWidgets('关闭开关后不显示任何弹幕', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DanmakuOverlay(items: items, positionMs: 500, enabled: false),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('第一条弹幕'), findsNothing);
  });

  testWidgets('空弹幕列表不渲染内容', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: DanmakuOverlay(items: [], positionMs: 500)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byType(Text), findsNothing);
  });
}
