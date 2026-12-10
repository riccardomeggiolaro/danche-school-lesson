import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../session.dart';
import '../widgets/ui.dart';

const videoExtensions = ['mp4', 'mov', 'm4v', 'webm'];

String? validateVideoUrl(String? value) {
  final uri = Uri.tryParse((value ?? '').trim());
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
    return 'Incolla un link che inizia con https://';
  }
  return null;
}

String formatSize(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(bytes < 10 * 1024 * 1024 ? 1 : 0)} MB';
}

class LessonFormScreen extends StatefulWidget {
  final int courseId;
  final Lesson? lesson;
  const LessonFormScreen({super.key, required this.courseId, this.lesson});
  @override
  State<LessonFormScreen> createState() => _LessonFormScreenState();
}

class _LessonFormScreenState extends State<LessonFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.lesson?.title);
  late final _description =
      TextEditingController(text: widget.lesson?.description);
  late final _url = TextEditingController(text: widget.lesson?.videoUrl);
  late DateTime _date =
      widget.lesson?.lessonDate ?? DateUtils.dateOnly(DateTime.now());
  late String _source = widget.lesson?.source ?? 'upload';

  /// La lezione già salvata: dopo un caricamento fallito si riprova senza
  /// crearne un'altra.
  late Lesson? _saved = widget.lesson;
  PlatformFile? _file;
  double? _progress;
  bool _busy = false;

  bool get _hasUploadedFile =>
      _saved != null && _saved!.isUpload && _saved!.hasVideo;

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (d != null) setState(() => _date = d);
  }

  Future<void> _pickFile() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: videoExtensions,
      withReadStream: true,
    );
    final file = result?.files.single;
    if (file == null) return;
    if (file.readStream == null) {
      if (mounted) showError(context, 'Impossibile leggere il file scelto');
      return;
    }
    setState(() => _file = file);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_source == 'upload' && _file == null && !_hasUploadedFile) {
      showError(context, 'Scegli il video da caricare');
      return;
    }
    setState(() => _busy = true);
    final api = context.read<Session>().api;
    try {
      final title = _title.text.trim();
      final description = _description.text.trim();
      final url = _source == 'link' ? _url.text.trim() : null;
      _saved = _saved == null
          ? await api.createLesson(
              widget.courseId, title, description, _date, _source, url)
          : await api.updateLesson(
              _saved!.id, title, description, _date, _source, url);

      final file = _file;
      if (_source == 'upload' && file != null) {
        setState(() => _progress = 0);
        _saved = await api.uploadVideo(
          _saved!.id,
          filename: file.name,
          size: file.size,
          data: file.readStream!,
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
        );
        _file = null;
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      // Lo stream del file è già stato letto: per riprovare va scelto di nuovo.
      if (_file != null) setState(() => _file = null);
      showError(
          context,
          _saved != null && _source == 'upload'
              ? 'Lezione salvata, ma il caricamento del video non è riuscito: $e. Scegli di nuovo il file e riprova.'
              : e);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  Widget _uploadSection() {
    final file = _file;
    final String label;
    if (file != null) {
      label = '${file.name} · ${formatSize(file.size)}';
    } else if (_hasUploadedFile) {
      label = 'Video caricato · ${formatSize(_saved!.videoSize ?? 0)}';
    } else {
      label = 'Nessun video scelto';
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(file != null || _hasUploadedFile
            ? Icons.movie
            : Icons.movie_outlined),
        title: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: const Text('mp4, mov, m4v o webm'),
        trailing: OutlinedButton(
          onPressed: _busy ? null : _pickFile,
          child: Text(file != null || _hasUploadedFile ? 'Cambia' : 'Scegli'),
        ),
      ),
      if (_progress != null) ...[
        const SizedBox(height: 8),
        LinearProgressIndicator(value: _progress),
        const SizedBox(height: 4),
        Text(
            'Caricamento ${(_progress! * 100).toStringAsFixed(0)}% — non chiudere questa schermata',
            style: Theme.of(context).textTheme.bodySmall),
      ],
    ]);
  }

  Widget _linkSection() => TextFormField(
        controller: _url,
        keyboardType: TextInputType.url,
        maxLines: 3,
        minLines: 1,
        decoration: const InputDecoration(
          labelText: 'Link al video',
          hintText: 'https://...',
          helperText:
              'YouTube, Vimeo, Google Drive, link diretto a un .mp4 o qualsiasi pagina con il video.\n'
              'Gli studenti non vedono il link: guardano il video dentro l\'app.',
          helperMaxLines: 3,
        ),
        validator: (v) => _source == 'link' ? validateVideoUrl(v) : null,
      );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
            title: Text(
                widget.lesson == null ? 'Nuova lezione' : 'Modifica lezione')),
        body: Form(
          key: _form,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            TextFormField(
              controller: _title,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Titolo'),
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Obbligatorio' : null,
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event),
              title: const Text('Data della lezione'),
              subtitle:
                  Text(DateFormat('EEEE d MMMM y', 'it_IT').format(_date)),
              onTap: _busy ? null : _pickDate,
            ),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                    value: 'upload',
                    icon: Icon(Icons.upload_file),
                    label: Text('Carica file')),
                ButtonSegment(
                    value: 'link', icon: Icon(Icons.link), label: Text('Link')),
              ],
              selected: {_source},
              onSelectionChanged:
                  _busy ? null : (s) => setState(() => _source = s.first),
            ),
            const SizedBox(height: 8),
            if (_source == 'upload') _uploadSection() else _linkSection(),
            if (_source == 'link' && _hasUploadedFile)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Salvando con un link, il video caricato verrà eliminato dal server.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _description,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration:
                  const InputDecoration(labelText: 'Note (facoltative)'),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: Text(_busy
                  ? (_progress != null ? 'Caricamento…' : 'Salvataggio…')
                  : 'Salva'),
            ),
          ]),
        ),
      ),
    );
  }
}
