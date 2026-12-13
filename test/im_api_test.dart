import 'package:doudou/services/douyin_im_api.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('会话列表请求使用 get_message_by_init 路由', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      return http.Response('', 500);
    });
    final api = DouyinWebApi(client: client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=abc; ttwid=tt');
    final im = DouyinImApi(api, client: client);

    await expectLater(
      im.loadConversations(maxPages: 1),
      throwsA(isA<DouyinImException>()),
    );
    final request = captured.single;
    expect(request.method, 'POST');
    expect(request.url.host, 'imapi.douyin.com');
    expect(request.url.path, '/v1/message/get_message_by_init');
    expect(request.headers['Cookie'], contains('sessionid=abc'));
  });
}
