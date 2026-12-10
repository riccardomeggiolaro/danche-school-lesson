import 'package:flutter_test/flutter_test.dart';
import 'package:lezioni_video/models.dart';
import 'package:lezioni_video/screens/lesson_form_screen.dart';

void main() {
  test('validazione link video', () {
    expect(validateVideoUrl('https://cdn.example.com/a/lezione.mp4?t=1'), isNull);
    expect(validateVideoUrl('https://youtu.be/dQw4w9WgXcQ'), isNull);
    expect(validateVideoUrl('https://drive.google.com/file/d/x/view'), isNull);
    expect(validateVideoUrl('http://cdn.example.com/a.mp4'), isNotNull);
    expect(validateVideoUrl('non un link'), isNotNull);
    expect(validateVideoUrl(''), isNotNull);
  });

  test('parsing corso e lezione', () {
    final c = Course.fromJson({
      'id': 1, 'school_id': 2, 'school_name': 'Scuola', 'name': 'Hip hop',
      'description': '', 'my_role': 'student', 'lesson_count': 3, 'enroll_code': null,
    });
    expect(c.myRole, Role.student);
    expect(isStaff(c.myRole), isFalse);
    final l = Lesson.fromJson({
      'id': 5, 'course_id': 1, 'title': 'L1', 'description': '',
      'lesson_date': '2026-12-01', 'created_at': '2026-12-01T10:00:00Z', 'video_url': null,
      'source': 'upload', 'video_kind': null, 'video_size': null,
    });
    expect(l.isUpload, isTrue);
    expect(l.hasVideo, isFalse);
    expect(l.lessonDate, DateTime(2026, 12, 1));
    expect(l.videoUrl, isNull);
  });

  test('dimensioni file', () {
    expect(formatSize(5 * 1024 * 1024), '5.0 MB');
    expect(formatSize(300 * 1024 * 1024), '300 MB');
    expect(formatSize(3 * 1024 * 1024 * 1024), '3.0 GB');
  });
}
