import 'package:doudou/services/cookie_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('extractCookie', () {
    test('纯 Cookie 字符串保留全部键值', () {
      expect(
        extractCookie('sessionid=abc123; ttwid=tt; odin_tt=odin'),
        'sessionid=abc123; ttwid=tt; odin_tt=odin',
      );
    });

    test('Cookie 请求头前缀会被剥离', () {
      expect(
        extractCookie('Cookie: sessionid=abc; ttwid=tt'),
        'sessionid=abc; ttwid=tt',
      );
    });

    test('多行请求头只取 cookie 行', () {
      const raw = '''
accept: */*
cookie: sessionid=abc; ttwid=tt; msToken=ms
user-agent: Mozilla/5.0
''';
      expect(extractCookie(raw), 'sessionid=abc; ttwid=tt; msToken=ms');
    });

    test('cURL 命令中的 cookie 头', () {
      const raw =
          "curl 'https://www.douyin.com/aweme/v1/web/tab/feed/' \\\n"
          "  -H 'accept: */*' \\\n"
          "  -H 'cookie: sessionid=abc; ttwid=tt' \\\n"
          "  -H 'user-agent: Chrome'";
      expect(extractCookie(raw), 'sessionid=abc; ttwid=tt');
    });

    test('cURL 的 --cookie 与 -b 参数', () {
      expect(
        extractCookie("curl x --cookie 'sessionid=abc; ttwid=tt'"),
        'sessionid=abc; ttwid=tt',
      );
      expect(extractCookie("curl x -b 'sessionid=abc'"), 'sessionid=abc');
    });

    test('Application 表格的制表符行', () {
      const raw =
          'sessionid\tabc123\t.douyin.com\t/\n ttwid\ttt\t.douyin.com\t/';
      expect(extractCookie(raw), 'sessionid=abc123; ttwid=tt');
    });

    test('丢弃 Cookie 属性并去重', () {
      expect(
        extractCookie(
          'sessionid=abc; Path=/; Domain=.douyin.com; sessionid=xyz',
        ),
        'sessionid=abc',
      );
    });

    test('带引号的内容会去掉外层引号', () {
      expect(
        extractCookie('"sessionid=abc; ttwid=tt"'),
        'sessionid=abc; ttwid=tt',
      );
    });

    test('值中的等号会保留', () {
      expect(
        extractCookie('sessionid=abc==; ttwid=tt'),
        'sessionid=abc==; ttwid=tt',
      );
    });

    test('Cookie 插件导出的 JSON 数组', () {
      const raw = '''
[
  {"domain": ".douyin.com", "name": "sessionid", "value": "abc123", "path": "/"},
  {"domain": ".douyin.com", "name": "ttwid", "value": "tt", "path": "/"},
  {"domain": ".douyin.com", "name": "", "value": "junk", "path": "/"}
]
''';
      expect(extractCookie(raw), 'sessionid=abc123; ttwid=tt');
    });

    test('JSON 名称到值的映射与 Playwright cookies', () {
      expect(
        extractCookie('{"sessionid": "abc", "ttwid": "tt"}'),
        'sessionid=abc; ttwid=tt',
      );
      expect(
        extractCookie('{"cookies":[{"name":"sessionid","value":"abc"}]}'),
        'sessionid=abc',
      );
    });

    test('无法解析成 Cookie 的 JSON 返回 null', () {
      expect(extractCookie('["a", "b"]'), isNull);
      expect(extractCookie('{"foo": 1, "bar": true}'), isNull);
    });

    test('无法识别时返回 null', () {
      expect(extractCookie(''), isNull);
      expect(extractCookie('   '), isNull);
      expect(extractCookie('https://www.douyin.com/video/123'), isNull);
      expect(extractCookie('hello world'), isNull);
    });
  });
}
