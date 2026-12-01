import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:livekit_client/livekit_client.dart';

import '../api/models.dart';
import '../core/version.dart';
import '../gateway/gateway_client.dart';
import '../state/app_controller.dart';
import '../state/voice_controller.dart';
import '../theme.dart';
import '../widgets/invite_dialog.dart';
import 'channel_screen.dart';
import 'friends_screen.dart';
import 'settings_dialog.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 850;

    Future<void> openChannel(Channel channel) async {
      await controller.selectChannel(channel);
      if (wide || !context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChannelScreen(controller: controller),
        ),
      );
    }

    Future<void> openDm(DmChannel dm) async {
      // Диалог мог быть уже выбран (например, сразу после startDm) —
      // второй раз ленту не грузим.
      if (controller.dm?.id != dm.id) await controller.selectDm(dm);
      if (wide || !context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChannelScreen(controller: controller),
        ),
      );
    }

    Future<void> connectVoice(Channel channel) async {
      if (wide) {
        await controller.connectVoice(channel);
        return;
      }
      // На телефоне сайдбар и лента не помещаются рядом: одно касание
      // открывает экран канала, чтобы подключение было видно.
      await controller.openVoiceChannel(channel);
      if (!context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChannelScreen(controller: controller),
        ),
      );
    }

    Future<void> openVoice(Channel channel) async {
      await controller.openVoiceChannel(channel);
      if (wide || !context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChannelScreen(controller: controller),
        ),
      );
    }

    final Widget sidebar = controller.dmHome
        ? _DmHomeSidebar(controller: controller, onOpenDm: openDm)
        : _ChannelSidebar(
            controller: controller,
            onOpenChannel: openChannel,
            onOpenDm: openDm,
            onVoiceConnect: connectVoice,
            onVoiceOpen: openVoice,
          );

    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            _GuildRail(controller: controller),
            if (wide) ...[
              SizedBox(width: 250, child: sidebar),
              const VerticalDivider(width: 1, color: Color(0xFF1E1F22)),
              Expanded(child: ChannelPane(controller: controller)),
            ] else
              Expanded(child: sidebar),
          ],
        ),
      ),
    );
  }
}

class _GuildRail extends StatelessWidget {
  const _GuildRail({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 72,
      color: kRail,
      child: Column(
        children: [
          const SizedBox(height: 12),
          IconButton(
            tooltip: 'Личные сообщения',
            onPressed: controller.openDmHome,
            icon: const Icon(Icons.forum_outlined),
            color: controller.dmHome ? kTextPrimary : kTextMuted,
          ),
          IconButton(
            tooltip: 'Друзья',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => FriendsScreen(controller: controller),
              ),
            ),
            icon: const Icon(Icons.people_alt_outlined),
            color: kTextMuted,
          ),
          Expanded(
            child: ListView.builder(
              itemCount: controller.guilds.length,
              itemBuilder: (context, index) {
                final guild = controller.guilds[index];
                final selected = guild.id == controller.guild?.id;

                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Tooltip(
                    message: guild.name,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => controller.selectGuild(guild),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        width: 48,
                        height: 48,
                        margin: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: selected ? kAccent : kSidebar,
                          borderRadius: BorderRadius.circular(
                            selected ? 16 : 24,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          guild.initials,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          IconButton(
            tooltip: 'Присоединиться по коду',
            onPressed: () => _joinByCode(context),
            icon: const Icon(Icons.group_add_outlined),
            color: kTextMuted,
          ),
          IconButton(
            tooltip: 'Создать сервер',
            onPressed: () => _createGuild(context),
            icon: const Icon(Icons.add_circle_outline),
            color: kTextMuted,
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Future<void> _joinByCode(BuildContext context) async {
    final code = await _prompt(
      context,
      'Присоединиться к серверу',
      'Код приглашения',
    );
    if (code == null || code.trim().isEmpty) return;

    final ok = await controller.joinByInvite(code);
    if (!context.mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(controller.error ?? 'Не удалось присоединиться'),
        ),
      );
    }
  }

  Future<void> _createGuild(BuildContext context) async {
    final name = await _prompt(context, 'Новый сервер', 'Название сервера');
    if (name == null || name.trim().isEmpty) return;

    final ok = await controller.createGuild(name);
    if (!context.mounted) return;
    if (!ok && controller.error != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(controller.error!)));
    }
  }
}

class _ChannelSidebar extends StatelessWidget {
  const _ChannelSidebar({
    required this.controller,
    required this.onOpenChannel,
    required this.onOpenDm,
    required this.onVoiceConnect,
    required this.onVoiceOpen,
  });

  final AppController controller;
  final Future<void> Function(Channel) onOpenChannel;
  final Future<void> Function(DmChannel) onOpenDm;
  final Future<void> Function(Channel) onVoiceConnect;
  final Future<void> Function(Channel) onVoiceOpen;

  @override
  Widget build(BuildContext context) {
    final guild = controller.guild;

    return Container(
      color: kSidebar,
      child: Column(
        children: [
          Container(
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFF1E1F22))),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    guild?.name ?? 'Серверы',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                if (guild != null) ...[
                  IconButton(
                    tooltip: 'Пригласить в сервер',
                    onPressed: () => _invite(context),
                    icon: const Icon(Icons.person_add_alt_1, size: 20),
                  ),
                  IconButton(
                    tooltip: 'Создать канал',
                    onPressed: () => _createChannel(context),
                    icon: const Icon(Icons.add, size: 20),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                Row(
                  children: [
                    const Expanded(child: _GroupLabel('ЛИЧНЫЕ СООБЩЕНИЯ')),
                    IconButton(
                      tooltip: 'Новый диалог',
                      onPressed: () => _createDm(context),
                      icon: const Icon(Icons.person_add_alt, size: 18),
                    ),
                  ],
                ),
                if (controller.dms.isEmpty)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: Text(
                      'Нажмите +, чтобы написать участнику сервера',
                      style: TextStyle(fontSize: 11, color: kTextMuted),
                    ),
                  )
                else
                  ...controller.dms.map(
                    (dm) => _DmTile(
                      dm: dm,
                      selfId: controller.user?.id ?? '',
                      unread: controller.dmUnread(dm.id),
                      selected: controller.dm?.id == dm.id,
                      onTap: () => onOpenDm(dm),
                    ),
                  ),
                if (guild != null) ...[
                  if (controller.textChannels.isNotEmpty)
                    const _GroupLabel('ТЕКСТОВЫЕ КАНАЛЫ'),
                  ...controller.textChannels.map(
                    (channel) => _ChannelTile(
                      channel: channel,
                      selected:
                          controller.dm == null &&
                          controller.channel?.id == channel.id,
                      onTap: () => onOpenChannel(channel),
                    ),
                  ),
                  if (controller.voiceChannels.isNotEmpty)
                    const _GroupLabel('ГОЛОСОВЫЕ КАНАЛЫ'),
                  ...controller.voiceChannels.map(
                    (channel) => ListenableBuilder(
                      listenable: controller.voice,
                      builder: (context, _) => _VoiceChannelTile(
                        channel: channel,
                        connected:
                            controller.voice.channelId == channel.id &&
                            controller.voice.connected,
                        participants: controller.voiceParticipantsFor(
                          channel.id,
                        ),
                        isSpeaking: controller.voice.isSpeaking,
                        onTap: () => onVoiceConnect(channel),
                        onDoubleTap: () => onVoiceOpen(channel),
                      ),
                    ),
                  ),
                ] else
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'Создайте сервер кнопкой «+» слева или присоединитесь '
                      'по коду приглашения',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: kTextMuted),
                    ),
                  ),
              ],
            ),
          ),
          _UserFooter(controller: controller),
        ],
      ),
    );
  }

  Future<void> _invite(BuildContext context) =>
      _showGuildInvite(context, controller);

  Future<void> _createChannel(BuildContext context) async {
    final result = await showDialog<({String name, String type})>(
      context: context,
      builder: (context) => const _CreateChannelDialog(),
    );
    if (result == null) return;

    final ok = await controller.createChannel(result.name, result.type);
    if (!context.mounted) return;
    if (!ok && controller.error != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(controller.error!)));
    }
  }

  Future<void> _createDm(BuildContext context) async {
    final member = await showDialog<GuildMember>(
      context: context,
      builder: (context) => _NewDmDialog(
        members: controller.members,
        selfId: controller.user?.id ?? '',
      ),
    );
    if (member == null) return;

    final ok = await controller.startDm(member.userId);
    if (!context.mounted) return;
    if (!ok && controller.error != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(controller.error!)));
    }
  }
}

