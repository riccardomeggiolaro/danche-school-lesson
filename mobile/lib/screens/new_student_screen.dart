import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models.dart';
import '../session.dart';
import '../widgets/doc_status.dart';
import '../widgets/ui.dart';

/// L'insegnante registra uno studente: nome, email, corsi, da quando vede le
/// lezioni e abbonamento. Allo studente arriva l'email con il codice.
class NewStudentScreen extends StatefulWidget {
  final List<School> schools;
  const NewStudentScreen({super.key, required this.schools});
  @override
  State<NewStudentScreen> createState() => _NewStudentScreenState();
}

class _NewStudentScreenState extends State<NewStudentScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  late School _school = widget.schools.first;
  List<Course>? _courses;
  final Set<int> _selected = {};
  DateTime _visibleFrom = today();
  DateTime? _activeUntil;
  bool _busy = false;

  /// L'email scritta ha già un account: il nome è il suo e non si cambia.
  AccountLookup? _account;
  Timer? _debounce;
  String _checked = '';

  void _emailChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), _checkEmail);
  }

  Future<void> _checkEmail() async {
    final email = _email.text.trim().toLowerCase();
    final key = '${_school.id}|$email';
    if (key == _checked) return;
    _checked = key;
    final wasAccount = _account?.exists == true;
    if (!email.contains('@') || !email.contains('.')) {
      setState(() {
        _account = null;
        if (wasAccount) _name.clear();
      });
      return;
    }
    try {
      final found =
          await context.read<Session>().api.accountLookup(_school.id, email);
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

  String? get _accountHint {
    final a = _account;
    if (a == null || !a.exists) {
      return 'Gli arriverà il codice per completare l\'iscrizione';
    }
    return switch (a.roleHere) {
      null => 'Ha già un account: dovrà solo accettare l\'invito nell\'app',
      Role.student => 'È già studente della scuola: verrà aggiunto ai corsi',
      _ => null,
    };
  }

  @override
  void initState() {
    super.initState();
    _loadCourses();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _name.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _loadCourses() async {
    setState(() {
      _courses = null;
      _selected.clear();
    });
    try {
      final courses =
          await context.read<Session>().api.schoolCourses(_school.id);
      if (!mounted) return;
      setState(() {
        _courses = courses;
        if (courses.length == 1) _selected.add(courses.first.id);
      });
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _pickVisibleFrom() async {
    final d = await showDatePicker(
      context: context,
      helpText: 'Vede le lezioni dal',
      initialDate: _visibleFrom,
      firstDate: DateTime(2000),
      lastDate: DateTime(today().year + 5),
    );
    if (d != null) setState(() => _visibleFrom = d);
  }

  Future<void> _pickSubscription() async {
    DateTime plus(int m) =>
        DateTime(today().year, today().month + m, today().day);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Abbonamento')),
          for (final (m, label) in [
            (1, '1 mese'),
            (3, '3 mesi'),
            (12, '1 anno')
          ])
            ListTile(
              leading: const Icon(Icons.add_circle_outline),
              title: Text(label),
              subtitle: Text('Fino al ${formatDate(plus(m))}'),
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
    if (choice == 'none') return setState(() => _activeUntil = null);
    if (choice.startsWith('m')) {
      return setState(
          () => _activeUntil = plus(int.parse(choice.substring(1))));
    }
    final d = await showDatePicker(
      context: context,
      helpText: 'Abbonamento fino al',
      initialDate: _activeUntil ?? plus(3),
      firstDate: DateTime(2000),
      lastDate: DateTime(today().year + 10),
    );
    if (d != null) setState(() => _activeUntil = d);
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    if (_selected.isEmpty) {
      return showError(context, 'Scegli almeno un corso');
    }
    setState(() => _busy = true);
    final session = context.read<Session>();
    try {
      final result = await session.api.newStudent(
        _school.id,
        name: _name.text.trim(),
        email: _email.text.trim(),
        courseIds: _selected.toList(),
        visibleFrom: _visibleFrom,
        activeUntil: _activeUntil,
      );
      session.coursesChanged();
      if (!mounted) return;
      await showNewStudentResult(context, result, _school.name,
          name: _name.text.trim(), email: _email.text.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final courses = _courses;
    final theme = Theme.of(context);
    Widget header(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(0, 20, 0, 4),
          child: Text(t,
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: theme.colorScheme.primary)),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Nuovo studente')),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (widget.schools.length > 1)
            DropdownButtonFormField<int>(
              value: _school.id,
              decoration: const InputDecoration(labelText: 'Scuola'),
              items: [
                for (final s in widget.schools)
                  DropdownMenuItem(value: s.id, child: Text(s.name)),
              ],
              onChanged: _busy
                  ? null
                  : (id) {
                      _school = widget.schools.firstWhere((s) => s.id == id);
                      _loadCourses();
                      _checkEmail();
                    },
            ),
          TextFormField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            onChanged: _emailChanged,
            decoration: InputDecoration(
                labelText: 'Email',
                helperText: _accountHint,
                errorText: _account?.exists == true &&
                        _account!.roleHere != null &&
                        _account!.roleHere != Role.student
                    ? 'È un insegnante di questa scuola'
                    : null),
            validator: (v) {
              final t = (v ?? '').trim();
              return t.contains('@') && t.contains('.')
                  ? null
                  : 'Email non valida';
            },
          ),
          TextFormField(
            controller: _name,
            readOnly: _account?.exists == true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              labelText: 'Nome e cognome',
              helperText:
                  _account?.exists == true ? 'Nome del suo account' : null,
              suffixIcon: _account?.exists == true
                  ? const Icon(Icons.verified_user_outlined)
                  : null,
            ),
            validator: (v) =>
                (v ?? '').trim().isEmpty ? 'Inserisci il nome' : null,
          ),
          header('Corsi'),
          if (courses == null)
            const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()))
          else if (courses.isEmpty)
            const Text('La scuola non ha ancora corsi: creane uno prima.')
          else
            for (final c in courses)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _selected.contains(c.id),
                title: Text(c.name),
                onChanged: _busy
                    ? null
                    : (v) => setState(() => v == true
                        ? _selected.add(c.id)
                        : _selected.remove(c.id)),
              ),
          header('Accesso'),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.visibility_outlined),
            title: Text('Vede le lezioni dal ${formatDate(_visibleFrom)}'),
            subtitle: const Text('Le lezioni precedenti non le vede'),
            trailing: const Icon(Icons.edit_calendar),
            onTap: _busy ? null : _pickVisibleFrom,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.card_membership),
            title: Text(_activeUntil == null
                ? 'Abbonamento senza scadenza'
                : 'Abbonamento fino al ${formatDate(_activeUntil!)}'),
            subtitle: const Text(
                'Dopo questa data le nuove lezioni restano bloccate'),
            trailing: const Icon(Icons.edit),
            onTap: _busy ? null : _pickSubscription,
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.send),
            label: const Text('Registra e invia l\'invito'),
            onPressed: _busy ? null : _submit,
          ),
        ]),
      ),
    );
  }
}

