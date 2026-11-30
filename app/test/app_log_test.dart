import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:voxnica/core/app_log.dart';

void main() {
  test('санитайзер вырезает токены из query, JSON, Bearer и presigned URL', () {
    const input =
        'access_token=abc&refresh_token=def password=secret '
        'Bearer eyJhbGciOiJIUzI1NiJ9.payload.signature '
        '"token":"json-secret" '
        'X-Amz-Signature=deadbeef&X-Amz-Credential=AKIA%2F20261130';

    final out = AppLog.sanitizeForLog(input);

    expect(out, isNot(contains('abc')));
    expect(out, isNot(contains('def')));
    expect(out, isNot(contains('secret')));
    expect(out, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
    expect(out, isNot(contains('json-secret')));
    expect(out, isNot(contains('deadbeef')));
    expect(out, isNot(contains('AKIA')));
    expect(out, contains('<redacted>'));
  });

  test('ротация переименовывает файл при превышении лимита', () {
    final dir = Directory.systemTemp.createTempSync('voxnica-log-test');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    final file = File('${dir.path}${Platform.pathSeparator}voxnica.log')
      ..writeAsStringSync('x' * 20);
    AppLog.rotateIfNeeded(file, maxBytes: 10);

    expect(file.existsSync(), isFalse);
    final old = File('${file.path}.1');
    expect(old.existsSync(), isTrue);
    expect(old.lengthSync(), 20);
  });

  test('ротация не трогает файл в пределах лимита', () {
    final dir = Directory.systemTemp.createTempSync('voxnica-log-test');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    final file = File('${dir.path}${Platform.pathSeparator}voxnica.log')
      ..writeAsStringSync('x' * 5);
    AppLog.rotateIfNeeded(file, maxBytes: 10);

    expect(file.existsSync(), isTrue);
    expect(File('${file.path}.1').existsSync(), isFalse);
  });
}
