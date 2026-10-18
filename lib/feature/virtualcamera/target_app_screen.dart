import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'virtual_camera_controller.dart';

class TargetAppManager {
  static bool validPackage(String value) =>
      RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$')
          .hasMatch(value);
  Future<List<String>> load() async =>
      (await SharedPreferences.getInstance()).getStringList('vc.targets') ?? [];
  Future<void> save(List<String> packages) async {
    await virtualCameraChannel.invokeMethod<dynamic>('setHookTargets', {
      'packages': packages,
    });
    await (await SharedPreferences.getInstance()).setStringList(
      'vc.targets',
      packages,
    );
  }

  Future<List<Map<String, String>>> installedApps() async {
    final result = await virtualCameraChannel.invokeListMethod<dynamic>(
      'targetApps',
    );
    return (result ?? [])
        .map((item) => Map<String, String>.from(item as Map))
        .where((item) => validPackage(item['package'] ?? ''))
        .toList();
  }
}

/// Selection records setup intent. It never claims a camera hook is active.
class TargetAppScreen extends StatefulWidget {
  const TargetAppScreen({super.key});
  @override
  State<TargetAppScreen> createState() => _TargetAppScreenState();
}

class _TargetAppScreenState extends State<TargetAppScreen> {
  final _manager = TargetAppManager();
  final _input = TextEditingController();
  List<String> _packages = [];
  List<Map<String, String>> _installed = [];
  Map<String, dynamic> _hookStatus = {};
  String _query = '';
  String? _error, _catalogError;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _catalogError = null;
    });
    try {
      final values = await _manager.load();
      if (mounted) setState(() => _packages = values);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load targets');
    }
    try {
      final apps = await _manager.installedApps();
      if (mounted) setState(() => _installed = apps);
    } catch (_) {
      if (mounted) {
        setState(
          () => _catalogError = 'Installed apps unavailable. You can still enter a package below.',
        );
      }
    } finally {
      try {
        final status = await virtualCameraChannel
            .invokeMapMethod<String, dynamic>('hookStatus');
        if (mounted) setState(() => _hookStatus = status ?? {});
      } catch (_) {}
      if (mounted) setState(() => _busy = false);
    }
  }

  String _targetStatus(String package) {
    final states = _hookStatus['hookTargets'];
    final entry = states is Map ? states[package] : null;
    if (entry is Map) {
      if (entry['recent'] == true && entry['active'] == true) {
        if (entry['phase'] == 'preview2' || entry['phase'] == 'capture2') {
          return 'Experimental Camera2 frames delivered; verify preview and saved output';
        }
        return 'Relocation Camera1 feed active; verify preview/capture visually';
      }
      if (entry['phase'] == 'unsupported') {
        return 'Unsupported camera path or Camera2 compatibility disabled; replacement unavailable';
      }
      if (entry['phase'] == 'error') {
        return 'Replacement failed; check selected media and reopen camera';
      }
      if (entry['phase'] == 'closed') {
        return 'Camera session closed; no active feed';
      }
      if (entry['phase'] == 'loaded') {
        return 'Relocation hook loaded; no active feed confirmed';
      }
      if (entry['phase'] == 'preview' ||
          entry['phase'] == 'capture' ||
          entry['phase'] == 'preview2' ||
          entry['phase'] == 'capture2') {
        return 'Previous session received virtual frames; no current feed confirmed';
      }
    }
    return 'Camera replacement unavailable · No recent target handshake';
  }

  String? _captureStatus(String package) {
    final states = _hookStatus['hookTargets'];
    final entry = states is Map ? states[package] : null;
    if (entry is! Map) return null;
    return switch (entry['captureStage']) {
      'requested' => 'Last capture: received; preparing selected media',
      'ready' => 'Last capture: JPEG ready; waiting for target callback',
      'delivered' => 'Last capture: JPEG delivered; check target Gallery save',
      'auxiliary_failed' =>
        'JPEG delivered; target rejected an auxiliary callback',
      'callback_failed' => 'Last capture: target rejected the JPEG callback',
      'failed' =>
        'Last capture: generation failed; reselect media and reopen camera',
      _ => null,
    };
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _save(List<String> packages) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _manager.save(packages);
      if (mounted) setState(() => _packages = packages);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save targets');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggle(String package, bool selected) => _save(
    selected
        ? [..._packages, package]
        : _packages.where((p) => p != package).toList(),
  );

  String _label(String package) =>
      _installed.where((a) => a['package'] == package).firstOrNull?['label'] ??
      package;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final apps = _installed
        .where(
          (app) => '${app['label']} ${app['package']}'.toLowerCase().contains(
            _query,
          ),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Target Applications'),
        actions: [
          IconButton(
            tooltip: 'Refresh target status',
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: colors.primaryContainer,
            child: ListTile(
              leading: Icon(
                Icons.video_camera_back,
                color: colors.onPrimaryContainer,
              ),
              title: const Text('Relocation internal simulator'),
              subtitle: const Text(
                'Supported · Image/video preview and simulated photo capture',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).pop(),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Select authorized targets here and also scope the same packages to Relocation in the guest framework. Camera1 is the default. Enable experimental Camera2 compatibility in Virtual Camera to test Android 9 preview/JPEG/YUV paths. CameraX support depends on its output path. Reopen the target after setup or disabling. Social/OEM app compatibility is not guaranteed.',
          ),
          const SizedBox(height: 16),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            Text(_error!, style: TextStyle(color: colors.error)),
          if (_packages.isNotEmpty) ...[
            Text(
              'Selected targets',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final package in _packages)
              Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline, color: colors.tertiary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _label(package),
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            Text(
                              package,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 6),
                            Text(_targetStatus(package)),
                            if (_captureStatus(package)
                                case final capture?) ...[
                              const SizedBox(height: 6),
                              Text(capture),
                            ],
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove target',
                        onPressed: _busy ? null : () => _toggle(package, false),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
          ],
          Text(
            'Installed apps',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          TextField(
            onChanged: (value) =>
                setState(() => _query = value.trim().toLowerCase()),
            decoration: const InputDecoration(
              labelText: 'Search apps',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
          ),
          if (_catalogError != null) ...[
            Text(_catalogError!),
            TextButton.icon(
              onPressed: _busy ? null : _load,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry app list'),
            ),
          ],
          if (!_busy && apps.isEmpty && _catalogError == null)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('No matching launchable apps'),
            ),
          for (final app in apps)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _packages.contains(app['package']),
              onChanged: _busy
                  ? null
                  : (value) => _toggle(app['package']!, value == true),
              title: Text(app['label'] ?? app['package']!),
              subtitle: Text(app['package']!),
              secondary: Icon(Icons.apps, color: colors.primary),
            ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Add package manually'),
            children: [
              TextField(
                controller: _input,
                enabled: !_busy,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Package name',
                  hintText: 'com.example.camera',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _busy
                    ? null
                    : () {
                        final name = _input.text.trim();
                        if (!TargetAppManager.validPackage(name)) {
                          setState(
                            () => _error = 'Enter a valid Android package name',
                          );
                        } else if (_packages.contains(name)) {
                          setState(() => _error = 'Target already saved');
                        } else {
                          _save([..._packages, name]);
                          _input.clear();
                        }
                      },
                icon: const Icon(Icons.add),
                label: const Text('Add target'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.video_camera_back_outlined),
            label: const Text('Use internal simulator'),
          ),
        ],
      ),
    );
  }
}