/// Сайдбар «домашнего» раздела личных сообщений — как в Discord:
/// поиск сверху, «Друзья» с бейджем, список диалогов с аватарами.
class _DmHomeSidebar extends StatelessWidget {
  const _DmHomeSidebar({required this.controller, required this.onOpenDm});

  final AppController controller;
  final Future<void> Function(DmChannel) onOpenDm;

  @override
  Widget build(BuildContext context) {
    final selfId = controller.user?.id ?? '';

    return Material(
      color: kSidebar,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => _startChat(context),
              child: Container(
                height: 36,
                decoration: BoxDecoration(
                  color: kRail,
                  borderRadius: BorderRadius.circular(6),
                ),
                alignment: Alignment.center,
                child: const Text(
                  'Найти или начать беседу',
                  style: TextStyle(fontSize: 12, color: kTextMuted),
                ),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: controller.friends,
            builder: (context, _) {
              final pending = controller.friends.pendingCount;
              return ListTile(
                dense: true,
                leading: const Icon(Icons.people_alt, size: 20),
                title: const Text(
                  'Друзья',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                trailing: pending > 0
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: kDanger,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$pending',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      )
                    : null,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => FriendsScreen(controller: controller),
                  ),
                ),
              );
            },
          ),
          const Divider(height: 1, color: Color(0xFF1E1F22)),
          Row(
            children: [
              const Expanded(child: _GroupLabel('ЛИЧНЫЕ СООБЩЕНИЯ')),
              IconButton(
                tooltip: 'Новая группа',
                onPressed: () => _createGroupChat(context, controller),
                icon: const Icon(Icons.group_add, size: 18),
              ),
              IconButton(
                tooltip: 'Новый диалог',
                onPressed: () => _startChat(context),
                icon: const Icon(Icons.add, size: 18),
              ),
            ],
          ),
          Expanded(
            child: controller.dms.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text(
                      'Нажмите «+», чтобы начать беседу',
                      style: TextStyle(fontSize: 11, color: kTextMuted),
                    ),
                  )
                : ListView.builder(
                    itemCount: controller.dms.length,
                    itemBuilder: (context, index) {
                      final dm = controller.dms[index];
                      return _DmHomeTile(
                        dm: dm,
                        selfId: selfId,
                        unread: controller.dmUnread(dm.id),
                        selected: controller.dm?.id == dm.id,
                        onTap: () => onOpenDm(dm),
                      );
                    },
                  ),
          ),
          _UserFooter(controller: controller),
        ],
      ),
    );
  }

  Future<void> _startChat(BuildContext context) async {
    final userID = await showDialog<String>(
      context: context,
      builder: (_) => _StartChatDialog(controller: controller),
    );
    if (userID == null || !context.mounted) return;

    final ok = await controller.startDm(userID);
    if (!context.mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(controller.error ?? 'Не удалось начать беседу')),
      );
      return;
    }
    final dm = controller.dm;
    if (dm != null) await onOpenDm(dm);
  }
}

/// Строка диалога: аватар с инициалом, имя, подпись, счётчик.
class _DmHomeTile extends StatelessWidget {
  const _DmHomeTile({
    required this.dm,
    required this.selfId,
    required this.unread,
    required this.selected,
    required this.onTap,
  });

