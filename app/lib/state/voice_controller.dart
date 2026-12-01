import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show Helper;
import 'package:livekit_client/livekit_client.dart';
import 'package:volume_controller/volume_controller.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../core/app_log.dart';
import 'app_settings.dart';

/// Состояние голосового подключения.
///
/// Токен и адрес выдаёт наш API, дальше клиент соединяется с LiveKit
/// напрямую. Список участников берём из БД через API: LiveKit знает
/// только тех, кто уже в комнате, а нам нужны имена и статусы.

/// Один видеотрек в сетке: локальная камера или камера участника.
class VideoTile {
  const VideoTile({
    required this.track,
    required this.name,
    required this.isLocal,
  });

  final VideoTrack track;
  final String name;
  final bool isLocal;
}

class VoiceController extends ChangeNotifier {
  VoiceController(this.api, this.settings);

  /// Канал к MainActivity: foreground service, без которого Android 14+
  /// не разрешает захват экрана.
  static const MethodChannel _screenShareChannel = MethodChannel(
    'voxnica/screen_share',
  );
  static const MethodChannel _audioChannel = MethodChannel('voxnica/audio');

  final ApiClient api;
  final AppSettings settings;

  Room? _room;
  EventsListener<RoomEvent>? _listener;
  String? _channelId;
  List<VoiceParticipant> _participants = const [];
  Set<String> _speaking = const {};
  bool _connecting = false;
  int _joinEpoch = 0;
  bool _micEnabled = false;
  bool _deafened = false;
  bool _cameraEnabled = false;
  bool _screenSharing = false;
  bool _canVideo = false;
  bool _canScreenShare = false;
  String? _error;

  /// Системный mute Windows: при выключенном звуке удалённые треки
  /// останавливаем, иначе WebRTC может продолжать играть через свою сессию.
  Timer? _systemAudioTimer;
  bool _systemMuted = false;
  int _systemAudioGeneration = 0;
  bool _checkingSystemAudio = false;

  /// Смена устройств вывода: при подключении/отключении монитора Windows
  /// может переключить WebRTC на другое устройство. Слушаем onDeviceChange
  /// и возвращаем выбранное в настройках устройство.
  StreamSubscription<List<MediaDevice>>? _deviceSub;
  Timer? _deviceTimer;
  bool _handlingDuplicateIdentity = false;

  /// Страховка от P-71: после полного reconnect LiveKit 2.13.2 иногда
  /// оставляет микрофон неопубликованным. Раз в 5 секунд проверяем
  /// публикацию и пересоздаём её, если трек потерян.
  Timer? _micWatchdog;
  bool _micBusy = false;

  /// Уровень своего микрофона 0..1 — для индикатора «вас слышно».
  double _micLevel = 0;

  List<MediaDevice> _audioInputs = const [];
  List<MediaDevice> _audioOutputs = const [];
  List<MediaDevice> _videoInputs = const [];
  String? _selectedMicId;
  String? _selectedOutputId;
  String? _selectedCameraId;

  /// Настройки захвата звука.
  ///
  /// Явно, а не «как в SDK по умолчанию»: по умолчанию включены
  /// voiceIsolation и typingNoiseDetection, которые на Android и в
  /// эмуляторе дают металлический призвук; highPassFilter наоборот
  /// полезен — убирает гул стола и вентилятора.
  AudioCaptureOptions get _captureOptions => AudioCaptureOptions(
    deviceId: _selectedMicId ?? settings.micDeviceId,
    echoCancellation: settings.echoCancellation,
    noiseSuppression: settings.noiseSuppression,
    autoGainControl: settings.autoGainControl,
    highPassFilter: true,
    voiceIsolation: false,
    typingNoiseDetection: false,
    // Не останавливать захват при mute. Иначе после mute/unmute или
    // переподключения LiveKit пытается переопубликовать уже остановленный
    // трек и падает с `addTransceiver(): track is null` (P-71): человек
    // слышит остальных, но его самого больше не слышит никто.
    stopAudioCaptureOnMute: false,
  );

  CameraCaptureOptions get cameraOptions => CameraCaptureOptions(
    deviceId: _selectedCameraId ?? settings.cameraDeviceId,
    params: settings.cameraResolution == '1080p'
        ? VideoParametersPresets.h1080_169
        : VideoParametersPresets.h720_169,
    maxFrameRate: settings.cameraFps.toDouble(),
  );

