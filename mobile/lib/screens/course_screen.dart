import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../models.dart';
import '../session.dart';
import '../widgets/doc_status.dart';
import '../widgets/ui.dart';
import 'students_screen.dart';
import 'lesson_form_screen.dart';
import 'player_screen.dart';

final _dateFmt = DateFormat('EEEE d MMMM y', 'it_IT');

IconData _kindIcon(String? kind) => switch (kind) {
      null => Icons.hourglass_empty,
      'youtube' => Icons.smart_display,
      'drive' => Icons.add_to_drive,
      'web' => Icons.public,
      _ => Icons.play_arrow,
    };

class CourseScreen extends StatefulWidget {
  final int courseId;
  const CourseScreen({super.key, required this.courseId});
  @override
  State<CourseScreen> createState() => _CourseScreenState();
}

class _CourseScreenState extends State<CourseScreen> {
  Course? _course;
  List<Lesson>? _lessons;
  List<Student>? _students;
  Object? _error;

  Api get _api => context.read<Session>().api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final course = await _api.course(widget.courseId);
      final lessons = await _api.lessons(widget.courseId);
      final students =
          isStaff(course.myRole) ? await _api.students(widget.courseId) : null;
      if (!mounted) return;
      setState(() {
        _course = course;
        _lessons = lessons;
        _students = students;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _editLesson([Lesson? lesson]) async {
    final saved = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
            builder: (_) =>
                LessonFormScreen(courseId: widget.courseId, lesson: lesson)));
    if (saved == true) _load();
  }

