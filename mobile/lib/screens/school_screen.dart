import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../models.dart';
import '../session.dart';
import '../widgets/ui.dart';
import 'new_student_screen.dart' show shareOnWhatsApp;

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

  /// Come per gli studenti: nome ed email, all'insegnante arriva l'email.
  Future<void> _newInvite() async {
    final data = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _TeacherInviteDialog(schoolId: _schoolId),
    );
    if (data == null) return;
    await _run(() async {
      final r = await _api.createInvite(_schoolId, data.$1, data.$2);
      if (mounted) await _showResult(r);
    });
  }

  /// Esito dell'invito: email partita o codice/link da condividere.
  Future<void> _showResult(InviteResult r) {
    final inv = r.invite;
    final school = widget.membership.schoolName;
    return showDialog(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final emailLine = r.emailSent
            ? 'Email inviata a ${inv.email}.'
            : 'Email non inviata: ${r.emailError ?? 'errore sconosciuto'}.';
        return AlertDialog(
          icon: Icon(r.emailSent ? Icons.mark_email_read : Icons.info_outline),
          title: Text(r.emailSent ? 'Invito inviato' : 'Invito creato'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('$emailLine\n\n'
                '${inv.existingAccount ? 'Ha già un account: dovrà solo accettare l\'invito nell\'app.\n\n' : ''}'
                '${r.emailSent ? 'Se non la trova, controlla lo spam oppure condividi il codice.' : 'Condividi tu il codice o il link:'}'),
            const SizedBox(height: 12),
            SelectableText(inv.code,
                style: theme.textTheme.headlineSmall
                    ?.copyWith(letterSpacing: 3, fontWeight: FontWeight.bold)),
            Text('Valido fino al ${DateFormat('d/M/y').format(inv.expiresAt)}',
                style: theme.textTheme.bodySmall),
          ]),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: inv.shareText(school)));
                showInfo(ctx, 'Messaggio copiato');
              },
              child: const Text('Copia'),
            ),
            TextButton(
              onPressed: () => shareOnWhatsApp(inv.shareText(school)),
              child: const Text('WhatsApp'),
            ),
            FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Fatto')),
          ],
        );
      },
    );
  }

  Future<void> _inviteActions(Invite inv) async {
    final school = widget.membership.schoolName;
    final hasEmail = inv.email.isNotEmpty;
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(
            title: Text(inv.name.isNotEmpty ? inv.name : inv.code),
            subtitle: Text([
              if (hasEmail) inv.email,
              'Codice ${inv.code}',
            ].join('\n')),
            isThreeLine: hasEmail,
          ),
          if (hasEmail) ...[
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
          ] else
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Copia il codice'),
              onTap: () => Navigator.pop(ctx, 'code'),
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
    switch (action) {
      case 'whatsapp':
        await shareOnWhatsApp(inv.shareText(school));
      case 'copy':
        await Clipboard.setData(ClipboardData(text: inv.shareText(school)));
        if (mounted) showInfo(context, 'Messaggio copiato');
      case 'code':
        await Clipboard.setData(ClipboardData(text: inv.code));
        if (mounted) showInfo(context, 'Codice copiato');
      case 'resend':
        await _run(() async {
          final r = await _api.resendInvite(inv.id);
          if (mounted) await _showResult(r);
        });
      case 'cancel':
        if (await confirmDialog(context, 'Annullare l\'invito?',
            'Il codice${inv.name.isNotEmpty ? ' di ${inv.name}' : ''} smetterà di funzionare.',
            confirm: 'Annulla invito')) {
          await _run(() => _api.revokeInvite(inv.id));
        }
    }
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
                      const ListTile(title: Text('Insegnanti invitati')),
                      for (final i in pending)
                        ListTile(
                          leading: const Icon(Icons.mail_outline),
                          title: Text(i.name.isNotEmpty ? i.name : i.code),
                          subtitle: Text([
                            if (i.email.isNotEmpty) i.email,
                            roleLabel(i.role),
                            if (i.note.isNotEmpty) i.note,
                            i.expired
                                ? 'scaduto: rimandalo'
                                : 'scade ${DateFormat('d/M').format(i.expiresAt)}',
                          ].join(' · ')),
                          onTap: () => _inviteActions(i),
                          trailing: const Icon(Icons.more_vert),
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

/// Nome ed email dell'insegnante da invitare. Se l'email ha già un account
/// il nome è il suo e non si cambia.
class _TeacherInviteDialog extends StatefulWidget {
  final int schoolId;
  const _TeacherInviteDialog({required this.schoolId});
  @override
  State<_TeacherInviteDialog> createState() => _TeacherInviteDialogState();
}

class _TeacherInviteDialogState extends State<_TeacherInviteDialog> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  AccountLookup? _account;
  Timer? _debounce;
  String _checked = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _name.dispose();
    _email.dispose();
    super.dispose();
  }

  bool get _validEmail {
    final e = _email.text.trim();
    return e.contains('@') && e.contains('.');
  }

  void _emailChanged(String _) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), _checkEmail);
  }

  Future<void> _checkEmail() async {
    final email = _email.text.trim().toLowerCase();
    if (email == _checked) return;
    _checked = email;
    final wasAccount = _account?.exists == true;
    if (!_validEmail) {
      setState(() {
        _account = null;
        if (wasAccount) _name.clear();
      });
      return;
    }
    try {
      final found = await context
          .read<Session>()
          .api
          .accountLookup(widget.schoolId, email);
      if (!mounted || _email.text.trim().toLowerCase() != email) return;
      setState(() {
        _account = found;
        if (found.exists) {
          _name.text = found.name;
        } else if (wasAccount) {
          _name.clear();
        }
      });
    } catch (_) {
      // Se il controllo non riesce si scrive il nome a mano.
    }
  }

  /// (testo, è un errore)
  (String, bool) get _hint {
    final a = _account;
    if (a == null || !a.exists) {
      return (
        'Gli arriverà un\'email con il link per creare l\'account',
        false
      );
    }
    return switch (a.roleHere) {
      null => (
          'Ha già un account: dovrà solo accettare l\'invito nell\'app',
          false
        ),
      Role.student => (
          'È studente della scuola: accettando diventa insegnante',
          false
        ),
      _ => ('È già insegnante di questa scuola', true),
    };
  }

  bool get _canSend => _validEmail && _name.text.trim().isNotEmpty && !_hint.$2;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (hint, error) = _hint;
    final known = _account?.exists == true;
    return AlertDialog(
      title: const Text('Invita un insegnante'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
          controller: _email,
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Email'),
          onChanged: _emailChanged,
        ),
        TextField(
          controller: _name,
          enabled: !known,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Nome e cognome'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        Text(hint,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: error ? theme.colorScheme.error : null)),
      ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annulla')),
        FilledButton(
          onPressed: _canSend
              ? () => Navigator.pop(
                  context, (_name.text.trim(), _email.text.trim()))
              : null,
          child: const Text('Invia l\'invito'),
        ),
      ],
    );
  }
}
