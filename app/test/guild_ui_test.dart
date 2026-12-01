import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:voxnica/api/api_client.dart';
import 'package:voxnica/api/models.dart';
import 'package:voxnica/gateway/gateway_client.dart';
import 'package:voxnica/screens/home_screen.dart';
import 'package:voxnica/state/app_controller.dart';
import 'package:voxnica/state/app_settings.dart';
import 'package:voxnica/state/voice_controller.dart';
import 'package:voxnica/theme.dart';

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

  @override
  bool get connected => true;

  @override
  bool get connecting => false;

  @override
  String? get error => null;

  @override
  bool get micEnabled => true;

  @override
  bool get deafened => false;

  @override
  bool get cameraEnabled => false;

  @override
  bool get screenSharing => false;

  @override
  bool get canVideo => true;

  @override
  bool get canScreenShare => true;

  @override
  List<VideoTile> get cameraTiles => const [];

  @override
  List<VideoTile> get screenShareTiles => const [];

  @override
  bool isSpeaking(String userId) => userId == speakingId;
}

class _FakeController extends AppController {
  _FakeController({required this.fakeVoice});

  final VoiceController fakeVoice;
  Channel? activeChannel = _general;
  final List<String> connectCalls = [];
  final List<String> openCalls = [];

  static const _general = Channel(id: 'general', name: 'general', type: 'text');
  static const _voice = Channel(id: 'voice-1', name: 'Общий', type: 'voice');

  @override
  VoiceController get voice => fakeVoice;

  @override
  User? get user => const User(id: 'me', username: 'Я');

  @override
  Guild? get guild => const Guild(id: 'guild-1', name: 'Тестовый сервер');

  @override
  List<Guild> get guilds => const [Guild(id: 'guild-1', name: 'Тестовый')];

  @override
  List<Channel> get textChannels => const [_general];

  @override
  List<Channel> get voiceChannels => const [_voice];

  @override
  Channel? get channel => activeChannel;

  @override
  List<Message> get messages => const [];

  @override
  bool get loadingMessages => false;

  @override
  bool get hasMore => false;

  @override
  String? get error => null;

  @override
  GatewayStatus get gatewayStatus => GatewayStatus.connected;

  @override
  List<GuildMember> get members => const [
    GuildMember(userId: 'me', username: 'Я'),
    GuildMember(userId: 'anya', username: 'Аня'),
    GuildMember(userId: 'muted', username: 'Молчун'),
    GuildMember(userId: 'hidden', username: 'Скрытый'),
  ];

  @override
  List<GuildMember> channelViewers(String channelId) => const [
    GuildMember(userId: 'me', username: 'Я'),
    GuildMember(userId: 'anya', username: 'Аня'),
    GuildMember(userId: 'muted', username: 'Молчун'),
  ];

  @override
  bool get presenceLoaded => true;

  @override
  bool isMemberOnline(String userId) => userId == 'me' || userId == 'anya';

  @override
  List<VoiceParticipant> voiceParticipantsFor(String channelId) => const [
    VoiceParticipant(
      userId: 'anya',
      username: 'Аня',
      selfMute: false,
      selfDeaf: false,
    ),
  ];

  @override
  Future<void> loadChannelViewers(
    String channelId, {
    bool force = false,
  }) async {}

  @override
  Future<void> connectVoice(Channel channel) async {
    connectCalls.add(channel.id);
  }

  @override
  Future<void> openVoiceChannel(Channel channel) async {
    openCalls.add(channel.id);
    activeChannel = channel;
    notifyListeners();
  }
}

void main() {
  Future<_FakeController> pumpHome(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final api = ApiClient(baseUrl: 'http://127.0.0.1:1');
    final settings = AppSettings(namespace: 'test');
    final voice = _FakeVoice(
      api,
      settings,
      channelId: 'voice-1',
      participants: const [
        VoiceParticipant(
          userId: 'anya',
          username: 'Аня',
          selfMute: false,
          selfDeaf: false,
        ),
      ],
      speakingId: 'anya',
    );
    final controller = _FakeController(fakeVoice: voice);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => HomeScreen(controller: controller),
        ),
      ),
    );
    await tester.pump();
    return controller;
  }

  testWidgets('справа виден только список зрителей канала', (tester) async {
    await pumpHome(tester);

    expect(find.byKey(const Key('member-sidebar')), findsOneWidget);
    expect(find.text('УЧАСТНИКИ — 3'), findsOneWidget);
    expect(find.text('В СЕТИ — 2'), findsOneWidget);
    expect(find.text('НЕ В СЕТИ — 1'), findsOneWidget);
    expect(find.text('Аня'), findsWidgets);
    expect(find.text('Молчун'), findsOneWidget);
    expect(find.text('Скрытый'), findsNothing);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
  });

  testWidgets('говорящий в голосовом канале обведён зелёным', (tester) async {
    await pumpHome(tester);

    final avatar = tester.widget<AnimatedContainer>(
      find.byKey(const Key('voice-avatar-voice-1-anya')),
    );
    final border = (avatar.decoration! as BoxDecoration).border! as Border;
    expect(border.top.color, kOnline);
  });

  testWidgets('один клик подключает, двойной открывает звонок', (tester) async {
    final controller = await pumpHome(tester);

    await tester.tap(find.byKey(const Key('voice-channel-voice-1')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.connectCalls, ['voice-1']);
    expect(controller.channel?.id, 'general');

    await tester.tap(find.byKey(const Key('voice-channel-voice-1')));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.byKey(const Key('voice-channel-voice-1')));
    await tester.pump(const Duration(milliseconds: 400));

    expect(controller.openCalls, ['voice-1']);
    expect(controller.channel?.id, 'voice-1');
    expect(find.text('Пригласить в сервер'), findsOneWidget);
    expect(find.byKey(const Key('call-tile-anya')), findsOneWidget);
  });

  testWidgets('панель участников скрывается кнопкой в шапке', (tester) async {
    await pumpHome(tester);
    expect(find.byKey(const Key('member-sidebar')), findsOneWidget);

    await tester.tap(find.byKey(const Key('members-toggle')));
    await tester.pump();

    expect(find.byKey(const Key('member-sidebar')), findsNothing);
  });
}
