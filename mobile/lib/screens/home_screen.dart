import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../session.dart';
import '../widgets/doc_status.dart';
import '../widgets/ui.dart';
import 'course_screen.dart';
import 'document_screen.dart';
import 'platform_screen.dart';
import 'students_screen.dart';

/// Schermata principale con il menu in basso. Le voci dipendono dal ruolo:
/// Corsi per tutti, Studenti per insegnanti e gestore, Scuole solo per il
/// gestore della piattaforma, Profilo.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final me = session.me!;
    final tabs = <(NavigationDestination, Widget)>[
      (
        const NavigationDestination(
            icon: Icon(Icons.video_library_outlined),
            selectedIcon: Icon(Icons.video_library),
            label: 'Corsi'),
        const CoursesTab(),
      ),
      if (me.isSuperadmin || me.staffOf.isNotEmpty)
        (
          const NavigationDestination(
              icon: Icon(Icons.groups_outlined),
              selectedIcon: Icon(Icons.groups),
              label: 'Studenti'),
          const StudentsTab(),
        ),
      if (me.isSuperadmin)
        (
          const NavigationDestination(
              icon: Icon(Icons.school_outlined),
              selectedIcon: Icon(Icons.school),
              label: 'Scuole'),
          const PlatformScreen(),
        ),
      (
        NavigationDestination(
            // Pallino rosso se lo studente ha documenti da caricare.
            icon: Badge(
                isLabelVisible: session.docsToDo > 0,
                label: Text('${session.docsToDo}'),
                child: const Icon(Icons.person_outline)),
            selectedIcon: Badge(
                isLabelVisible: session.docsToDo > 0,
                label: Text('${session.docsToDo}'),
                child: const Icon(Icons.person)),
            label: 'Profilo'),
        const ProfileTab(),
      ),
    ];
    // Se cambiano i ruoli (es. l'utente esce da una scuola) l'indice può non esistere più.
    final index = _index.clamp(0, tabs.length - 1);
    return Scaffold(
      body: IndexedStack(
        index: index,
        children: [for (final t in tabs) t.$2],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: [for (final t in tabs) t.$1],
      ),
    );
  }
}

/// Elenco dei corsi visibili, raggruppati per scuola.
class CoursesTab extends StatefulWidget {
  const CoursesTab({super.key});
  @override
  State<CoursesTab> createState() => _CoursesTabState();
}

class _CoursesTabState extends State<CoursesTab> {
  late Future<(List<Course>, List<School>)> _data;
  late int _version;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Corsi visibili e, per il gestore, tutte le scuole (anche quelle vuote).
  static Future<(List<Course>, List<School>)> _fetch(Session session) async {
    final courses = session.api.myCourses();
    final schools =
        session.me!.isSuperadmin ? await session.api.schools() : <School>[];
    return (await courses, schools);
  }

  void _load() {
    final session = context.read<Session>();
    _version = session.coursesVersion;
    _data = _fetch(session);
  }

  Future<void> _reload() async {
    final session = context.read<Session>();
    setState(_load);
    await Future.wait([_data, session.refresh()]);
  }

  Future<void> _joinCourse() async {
    if (await joinCourseDialog(context) && mounted) await _reload();
  }

  Future<void> _newCourse(Membership school) async {
    final created = await Navigator.push<bool>(context,
        MaterialPageRoute(builder: (_) => CourseFormScreen(school: school)));
    if (created == true) await _reload();
  }

  /// Le scuole in cui l'utente può creare corsi: tutte per il gestore.
  Future<List<Membership>> _creatableSchools() async {
    final me = context.read<Session>().me!;
    if (!me.isSuperadmin) return me.staffOf;
    final (_, schools) = await _data;
    return [
      for (final s in schools)
        Membership.fromJson(
            {'school_id': s.id, 'school_name': s.name, 'role': 'admin'})
    ];
  }

