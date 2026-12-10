import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../session.dart';
import '../widgets/ui.dart';

final _videoPath = RegExp(r'\.(mp4|m4v|m3u8)$', caseSensitive: false);

String? validateVideoUrl(String? value) {
  final uri = Uri.tryParse((value ?? '').trim());
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
    return 'Incolla un link che inizia con https://';
  }
  if (!_videoPath.hasMatch(uri.path)) {
    return 'Il link deve puntare direttamente al file .mp4 o alla playlist .m3u8';
  }
  return null;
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
  bool _busy = false;

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (d != null) setState(() => _date = d);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final api = context.read<Session>().api;
    try {
      final args = (
        _title.text.trim(),
        _description.text.trim(),
        _date,
        _url.text.trim()
      );
      if (widget.lesson == null) {
        await api.createLesson(
            widget.courseId, args.$1, args.$2, args.$3, args.$4);
      } else {
        await api.updateLesson(
            widget.lesson!.id, args.$1, args.$2, args.$3, args.$4);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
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
            validator: (v) => (v ?? '').trim().isEmpty ? 'Obbligatorio' : null,
          ),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event),
            title: const Text('Data della lezione'),
            subtitle: Text(DateFormat('EEEE d MMMM y', 'it_IT').format(_date)),
            onTap: _pickDate,
          ),
          TextFormField(
            controller: _url,
            keyboardType: TextInputType.url,
            maxLines: 3,
            minLines: 1,
            decoration: const InputDecoration(
              labelText: 'Link al video',
              hintText: 'https://.../lezione.mp4',
              helperText:
                  'Link diretto al file .mp4 o alla playlist .m3u8 sul tuo cloud.\n'
                  'Gli studenti non lo vedono: guardano il video solo nell\'app.',
              helperMaxLines: 3,
            ),
            validator: validateVideoUrl,
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _description,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Note (facoltative)'),
          ),
          const SizedBox(height: 24),
          FilledButton(
              onPressed: _busy ? null : _save, child: const Text('Salva')),
        ]),
      ),
    );
  }
}
