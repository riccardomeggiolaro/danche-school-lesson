import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models.dart';
import '../session.dart';
import '../widgets/doc_status.dart';
import '../widgets/ui.dart';

/// Un documento richiesto: lo studente lo carica, l'insegnante o il gestore
/// lo convalida (con la data di scadenza) o lo rifiuta.
class DocumentScreen extends StatefulWidget {
  final DocSlot slot;

  /// Per lo staff: di chi è il documento.
  final String? studentName;

  /// Per lo studente: la scuola che chiede il documento.
  final String? schoolName;
  final bool staff;
  const DocumentScreen(
      {super.key,
      required this.slot,
      this.studentName,
      this.schoolName,
      this.staff = false});
  @override
  State<DocumentScreen> createState() => _DocumentScreenState();
}

class _DocumentScreenState extends State<DocumentScreen> {
  late DocSlot _slot = widget.slot;
  Future<(String, String)>? _link;
  bool _busy = false;
  double? _progress;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _loadLink();
    _watchAi();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  /// Mentre il controllo automatico lavora, lo studente ricarica lo stato
  /// ogni pochi secondi (al massimo per due minuti).
  void _watchAi() {
    _poll?.cancel();
    if (widget.staff || _slot.document?.aiChecking != true) return;
    var tries = 0;
    _poll = Timer.periodic(const Duration(seconds: 3), (t) async {
      if (++tries > 40 || !mounted) return t.cancel();
      final session = context.read<Session>();
      try {
        final all = await session.api.myDocuments();
        final fresh = all
            .expand((s) => s.slots)
            .where((s) => s.type.id == _slot.type.id)
            .firstOrNull;
        if (fresh == null || !mounted) return;
        if (fresh.document?.aiChecking != true) {
          t.cancel();
          _update(fresh);
          await session.refreshDocs();
        }
      } catch (_) {
        // riprova al giro successivo
      }
    });
  }

  void _loadLink() {
    final doc = _slot.document;
    _link =
        doc == null ? null : context.read<Session>().api.documentLink(doc.id);
  }

