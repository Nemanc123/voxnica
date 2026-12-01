import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/config.dart';
import 'models.dart';
import 'session_store.dart';

/// Ошибка API с машинным кодом и человекочитаемым текстом.
class ApiException implements Exception {
  const ApiException(this.status, this.code, this.message);

  final int status;
  final String code;
  final String message;

  bool get isUnauthorized => status == 401;

  @override
  String toString() => message;
}

/// HTTP-клиент.
///
/// Умеет одно важное: если access-токен истёк, один раз обновить его
/// через refresh и повторить запрос. Параллельные запросы ждут один refresh,
/// а не запускают пять.
class ApiClient {
  ApiClient({
    String? baseUrl,
    http.Client? client,
    SessionStore? store,
    this.requestTimeout = const Duration(seconds: 15),
  }) : baseUrl = (baseUrl ?? apiBaseUrl).replaceFirst(RegExp(r'/$'), ''),
       _http = client ?? http.Client(),
       _store = store ?? SessionStore();

  final String baseUrl;
  final http.Client _http;
  final SessionStore _store;
  final Duration requestTimeout;

  AuthSession? _session;
  Future<bool>? _refreshing;
  int _sessionEpoch = 0;

  User? get user => _session?.user;
  bool get isAuthenticated => _session != null;

  Future<void> restore() async {
    _session = await _store.load();
  }

  /// Токен для WebSocket. Обновляет access, если он скоро истечёт:
  /// шлюз живёт дольше токена, и при переподключении нужен свежий.
  Future<String> freshAccessToken() async {
    final session = _session;
    if (session == null) {
      throw const ApiException(401, 'unauthorized', 'Нужно войти заново');
    }

    final expiresAt = session.expiresAt;
    final soon =
        expiresAt != null &&
        DateTime.now().isAfter(expiresAt.subtract(const Duration(seconds: 30)));

    if (soon && await _refresh()) {
      final current = _session;
      if (current == null) {
        throw const ApiException(401, 'unauthorized', 'Нужно войти заново');
      }
      return current.accessToken;
    }

    final current = _session;
    if (current == null) {
      throw const ApiException(401, 'unauthorized', 'Нужно войти заново');
    }
    return current.accessToken;
  }

  Future<AuthSession> login(String login, String password) async {
    final json = await _request(
      'POST',
      '/auth/login',
      body: {'login': login, 'password': password},
      auth: false,
    );
    final session = AuthSession.fromJson(json!);
    await _setSession(session);
    return session;
  }

  Future<AuthSession> register({
    required String username,
    required String password,
    String? displayName,
  }) async {
    final body = <String, dynamic>{'username': username, 'password': password};
    if (displayName != null && displayName.trim().isNotEmpty) {
      body['display_name'] = displayName.trim();
    }

    final json = await _request(
      'POST',
      '/auth/register',
      body: body,
      auth: false,
    );
    final session = AuthSession.fromJson(json!);
    await _setSession(session);
    return session;
  }

  Future<void> logout() async {
    try {
      await _request('POST', '/auth/logout');
    } catch (_) {
      // Сеть могла умереть — локальную сессию всё равно очищаем.
    }
    await _clearSession();
  }

  Future<void> logoutAll() async {
    try {
      await _request('POST', '/auth/logout-all');
    } catch (_) {
      // Сеть могла умереть — локальную сессию всё равно очищаем.
    }
    await _clearSession();
  }

