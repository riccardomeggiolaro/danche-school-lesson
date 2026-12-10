import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../session.dart';
import '../widgets/ui.dart';
import 'course_screen.dart';
import 'platform_screen.dart';
import 'school_screen.dart';

/// Schermata principale con il menu in basso. Le voci dipendono dal ruolo:
/// Corsi per tutti, Scuola per gli admin (Scuole per il gestore), Profilo.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final me = context.watch<Session>().me!;
    final showSchool = me.isSuperadmin || me.adminOf.isNotEmpty;
    final tabs = <(NavigationDestination, Widget)>[
      (
        const NavigationDestination(
            icon: Icon(Icons.video_library_outlined),
            selectedIcon: Icon(Icons.video_library),
            label: 'Corsi'),
        const CoursesTab(),
      ),
      if (showSchool)
        (
          NavigationDestination(
              icon: const Icon(Icons.school_outlined),
              selectedIcon: const Icon(Icons.school),
              label: me.isSuperadmin ? 'Scuole' : 'Scuola'),
          me.isSuperadmin ? const PlatformScreen() : const SchoolTab(),
        ),
      (
        const NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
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
  late Future<List<Course>> _courses;
  late int _version;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final session = context.read<Session>();
    _version = session.coursesVersion;
    _courses = session.api.myCourses();
  }

  Future<void> _reload() async {
    final session = context.read<Session>();
    setState(_load);
    await Future.wait([_courses, session.refresh()]);
  }

  Future<void> _joinCourse() async {
    if (await joinCourseDialog(context) && mounted) await _reload();
  }

  Future<void> _newCourse(Membership school) async {
    final created = await Navigator.push<bool>(context,
        MaterialPageRoute(builder: (_) => CourseFormScreen(school: school)));
    if (created == true) await _reload();
  }

  Future<void> _chooseSchoolForCourse(List<Membership> staffOf) async {
    if (staffOf.length == 1) return _newCourse(staffOf.first);
    final school = await showModalBottomSheet<Membership>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('In quale scuola?')),
          for (final m in staffOf)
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

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    if (session.coursesVersion != _version) _load();
    final me = session.me!;
    final student = me.staffOf.isEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('I miei corsi')),
      floatingActionButton: me.isSuperadmin && student
          ? null
          : student
              ? FloatingActionButton.extended(
                  onPressed: _joinCourse,
                  icon: const Icon(Icons.add),
                  label: const Text('Iscriviti'))
              : FloatingActionButton.extended(
                  onPressed: () => _chooseSchoolForCourse(me.staffOf),
                  icon: const Icon(Icons.add),
                  label: const Text('Nuovo corso')),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: FutureBuilder<List<Course>>(
          future: _courses,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return EmptyState(
                  icon: Icons.cloud_off, text: snap.error.toString());
            }
            final courses = snap.data!;
            if (courses.isEmpty) {
              return EmptyState(
                icon: Icons.video_library_outlined,
                text: me.isSuperadmin && student
                    ? 'Sei il gestore della piattaforma.\nCrea una scuola dalla sezione "Scuole" e invita il suo admin.'
                    : student
                        ? 'Non sei ancora iscritto a nessun corso.\nChiedi il codice al tuo insegnante e tocca "Iscriviti".'
                        : 'Nessun corso ancora. Creane uno con "Nuovo corso".',
              );
            }
            final bySchool = <String, List<Course>>{};
            for (final c in courses) {
              bySchool.putIfAbsent(c.schoolName, () => []).add(c);
            }
            return ListView(
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                for (final entry in bySchool.entries) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Text(entry.key,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            color: Theme.of(context).colorScheme.primary)),
                  ),
                  for (final c in entry.value)
                    ListTile(
                      leading:
                          const CircleAvatar(child: Icon(Icons.video_library)),
                      title: Text(c.name),
                      subtitle: Text(
                          '${c.lessonCount} lezion${c.lessonCount == 1 ? 'e' : 'i'}'
                          '${isStaff(c.myRole) ? ' · ${roleLabel(c.myRole)}' : ''}'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => CourseScreen(courseId: c.id)));
                        _reload();
                      },
                    ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Sezione "Scuola" per gli admin: la gestione della scuola, o l'elenco se
/// sono admin di più scuole.
class SchoolTab extends StatelessWidget {
  const SchoolTab({super.key});

  @override
  Widget build(BuildContext context) {
    final schools = context.watch<Session>().me!.adminOf;
    if (schools.length == 1) {
      return SchoolScreen(
          key: ValueKey(schools.first.schoolId), membership: schools.first);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Le mie scuole')),
      body: ListView(children: [
        for (final m in schools)
          ListTile(
            leading: const Icon(Icons.school),
            title: Text(m.schoolName),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => SchoolScreen(membership: m))),
          ),
      ]),
    );
  }
}

/// Profilo: dati dell'account, ruoli, server ed esci.
class ProfileTab extends StatelessWidget {
  const ProfileTab({super.key});

  Future<void> _acceptInvite(BuildContext context) async {
    final session = context.read<Session>();
    final code = await askText(context,
        title: 'Invito da insegnante',
        label: 'Codice invito',
        code: true,
        confirm: 'Usa invito');
    if (code == null || code.isEmpty || !context.mounted) return;
    try {
      await session.api.acceptInvite(code);
      await session.refresh();
      session.coursesChanged();
      if (context.mounted) showInfo(context, 'Invito accettato');
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final me = session.me!;
    // Solo gli insegnanti possono entrare in altre scuole o corsi:
    // admin e gestore vedono già tutto, gli studenti usano "Iscriviti".
    final canJoin =
        !me.isSuperadmin && me.adminOf.isEmpty && me.staffOf.isNotEmpty;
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
        for (final m in me.memberships)
          ListTile(
            leading: const Icon(Icons.school_outlined),
            title: Text(m.schoolName),
            subtitle: Text(roleLabel(m.role)),
          ),
        const Divider(),
        if (canJoin) ...[
          ListTile(
            leading: const Icon(Icons.vpn_key_outlined),
            title: const Text('Ho un invito da insegnante'),
            subtitle: const Text('Per entrare in un\'altra scuola'),
            onTap: () => _acceptInvite(context),
          ),
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('Iscriviti a un corso'),
            subtitle: const Text('Come studente, con il codice del corso'),
            onTap: () async {
              if (await joinCourseDialog(context)) {
                await session.refresh();
                session.coursesChanged();
              }
            },
          ),
        ],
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
