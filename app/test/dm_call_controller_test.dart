import 'package:flutter_test/flutter_test.dart';

import 'package:voxnica/api/api_client.dart';
import 'package:voxnica/api/models.dart';
import 'package:voxnica/state/app_controller.dart';
import 'package:voxnica/state/app_settings.dart';
import 'package:voxnica/state/voice_controller.dart';

/// Голос без LiveKit: join всегда завершается ошибкой.
class _FailingVoice extends VoiceController {
  _FailingVoice(super.api, super.settings);

  bool _connected = false;
  String? _error;

  @override
  bool get connected => _connected;

  @override
  String? get error => _error;

  @override
  Future<void> join(String channelId) async {
    _connected = false;
    _error = 'Не удалось подключиться: тестовая ошибка';
    notifyListeners();
  }

  @override
  Future<void> leave() async {
    _connected = false;
    _error = null;
    notifyListeners();
  }
}

class _CallController extends AppController {
  _CallController({required this.fakeVoice});

  final VoiceController fakeVoice;

  @override
  VoiceController get voice => fakeVoice;
}

void main() {
  const channel = Channel(id: 'dm-1', name: 'Тест', type: 'dm');

  test(
    'ошибка startDmCall попадает в callNotice и снимается leaveVoice',
    () async {
      final api = ApiClient(baseUrl: 'http://127.0.0.1:1');
      final settings = AppSettings(namespace: 'test');
      final voice = _FailingVoice(api, settings);
      final controller = _CallController(fakeVoice: voice);
      addTearDown(controller.dispose);

      await controller.startDmCall(channel);

      expect(controller.callNotice, contains('Не удалось подключиться'));

      await controller.leaveVoice();

      expect(controller.callNotice, isNull);
    },
  );
}
