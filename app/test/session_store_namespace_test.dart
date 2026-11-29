import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:voxnica/api/models.dart';
import 'package:voxnica/api/session_store.dart';

/// Хранилище в памяти с тем же контрактом, что у secure storage.
class _FakeSecureStorage extends FlutterSecureStorage {
  final Map<String, String> data = {};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => data[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    data.remove(key);
  }
}

void main() {
  const prodSession = AuthSession(
    user: User(id: 'prod', username: 'prod'),
    accessToken: 'prod-access',
    refreshToken: 'prod-refresh',
  );
  const stageSession = AuthSession(
    user: User(id: 'stage', username: 'stage'),
    accessToken: 'stage-access',
    refreshToken: 'stage-refresh',
  );

  test('production и stage хранят сессии под разными ключами', () async {
    final storage = _FakeSecureStorage();
    final prod = SessionStore(storage: storage, namespace: 'prod');
    final stage = SessionStore(storage: storage, namespace: 'stage');

    await prod.save(prodSession);
    await stage.save(stageSession);

    expect(
      storage.data.keys,
      containsAll(['auth_session', 'auth_session_stage']),
    );

    final loadedProd = await SessionStore(
      storage: storage,
      namespace: 'prod',
    ).load();
    final loadedStage = await SessionStore(
      storage: storage,
      namespace: 'stage',
    ).load();

    expect(loadedProd?.user.id, 'prod');
    expect(loadedStage?.user.id, 'stage');
  });

  test('очистка production не удаляет stage-сессию', () async {
    final storage = _FakeSecureStorage();
    final prod = SessionStore(storage: storage, namespace: 'prod');
    final stage = SessionStore(storage: storage, namespace: 'stage');

    await prod.save(prodSession);
    await stage.save(stageSession);

    await prod.clear();

    expect(await stage.load(), isNotNull);
    expect((await stage.load())?.user.id, 'stage');
    expect(await prod.load(), isNull);
  });
}
