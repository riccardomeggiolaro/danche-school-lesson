import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../models.dart';
import '../session.dart';
import '../widgets/ui.dart';

/// Gestione di una scuola per il gestore: membri e inviti per gli insegnanti.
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
    final note = await askText(context,
        title: 'Invita un insegnante',
        label: 'Per chi è? (promemoria, facoltativo)',
        confirm: 'Crea codice');
    if (note == null) return;
    await _run(() async {
      final inv = await _api.createInvite(_schoolId, note);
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
                            for (final r in [Role.teacher, Role.student])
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