  String? get channelId => _channelId;
  List<VoiceParticipant> get participants => _participants;
  bool get connecting => _connecting;
  bool get micEnabled => _micEnabled;
  bool get deafened => _deafened;
  bool get cameraEnabled => _cameraEnabled;
  bool get screenSharing => _screenSharing;
  bool get canVideo => _canVideo;
  bool get canScreenShare => _canScreenShare;
  bool get connected => _room != null;
  String? get error => _error;
  bool get noiseSuppression => settings.noiseSuppression;
  bool get autoGainControl => settings.autoGainControl;
  bool get echoCancellation => settings.echoCancellation;
  double get outputVolume => settings.outputVolume;
  double get micLevel => _micLevel;
  List<MediaDevice> get audioInputs => _audioInputs;
  List<MediaDevice> get audioOutputs => _audioOutputs;
  List<MediaDevice> get videoInputs => _videoInputs;
  String? get selectedMicId => _selectedMicId;
  String? get selectedOutputId => _selectedOutputId;
  String? get selectedCameraId => _selectedCameraId;
  String get cameraResolution => settings.cameraResolution;
  int get cameraFps => settings.cameraFps;
  bool get mirrorPreview => settings.mirrorPreview;

  /// Трек виден, только если он не замьючен.
  ///
  /// `setCameraEnabled(false)` не удаляет публикацию, а мьютит её.
  /// Без этой проверки в сетке остаётся последний кадр выключенной камеры.
  bool _isLive(TrackPublication publication) {
    final track = publication.track;
    return track != null && !publication.muted && !track.muted;
  }

  /// Локальная камера — для превью в сетке.
  LocalVideoTrack? get localCameraTrack {
    final participant = _room?.localParticipant;
    if (participant == null || !_cameraEnabled) return null;

    for (final publication in participant.videoTrackPublications) {
      if (publication.source == TrackSource.camera &&
          _isLive(publication) &&
          publication.track is LocalVideoTrack) {
        return publication.track as LocalVideoTrack;
      }
    }
    return null;
  }

  /// Камеры других участников.
  List<VideoTrack> get remoteCameraTracks {
    final out = <VideoTrack>[];
    final participants = _room?.remoteParticipants.values;
    if (participants == null) return out;

    for (final participant in participants) {
      for (final publication in participant.videoTrackPublications) {
        final track = publication.track;
        if (publication.source == TrackSource.camera &&
            track != null &&
            _isLive(publication)) {
          out.add(track);
        }
      }
    }
    return out;
  }

  /// Камеры для сетки: локальная и чужие, с именами.
  List<VideoTile> get cameraTiles {
    final out = <VideoTile>[];

    final local = localCameraTrack;
    if (local != null) {
      out.add(VideoTile(track: local, name: 'Вы', isLocal: true));
    }

    final participants = _room?.remoteParticipants.values;
    if (participants == null) return out;

    for (final participant in participants) {
      for (final publication in participant.videoTrackPublications) {
        final track = publication.track;
        if (publication.source == TrackSource.camera &&
            track != null &&
            _isLive(publication)) {
          out.add(
            VideoTile(
              track: track,
              name: participant.name.isEmpty
                  ? participant.identity
                  : participant.name,
              isLocal: false,
            ),
          );
        }
      }
    }

    return out;
  }

  /// Демонстрации экрана: своя и чужие. Показываем все одновременно:
  /// у каждого участника может быть свой показ.
  List<VideoTile> get screenShareTiles {
    final out = <VideoTile>[];

    final local = _room?.localParticipant;
    if (local != null) {
      for (final publication in local.videoTrackPublications) {
        if (publication.source == TrackSource.screenShareVideo &&
            _isLive(publication) &&
            publication.track is VideoTrack) {
          out.add(
            VideoTile(
              track: publication.track as VideoTrack,
              name: 'Вы',
              isLocal: true,
            ),
          );
        }
      }
    }

    final participants = _room?.remoteParticipants.values;
    if (participants == null) return out;

    for (final participant in participants) {
      for (final publication in participant.videoTrackPublications) {
        final track = publication.track;
        if (publication.source == TrackSource.screenShareVideo &&
            track is VideoTrack &&
            _isLive(publication)) {
          out.add(
            VideoTile(
              track: track as VideoTrack,
              name: participant.name.isEmpty
                  ? participant.identity
                  : participant.name,
              isLocal: false,
            ),
          );
        }
      }
    }
    return out;
  }

  /// Настройки захвата для теста: mute не должен останавливать трек.
  @visibleForTesting
  AudioCaptureOptions get captureOptionsForTest => _captureOptions;

  bool isSpeaking(String userId) => _speaking.contains(userId);

