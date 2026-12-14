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
  List<DocumentType> _docTypes = [];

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
      final docTypes = await _api.documentTypes(_schoolId);
      if (!mounted) return;
      setState(() {
        _members = members;
        _invites = invites;
        _docTypes = docTypes;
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

  /// Crea ([type] null) o modifica un documento richiesto agli studenti.
  Future<void> _editDocType([DocumentType? type]) async {
    final result = await showDialog<(String, bool, bool)>(
      context: context,
      builder: (_) => _DocTypeDialog(type: type),
    );
    if (result == null) return;
    final (name, required, hasExpiry) = result;
    await _run(() => type == null
        ? _api.createDocumentType(_schoolId, name, required, hasExpiry)
        : _api.updateDocumentType(type.id, name, required, hasExpiry));
  }

  Future<void> _deleteDocType(DocumentType type) async {
    if (await confirmDialog(context, 'Eliminare "${type.name}"?',
        'Non verrà più chiesto agli studenti e i file già caricati verranno eliminati.')) {
      await _run(() => _api.deleteDocumentType(type.id));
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
              'Chi è nuovo lo inserisce in "Registrati" nel campo del codice; '
              'chi ha già un account in Profilo → "Ho un codice".'),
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
                    ListTile(
                      title: const Text('Documenti richiesti agli studenti'),
                      trailing: TextButton.icon(
                        icon: const Icon(Icons.add),
                        label: const Text('Aggiungi'),
                        onPressed: () => _editDocType(),
                      ),
                    ),
                    if (_docTypes.isEmpty)
                      const ListTile(
                        leading: Icon(Icons.description_outlined),
                        title: Text('Nessun documento richiesto'),
                      ),
                    for (final t in _docTypes)
                      ListTile(
                        leading: const Icon(Icons.description_outlined),
                        title: Text(t.name),
                        subtitle: Text([
                          t.required ? 'Obbligatorio' : 'Facoltativo',
                          t.hasExpiry ? 'con scadenza' : 'senza scadenza',
                        ].join(' · ')),
                        onTap: () => _editDocType(t),
                        trailing: IconButton(
                          tooltip: 'Elimina',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _deleteDocType(t),
                        ),
                      ),
                    const Divider(),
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

class _DocTypeDialog extends StatefulWidget {
  final DocumentType? type;
  const _DocTypeDialog({this.type});
  @override
  State<_DocTypeDialog> createState() => _DocTypeDialogState();
}

class _DocTypeDialogState extends State<_DocTypeDialog> {
  late final _name = TextEditingController(text: widget.type?.name ?? '');
  late bool _required = widget.type?.required ?? true;
  late bool _hasExpiry = widget.type?.hasExpiry ?? true;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(
            widget.type == null ? 'Nuovo documento' : 'Modifica documento'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
                labelText: 'Nome', hintText: 'Es. Certificato medico'),
            onChanged: (_) => setState(() {}),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Obbligatorio'),
            subtitle:
                const Text('Se manca, lo studente vede il punto esclamativo'),
            value: _required,
            onChanged: (v) => setState(() => _required = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Ha una scadenza'),
            subtitle: const Text('Chi convalida inserisce la data di scadenza'),
            value: _hasExpiry,
            onChanged: (v) => setState(() => _hasExpiry = v),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annulla')),
          FilledButton(
            onPressed: _name.text.trim().isEmpty
                ? null
                : () => Navigator.pop(
                    context, (_name.text.trim(), _required, _hasExpiry)),
            child: const Text('Salva'),
          ),
        ],
      );
}
