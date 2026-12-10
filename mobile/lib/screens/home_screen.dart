import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../session.dart';
import '../widgets/ui.dart';
import 'course_screen.dart';
import 'platform_screen.dart';
import 'school_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late Future<List<Course>> _courses;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _courses = context.read<Session>().api.myCourses();
  }

  Future<void> _reload() async {
    final session = context.read<Session>();
    setState(_load);
    await Future.wait([_courses, session.refresh()]);
  }

  Future<void> _joinCourse() async {
    final code = await askText(context,
        title: 'Iscriviti a un corso',
        label: 'Codice del corso',
        code: true,
        confirm: 'Iscriviti');
    if (code == null || code.isEmpty || !mounted) return;
    try {
      await context.read<Session>().api.joinCourse(code);
      if (!mounted) return;
      showInfo(context, 'Iscrizione completata');
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _acceptInvite() async {
    final code = await askText(context,
        title: 'Invito da insegnante',
        label: 'Codice invito',
        code: true,
        confirm: 'Usa invito');
    if (code == null || code.isEmpty || !mounted) return;
    try {
      await context.read<Session>().api.acceptInvite(code);
      if (!mounted) return;
      showInfo(context, 'Invito accettato');
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _openPlatform() async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => const PlatformScreen()));
    if (mounted) _reload();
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
    final me = session.me!;
    return Scaffold(
      appBar: AppBar(
        title: const Text('I miei corsi'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'join':
                  _joinCourse();
                case 'invite':
                  _acceptInvite();
                case 'platform':
                  _openPlatform();
                case 'logout':
                  session.logout();
                default:
                  final id = int.parse(v.substring(7));
                  final m = me.adminOf.firstWhere((m) => m.schoolId == id);
                  await Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => SchoolScreen(membership: m)));
                  _reload();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                  value: 'join', child: Text('Iscriviti a un corso')),
              const PopupMenuItem(
                  value: 'invite', child: Text('Ho un invito da insegnante')),
              for (final m in me.adminOf)
                PopupMenuItem(
                    value: 'school:${m.schoolId}',
                    child: Text('Gestisci ${m.schoolName}')),
              if (me.isSuperadmin)
                const PopupMenuItem(
                    value: 'platform', child: Text('Gestione scuole')),
              PopupMenuItem(value: 'logout', child: Text('Esci (${me.name})')),
            ],
          ),
        ],
      ),
      floatingActionButton: me.isSuperadmin && me.staffOf.isEmpty
          ? FloatingActionButton.extended(
              onPressed: _openPlatform,
              icon: const Icon(Icons.school),
              label: const Text('Gestione scuole'))
          : me.staffOf.isEmpty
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
                text: me.isSuperadmin && me.staffOf.isEmpty
                    ? 'Sei il gestore della piattaforma.\nCrea una scuola da "Gestione scuole" e invita il suo admin.'
                    : me.staffOf.isEmpty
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
