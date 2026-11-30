import 'package:flutter_test/flutter_test.dart';

import 'package:voxnica/state/voice_controller.dart';

void main() {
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