  void _update(DocSlot slot) {
    setState(() {
      _slot = slot;
      _loadLink();
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  // --- studente

  Future<void> _upload(String name, int size, Stream<List<int>> data) async {
    final session = context.read<Session>();
    await _run(() async {
      final slot = await session.api.uploadMyDocument(_slot.type.id,
          filename: name,
          size: size,
          data: data,
          onProgress: (p) => mounted ? setState(() => _progress = p) : null);
      _update(slot);
      _watchAi();
      await session.refreshDocs();
      if (mounted) {
        showInfo(
            context,
            slot.document?.aiChecking == true
                ? 'Caricato: controllo automatico in corso'
                : 'Caricato: in attesa di convalida');
      }
    });
  }

  /// Documenti già caricati per altre scuole (o altri tipi), da riusare.
  List<(SchoolDocs, DocSlot)> _reusable() {
    final session = context.read<Session>();
    final list = [
      for (final s in session.myDocs)
        for (final d in s.slots)
          if (d.document != null && d.type.id != _slot.type.id) (s, d)
    ];
    // Prima quelli con lo stesso nome (es. "Certificato medico").
    final name = _slot.type.name.toLowerCase();
    list.sort((a, b) => (a.$2.type.name.toLowerCase() == name ? 0 : 1)
        .compareTo(b.$2.type.name.toLowerCase() == name ? 0 : 1));
    return list;
  }

  Future<void> _reuse() async {
    final session = context.read<Session>();
    final options = _reusable();
    final picked = await showModalBottomSheet<DocSlot>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(
            title: Text('Usa un file già caricato'),
            subtitle: Text('La scuola lo controllerà comunque per conto suo.'),
          ),
          for (final (school, slot) in options)
            ListTile(
              leading: DocStateIcon(slot.state),
              title: Text('${slot.type.name} · ${school.schoolName}'),
              subtitle: Text(
                  '${slot.document!.originalName} · caricato il ${formatDate(slot.document!.uploadedAt)}'),
              onTap: () => Navigator.pop(ctx, slot),
            ),
        ]),
      ),
    );
    if (picked == null) return;
    await _run(() async {
      final slot =
          await session.api.reuseMyDocument(_slot.type.id, picked.document!.id);
      _update(slot);
      _watchAi();
      await session.refreshDocs();
      if (mounted) showInfo(context, 'File copiato: ora va convalidato');
    });
  }

  Future<void> _takePhoto() async {
    final photo = await ImagePicker()
        .pickImage(source: ImageSource.camera, imageQuality: 85);
    if (photo == null) return;
    var name = photo.name;
    if (!name.contains('.')) name = '$name.jpg';
    await _upload(name, await photo.length(), photo.openRead());
  }

  Future<void> _pickFile() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
      withReadStream: true,
    );
    final file = result?.files.single;
    if (file == null || file.readStream == null) return;
    await _upload(file.name, file.size, file.readStream!);
  }

  // --- staff

  Future<void> _approve() async {
    final session = context.read<Session>();
    final doc = _slot.document!;
    DateTime? expires;
    if (_slot.type.hasExpiry) {
      expires = await showDatePicker(
        context: context,
        helpText: 'Data di scadenza del documento',
        confirmText: 'Convalida',
        initialDate: doc.expiresOn ?? today().add(const Duration(days: 365)),
        firstDate: DateTime(2000),
        lastDate: DateTime(today().year + 20),
      );
      if (expires == null) return;
    }
    await _run(() async {
      _update(await session.api.approveDocument(doc.id, expires));
      session.coursesChanged();
      if (mounted) showInfo(context, 'Documento convalidato');
    });
  }

  Future<void> _reject() async {
    final session = context.read<Session>();
    final reason = await askText(context,
        title: 'Rifiuta documento',
        label: 'Motivo (lo vedrà lo studente)',
        confirm: 'Rifiuta');
    if (reason == null || reason.isEmpty) return;
    await _run(() async {
      _update(await session.api.rejectDocument(_slot.document!.id, reason));
      session.coursesChanged();
      if (mounted) showInfo(context, 'Documento rifiutato');
    });
  }

  // --- interfaccia

  Widget _preview() {
    final link = _link;
    if (link == null) return const SizedBox.shrink();
    return FutureBuilder<(String, String)>(
      future: link,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()));
        }
        if (snap.hasError) {
          return ListTile(title: Text(snap.error.toString()));
        }
        final (url, type) = snap.data!;
        final open = OutlinedButton.icon(
          icon: const Icon(Icons.open_in_new),
          label: Text(type.startsWith('image/')
              ? 'Apri a schermo intero'
              : 'Apri il PDF'),
          onPressed: () => launchUrl(Uri.parse(url),
              mode: kIsWeb
                  ? LaunchMode.platformDefault
                  : LaunchMode.externalApplication),
        );
        if (!type.startsWith('image/')) {
          return Column(children: [
            ListTile(
              leading: const Icon(Icons.picture_as_pdf, size: 40),
              title: Text(_slot.document!.originalName),
            ),
            open,
          ]);
        }
        return Column(children: [
          Container(
            constraints: const BoxConstraints(maxHeight: 420),
            color: Colors.black12,
            alignment: Alignment.center,
            child: InteractiveViewer(
              child: Image.network(url,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Anteprima non disponibile'))),
            ),
          ),
          const SizedBox(height: 8),
          open,
        ]);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final slot = _slot;
    final doc = slot.document;
    final theme = Theme.of(context);
    final (_, color) = docStateLook(slot.state);
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(slot.type.name),
          bottom: (widget.studentName ?? widget.schoolName) == null
              ? null
              : PreferredSize(
                  preferredSize: const Size.fromHeight(24),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text((widget.studentName ?? widget.schoolName)!),
                  ),
                ),
        ),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            color: color.withValues(alpha: 0.08),
            child: ListTile(
              leading: DocStateIcon(slot.state, size: 36),
              title: Text(docStateText(slot),
                  style: theme.textTheme.titleMedium?.copyWith(color: color)),
              subtitle: Text([
                if (!slot.type.required) 'Facoltativo',
                if (doc != null) 'Caricato il ${formatDate(doc.uploadedAt)}',
                if (doc != null &&
                    doc.reviewedByAi &&
                    slot.state != DocState.pending)
                  'Controllo automatico',
                if (doc != null &&
                    doc.aiNote.isNotEmpty &&
                    (widget.staff || slot.state == DocState.pending) &&
                    doc.aiNote != doc.rejectReason)
                  doc.aiNote,
                if (slot.type.hasExpiry && doc == null)
                  'Serve un documento in corso di validità',
              ].join(' · ')),
            ),
          ),
          const SizedBox(height: 12),
          _preview(),
          if (_progress != null) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(value: _progress),
          ],
          const SizedBox(height: 24),
          if (!widget.staff) ...[
            if (!kIsWeb)
              FilledButton.icon(
                icon: const Icon(Icons.photo_camera),
                label: const Text('Scatta una foto'),
                onPressed: _busy ? null : _takePhoto,
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.upload_file),
              label: Text(doc == null
                  ? 'Carica foto o PDF'
                  : 'Carica una nuova versione'),
              onPressed: _busy ? null : _pickFile,
            ),
            if (_reusable().isNotEmpty) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.content_copy),
                label: const Text('Usa un file già caricato'),
                onPressed: _busy ? null : _reuse,
              ),
            ],
            const SizedBox(height: 16),
            Text(
              'Il documento lo vedono solo gli insegnanti della scuola e il '
              'gestore. Dopo il caricamento viene controllato (in automatico o '
              'da un insegnante).',
              style: theme.textTheme.bodySmall,
            ),
          ] else if (doc == null)
            const Text('Lo studente non ha ancora caricato questo documento.',
                textAlign: TextAlign.center)
          else
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.close),
                  label: const Text('Rifiuta'),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: theme.colorScheme.error),
                  onPressed: _busy ? null : _reject,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  icon: const Icon(Icons.check),
                  label: Text(slot.state == DocState.pending
                      ? 'Convalida'
                      : 'Riconvalida'),
                  style: FilledButton.styleFrom(
                      backgroundColor: Colors.green.shade700),
                  onPressed: _busy ? null : _approve,
                ),
              ),
            ]),
        ]),
      ),
    );
  }
}
