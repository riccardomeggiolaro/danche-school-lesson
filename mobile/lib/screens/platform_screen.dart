import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../session.dart';
import '../widgets/ui.dart';
import 'school_screen.dart';

/// Per il gestore della piattaforma: crea, rinomina ed elimina le scuole.
class PlatformScreen extends StatefulWidget {
  const PlatformScreen({super.key});
  @override
  State<PlatformScreen> createState() => _PlatformScreenState();
}

class _PlatformScreenState extends State<PlatformScreen> {
  late Future<List<School>> _schools;

  @override
  void initState() {
    super.initState();
    _schools = context.read<Session>().api.schools();
  }

  Future<void> _reload() async {
    setState(() => _schools = context.read<Session>().api.schools());
    await _schools;
  }

  Future<void> _create() async {
    final name = await askText(context,
        title: 'Nuova scuola', label: 'Nome della scuola', confirm: 'Crea');
    if (name == null || name.isEmpty || !mounted) return;
    try {
      await context.read<Session>().api.createSchool(name);
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _rename(School s) async {
    final session = context.read<Session>();
    final name = await askText(context,
        title: 'Rinomina scuola',
        label: 'Nome della scuola',
        initial: s.name,
        confirm: 'Salva');
    if (name == null || name.isEmpty || name == s.name || !mounted) return;
    try {
      await session.api.renameSchool(s.id, name);
      session.coursesChanged();
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _delete(School s) async {
    final session = context.read<Session>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _DeleteSchoolDialog(name: s.name),
    );
    if (ok != true || !mounted) return;
    try {
      await session.api.deleteSchool(s.id);
      session.coursesChanged();
      await _reload();
      if (mounted) showInfo(context, 'Scuola "${s.name}" eliminata');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Gestione scuole')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _create,
        icon: const Icon(Icons.add),
        label: const Text('Nuova scuola'),
      ),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: FutureBuilder<List<School>>(
          future: _schools,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return EmptyState(
                  icon: Icons.cloud_off, text: snap.error.toString());
            }
            final schools = snap.data!;
            if (schools.isEmpty) {
              return const EmptyState(
                  icon: Icons.school, text: 'Nessuna scuola. Creane una.');
            }
            return ListView(children: [
              for (final s in schools)
                ListTile(
                  leading: const Icon(Icons.school),
                  title: Text(s.name),
                  subtitle:
                      const Text('Tocca per gestire insegnanti e studenti'),
                  trailing: PopupMenuButton<String>(
                    onSelected: (v) => v == 'rename' ? _rename(s) : _delete(s),
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                          value: 'rename',
                          child: ListTile(
                              leading: Icon(Icons.edit_outlined),
                              title: Text('Rinomina'))),
                      PopupMenuItem(
                          value: 'delete',
                          child: ListTile(
                              leading: Icon(Icons.delete_outline),
                              title: Text('Elimina'))),
                    ],
                  ),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SchoolScreen(
                        membership: Membership.fromJson({
                          'school_id': s.id,
                          'school_name': s.name,
                          'role': 'admin',
                        }),
                      ),
                    ),
                  ),
                ),
            ]);
          },
        ),
      ),
    );
  }
}

/// Conferma forte: per eliminare bisogna riscrivere il nome della scuola.
class _DeleteSchoolDialog extends StatefulWidget {
  final String name;
  const _DeleteSchoolDialog({required this.name});
  @override
  State<_DeleteSchoolDialog> createState() => _DeleteSchoolDialogState();
}

class _DeleteSchoolDialogState extends State<_DeleteSchoolDialog> {
  final _ctrl = TextEditingController();

  bool get _matches =>
      _ctrl.text.trim().toLowerCase() == widget.name.trim().toLowerCase();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    return AlertDialog(
      title: Text('Eliminare "${widget.name}"?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Verranno eliminati per sempre tutti i corsi, le lezioni, '
              'i video caricati, gli inviti e le iscrizioni della scuola.'),
          const SizedBox(height: 16),
          Text('Per confermare scrivi il nome della scuola:',
              style: Theme.of(context).textTheme.bodySmall),
          TextField(
            controller: _ctrl,
            autofocus: true,
            decoration: InputDecoration(hintText: widget.name),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annulla')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: error),
          onPressed: _matches ? () => Navigator.pop(context, true) : null,
          child: const Text('Elimina'),
        ),
      ],
    );
  }
}
