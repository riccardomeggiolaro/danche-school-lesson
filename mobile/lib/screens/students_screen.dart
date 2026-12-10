import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../session.dart';
import '../widgets/ui.dart';

/// Una scuola con i suoi studenti, per la sezione "Studenti".
class _SchoolStudents {
  final School school;
  final List<SchoolStudent> students;
  _SchoolStudents(this.school, this.students);
}

/// Sezione "Studenti" per insegnanti e gestore: tutti gli studenti delle
/// scuole che gestiscono, con ricerca. Toccando uno studente si scelgono i
/// suoi corsi.
class StudentsTab extends StatefulWidget {
  const StudentsTab({super.key});
  @override
  State<StudentsTab> createState() => _StudentsTabState();
}

class _StudentsTabState extends State<StudentsTab> {
  late Future<List<_SchoolStudents>> _data;
  late int _version;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  static Future<List<_SchoolStudents>> _fetch(Session session) async {
    final me = session.me!;
    final schools = me.isSuperadmin
        ? await session.api.schools()
        : [
            for (final m in me.staffOf)
              School.fromJson({'id': m.schoolId, 'name': m.schoolName})
          ];
    final students = await Future.wait(
        [for (final s in schools) session.api.schoolStudents(s.id)]);
    return [
      for (var i = 0; i < schools.length; i++)
        _SchoolStudents(schools[i], students[i])
    ]..sort((a, b) =>
        a.school.name.toLowerCase().compareTo(b.school.name.toLowerCase()));
  }

  void _load() {
    final session = context.read<Session>();
    _version = session.coursesVersion;
    _data = _fetch(session);
  }

  Future<void> _reload() async {
    setState(_load);
    await _data;
  }

  bool _matches(SchoolStudent s) {
    final q = _query.trim().toLowerCase();
    return q.isEmpty ||
        s.name.toLowerCase().contains(q) ||
        s.email.toLowerCase().contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    if (session.coursesVersion != _version) _load();
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Studenti'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(64),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Cerca per nome o email',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: FutureBuilder<List<_SchoolStudents>>(
          future: _data,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return EmptyState(
                  icon: Icons.cloud_off, text: snap.error.toString());
            }
            final groups = snap.data!;
            final total = groups.fold<int>(0, (n, g) => n + g.students.length);
            if (total == 0) {
              return const EmptyState(
                icon: Icons.groups_outlined,
                text: 'Nessuno studente ancora.\n'
                    'Gli studenti entrano con il codice di un corso.',
              );
            }
            final showSchool = groups.length > 1;
            final children = <Widget>[];
            for (final g in groups) {
              final list = g.students.where(_matches).toList();
              if (list.isEmpty) continue;
              if (showSchool) {
                children.add(Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text('${g.school.name} · ${list.length}',
                      style: theme.textTheme.titleSmall
                          ?.copyWith(color: theme.colorScheme.primary)),
                ));
              }
              for (final s in list) {
                final n = s.courseIds.length;
                children.add(ListTile(
                  leading: CircleAvatar(
                      child:
                          Text(s.name.isEmpty ? '?' : s.name[0].toUpperCase())),
                  title: Text(s.name),
                  subtitle: Text('${s.email}\n'
                      '${n == 0 ? 'Nessun corso' : '$n cors${n == 1 ? 'o' : 'i'}'}'),
                  isThreeLine: true,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            StudentCoursesScreen(school: g.school, student: s),
                      ),
                    );
                    _reload();
                  },
                ));
              }
            }
            if (children.isEmpty) {
              return const EmptyState(
                  icon: Icons.search_off, text: 'Nessuno studente trovato.');
            }
            return ListView(
                padding: const EdgeInsets.only(bottom: 24), children: children);
          },
        ),
      ),
    );
  }
}

/// I corsi della scuola con una spunta per ognuno: spuntare iscrive lo
/// studente, togliere la spunta lo toglie dal corso.
class StudentCoursesScreen extends StatefulWidget {
  final School school;
  final SchoolStudent student;
  const StudentCoursesScreen(
      {super.key, required this.school, required this.student});
  @override
  State<StudentCoursesScreen> createState() => _StudentCoursesScreenState();
}

