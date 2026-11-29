import 'package:shared_preferences/shared_preferences.dart';

import '../core/config.dart';

/// Пользовательские настройки, которые переживают перезапуск приложения.
///
/// Здесь только несекретные параметры: устройства, обработка звука, громкость.
/// Токены и пароли остаются в `SessionStore`.
///
/// В stage/dev-сборках ключи получают суффикс окружения, чтобы настройки
/// разных контуров не перетирали друг друга на одной машине.
class AppSettings {
  AppSettings({this.namespace = kAppEnv});

  final String namespace;

  static const _micKey = 'settings.mic_device_id';
  static const _outputKey = 'settings.output_device_id';
  static const _noiseKey = 'settings.noise_suppression';
  static const _agcKey = 'settings.auto_gain_control';
  static const _echoKey = 'settings.echo_cancellation';
  static const _volumeKey = 'settings.output_volume';
  static const _cameraKey = 'settings.camera_device_id';
  static const _cameraResolutionKey = 'settings.camera_resolution';
  static const _cameraFpsKey = 'settings.camera_fps';
  static const _mirrorKey = 'settings.camera_mirror_preview';

  String? micDeviceId;
  String? outputDeviceId;
  bool noiseSuppression = true;
  bool autoGainControl = true;
  bool echoCancellation = true;
  double outputVolume = 1.0;
  String? cameraDeviceId;
  String cameraResolution = '720p';
  int cameraFps = 30;
  bool mirrorPreview = true;

  String _key(String base) =>
      namespace == 'prod' ? base : '$base.$namespace';

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    micDeviceId = prefs.getString(_key(_micKey));
    outputDeviceId = prefs.getString(_key(_outputKey));
    noiseSuppression = prefs.getBool(_key(_noiseKey)) ?? true;
    autoGainControl = prefs.getBool(_key(_agcKey)) ?? true;
    echoCancellation = prefs.getBool(_key(_echoKey)) ?? true;
    outputVolume = (prefs.getDouble(_key(_volumeKey)) ?? 1.0)
        .clamp(0.0, 1.0)
        .toDouble();
    cameraDeviceId = prefs.getString(_key(_cameraKey));
    cameraResolution = prefs.getString(_key(_cameraResolutionKey)) == '1080p'
        ? '1080p'
        : '720p';
    cameraFps = prefs.getInt(_key(_cameraFpsKey)) == 15 ? 15 : 30;
    mirrorPreview = prefs.getBool(_key(_mirrorKey)) ?? true;
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await _writeString(prefs, _key(_micKey), micDeviceId);
    await _writeString(prefs, _key(_outputKey), outputDeviceId);
    await prefs.setBool(_key(_noiseKey), noiseSuppression);
    await prefs.setBool(_key(_agcKey), autoGainControl);
    await prefs.setBool(_key(_echoKey), echoCancellation);
    await prefs.setDouble(
      _key(_volumeKey),
      outputVolume.clamp(0.0, 1.0).toDouble(),
    );
    await _writeString(prefs, _key(_cameraKey), cameraDeviceId);
    await prefs.setString(
      _key(_cameraResolutionKey),
      cameraResolution == '1080p' ? '1080p' : '720p',
    );
    await prefs.setInt(_key(_cameraFpsKey), cameraFps == 15 ? 15 : 30);
    await prefs.setBool(_key(_mirrorKey), mirrorPreview);
  }

  Future<void> _writeString(
    SharedPreferences prefs,
    String key,
    String? value,
  ) async {
    if (value == null || value.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, value);
    }
  }
}
