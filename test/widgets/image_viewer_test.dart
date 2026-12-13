import 'package:doudou/widgets/image_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('全屏预览展示页码并可关闭', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showImageViewer(context, const [
                'https://example.com/a.png',
                'https://example.com/b.png',
              ]),
              child: const Text('打开图片'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开图片'));
    await tester.pumpAndSettle();

    expect(find.byType(ImageViewerScreen), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerScreen), findsNothing);
  });

  testWidgets('空图片列表不打开预览', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showImageViewer(context, const []),
              child: const Text('打开图片'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开图片'));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerScreen), findsNothing);
  });
}
