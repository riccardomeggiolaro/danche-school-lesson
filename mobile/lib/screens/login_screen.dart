import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../session.dart';
import '../widgets/ui.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _code = TextEditingController();
  bool _register = false;
  bool _teacherInvite = false;
  bool _busy = false;

  /// Invito personale dell'insegnante trovato dal codice (per precompilare).
  InviteLookup? _invite;
  String _lookedUp = '';

  @override
  void initState() {
    super.initState();
    // Link dell'email: .../?invito=CODICE apre direttamente la registrazione.
    final code = Uri.base.queryParameters['invito'];
    if (code != null && code.isNotEmpty) {
      _register = true;
      _code.text = code.toUpperCase();
      WidgetsBinding.instance.addPostFrameCallback((_) => _lookup());
    }
  }

  Future<void> _lookup() async {
    final code = _code.text.trim().toUpperCase();
    if (_teacherInvite || code.length < 10 || code == _lookedUp) return;
    _lookedUp = code;
    try {
      final inv = await context.read<Session>().api.lookupInvite(code);
      if (!mounted) return;
      setState(() {
        _invite = inv;
        if (_name.text.trim().isEmpty) _name.text = inv.name;
        _email.text = inv.email;
        // Ha già un account: accede e accetta l'invito dall'app.
        if (inv.existingAccount) _register = false;
      });
    } catch (_) {
      // Non è un invito personale (es. codice della scuola): nessun precompilato.
      if (mounted) setState(() => _invite = null);
    }
  }

  Future<void> _editServer() async {
    final session = context.read<Session>();
    final url = await askText(context,
        title: 'Indirizzo del server',
        label: 'Es. 192.168.1.20:8000 oppure https://lezioni.miodominio.it',
        initial: session.serverUrl,
        confirm: 'Salva');
    if (url != null && url.isNotEmpty) await session.setServerUrl(url);
  }

  Future<void> _submit() async {
    if (context.read<Session>().serverUrl.isEmpty) {
      await _editServer();
      if (!mounted || context.read<Session>().serverUrl.isEmpty) return;
    }
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final session = context.read<Session>();
    try {
      if (_register) {
        final code = _code.text.trim();
        await session.register(
          email: _email.text.trim(),
          password: _password.text,
          name: _name.text.trim(),
          inviteCode: _teacherInvite ? code : null,
          schoolCode: _teacherInvite ? null : code,
        );
      } else {
        await session.login(_email.text.trim(), _password.text);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final server = context.watch<Session>().serverUrl;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(Icons.play_lesson,
                        size: 64, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(height: 8),
                    Text('Lezioni',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineMedium),
                    const SizedBox(height: 24),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('Accedi')),
                        ButtonSegment(value: true, label: Text('Registrati')),
                      ],
                      selected: {_register},
                      onSelectionChanged: (s) =>
                          setState(() => _register = s.first),
                    ),
                    const SizedBox(height: 16),
                    if (!_register &&
                        _invite != null &&
                        _invite!.existingAccount)
                      Card(
                        color: Theme.of(context).colorScheme.primaryContainer,
                        child: ListTile(
                          leading: const Icon(Icons.mark_email_read_outlined),
                          title: Text('Invito di ${_invite!.schoolName}'),
                          subtitle: const Text(
                              'Hai già un account: accedi e tocca "Accetta".'),
                        ),
                      ),
                    if (_register && _invite != null)
                      Card(
                        color: Theme.of(context).colorScheme.primaryContainer,
                        child: ListTile(
                          leading: const Icon(Icons.mark_email_read_outlined),
                          title: Text('Iscrizione a ${_invite!.schoolName}'),
                          subtitle:
                              Text('Corsi: ${_invite!.courseNames.join(', ')}\n'
                                  'Controlla i dati e scegli una password.'),
                        ),
                      ),
                    if (_register)
                      TextFormField(
                        controller: _name,
                        textCapitalization: TextCapitalization.words,
                        decoration:
                            const InputDecoration(labelText: 'Nome e cognome'),
                        validator: (v) => (v ?? '').trim().isEmpty
                            ? 'Inserisci il nome'
                            : null,
                      ),
                    TextFormField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.email],
                      decoration: const InputDecoration(labelText: 'Email'),
                      validator: (v) =>
                          (v ?? '').contains('@') ? null : 'Email non valida',
                    ),
                    TextFormField(
                      controller: _password,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: 'Password'),
                      validator: (v) => _register && (v ?? '').length < 8
                          ? 'Almeno 8 caratteri'
                          : null,
                    ),
                    if (_register) ...[
                      const SizedBox(height: 16),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Ho un invito da insegnante'),
                        value: _teacherInvite,
                        onChanged: (v) => setState(() => _teacherInvite = v),
                      ),
                      TextFormField(
                        controller: _code,
                        textCapitalization: TextCapitalization.characters,
                        onChanged: (_) => _lookup(),
                        decoration: InputDecoration(
                          labelText: _teacherInvite
                              ? 'Codice invito'
                              : 'Codice della scuola o dell\'invito (facoltativo)',
                        ),
                        validator: (v) =>
                            _teacherInvite && (v ?? '').trim().isEmpty
                                ? 'Inserisci il codice invito'
                                : null,
                      ),
                    ],
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(_register ? 'Crea account' : 'Entra'),
                    ),
                    const SizedBox(height: 16),
                    TextButton.icon(
                      onPressed: _busy ? null : _editServer,
                      icon: const Icon(Icons.dns_outlined, size: 18),
                      label: Text(
                        server.isEmpty
                            ? 'Imposta il server'
                            : 'Server: $server',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