  Future<void> join(String channelId) async {
    await leave();

    final epoch = ++_joinEpoch;
    AppLog.info('voice join channel=$channelId');
    _channelId = channelId;
    _connecting = true;
    _error = null;
    notifyListeners();

    Room? pending;
    var attached = false;
    try {
      final info = await api.voiceJoin(channelId);
      if (epoch != _joinEpoch) return;

      final room = Room(
        roomOptions: RoomOptions(
          defaultAudioCaptureOptions: _captureOptions,
          defaultAudioOutputOptions: AudioOutputOptions(
            deviceId: _selectedOutputId ?? settings.outputDeviceId,
          ),
          defaultCameraCaptureOptions: cameraOptions,
          defaultScreenShareCaptureOptions: ScreenShareCaptureOptions(
            // 720p/15 и 1.5 Мбит/с вместо 1080p/2.5 Мбит/с: на слабом
            // Wi-Fi публикация экрана чаще получает `publish time out`,
            // и зрители не видят демонстрацию.
            params: VideoParametersPresets.screenShareH720FPS15,
          ),
          adaptiveStream: true,
          dynacast: true,
        ),
      );
      pending = room;
      await room.connect(info.url, info.token);
      if (epoch != _joinEpoch) {
        await room.disconnect();
        await room.dispose();
        return;
      }

      AppLog.info('voice joined channel=$channelId');
      _room = room;
      attached = true;
      _startDeviceMonitor();
      _startMicWatchdog();
      _startSystemAudioMonitor();
      _canVideo = info.canVideo;
      _canScreenShare = info.canScreenShare;
      _listener = room.createListener()
        ..on<RoomReconnectingEvent>((_) {
          AppLog.info('room reconnecting');
        })
        ..on<RoomReconnectedEvent>((_) {
          AppLog.info('room reconnected');
          unawaited(_scheduleMicCheck());
          unawaited(_resubscribeScreenShares());
        })
        ..on<RoomDisconnectedEvent>((event) {
          AppLog.info('room disconnected reason=${event.reason}');
          if (event.reason == DisconnectReason.duplicateIdentity) {
            unawaited(_onDuplicateIdentity());
          }
        })
        ..on<ParticipantConnectedEvent>((event) {
          AppLog.info(
            'participant connected identity=${event.participant.identity}',
          );
        })
        ..on<ParticipantDisconnectedEvent>((event) {
          AppLog.info(
            'participant disconnected identity=${event.participant.identity}',
          );
          unawaited(_scheduleMicCheck());
        })
        ..on<LocalTrackPublishedEvent>((event) {
          AppLog.info(
            'local track published kind=${event.publication.kind} '
            'source=${event.publication.source}',
          );
        })
        ..on<ActiveSpeakersChangedEvent>((event) {
          _speaking = event.speakers.map((p) => p.identity).toSet();

          // Уровень своего микрофона: LiveKit присылает его в этом же
          // событии для говорящих. Если нас нет в списке — тишина.
          final selfId = room.localParticipant?.identity;
          _micLevel = 0;
          for (final speaker in event.speakers) {
            if (speaker.identity == selfId) {
              _micLevel = speaker.audioLevel.clamp(0.0, 1.0);
              break;
            }
          }
          notifyListeners();
        })
        ..on<TrackPublishedEvent>((event) {
          if (event.publication.kind == TrackType.VIDEO &&
              event.publication.source == TrackSource.screenShareVideo) {
            AppLog.info(
              'screen share published participant=${event.participant.identity} '
              'sid=${event.publication.sid}',
            );
            unawaited(_ensureScreenShareSubscribed(event.publication));
          }
        })
        ..on<TrackSubscribedEvent>((event) async {
          AppLog.info(
            'track subscribed kind=${event.track.kind} '
            'participant=${event.participant.identity} '
            'sid=${event.publication.sid}',
          );
          if (event.track is RemoteAudioTrack) {
            if (_deafened) {
              // Пока оглушены, новый аудиотрек не должен играть.
              AppLog.info(
                'track unsubscribed while deafened sid=${event.publication.sid}',
              );
              await event.publication.unsubscribe();
            } else {
              await _setTrackVolume(
                event.track as RemoteAudioTrack,
                _systemMuted ? 0 : settings.outputVolume,
              );
            }
          }
          notifyListeners();
        })
        ..on<TrackUnsubscribedEvent>((event) {
          AppLog.info(
            'track unsubscribed participant=${event.participant.identity} '
            'sid=${event.publication.sid}',
          );
          notifyListeners();
        })
        // Выключение чужой камеры/экрана — это mute, а не unsubscribe.
        ..on<TrackMutedEvent>((event) {
          AppLog.info(
            'track muted kind=${event.publication.kind} '
            'local=${event.participant is LocalParticipant}',
          );
          notifyListeners();
        })
        ..on<TrackUnmutedEvent>((event) {
          AppLog.info(
            'track unmuted kind=${event.publication.kind} '
            'local=${event.participant is LocalParticipant}',
          );
          notifyListeners();
        });

      if (info.canSpeak) {
        if (epoch != _joinEpoch) return;
        await room.localParticipant?.setMicrophoneEnabled(
          true,
          audioCaptureOptions: _captureOptions,
        );
        _micEnabled = true;
        await loadAudioDevices();
        if (epoch != _joinEpoch) return;
      }

      if (epoch != _joinEpoch) return;
      await _applyOutputVolume();
      if (epoch != _joinEpoch) return;
      await refreshParticipants();
    } catch (e, st) {
      if (epoch != _joinEpoch) {
        // Пока подключались, пользователь вышел или выбрал другой канал.
        // Комнату, ещё не попавшую в _room, закрываем здесь.
        if (!attached && pending != null) {
          await pending.disconnect();
          await pending.dispose();
        }
        return;
      }
      AppLog.error(e, st, context: 'voice join channel=$channelId');
      _error = 'Не удалось подключиться: $e';
      await _listener?.dispose();
      _listener = null;
      await _room?.disconnect();
      _room = null;
      _systemAudioTimer?.cancel();
      _systemAudioTimer = null;
      _systemAudioGeneration++;
      _systemMuted = false;
      _micEnabled = false;
      _deafened = false;
    } finally {
      if (epoch == _joinEpoch) {
        _connecting = false;
        notifyListeners();
      }
    }
  }

