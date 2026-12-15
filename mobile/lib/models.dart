enum Role { admin, teacher, student }

Role roleFrom(String s) => Role.values.firstWhere((r) => r.name == s);

String roleLabel(Role r) => switch (r) {
      Role.admin => 'Gestore',
      Role.teacher => 'Insegnante',
      Role.student => 'Studente',
    };

bool isStaff(Role r) => r == Role.admin || r == Role.teacher;

class Membership {
  final int schoolId;
  final String schoolName;
  final Role role;

  /// Solo studenti: ultimo giorno di abbonamento (null = senza limite).
  final DateTime? activeUntil;
  Membership.fromJson(Map<String, dynamic> j)
      : schoolId = j['school_id'],
        schoolName = j['school_name'],
        role = roleFrom(j['role']),
        activeUntil = parseDate(j['active_until']);

  bool get subscriptionExpired => isPast(activeUntil);
}

DateTime? parseDate(dynamic v) => v == null ? null : DateTime.parse(v);

/// Data in formato API (aaaa-mm-gg).
String apiDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime today() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

/// Vero se la data (giorno compreso) è già passata.
bool isPast(DateTime? d) => d != null && d.isBefore(today());

class Me {
  final int id;
  final String email;
  final String name;
  final bool isSuperadmin;
  final List<Membership> memberships;
  Me.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        email = j['email'],
        name = j['name'],
        isSuperadmin = j['is_superadmin'],
        memberships = (j['memberships'] as List)
            .map((m) => Membership.fromJson(m))
            .toList();

  List<Membership> get staffOf =>
      memberships.where((m) => isStaff(m.role)).toList();
}

class School {
  final int id;
  final String name;
  School.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        name = j['name'];
}

class Course {
  final int id;
  final int schoolId;
  final String schoolName;
  final String name;
  final String description;
  final Role myRole;
  final int lessonCount;
  final String? enrollCode;
  Course.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        schoolId = j['school_id'],
        schoolName = j['school_name'],
        name = j['name'],
        description = j['description'] ?? '',
        myRole = roleFrom(j['my_role']),
        lessonCount = j['lesson_count'],
        enrollCode = j['enroll_code'];
}

class Lesson {
  final int id;
  final int courseId;
  final String title;
  final String description;
  final DateTime lessonDate;

  /// "upload" (file sul server) oppure "link".
  final String source;

  /// mp4 | hls | youtube | vimeo | drive | web | upload; null = file da caricare.
  final String? videoKind;
  final String? videoUrl;
  final int? videoSize;

  /// Solo studenti: lezione dopo la fine dell'abbonamento.
  final bool locked;
  Lesson.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        courseId = j['course_id'],
        title = j['title'],
        description = j['description'] ?? '',
        lessonDate = DateTime.parse(j['lesson_date']),
        source = j['source'] ?? 'link',
        videoKind = j['video_kind'],
        videoUrl = j['video_url'],
        videoSize = j['video_size'],
        locked = j['locked'] ?? false;

  bool get isUpload => source == 'upload';
  bool get hasVideo => videoKind != null;
}

class Member {
  final int userId;
  final String name;
  final String email;
  final Role role;
  Member.fromJson(Map<String, dynamic> j)
      : userId = j['user_id'],
        name = j['name'],
        email = j['email'],
        role = roleFrom(j['role']);
}

class Student {
  final int userId;
  final String name;
  final String email;

  /// Da che giorno vede le lezioni del corso.
  final DateTime visibleFrom;
  Student.fromJson(Map<String, dynamic> j)
      : userId = j['user_id'],
        name = j['name'],
        email = j['email'],
        visibleFrom = DateTime.parse(j['visible_from']);
}

/// Studente della scuola con i corsi (di quella scuola) a cui è iscritto.
class SchoolStudent {
  final int userId;
  final String name;
  final String email;
  final Set<int> courseIds;

  /// Per corso: da che giorno lo studente vede le lezioni.
  final Map<int, DateTime> visibleFrom;
  final DateTime? activeUntil;

  /// Documenti obbligatori mancanti, rifiutati o scaduti.
  final int docsTodo;

  /// Documenti in attesa di convalida.
  final int docsPending;

