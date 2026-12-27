import 'package:doudou/services/douyin_signature.dart';
import 'package:flutter_test/flutter_test.dart';

/// 向量由同版本 JS 实现在固定 Math.random / Date.now 下生成，
/// 用于保证 Dart 移植与线上签名逐字节一致。
void main() {
  const ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36';
  const query =
      'device_platform=webapp&aid=6383&channel=channel_pc_web&count=10'
      '&aweme_id=7372484719360687401&msToken=abcDEF1234567890';
  const expectedDetail =
      'E7mhBmg6mEVsDDWv5VOLfY3q6Ae3YmT60trEMD2f-nVRfL39HMYD9exo/1JvxY8jF4/'
      'JIeYjy4hbT3ohrQ2y8qwf9W0L/25gsDSkKl12so0j53inCLf/E0iE5hsAtFH8svr4'
      'iKi8owICSYyhldAJ5kIlO62-zo0/9lL=';
  const expectedReply =
      'E7mhBmg6mEVsDDWv5VOLfY3q6Ae3YmU60trEMD2f-nfjfL39HMYD9exE/1JvxY8jF4/'
      'JIeYjy4hbT3ohrQ2y8qwf9W0L/25gsDSkKl12so0j53inCLf/E0iE5hsAtFH8svr4'
      'iKi8owICSYyhldAJ5kIlO62-zo0/9XY=';

  DouyinSigner signer() {
    const values = [0.123456789, 0.987654321, 0.5];
    var index = 0;
    return DouyinSigner(
      random: () => values[index++ % values.length],
      clock: () => 1793923200000,
    );
  }

  test('signDetail 与 JS 实现输出一致', () {
    final result = signer().signDetail(query, ua);
    expect(result.length, 164);
    expect(result, expectedDetail);
  });

  test('signReply 与 JS 实现输出一致', () {
    final result = signer().signReply(query, ua);
    expect(result.length, 164);
    expect(result, expectedReply);
  });

  test('signRequest 与 MyDouyin a_bogus 实现逐字节一致（含表单 body）', () {
    const seq = [123, 456, 789, 321, 654, 987, 111, 222, 333, 444];
    var index = 0;
    int nextInt(int max) => seq[(index++) % seq.length] % max;
    const webUa =
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';
    const expected =
        'x705kwUJm2AjCd/tmCbDSHplrCjArTWyn0TKRxpPePYNLX0TyYNHsq72bKF64dmsvmp'
        'ih917BDUFbxjPp4UcsKHpumkkuQ7W14VA98fLhqqmTFvQENjsewvzKwMN0b4q-5'
        'VJiAR68UJogjnAhHQ8/QA9SKLKQb8BFpxykMTcE9BXZzyAL3nHPdtpKh4q';
    final result = signer().signRequest(
      'a=1&b=2',
      'x=3&y=4',
      webUa,
      now: 1793923200000,
      nextInt: nextInt,
    );
    expect(result, expected);
    expect(result.length, 188);

    index = 0;
    final withoutBody = signer().signRequest(
      'a=1&b=2',
      '',
      webUa,
      now: 1793923200000,
      nextInt: nextInt,
    );
    expect(withoutBody, isNot(result));
    expect(withoutBody.length, 188);
  });
}