  Future<void> refreshParticipants() async {
    final id = _channelId;
    if (id == null) return;

    try {
      _participants = await api.voiceParticipants(id);
      notifyListeners();
    } catch (_) {
      // Список обновится при следующем событии.
    }
  }

  /// Список устройств ввода и вывода. Заполняется при старте и входе в канал.
  Future<void> loadAudioDevices() async {
    try {
      _audioInputs = await Hardware.instance.audioInputs();
    } catch (_) {
      _audioInputs = const [];
    }
    try {
      _audioOutputs = await Hardware.instance.audioOutputs();
    } catch (_) {
      _audioOutputs = const [];
    }

    final savedMic = settings.micDeviceId;
    if (savedMic != null &&
        _audioInputs.any((device) => device.deviceId == savedMic)) {
      _selectedMicId = savedMic;
    } else if (_selectedMicId == null ||
        !_audioInputs.any((device) => device.deviceId == _selectedMicId)) {
      _selectedMicId = Hardware.instance.selectedAudioInput?.deviceId;
    }

    final output = _pickOutputDevice(_audioOutputs);
    if (output != null) {
      await _applyOutputDevice(output);
    } else {
      _selectedOutputId = null;
    }

    notifyListeners();
  }

  /// Выбрать устройство вывода: сначала сохранённое в настройках, затем
  /// текущее, затем системное/первое. Если сохранённое устройство временно
  /// исчезло (монитор отключили), возвращаемся к нему, когда оно появится.
  MediaDevice? _pickOutputDevice(List<MediaDevice> outputs) => pickOutputDevice(
    outputs: outputs,
    preferredId: settings.outputDeviceId,
    currentId: _selectedOutputId,
    systemId: Hardware.instance.selectedAudioOutput?.deviceId,
  );

  @visibleForTesting
  static MediaDevice? pickOutputDevice({
    required List<MediaDevice> outputs,
    required String? preferredId,
    required String? currentId,
    required String? systemId,
  }) {
    if (outputs.isEmpty) return null;

    MediaDevice? byId(String? id) {
      if (id == null) return null;
      for (final device in outputs) {
        if (device.deviceId == id) return device;
      }
      return null;
    }

    final preferred = byId(preferredId);
    if (preferred != null) return preferred;

    final current = byId(currentId);
    if (current != null) return current;

    final hardware = byId(systemId);
    if (hardware != null) return hardware;

    return outputs.first;
  }

  /// Применить устройство вывода к активной комнате.
  Future<bool> _applyOutputDevice(
    MediaDevice device, {
    bool throwOnError = false,
  }) async {
    _selectedOutputId = device.deviceId;
    final room = _room;
    if (room == null) return true;

    try {
      await room.setAudioOutputDevice(device);
      AppLog.info(
        'audio output applied id=${device.deviceId} label=${device.label}',
      );
      return true;
    } catch (e, st) {
      AppLog.error(e, st, context: 'audio output id=${device.deviceId}');
      if (throwOnError) rethrow;
      return false;
    }
  }

  /// Слушать смену устройств: при подключении/отключении монитора Windows
  /// может переключить WebRTC на другое устройство вывода.
  void _startDeviceMonitor() {
    _deviceSub ??= Hardware.instance.onDeviceChange.stream.listen((devices) {
      // Приходит пачкой событий — склеиваем в одно применение.
      _deviceTimer?.cancel();
      _deviceTimer = Timer(const Duration(milliseconds: 400), () {
        unawaited(_onDevicesChanged(devices));
      });
    });
  }

  void _stopDeviceMonitor() {
    _deviceTimer?.cancel();
    _deviceTimer = null;
    _deviceSub?.cancel();
    _deviceSub = null;
  }

  Future<void> _onDevicesChanged(List<MediaDevice> devices) async {
    final outputs = devices
        .where((device) => device.kind == 'audiooutput')
        .toList();
    if (outputs.isEmpty) {
      _audioOutputs = const [];
      notifyListeners();
      return;
    }

    _audioOutputs = outputs;
    final device = _pickOutputDevice(outputs);
    if (device == null) return;

    final preferred = settings.outputDeviceId;
    AppLog.info(
      'audio output devices changed count=${outputs.length} '
      'selected=${device.deviceId} label=${device.label}'
      '${preferred != null && preferred != device.deviceId ? " preferred=$preferred" : ""}',
    );
    await _applyOutputDevice(device);
    notifyListeners();
  }

