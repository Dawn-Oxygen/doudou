import 'package:cached_network_image/cached_network_image.dart';
import 'package:doudou/services/avatar_cache.dart';
import 'package:doudou/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('头像使用独立的本地缓存和稳定的缓存键', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: NetworkAvatar(
          url:
              'https://p3-pc.douyinpic.com/aweme/100x100/u1.jpeg'
              '?from=2956013662',
        ),
      ),
    );

    final image = tester.widget<CachedNetworkImage>(
      find.byType(CachedNetworkImage),
    );
    expect(image.cacheManager, AvatarCache.instance);
    expect(image.cacheKey, 'avatar:/aweme/100x100/u1.jpeg');

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
