import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import 'models.dart';

/// Indirizzo del server preimpostato:
/// `flutter build apk --dart-define=API_URL=https://lezioni.tuodominio.it`.
/// Nella versione web, se non è indicato, si usa l'indirizzo da cui è servita.
String defaultServerUrl() {
  const fromBuild = String.fromEnvironment('API_URL');
  if (fromBuild.isNotEmpty) return fromBuild;
  return kIsWeb ? Uri.base.origin : '';
}

/// Normalizza quello che scrive l'utente: "192.168.1.10:8000" -> "http://192.168.1.10:8000".
String normalizeServerUrl(String input) {
  var s = input.trim();
  if (s.isEmpty) return s;
  if (!s.contains('://')) s = 'http://$s';
  while (s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

class ApiException implements Exception {
  final int status;
  final String message;
  ApiException(this.status, this.message);
  @override
  String toString() => message;
}

class Api {
  String baseUrl = defaultServerUrl();
  String? token;
  void Function()? onUnauthorized;
  final http.Client _http = http.Client();

  Uri _uri(String path) => Uri.parse('$baseUrl/api$path');

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  Future<dynamic> _send(String method, String path, [Object? body]) async {
    if (baseUrl.isEmpty) {
      throw ApiException(0, 'Imposta l\'indirizzo del server');
    }
    final req = http.Request(method, _uri(path))..headers.addAll(_headers);
    if (body != null) req.body = jsonEncode(body);
    late http.Response res;
    try {
      res = await http.Response.fromStream(
          await _http.send(req).timeout(const Duration(seconds: 20)));
    } catch (_) {
      throw ApiException(0, 'Server non raggiungibile ($baseUrl)');
    }
    final text = utf8.decode(res.bodyBytes);
    final data = text.isEmpty ? null : jsonDecode(text);
    if (res.statusCode >= 400) {
      if (res.statusCode == 401 && token != null) onUnauthorized?.call();
      throw ApiException(res.statusCode, _errorMessage(data));
    }
    return data;
  }

  String _errorMessage(dynamic data) {
    final detail = data is Map ? data['detail'] : null;
    if (detail is String) return detail;
    if (detail is List && detail.isNotEmpty) {
      final msg = detail.first['msg']?.toString() ?? 'Dati non validi';
      return msg.replaceFirst('Value error, ', '');
    }
    return 'Errore imprevisto';
  }

  Future<dynamic> get(String p) => _send('GET', p);
  Future<dynamic> post(String p, [Object? b]) => _send('POST', p, b ?? {});
  Future<dynamic> patch(String p, Object b) => _send('PATCH', p, b);
  Future<dynamic> put(String p, Object b) => _send('PUT', p, b);
  Future<dynamic> delete(String p) => _send('DELETE', p);

  // --- auth
  Future<String> login(String email, String password) async => (await post(
      '/auth/login', {'email': email, 'password': password}))['access_token'];

  Future<String> register({
    required String email,
    required String password,
    required String name,
    String? inviteCode,
    String? courseCode,
  }) async =>
      (await post('/auth/register', {
        'email': email,
        'password': password,
        'name': name,
        if (inviteCode != null && inviteCode.isNotEmpty)
          'invite_code': inviteCode,
        if (courseCode != null && courseCode.isNotEmpty)
          'course_code': courseCode,
      }))['access_token'];

  Future<Me> me() async => Me.fromJson(await get('/me'));
  Future<void> acceptInvite(String code) =>
      post('/invites/accept', {'code': code});

  /// Usa un codice (corso, invito studente o insegnante): school_id e role.
  Future<Map<String, dynamic>> joinCourse(String code) async =>
      Map<String, dynamic>.from(await post('/courses/join', {'code': code}));

  // --- scuole
  Future<List<School>> schools() async =>
      (await get('/schools') as List).map((j) => School.fromJson(j)).toList();
  Future<School> createSchool(String name) async =>
      School.fromJson(await post('/schools', {'name': name}));
  Future<School> renameSchool(int id, String name) async =>
      School.fromJson(await patch('/schools/$id', {'name': name}));
  Future<void> deleteSchool(int id) => delete('/schools/$id');
  Future<List<Member>> members(int schoolId) async =>
      (await get('/schools/$schoolId/members') as List)
          .map((j) => Member.fromJson(j))
          .toList();
  Future<void> setRole(int schoolId, int userId, Role role) =>
      put('/schools/$schoolId/members/$userId', {'role': role.name});
  Future<void> removeMember(int schoolId, int userId) =>
      delete('/schools/$schoolId/members/$userId');
  Future<List<Invite>> invites(int schoolId) async =>
      (await get('/schools/$schoolId/invites') as List)
          .map((j) => Invite.fromJson(j))
          .toList();
  Future<InviteResult> createInvite(
          int schoolId, String name, String email) async =>
      InviteResult.fromJson(await post('/schools/$schoolId/invites',
          {'role': 'teacher', 'name': name, 'email': email}));
  Future<InviteResult> resendInvite(int id) async =>
      InviteResult.fromJson(await post('/invites/$id/resend'));
  Future<void> revokeInvite(int id) => delete('/invites/$id');

  // --- corsi
  Future<List<Course>> myCourses() async => (await get('/me/courses') as List)
      .map((j) => Course.fromJson(j))
      .toList();
  Future<Course> course(int id) async =>
      Course.fromJson(await get('/courses/$id'));
  Future<Course> createCourse(
          int schoolId, String name, String description) async =>
      Course.fromJson(await post('/schools/$schoolId/courses',
          {'name': name, 'description': description}));
  Future<Course> updateCourse(int id, String name, String description) async =>
      Course.fromJson(await patch(
          '/courses/$id', {'name': name, 'description': description}));
  Future<void> deleteCourse(int id) => delete('/courses/$id');
  Future<Course> regenerateCode(int id) async =>
      Course.fromJson(await post('/courses/$id/regenerate-code'));
  Future<List<Student>> students(int courseId) async =>
      (await get('/courses/$courseId/students') as List)
          .map((j) => Student.fromJson(j))
          .toList();
  Future<void> addStudent(int courseId, int userId) =>
      put('/courses/$courseId/students/$userId', {});
  Future<List<SchoolStudent>> schoolStudents(int schoolId) async =>
      (await get('/schools/$schoolId/students') as List)
          .map((j) => SchoolStudent.fromJson(j))
          .toList();
  Future<List<Course>> schoolCourses(int schoolId) async =>
      (await get('/schools/$schoolId/courses') as List)
          .map((j) => Course.fromJson(j))
          .toList();
  Future<NewStudentResult> newStudent(
    int schoolId, {
    required String name,
    required String email,
    required List<int> courseIds,
    required DateTime visibleFrom,
    DateTime? activeUntil,
  }) async =>
      NewStudentResult.fromJson(await post('/schools/$schoolId/students', {
        'name': name,
        'email': email,
        'course_ids': courseIds,
        'visible_from': apiDate(visibleFrom),
        'active_until': activeUntil == null ? null : apiDate(activeUntil),
      }));
  Future<List<StudentInviteInfo>> studentInvites(int schoolId) async =>
      (await get('/schools/$schoolId/student-invites') as List)
          .map((j) => StudentInviteInfo.fromJson(j))
          .toList();
  Future<NewStudentResult> resendStudentInvite(int id) async =>
      NewStudentResult.fromJson(await post('/student-invites/$id/resend'));
  Future<void> cancelStudentInvite(int id) => delete('/student-invites/$id');
  Future<AccountLookup> accountLookup(int schoolId, String email) async =>
      AccountLookup.fromJson(await get('/schools/$schoolId/account-lookup'
          '?email=${Uri.encodeQueryComponent(email)}'));
  Future<List<MyStudentInvite>> myStudentInvites() async =>
      (await get('/me/student-invites') as List)
          .map((j) => MyStudentInvite.fromJson(j))
          .toList();
  Future<void> acceptStudentInvite(int id) =>
      post('/me/student-invites/$id/accept');
  Future<void> declineStudentInvite(int id) =>
      post('/me/student-invites/$id/decline');

  /// Inviti da insegnante ricevuti (per chi ha già un account).
  Future<List<MyStudentInvite>> myTeacherInvites() async =>
      (await get('/me/invites') as List)
          .map((j) => MyStudentInvite.fromJson(j))
          .toList();
  Future<void> acceptTeacherInvite(int id) => post('/me/invites/$id/accept');
  Future<void> declineTeacherInvite(int id) => post('/me/invites/$id/decline');
  Future<DocSlot> reuseMyDocument(int typeId, int docId) async =>
      DocSlot.fromJson(await post('/document-types/$typeId/mine/from/$docId'));
  Future<InviteLookup> lookupInvite(String code) async =>
      InviteLookup.fromJson(await get(
          '/student-invites/lookup?code=${Uri.encodeQueryComponent(code)}'));

  Future<void> setVisibleFrom(int courseId, int userId, DateTime from) => put(
      '/courses/$courseId/students/$userId/visible-from',
      {'visible_from': apiDate(from)});
  Future<void> removeStudent(int courseId, int userId) =>
      delete('/courses/$courseId/students/$userId');

  // --- lezioni
  Future<List<Lesson>> lessons(int courseId) async =>
      (await get('/courses/$courseId/lessons') as List)
          .map((j) => Lesson.fromJson(j))
          .toList();

  Map<String, dynamic> _lessonBody(String title, String description,
          DateTime date, String source, String? videoUrl) =>
      {
        'title': title,
        'description': description,
        'lesson_date': DateFormat('yyyy-MM-dd').format(date),
        'source': source,
        if (source == 'link') 'video_url': videoUrl,
      };

  Future<Lesson> createLesson(int courseId, String title, String description,
          DateTime date, String source, String? videoUrl) async =>
      Lesson.fromJson(await post('/courses/$courseId/lessons',
          _lessonBody(title, description, date, source, videoUrl)));

  Future<Lesson> updateLesson(int id, String title, String description,
          DateTime date, String source, String? videoUrl) async =>
      Lesson.fromJson(await patch('/lessons/$id',
          _lessonBody(title, description, date, source, videoUrl)));

  /// Carica il file video in streaming, riportando l'avanzamento da 0 a 1.
  /// Carica un file in streaming (corpo = file) con avanzamento.
  Future<dynamic> _upload(
    String path, {
    required String filename,
    required int size,
    required Stream<List<int>> data,
    void Function(double progress)? onProgress,
  }) async {
    final uri = _uri(path).replace(queryParameters: {'filename': filename});
    final req = http.StreamedRequest('PUT', uri)
      ..contentLength = size
      ..headers.addAll({
        if (token != null) 'Authorization': 'Bearer $token',
        'Content-Type': 'application/octet-stream',
      });
    var sent = 0;
    data.listen(
      (chunk) {
        sent += chunk.length;
        req.sink.add(chunk);
        if (size > 0) onProgress?.call(sent / size);
      },
      onDone: req.sink.close,
      onError: (Object e) {
        req.sink.addError(e);
        req.sink.close();
      },
      cancelOnError: true,
    );
    late http.Response res;
    try {
      res = await http.Response.fromStream(await _http.send(req));
    } catch (_) {
      throw ApiException(0, 'Caricamento interrotto: controlla la connessione');
    }
    final text = utf8.decode(res.bodyBytes);
    final body = text.isEmpty ? null : jsonDecode(text);
    if (res.statusCode >= 400) {
      throw ApiException(res.statusCode, _errorMessage(body));
    }
    return body;
  }

  Future<Lesson> uploadVideo(
    int lessonId, {
    required String filename,
    required int size,
    required Stream<List<int>> data,
    void Function(double progress)? onProgress,
  }) async =>
      Lesson.fromJson(await _upload('/lessons/$lessonId/video',
          filename: filename, size: size, data: data, onProgress: onProgress));

  // --- documenti e abbonamento
  Future<List<DocumentType>> documentTypes(int schoolId) async =>
      (await get('/schools/$schoolId/document-types') as List)
          .map((j) => DocumentType.fromJson(j))
          .toList();
  Future<void> createDocumentType(
          int schoolId, String name, bool required, bool hasExpiry) =>
      post('/schools/$schoolId/document-types',
          {'name': name, 'required': required, 'has_expiry': hasExpiry});
  Future<void> updateDocumentType(
          int id, String name, bool required, bool hasExpiry) =>
      patch('/document-types/$id',
          {'name': name, 'required': required, 'has_expiry': hasExpiry});
  Future<void> deleteDocumentType(int id) => delete('/document-types/$id');

  Future<List<SchoolDocs>> myDocuments() async =>
      (await get('/me/documents') as List)
          .map((j) => SchoolDocs.fromJson(j))
          .toList();
  Future<DocSlot> uploadMyDocument(
    int typeId, {
    required String filename,
    required int size,
    required Stream<List<int>> data,
    void Function(double progress)? onProgress,
  }) async =>
      DocSlot.fromJson(await _upload('/document-types/$typeId/mine',
          filename: filename, size: size, data: data, onProgress: onProgress));
  Future<SchoolDocs> studentDocuments(int schoolId, int userId) async =>
      SchoolDocs.fromJson(
          await get('/schools/$schoolId/students/$userId/documents'));
  Future<DocSlot> approveDocument(int id, DateTime? expiresOn) async =>
      DocSlot.fromJson(await post('/documents/$id/approve',
          {'expires_on': expiresOn == null ? null : apiDate(expiresOn)}));
  Future<DocSlot> rejectDocument(int id, String reason) async =>
      DocSlot.fromJson(await post('/documents/$id/reject', {'reason': reason}));

  /// Link a scadenza per vedere il file: (url assoluto, tipo MIME).
  Future<(String, String)> documentLink(int id) async {
    final j = await get('/documents/$id/link');
    return (absoluteUrl(j['url']), j['content_type'] as String);
  }

  Future<void> setSubscription(int schoolId, int userId, DateTime? until) =>
      put('/schools/$schoolId/students/$userId/subscription',
          {'active_until': until == null ? null : apiDate(until)});

  /// Indirizzo assoluto per un percorso restituito dal server.
  String absoluteUrl(String url) => Uri.parse(baseUrl).resolve(url).toString();

  Future<void> deleteLesson(int id) => delete('/lessons/$id');
  Future<Playback> play(int lessonId) async =>
      Playback.fromJson(await get('/lessons/$lessonId/play'));
}
