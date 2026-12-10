import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../screens/new_student_screen.dart' show shareOnWhatsApp;
import '../session.dart';
import 'ui.dart';

/// Codice della scuola per gli studenti: copia, WhatsApp, rigenera.
/// Con più scuole (gestore) chiede prima quale.
Future<void> showSchoolCode(BuildContext context, List<School> schools) async {
  if (schools.isEmpty) return;
  var school = schools.first;
  if (schools.length > 1) {
    final picked = await showModalBottomSheet<School>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Codice di quale scuola?')),
          for (final s in schools)
            ListTile(
              leading: const Icon(Icons.school),
              title: Text(s.name),
              onTap: () => Navigator.pop(ctx, s),
            ),
        ]),
      ),
    );
    if (picked == null) return;
    school = picked;
  }
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _SchoolCodeSheet(school: school),
  );
}

class _SchoolCodeSheet extends StatefulWidget {
  final School school;
  const _SchoolCodeSheet({required this.school});
  @override
  State<_SchoolCodeSheet> createState() => _SchoolCodeSheetState();
}

class _SchoolCodeSheetState extends State<_SchoolCodeSheet> {
  String? _code;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _run(() => context.read<Session>().api.schoolCode(widget.school.id));
  }

  Future<void> _run(Future<String> Function() action) async {
    setState(() => _busy = true);
    try {
      final code = await action();
      if (mounted) setState(() => _code = code);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _regenerate() async {
    if (!await confirmDialog(context, 'Nuovo codice?',
        'Il codice attuale smetterà di funzionare. Chi è già nella scuola resta.',
        confirm: 'Rigenera')) {
      return;
    }
    if (!mounted) return;
    await _run(() =>
        context.read<Session>().api.regenerateSchoolCode(widget.school.id));
  }

  String get _shareText =>
      'Per entrare in ${widget.school.name} scarica l\'app Lezioni, tocca '
      '"Registrati" e inserisci il codice della scuola: $_code';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final code = _code;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Codice della scuola', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(widget.school.name, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 20),
          if (code == null)
            _error != null
                ? Text(_error.toString())
                : const CircularProgressIndicator()
          else
            SelectableText(code,
                style: theme.textTheme.headlineMedium
                    ?.copyWith(letterSpacing: 4, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          const Text(
            'Gli studenti lo inseriscono in registrazione (o con "Entra in una '
            'scuola"). Entrano senza corsi: glieli assegni tu dalla sezione '
            'Studenti.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.copy),
                  label: const Text('Copia'),
                  onPressed: code == null || _busy
                      ? null
                      : () {
                          Clipboard.setData(ClipboardData(text: code));
                          showInfo(context, 'Codice copiato');
                        },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.chat),
                  label: const Text('WhatsApp'),
                  onPressed: code == null || _busy
                      ? null
                      : () => shareOnWhatsApp(_shareText),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.refresh),
                  label: const Text('Rigenera'),
                  onPressed: code == null || _busy ? null : _regenerate,
                ),
              ]),
        ]),
      ),
    );
  }
}
