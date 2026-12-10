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
  Membership.fromJson(Map<String, dynamic> j)
      : schoolId = j['school_id'],
        schoolName = j['school_name'],
        role = roleFrom(j['role']);
}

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
  Lesson.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        courseId = j['course_id'],
        title = j['title'],
        description = j['description'] ?? '',
        lessonDate = DateTime.parse(j['lesson_date']),
        source = j['source'] ?? 'link',
        videoKind = j['video_kind'],
        videoUrl = j['video_url'],
        videoSize = j['video_size'];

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
  Student.fromJson(Map<String, dynamic> j)
      : userId = j['user_id'],
        name = j['name'],
        email = j['email'];
}

/// Studente della scuola con i corsi (di quella scuola) a cui è iscritto.
class SchoolStudent {
  final int userId;
  final String name;
  final String email;
  final Set<int> courseIds;
  SchoolStudent.fromJson(Map<String, dynamic> j)
      : userId = j['user_id'],
        name = j['name'],
        email = j['email'],
        courseIds = {for (final id in j['course_ids'] as List) id as int};
}

class Invite {
  final int id;
  final Role role;
  final String code;
  final String note;
  final DateTime expiresAt;
  final DateTime? usedAt;
  Invite.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        role = roleFrom(j['role']),
        code = j['code'],
        note = j['note'] ?? '',
        expiresAt = DateTime.parse(j['expires_at']).toLocal(),
        usedAt = j['used_at'] == null ? null : DateTime.parse(j['used_at']);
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
