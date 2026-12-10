import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models.dart';
import '../session.dart';

/// Riproduce la lezione in streaming dentro l'app: nessun pulsante di
/// download e il link non viene mai mostrato.
class PlayerScreen extends StatefulWidget {
  final Lesson lesson;
  const PlayerScreen({super.key, required this.lesson});
  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  VideoPlayerController? _video;
  ChewieController? _chewie;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final playback = await context.read<Session>().api.play(widget.lesson.id);
      final video = VideoPlayerController.networkUrl(
        Uri.parse(playback.url),
        formatHint: playback.kind == 'hls' ? VideoFormat.hls : null,
      );
      _video = video;
      await video.initialize();
      if (!mounted) return;
      WakelockPlus.enable();
      setState(() {
        _chewie = ChewieController(
          videoPlayerController: video,
          autoPlay: true,
          allowFullScreen: true,
          allowPlaybackSpeedChanging: true,
          playbackSpeeds: const [0.5, 0.75, 1, 1.25, 1.5, 2],
          errorBuilder: (context, message) => Center(
            child: Text('Errore di riproduzione:\n$message',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white)),
          ),
        );
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error =
            'Impossibile riprodurre il video. Controlla la connessione o avvisa l\'insegnante.');
      }
    }
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    _chewie?.dispose();
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.lesson;
    return Scaffold(
      appBar: AppBar(title: Text(l.title)),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: _video?.value.isInitialized == true
                ? _video!.value.aspectRatio
                : 16 / 9,
            child: ColoredBox(
              color: Colors.black,
              child: _chewie != null
                  ? Chewie(controller: _chewie!)
                  : Center(
                      child: _error != null
                          ? Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(_error!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: Colors.white)),
                            )
                          : const CircularProgressIndicator(),
                    ),
            ),
          ),
          if (l.description.isNotEmpty)
            Padding(
                padding: const EdgeInsets.all(16), child: Text(l.description)),
        ],
      ),
    );
  }
}
