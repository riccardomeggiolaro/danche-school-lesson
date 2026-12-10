import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../session.dart';
import '../widgets/ui.dart';
import 'school_screen.dart';

/// Per il gestore della piattaforma: crea le scuole e invita il loro admin.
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
                  subtitle: const Text(
                      'Tocca per invitare l\'admin e gestire i membri'),
                  trailing: const Icon(Icons.chevron_right),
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
