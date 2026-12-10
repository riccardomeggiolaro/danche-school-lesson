import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'web_storage_stub.dart'
    if (dart.library.js_interop) 'web_storage_web.dart';

/// Dove l'app ricorda token e indirizzo del server.
///
/// Su Android e iOS usa il portachiavi del sistema. Sul web usa il
/// localStorage del browser: la versione "sicura" funziona solo in https o su
/// localhost, e comunque terrebbe la chiave nello stesso browser.
class KeyValueStore {
  final _secure = const FlutterSecureStorage();

  Future<String?> read({required String key}) async =>
      kIsWeb ? webRead('lezioni.$key') : _secure.read(key: key);

  Future<void> write({required String key, required String value}) async {
    if (kIsWeb) {
      webWrite('lezioni.$key', value);
    } else {
      await _secure.write(key: key, value: value);
    }
  }

  Future<void> delete({required String key}) async {
    if (kIsWeb) {
      webDelete('lezioni.$key');
    } else {
      await _secure.delete(key: key);
    }
  }
}
