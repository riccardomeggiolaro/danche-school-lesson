import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../session.dart';
import '../widgets/doc_status.dart';
import '../widgets/school_code.dart';
import '../widgets/school_switcher.dart';
import '../widgets/ui.dart';
import 'document_screen.dart';
import 'new_student_screen.dart';

/// Una scuola con i suoi studenti, per la sezione "Studenti".
class _SchoolStudents {
  final School school;
  final List<SchoolStudent> students;

  /// Registrati dall'insegnante, in attesa che completino l'iscrizione.
  final List<StudentInviteInfo> invites;
  _SchoolStudents(this.school, this.students, this.invites);
}

/// Sezione "Studenti" per insegnanti e gestore: tutti gli studenti delle
/// scuole che gestiscono, con ricerca. Toccando uno studente si scelgono i
/// suoi corsi.
class StudentsTab extends StatefulWidget {
  const StudentsTab({super.key});
  @override
  State<StudentsTab> createState() => _StudentsTabState();
}

enum _Filter { all, toValidate, missingDocs, expired }

class _StudentsTabState extends State<StudentsTab> {
  late Future<List<_SchoolStudents>> _data;
  late int _version;
  String _query = '';
  _Filter _filter = _Filter.all;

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
            // Solo la scuola scelta, se lì è insegnante.
            for (final m in [session.currentSchool].nonNulls)
              if (isStaff(m.role))
                School.fromJson({'id': m.schoolId, 'name': m.schoolName})
          ];
    final students = Future.wait(
        [for (final s in schools) session.api.schoolStudents(s.id)]);
    final invites = Future.wait(
        [for (final s in schools) session.api.studentInvites(s.id)]);
    final (st, inv) = (await students, await invites);
    return [
      for (var i = 0; i < schools.length; i++)
        _SchoolStudents(schools[i], st[i], inv[i])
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

  Future<void> _showCode() async {
    final groups = await _data;
    if (!mounted) return;
    await showSchoolCode(context, [for (final g in groups) g.school]);
  }

  bool _matches(SchoolStudent s) {
    final ok = switch (_filter) {
      _Filter.all => true,
      _Filter.toValidate => s.docsPending > 0,
      _Filter.missingDocs => s.docsTodo > 0,
      _Filter.expired => s.subscriptionExpired,
    };
    final q = _query.trim().toLowerCase();
    return ok &&
        (q.isEmpty ||
            s.name.toLowerCase().contains(q) ||
            s.email.toLowerCase().contains(q));
  }

  Future<void> _newStudent() async {
    final groups = await _data;
    if (!mounted) return;
    if (groups.isEmpty) {
      return showInfo(context, 'Crea prima una scuola dalla sezione "Scuole".');
    }
    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            NewStudentScreen(schools: [for (final g in groups) g.school]),
      ),
    );
    if (added == true) await _reload();
  }

  Future<void> _inviteActions(StudentInviteInfo inv, School school) async {
    final session = context.read<Session>();
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(
            title: Text(inv.name),
            subtitle: Text('${inv.email}\nCodice ${inv.code}'),
            isThreeLine: true,
          ),
          ListTile(
            leading: const Icon(Icons.chat_outlined),
            title: const Text('Condividi su WhatsApp'),
            onTap: () => Navigator.pop(ctx, 'whatsapp'),
          ),
          ListTile(
            leading: const Icon(Icons.copy),
            title: const Text('Copia il messaggio con il link'),
            onTap: () => Navigator.pop(ctx, 'copy'),
          ),
          ListTile(
            leading: const Icon(Icons.forward_to_inbox),
            title: const Text('Rimanda l\'email'),
            subtitle: const Text('Rinnova anche la scadenza del codice'),
            onTap: () => Navigator.pop(ctx, 'resend'),
          ),
          ListTile(
            leading: Icon(Icons.delete_outline,
                color: Theme.of(ctx).colorScheme.error),
            title: const Text('Annulla l\'invito'),
            onTap: () => Navigator.pop(ctx, 'cancel'),
          ),
        ]),
      ),
    );
    if (action == null || !mounted) return;
    try {
      switch (action) {
        case 'whatsapp':
          await shareOnWhatsApp(inv.shareText(school.name));
        case 'copy':
          await Clipboard.setData(
              ClipboardData(text: inv.shareText(school.name)));
          if (mounted) showInfo(context, 'Messaggio copiato');
        case 'resend':
          final r = await session.api.resendStudentInvite(inv.id);
          if (mounted) {
            await showNewStudentResult(context, r, school.name,
                name: inv.name, email: inv.email);
          }
          await _reload();
        case 'cancel':
          if (await confirmDialog(context, 'Annullare l\'invito?',
              'Il codice di ${inv.name} smetterà di funzionare.',
              confirm: 'Annulla invito')) {
            await session.api.cancelStudentInvite(inv.id);
            await _reload();
          }
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Stato complessivo dei documenti: ❗ da fare, ⚠ da convalidare, ✓ a posto.
  static DocState _docState(SchoolStudent s) => s.docsTodo > 0
      ? DocState.missing
      : s.docsPending > 0
          ? DocState.pending
          : s.docsExpiring > 0
              ? DocState.expiring
              : DocState.valid;

  Widget _filters(List<_SchoolStudents> groups) {
    final all = groups.expand((g) => g.students).toList();
    int count(bool Function(SchoolStudent) f) => all.where(f).length;
    final options = [
      (_Filter.all, 'Tutti', all.length),
      (_Filter.toValidate, 'Da convalidare', count((s) => s.docsPending > 0)),
      (_Filter.missingDocs, 'Documenti mancanti', count((s) => s.docsTodo > 0)),
      (
        _Filter.expired,
        'Abbonamento scaduto',
        count((s) => s.subscriptionExpired)
      ),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(children: [
        for (final (f, label, n) in options)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilterChip(
              label: Text('$label ($n)'),
              selected: _filter == f,
              onSelected: (_) => setState(() => _filter = f),
            ),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    if (session.coursesVersion != _version) _load();
    final theme = Theme.of(context);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newStudent,
        icon: const Icon(Icons.person_add),
        label: const Text('Nuovo studente'),
      ),
      appBar: AppBar(
        title: const SchoolTitle(fallback: 'Studenti'),
        actions: [
          IconButton(
            icon: const Icon(Icons.key),
            tooltip: 'Codice della scuola',
            onPressed: _showCode,
          ),
        ],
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
            final total = groups.fold<int>(
                0, (n, g) => n + g.students.length + g.invites.length);
            if (total == 0) {
              return const EmptyState(
                icon: Icons.groups_outlined,
                text: 'Nessuno studente ancora.\n'
                    'Tocca "Nuovo studente" per registrarne uno, oppure '
                    'condividi il codice della scuola (icona della chiave in alto).',
              );
            }
            final showSchool = groups.length > 1;
            final children = <Widget>[_filters(groups)];
            for (final g in groups) {
              final list = g.students.where(_matches).toList();
              final q = _query.trim().toLowerCase();
              final invites = _filter == _Filter.all
                  ? g.invites
                      .where((i) =>
                          q.isEmpty ||
                          i.name.toLowerCase().contains(q) ||
                          i.email.toLowerCase().contains(q))
                      .toList()
                  : <StudentInviteInfo>[];
              if (list.isEmpty && invites.isEmpty) continue;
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
                final until = s.activeUntil;
                children.add(ListTile(
                  leading: CircleAvatar(
                      child:
                          Text(s.name.isEmpty ? '?' : s.name[0].toUpperCase())),
                  title: Text(s.name),
                  subtitle: Text.rich(TextSpan(children: [
                    TextSpan(text: '${s.email}\n'),
                    n == 0
                        ? TextSpan(
                            text: 'Nessun corso: assegnane uno',
                            style: TextStyle(color: Colors.orange.shade800))
                        : TextSpan(text: '$n cors${n == 1 ? 'o' : 'i'}'),
                    if (until != null)
                      TextSpan(
                        text: s.subscriptionExpired
                            ? ' · scaduto il ${formatDate(until)}'
                            : ' · fino al ${formatDate(until)}',
                        style: s.subscriptionExpired
                            ? TextStyle(color: Colors.red.shade600)
                            : null,
                      ),
                  ])),
                  isThreeLine: true,
                  trailing: Tooltip(
                    message: switch (_docState(s)) {
                      DocState.missing => 'Documenti da caricare',
                      DocState.pending => 'Documenti da convalidare',
                      DocState.expiring => 'Documenti in scadenza',
                      _ => 'Documenti a posto',
                    },
                    child: DocStateIcon(_docState(s)),
                  ),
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
              if (invites.isNotEmpty) {
                children.add(Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text('In attesa di registrazione · ${invites.length}',
                      style: theme.textTheme.titleSmall
                          ?.copyWith(color: theme.colorScheme.outline)),
                ));
                for (final inv in invites) {
                  children.add(ListTile(
                    leading: const CircleAvatar(
                        child: Icon(Icons.hourglass_top, size: 20)),
                    title: Text(inv.name),
                    subtitle: Text.rich(TextSpan(children: [
                      TextSpan(text: '${inv.email}\n'),
                      inv.expired
                          ? TextSpan(
                              text: 'Invito scaduto: rimandalo',
                              style: TextStyle(color: Colors.red.shade600))
                          : TextSpan(
                              text: inv.emailSentAt != null
                                  ? 'Email inviata · scade il ${formatDate(inv.expiresAt)}'
                                  : 'Email non inviata · codice ${inv.code}'),
                    ])),
                    isThreeLine: true,
                    trailing: const Icon(Icons.more_vert),
                    onTap: () => _inviteActions(inv, g.school),
                  ));
                }
              }
            }
            if (children.length == 1) {
              children.add(const Padding(
                padding: EdgeInsets.all(32),
                child: Text('Nessuno studente trovato.',
                    textAlign: TextAlign.center),
              ));
            }
            return ListView(
                padding: const EdgeInsets.only(bottom: 96), children: children);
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
  SchoolDocs? _docs;
  Object? _error;
  late final Set<int> _enrolled = {...widget.student.courseIds};
  late final Map<int, DateTime> _since = {...widget.student.visibleFrom};
  final Set<int> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<Session>().api;
    try {
      final courses = api.schoolCourses(widget.school.id);
      final docs =
          api.studentDocuments(widget.school.id, widget.student.userId);
      final (c, d) = (await courses, await docs);
      if (mounted) {
        setState(() {
          _courses = c;
          _docs = d;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _setSubscription(DateTime? until) async {
    final session = context.read<Session>();
    try {
      await session.api
          .setSubscription(widget.school.id, widget.student.userId, until);
      session.coursesChanged();
      await _load();
      if (mounted) {
        showInfo(
            context,
            until == null
                ? 'Abbonamento senza scadenza'
                : 'Abilitato fino al ${formatDate(until)}');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Scelta rapida: +1, +3, +12 mesi dalla scadenza attuale (o da oggi).
  Future<void> _editSubscription() async {
    final current = _docs?.activeUntil;
    final base = current != null && !isPast(current) ? current : today();
    DateTime plusMonths(int m) => DateTime(base.year, base.month + m, base.day);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(
            title: Text('Abbonamento di ${widget.student.name}'),
            subtitle: Text(current == null
                ? 'Ora senza scadenza'
                : 'Ora fino al ${formatDate(current)}'),
          ),
          for (final (m, label) in [
            (1, '+1 mese'),
            (3, '+3 mesi'),
            (12, '+1 anno')
          ])
            ListTile(
              leading: const Icon(Icons.add_circle_outline),
              title: Text(label),
              subtitle: Text('Fino al ${formatDate(plusMonths(m))}'),
              onTap: () => Navigator.pop(ctx, 'm$m'),
            ),
          ListTile(
            leading: const Icon(Icons.edit_calendar),
            title: const Text('Scegli una data'),
            onTap: () => Navigator.pop(ctx, 'date'),
          ),
          ListTile(
            leading: const Icon(Icons.all_inclusive),
            title: const Text('Senza scadenza'),
            onTap: () => Navigator.pop(ctx, 'none'),
          ),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'none') return _setSubscription(null);
    if (choice.startsWith('m')) {
      return _setSubscription(plusMonths(int.parse(choice.substring(1))));
    }
    final picked = await showDatePicker(
      context: context,
      helpText: 'Abilitato fino al',
      initialDate: current ?? today(),
      firstDate: DateTime(2000),
      lastDate: DateTime(today().year + 10),
    );
    if (picked != null) await _setSubscription(picked);
  }

  /// Cambia il giorno da cui lo studente vede le lezioni del corso.
  Future<void> _editSince(Course c) async {
    final session = context.read<Session>();
    final picked = await showDatePicker(
      context: context,
      helpText: 'Vede le lezioni di ${c.name} dal',
      initialDate: _since[c.id] ?? today(),
      firstDate: DateTime(2000),
      lastDate: DateTime(today().year + 5),
    );
    if (picked == null) return;
    setState(() => _busy.add(c.id));
    try {
      await session.api.setVisibleFrom(c.id, widget.student.userId, picked);
      _since[c.id] = picked;
      session.coursesChanged();
      if (mounted) {
        showInfo(context,
            '${widget.student.name} vede le lezioni di "${c.name}" dal ${formatDate(picked)}');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(c.id));
    }
  }

  Future<void> _toggle(Course c, bool add) async {
    final session = context.read<Session>();
    setState(() => _busy.add(c.id));
    try {
      if (add) {
        await session.api.addStudent(c.id, widget.student.userId);
        _enrolled.add(c.id);
        _since[c.id] = today();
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
              Builder(builder: (context) {
                final (text, color) =
                    subscriptionText(_docs?.activeUntil, context);
                return ListTile(
                  leading: Icon(Icons.card_membership, color: color),
                  title: Text(text, style: TextStyle(color: color)),
                  subtitle: const Text(
                      'Le lezioni con data successiva restano bloccate'),
                  trailing: const Icon(Icons.edit),
                  onTap: _editSubscription,
                );
              }),
              const Divider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text('Documenti',
                    style: theme.textTheme.titleSmall
                        ?.copyWith(color: theme.colorScheme.primary)),
              ),
              if (_docs!.slots.isEmpty)
                const ListTile(title: Text('La scuola non chiede documenti.')),
              for (final slot in _docs!.slots)
                ListTile(
                  leading: DocStateIcon(slot.state),
                  title: Text(slot.type.name),
                  subtitle: Text(docStateText(slot)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => DocumentScreen(
                                slot: slot,
                                studentName: widget.student.name,
                                staff: true)));
                    _load();
                  },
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
                Builder(builder: (context) {
                  final enrolled = _enrolled.contains(c.id);
                  final busy = _busy.contains(c.id);
                  final since = _since[c.id];
                  return ListTile(
                    leading: busy
                        ? const SizedBox(
                            width: 40,
                            height: 24,
                            child: Center(
                                child: SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2))))
                        : Checkbox(
                            value: enrolled,
                            onChanged: (v) => _toggle(c, v ?? false)),
                    title: Text(c.name),
                    subtitle: Text(
                        '${c.lessonCount} lezion${c.lessonCount == 1 ? 'e' : 'i'}'),
                    onTap: busy ? null : () => _toggle(c, !enrolled),
                    // Iscritto: da che giorno vede le lezioni (si può cambiare).
                    trailing: enrolled && since != null
                        ? TextButton.icon(
                            icon: const Icon(Icons.edit_calendar, size: 18),
                            label: Text('dal ${formatDate(since)}'),
                            onPressed: busy ? null : () => _editSince(c),
                          )
                        : null,
                  );
                }),
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                    'Spunta un corso per iscrivere lo studente, togli la spunta per toglierlo. '
                    'Lo studente vede le lezioni dal giorno dell\'iscrizione: tocca la data '
                    'per cambiarla. Resta comunque tra gli studenti della scuola.'),
              ),
              const Divider(),
              ListTile(
                leading:
                    Icon(Icons.person_remove, color: theme.colorScheme.error),
                title: Text('Togli dalla scuola',
                    style: TextStyle(color: theme.colorScheme.error)),
                subtitle: Text(
                    'Esce da tutti i corsi di ${widget.school.name}; '
                    'abbonamento e documenti di questa scuola vengono cancellati.'),
                onTap: _removing ? null : _removeFromSchool,
              ),
              const SizedBox(height: 24),
            ]),
    );
  }

  bool _removing = false;

  Future<void> _removeFromSchool() async {
    final session = context.read<Session>();
    final name = widget.student.name;
    if (!await confirmDialog(
        context,
        'Togliere $name dalla scuola?',
        'Non vedrà più i corsi di ${widget.school.name}. Abbonamento e documenti '
            'caricati per questa scuola vengono cancellati. Il suo account resta, '
            'e potrai invitarlo di nuovo.',
        confirm: 'Togli')) {
      return;
    }
    setState(() => _removing = true);
    try {
      await session.api.removeMember(widget.school.id, widget.student.userId);
      session.coursesChanged();
      if (!mounted) return;
      showInfo(context, '$name non fa più parte della scuola');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _removing = false);
    }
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
                      'I nuovi studenti entrano con il codice della scuola (sezione Studenti).')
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
