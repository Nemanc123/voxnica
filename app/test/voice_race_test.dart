// Гонка входа в голосовой канал: leave во время voiceJoin не должен
// оставить подключённую комнату (Phase 3).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:voxnica/api/api_client.dart';
import 'package:voxnica/api/models.dart';
import 'package:voxnica/api/session_store.dart';
import 'package:voxnica/state/app_settings.dart';
import 'package:voxnica/state/voice_controller.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('leave во время voiceJoin не оставляет комнату', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    final joinStarted = Completer<void>();
    final joinResult = Completer<http.Response>();

    final api = await buildClient(
      handler: (request) async {
        if (request.url.path == '/api/v1/channels/c1/voice/join') {
          if (!joinStarted.isCompleted) joinStarted.complete();
          return joinResult.future;
        }
        throw StateError(
          'неожиданный запрос: ${request.method} ${request.url}',
        );
      },
    );
    final voice = VoiceController(api, AppSettings());
    addTearDown(voice.dispose);

    final join = voice.join('c1');
    await joinStarted.future;
    expect(voice.connecting, isTrue);
    expect(voice.channelId, 'c1');

    await voice.leave();
    expect(voice.channelId, isNull);

    joinResult.complete(
      http.Response(
        '{"token":"t","url":"wss://example.test","room":"r",'
        '"can_publish":false,"can_speak":false,'
        '"can_video":false,"can_screen_share":false}',
        200,
      ),
    );
    await join;

    expect(voice.connected, isFalse);
    expect(voice.channelId, isNull);
    expect(voice.connecting, isFalse);
  });
}