  Future<void> loadVideoDevices() async {
    try {
      _videoInputs = await Hardware.instance.videoInputs();
    } catch (_) {
      _videoInputs = const [];
    }

    final saved = settings.cameraDeviceId;
    if (saved != null &&
        _videoInputs.any((device) => device.deviceId == saved)) {
      _selectedCameraId = saved;
    } else if (_selectedCameraId == null ||
        !_videoInputs.any((device) => device.deviceId == _selectedCameraId)) {
      _selectedCameraId = Hardware.instance.selectedVideoInput?.deviceId;
    }

    notifyListeners();
  }

  /// Переключить микрофон (гарнитура вместо встроенного).
  Future<void> selectMicrophone(MediaDevice device) async {
    _selectedMicId = device.deviceId;
    settings.micDeviceId = device.deviceId;
    await settings.save();

    final room = _room;
    if (room != null) {
      try {
        await room.setAudioInputDevice(device);
        if (_micEnabled) {
          await room.localParticipant?.setMicrophoneEnabled(
            true,
            audioCaptureOptions: _captureOptions,
          );
        }
        _error = null;
      } catch (e) {
        _error = 'Микрофон недоступен: $e';
      }
    }
    notifyListeners();
  }

  /// Переключить устройство вывода.
  Future<void> selectAudioOutput(MediaDevice device) async {
    _selectedOutputId = device.deviceId;
    settings.outputDeviceId = device.deviceId;
    await settings.save();

    final room = _room;
    if (room != null) {
      try {
        await _applyOutputDevice(device, throwOnError: true);
        _error = null;
      } catch (e) {
        _error = 'Устройство вывода недоступно: $e';
      }
    }
    notifyListeners();
  }

  Future<void> setNoiseSuppression(bool value) async {
    if (settings.noiseSuppression == value) return;
    settings.noiseSuppression = value;
    await settings.save();
    await _restartMicrophone();
    notifyListeners();
  }

  Future<void> setAutoGainControl(bool value) async {
    if (settings.autoGainControl == value) return;
    settings.autoGainControl = value;
    await settings.save();
    await _restartMicrophone();
    notifyListeners();
  }

  Future<void> setEchoCancellation(bool value) async {
    if (settings.echoCancellation == value) return;
    settings.echoCancellation = value;
    await settings.save();
    await _restartMicrophone();
    notifyListeners();
  }

  Future<void> setOutputVolume(double value) async {
    final next = value.clamp(0.0, 1.0).toDouble();
    if ((settings.outputVolume - next).abs() < 0.001) return;
    settings.outputVolume = next;
    await settings.save();
    await _applyOutputVolume();
    notifyListeners();
  }

  Future<void> selectCamera(MediaDevice device) async {
    AppLog.info('camera select label=${device.label}');
    _selectedCameraId = device.deviceId;
    settings.cameraDeviceId = device.deviceId;
    await settings.save();

    final room = _room;
    if (room != null) {
      try {
        await room.setVideoInputDevice(device);
        if (_cameraEnabled) await _restartCamera();
        _error = null;
      } catch (e) {
        _error = 'Камера недоступна: $e';
      }
    }
    notifyListeners();
  }

  Future<void> setCameraResolution(String value) async {
    final next = value == '1080p' ? '1080p' : '720p';
    if (settings.cameraResolution == next) return;
    settings.cameraResolution = next;
    await settings.save();
    await _restartCamera();
    notifyListeners();
  }

  Future<void> setCameraFps(int value) async {
    final next = value == 15 ? 15 : 30;
    if (settings.cameraFps == next) return;
    settings.cameraFps = next;
    await settings.save();
    await _restartCamera();
    notifyListeners();
  }

  Future<void> setMirrorPreview(bool value) async {
    if (settings.mirrorPreview == value) return;
    settings.mirrorPreview = value;
    await settings.save();
    notifyListeners();
  }

  Future<void> _restartCamera() async {
    final room = _room;
    if (room == null || !_cameraEnabled) return;

    AppLog.info('camera restart requested');
    try {
      await room.localParticipant?.setCameraEnabled(false);
      await room.localParticipant?.setCameraEnabled(
        true,
        cameraCaptureOptions: cameraOptions,
      );
      _error = null;
      AppLog.info('camera restart ok');
    } catch (e, st) {
      AppLog.error(e, st, context: 'camera restart');
      _cameraEnabled = false;
      _error = 'Не удалось применить настройки камеры: $e';
    }
  }

