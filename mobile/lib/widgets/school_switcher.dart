import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../session.dart';
import 'ui.dart';

/// Titolo della barra in alto: il nome della scuola scelta. Con più scuole
/// diventa un pulsante per cambiarla. Il gestore vede [fallback].
class SchoolTitle extends StatelessWidget {
  final String fallback;
  const SchoolTitle({super.key, required this.fallback});

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final current = session.currentSchool;
    if (current == null) return Text(fallback);
    final schools = session.schools;
    if (schools.length < 2) return Text(current.schoolName);
    // Pallino se in un'altra scuola ci sono documenti da sistemare.
    final elsewhere = schools.any((m) =>
        m.schoolId != current.schoolId && session.docsToDoIn(m.schoolId) > 0);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => showSchoolPicker(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
              child: Text(current.schoolName, overflow: TextOverflow.ellipsis)),
          Badge(
            isLabelVisible: elsewhere,
            smallSize: 8,
            child: const Icon(Icons.arrow_drop_down),
          ),
        ]),
      ),
    );
  }
}

/// Elenco delle scuole dell'utente: toccandone una diventa quella mostrata.
Future<void> showSchoolPicker(BuildContext context) async {
  final session = context.read<Session>();
  final current = session.currentSchool?.schoolId;
  final picked = await showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        const ListTile(title: Text('Scegli la scuola')),
        for (final m in session.schools)
          ListTile(
            leading: Icon(m.schoolId == current
                ? Icons.radio_button_checked
                : Icons.radio_button_unchecked),
            title: Text(m.schoolName),
            subtitle: Text(_schoolLine(session, m)),
            trailing: session.docsToDoIn(m.schoolId) > 0
                ? Badge(label: Text('${session.docsToDoIn(m.schoolId)}'))
                : null,
            onTap: () => Navigator.pop(ctx, m.schoolId),
          ),
      ]),
    ),
  );
  if (picked != null && picked != current) await session.selectSchool(picked);
}

String _schoolLine(Session session, Membership m) {
  if (m.role != Role.student) return roleLabel(m.role);
  final todo = session.docsToDoIn(m.schoolId);
  return [
    'Studente',
    if (m.subscriptionExpired) 'abbonamento scaduto',
    if (todo > 0) '$todo document${todo == 1 ? 'o' : 'i'} da caricare',
  ].join(' · ');
}

/// Inviti di altre scuole per chi ha già un account: Accetta o Rifiuta.
class StudentInvitesBanner extends StatefulWidget {
  const StudentInvitesBanner({super.key});
  @override
  State<StudentInvitesBanner> createState() => _StudentInvitesBannerState();
}

class _StudentInvitesBannerState extends State<StudentInvitesBanner> {
  final _busy = <String>{};
  String _key(MyStudentInvite inv) => '${inv.role.name}-${inv.id}';

  Future<void> _answer(MyStudentInvite inv, bool accept) async {
    final session = context.read<Session>();
    if (!accept &&
        !await confirmDialog(context, 'Rifiutare l\'invito?',
            'Non entrerai in ${inv.schoolName}. Potrà invitarti di nuovo.',
            confirm: 'Rifiuta')) {
      return;
    }
    setState(() => _busy.add(_key(inv)));
    try {
      final student = inv.role == Role.student;
      if (accept) {
        await (student
            ? session.api.acceptStudentInvite(inv.id)
            : session.api.acceptTeacherInvite(inv.id));
        await session.refresh();
        await session.selectSchool(inv.schoolId);
        if (mounted) {
          showInfo(
              context,
              student
                  ? 'Ora sei iscritto a ${inv.schoolName}'
                  : 'Ora sei ${roleLabel(inv.role).toLowerCase()} '
                      'di ${inv.schoolName}');
        }
      } else {
        await (student
            ? session.api.declineStudentInvite(inv.id)
            : session.api.declineTeacherInvite(inv.id));
        await session.refreshInvites();
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(_key(inv)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final invites = context.watch<Session>().invites;
    final theme = Theme.of(context);
    return Column(children: [
      for (final inv in invites)
        Card(
          key: ValueKey('${inv.role.name}-${inv.id}'),
          margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          color: theme.colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 8, 8),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    leading: const Icon(Icons.mark_email_unread_outlined),
                    title: Text(inv.role == Role.student
                        ? '${inv.schoolName} ti ha invitato'
                        : '${inv.schoolName} ti ha invitato come '
                            '${roleLabel(inv.role).toLowerCase()}'),
                    subtitle: Text([
                      if (inv.courseNames.isNotEmpty)
                        'Corsi: ${inv.courseNames.join(', ')}',
                      if (inv.invitedBy.isNotEmpty) 'Da: ${inv.invitedBy}',
                    ].join('\n')),
                  ),
                  Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    TextButton(
                      onPressed: _busy.contains(_key(inv))
                          ? null
                          : () => _answer(inv, false),
                      child: const Text('Rifiuta'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _busy.contains(_key(inv))
                          ? null
                          : () => _answer(inv, true),
                      child: const Text('Accetta'),
                    ),
                  ]),
                ]),
          ),
        ),
    ]);
  }
}
