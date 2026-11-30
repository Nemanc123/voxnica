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
}