  /// Смена пароля. Сервер гасит все сессии, поэтому локальная тоже
  /// очищается: приложение вернётся на экран входа.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    await _request(
      'POST',
      '/auth/password',
      body: {'current_password': currentPassword, 'new_password': newPassword},
    );
    await _clearSession();
  }

  Future<List<UserSession>> sessions() async {
    final json = await _request('GET', '/auth/sessions');
    final raw = json?['sessions'] as List<dynamic>? ?? [];
    return raw.cast<Map<String, dynamic>>().map(UserSession.fromJson).toList();
  }

  Future<void> revokeSession(String sessionID) async {
    await _request('DELETE', '/auth/sessions/$sessionID');
  }

  Future<List<Guild>> listGuilds() async {
    final json = await _request('GET', '/guilds');
    final raw = json?['guilds'] as List<dynamic>? ?? [];
    return raw.cast<Map<String, dynamic>>().map(Guild.fromJson).toList();
  }

  Future<GuildDetail> createGuild(String name) async {
    final json = await _request('POST', '/guilds', body: {'name': name});
    return GuildDetail.fromJson(json!);
  }

  Future<GuildDetail> guildDetail(String guildId) async {
    final json = await _request('GET', '/guilds/$guildId');
    return GuildDetail.fromJson(json!);
  }

  Future<Channel> createChannel({
    required String guildId,
    required String name,
    required String type,
  }) async {
    final json = await _request(
      'POST',
      '/guilds/$guildId/channels',
      body: {'name': name, 'type': type},
    );
    return Channel.fromJson(json!);
  }

  Future<List<GuildMember>> members(String guildId) async {
    final json = await _request('GET', '/guilds/$guildId/members');
    final raw = json?['members'] as List<dynamic>? ?? [];
    return raw.cast<Map<String, dynamic>>().map(GuildMember.fromJson).toList();
  }

  /// Участники, которым виден канал. Сервер уже отфильтровал их по
  /// VIEW_CHANNEL, поэтому клиенту не нужно считать права самому.
  Future<List<GuildMember>> channelViewers(String channelId) async {
    final json = await _request('GET', '/channels/$channelId/viewers');
    final raw = json?['members'] as List<dynamic>? ?? [];
    return raw.cast<Map<String, dynamic>>().map(GuildMember.fromJson).toList();
  }

  /// Кто из участников сервера сейчас в сети.
  Future<Set<String>> guildPresence(String guildId) async {
    final json = await _request('GET', '/guilds/$guildId/presence');
    final raw = json?['online'] as List<dynamic>? ?? const [];
    return raw.whereType<String>().toSet();
  }

  /// Создаёт приглашение и возвращает код.
  ///
  /// Канал обязателен: в схеме `invites.channel_id NOT NULL`, сервер
  /// отвечает 400 без него.
  Future<String> createInvite(String guildId, String channelId) async {
    final json = await _request(
      'POST',
      '/guilds/$guildId/invites',
      body: {'channel_id': channelId},
    );
    return json!['code'] as String;
  }

  /// Вступает в сервер по коду приглашения.
  Future<String> joinByInvite(String code) async {
    final json = await _request(
      'POST',
      '/invites/${Uri.encodeComponent(code)}',
      body: const <String, dynamic>{},
    );
    return json?['guild_id'] as String? ?? '';
  }

  /// Все связи сразу: друзья, входящие, исходящие, блокировки.
  Future<FriendsView> relationships() async {
    final json = await _request('GET', '/relationships');
    return FriendsView.fromJson(json ?? const {});
  }

  /// Статусы друзей: `{"<user_id>": "online"|"offline"}`.
  Future<Map<String, String>> friendsPresence() async {
    final json = await _request('GET', '/relationships/presence');
    final raw = json?['presence'] as Map<String, dynamic>? ?? const {};
    return raw.map(
      (key, value) => MapEntry(key, value as String? ?? 'offline'),
    );
  }

  /// Поиск людей по логину или имени.
  Future<List<UserSearchResult>> searchUsers(String query) async {
    final json = await _request('GET', '/users/search', query: {'q': query});
    final raw = json?['users'] as List<dynamic>? ?? const [];
    return raw
        .cast<Map<String, dynamic>>()
        .map(UserSearchResult.fromJson)
        .toList();
  }

  /// Заявка в друзья.
  Future<void> sendFriendRequest(String userID) => _request(
    'POST',
    '/relationships/$userID',
    body: const {'action': 'request'},
  ).then((_) {});

  /// Принять входящую заявку.
  Future<void> acceptFriendRequest(String userID) => _request(
    'POST',
    '/relationships/$userID',
    body: const {'action': 'accept'},
  ).then((_) {});

  /// Удалить дружбу, отменить заявку или отклонить входящую.
  Future<void> removeRelationship(String userID) =>
      _request('DELETE', '/relationships/$userID').then((_) {});

  /// Заблокировать или разблокировать.
  Future<void> setBlocked(String userID, bool blocked) => _request(
    'PUT',
    '/relationships/$userID/block',
    body: {'blocked': blocked},
  ).then((_) {});

  Future<List<DmChannel>> listDms() async {
    final json = await _request('GET', '/dms');
    final raw = json?['channels'] as List<dynamic>? ?? [];
    return raw.cast<Map<String, dynamic>>().map(DmChannel.fromJson).toList();
  }

  Future<DmChannel> openDm(String userId) async {
    final json = await _request('POST', '/dms', body: {'user_id': userId});
    return DmChannel.fromJson(json!);
  }

  Future<DmChannel> createDmGroup(
    List<String> recipientIds, {
    String? name,
  }) async {
    final json = await _request(
      'POST',
      '/dms/group',
      body: {
        'recipient_ids': recipientIds,
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      },
    );
    return DmChannel.fromJson(json!);
  }

  Future<DmChannel> renameDm(String channelId, String? name) async {
    final json = await _request(
      'PATCH',
      '/dms/$channelId',
      body: {'name': name},
    );
    return DmChannel.fromJson(json!);
  }

  Future<DmChannel> addDmRecipient(String channelId, String userId) async {
    final json = await _request(
      'POST',
      '/dms/$channelId/recipients',
      body: {'user_id': userId},
    );
    return DmChannel.fromJson(json!);
  }

  Future<void> removeDmRecipient(String channelId, String userId) async {
    await _request('DELETE', '/dms/$channelId/recipients/$userId');
  }

  Future<void> inviteToCall(String channelId) async {
    await _request('POST', '/channels/$channelId/voice/invite');
  }

  Future<void> declineCall(String channelId) async {
    await _request('POST', '/channels/$channelId/voice/decline');
  }

  Future<List<Message>> messages(
    String channelId, {
    int before = 0,
    int? after,
    int limit = 50,
  }) async {
    final query = <String, String>{'limit': '$limit'};
    if (after != null) {
      query['after'] = '$after';
    } else {
      query['before'] = '$before';
    }
    final json = await _request(
      'GET',
      '/channels/$channelId/messages',
      query: query,
    );
    final raw = json?['messages'] as List<dynamic>? ?? [];
    return raw.cast<Map<String, dynamic>>().map(Message.fromJson).toList();
  }

  Future<Message> sendMessage(String channelId, String content) =>
      sendMessageWithAttachments(channelId, content, const []);

  Future<Message> sendMessageWithAttachments(
    String channelId,
    String content,
    List<PendingAttachment> attachments,
  ) async {
    final json = await _request(
      'POST',
      '/channels/$channelId/messages',
      body: {
        'content': content,
        'attachments': attachments.map((a) => a.toJson()).toList(),
      },
    );
    return Message.fromJson(json!);
  }

  Future<PresignResult> presignAttachment({
    required String channelId,
    required String filename,
    required String contentType,
    required int sizeBytes,
  }) async {
    final json = await _request(
      'POST',
      '/channels/$channelId/attachments/presign',
      body: {
        'filename': filename,
        'content_type': contentType,
        'size_bytes': sizeBytes,
      },
    );
    return PresignResult.fromJson(json!);
  }

  /// Загрузка идёт напрямую в S3 по подписанной ссылке, минуя Go-сервер.
  Future<void> uploadAttachment(
    PresignResult presign,
    List<int> bytes, {
    required String contentType,
  }) async {
    final response = await _http.put(
      Uri.parse(presign.uploadUrl),
      headers: {'Content-Type': contentType},
      body: bytes,
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        response.statusCode,
        'upload_failed',
        'Хранилище не приняло файл (код ${response.statusCode})',
      );
    }
  }

  Future<void> markRead(String channelId, int seq) async {
    await _request('POST', '/channels/$channelId/read', body: {'seq': seq});
  }

  Future<VoiceJoinInfo> voiceJoin(String channelId) async {
    final json = await _request(
      'POST',
      '/channels/$channelId/voice/join',
      body: <String, dynamic>{},
    );
    return VoiceJoinInfo.fromJson(json!);
  }

  Future<List<VoiceParticipant>> voiceParticipants(String channelId) async {
    final json = await _request('GET', '/channels/$channelId/voice');
    final raw = json?['participants'] as List<dynamic>? ?? [];
    return raw
        .cast<Map<String, dynamic>>()
        .map(VoiceParticipant.fromJson)
        .toList();
  }

  Future<void> voiceState(
    String channelId, {
    required bool selfMute,
    required bool selfDeaf,
  }) async {
    await _request(
      'PATCH',
      '/channels/$channelId/voice/state',
      body: {'self_mute': selfMute, 'self_deaf': selfDeaf},
    );
  }

  /// Прямая ссылка на скачивание. Требует заголовок Authorization,
  /// поэтому открывать её в браузере без токена нельзя.
  String attachmentUrl(String attachmentId) =>
      '$baseUrl/attachments/$attachmentId/download';

  Future<Map<String, dynamic>?> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    bool auth = true,
    bool retry = true,
  }) async {
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: query);
    final headers = <String, String>{'Content-Type': 'application/json'};

    if (auth) {
      final token = _session?.accessToken;
      if (token != null) headers['Authorization'] = 'Bearer $token';
    }

    late http.Response response;
    final payload = body == null ? null : jsonEncode(body);

    Future<http.Response> send() {
      switch (method) {
        case 'GET':
          return _http.get(uri, headers: headers);
        case 'POST':
          return _http.post(uri, headers: headers, body: payload);
        case 'PATCH':
          return _http.patch(uri, headers: headers, body: payload);
        // PUT нужен блокировке друзей: PUT /relationships/{id}/block.
        // Без него запрос падал в ArgumentError ещё до сети — блокировка
        // не отправлялась вовсе (нашлось при живом тесте 19.11.2026).
        case 'PUT':
          return _http.put(uri, headers: headers, body: payload);
        case 'DELETE':
          return _http.delete(uri, headers: headers);
        default:
          throw ArgumentError('Неизвестный метод $method');
      }
    }

    try {
      response = await send().timeout(requestTimeout);
    } on TimeoutException {
      throw const ApiException(
        0,
        'timeout',
        'Сервер не ответил вовремя. Проверьте соединение.',
      );
    }

    if (response.statusCode == 401 &&
        auth &&
        retry &&
        _session?.refreshToken != null) {
      if (await _refresh()) {
        return _request(
          method,
          path,
          body: body,
          query: query,
          auth: auth,
          retry: false,
        );
      }
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.bodyBytes.isEmpty) return null;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return decoded is Map<String, dynamic> ? decoded : null;
    }

    throw _parseError(response);
  }

  Future<bool> _refresh() {
    final running = _refreshing;
    if (running != null) return running;

    final future = _doRefresh();
    _refreshing = future;
    future.whenComplete(() {
      // Старый refresh не должен обнулить более новый.
      if (identical(_refreshing, future)) _refreshing = null;
    });
    return future;
  }

  Future<bool> _doRefresh() async {
    final epoch = _sessionEpoch;
    final refreshToken = _session?.refreshToken;
    if (refreshToken == null) return false;

    try {
      final json = await _request(
        'POST',
        '/auth/refresh',
        body: {'refresh_token': refreshToken},
        auth: false,
        retry: false,
      );
      if (json == null) return false;

      // Пока шёл refresh, пользователь мог выйти или войти другим аккаунтом.
      if (epoch != _sessionEpoch) return false;

      final session = AuthSession.fromJson(json);
      await _setSession(session);
      return true;
    } on ApiException catch (error) {
      // Только явный отказ сервера означает, что refresh больше не годится.
      // Таймаут или 5xx — это сеть; сессию сохраняем, иначе плохой канал
      // разлогинивает пользователя.
      if (epoch == _sessionEpoch &&
          (error.status == 401 || error.status == 403)) {
        await _clearSession();
      }
      return false;
    } catch (_) {
      // Сетевая ошибка без ответа сервера: сессию не трогаем.
      return false;
    }
  }

  Future<void> _setSession(AuthSession session) async {
    _sessionEpoch++;
    _refreshing = null;
    _session = session;
    await _store.save(session);
  }

  Future<void> _clearSession() async {
    _sessionEpoch++;
    _refreshing = null;
    _session = null;
    await _store.clear();
  }

  ApiException _parseError(http.Response response) {
    var code = 'http_${response.statusCode}';
    var message = 'Ошибка ${response.statusCode}';

    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final error = decoded is Map<String, dynamic> ? decoded['error'] : null;
      if (error is Map<String, dynamic>) {
        code = error['code'] as String? ?? code;
        message = error['message'] as String? ?? message;
      }
    } catch (_) {
      // Тело не JSON — оставляем общий текст.
    }

    return ApiException(response.statusCode, code, message);
  }
}
