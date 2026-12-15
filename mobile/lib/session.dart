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

  /// Documenti obbligatori da caricare o ricaricare, in tutte le scuole.
  int get docsToDo =>
      myDocs.expand((s) => s.slots).where((d) => d.needsAction).length;

  int docsToDoIn(int? schoolId) => myDocs
      .where((s) => s.schoolId == schoolId)
      .expand((s) => s.slots)
      .where((d) => d.needsAction)
      .length;

  /// Documenti e abbonamento di una scuola (null se non è studente lì).
  SchoolDocs? docsOf(int schoolId) =>
      myDocs.where((s) => s.schoolId == schoolId).firstOrNull;

  /// Inviti di altre scuole da accettare (per chi ha già un account).
  List<MyStudentInvite> invites = [];

  // --- scuola scelta -------------------------------------------------------
  // Studenti e insegnanti in più scuole vedono una scuola alla volta; il
  // gestore vede sempre tutto.

  int? _schoolId;

  /// Le scuole dell'utente, in ordine alfabetico.
  List<Membership> get schools {
    final list = [...?me?.memberships]..sort((a, b) =>
        a.schoolName.toLowerCase().compareTo(b.schoolName.toLowerCase()));
    return list;
  }

  /// La scuola che l'utente sta guardando (null per il gestore o senza scuole).
  Membership? get currentSchool {
    if (me == null || me!.isSuperadmin) return null;
    final list = schools;
    return list.where((m) => m.schoolId == _schoolId).firstOrNull ??
        list.firstOrNull;
  }

  Role? get currentRole => currentSchool?.role;

  Future<void> selectSchool(int schoolId) async {
    _schoolId = schoolId;
    await _storage.write(key: 'school', value: '$schoolId');
    coursesChanged();
  }

  Future<void> refreshInvites() async {
    if (me == null || me!.isSuperadmin) {
      invites = [];
    } else {
      final (teacher, student) =
          (await api.myTeacherInvites(), await api.myStudentInvites());
      invites = [...teacher, ...student];
    }
    notifyListeners();
  }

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
    _schoolId = int.tryParse(await _storage.read(key: 'school') ?? '');
    if (api.token != null) {
      try {
        me = await api.me();
        await Future.wait([refreshDocs(), refreshInvites()]);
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
      await Future.wait([refreshDocs(), refreshInvites()]);
    } catch (_) {
      // I documenti si ricaricano dal Profilo: non blocca l'accesso.
    }
  }

  Future<void> logout() async {
    api.token = null;
    me = null;
    myDocs = [];
    invites = [];
    _schoolId = null;
    await _storage.delete(key: 'token');
    await _storage.delete(key: 'school');
    notifyListeners();
  }
}
