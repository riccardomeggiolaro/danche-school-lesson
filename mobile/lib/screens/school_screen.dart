import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../models.dart';
import '../session.dart';
import '../widgets/ui.dart';

/// Gestione della scuola per gli admin: membri e inviti per gli insegnanti.
class SchoolScreen extends StatefulWidget {
  final Membership membership;
  const SchoolScreen({super.key, required this.membership});
  @override
  State<SchoolScreen> createState() => _SchoolScreenState();
}

class _SchoolScreenState extends State<SchoolScreen> {
  List<Member>? _members;
  List<Invite>? _invites;

  Api get _api => context.read<Session>().api;
  int get _schoolId => widget.membership.schoolId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final members = await _api.members(_schoolId);
      final invites = await _api.invites(_schoolId);
      if (!mounted) return;
      setState(() {
        _members = members;
        _invites = invites;
      });
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _newInvite() async {
    final result = await showDialog<(Role, String)>(
      context: context,
      builder: (ctx) => _InviteDialog(),
    );
    if (result == null) return;
    await _run(() async {
      final inv = await _api.createInvite(_schoolId, result.$1, result.$2);
      if (mounted) _showCode(inv);
    });
  }

  void _showCode(Invite inv) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Invito ${roleLabel(inv.role).toLowerCase()}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          SelectableText(inv.code,
              style: const TextStyle(
                  fontSize: 26, letterSpacing: 3, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          Text(
              'Monouso, valido fino al ${DateFormat('d/M/y').format(inv.expiresAt)}.\n'
              'Va inserito in "Registrati → Ho un invito da insegnante", '
              'oppure dal menu se ha già un account.'),
        ]),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: inv.code));
              Navigator.pop(ctx);
            },
            child: const Text('Copia'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = context.watch<Session>().me!;
    final members = _members;
    final pending = (_invites ?? []).where((i) => i.usedAt == null).toList();
    return Scaffold(
      appBar: AppBar(title: Text(widget.membership.schoolName)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newInvite,
        icon: const Icon(Icons.person_add),
        label: const Text('Invita insegnante'),
      ),
      body: members == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                  padding: const EdgeInsets.only(bottom: 96),
                  children: [
                    if (pending.isNotEmpty) ...[
                      const ListTile(title: Text('Inviti in attesa')),
                      for (final i in pending)
                        ListTile(
                          leading: const Icon(Icons.mail_outline),
                          title: Text(i.code),
                          subtitle: Text([
                            roleLabel(i.role),
                            if (i.note.isNotEmpty) i.note,
                            'scade ${DateFormat('d/M').format(i.expiresAt)}',
                          ].join(' · ')),
                          onTap: () => _showCode(i),
                          trailing: IconButton(
                            tooltip: 'Revoca',
                            icon: const Icon(Icons.close),
                            onPressed: () =>
                                _run(() => _api.revokeInvite(i.id)),
                          ),
                        ),
                      const Divider(),
                    ],
                    const ListTile(title: Text('Membri')),
                    for (final m in members)
                      ListTile(
                        leading: Icon(m.role == Role.student
                            ? Icons.person
                            : Icons.badge),
                        title:
                            Text(m.name + (m.userId == me.id ? ' (tu)' : '')),
                        subtitle: Text('${roleLabel(m.role)} · ${m.email}'),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) async {
                            if (v == 'remove') {
                              if (await confirmDialog(
                                  context,
                                  'Rimuovere ${m.name}?',
                                  'Perderà l\'accesso a tutti i corsi della scuola.',
                                  confirm: 'Rimuovi')) {
                                await _run(() =>
                                    _api.removeMember(_schoolId, m.userId));
                              }
                            } else {
                              await _run(() => _api.setRole(
                                  _schoolId, m.userId, roleFrom(v)));
                            }
                          },
                          itemBuilder: (_) => [
                            for (final r in Role.values)
                              if (r != m.role)
                                PopupMenuItem(
                                    value: r.name,
                                    child: Text(
                                        'Rendi ${roleLabel(r).toLowerCase()}')),
                            const PopupMenuItem(
                                value: 'remove',
                                child: Text('Rimuovi dalla scuola')),
                          ],
                        ),
                      ),
                  ]),
            ),
    );
  }
}

class _InviteDialog extends StatefulWidget {
  @override
  State<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends State<_InviteDialog> {
  Role _role = Role.teacher;
  final _note = TextEditingController();

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Nuovo invito'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          SegmentedButton<Role>(
            segments: const [
              ButtonSegment(value: Role.teacher, label: Text('Insegnante')),
              ButtonSegment(value: Role.admin, label: Text('Admin')),
            ],
            selected: {_role},
            onSelectionChanged: (s) => setState(() => _role = s.first),
          ),
          TextField(
            controller: _note,
            decoration:
                const InputDecoration(labelText: 'Per chi è? (promemoria)'),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annulla')),
          FilledButton(
            onPressed: () => Navigator.pop(context, (_role, _note.text.trim())),
            child: const Text('Crea codice'),
          ),
        ],
      );
}