  Future<void> _deleteLesson(Lesson l) async {
    if (!await confirmDialog(
        context,
        'Eliminare la lezione?',
        l.isUpload
            ? '"${l.title}" e il suo video verranno eliminati.'
            : '"${l.title}" non sarà più visibile agli studenti. Il video resta dov\'è.')) {
      return;
    }
    try {
      await _api.deleteLesson(l.id);
      _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _courseMenu(String action) async {
    final c = _course!;
    try {
      switch (action) {
        case 'edit':
          final saved = await Navigator.push<bool>(context,
              MaterialPageRoute(builder: (_) => CourseFormScreen(course: c)));
          if (saved == true) _load();
        case 'code':
          if (await confirmDialog(context, 'Nuovo codice?',
              'Il codice attuale smetterà di funzionare. Gli studenti già iscritti restano.',
              confirm: 'Rigenera')) {
            await _api.regenerateCode(c.id);
            _load();
          }
        case 'delete':
          if (await confirmDialog(context, 'Eliminare il corso?',
              'Verranno eliminate tutte le lezioni e le iscrizioni di "${c.name}".')) {
            await _api.deleteCourse(c.id);
            if (mounted) Navigator.pop(context);
          }
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _course;
    if (c == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: _error != null
              ? Text(_error.toString())
              : const CircularProgressIndicator(),
        ),
      );
    }
    final staff = isStaff(c.myRole);
    final lessonsView =
        RefreshIndicator(onRefresh: _load, child: _lessonList(staff));
    final menu = PopupMenuButton<String>(
      onSelected: _courseMenu,
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'edit', child: Text('Modifica corso')),
        const PopupMenuItem(
            value: 'code', child: Text('Rigenera codice iscrizione')),
        const PopupMenuItem(value: 'delete', child: Text('Elimina corso')),
      ],
    );

    // Gli studenti vedono solo le lezioni, senza azioni sul corso.
    if (!staff) {
      return Scaffold(appBar: AppBar(title: Text(c.name)), body: lessonsView);
    }
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(c.name),
          actions: [menu],
          bottom: TabBar(tabs: [
            Tab(text: 'Lezioni (${_lessons?.length ?? 0})'),
            Tab(text: 'Studenti (${_students?.length ?? 0})'),
          ]),
        ),
        // Il pulsante cambia con la scheda: lezioni o studenti.
        floatingActionButton: Builder(builder: (ctx) {
          final tabs = DefaultTabController.of(ctx);
          return AnimatedBuilder(
            animation: tabs,
            builder: (_, __) => tabs.index == 0
                ? FloatingActionButton.extended(
                    key: const ValueKey('lesson'),
                    onPressed: () => _editLesson(),
                    icon: const Icon(Icons.video_call),
                    label: const Text('Nuova lezione'),
                  )
                : FloatingActionButton.extended(
                    key: const ValueKey('students'),
                    onPressed: () => _addStudents(c),
                    icon: const Icon(Icons.group_add),
                    label: const Text('Aggiungi studenti'),
                  ),
          );
        }),
        body: TabBarView(children: [
          lessonsView,
          RefreshIndicator(onRefresh: _load, child: _studentList(c)),
        ]),
      ),
    );
  }

  Widget _lessonList(bool staff) {
    final lessons = _lessons ?? [];
    if (lessons.isEmpty) {
      return EmptyState(
        icon: Icons.ondemand_video,
        text: staff
            ? 'Nessuna lezione. Tocca "Nuova lezione" per caricare un video o aggiungere un link.'
            : 'Non ci sono ancora lezioni dal giorno della tua iscrizione.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 96),
      itemCount: lessons.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final l = lessons[i];
        if (l.locked) {
          final muted = Theme.of(context).colorScheme.outline;
          return ListTile(
            leading: const CircleAvatar(child: Icon(Icons.lock)),
            title: Text(l.title, style: TextStyle(color: muted)),
            subtitle: Text('${_dateFmt.format(l.lessonDate)}\n'
                'Bloccata: abbonamento scaduto'),
            isThreeLine: true,
            onTap: () => showDialog(
              context: context,
              builder: (ctx) => AlertDialog(
                icon: const Icon(Icons.lock),
                title: const Text('Lezione bloccata'),
                content: const Text(
                    'Il tuo abbonamento è scaduto prima di questa lezione. '
                    'Le lezioni precedenti restano disponibili.\n\n'
                    'Rivolgiti alla scuola per rinnovarlo.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('OK')),
                ],
              ),
            ),
          );
        }
        return ListTile(
          leading: CircleAvatar(child: Icon(_kindIcon(l.videoKind))),
          title: Text(l.title),
          subtitle: Text([
            _dateFmt.format(l.lessonDate),
            if (!l.hasVideo) 'Video da caricare: tocca per completare',
            if (l.description.isNotEmpty) l.description,
          ].join('\n')),
          isThreeLine: l.description.isNotEmpty || !l.hasVideo,
          onTap: () => l.hasVideo
              ? Navigator.push(context,
                  MaterialPageRoute(builder: (_) => PlayerScreen(lesson: l)))
              : _editLesson(l),
          trailing: staff
              ? PopupMenuButton<String>(
                  onSelected: (v) =>
                      v == 'edit' ? _editLesson(l) : _deleteLesson(l),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('Modifica')),
                    PopupMenuItem(value: 'delete', child: Text('Elimina')),
                  ],
                )
              : null,
        );
      },
    );
  }

  Future<void> _addStudents(Course c) async {
    final added = await Navigator.push<bool>(context,
        MaterialPageRoute(builder: (_) => AddStudentsScreen(course: c)));
    if (added == true) {
      await _load();
      if (mounted) showInfo(context, 'Studenti aggiunti al corso');
    }
  }

  Widget _studentList(Course c) {
    final students = _students ?? [];
    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        Card(
          margin: const EdgeInsets.all(16),
          child: ListTile(
            leading: const Icon(Icons.key),
            title: Text(c.enrollCode ?? '',
                style: const TextStyle(
                    fontSize: 22,
                    letterSpacing: 3,
                    fontWeight: FontWeight.bold)),
            subtitle: const Text(
                'Codice di iscrizione: condividilo con gli studenti del corso'),
            trailing: IconButton(
              icon: const Icon(Icons.copy),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: c.enrollCode ?? ''));
                showInfo(context, 'Codice copiato');
              },
            ),
          ),
        ),
        if (students.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
                'Nessuno studente iscritto.\n'
                'Condividi il codice qui sopra, oppure tocca "Aggiungi studenti" '
                'per scegliere tra gli studenti della scuola.',
                textAlign: TextAlign.center),
          ),
        for (final s in students)
          ListTile(
            leading: const Icon(Icons.person),
            title: Text(s.name),
            subtitle: Text(
                '${s.email}\nVede le lezioni dal ${formatDate(s.visibleFrom)}'),
            isThreeLine: true,
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                helpText: '${s.name} vede le lezioni dal',
                initialDate: s.visibleFrom,
                firstDate: DateTime(2000),
                lastDate: DateTime(DateTime.now().year + 5),
              );
              if (picked == null) return;
              try {
                await _api.setVisibleFrom(c.id, s.userId, picked);
                _load();
              } catch (e) {
                if (mounted) showError(context, e);
              }
            },
            trailing: IconButton(
              tooltip: 'Rimuovi dal corso',
              icon: const Icon(Icons.person_remove),
              onPressed: () async {
                if (!await confirmDialog(context, 'Rimuovere ${s.name}?',
                    'Non potrà più vedere le lezioni di questo corso.',
                    confirm: 'Rimuovi')) {
                  return;
                }
                try {
                  await _api.removeStudent(c.id, s.userId);
                  _load();
                } catch (e) {
                  if (mounted) showError(context, e);
                }
              },
            ),
          ),
      ],
    );
  }
}

/// Crea un corso (con [school]) o modifica [course].
class CourseFormScreen extends StatefulWidget {
  final Membership? school;
  final Course? course;
  const CourseFormScreen({super.key, this.school, this.course});
  @override
  State<CourseFormScreen> createState() => _CourseFormScreenState();
}

class _CourseFormScreenState extends State<CourseFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.course?.name);
  late final _description =
      TextEditingController(text: widget.course?.description);
  bool _busy = false;

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final api = context.read<Session>().api;
    try {
      if (widget.course != null) {
        await api.updateCourse(
            widget.course!.id, _name.text.trim(), _description.text.trim());
      } else {
        await api.createCourse(widget.school!.schoolId, _name.text.trim(),
            _description.text.trim());
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.course != null
            ? 'Modifica corso'
            : 'Nuovo corso · ${widget.school!.schoolName}'),
      ),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          TextFormField(
            controller: _name,
            autofocus: widget.course == null,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Nome del corso'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'Obbligatorio' : null,
          ),
          TextFormField(
            controller: _description,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration:
                const InputDecoration(labelText: 'Descrizione (facoltativa)'),
          ),
          const SizedBox(height: 24),
          FilledButton(
              onPressed: _busy ? null : _save, child: const Text('Salva')),
        ]),
      ),
    );
  }
}