  /// Documenti validi in scadenza entro 30 giorni.
  final int docsExpiring;
  SchoolStudent.fromJson(Map<String, dynamic> j)
      : userId = j['user_id'],
        name = j['name'],
        email = j['email'],
        courseIds = {for (final id in j['course_ids'] as List) id as int},
        visibleFrom = {
          for (final e in ((j['visible_from'] ?? {}) as Map).entries)
            int.parse(e.key.toString()): DateTime.parse(e.value)
        },
        activeUntil = parseDate(j['active_until']),
        docsTodo = j['docs_todo'] ?? 0,
        docsPending = j['docs_pending'] ?? 0,
        docsExpiring = j['docs_expiring'] ?? 0;

  bool get subscriptionExpired => isPast(activeUntil);
}

class DocumentType {
  final int id;
  final int schoolId;
  final String name;
  final bool required;
  final bool hasExpiry;
  DocumentType.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        schoolId = j['school_id'],
        name = j['name'],
        required = j['required'],
        hasExpiry = j['has_expiry'];
}

class StudentDocument {
  final int id;
  final String originalName;
  final int size;
  final DateTime uploadedAt;
  final DateTime? expiresOn;
  final String rejectReason;

  /// Convalidato o rifiutato dal controllo automatico.
  final bool reviewedByAi;

  /// Nota del controllo automatico (per esempio perché serve una verifica a mano).
  final String aiNote;

  /// Il controllo automatico non ha ancora risposto.
  final bool aiChecking;
  StudentDocument.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        originalName = j['original_name'] ?? '',
        size = j['size'] ?? 0,
        uploadedAt = DateTime.parse(j['uploaded_at']).toLocal(),
        expiresOn = parseDate(j['expires_on']),
        rejectReason = j['reject_reason'] ?? '',
        reviewedByAi = j['reviewed_by_ai'] ?? false,
        aiNote = j['ai_note'] ?? '',
        aiChecking = j['ai_checking'] ?? false;
}

/// Stato di un documento richiesto, dal peggiore al migliore.
enum DocState { missing, rejected, expired, pending, expiring, valid }

DocState docStateFrom(String s) => DocState.values
    .firstWhere((d) => d.name == s, orElse: () => DocState.missing);

/// Un documento richiesto con lo stato per uno studente.
class DocSlot {
  final DocumentType type;
  final DocState state;
  final StudentDocument? document;
  DocSlot.fromJson(Map<String, dynamic> j)
      : type = DocumentType.fromJson(j['type']),
        state = docStateFrom(j['state']),
        document = j['document'] == null
            ? null
            : StudentDocument.fromJson(j['document']);

  /// Lo studente deve fare qualcosa (caricare o ricaricare).
  bool get needsAction =>
      type.required &&
      (state == DocState.missing ||
          state == DocState.rejected ||
          state == DocState.expired);
}

class SchoolDocs {
  final int schoolId;
  final String schoolName;
  final DateTime? activeUntil;
  final List<DocSlot> slots;
  SchoolDocs.fromJson(Map<String, dynamic> j)
      : schoolId = j['school_id'],
        schoolName = j['school_name'],
        activeUntil = parseDate(j['active_until']),
        slots = [for (final s in j['slots'] as List) DocSlot.fromJson(s)];
}

/// Insegnante invitato dal gestore (nome ed email, come per gli studenti).
class Invite {
  final int id;
  final Role role;
  final String code;
  final String note;
  final String name;
  final String email;
  final DateTime expiresAt;
  final bool expired;
  final DateTime? usedAt;
  final DateTime? emailSentAt;

  /// Link da condividere se l'email non arriva.
  final String link;

  /// L'email ha già un account: deve solo accettare l'invito nell'app.
  final bool existingAccount;
  Invite.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        role = roleFrom(j['role']),
        code = j['code'],
        note = j['note'] ?? '',
        name = j['name'] ?? '',
        email = j['email'] ?? '',
        expiresAt = DateTime.parse(j['expires_at']).toLocal(),
        expired = j['expired'] ?? false,
        usedAt = j['used_at'] == null ? null : DateTime.parse(j['used_at']),
        emailSentAt = j['email_sent_at'] == null
            ? null
            : DateTime.parse(j['email_sent_at']).toLocal(),
        link = j['link'] ?? '',
        existingAccount = j['existing_account'] ?? false;

  /// Testo pronto da incollare su WhatsApp.
  String shareText(String schoolName) => existingAccount
      ? 'Ciao $name, ti ho invitato come ${roleLabel(role).toLowerCase()} '
          'a $schoolName. Apri l\'app Lezioni, accedi e tocca "Accetta": $link'
      : 'Ciao $name, ti ho invitato come ${roleLabel(role).toLowerCase()} '
          'a $schoolName. Crea il tuo account e scegli la password da qui: $link\n'
          'Oppure nell\'app Lezioni tocca "Registrati" e inserisci il codice $code '
          'con l\'email $email.';
}

