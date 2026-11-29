import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:voxnica/api/api_client.dart';
import 'package:voxnica/api/models.dart';
import 'package:voxnica/screens/home_screen.dart';
import 'package:voxnica/state/app_controller.dart';
import 'package:voxnica/state/app_settings.dart';
import 'package:voxnica/state/voice_controller.dart';
import 'package:voxnica/theme.dart';

/// Голосовое состояние без LiveKit: комната «подключена», участники заданы.
class _FakeVoice extends VoiceController {
  _FakeVoice(
    super.api,
    super.settings, {
    required this.channelId,
    required this.participants,
    required this.speakingId,
  });

  @override
  final String? channelId;

  @override
  final List<VoiceParticipant> participants;

  final String speakingId;
  bool _micEnabled = true;

  @override
  bool get connected => true;

  @override
  bool get micEnabled => _micEnabled;

  @override
  bool get deafened => false;

  @override
  bool get cameraEnabled => false;

  @override
  bool get screenSharing => false;

  @override
  List<VideoTile> get cameraTiles => const [];

  @override
  List<VideoTile> get screenShareTiles => const [];

  @override
  bool isSpeaking(String userId) => userId == speakingId;

  @override
  Future<void> toggleMicrophone() async {
    _micEnabled = !_micEnabled;
    notifyListeners();
  }
}

/// Контроллер без сети: только состояние, нужное панели диалога.
class _DmCallController extends AppController {
  _DmCallController({
    required this.dmChannel,
    required this.textChannel,
    required this.fakeVoice,
  });

  final DmChannel dmChannel;
  final Channel textChannel;
  final VoiceController fakeVoice;

  @override
  VoiceController get voice => fakeVoice;

  @override
  DmChannel? get dm => dmChannel;

  @override
  List<DmChannel> get dms => [dmChannel];

  @override
  Channel? get channel => textChannel;

  @override
  User? get user => const User(id: 'me', username: 'Я');

  @override
  List<Message> get messages => const [];

  @override
  bool get loadingMessages => false;

  @override
  bool get hasMore => false;
}

void main() {
  const dm = DmChannel(
    id: 'dm-1',
    type: 'dm',
    name: 'Аня',
    recipients: [
      DmParticipant(userId: 'me', username: 'Я'),
      DmParticipant(userId: 'friend', username: 'Аня'),
    ],
  );
  const dmChannel = Channel(id: 'dm-1', name: 'Аня', type: 'dm');

  Future<_DmCallController> pumpCallPane(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final api = ApiClient(baseUrl: 'http://127.0.0.1:1');
    final settings = AppSettings(namespace: 'test');
    final voice = _FakeVoice(
      api,
      settings,
      channelId: dm.id,
      participants: const [
        VoiceParticipant(
          userId: 'friend',
          username: 'Аня',
          selfMute: false,
          selfDeaf: false,
        ),
        VoiceParticipant(
          userId: 'muted',
          username: 'Молчун',
          selfMute: true,
          selfDeaf: false,
        ),
      ],
      speakingId: 'friend',
    );
    final controller = _DmCallController(
      dmChannel: dm,
      textChannel: dmChannel,
      fakeVoice: voice,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: HomeScreen(controller: controller),
      ),
    );
    await tester.pump();
    return controller;
  }

  testWidgets('звонок в DM показывается над чатом', (tester) async {
    await pumpCallPane(tester);

    expect(find.byKey(const ValueKey('dm-call-stage')), findsOneWidget);
    expect(find.text('Написать в личные сообщения'), findsOneWidget);
    expect(find.text('говорит'), findsOneWidget);
    expect(find.byIcon(Icons.mic_off), findsWidgets);
  });

  testWidgets('граница звонка и чата перетаскивается', (tester) async {
    await pumpCallPane(tester);

    final stage = find.byKey(const ValueKey('dm-call-stage'));
    final before = tester.getSize(stage).height;

    await tester.drag(
      find.byKey(const ValueKey('dm-call-splitter')),
      const Offset(0, 80),
    );
    await tester.pump();

    final after = tester.getSize(stage).height;
    expect(after, greaterThan(before + 40));

    // Обратное движение возвращает звонок к прежней высоте.
    await tester.drag(
      find.byKey(const ValueKey('dm-call-splitter')),
      const Offset(0, -80),
    );
    await tester.pump();
    expect(tester.getSize(stage).height, lessThan(after));
  });

  testWidgets('меню «Проверка микрофона» из звонка открывает диалог', (
    tester,
  ) async {
    await pumpCallPane(tester);

    await tester.tap(find.byTooltip('Настройки микрофона'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Проверка микрофона').last);
    await tester.pumpAndSettle();

    expect(
      find.text('Говорите обычным голосом и смотрите на полосу.'),
      findsOneWidget,
    );
  });
}