  /// Пересоздаём дорожку: LiveKit применяет настройки захвата только при
  /// публикации, на лету их не поменять.
  Future<void> _restartMicrophone() async {
    final room = _room;
    final participant = room?.localParticipant;
    if (participant == null || !_micEnabled || _micBusy) return;

    _micBusy = true;
    try {
      // mute теперь не останавливает трек (stopAudioCaptureOnMute: false),
      // поэтому setMicrophoneEnabled(false) не пересоздаст захват с новыми
      // настройками. Снимаем публикацию целиком и публикуем заново.
      final publication = participant.getTrackPublicationBySource(
        TrackSource.microphone,
      );
      if (publication != null) {
        await participant.removePublishedTrack(publication.sid);
      }
      await participant.setMicrophoneEnabled(
        true,
        audioCaptureOptions: _captureOptions,
      );
      _error = null;
    } catch (e) {
      _error = 'Не удалось применить настройки микрофона: $e';
    } finally {
      _micBusy = false;
    }
  }

  /// Экран иногда публикуется, но подписчик не успевает подписаться
  /// (track cannot be found / notFoundTimeout в LiveKit). Повторяем
  /// подписку на новую публикацию и после reconnect.
  Future<void> _ensureScreenShareSubscribed(
    RemoteTrackPublication publication,
  ) async {
    if (publication.subscribed) return;

    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (publication.subscribed) return;

    try {
      await publication.subscribe();
      AppLog.info('screen share subscribe requested sid=${publication.sid}');
    } catch (e, st) {
      AppLog.error(e, st, context: 'screen share subscribe');
    }
  }

  Future<void> _resubscribeScreenShares() async {
    final room = _room;
    if (room == null) return;

    for (final participant in room.remoteParticipants.values) {
      for (final publication in participant.videoTrackPublications) {
        if (publication.source == TrackSource.screenShareVideo &&
            !publication.subscribed) {
          await _ensureScreenShareSubscribed(publication);
        }
      }
    }
  }