class _StudentCoursesScreenState extends State<StudentCoursesScreen> {
  List<Course>? _courses;
  Object? _error;
  late final Set<int> _enrolled = {...widget.student.courseIds};
  final Set<int> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final courses =
          await context.read<Session>().api.schoolCourses(widget.school.id);
      if (mounted) setState(() => _courses = courses);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _toggle(Course c, bool add) async {
    final session = context.read<Session>();
    setState(() => _busy.add(c.id));
    try {
      if (add) {
        await session.api.addStudent(c.id, widget.student.userId);
        _enrolled.add(c.id);
      } else {
        await session.api.removeStudent(c.id, widget.student.userId);
        _enrolled.remove(c.id);
      }
      session.coursesChanged();
      if (mounted) {
        showInfo(
            context,
            add
                ? '${widget.student.name} iscritto a "${c.name}"'
                : '${widget.student.name} tolto da "${c.name}"');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(c.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final courses = _courses;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.student.name)),
      body: courses == null
          ? Center(
              child: _error != null
                  ? Text(_error.toString())
                  : const CircularProgressIndicator())
          : ListView(children: [
              ListTile(
                leading: const Icon(Icons.email_outlined),
                title: Text(widget.student.email),
                subtitle: Text(widget.school.name),
              ),
              const Divider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text('Corsi (${_enrolled.length} di ${courses.length})',
                    style: theme.textTheme.titleSmall
                        ?.copyWith(color: theme.colorScheme.primary)),
              ),
              if (courses.isEmpty)
                const ListTile(title: Text('La scuola non ha ancora corsi.')),
              for (final c in courses)
                CheckboxListTile(
                  value: _enrolled.contains(c.id),
                  title: Text(c.name),
                  subtitle: Text(
                      '${c.lessonCount} lezion${c.lessonCount == 1 ? 'e' : 'i'}'),
                  secondary: _busy.contains(c.id)
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.video_library_outlined),
                  onChanged: _busy.contains(c.id)
                      ? null
                      : (v) => _toggle(c, v ?? false),
                ),
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                    'Spunta un corso per iscrivere lo studente, togli la spunta per toglierlo. '
                    'Resta comunque tra gli studenti della scuola.'),
              ),
            ]),
    );
  }
}

/// Dal corso: sceglie con le spunte gli studenti della scuola non ancora
/// iscritti e li aggiunge tutti insieme. Restituisce true se ne ha aggiunti.
class AddStudentsScreen extends StatefulWidget {
  final Course course;
  const AddStudentsScreen({super.key, required this.course});
  @override
  State<AddStudentsScreen> createState() => _AddStudentsScreenState();
}

class _AddStudentsScreenState extends State<AddStudentsScreen> {
  List<SchoolStudent>? _candidates;
  Object? _error;
  final Set<int> _selected = {};
  String _query = '';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final all = await context
          .read<Session>()
          .api
          .schoolStudents(widget.course.schoolId);
      if (!mounted) return;
      setState(() => _candidates =
          all.where((s) => !s.courseIds.contains(widget.course.id)).toList());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  List<SchoolStudent> get _visible {
    final q = _query.trim().toLowerCase();
    return (_candidates ?? [])
        .where((s) =>
            q.isEmpty ||
            s.name.toLowerCase().contains(q) ||
            s.email.toLowerCase().contains(q))
        .toList();
  }

  Future<void> _save() async {
    final session = context.read<Session>();
    setState(() => _saving = true);
    var added = 0;
    try {
      for (final id in _selected) {
        await session.api.addStudent(widget.course.id, id);
        added++;
      }
      session.coursesChanged();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showError(context, e);
      if (added > 0) session.coursesChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final candidates = _candidates;
    final visible = _visible;
    final allVisibleSelected = visible.isNotEmpty &&
        visible.every((s) => _selected.contains(s.userId));
    final n = _selected.length;
    return Scaffold(
      appBar: AppBar(
        title: Text('Aggiungi a ${widget.course.name}'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(64),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Cerca per nome o email',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
        ),
      ),
      body: candidates == null
          ? Center(
              child: _error != null
                  ? Text(_error.toString())
                  : const CircularProgressIndicator())
          : candidates.isEmpty
              ? const EmptyState(
                  icon: Icons.groups_outlined,
                  text: 'Tutti gli studenti della scuola sono già iscritti.\n'
                      'I nuovi studenti entrano con il codice del corso.')
              : ListView(padding: const EdgeInsets.only(bottom: 96), children: [
                  if (visible.length > 1)
                    CheckboxListTile(
                      value: allVisibleSelected,
                      title: const Text('Seleziona tutti'),
                      onChanged: _saving
                          ? null
                          : (v) => setState(() {
                                for (final s in visible) {
                                  v == true
                                      ? _selected.add(s.userId)
                                      : _selected.remove(s.userId);
                                }
                              }),
                    ),
                  if (visible.isEmpty)
                    const ListTile(title: Text('Nessuno studente trovato.')),
                  for (final s in visible)
                    CheckboxListTile(
                      value: _selected.contains(s.userId),
                      secondary: CircleAvatar(
                          child: Text(
                              s.name.isEmpty ? '?' : s.name[0].toUpperCase())),
                      title: Text(s.name),
                      subtitle: Text(s.email),
                      onChanged: _saving
                          ? null
                          : (v) => setState(() => v == true
                              ? _selected.add(s.userId)
                              : _selected.remove(s.userId)),
                    ),
                ]),
      floatingActionButton: n == 0
          ? null
          : FloatingActionButton.extended(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.person_add),
              label: Text('Aggiungi $n'),
            ),
    );
  }
}
