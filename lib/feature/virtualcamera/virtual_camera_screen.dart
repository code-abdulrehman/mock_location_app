import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'virtual_camera_controller.dart';
import 'target_app_screen.dart';

class VirtualCameraScreen extends StatefulWidget {
  const VirtualCameraScreen({
    super.key,
    required this.visible,
    this.controller,
  });
  final VirtualCameraController? controller;
  final bool visible;
  @override
  State<VirtualCameraScreen> createState() => _VirtualCameraScreenState();
}

class _VirtualCameraScreenState extends State<VirtualCameraScreen>
    with WidgetsBindingObserver {
  late final VirtualCameraController controller;
  VideoPlayerController? _video;
  String? _path;
  bool _foreground = true, _previewReady = false;
  int _generation = 0;
  Timer? _hookPoll;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    controller = widget.controller ?? VirtualCameraController();
    controller.addListener(_sync);
    controller.load();
    _hookPoll = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted &&
          widget.visible &&
          _foreground &&
          controller.enabled &&
          controller.backend != CameraBackend.internal &&
          !controller.busy) {
        controller.refreshDiagnostics();
      }
    });
  }

  @override
  void didUpdateWidget(covariant VirtualCameraScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    if (!mounted) return;
    final media = controller.media;
    final path = media?['video'] == true
        ? (controller.ready && widget.visible && _foreground
              ? (media?['path'] as String?)
              : null)
        : media?['path'] as String?;
    if (_path != path) {
      _path = path;
      _replaceVideo(path == null ? null : media);
    }
    final video = _video;
    if (video != null && video.value.isInitialized) {
      video.setLooping(controller.loop);
      if (controller.ready && widget.visible && _foreground) {
        video.play();
      } else {
        video.pause();
      }
    }
    setState(() {});
  }

  Future<void> _replaceVideo(Map<String, dynamic>? media) async {
    final generation = ++_generation;
    final old = _video;
    _video = null;
    _previewReady = false;
    old?.removeListener(_videoChanged);
    await old?.dispose();
    if (!mounted ||
        generation != _generation ||
        media == null ||
        media['video'] != true) {
      return;
    }
    final next = VideoPlayerController.file(File(media['path'] as String));
    _video = next;
    next.addListener(_videoChanged);
    try {
      await next.initialize();
      await next.setVolume(0);
      if (!mounted || generation != _generation) return;
      _previewReady = true;
      _sync();
    } catch (_) {
      if (mounted && generation == _generation) {
        controller.error =
            'Video playback failed. Select an Android-supported video.';
        controller.changed();
      }
    }
  }

  void _videoChanged() {
    if (mounted && _video?.value.hasError == true && controller.error == null) {
      _reportMediaError(
        'Video decoding failed. Select a supported video and retry.',
      );
    }
  }

  void _reportMediaError(String message) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && controller.error == null) {
        controller.error = message;
        controller.changed();
      }
    });
  }

  @override
  void dispose() {
    ++_generation;
    _hookPoll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    controller.removeListener(_sync);
    if (widget.controller == null) controller.dispose();
    _video?.removeListener(_videoChanged);
    _video?.dispose();
    super.dispose();
  }

  Future<void> _capture() async {
    final eventTime = DateTime.now().millisecondsSinceEpoch;
    final position = _video?.value.position.inMilliseconds ?? 0;
    if (controller.media?['video'] == true && !_previewReady) return;
    if (controller.media?['video'] == true) await _video?.pause();
    await controller.capture(position, captureTimeMs: eventTime);
    if (!mounted) return;
    _sync();
    if (controller.error == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Simulated photo saved to Pictures/Relocation'),
        ),
      );
    }
  }

  Widget _card(Widget child) => Card(
    child: Padding(padding: const EdgeInsets.all(16), child: child),
  );
  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Scaffold(
      appBar: AppBar(title: const Text('Virtual Camera')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Chip(label: Text(c.methodLabel)),
            ),
            const Text(
              'Select an image or video, turn on the switch, then capture a simulated photo.',
            ),
            _card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Virtual Camera'),
                    subtitle: Text(c.status),
                    value: c.enabled,
                    onChanged: c.busy
                        ? null
                        : (value) => c.configure(on: value),
                  ),
                  if (c.busy) const LinearProgressIndicator(),
                  if (c.error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        c.error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  if (c.media != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: AspectRatio(
                        aspectRatio: 4 / 3,
                        child: ColoredBox(
                          color: Colors.black,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Center(
                                child: Transform.flip(
                                  flipX: c.mirror,
                                  child: RotatedBox(
                                    quarterTurns: c.rotation ~/ 90,
                                    child: c.media!['video'] == true
                                        ? (_previewReady && _video != null
                                              ? AspectRatio(
                                                  aspectRatio:
                                                      _video!.value.aspectRatio,
                                                  child: VideoPlayer(_video!),
                                                )
                                              : Image.file(
                                                  File(
                                                    '${c.media!['path']}.preview.jpg',
                                                  ),
                                                  fit: BoxFit.contain,
                                                  errorBuilder: (_, _, _) =>
                                                      const Icon(
                                                        Icons.movie_outlined,
                                                        color: Colors.white,
                                                      ),
                                                ))
                                        : Image.file(
                                            File(c.media!['path'] as String),
                                            cacheWidth: 1280,
                                            fit: BoxFit.contain,
                                            errorBuilder: (_, _, _) {
                                              _reportMediaError(
                                                'Selected Media Invalid. Select the image again.',
                                              );
                                              return const Text(
                                                'Selected Media Invalid',
                                                style: TextStyle(
                                                  color: Colors.white,
                                                ),
                                              );
                                            },
                                          ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (c.ready && c.media?['video'] == true && !_previewReady)
                      const LinearProgressIndicator(),
                    if (c.ready &&
                        widget.visible &&
                        _foreground &&
                        (c.media?['video'] != true || _previewReady))
                      const Text(
                        'Internal feed enabled • capture creates a simulated JPEG',
                      ),
                  ] else
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Icon(Icons.add_photo_alternate_outlined, size: 64),
                    ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: c.busy ? null : () => c.select(false),
                        icon: const Icon(Icons.image_outlined),
                        label: const Text('Select Image'),
                      ),
                      OutlinedButton.icon(
                        onPressed: c.busy ? null : () => c.select(true),
                        icon: const Icon(Icons.movie_outlined),
                        label: const Text('Select Video'),
                      ),
                      if (c.media != null)
                        TextButton(
                          onPressed: c.busy ? null : c.remove,
                          child: const Text('Remove'),
                        ),
                      FilledButton.icon(
                        onPressed:
                            c.ready &&
                                !c.busy &&
                                (c.media?['video'] != true || _previewReady)
                            ? _capture
                            : null,
                        icon: const Icon(Icons.camera),
                        label: const Text('Capture simulated photo'),
                      ),
                      if (c.lastCapture != null)
                        OutlinedButton.icon(
                          onPressed: () => c.run(
                            () => virtualCameraChannel.invokeMethod<void>(
                              'share',
                              {'uri': c.lastCapture},
                            ),
                          ),
                          icon: const Icon(Icons.share),
                          label: const Text('Share capture'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            _card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Virtualization method',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  DropdownButton<CameraBackend>(
                    isExpanded: true,
                    value: c.backend,
                    items: const [
                      DropdownMenuItem(
                        value: CameraBackend.automatic,
                        child: Text('Automatic detection'),
                      ),
                      DropdownMenuItem(
                        value: CameraBackend.lsposed,
                        child: Text('Relocation module'),
                      ),
                      DropdownMenuItem(
                        value: CameraBackend.internal,
                        child: Text('Internal Simulation'),
                      ),
                    ],
                    onChanged: c.busy
                        ? null
                        : (value) => c.configure(method: value),
                  ),
                  Text(c.backendExplanation),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Camera2 / CameraX compatibility'),
                    subtitle: const Text(
                      'Experimental · Android 9 guest with active Relocation module. Standard preview and JPEG/YUV paths only. Test each selected app.',
                    ),
                    value: c.camera2,
                    onChanged: c.busy
                        ? null
                        : (value) => c.configure(camera2Compatibility: value),
                  ),
                  const ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text('Use in other camera apps'),
                    children: [
                      Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: Text(
                          'Android native cameras require an authorized virtual-device context. In an Android 9 guest, enable this Relocation APK in a compatible framework and scope only authorized targets. Select those same packages here. Camera1 is the default; enable the experimental Camera2 switch to test standard preview/JPEG/YUV consumers, including compatible CameraX paths. Reopen the target after setup or disabling. RAW, protected/private buffers, reprocessing, high-speed sessions and recording are unsupported. No separate VCAM app is used. LSPatch injection is not implemented.',
                        ),
                      ),
                    ],
                  ),
                  OutlinedButton.icon(
                    onPressed: c.busy || !c.enabled || c.media == null
                        ? null
                        : () => c.run(() async {
                            await virtualCameraChannel.invokeMethod<void>(
                              'testHook',
                            );
                          }),
                    icon: const Icon(Icons.camera_outlined),
                    label: const Text('Test Relocation Camera1 module'),
                  ),
                  if (c.camera2)
                    OutlinedButton.icon(
                      onPressed: c.busy || !c.enabled || c.media == null
                          ? null
                          : () => c.run(() async {
                              await virtualCameraChannel.invokeMethod<void>(
                                'testCamera2Hook',
                              );
                            }),
                      icon: const Icon(Icons.camera),
                      label: const Text(
                        'Test Camera2 preview / capture / save',
                      ),
                    ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.apps),
                    title: const Text('Target Applications'),
                    subtitle: const Text(
                      'Selected packages also need framework scope. Verify each camera API and saved output.',
                    ),
                    onTap: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const TargetAppScreen(),
                        ),
                      );
                      if (mounted) await c.refreshDiagnostics();
                    },
                  ),
                ],
              ),
            ),
            _card(
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Advanced settings'),
                children: [
                  SwitchListTile(
                    title: const Text('Loop Video'),
                    value: c.loop,
                    onChanged: (value) => c.configure(looping: value),
                  ),
                  SwitchListTile(
                    title: const Text('Mirror source'),
                    value: c.mirror,
                    onChanged: (value) => c.configure(mirrored: value),
                  ),
                  ListTile(
                    title: const Text('Rotation correction'),
                    trailing: DropdownButton<int>(
                      value: c.rotation,
                      items: [
                        for (final angle in [0, 90, 180, 270])
                          DropdownMenuItem(
                            value: angle,
                            child: Text('$angle°'),
                          ),
                      ],
                      onChanged: (value) => c.configure(degrees: value),
                    ),
                  ),
                  const ListTile(
                    title: Text('Capture timestamp'),
                    subtitle: Text(
                      'Recorded at capture using the device clock and local time-zone offset. Exports are marked virtual/simulated. Original media stays unchanged.',
                    ),
                  ),
                  const ListTile(
                    title: Text('Output'),
                    subtitle: Text(
                      'JPEG • source aspect ratio • bounded decoding up to 1920 px. No GPS added.',
                    ),
                  ),
                ],
              ),
            ),
            _card(
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Android VM / guest setup'),
                subtitle: Text(
                  'Current runtime: API ${c.diagnostics['Runtime API'] ?? c.diagnostics['nativeSdk'] ?? 'unknown'}',
                ),
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Camera access in this runtime'),
                    subtitle: Text(
                      '${c.diagnostics['Camera permission'] ?? 'Not checked'}\n'
                      '${c.diagnostics['Exposed cameras'] ?? 'Refresh diagnostics to check cameras'}',
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                      '1. Open Relocation and the camera test app inside the same VM guest. A physical-phone ADB connection does not automatically connect to that guest.\n\n'
                      '2. Grant the VM camera access on the host and grant the test app camera access inside the guest. Check a normal camera preview inside the guest first.\n\n'
                      '3. Android 9 has no official VirtualDeviceManager API. Guest root or a VM connection alone does not replace camera frames.\n\n'
                      '4. Enable this Relocation APK as a module in the guest framework and scope the selected Camera1 target. The framework must already work in the guest; importing Relocation alone does not install a framework. Run the Camera1 module test before testing other apps.',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: c.busy ? null : c.refreshDiagnostics,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Refresh camera diagnostics'),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
            _card(
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Diagnostics'),
                children: [
                  for (final entry in c.diagnostics.entries)
                    ListTile(
                      dense: true,
                      title: Text(entry.key),
                      subtitle: Text('${entry.value}'),
                    ),
                  ListTile(
                    dense: true,
                    title: const Text('Last successful internal capture'),
                    subtitle: Text(c.lastTest ?? 'Not tested in this session'),
                  ),
                  ListTile(
                    dense: true,
                    title: const Text('Last error'),
                    subtitle: Text(c.error ?? 'None'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