/// Esito dell'invito (o del reinvio) a un insegnante.
class InviteResult {
  final bool emailSent;
  final String? emailError;
  final Invite invite;
  InviteResult.fromJson(Map<String, dynamic> j)
      : emailSent = j['email_sent'],
        emailError = j['email_error'],
        invite = Invite.fromJson(j['invite']);
}

class Playback {
  /// Per i video caricati è un percorso relativo al server.
  final String url;

  /// mp4 | hls | youtube | vimeo | drive | web
  final String kind;
  final String? videoId;
  final String? originalUrl;
  Playback.fromJson(Map<String, dynamic> j)
      : url = j['url'],
        kind = j['kind'],
        videoId = j['video_id'],
        originalUrl = j['original_url'];
}

/// Studente registrato dall'insegnante che non ha ancora completato l'iscrizione.
class StudentInviteInfo {
  final int id;
  final int schoolId;
  final String name;
  final String email;
  final String code;
  final List<int> courseIds;
  final DateTime expiresAt;
  final bool expired;
  final DateTime? emailSentAt;

  /// Link da condividere se l'email non arriva.
  final String link;
  StudentInviteInfo.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        schoolId = j['school_id'],
        name = j['name'],
        email = j['email'],
        code = j['code'],
        courseIds = [for (final c in j['course_ids'] as List) c as int],
        expiresAt = DateTime.parse(j['expires_at']).toLocal(),
        expired = j['expired'] ?? false,
        emailSentAt = j['email_sent_at'] == null
            ? null
            : DateTime.parse(j['email_sent_at']).toLocal(),
        link = j['link'],
        existingAccount = j['existing_account'] ?? false;

  /// L'email ha già un account: deve solo accettare l'invito nell'app.
  final bool existingAccount;

  /// Testo pronto da incollare su WhatsApp.
  String shareText(String schoolName) =>
      'Ciao $name, ti ho iscritto a $schoolName. Completa l\'iscrizione e '
      'scegli la password da qui: $link\n'
      'Oppure nell\'app Lezioni tocca "Registrati" e inserisci il codice $code '
      'con l\'email $email.';
}

class NewStudentResult {
  /// "invited" oppure "enrolled" (aveva già un account).
  final String status;
  final bool emailSent;
  final String? emailError;
  final StudentInviteInfo? invite;
  NewStudentResult.fromJson(Map<String, dynamic> j)
      : status = j['status'],
        emailSent = j['email_sent'],
        emailError = j['email_error'],
        invite = j['invite'] == null
            ? null
            : StudentInviteInfo.fromJson(j['invite']);
}

class InviteLookup {
  /// Ruolo che avrà chi usa il codice (insegnante o studente).
  final Role role;
  final String name;
  final String email;
  final String schoolName;
  final List<String> courseNames;
  InviteLookup.fromJson(Map<String, dynamic> j)
      : role = roleFrom(j['role'] ?? 'student'),
        name = j['name'] ?? '',
        email = j['email'] ?? '',
        schoolName = j['school_name'],
        courseNames = [
          for (final c in (j['course_names'] ?? []) as List) c as String
        ],
        existingAccount = j['existing_account'] ?? false;

  /// Ha già un account: deve accedere e accettare, non registrarsi.
  final bool existingAccount;
}

/// Risposta di "l'email ha già un account?" nel modulo Nuovo studente.
class AccountLookup {
  final bool exists;
  final String name;

  /// Ruolo che ha già nella scuola (null se non ne fa parte).
  final Role? roleHere;
  AccountLookup.fromJson(Map<String, dynamic> j)
      : exists = j['exists'],
        name = j['name'] ?? '',
        roleHere = j['role_here'] == null ? null : roleFrom(j['role_here']);
}

/// Invito di una scuola ricevuto da chi ha già un account: da studente (con
/// i corsi) o da insegnante.
class MyStudentInvite {
  final int id;
  final int schoolId;
  final String schoolName;
  final Role role;
  final List<String> courseNames;
  final String invitedBy;
  MyStudentInvite.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        schoolId = j['school_id'],
        schoolName = j['school_name'],
        role = roleFrom(j['role'] ?? 'student'),
        courseNames = [
          for (final c in (j['course_names'] ?? []) as List) c as String
        ],
        invitedBy = j['invited_by'] ?? '';
}
