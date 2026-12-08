import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

class MediaView extends StatefulWidget {
  const MediaView({super.key, required this.path, required this.video});

  final String path;
  final bool video;

  @override
  State<MediaView> createState() => _MediaViewState();
}

class _MediaViewState extends State<MediaView> {
  VideoPlayerController? _c;

  @override
  void initState() {
    super.initState();
    if (widget.video) {
      _c = VideoPlayerController.file(File(widget.path))
        ..initialize().then((_) {
          if (mounted) setState(() => _c!..play()..setLooping(true));
        });
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        elevation: 0,
      ),
      body: Center(
        child: widget.video
            ? (_c?.value.isInitialized == true
                ? GestureDetector(
                    onTap: () => setState(() => _c!.value.isPlaying ? _c!.pause() : _c!.play()),
                    child: AspectRatio(aspectRatio: _c!.value.aspectRatio, child: VideoPlayer(_c!)))
                : const CircularProgressIndicator(color: Colors.white))
            : InteractiveViewer(child: Image.file(File(widget.path))),
      ),
    );
  }
}
