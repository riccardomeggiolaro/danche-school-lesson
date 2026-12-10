import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../session.dart';
import '../widgets/doc_status.dart';
import '../widgets/school_switcher.dart';
import '../widgets/ui.dart';
import 'course_screen.dart';
import 'document_screen.dart';
import 'platform_screen.dart';
import 'students_screen.dart';

/// Schermata principale con il menu in basso. Le voci dipendono dal ruolo
/// nella scuola scelta: Corsi per tutti, Studenti per insegnanti e gestore,
/// Scuole solo per il gestore della piattaforma, Profilo.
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
      if (me.isSuperadmin ||
          (session.currentRole != null && isStaff(session.currentRole!)))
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

  Future<void> _joinSchool() async {
    if (await joinSchoolDialog(context) && mounted) await _reload();
  }

  Future<void> _newCourse(Membership school) async {
    final created = await Navigator.push<bool>(context,
        MaterialPageRoute(builder: (_) => CourseFormScreen(school: school)));
    if (created == true) await _reload();
  }

  /// Le scuole in cui l'utente può creare corsi: tutte per il gestore,
  /// altrimenti quella scelta.
  Future<List<Membership>> _creatableSchools() async {
    final session = context.read<Session>();
    if (!session.me!.isSuperadmin) {
      final current = session.currentSchool;
      return [if (current != null && isStaff(current.role)) current];
    }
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
    final current = session.currentSchool;
    final student = !owner && (current == null || current.role == Role.student);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
          title:
              SchoolTitle(fallback: owner ? 'Tutti i corsi' : 'I miei corsi')),
      floatingActionButton: student
          ? FloatingActionButton.extended(
              onPressed: _joinSchool,
              icon: const Icon(Icons.add),
              label: const Text('Entra in una scuola'))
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
            final (all, schools) = snap.data!;
            // Fuori dal gestore si vede solo la scuola scelta.
            final courses = owner
                ? all
                : [
                    for (final c in all)
                      if (c.schoolId == current?.schoolId) c
                  ];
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
              return ListView(children: [
                const StudentInvitesBanner(),
                SizedBox(
                  height: 420,
                  child: EmptyState(
                    icon: owner ? Icons.school : Icons.video_library_outlined,
                    text: owner
                        ? 'Nessuna scuola ancora.\nCreane una dalla sezione "Scuole".'
                        : student
                            ? (current == null
                                ? 'Non fai ancora parte di nessuna scuola.\nChiedi il codice della scuola e tocca "Entra in una scuola".'
                                : 'Non hai ancora corsi in ${current.schoolName}.\nTe li assegnerà il tuo insegnante.')
                            : 'Nessun corso ancora. Creane uno con "Nuovo corso".',
                  ),
                ),
              ]);
            }
            final expired = [
              if (current != null &&
                  current.role == Role.student &&
                  current.subscriptionExpired)
                current
            ];
            final sorted = groups.values.toList()
              ..sort(
                  (a, b) => a.$1.toLowerCase().compareTo(b.$1.toLowerCase()));
            return ListView(
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                const StudentInvitesBanner(),
                for (final m in expired)
                  Card(
                    margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                    color: theme.colorScheme.errorContainer,
                    child: ListTile(
                      leading: const Icon(Icons.lock_clock),
                      title: Text(
                          'Abbonamento scaduto il ${formatDate(m.activeUntil!)}'),
                      subtitle: const Text(
                          'Le lezioni successive sono bloccate: rivolgiti alla scuola per rinnovarlo.'),
                    ),
                  ),
                for (final (name, list) in sorted) ...[
                  // Il nome della scuola è già nel titolo, tranne per il gestore.
                  if (owner)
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
/// Gli inviti si usano in registrazione, il codice della scuola con
/// "Entra in una scuola" nei Corsi.
class ProfileTab extends StatelessWidget {
  const ProfileTab({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final me = session.me!;
    final current = session.currentSchool;
    final docs = current?.role == Role.student ? session.currentDocs : null;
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
        const StudentInvitesBanner(),
        // Solo la scuola scelta: ruolo, abbonamento e documenti.
        if (current != null) ...[
          const Divider(),
          ListTile(
            leading: const Icon(Icons.school_outlined),
            title: Text(current.schoolName),
            subtitle: Text(roleLabel(current.role)),
            trailing: session.schools.length > 1
                ? TextButton(
                    onPressed: () => showSchoolPicker(context),
                    child: const Text('Cambia scuola'))
                : null,
          ),
        ],
        if (docs != null) ...[
          Builder(builder: (context) {
            final (text, color) = subscriptionText(docs.activeUntil, context);
            return ListTile(
              leading: Icon(Icons.card_membership, color: color),
              title: Text(text, style: TextStyle(color: color)),
            );
          }),
          if (docs.slots.isEmpty)
            const ListTile(
              leading: Icon(Icons.description_outlined),
              title: Text('Nessun documento richiesto'),
            ),
          for (final slot in docs.slots)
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
                            slot: slot, schoolName: docs.schoolName)));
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

/// Chiede il codice della scuola e ci fa entrare l'utente (senza corsi:
/// li assegna l'insegnante). Ritorna true se è entrato.
Future<bool> joinSchoolDialog(BuildContext context) async {
  final session = context.read<Session>();
  final code = await askText(context,
      title: 'Entra in una scuola',
      label: 'Codice della scuola',
      code: true,
      confirm: 'Entra');
  if (code == null || code.isEmpty || !context.mounted) return false;
  try {
    final (id, name) = await session.api.joinSchool(code);
    await session.refresh();
    await session.selectSchool(id);
    if (context.mounted) {
      showInfo(
          context, 'Sei entrato in $name: i corsi te li assegna l\'insegnante');
    }
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}
