import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'virtual_camera_controller.dart';

/// Local Cam-tab source. It never opens a physical camera or hooks other apps.
class CameraVirtualPreview extends StatefulWidget {
  const CameraVirtualPreview({
    super.key,
    required this.source,
    required this.active,
  });
  final VirtualCameraController source;
  final bool active;

  @override
  State<CameraVirtualPreview> createState() => CameraVirtualPreviewState();
}

class CameraVirtualPreviewState extends State<CameraVirtualPreview> {
  VideoPlayerController? _video;
  String? _path, _error;
  int _generation = 0;
  int get positionMs => _video?.value.position.inMilliseconds ?? 0;
  bool get ready =>
      widget.source.media != null &&
      _error == null &&
      (widget.source.media!['video'] != true ||
          _video?.value.isInitialized == true);

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant CameraVirtualPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final source = widget.source;
    final path = widget.active && source.media?['video'] == true
        ? (source.media?['path'] as String?)
        : null;
    if (_path != path) {
      _path = path;
      _replace(path);
    } else if (_video?.value.isInitialized == true) {
      _video!.setLooping(source.loop);
      if (widget.active) {
        _video!.play();
      } else {
        _video!.pause();
      }
    }
  }

  Future<void> _replace(String? path) async {
    final generation = ++_generation;
    final old = _video;
    _video = null;
    _error = null;
    old?.removeListener(_videoChanged);
    await old?.dispose();
    if (!mounted || generation != _generation || path == null) return;
    final next = VideoPlayerController.file(File(path));
    _video = next;
    next.addListener(_videoChanged);
    try {
      await next.initialize();
      if (!mounted || generation != _generation) return;
      await next.setVolume(0);
      await next.setLooping(widget.source.loop);
      if (widget.active) await next.play();
      if (mounted && generation == _generation) setState(() {});
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = 'Video decoding failed. Select another video.');
      }
    }
  }

  void _videoChanged() {
    if (mounted && _video?.value.hasError == true && _error == null) {
      setState(() => _error = 'Video decoding failed. Select another video.');
    }
  }

  @override
  void dispose() {
    ++_generation;
    _video?.removeListener(_videoChanged);
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final media = source.media;
    Widget content;
    if (media == null || _error != null) {
      content = Text(
        _error ?? 'Select media in Virtual Camera',
        style: const TextStyle(color: Colors.white),
      );
    } else if (media['video'] == true) {
      content = _video?.value.isInitialized == true
          ? AspectRatio(
              aspectRatio: _video!.value.aspectRatio,
              child: VideoPlayer(_video!),
            )
          : const CircularProgressIndicator();
    } else {
      content = Image.file(
        File(media['path'] as String),
        cacheWidth: 1280,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => const Text(
          'Selected media unavailable. Select it again.',
          style: TextStyle(color: Colors.white),
        ),
      );
    }
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: Transform.flip(
          flipX: source.mirror,
          child: RotatedBox(
            quarterTurns: source.rotation ~/ 90,
            child: content,
          ),
        ),
      ),
    );
  }
}