  final DmChannel dm;
  final String selfId;
  final int unread;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final other = dm.recipients.firstWhere(
      (p) => p.userId != selfId,
      orElse: () => dm.recipients.isEmpty
          ? const DmParticipant(userId: '', username: '?')
          : dm.recipients.first,
    );
    final title = dm.title(selfId);
    final preview = dm.lastMessage;
    final subtitle = preview != null
        ? preview.preview
        : dm.isGroup
        ? '${dm.recipients.length} участника'
        : '@${other.username}';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: selected ? const Color(0xFF404249) : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: kAccent,
                  child: Text(
                    title.isEmpty ? '?' : title[0].toUpperCase(),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: unread > 0 ? kTextPrimary : kTextMuted,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: kTextMuted),
                      ),
                    ],
                  ),
                ),
                if (unread > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: kDanger,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      unread > 99 ? '99+' : '$unread',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Поиск человека, чтобы начать беседу. Возвращает user_id.
class _StartChatDialog extends StatefulWidget {
  const _StartChatDialog({required this.controller});

  final AppController controller;

  @override
  State<_StartChatDialog> createState() => _StartChatDialogState();
}

class _StartChatDialogState extends State<_StartChatDialog> {
  final _query = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Чистим только результаты поиска: список друзей и заявок не трогаем.
    widget.controller.friends.clearSearch();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final friends = widget.controller.friends;
    return AlertDialog(
      title: const Text('Начать беседу'),
      content: SizedBox(
        width: 360,
        height: 320,
        child: Column(
          children: [
            TextField(
              controller: _query,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Логин или имя',
                helperText: 'Минимум 2 символа',
              ),
              onSubmitted: friends.search,
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListenableBuilder(
                listenable: friends,
                builder: (context, _) {
                  if (friends.searching) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (friends.results.isEmpty) {
                    return const Center(
                      child: Text(
                        'Введите минимум 2 символа и нажмите Enter',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: kTextMuted),
                      ),
                    );
                  }
                  return ListView.builder(
                    itemCount: friends.results.length,
                    itemBuilder: (context, index) {
                      final result = friends.results[index];
                      return ListTile(
                        dense: true,
                        title: Text(result.name),
                        subtitle: Text(
                          '@${result.username}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: kTextMuted,
                          ),
                        ),
                        onTap: () => Navigator.of(context).pop(result.id),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
      ],
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 20, 12, 6),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: kTextMuted,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

class _ChannelTile extends StatelessWidget {
  const _ChannelTile({
    required this.channel,
    required this.selected,
    required this.onTap,
  });

  final Channel channel;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: selected ? const Color(0xFF404249) : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              children: [
                Icon(
                  channel.isVoice ? Icons.volume_up : Icons.tag,
                  size: 18,
                  color: kTextMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    channel.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected ? kTextPrimary : kTextMuted,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Голосовой канал в сайдбаре: один клик подключает, двойной —
/// открывает экран звонка. Под названием видны аватары сидящих,
/// говорящий обведён зелёным.
class _VoiceChannelTile extends StatelessWidget {
  const _VoiceChannelTile({
    required this.channel,
    required this.connected,
    required this.participants,
    required this.isSpeaking,
    required this.onTap,
    required this.onDoubleTap,
  });

  final Channel channel;
  final bool connected;
  final List<VoiceParticipant> participants;
  final bool Function(String) isSpeaking;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: connected ? const Color(0xFF35373C) : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          key: Key('voice-channel-${channel.id}'),
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          onDoubleTap: onDoubleTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      connected ? Icons.headset_mic : Icons.volume_up,
                      size: 18,
                      color: connected ? kOnline : kTextMuted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        channel.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: connected ? kTextPrimary : kTextMuted,
                          fontWeight: connected
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
                for (final participant in participants)
                  Padding(
                    padding: const EdgeInsets.only(left: 26, top: 3),
                    child: Row(
                      children: [
                        AnimatedContainer(
                          key: Key(
                            'voice-avatar-${channel.id}-${participant.userId}',
                          ),
                          duration: const Duration(milliseconds: 120),
                          width: 24,
                          height: 24,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _avatarColor(participant.userId),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isSpeaking(participant.userId)
                                  ? kOnline
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: Text(
                            participant.name.isEmpty
                                ? '?'
                                : participant.name
                                      .substring(0, 1)
                                      .toUpperCase(),
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            participant.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: isSpeaking(participant.userId)
                                  ? kOnline
                                  : kTextMuted,
                              fontWeight: isSpeaking(participant.userId)
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (participant.selfMute)
                          const Icon(
                            Icons.mic_off,
                            size: 13,
                            color: kTextMuted,
                          ),
                        if (participant.selfDeaf)
                          const Padding(
                            padding: EdgeInsets.only(left: 3),
                            child: Icon(
                              Icons.volume_off,
                              size: 13,
                              color: kTextMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DmTile extends StatelessWidget {
  const _DmTile({
    required this.dm,
    required this.selfId,
    required this.unread,
    required this.selected,
    required this.onTap,
  });

  final DmChannel dm;
  final String selfId;
  final int unread;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: selected ? const Color(0xFF404249) : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              children: [
                const Icon(Icons.person, size: 18, color: kTextMuted),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        dm.title(selfId),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected ? kTextPrimary : kTextMuted,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                      if (dm.lastMessage != null)
                        Text(
                          dm.lastMessage!.preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: kTextMuted,
                          ),
                        ),
                    ],
                  ),
                ),
                if (unread > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: kDanger,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      unread > 99 ? '99+' : '$unread',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UserFooter extends StatelessWidget {
  const _UserFooter({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final status = controller.gatewayStatus;
    final online = status == GatewayStatus.connected;

    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      color: const Color(0xFF232428),
      child: Row(
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: kAccent,
            child: Text(
              controller.user?.name.substring(0, 1).toUpperCase() ?? '?',
              style: const TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  controller.user?.name ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: online ? kOnline : kTextMuted,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        online ? 'в сети' : 'подключение…',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: kTextMuted),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'v$kAppVersion',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 10, color: kTextMuted),
                    ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Настройки',
            onPressed: () => openSettings(context, controller),
            icon: const Icon(Icons.settings, size: 18),
          ),
          IconButton(
            tooltip: 'Выйти',
            onPressed: controller.logout,
            icon: const Icon(Icons.logout, size: 18),
          ),
        ],
      ),
    );
  }
}

class ChannelPane extends StatelessWidget {
  const ChannelPane({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final channel = controller.channel;

    if (channel == null) {
      return const ColoredBox(
        color: kBackground,
        child: Center(
          child: Text('Выберите канал', style: TextStyle(color: kTextMuted)),
        ),
      );
    }

    if (channel.isDm) {
      return ListenableBuilder(
        listenable: controller.voice,
        builder: (context, _) {
          final callChannel = controller.voice.channelId;
          final inCall =
              callChannel == channel.id && controller.voice.connected;
          if (inCall) {
            return _DmCallPane(controller: controller, channel: channel);
          }
          final callStatus = controller.voice.error ?? controller.callNotice;
          final showStatus =
              callChannel == channel.id &&
              (controller.voice.connecting || callStatus != null);
          return Column(
            children: [
              if (showStatus) _DmCallStatus(controller: controller),
              Expanded(
                child: _TextChannel(controller: controller, channel: channel),
              ),
            ],
          );
        },
      );
    }

    if (channel.isVoice) {
      return _VoicePanel(controller: controller, channel: channel);
    }

    if (!channel.isDm) {
      return _GuildTextChannel(controller: controller, channel: channel);
    }

    return _TextChannel(controller: controller, channel: channel);
  }
}

/// Текстовый канал сервера: лента плюс правая панель участников,
/// которым этот канал виден. На узком экране панель открывается
/// кнопкой в шапке.
class _GuildTextChannel extends StatefulWidget {
  const _GuildTextChannel({required this.controller, required this.channel});

  final AppController controller;
  final Channel channel;

  @override
  State<_GuildTextChannel> createState() => _GuildTextChannelState();
}

class _GuildTextChannelState extends State<_GuildTextChannel> {
  bool? _showMembers;

  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.loadChannelViewers(widget.channel.id));
  }

  @override
  void didUpdateWidget(covariant _GuildTextChannel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.channel.id != widget.channel.id) {
      unawaited(
        widget.controller.loadChannelViewers(widget.channel.id, force: true),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        final show = wide && (_showMembers ?? true);
        final members = _MemberSidebar(
          controller: widget.controller,
          channel: widget.channel,
        );

        return Row(
          children: [
            Expanded(
              child: _TextChannel(
                controller: widget.controller,
                channel: widget.channel,
                trailing: IconButton(
                  key: const Key('members-toggle'),
                  tooltip: show ? 'Скрыть участников' : 'Показать участников',
                  onPressed: () {
                    if (wide) {
                      setState(() => _showMembers = !show);
                      return;
                    }
                    showDialog<void>(
                      context: context,
                      builder: (context) => Dialog(
                        backgroundColor: kSidebar,
                        child: SizedBox(
                          width: 300,
                          height: 460,
                          child: ListenableBuilder(
                            listenable: widget.controller,
                            builder: (context, _) => members,
                          ),
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.people_outline, size: 20),
                ),
              ),
            ),
            if (show) ...[
              const VerticalDivider(width: 1, color: Color(0xFF1E1F22)),
              SizedBox(width: 240, child: members),
            ],
          ],
        );
      },
    );
  }
}

/// Правая панель: только те участники, кому сервер разрешает видеть
/// канал. В обычном канале это все, в приватном — отфильтрованный список.
class _MemberSidebar extends StatelessWidget {
  const _MemberSidebar({required this.controller, required this.channel});

  final AppController controller;
  final Channel channel;

  @override
  Widget build(BuildContext context) {
    final viewers = controller.channelViewers(channel.id);
    final total = controller.members.length;
    final restricted = viewers.isNotEmpty && viewers.length < total;
    final online = viewers
        .where((m) => controller.isMemberOnline(m.userId))
        .toList();
    final offline = viewers
        .where((m) => !controller.isMemberOnline(m.userId))
        .toList();
    final presenceReady = controller.presenceLoaded;

    return Container(
      key: const Key('member-sidebar'),
      color: kSidebar,
      child: Column(
        children: [
          Container(
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFF1E1F22))),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'УЧАСТНИКИ — ${viewers.length}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: kTextMuted,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                if (restricted)
                  Tooltip(
                    message:
                        'Канал видят ${viewers.length} из $total участников сервера',
                    child: const Icon(
                      Icons.lock_outline,
                      size: 16,
                      color: kTextMuted,
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: viewers.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'Список участников загружается…',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: kTextMuted, fontSize: 12),
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.only(bottom: 12),
                    children: [
                      if (presenceReady) ...[
                        if (online.isNotEmpty)
                          _MemberGroup(
                            title: 'В СЕТИ — ${online.length}',
                            members: online,
                            online: true,
                          ),
                        if (offline.isNotEmpty)
                          _MemberGroup(
                            title: 'НЕ В СЕТИ — ${offline.length}',
                            members: offline,
                            online: false,
                          ),
                      ] else
                        _MemberGroup(
                          title: 'УЧАСТНИКИ — ${viewers.length}',
                          members: viewers,
                          online: false,
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _MemberGroup extends StatelessWidget {
  const _MemberGroup({
    required this.title,
    required this.members,
    required this.online,
  });

  final String title;
  final List<GuildMember> members;
  final bool online;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 4),
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: kTextMuted,
              letterSpacing: 0.4,
            ),
          ),
        ),
        for (final member in members)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Row(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: _avatarColor(member.userId),
                      child: Text(
                        member.name.isEmpty
                            ? '?'
                            : member.name.substring(0, 1).toUpperCase(),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (online)
                      Positioned(
                        right: -1,
                        bottom: -1,
                        child: Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: kOnline,
                            shape: BoxShape.circle,
                            border: Border.all(color: kSidebar, width: 2),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    member.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: online ? kTextPrimary : kTextMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _TextChannel extends StatefulWidget {
  const _TextChannel({
    required this.controller,
    required this.channel,
    this.trailing,
  });

  final AppController controller;
  final Channel channel;
  final Widget? trailing;

  @override
  State<_TextChannel> createState() => _TextChannelState();
}

class _TextChannelState extends State<_TextChannel> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  bool _picking = false;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _groupAction(String action) async {
    final controller = widget.controller;

    switch (action) {
      case 'members':
        await showDialog<void>(
          context: context,
          builder: (_) => _GroupMembersDialog(controller: controller),
        );
        return;
      case 'rename':
        final name = await _prompt(context, 'Название группы', 'Имя');
        if (name == null || !mounted) return;
        final ok = await controller.renameDm(
          name.trim().isEmpty ? null : name.trim(),
        );
        if (!ok && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(controller.error ?? 'Не удалось переименовать'),
            ),
          );
        }
        return;
      case 'leave':
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Выйти из группы?'),
            content: const Text('Переписка останется у остальных участников.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Отмена'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Выйти'),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;

        final selfId = controller.user?.id;
        if (selfId == null) return;
        final ok = await controller.removeDmMember(selfId);
        if (!ok && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(controller.error ?? 'Не удалось выйти')),
          );
        }
        return;
    }
  }

  Future<void> _send() async {
    final text = _input.text;
    if (text.trim().isEmpty) return;

    _input.clear();
    await widget.controller.sendMessage(text);
  }

  Future<void> _pickAndSend() async {
    if (_picking || widget.controller.sending) return;

    setState(() => _picking = true);

    try {
      final files = await FilePicker.pickFiles();
      if (files.isEmpty) return;

      final file = files.first;
      final bytes = await file.readAsBytes();

      final ok = await widget.controller.sendWithAttachment(
        filename: file.name,
        contentType: _contentTypeFor(file.name),
        bytes: bytes,
        text: _input.text,
      );

      if (ok) {
        _input.clear();
      } else if (widget.controller.error != null && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(widget.controller.error!)));
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  String _contentTypeFor(String filename) {
    final ext = filename.split('.').last.toLowerCase();
    return switch (ext) {
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'pdf' => 'application/pdf',
      'txt' => 'text/plain',
      'json' => 'application/json',
      'zip' => 'application/zip',
      'mp3' => 'audio/mpeg',
      'mp4' => 'video/mp4',
      _ => 'application/octet-stream',
    };
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final messages = controller.messages;

    return ColoredBox(
      color: kBackground,
      child: Column(
        children: [
          _ChannelHeader(
            icon: widget.channel.isDm ? Icons.person : Icons.tag,
            title: widget.channel.name,
            subtitle: widget.channel.isDm
                ? 'личные сообщения'
                : controller.gatewayStatus == GatewayStatus.connected
                ? 'живые сообщения'
                : 'переподключение…',
            trailing: widget.channel.isDm
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (controller.dm?.isGroup == true)
                        PopupMenuButton<String>(
                          tooltip: 'Группа',
                          onSelected: _groupAction,
                          itemBuilder: (context) => const [
                            PopupMenuItem(
                              value: 'members',
                              child: Text('Участники'),
                            ),
                            PopupMenuItem(
                              value: 'rename',
                              child: Text('Переименовать'),
                            ),
                            PopupMenuItem(
                              value: 'leave',
                              child: Text('Выйти из группы'),
                            ),
                          ],
                        ),
                      IconButton(
                        tooltip: controller.dm?.isGroup == true
                            ? 'Позвонить группе'
                            : 'Позвонить',
                        onPressed: () => controller.startDmCall(widget.channel),
                        icon: const Icon(Icons.call, size: 20),
                      ),
                    ],
                  )
                : widget.trailing,
          ),
          Expanded(
            child: messages.isEmpty
                ? Center(
                    child: controller.loadingMessages
                        ? const CircularProgressIndicator()
                        : Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 68,
                                  height: 68,
                                  decoration: const BoxDecoration(
                                    color: kSidebar,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    widget.channel.isDm
                                        ? Icons.waving_hand_outlined
                                        : Icons.tag,
                                    size: 34,
                                    color: kTextMuted,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  widget.channel.isDm
                                      ? 'Это начало вашей беседы'
                                      : 'Добро пожаловать в #${widget.channel.name}',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  widget.channel.isDm
                                      ? 'Напишите первое сообщение.'
                                      : 'Это начало канала #${widget.channel.name}.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: kTextMuted,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    reverse: true,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    itemCount: messages.length + (controller.hasMore ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == messages.length) {
                        return Center(
                          child: TextButton(
                            onPressed: controller.loadingMessages
                                ? null
                                : controller.loadOlder,
                            child: const Text('Загрузить ещё'),
                          ),
                        );
                      }

                      final message = messages[messages.length - 1 - index];
                      return _MessageTile(
                        message: message,
                        authorName: controller.memberName(message.authorId),
                      );
                    },
                  ),
          ),
          if (controller.error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                controller.error!,
                style: const TextStyle(color: kDanger, fontSize: 12),
              ),
            ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Container(
              decoration: BoxDecoration(
                color: kInput,
                borderRadius: BorderRadius.circular(8),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: 'Прикрепить файл',
                    onPressed: (controller.sending || _picking)
                        ? null
                        : _pickAndSend,
                    icon: _picking
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.attach_file, size: 20),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.newline,
                      textCapitalization: TextCapitalization.sentences,
                      style: const TextStyle(
                        fontSize: 15,
                        height: 1.375,
                        color: kTextPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: widget.channel.isDm
                            ? 'Написать в личные сообщения'
                            : 'Написать в #${widget.channel.name}',
                        filled: false,
                        isDense: true,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 10,
                        ),
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Отправить',
                    style: IconButton.styleFrom(
                      backgroundColor: kAccent,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: kInput,
                    ),
                    onPressed: controller.sending ? null : _send,
                    icon: controller.sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send, size: 18),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageTile extends StatelessWidget {
  const _MessageTile({required this.message, required this.authorName});

  final Message message;
  final String authorName;

  @override
  Widget build(BuildContext context) {
    final time =
        '${message.createdAt.hour.toString().padLeft(2, '0')}:'
        '${message.createdAt.minute.toString().padLeft(2, '0')}';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: kAccent,
            child: Text(
              authorName.isEmpty
                  ? '?'
                  : authorName.substring(0, 1).toUpperCase(),
              style: const TextStyle(fontSize: 14),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Flexible(
                      child: Text(
                        authorName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      time,
                      style: const TextStyle(fontSize: 12, color: kTextMuted),
                    ),
                    if (message.isEdited) ...[
                      const SizedBox(width: 6),
                      const Text(
                        '(изменено)',
                        style: TextStyle(fontSize: 12, color: kTextMuted),
                      ),
                    ],
                  ],
                ),
                if (message.content.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      message.content,
                      style: const TextStyle(fontSize: 15, height: 1.375),
                    ),
                  ),
                for (final attachment in message.attachments)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: kSidebar,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: kDivider),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.attach_file,
                            size: 16,
                            color: kTextMuted,
                          ),
                          const SizedBox(width: 6),
                          Text(attachment.filename),
                          const SizedBox(width: 8),
                          Text(
                            attachment.sizeLabel,
                            style: const TextStyle(
                              fontSize: 11,
                              color: kTextMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _VoicePanel extends StatelessWidget {
  const _VoicePanel({required this.controller, required this.channel});

  final AppController controller;
  final Channel channel;

  Future<void> _toggleScreenShare(BuildContext context) async {
    final voice = controller.voice;
    if (voice.screenSharing) {
      await voice.toggleScreenShare();
      return;
    }

    // На десктопе LiveKit не выбирает источник сам: показываем список
    // экранов и окон и передаём sourceId в захват.
    String? sourceId;
    if (lkPlatformIsDesktop()) {
      final source = await showDialog<DesktopCapturerSource>(
        context: context,
        builder: (_) => ScreenSelectDialog(
          titleText: 'Что показать?',
          screenTabText: 'Весь экран',
          windowTabText: 'Окно',
          cancelText: 'Отмена',
          shareText: 'Показать',
        ),
      );
      if (source == null) return;
      sourceId = source.id;
    }

    await voice.toggleScreenShare(sourceId: sourceId);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller.voice,
      builder: (context, _) {
        final voice = controller.voice;
        final inThisChannel = voice.channelId == channel.id && voice.connected;

        if (inThisChannel) {
          return _ActiveCall(
            controller: controller,
            voice: voice,
            channel: channel,
            onScreenShare: () => _toggleScreenShare(context),
            onInvite: () => _showGuildInvite(context, controller),
          );
        }

        return ColoredBox(
          color: kBackground,
          child: Column(
            children: [
              _ChannelHeader(
                icon: Icons.volume_up,
                title: channel.name,
                subtitle: inThisChannel
                    ? 'вы в голосовом канале'
                    : 'голосовой канал',
              ),
              if (inThisChannel &&
                  (voice.screenShareTiles.isNotEmpty ||
                      voice.cameraTiles.isNotEmpty))
                SizedBox(height: 240, child: _VideoStrip(voice: voice)),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.graphic_eq,
                            size: 64,
                            color: kAccent,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            inThisChannel
                                ? 'Подключено'
                                : 'Голосовой канал «${channel.name}»',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            inThisChannel
                                ? 'Микрофон ${voice.micEnabled ? 'включён' : 'выключен'}, '
                                      'звук ${voice.deafened ? 'выключен' : 'включён'}'
                                : 'Нажмите, чтобы войти. Микрофон включится сразу.',
                            style: const TextStyle(color: kTextMuted),
                            textAlign: TextAlign.center,
                          ),
                          if (voice.error != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              voice.error!,
                              style: const TextStyle(color: kDanger),
                              textAlign: TextAlign.center,
                            ),
                          ],
                          if (controller.callNotice != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              controller.callNotice!,
                              style: const TextStyle(color: kDanger),
                              textAlign: TextAlign.center,
                            ),
                          ],
                          const SizedBox(height: 20),
                          if (!inThisChannel)
                            ElevatedButton.icon(
                              onPressed: voice.connecting
                                  ? null
                                  : () => controller.joinVoice(channel),
                              icon: voice.connecting
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.headset_mic),
                              label: const Text('Подключиться'),
                            )
                          else
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 12,
                              runSpacing: 8,
                              children: [
                                FilledButton.icon(
                                  onPressed: voice.toggleMicrophone,
                                  icon: Icon(
                                    voice.micEnabled
                                        ? Icons.mic
                                        : Icons.mic_off,
                                  ),
                                  label: Text(
                                    voice.micEnabled
                                        ? 'Выключить микрофон'
                                        : 'Включить микрофон',
                                  ),
                                ),
                                if (voice.canVideo)
                                  OutlinedButton.icon(
                                    onPressed: voice.toggleCamera,
                                    icon: Icon(
                                      voice.cameraEnabled
                                          ? Icons.videocam
                                          : Icons.videocam_off,
                                    ),
                                    label: Text(
                                      voice.cameraEnabled
                                          ? 'Выключить камеру'
                                          : 'Включить камеру',
                                    ),
                                  ),
                                if (voice.canScreenShare)
                                  OutlinedButton.icon(
                                    onPressed: () =>
                                        _toggleScreenShare(context),
                                    icon: const Icon(Icons.screen_share),
                                    label: Text(
                                      voice.screenSharing
                                          ? 'Остановить показ'
                                          : 'Показать экран',
                                    ),
                                  ),
                                OutlinedButton.icon(
                                  onPressed: voice.toggleDeafen,
                                  icon: Icon(
                                    voice.deafened
                                        ? Icons.volume_off
                                        : Icons.volume_up,
                                  ),
                                  label: Text(
                                    voice.deafened
                                        ? 'Включить звук'
                                        : 'Оглушить',
                                  ),
                                ),
                                OutlinedButton.icon(
                                  onPressed: controller.leaveVoice,
                                  icon: const Icon(Icons.call_end),
                                  label: const Text('Выйти'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () => openSettings(
                                    context,
                                    controller,
                                    section: SettingsSection.voice,
                                  ),
                                  icon: const Icon(Icons.settings_voice),
                                  label: const Text('Микрофон'),
                                ),
                              ],
                            ),
                          if (inThisChannel) ...[
                            const SizedBox(height: 28),
                            const Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                'УЧАСТНИКИ',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: kTextMuted,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (voice.participants.isEmpty)
                              const Text(
                                'Пока никого',
                                style: TextStyle(color: kTextMuted),
                              )
                            else
                              Column(
                                children: [
                                  for (final participant in voice.participants)
                                    ListTile(
                                      dense: true,
                                      tileColor:
                                          voice.isSpeaking(participant.userId)
                                          ? kAccent.withValues(alpha: 0.22)
                                          : null,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      leading: CircleAvatar(
                                        radius: 14,
                                        backgroundColor: kAccent,
                                        child: Text(
                                          participant.name
                                              .substring(0, 1)
                                              .toUpperCase(),
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                      title: Text(participant.name),
                                      trailing: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (voice.isSpeaking(
                                            participant.userId,
                                          ))
                                            const Padding(
                                              padding: EdgeInsets.only(
                                                right: 6,
                                              ),
                                              child: Icon(
                                                Icons.graphic_eq,
                                                size: 16,
                                                color: kOnline,
                                              ),
                                            ),
                                          Icon(
                                            participant.selfMute
                                                ? Icons.mic_off
                                                : Icons.mic,
                                            size: 16,
                                            color: kTextMuted,
                                          ),
                                          if (participant.selfDeaf)
                                            const Padding(
                                              padding: EdgeInsets.only(left: 4),
                                              child: Icon(
                                                Icons.volume_off,
                                                size: 16,
                                                color: kTextMuted,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DmCallStatus extends StatelessWidget {
  const _DmCallStatus({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final voice = controller.voice;
    final error = voice.error ?? controller.callNotice;

    return Container(
      width: double.infinity,
      color: kSidebar,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          if (error == null)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            const Icon(Icons.error_outline, size: 18, color: kDanger),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              error ?? 'Подключение к звонку…',
              style: TextStyle(
                color: error == null ? kTextMuted : kDanger,
                fontSize: 12,
              ),
            ),
          ),
          if (error != null)
            TextButton(
              onPressed: controller.leaveVoice,
              child: const Text('Закрыть'),
            ),
        ],
      ),
    );
  }
}

class _DmCallPane extends StatefulWidget {
  const _DmCallPane({required this.controller, required this.channel});

  final AppController controller;
  final Channel channel;

  @override
  State<_DmCallPane> createState() => _DmCallPaneState();
}

class _DmCallPaneState extends State<_DmCallPane> {
  double _fraction = 0.55;

  Future<void> _toggleScreenShare() async {
    final voice = widget.controller.voice;
    if (voice.screenSharing) {
      await voice.toggleScreenShare();
      return;
    }

    String? sourceId;
    if (lkPlatformIsDesktop()) {
      final source = await showDialog<DesktopCapturerSource>(
        context: context,
        builder: (_) => ScreenSelectDialog(
          titleText: 'Что показать?',
          screenTabText: 'Весь экран',
          windowTabText: 'Окно',
          cancelText: 'Отмена',
          shareText: 'Показать',
        ),
      );
      if (source == null) return;
      sourceId = source.id;
    }

    await voice.toggleScreenShare(sourceId: sourceId);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxHeight = constraints.maxHeight;
        if (maxHeight <= 0) {
          return const SizedBox.shrink();
        }

        // Splitter занимает 12 px, поэтому его тоже вычитаем: иначе
        // на низком окне Column переполняется.
        const splitterHeight = 12.0;
        final available = (maxHeight - splitterHeight)
            .clamp(0.0, maxHeight)
            .toDouble();
        final minHeight = 220.0.clamp(0.0, available).toDouble();
        final maxCallHeight = (maxHeight - 180 - splitterHeight)
            .clamp(minHeight, available)
            .toDouble();
        final callHeight = (_fraction * maxHeight)
            .clamp(minHeight, maxCallHeight)
            .toDouble();

        return Column(
          children: [
            SizedBox(
              key: const ValueKey('dm-call-stage'),
              height: callHeight,
              child: _ActiveCall(
                controller: widget.controller,
                voice: widget.controller.voice,
                channel: widget.channel,
                showHeader: false,
                onScreenShare: _toggleScreenShare,
              ),
            ),
            MouseRegion(
              cursor: SystemMouseCursors.resizeUpDown,
              child: GestureDetector(
                key: const ValueKey('dm-call-splitter'),
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: (details) {
                  final next = (callHeight + details.delta.dy) / maxHeight;
                  setState(() {
                    _fraction = next
                        .clamp(minHeight / maxHeight, maxCallHeight / maxHeight)
                        .toDouble();
                  });
                },
                child: Container(
                  height: splitterHeight,
                  color: const Color(0xFF1E1F22),
                  alignment: Alignment.center,
                  child: Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFF4E5058),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: _TextChannel(
                controller: widget.controller,
                channel: widget.channel,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ActiveCall extends StatelessWidget {
  const _ActiveCall({
    required this.controller,
    required this.voice,
    required this.channel,
    required this.onScreenShare,
    this.onInvite,
    this.showHeader = true,
  });

  final AppController controller;
  final VoiceController voice;
  final Channel channel;
  final Future<void> Function() onScreenShare;
  final Future<void> Function()? onInvite;
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final people = _callPeople(controller, voice);
    final error = voice.error ?? controller.callNotice;

    return ColoredBox(
      color: Colors.black,
      child: Column(
        children: [
          if (showHeader)
            Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Color(0xFF1E1F22))),
              ),
              child: Row(
                children: [
                  Icon(
                    channel.isDm ? Icons.call : Icons.volume_up,
                    size: 18,
                    color: kTextMuted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      channel.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    '${people.length} ${_peopleWord(people.length)}',
                    style: const TextStyle(fontSize: 12, color: kTextMuted),
                  ),
                ],
              ),
            ),
          if (error != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: kSidebar,
              child: Text(
                error,
                textAlign: TextAlign.center,
                style: const TextStyle(color: kDanger, fontSize: 12),
              ),
            ),
          Expanded(
            child: _CallStage(controller: controller, voice: voice),
          ),
          if (onInvite != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: OutlinedButton.icon(
                onPressed: onInvite,
                icon: const Icon(Icons.person_add_alt_1, size: 18),
                label: const Text('Пригласить в сервер'),
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            color: const Color(0xFF0C0D0F),
            child: _CallControls(
              controller: controller,
              voice: voice,
              onScreenShare: onScreenShare,
            ),
          ),
        ],
      ),
    );
  }
}

class _CallStage extends StatelessWidget {
  const _CallStage({required this.controller, required this.voice});

  final AppController controller;
  final VoiceController voice;

  @override
  Widget build(BuildContext context) {
    final screens = voice.screenShareTiles;
    if (screens.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: screens.length == 1
              ? _ScreenShareTile(tile: screens.first, expanded: true)
              : GridView.builder(
                  padding: EdgeInsets.zero,
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 620,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 16 / 9,
                  ),
                  itemCount: screens.length,
                  itemBuilder: (context, index) =>
                      _ScreenShareTile(tile: screens[index], expanded: true),
                ),
        ),
      );
    }

    final cameras = voice.cameraTiles;
    if (cameras.isNotEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= 1100
              ? 3
              : constraints.maxWidth >= 620
              ? 2
              : 1;
          final rows = (cameras.length / columns).ceil();
          return GridView.builder(
            padding: const EdgeInsets.all(12),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: rows == 1 ? 16 / 9 : 1.45,
            ),
            itemCount: cameras.length,
            itemBuilder: (context, index) => _CameraTile(tile: cameras[index]),
          );
        },
      );
    }

    final people = _callPeople(controller, voice);
    if (people.isEmpty) {
      return const Center(
        child: Text('Подключение…', style: TextStyle(color: kTextMuted)),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth - 48;
        final columns = people.length == 1
            ? 1
            : constraints.maxWidth >= 900
            ? (people.length <= 3 ? people.length : 3)
            : constraints.maxWidth >= 560
            ? 2
            : 1;
        const spacing = 12.0;
        var tileWidth = (available - spacing * (columns - 1)) / columns;
        if (people.length == 1) {
          tileWidth = tileWidth.clamp(0.0, 760.0).toDouble();
        }
        tileWidth = tileWidth.clamp(120.0, 760.0).toDouble();

        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final person in people)
                  SizedBox(
                    width: tileWidth,
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: _CallTile(person: person),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Плитка участника без камеры: крупный аватар на градиенте и имя
/// внизу, как на референсе Discord. Говорящий обведён зелёным.
class _CallTile extends StatelessWidget {
  const _CallTile({required this.person});

  final _CallPerson person;

  @override
  Widget build(BuildContext context) {
    final color = _avatarColor(person.id);
    return AnimatedContainer(
      key: Key('call-tile-${person.id}'),
      duration: const Duration(milliseconds: 120),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color.withValues(alpha: 0.45), const Color(0xFF15161A)],
        ),
        border: Border.all(
          color: person.speaking ? kOnline : const Color(0x22FFFFFF),
          width: person.speaking ? 3 : 1,
        ),
      ),
      child: Stack(
        children: [
          Center(
            child: Container(
              width: 96,
              height: 96,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: Text(
                person.name.isEmpty
                    ? '?'
                    : person.name.substring(0, 1).toUpperCase(),
                style: const TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      person.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                if (person.muted)
                  const Padding(
                    padding: EdgeInsets.only(left: 6),
                    child: Icon(Icons.mic_off, size: 15, color: kDanger),
                  ),
                if (person.deafened)
                  const Padding(
                    padding: EdgeInsets.only(left: 4),
                    child: Icon(Icons.volume_off, size: 15, color: kDanger),
                  ),
              ],
            ),
          ),
          if (person.speaking)
            const Positioned(
              top: 10,
              right: 10,
              child: Icon(Icons.graphic_eq, size: 18, color: kOnline),
            ),
        ],
      ),
    );
  }
}

class _CameraTile extends StatelessWidget {
  const _CameraTile({required this.tile});

  final VideoTile tile;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Stack(
        fit: StackFit.expand,
        children: [
          VideoTrackRenderer(tile.track, fit: VideoViewFit.cover),
          Positioned(
            left: 8,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                tile.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CallControls extends StatelessWidget {
  const _CallControls({
    required this.controller,
    required this.voice,
    required this.onScreenShare,
  });

  final AppController controller;
  final VoiceController voice;
  final Future<void> Function() onScreenShare;

  Widget _group(List<Widget> children) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1F22),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }

  Widget _button({
    required IconData icon,
    required String tooltip,
    VoidCallback? onPressed,
    bool active = false,
    Color activeColor = kDanger,
  }) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 20),
      style: IconButton.styleFrom(
        backgroundColor: active ? activeColor : Colors.transparent,
        foregroundColor: active ? Colors.white : kTextPrimary,
        disabledForegroundColor: kTextMuted.withValues(alpha: 0.4),
        minimumSize: const Size(40, 40),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
    );
  }

  PopupMenuButton<String> _menu({
    required String tooltip,
    required List<PopupMenuEntry<String>> items,
    required ValueChanged<String> onSelected,
    Widget? icon,
  }) {
    return PopupMenuButton<String>(
      tooltip: tooltip,
      icon: icon ?? const Icon(Icons.arrow_drop_down, size: 18),
      color: const Color(0xFF111214),
      onSelected: onSelected,
      itemBuilder: (_) => items,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          _group([
            _button(
              icon: voice.micEnabled ? Icons.mic : Icons.mic_off,
              tooltip: voice.micEnabled
                  ? 'Выключить микрофон'
                  : 'Включить микрофон',
              onPressed: voice.toggleMicrophone,
              active: !voice.micEnabled,
            ),
            _menu(
              tooltip: 'Настройки микрофона',
              items: const [
                PopupMenuItem(value: 'voice', child: Text('Настройки голоса')),
                PopupMenuItem(value: 'test', child: Text('Проверка микрофона')),
              ],
              onSelected: (value) {
                if (value == 'test') {
                  openMicTest(context, controller);
                } else {
                  openSettings(
                    context,
                    controller,
                    section: SettingsSection.voice,
                  );
                }
              },
            ),
          ]),
          _group([
            _button(
              icon: voice.deafened ? Icons.volume_off : Icons.headset,
              tooltip: voice.deafened ? 'Включить звук' : 'Оглушить',
              onPressed: voice.toggleDeafen,
              active: voice.deafened,
            ),
            _button(
              icon: Icons.settings,
              tooltip: 'Настройки голоса',
              onPressed: () => openSettings(
                context,
                controller,
                section: SettingsSection.voice,
              ),
            ),
          ]),
          _group([
            if (voice.canVideo)
              _button(
                icon: voice.cameraEnabled ? Icons.videocam : Icons.videocam_off,
                tooltip: voice.cameraEnabled
                    ? 'Выключить камеру'
                    : 'Включить камеру',
                onPressed: voice.toggleCamera,
                active: voice.cameraEnabled,
                activeColor: kGreen,
              ),
            if (voice.canScreenShare)
              _button(
                icon: Icons.screen_share,
                tooltip: voice.screenSharing
                    ? 'Остановить показ'
                    : 'Показать экран',
                onPressed: () => onScreenShare(),
                active: voice.screenSharing,
                activeColor: kGreen,
              ),
            _menu(
              tooltip: 'Ещё',
              icon: const Icon(Icons.more_horiz, size: 20),
              items: const [
                PopupMenuItem(value: 'voice', child: Text('Настройки голоса')),
                PopupMenuItem(value: 'about', child: Text('О приложении')),
              ],
              onSelected: (value) => openSettings(
                context,
                controller,
                section: value == 'about'
                    ? SettingsSection.about
                    : SettingsSection.voice,
              ),
            ),
          ]),
          IconButton(
            tooltip: 'Покинуть звонок',
            onPressed: controller.leaveVoice,
            icon: const Icon(Icons.call_end, size: 22),
            style: IconButton.styleFrom(
              backgroundColor: kDanger,
              foregroundColor: Colors.white,
              minimumSize: const Size(48, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CallPerson {
  const _CallPerson({
    required this.id,
    required this.name,
    required this.speaking,
    required this.muted,
    required this.deafened,
  });

  final String id;
  final String name;
  final bool speaking;
  final bool muted;
  final bool deafened;
}

List<_CallPerson> _callPeople(AppController controller, VoiceController voice) {
  final self = controller.user;
  final people = <_CallPerson>[];

  if (self != null) {
    people.add(
      _CallPerson(
        id: self.id,
        name: self.name,
        speaking: voice.isSpeaking(self.id),
        muted: !voice.micEnabled,
        deafened: voice.deafened,
      ),
    );
  }

  for (final participant in voice.participants) {
    if (self != null && participant.userId == self.id) continue;
    people.add(
      _CallPerson(
        id: participant.userId,
        name: participant.name,
        speaking: voice.isSpeaking(participant.userId),
        muted: participant.selfMute,
        deafened: participant.selfDeaf,
      ),
    );
  }

  return people;
}

Color _avatarColor(String id) {
  const palette = [
    Color(0xFF5865F2),
    Color(0xFF3BA55D),
    Color(0xFFFAA61A),
    Color(0xFFED4245),
    Color(0xFFEB459E),
    Color(0xFF00A8FC),
  ];
  return palette[id.hashCode.abs() % palette.length];
}

String _peopleWord(int count) {
  final mod10 = count % 10;
  final mod100 = count % 100;
  if (mod10 == 1 && mod100 != 11) return 'участник';
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
    return 'участника';
  }
  return 'участников';
}

class _VideoStrip extends StatelessWidget {
  const _VideoStrip({required this.voice});

  final VoiceController voice;

  @override
  Widget build(BuildContext context) {
    final screens = voice.screenShareTiles;
    if (screens.isNotEmpty) {
      return ColoredBox(
        color: Colors.black,
        child: screens.length == 1
            ? _ScreenShareTile(tile: screens.first, expanded: true)
            : LayoutBuilder(
                builder: (context, constraints) {
                  // Две демонстрации показываем рядом, остальные — прокруткой.
                  final width = ((constraints.maxWidth - 24) / 2)
                      .clamp(160.0, 520.0)
                      .toDouble();
                  return ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.all(8),
                    itemCount: screens.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) =>
                        _ScreenShareTile(tile: screens[index], width: width),
                  );
                },
              ),
      );
    }

    final tiles = voice.cameraTiles;

    return ColoredBox(
      color: Colors.black,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.all(8),
        itemCount: tiles.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final tile = tiles[index];
          return ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 240,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  VideoTrackRenderer(tile.track, fit: VideoViewFit.cover),
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        tile.name,
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

void _openFullScreen(BuildContext context, VideoTrack track) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          title: const Text('Демонстрация экрана'),
        ),
        body: Center(child: VideoTrackRenderer(track)),
      ),
    ),
  );
}

class _ScreenShareTile extends StatelessWidget {
  const _ScreenShareTile({
    required this.tile,
    this.width,
    this.expanded = false,
  });

  final VideoTile tile;
  final double? width;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final content = GestureDetector(
      onTap: () => _openFullScreen(context, tile.track),
      child: Stack(
        fit: StackFit.expand,
        children: [
          VideoTrackRenderer(tile.track, fit: VideoViewFit.contain),
          Positioned(
            left: 8,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(tile.name, style: const TextStyle(fontSize: 11)),
            ),
          ),
          const Positioned(
            right: 8,
            top: 8,
            child: Icon(Icons.fullscreen, color: Colors.white70),
          ),
        ],
      ),
    );

    if (expanded) return SizedBox.expand(child: content);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(width: width, child: content),
    );
  }
}

class _ChannelHeader extends StatelessWidget {
  const _ChannelHeader({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFF1E1F22))),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: kTextMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 11, color: kTextMuted),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

class _NewDmDialog extends StatelessWidget {
  const _NewDmDialog({required this.members, required this.selfId});

  final List<GuildMember> members;
  final String selfId;

  @override
  Widget build(BuildContext context) {
    final others = members.where((m) => m.userId != selfId).toList();

    return AlertDialog(
      title: const Text('Новый диалог'),
      content: SizedBox(
        width: 320,
        child: others.isEmpty
            ? const Text(
                'В текущем сервере больше никого нет. Пригласите участника '
                'или выберите другой сервер.',
                style: TextStyle(color: kTextMuted),
              )
            : ListView.builder(
                shrinkWrap: true,
                itemCount: others.length,
                itemBuilder: (context, index) {
                  final member = others[index];
                  return ListTile(
                    dense: true,
                    leading: CircleAvatar(
                      radius: 14,
                      backgroundColor: kAccent,
                      child: Text(
                        member.name.substring(0, 1).toUpperCase(),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    title: Text(member.name),
                    subtitle: Text(
                      '@${member.username}',
                      style: const TextStyle(fontSize: 11, color: kTextMuted),
                    ),
                    onTap: () => Navigator.of(context).pop(member),
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
      ],
    );
  }
}

class _CreateChannelDialog extends StatefulWidget {
  const _CreateChannelDialog();

  @override
  State<_CreateChannelDialog> createState() => _CreateChannelDialogState();
}

class _CreateChannelDialogState extends State<_CreateChannelDialog> {
  final _name = TextEditingController();
  String _type = 'text';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Новый канал'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Название'),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'text', label: Text('Текстовый')),
              ButtonSegment(value: 'voice', label: Text('Голосовой')),
            ],
            selected: {_type},
            onSelectionChanged: (value) => setState(() => _type = value.first),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () {
            final name = _name.text.trim();
            if (name.isEmpty) return;
            Navigator.of(context).pop((name: name, type: _type));
          },
          child: const Text('Создать'),
        ),
      ],
    );
  }
}

Future<void> _showGuildInvite(
  BuildContext context,
  AppController controller,
) async {
  final code = await controller.createInvite();
  if (!context.mounted) return;

  if (code == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(controller.error ?? 'Не удалось создать приглашение'),
      ),
    );
    return;
  }

  await showDialog<void>(
    context: context,
    builder: (context) => InviteCodeDialog(code: code),
  );
}

Future<String?> _prompt(
  BuildContext context,
  String title,
  String label,
) async {
  final controller = TextEditingController();

  final result = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: InputDecoration(labelText: label),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: const Text('Создать'),
        ),
      ],
    ),
  );

  controller.dispose();
  return result;
}

/// Диалог создания группы: выбор друзей и необязательное имя.
Future<void> _createGroupChat(
  BuildContext context,
  AppController controller,
) async {
  final result = await showDialog<({List<String> ids, String? name})>(
    context: context,
    builder: (_) => _NewGroupDialog(controller: controller),
  );
  if (result == null || !context.mounted) return;

  final ok = await controller.createGroup(result.ids, result.name);
  if (!context.mounted) return;
  if (!ok) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(controller.error ?? 'Не удалось создать группу')),
    );
  }
}

class _NewGroupDialog extends StatefulWidget {
  const _NewGroupDialog({required this.controller});

  final AppController controller;

  @override
  State<_NewGroupDialog> createState() => _NewGroupDialogState();
}

class _NewGroupDialogState extends State<_NewGroupDialog> {
  final _name = TextEditingController();
  final Set<String> _selected = {};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selfId = widget.controller.user?.id ?? '';

    return AlertDialog(
      title: const Text('Новая группа'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'Название (необязательно)',
              ),
            ),
            const SizedBox(height: 12),
            ListenableBuilder(
              listenable: widget.controller.friends,
              builder: (context, _) {
                final friends = [
                  for (final entry in widget.controller.friends.view.friends)
                    if (entry.user.id != selfId) entry.user,
                ];

                if (friends.isEmpty) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Сначала добавьте друзей: группа собирается из них.',
                        style: TextStyle(color: kTextMuted),
                      ),
                      TextButton.icon(
                        onPressed: widget.controller.friends.load,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('Обновить'),
                      ),
                    ],
                  );
                }

                return SizedBox(
                  height: 280,
                  child: ListView.builder(
                    itemCount: friends.length,
                    itemBuilder: (context, index) {
                      final user = friends[index];
                      return CheckboxListTile(
                        dense: true,
                        value: _selected.contains(user.id),
                        title: Text(user.name),
                        subtitle: Text(
                          '@${user.username}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: kTextMuted,
                          ),
                        ),
                        onChanged: (checked) {
                          setState(() {
                            if (checked == true) {
                              _selected.add(user.id);
                            } else {
                              _selected.remove(user.id);
                            }
                          });
                        },
                      );
                    },
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            Text(
              'Выбрано ${_selected.length} · нужно минимум 2',
              style: const TextStyle(fontSize: 11, color: kTextMuted),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: _selected.length < 2
              ? null
              : () {
                  final name = _name.text.trim();
                  Navigator.of(context).pop((
                    ids: _selected.toList(),
                    name: name.isEmpty ? null : name,
                  ));
                },
          child: const Text('Создать'),
        ),
      ],
    );
  }
}

/// Участники группы: список, добавление и удаление.
class _GroupMembersDialog extends StatelessWidget {
  const _GroupMembersDialog({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final dm = controller.dm;
        if (dm == null) {
          return const AlertDialog(
            title: Text('Участники'),
            content: Text('Группа больше не открыта.'),
          );
        }

        return AlertDialog(
          title: const Text('Участники группы'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 280,
                  child: ListView(
                    children: [
                      for (final participant in dm.recipients)
                        ListTile(
                          dense: true,
                          leading: CircleAvatar(
                            radius: 14,
                            backgroundColor: kAccent,
                            child: Text(
                              participant.name.isEmpty
                                  ? '?'
                                  : participant.name
                                        .substring(0, 1)
                                        .toUpperCase(),
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          title: Text(participant.name),
                          subtitle: Text(
                            '@${participant.username}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: kTextMuted,
                            ),
                          ),
                          trailing: participant.userId == controller.user?.id
                              ? const Text(
                                  'вы',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: kTextMuted,
                                  ),
                                )
                              : IconButton(
                                  tooltip: 'Убрать из группы',
                                  icon: const Icon(
                                    Icons.person_remove,
                                    size: 18,
                                  ),
                                  onPressed: () =>
                                      _remove(context, dm.id, participant),
                                ),
                        ),
                    ],
                  ),
                ),
                if (dm.recipients.length < 10)
                  TextButton.icon(
                    onPressed: () => _add(context, dm),
                    icon: const Icon(Icons.person_add_alt, size: 18),
                    label: const Text('Добавить участника'),
                  )
                else
                  const Text(
                    'В группе уже 10 участников.',
                    style: TextStyle(fontSize: 11, color: kTextMuted),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Готово'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _remove(
    BuildContext context,
    String channelId,
    DmParticipant participant,
  ) async {
    final ok = await controller.removeDmMember(participant.userId);
    if (!context.mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(controller.error ?? 'Не удалось убрать')),
      );
    }
  }

  Future<void> _add(BuildContext context, DmChannel dm) async {
    final selfId = controller.user?.id ?? '';
    final inGroup = {for (final p in dm.recipients) p.userId};
    final candidates = [
      for (final entry in controller.friends.view.friends)
        if (entry.user.id != selfId && !inGroup.contains(entry.user.id))
          entry.user,
    ];

    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Все друзья уже в группе или их нет')),
      );
      return;
    }

    final user = await showDialog<User>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Добавить в группу'),
        content: SizedBox(
          width: 320,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: candidates.length,
            itemBuilder: (context, index) {
              final user = candidates[index];
              return ListTile(
                dense: true,
                title: Text(user.name),
                subtitle: Text(
                  '@${user.username}',
                  style: const TextStyle(fontSize: 11, color: kTextMuted),
                ),
                onTap: () => Navigator.of(context).pop(user),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Отмена'),
          ),
        ],
      ),
    );
    if (user == null || !context.mounted) return;

    final ok = await controller.addDmMember(user.id);
    if (!context.mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(controller.error ?? 'Не удалось добавить')),
      );
    }
  }
}
