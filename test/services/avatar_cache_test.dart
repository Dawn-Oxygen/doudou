import 'package:doudou/services/avatar_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('$AvatarCache', () {
    test('忽略 CDN 主机与过期签名，同一头像复用缓存键', () {
      const first =
          'https://p3-pc.douyinpic.com/aweme/100x100/u1.jpeg'
          '?from=1&x-expires=100&x-signature=abc';
      const second =
          'https://p9-pc.douyinpic.com/aweme/100x100/u1.jpeg'
          '?from=2&x-expires=200&x-signature=def';
      expect(AvatarCache.keyFor(first), 'avatar:/aweme/100x100/u1.jpeg');
      expect(AvatarCache.keyFor(second), AvatarCache.keyFor(first));
    });

    test('不同头像与重试使用不同缓存键', () {
      expect(
        AvatarCache.keyFor('https://p3-pc.douyinpic.com/aweme/u1.jpeg'),
        isNot(AvatarCache.keyFor('https://p3-pc.douyinpic.com/aweme/u2.jpeg')),
      );
      expect(
        AvatarCache.keyFor(
          'https://p3-pc.douyinpic.com/aweme/u1.jpeg',
          attempt: 1,
        ),
        'avatar:/aweme/u1.jpeg#1',
      );
    });

    test('空地址保留可预测的缓存键', () {
      expect(AvatarCache.keyFor(''), 'avatar:');
    });
  });
}