  Future<void> _chooseSchoolForCourse() async {
    final options = await _creatableSchools();
    if (!mounted) return;
    if (options.isEmpty) {
      return showInfo(context, 'Crea prima una scuola dalla sezione "Scuole".');
    }
    if (options.length == 1) return _newCourse(options.first);
    final school = await showModalBottomSheet<Membership>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('In quale scuola?')),
          for (final m in options)
            ListTile(
              leading: const Icon(Icons.school),
              title: Text(m.schoolName),
              onTap: () => Navigator.pop(ctx, m),
            ),
        ]),
      ),
    );
    if (school != null) await _newCourse(school);
  }

  Widget _courseTile(Course c) => ListTile(
        leading: const CircleAvatar(child: Icon(Icons.video_library)),
        title: Text(c.name),
        subtitle:
            Text('${c.lessonCount} lezion${c.lessonCount == 1 ? 'e' : 'i'}'
                '${c.myRole == Role.teacher ? ' · Insegnante' : ''}'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          await Navigator.push(context,
              MaterialPageRoute(builder: (_) => CourseScreen(courseId: c.id)));
          _reload();
        },
      );

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    if (session.coursesVersion != _version) _load();
    final me = session.me!;
    final owner = me.isSuperadmin;
    final student = !owner && me.staffOf.isEmpty;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(owner ? 'Tutti i corsi' : 'I miei corsi')),
      floatingActionButton: student
          ? FloatingActionButton.extended(
              onPressed: _joinCourse,
              icon: const Icon(Icons.add),
              label: const Text('Iscriviti'))
          : FloatingActionButton.extended(
              onPressed: _chooseSchoolForCourse,
              icon: const Icon(Icons.add),
              label: const Text('Nuovo corso')),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: FutureBuilder<(List<Course>, List<School>)>(
          future: _data,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return EmptyState(
                  icon: Icons.cloud_off, text: snap.error.toString());
            }
            final (courses, schools) = snap.data!;
            // Gruppi per scuola: il gestore vede anche le scuole senza corsi.
            final groups = <int, (String, List<Course>)>{
              for (final s in schools) s.id: (s.name, <Course>[]),
            };
            for (final c in courses) {
              groups
                  .putIfAbsent(c.schoolId, () => (c.schoolName, []))
                  .$2
                  .add(c);
            }
            if (groups.isEmpty) {
              return EmptyState(
                icon: owner ? Icons.school : Icons.video_library_outlined,
                text: owner
                    ? 'Nessuna scuola ancora.\nCreane una dalla sezione "Scuole".'
                    : student
                        ? 'Non sei ancora iscritto a nessun corso.\nChiedi il codice al tuo insegnante e tocca "Iscriviti".'
                        : 'Nessun corso ancora. Creane uno con "Nuovo corso".',
              );
            }
            final expired = [
              for (final m in me.memberships)
                if (m.role == Role.student && m.subscriptionExpired) m
            ];
            final sorted = groups.values.toList()
              ..sort(
                  (a, b) => a.$1.toLowerCase().compareTo(b.$1.toLowerCase()));
            return ListView(
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                for (final m in expired)
                  Card(
                    margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                    color: theme.colorScheme.errorContainer,
                    child: ListTile(
                      leading: const Icon(Icons.lock_clock),
                      title: Text(
                          'Abbonamento ${m.schoolName} scaduto il ${formatDate(m.activeUntil!)}'),
                      subtitle: const Text(
                          'Le lezioni successive sono bloccate: rivolgiti alla scuola per rinnovarlo.'),
                    ),
                  ),
                for (final (name, list) in sorted) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Text(name,
                        style: theme.textTheme.titleSmall
                            ?.copyWith(color: theme.colorScheme.primary)),
                  ),
                  if (list.isEmpty)
                    ListTile(
                      dense: true,
                      title: Text('Nessun corso',
                          style: TextStyle(color: theme.colorScheme.outline)),
                    ),
                  for (final c in list) _courseTile(c),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Profilo: dati dell'account, ruoli, server ed esci.
/// Gli inviti si usano in registrazione, i codici corso con "Iscriviti" nei Corsi.
class ProfileTab extends StatelessWidget {
  const ProfileTab({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final me = session.me!;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Profilo')),
      body: ListView(children: [
        ListTile(
          leading: CircleAvatar(
              child: Text(me.name.isEmpty ? '?' : me.name[0].toUpperCase())),
          title: Text(me.name, style: theme.textTheme.titleMedium),
          subtitle: Text(me.email),
        ),
        if (me.isSuperadmin)
          const ListTile(
            leading: Icon(Icons.admin_panel_settings),
            title: Text('Gestore della piattaforma'),
          ),
        // Il gestore vede tutte le scuole: niente ruoli per singola scuola.
        if (!me.isSuperadmin)
          for (final m in me.memberships)
            if (m.role != Role.student)
              ListTile(
                leading: const Icon(Icons.school_outlined),
                title: Text(m.schoolName),
                subtitle: Text(roleLabel(m.role)),
              ),
        // Studente: per ogni scuola abbonamento e documenti richiesti.
        for (final school in session.myDocs) ...[
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(school.schoolName,
                style: theme.textTheme.titleSmall
                    ?.copyWith(color: theme.colorScheme.primary)),
          ),
          Builder(builder: (context) {
            final (text, color) = subscriptionText(school.activeUntil, context);
            return ListTile(
              leading: Icon(Icons.card_membership, color: color),
              title: Text(text, style: TextStyle(color: color)),
            );
          }),
          if (school.slots.isEmpty)
            const ListTile(
              leading: Icon(Icons.description_outlined),
              title: Text('Nessun documento richiesto'),
            ),
          for (final slot in school.slots)
            ListTile(
              leading: DocStateIcon(slot.state),
              title: Text(slot.type.name),
              subtitle: Text(docStateText(slot)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => DocumentScreen(slot: slot)));
                try {
                  await session.refreshDocs();
                } catch (e) {
                  if (context.mounted) showError(context, e);
                }
              },
            ),
        ],
        const Divider(),
        ListTile(
          leading: const Icon(Icons.dns_outlined),
          title: const Text('Server'),
          subtitle: Text(session.serverUrl),
        ),
        ListTile(
          leading: Icon(Icons.logout, color: theme.colorScheme.error),
          title: Text('Esci', style: TextStyle(color: theme.colorScheme.error)),
          onTap: () async {
            if (await confirmDialog(context, 'Uscire?',
                'Dovrai inserire di nuovo email e password.',
                confirm: 'Esci')) {
              session.logout();
            }
          },
        ),
      ]),
    );
  }
}

/// Chiede il codice del corso e iscrive l'utente. Ritorna true se iscritto.
Future<bool> joinCourseDialog(BuildContext context) async {
  final api = context.read<Session>().api;
  final code = await askText(context,
      title: 'Iscriviti a un corso',
      label: 'Codice del corso',
      code: true,
      confirm: 'Iscriviti');
  if (code == null || code.isEmpty || !context.mounted) return false;
  try {
    await api.joinCourse(code);
    if (context.mounted) showInfo(context, 'Iscrizione completata');
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}