  void _startMicWatchdog() {
    _micWatchdog?.cancel();
    _micWatchdog = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_ensureMicrophonePublished());
    });
  }

  void _stopMicWatchdog() {
    _micWatchdog?.cancel();
    _micWatchdog = null;
  }

  Future<void> _scheduleMicCheck() async {
    // Даём LiveKit завершить reconnect/rePublishAllTracks.
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await _ensureMicrophonePublished();
  }

  /// После полного reconnect LiveKit 2.13.2 может оставить микрофон
  /// неопубликованным (`addTransceiver(): track is null`). Если пользователь
  /// не выключал микрофон, публикуем его заново.
  Future<void> _ensureMicrophonePublished() async {
    final room = _room;
    final participant = room?.localParticipant;
    if (participant == null || !_micEnabled || _micBusy) return;

    final publication = participant.getTrackPublicationBySource(
      TrackSource.microphone,
    );
    final track = publication?.track;
    final broken = publication == null || track == null || !track.isActive;
    if (!broken) return;

    _micBusy = true;
    try {
      AppLog.info(
        'mic watchdog: republish publication=${publication?.sid ?? 'none'}',
      );
      if (publication != null) {
        await participant.removePublishedTrack(publication.sid, notify: false);
      }
      await participant.setMicrophoneEnabled(
        true,
        audioCaptureOptions: _captureOptions,
      );
      AppLog.info('mic watchdog: republished');
    } catch (e, st) {
      AppLog.error(e, st, context: 'mic watchdog');
    } finally {
      _micBusy = false;
    }
  }

  Future<void> _applyOutputVolume() async {
    await _setRemoteAudioEnabled(!_deafened && !_systemMuted);
  }

  Future<void> _setTrackVolume(RemoteAudioTrack track, double volume) async {
    try {
      await Helper.setVolume(volume, track.mediaStreamTrack);
      AppLog.info('track volume=$volume sid=${track.sid ?? '?'}');
    } catch (e, st) {
      // Громкость — не критично для соединения, но ошибку видно в логе.
      AppLog.error(e, st, context: 'track volume=$volume sid=${track.sid}');
    }
  }

  Future<void> toggleMicrophone() async {
    final room = _room;
    if (room == null || _micBusy) return;

    final next = !_micEnabled;
    AppLog.info('mic toggle requested next=$next');
    _micBusy = true;
    try {
      await room.localParticipant?.setMicrophoneEnabled(
        next,
        audioCaptureOptions: _captureOptions,
      );
      _micEnabled = next;
      _error = null;
      AppLog.info('mic toggle ok enabled=$_micEnabled');

      // Включение микрофона не снимает «Оглушить»: иначе телефон с
      // выключенным микрофоном и включённым звуком начинает играть
      // собеседника в динамик, микрофон ловит его и получается эхо.
    } catch (e, st) {
      AppLog.error(e, st, context: 'mic toggle next=$next');
      _error = 'Микрофон недоступен: $e';
    } finally {
      _micBusy = false;
    }

    await _pushState();
    notifyListeners();
  }

  Future<void> toggleCamera() async {
    final room = _room;
    if (room == null || !_canVideo) return;

    final next = !_cameraEnabled;
    AppLog.info('camera toggle requested next=$next');
    try {
      await room.localParticipant?.setCameraEnabled(
        next,
        cameraCaptureOptions: cameraOptions,
      );
      _cameraEnabled = next;
      _error = null;
      AppLog.info('camera toggle ok enabled=$_cameraEnabled');
    } catch (e, st) {
      AppLog.error(e, st, context: 'camera toggle next=$next');
      _error = 'Камера недоступна: $e';
    }
    notifyListeners();
  }

  Future<void> toggleScreenShare({String? sourceId}) async {
    final room = _room;
    if (room == null || !_canScreenShare) return;

    final next = !_screenSharing;
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

    // На Windows/Linux/macOS native getDisplayMedia не выбирает источник
    // сам: без sourceId он возвращает "source not found!". На Android
    // источник выбирает MediaProjection, там sourceId не нужен.
    if (next &&
        lkPlatformIsDesktop() &&
        (sourceId == null || sourceId.isEmpty)) {
      _error = 'Выберите экран или окно для показа';
      _screenSharing = false;
      notifyListeners();
      return;
    }

    AppLog.info('screen share requested next=$next android=$android');

    try {
      // Сервис поднимаем до запроса разрешения: Android 14+ проверяет его
      // в момент getMediaProjection().
      if (android && next) {
        await _screenShareChannel.invokeMethod<void>('start');
        final granted = await _screenShareChannel.invokeMethod<bool>(
          'requestPermission',
        );
        if (granted != true) {
          throw StateError('Разрешение на демонстрацию экрана не выдано');
        }
      }

      final options = sourceId == null || sourceId.isEmpty
          ? null
          : ScreenShareCaptureOptions(
              sourceId: sourceId,
              maxFrameRate: 15,
              params: VideoParametersPresets.screenShareH720FPS15,
            );
      await room.localParticipant?.setScreenShareEnabled(
        next,
        screenShareCaptureOptions: options,
      );
      _screenSharing = next;
      _error = null;
      AppLog.info('screen share ok enabled=$_screenSharing');
    } catch (e, st) {
      _screenSharing = false;
      _error = 'Демонстрация экрана недоступна: $e';
      AppLog.error(e, st, context: 'screen share next=$next');
    } finally {
      if (android && !_screenSharing) {
        try {
          await _screenShareChannel.invokeMethod<void>('stop');
        } catch (_) {
          // Остановка сервиса не должна ронять звонок.
        }
      }
    }
    notifyListeners();
  }

  Future<void> toggleDeafen() async {
    final room = _room;
    if (room == null) return;

    final next = !_deafened;
    AppLog.info('deafen toggle requested next=$next');
    _deafened = next;

    if (next && _micEnabled) {
      try {
        await room.localParticipant?.setMicrophoneEnabled(false);
        _micEnabled = false;
      } catch (e, st) {
        AppLog.error(e, st, context: 'deafen mic off');
        _error = 'Микрофон недоступен: $e';
      }
    }

    await _applyRemoteAudioState();
    await _pushState();
    AppLog.info('deafen toggle ok enabled=$_deafened');
    notifyListeners();
  }

  Future<void> _applyRemoteAudioState() async {
    if (_deafened) {
      await _setRemoteAudioSubscribed(false);
      return;
    }

    await _setRemoteAudioSubscribed(true);
    await _setRemoteAudioEnabled(!_systemMuted);
  }

  /// Оглушение надёжнее делать отпиской от аудиотреков: `Helper.setVolume(0)`
  /// на Windows не всегда возвращает звук после обратного `setVolume(1)`,
  /// из-за чего приходилось перезаходить в звонок.
  Future<void> _setRemoteAudioSubscribed(bool subscribed) async {
    final room = _room;
    if (room == null) return;

    var count = 0;
    for (final participant in room.remoteParticipants.values) {
      for (final publication in participant.audioTrackPublications) {
        if (subscribed) {
          await publication.subscribe();
        } else {
          await publication.unsubscribe();
        }
        count++;
      }
    }
    AppLog.info('remote audio subscribed=$subscribed tracks=$count');
  }

  /// Решение о mute системного вывода. Public для теста.
  static bool shouldMuteSystemAudio({
    required bool muted,
    required double volume,
  }) => muted || volume <= 0.001;

  /// Android: системный mute может быть в беззвучном режиме, на нулевой
  /// громкости звонка или медиа. WebRTC играет через STREAM_VOICE_CALL,
  /// поэтому одного music-стрима недостаточно.
  static bool shouldMuteAndroidAudio({
    required int ringer,
    required int voiceVolume,
    required bool voiceMuted,
    required int musicVolume,
    required bool musicMuted,
  }) {
    const ringerSilent = 0; // AudioManager.RINGER_MODE_SILENT
    return ringer == ringerSilent ||
        voiceMuted ||
        voiceVolume == 0 ||
        musicMuted ||
        musicVolume == 0;
  }

  void _startSystemAudioMonitor() {
    if (kIsWeb) return;
    final platform = defaultTargetPlatform;
    if (platform != TargetPlatform.windows &&
        platform != TargetPlatform.android) {
      return;
    }
    _systemAudioTimer?.cancel();
    final generation = ++_systemAudioGeneration;
    unawaited(_checkSystemAudio(generation));
    _systemAudioTimer = Timer.periodic(
      const Duration(milliseconds: 700),
      (_) => unawaited(_checkSystemAudio(generation)),
    );
  }

  Future<bool?> _readSystemAudioMuted() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      final state = await _audioChannel.invokeMapMethod<String, dynamic>(
        'state',
      );
      if (state == null) return null;
      return shouldMuteAndroidAudio(
        ringer: (state['ringer'] as num?)?.toInt() ?? 2,
        voiceVolume: (state['voiceVolume'] as num?)?.toInt() ?? 1,
        voiceMuted: state['voiceMuted'] as bool? ?? false,
        musicVolume: (state['musicVolume'] as num?)?.toInt() ?? 1,
        musicMuted: state['musicMuted'] as bool? ?? false,
      );
    }
    final muted = await VolumeController.instance.isMuted();
    final volume = await VolumeController.instance.getVolume();
    return shouldMuteSystemAudio(muted: muted, volume: volume);
  }

  Future<void> _checkSystemAudio(int generation) async {
    if (_checkingSystemAudio || _room == null) return;
    _checkingSystemAudio = true;
    try {
      final next = await _readSystemAudioMuted();
      if (generation != _systemAudioGeneration || _room == null) return;
      if (next == null) return;
      if (next != _systemMuted) {
        _systemMuted = next;
        AppLog.info('system audio muted=$next');
        await _applyRemoteAudioState();
        notifyListeners();
      }
    } catch (_) {
      // Нет устройства вывода или плагин недоступен — не ломаем звонок.
    } finally {
      _checkingSystemAudio = false;
    }
  }

  Future<void> _setRemoteAudioEnabled(bool enabled) async {
    final room = _room;
    if (room == null) return;

    var count = 0;
    for (final participant in room.remoteParticipants.values) {
      for (final publication in participant.audioTrackPublications) {
        final track = publication.track;
        if (track is RemoteAudioTrack) {
          count++;
          await _setTrackVolume(track, enabled ? settings.outputVolume : 0);
        }
      }
    }
    if (count > 0) {
      AppLog.info('remote audio enabled=$enabled tracks=$count');
    }
  }

  Future<void> _pushState() async {
    final id = _channelId;
    if (id == null) return;

    try {
      await api.voiceState(id, selfMute: !_micEnabled, selfDeaf: _deafened);
    } catch (_) {
      // Состояние — не критично для самого разговора.
    }
  }

  /// Второе устройство того же аккаунта вошло в комнату — LiveKit выкинул
  /// это. Не пытаемся переподключиться и не оставляем «призрак» в звонке.
  Future<void> _onDuplicateIdentity() async {
    if (_handlingDuplicateIdentity) return;
    _handlingDuplicateIdentity = true;
    AppLog.info('duplicate identity: leaving this device');

    // Даём обработчику события завершиться, прежде чем dispose комнаты.
    await Future<void>.delayed(Duration.zero);
    try {
      await leave();
    } finally {
      _error = 'Вы вошли в канал с другого устройства';
      _handlingDuplicateIdentity = false;
      notifyListeners();
    }
  }

  Future<void> leave() async {
    _joinEpoch++;
    _connecting = false;
    AppLog.info('voice leave');
    _stopDeviceMonitor();
    _stopMicWatchdog();
    _systemAudioGeneration++;
    _systemAudioTimer?.cancel();
    _systemAudioTimer = null;
    _systemMuted = false;
    final room = _room;
    _room = null;
    _listener?.dispose();
    _listener = null;
    _channelId = null;
    _participants = const [];
    _speaking = const {};
    _micEnabled = false;
    _deafened = false;
    _cameraEnabled = false;
    _screenSharing = false;
    _canVideo = false;
    _canScreenShare = false;
    _error = null;
    _micLevel = 0;

    if (room != null) {
      await room.disconnect();
      await room.dispose();
    }

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      await _screenShareChannel.invokeMethod<void>('stop');
    }

    notifyListeners();
  }

  @override
  void dispose() {
    _joinEpoch++;
    _stopDeviceMonitor();
    _stopMicWatchdog();
    _systemAudioGeneration++;
    _systemAudioTimer?.cancel();
    _systemAudioTimer = null;
    final room = _room;
    _room = null;
    _listener?.dispose();
    _listener = null;
    room?.disconnect();
    room?.dispose();
    super.dispose();
  }
}
