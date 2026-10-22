import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../controllers/simulation_controller.dart';

import '../feature/virtualcamera/virtual_camera_controller.dart';
import '../services/location_service.dart';
import 'home_shell.dart';

/// The actual OS grants are checked on every launch and settings return.
class SetupGate extends StatefulWidget {
  const SetupGate({super.key, this.guideOnly = false});
  final bool guideOnly;
  @override
  State<SetupGate> createState() => _SetupGateState();
}

class _SetupGateState extends State<SetupGate> with WidgetsBindingObserver {
  final Map<String, bool> _grants = {};
  bool _checking = true, _busy = false, _legacyStorage = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      await context.read<SimulationController?>()?.checkDeveloperReset();
      final status =
          await virtualCameraChannel.invokeMapMethod<String, dynamic>(
            'setupStatus',
          ) ??
          {};
      final legacyStorage = status['legacyStorage'] == true;
      final grants = <String, bool>{
        if (legacyStorage) 'Storage': await Permission.storage.isGranted,
        'Location': await Permission.locationWhenInUse.isGranted,
        'Camera': await Permission.camera.isGranted,
        'Notifications': await Permission.notification.isGranted,
        'Developer Options': status['developer'] == true,
        'Mock location app': await LocationService.isMockLocationAppSelected(),
        'Battery optimization': status['battery'] == true,
      };
      if (!mounted) return;
      setState(() {
        _legacyStorage = legacyStorage;
        _grants
          ..clear()
          ..addAll(grants);
        _checking = false;
      });
    } on PlatformException {
      if (mounted) {
        setState(() {
          _checking = false;
          _error = 'Unable to read setup status. Retry.';
        });
      }
    } on MissingPluginException {
      if (mounted) {
        setState(() {
          _checking = false;
          _error = 'Android setup service unavailable.';
        });
      }
    }
  }

  Future<void> _enable(String name) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final permission = switch (name) {
        'Location' => Permission.locationWhenInUse,
        'Camera' => Permission.camera,
        'Notifications' => Permission.notification,
        'Storage' => Permission.storage,
        _ => null,
      };
      if (permission != null) {
        if (await permission.isPermanentlyDenied ||
            await permission.isGranted) {
          await openAppSettings();
        } else {
          await permission.request();
        }
      } else if (name == 'Battery optimization') {
        await virtualCameraChannel.invokeMethod<void>('batterySettings');
      } else {
        await LocationService.openDeveloperSettings();
      }
      await _refresh();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not open settings. Use Android Settings, then return here.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, String> get instructions => {
    if (_legacyStorage) 'Storage': 'Android 8–9 requires storage access to save generated photos to the gallery. Tap Enable → Allow. Original media is never modified.',
    'Location': 'Tap Enable and allow precise location while using the app. If blocked, open App settings → Permissions → Location.',
    'Camera': 'Tap Enable → Allow camera access. This supports the existing GPS-stamp camera. Internal simulation uses selected media.',
    'Notifications': 'Tap Enable → Allow notifications for the relocation service and arrival alerts. Older Android versions grant this automatically.',
    'Developer Options': 'Open Settings → About phone → tap Build number seven times. Then open System → Developer Options and turn it on. Menu names vary by device.',
    'Mock location app': 'Open Developer Options → Select mock location app → Relocation. Return here so the app can verify the selection. This does not enable external camera replacement.',
    'Battery optimization': 'Open battery settings → All apps → Relocation → Don’t optimize / Allow. On some devices also choose App info → Battery → Unrestricted. Return here to verify.',
  };
  @override
  Widget build(BuildContext context) {
    if (!widget.guideOnly &&
        !_checking &&
        _grants.length == instructions.length &&
        _grants.values.every((v) => v)) {
      return const HomeShell();
    }
    return Scaffold(
      appBar: widget.guideOnly
          ? AppBar(title: const Text('Device setup guide'))
          : null,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Image.asset('assets/branding/relocation.png', height: 88),
                const SizedBox(height: 16),
                Text(
                  'Welcome to Relocation',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Complete device setup to continue. Expand each step for instructions. Grants are verified by Android.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                if (_checking || _busy) const LinearProgressIndicator(),
                for (final entry in instructions.entries)
                  Card(
                    child: ExpansionTile(
                      key: PageStorageKey(entry.key),
                      initiallyExpanded: entry.key == 'Location',
                      leading: Icon(
                        _grants[entry.key] == true
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        color: _grants[entry.key] == true ? Colors.green : null,
                      ),
                      title: Text(entry.key),
                      subtitle: Text(
                        _grants[entry.key] == true
                            ? 'Enabled'
                            : 'Setup required',
                      ),
                      trailing: Switch(
                        value: _grants[entry.key] == true,
                        onChanged: _busy ? null : (_) => _enable(entry.key),
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      children: [
                        Text(entry.value),
                        const SizedBox(height: 8),
                        FilledButton(
                          onPressed: _busy ? null : () => _enable(entry.key),
                          child: Text(
                            _grants[entry.key] == true
                                ? 'Open settings'
                                : 'Enable',
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _refresh,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Check setup again'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
