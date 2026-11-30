import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'config.dart';
import 'version.dart';

/// Файловый лог для stage/dev.
///
/// Production ничего не пишет: логи нужны для отладки stage-сборки,
/// а не для сбора данных у пользователей. Секреты в текст не попадают:
/// token/password/secret и Bearer-заголовки вырезаются.
class AppLog {
  AppLog._();

  static const int _maxBytes = 2 * 1024 * 1024;
  static const int _maxMessageChars = 8000;

  static File? _file;
  static String? _path;

  static bool get enabled => kAppEnv == 'stage' || kAppEnv == 'dev';
  static String? get path => _path;

  static Future<void> init() async {
    if (!enabled) return;
    try {
      final dir = await _directory();
      if (dir == null) return;
      await dir.create(recursive: true);

      final file = File('${dir.path}${Platform.pathSeparator}voxnica.log');
      _file = file;
      _path = file.path;
      rotateIfNeeded(file);
      _write(
        'INFO',
        'app start version=$kAppVersion+$kAppBuild env=$kAppEnv '
            'platform=${Platform.operatingSystem}',
      );
    } catch (_) {
      // Лог не должен мешать запуску приложения.
    }
  }

  static Future<Directory?> _directory() async {
    if (Platform.isAndroid) {
      final external = await getExternalStorageDirectory();
      if (external != null) {
        return Directory('${external.path}${Platform.pathSeparator}logs');
      }
    }
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}${Platform.pathSeparator}logs');
  }

  /// Ротация при превышении лимита. Public для теста `app_log_test.dart`.
  static void rotateIfNeeded(File file, {int maxBytes = _maxBytes}) {
    try {
      if (!file.existsSync() || file.lengthSync() <= maxBytes) return;
      final old = File('${file.path}.1');
      if (old.existsSync()) old.deleteSync();
      file.renameSync(old.path);
    } catch (_) {
      // Если ротация не удалась — пишем в текущий файл.
    }
  }

  static void info(String message) => _write('INFO', message);

  static void error(Object error, StackTrace? stack, {String? context}) {
    final text = StringBuffer();
    if (context != null && context.isNotEmpty) text.write('$context: ');
    text.write(error.toString());
    if (stack != null) text.write('\n$stack');
    _write('ERROR', text.toString());
  }

  static void _write(String level, String message) {
    final file = _file;
    if (file == null) return;

    var text = sanitizeForLog(message);
    if (text.length > _maxMessageChars) {
      text = text.substring(0, _maxMessageChars);
    }
    final line = '${DateTime.now().toIso8601String()} [$level] $text\n';
    try {
      file.writeAsStringSync(line, mode: FileMode.append, flush: true);
      rotateIfNeeded(file);
    } catch (_) {
      // Диск может быть недоступен — молча пропускаем.
    }
  }

  /// Вырезает токены из текста. Public для теста `app_log_test.dart`.
  static String sanitizeForLog(String text) {
    var result = text.replaceAllMapped(
      RegExp(
        r'(access_token|refresh_token|token|password|secret)=([^&\s]+)',
        caseSensitive: false,
      ),
      (match) => '${match.group(1)}=<redacted>',
    );
    result = result.replaceAllMapped(
      RegExp(
        r'"(access_token|refresh_token|token|password|secret)"\s*:\s*"[^"]*"',
        caseSensitive: false,
      ),
      (match) => '"${match.group(1)}":"<redacted>"',
    );
    result = result.replaceAllMapped(
      RegExp(
        r'(X-Amz-(?:Signature|Credential|Security-Token))=[^&\s]+',
        caseSensitive: false,
      ),
      (match) => '${match.group(1)}=<redacted>',
    );
    result = result.replaceAll(
      RegExp(r'Bearer\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false),
      'Bearer <redacted>',
    );
    return result;
  }

  static String? readTail({int maxChars = 30000}) {
    final file = _file;
    if (file == null || !file.existsSync()) return null;
    try {
      final text = file.readAsStringSync();
      if (text.length <= maxChars) return text;
      return text.substring(text.length - maxChars);
    } catch (_) {
      return null;
    }
  }

  static File? _nativeFile() {
    final file = _file;
    if (file == null) return null;
    return File('${file.parent.path}${Platform.pathSeparator}native.log');
  }

  /// Нативный лог пишет `MainActivity` для Java/Kotlin-падений.
  static String? readNativeTail({int maxChars = 30000}) {
    final file = _nativeFile();
    if (file == null || !file.existsSync()) return null;
    try {
      final text = file.readAsStringSync();
      if (text.length <= maxChars) return text;
      return text.substring(text.length - maxChars);
    } catch (_) {
      return null;
    }
  }

  /// Оба лога: `voxnica.log` и `native.log` — для копирования одной кнопкой.
  static String? readCombined({int maxChars = 30000}) {
    final parts = <String>[];
    final log = readTail(maxChars: maxChars);
    if (log != null && log.trim().isNotEmpty) parts.add(log);
    final native = readNativeTail(maxChars: maxChars);
    if (native != null && native.trim().isNotEmpty) {
      parts.add('--- native.log ---\n$native');
    }
    return parts.isEmpty ? null : parts.join('\n');
  }

  static void clear() {
    final file = _file;
    if (file == null) return;
    try {
      if (file.existsSync()) file.deleteSync();
      final old = File('${file.path}.1');
      if (old.existsSync()) old.deleteSync();
      final native = _nativeFile();
      if (native != null && native.existsSync()) native.deleteSync();
    } catch (_) {
      // Ничего не делаем: следующая запись создаст файл заново.
    }
  }
}
