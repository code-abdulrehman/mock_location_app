import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
}

/// A saved target is an intent to configure, never evidence of a working hook.
class TargetAppScreen extends StatefulWidget {
  const TargetAppScreen({super.key});
  @override
  State<TargetAppScreen> createState() => _TargetAppScreenState();
}

class _TargetAppScreenState extends State<TargetAppScreen> {
  final _manager = TargetAppManager();
  final _input = TextEditingController();
  List<String> _packages = [];
  String? _error;
  bool _busy = true;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final values = await _manager.load();
      if (mounted) setState(() => _packages = values);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load targets');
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

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Target Applications')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Card(
          child: ListTile(
            leading: Icon(Icons.check_circle_outline),
            title: Text('Relocation internal simulator'),
            subtitle: Text('Supported • Internal Simulation'),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Save an authorized app package for future setup. External targets stay disabled until a compatible module confirms activation inside that target process.',
        ),
        const SizedBox(height: 12),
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
                    return;
                  }
                  if (_packages.contains(name)) {
                    setState(() => _error = 'Target already saved');
                    return;
                  }
                  _save([..._packages, name]);
                  _input.clear();
                },
          icon: const Icon(Icons.add),
          label: const Text('Add target'),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        for (final package in _packages)
          Card(
            child: Column(
              children: [
                ListTile(
                  title: Text(package),
                  subtitle: const Text(
                    'Target App Unsupported\nBackend: unavailable • Last successful test: never',
                  ),
                  isThreeLine: true,
                  trailing: IconButton(
                    tooltip: 'Remove target',
                    onPressed: _busy
                        ? null
                        : () => _save(
                            _packages.where((p) => p != package).toList(),
                          ),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ),
                const SwitchListTile(
                  value: false,
                  onChanged: null,
                  title: Text('Enable for target'),
                  subtitle: Text('Requires verified backend integration'),
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        const Text(
          'LSPosed: use a compatible module and explicitly scope authorized target apps, then restart and test them.\n\nLSPatch: app-specific APK injection changes APK signing. It cannot override every camera app. This build does not patch APKs, bypass integrity checks, or install hooks.',
        ),
      ],
    ),
  );
}
