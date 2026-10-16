import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'virtual_camera_controller.dart';

class TargetAppManager {
  static bool validPackage(String value) =>
      RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$')
          .hasMatch(value);
  Future<List<String>> load() async =>
      (await SharedPreferences.getInstance()).getStringList('vc.targets') ?? [];
  Future<void> save(List<String> packages) async =>
      (await SharedPreferences.getInstance()).setStringList(
        'vc.targets',
        packages,
      );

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
      if (mounted) setState(() => _busy = false);
    }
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
      appBar: AppBar(title: const Text('Target Applications')),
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
            'Selecting another app saves it for setup. In this build, simulated frames stay inside Relocation. WhatsApp, Snapchat and the phone Camera keep their real camera; internal fallback cannot change another app’s feed.',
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
                child: ListTile(
                  leading: Icon(Icons.info_outline, color: colors.tertiary),
                  title: Text(_label(package)),
                  subtitle: Text(
                    '$package\nCamera replacement unavailable · No successful test',
                  ),
                  isThreeLine: true,
                  trailing: IconButton(
                    tooltip: 'Remove target',
                    onPressed: _busy ? null : () => _toggle(package, false),
                    icon: const Icon(Icons.close),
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
