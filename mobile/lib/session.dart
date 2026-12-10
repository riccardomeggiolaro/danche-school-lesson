import 'package:flutter/foundation.dart';

import 'api.dart';
import 'models.dart';
import 'storage.dart';

class Session extends ChangeNotifier {
  final Api api = Api();
  final _storage = KeyValueStore();
  Me? me;
  bool ready = false;

  Session() {
    api.onUnauthorized = logout;
  }

  bool get loggedIn => me != null;

  /// Cresce quando l'elenco dei corsi va ricaricato (es. iscrizione dal Profilo).
  int coursesVersion = 0;
  void coursesChanged() {
    coursesVersion++;
    notifyListeners();
  }

  /// Documenti e abbonamento dello studente, per scuola (vuoto per lo staff).
  List<SchoolDocs> myDocs = [];

  /// Documenti obbligatori che lo studente deve ancora caricare o ricaricare.
  int get docsToDo =>
      myDocs.expand((s) => s.slots).where((d) => d.needsAction).length;

  Future<void> refreshDocs() async {
    final student = me?.memberships.any((m) => m.role == Role.student) ?? false;
    myDocs = student ? await api.myDocuments() : [];
    notifyListeners();
  }

  String get serverUrl => api.baseUrl;

  Future<void> setServerUrl(String url) async {
    api.baseUrl = normalizeServerUrl(url);
    await _storage.write(key: 'server', value: api.baseUrl);
    notifyListeners();
  }

  Future<void> restore() async {
    final server = await _storage.read(key: 'server');
    if (server != null && server.isNotEmpty) api.baseUrl = server;
    api.token = await _storage.read(key: 'token');
    if (api.token != null) {
      try {
        me = await api.me();
        await refreshDocs();
      } on ApiException catch (e) {
        if (e.status == 401) await logout();
      }
    }
    ready = true;
    notifyListeners();
  }

  Future<void> _useToken(String token) async {
    api.token = token;
    await _storage.write(key: 'token', value: token);
    await refresh();
  }

  Future<void> login(String email, String password) async =>
      _useToken(await api.login(email, password));

  Future<void> register({
    required String email,
    required String password,
    required String name,
    String? inviteCode,
    String? courseCode,
  }) async =>
      _useToken(await api.register(
          email: email,
          password: password,
          name: name,
          inviteCode: inviteCode,
          courseCode: courseCode));

  Future<void> refresh() async {
    me = await api.me();
    notifyListeners();
    try {
      await refreshDocs();
    } catch (_) {
      // I documenti si ricaricano dal Profilo: non blocca l'accesso.
    }
  }

  Future<void> logout() async {
    api.token = null;
    me = null;
    myDocs = [];
    await _storage.delete(key: 'token');
    notifyListeners();
  }
}
