// Гонки клиента: поздние ответы не должны перезаписывать новый канал
// или новый сервер. Регрессии из полного ревью (Phase 3).

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:voxnica/api/api_client.dart';
import 'package:voxnica/api/models.dart';
import 'package:voxnica/api/session_store.dart';
import 'package:voxnica/state/app_controller.dart';

Future<ApiClient> buildClient({
  required Future<http.Response> Function(http.Request) handler,
}) async {
  final store = SessionStore.memory();
  await store.save(
    const AuthSession(
      user: User(id: 'me', username: 'me'),
      accessToken: 'token',
      refreshToken: 'refresh',
    ),
  );

  final client = ApiClient(
    baseUrl: 'https://example.test/api/v1',
    client: MockClient(handler),
    store: store,
  );
  await client.restore();
  return client;
}

String messageJson({
  required String id,
  required int seq,
  required String channelId,
  required String content,
}) =>
    '{"messages":[{"id":"$id","seq":$seq,"channel_id":"$channelId",'
    '"author_id":"u1","content":"$content","created_at":"2026-01-01T00:00:00Z"}]}';

void main() {
  test('поздний ответ старого канала не затирает новый', () async {
    final old = Completer<http.Response>();

    final api = await buildClient(
      handler: (request) async {
        final path = request.url.path;
        if (path == '/api/v1/channels/c1/messages') return old.future;
        if (path == '/api/v1/channels/c2/messages') {
          return http.Response(
            messageJson(id: 'm2', seq: 2, channelId: 'c2', content: 'new'),
            200,
          );
        }
        if (path.endsWith('/viewers')) {
          return http.Response('{"members":[]}', 200);
        }
        throw StateError('неожиданный запрос: ${request.method} $path');
      },
    );
    final controller = AppController(api: api);
    addTearDown(controller.dispose);

    final first = controller.selectChannel(
      const Channel(id: 'c1', name: 'one', type: 'text'),
    );
    await Future<void>.delayed(Duration.zero);

    await controller.selectChannel(
      const Channel(id: 'c2', name: 'two', type: 'text'),
    );
    expect(controller.messages.single.content, 'new');

    old.complete(
      http.Response(
        messageJson(id: 'm1', seq: 1, channelId: 'c1', content: 'old'),
        200,
      ),
    );
    await first;
    await Future<void>.delayed(Duration.zero);

    expect(
      controller.messages.single.content,
      'new',
      reason: 'ответ c1 не должен попасть в ленту c2',
    );
  });

  test('поздний detail старого сервера не переключает каналы', () async {
    final old = Completer<http.Response>();

    final api = await buildClient(
      handler: (request) async {
        final path = request.url.path;
        if (path == '/api/v1/guilds/g1') return old.future;
        if (path == '/api/v1/guilds/g2') {
          return http.Response(
            '{"guild":{"id":"g2","name":"Two"},'
            '"channels":[{"id":"c2","name":"two","type":"text"}]}',
            200,
          );
        }
        if (path.endsWith('/members')) {
          return http.Response('{"members":[]}', 200);
        }
        if (path.endsWith('/messages')) {
          return http.Response('{"messages":[]}', 200);
        }
        if (path.endsWith('/viewers')) {
          return http.Response('{"members":[]}', 200);
        }
        if (path.endsWith('/presence')) {
          return http.Response('{"online":[]}', 200);
        }
        throw StateError('неожиданный запрос: ${request.method} $path');
      },
    );
    final controller = AppController(api: api);
    addTearDown(controller.dispose);

    final first = controller.selectGuild(const Guild(id: 'g1', name: 'One'));
    await Future<void>.delayed(Duration.zero);

    await controller.selectGuild(const Guild(id: 'g2', name: 'Two'));
    expect(controller.guild?.id, 'g2');

    old.complete(
      http.Response(
        '{"guild":{"id":"g1","name":"One"},'
        '"channels":[{"id":"c1","name":"one","type":"text"}]}',
        200,
      ),
    );
    await first;
    await Future<void>.delayed(Duration.zero);

    expect(
      controller.guild?.id,
      'g2',
      reason: 'поздний detail g1 не должен вернуть старый сервер',
    );
    expect(controller.channels.single.id, 'c2');
  });
}
