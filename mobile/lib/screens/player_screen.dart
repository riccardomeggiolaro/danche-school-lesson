import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../models.dart';
import '../session.dart';
import '../widgets/embed_view.dart';

/// Riproduce la lezione dentro l'app, con il player adatto alla sorgente:
/// file caricati e link diretti col player nativo (senza download e senza
/// mostrare il link), YouTube col suo player, il resto in una vista web.
class PlayerScreen extends StatefulWidget {
  final Lesson lesson;
  const PlayerScreen({super.key, required this.lesson});
  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  Playback? _playback;
  VideoPlayerController? _video;
  ChewieController? _chewie;
  YoutubePlayerController? _youtube;
  String? _error;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();
    _start();
  }

  Future<void> _start() async {
    final api = context.read<Session>().api;
    try {
      final playback = await api.play(widget.lesson.id);
      if (!mounted) return;
      switch (playback.kind) {
        case 'mp4':
        case 'hls':
          await _startNative(
              api.absoluteUrl(playback.url), playback.kind == 'hls');
        case 'youtube':
          _youtube = YoutubePlayerController.fromVideoId(
            videoId: playback.videoId!,
            autoPlay: true,
            params: const YoutubePlayerParams(
              showFullscreenButton: true,
              strictRelatedVideos: true,
            ),
          );
      }
      if (mounted) setState(() => _playback = playback);
    } catch (e) {
      if (mounted) {
        setState(() => _error =
            'Impossibile riprodurre il video. Controlla la connessione o avvisa l\'insegnante.');
      }
    }
  }

  Future<void> _startNative(String url, bool hls) async {
    final video = VideoPlayerController.networkUrl(
      Uri.parse(url),
      formatHint: hls ? VideoFormat.hls : null,
    );
    _video = video;
    await video.initialize();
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
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    _chewie?.dispose();
    _video?.dispose();
    _youtube?.close();
    super.dispose();
  }

  Widget _centered(Widget child) => ColoredBox(
        color: Colors.black,
        child: Center(child: child),
      );

  Widget _player() {
    if (_error != null) {
      return _centered(Padding(
        padding: const EdgeInsets.all(16),
        child: Text(_error!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white)),
      ));
    }
    final p = _playback;
    if (p == null) return _centered(const CircularProgressIndicator());
    if (_chewie != null) {
      return ColoredBox(
          color: Colors.black, child: Chewie(controller: _chewie!));
    }
    if (_youtube != null) return YoutubePlayer(controller: _youtube!);
    return EmbedView(url: p.url);
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.lesson;
    final p = _playback;
    // Le pagine generiche occupano tutto lo schermo; i video stanno in 16:9.
    final fullPage = p?.kind == 'web';
    final aspect = _video?.value.isInitialized == true
        ? _video!.value.aspectRatio
        : 16 / 9;
    final details = [
      if (l.description.isNotEmpty)
        Padding(padding: const EdgeInsets.all(16), child: Text(l.description)),
      if (p != null &&
          (p.kind == 'web' || p.kind == 'drive') &&
          p.originalUrl != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: TextButton.icon(
            icon: const Icon(Icons.open_in_new),
            label: const Text('Il video non si vede? Apri fuori dall\'app'),
            onPressed: () => launchUrl(Uri.parse(p.originalUrl!),
                mode: LaunchMode.externalApplication),
          ),
        ),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(l.title)),
      body: fullPage
          ? Column(children: [Expanded(child: _player()), ...details])
          : ListView(children: [
              AspectRatio(aspectRatio: aspect, child: _player()),
              ...details,
            ]),
    );
  }
}
