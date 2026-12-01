import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';

import 'package:voxnica/api/api_client.dart';
import 'package:voxnica/state/app_settings.dart';
import 'package:voxnica/state/voice_controller.dart';

void main() {
  const speakers = MediaDevice('speakers', 'Динамики', 'audiooutput', 'g1');
  const monitor = MediaDevice('monitor', 'Монитор', 'audiooutput', 'g2');
  const headset = MediaDevice('headset', 'Наушники', 'audiooutput', 'g3');

  test('выбор вывода: настройки важнее текущего и системного', () {
    final picked = VoiceController.pickOutputDevice(
      outputs: const [speakers, monitor, headset],
      preferredId: 'headset',
      currentId: 'monitor',
      systemId: 'speakers',
    );
    expect(picked?.deviceId, 'headset');
  });

  test('выбор вывода: если сохранённое устройство исчезло — текущее', () {
    final picked = VoiceController.pickOutputDevice(
      outputs: const [speakers, monitor],
      preferredId: 'headset',
      currentId: 'monitor',
      systemId: 'speakers',
    );
    expect(picked?.deviceId, 'monitor');
  });

  test('выбор вывода: если нет сохранённого и текущего — системное', () {
    final picked = VoiceController.pickOutputDevice(
      outputs: const [speakers, monitor],
      preferredId: 'headset',
      currentId: 'missing',
      systemId: 'speakers',
    );
    expect(picked?.deviceId, 'speakers');
  });

  test('выбор вывода: если ничего не совпало — первое', () {
    final picked = VoiceController.pickOutputDevice(
      outputs: const [speakers, monitor],
      preferredId: 'headset',
      currentId: 'missing',
      systemId: 'missing',
    );
    expect(picked?.deviceId, 'speakers');
  });

  test('mute не останавливает захват микрофона (P-71)', () {
    final controller = VoiceController(
      ApiClient(baseUrl: 'http://127.0.0.1:1'),
      AppSettings(namespace: 'test'),
    );
    addTearDown(controller.dispose);

    expect(controller.captureOptionsForTest.stopAudioCaptureOnMute, isFalse);
  });

  test('системный mute и нулевая громкость останавливают удалённый звук', () {
    expect(
      VoiceController.shouldMuteSystemAudio(muted: true, volume: 1),
      isTrue,
    );
    expect(
      VoiceController.shouldMuteSystemAudio(muted: false, volume: 0),
      isTrue,
    );
    expect(
      VoiceController.shouldMuteSystemAudio(muted: false, volume: 0.001),
      isTrue,
    );
    expect(
      VoiceController.shouldMuteSystemAudio(muted: false, volume: 0.002),
      isFalse,
    );
    expect(
      VoiceController.shouldMuteSystemAudio(muted: false, volume: 1),
      isFalse,
    );
  });

  test('Android mute: silent, voice/music 0 и stream mute', () {
    bool muted({
      int ringer = 2,
      int voiceVolume = 5,
      bool voiceMuted = false,
      int musicVolume = 5,
      bool musicMuted = false,
    }) => VoiceController.shouldMuteAndroidAudio(
      ringer: ringer,
      voiceVolume: voiceVolume,
      voiceMuted: voiceMuted,
      musicVolume: musicVolume,
      musicMuted: musicMuted,
    );

    expect(muted(), isFalse);
    expect(muted(ringer: 0), isTrue);
    expect(muted(voiceVolume: 0), isTrue);
    expect(muted(voiceMuted: true), isTrue);
    expect(muted(musicVolume: 0), isTrue);
    expect(muted(musicMuted: true), isTrue);
  });
}