/// Condivide l'invito su WhatsApp (o con l'app predefinita per i link).
Future<void> shareOnWhatsApp(String text) => launchUrl(
      Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}'),
      mode:
          kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
    );

/// Esito della registrazione o del reinvio: email partita o codice da condividere.
Future<void> showNewStudentResult(
  BuildContext context,
  NewStudentResult result,
  String schoolName, {
  required String name,
  required String email,
}) {
  final inv = result.invite;
  return showDialog(
    context: context,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final emailLine = result.emailSent
          ? 'Email inviata a $email.'
          : 'Email non inviata: ${result.emailError ?? 'errore sconosciuto'}.';
      return AlertDialog(
        icon:
            Icon(result.emailSent ? Icons.mark_email_read : Icons.info_outline),
        title: Text(result.status == 'enrolled'
            ? '$name è stato iscritto'
            : result.emailSent
                ? 'Invito inviato'
                : 'Invito creato'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(result.status == 'enrolled'
              ? 'Aveva già un account: ora vede i corsi scelti. $emailLine'
              : '$emailLine\n\n'
                  '${result.emailSent ? 'Se non la trova, controlla lo spam oppure condividi il codice.' : 'Condividi tu il codice o il link:'}'),
          if (inv != null) ...[
            const SizedBox(height: 12),
            SelectableText(inv.code,
                style: theme.textTheme.headlineSmall
                    ?.copyWith(letterSpacing: 3, fontWeight: FontWeight.bold)),
            Text('Valido fino al ${formatDate(inv.expiresAt)}',
                style: theme.textTheme.bodySmall),
          ],
        ]),
        actions: [
          if (inv != null) ...[
            TextButton(
              onPressed: () {
                Clipboard.setData(
                    ClipboardData(text: inv.shareText(schoolName)));
                showInfo(ctx, 'Messaggio copiato');
              },
              child: const Text('Copia'),
            ),
            TextButton(
              onPressed: () => shareOnWhatsApp(inv.shareText(schoolName)),
              child: const Text('WhatsApp'),
            ),
          ],
          FilledButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Fatto')),
        ],
      );
    },
  );
}
