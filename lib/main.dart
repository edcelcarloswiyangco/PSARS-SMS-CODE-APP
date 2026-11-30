import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'services/gateway_bridge.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PsarsSmsGatewayApp());
}

class PsarsSmsGatewayApp extends StatelessWidget {
  const PsarsSmsGatewayApp({super.key, this.bridge});

  final GatewayBridge? bridge;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PSARS SMS Gateway',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0F766E),
          primary: const Color(0xFF0F766E),
          surface: const Color(0xFFF8FAFC),
        ),
        scaffoldBackgroundColor: const Color(0xFFF1F5F9),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFFF8FAFC),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFF0F766E), width: 1.8),
          ),
        ),
      ),
      home: GatewayHomeScreen(bridge: bridge ?? GatewayBridge()),
    );
  }
}

class GatewayHomeScreen extends StatefulWidget {
  const GatewayHomeScreen({super.key, required this.bridge});

  final GatewayBridge bridge;

  @override
  State<GatewayHomeScreen> createState() => _GatewayHomeScreenState();
}

class _GatewayHomeScreenState extends State<GatewayHomeScreen>
    with WidgetsBindingObserver {
  final _baseUrlController = TextEditingController(text: 'https://psar.site/api');
  final _secretController = TextEditingController();
  final _deviceNameController = TextEditingController();
  final _testPhoneController = TextEditingController();

  GatewayStateModel _state = GatewayStateModel.initial();
  PermissionsStatusModel _permissions = const PermissionsStatusModel(
    sendSms: false,
    readPhoneState: false,
    postNotifications: false,
    batteryUnrestricted: false,
  );
  List<SimCardInfo> _sims = const [];
  List<ServerOutboxItem> _serverOutbox = const [];

  int _selectedSubId = -1;
  String _selectedSimLabel = 'Default SIM';
  int _pollIntervalSeconds = 3;
  bool _autoStartOnBoot = false;
  bool _obscureSecret = true;

  bool _isBusy = false;
  bool _isTestingPing = false;
  bool _isSendingTest = false;
  bool _isLoadingOutbox = false;
  int _logTabIndex = 0; // 0 = Device Log, 1 = Server Queue
  PingResult? _lastPing;

  StreamSubscription<GatewayStateModel>? _stateSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initialize();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stateSub?.cancel();
    _baseUrlController.dispose();
    _secretController.dispose();
    _deviceNameController.dispose();
    _testPhoneController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissionsAndSims();
    }
  }

  Future<void> _initialize() async {
    try {
      final config = await widget.bridge.getConfig();
      final perms = await widget.bridge.getPermissionsStatus();
      final sims = await widget.bridge.getAvailableSims();
      final currentState = await widget.bridge.getGatewayState();

      if (!mounted) return;

      var resolvedSubId = config.simSubscriptionId;
      var resolvedLabel = config.simLabel;

      // Auto-select DITO SIM if user has not picked a specific SIM yet
      if (resolvedSubId == -1 && sims.isNotEmpty) {
        final dito = sims.where((s) => s.isDito).toList();
        if (dito.isNotEmpty) {
          resolvedSubId = dito.first.subscriptionId;
          resolvedLabel = dito.first.label;
        }
      }

      setState(() {
        _baseUrlController.text = config.baseUrl;
        _secretController.text = config.secretKey;
        _deviceNameController.text = config.deviceName;
        _selectedSubId = resolvedSubId;
        _selectedSimLabel = resolvedLabel;
        _pollIntervalSeconds = config.pollIntervalSeconds;
        _autoStartOnBoot = config.autoStartOnBoot;
        _permissions = perms;
        _sims = sims;
        _state = currentState;
      });

      _stateSub = widget.bridge.watchState().listen(
        (updated) {
          if (mounted) {
            setState(() => _state = updated);
          }
        },
        onError: (_) {},
      );
    } catch (_) {
      // Running in test or unsupported environment
    }
  }

  Future<void> _refreshPermissionsAndSims() async {
    try {
      final perms = await widget.bridge.getPermissionsStatus();
      final sims = await widget.bridge.getAvailableSims();
      if (!mounted) return;
      setState(() {
        _permissions = perms;
        _sims = sims;
        if (_selectedSubId == -1 && sims.isNotEmpty) {
          final dito = sims.where((s) => s.isDito).toList();
          if (dito.isNotEmpty) {
            _selectedSubId = dito.first.subscriptionId;
            _selectedSimLabel = dito.first.label;
          }
        }
      });
    } catch (_) {}
  }

  Future<void> _requestPermissions() async {
    try {
      final perms = await widget.bridge.requestPermissions();
      final sims = await widget.bridge.getAvailableSims();
      if (!mounted) return;
      setState(() {
        _permissions = perms;
        _sims = sims;
      });

      if (!perms.sendSms) {
        _showSnack(
          'SMS permission not granted. On Android 13+, open App Info -> ⋮ -> Allow restricted settings.',
          isError: true,
        );
      } else {
        _showSnack('Permissions updated!');
      }
    } catch (e) {
      _showSnack('Could not request permissions: $e', isError: true);
    }
  }

  Future<GatewayConfigModel> _persistConfig() async {
    final config = GatewayConfigModel(
      baseUrl: GatewayBridge.normalizeBaseUrl(_baseUrlController.text),
      secretKey: _secretController.text.trim(),
      simSubscriptionId: _selectedSubId,
      simLabel: _selectedSimLabel,
      pollIntervalSeconds: _pollIntervalSeconds,
      autoStartOnBoot: _autoStartOnBoot,
      deviceName: _deviceNameController.text.trim().isEmpty
          ? 'Android Gateway'
          : _deviceNameController.text.trim(),
    );
    final saved = await widget.bridge.saveConfig(config);
    if (mounted) {
      _baseUrlController.text = saved.baseUrl;
    }
    return saved;
  }

  Future<void> _handleSaveSettings() async {
    setState(() => _isBusy = true);
    try {
      await _persistConfig();
      _showSnack('Gateway settings saved.');
    } catch (e) {
      _showSnack('Failed to save settings: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleToggleGateway() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);

    try {
      if (_state.isRunning) {
        await widget.bridge.stopGateway();
        _showSnack('PSARS SMS Gateway stopped.');
      } else {
        if (!_permissions.sendSms) {
          await _requestPermissions();
          if (!_permissions.sendSms) {
            return;
          }
        }
        if (_secretController.text.trim().isEmpty) {
          _showSnack(
            'Enter your SMS_GATEWAY_SECRET key first (must match BACKEND-PSARS .env).',
            isError: true,
          );
          return;
        }
        await _persistConfig();
        await widget.bridge.startGateway();
        _showSnack('PSARS SMS Gateway is now running in the background!');
      }
    } on PlatformException catch (e) {
      _showSnack(e.message ?? 'Could not toggle gateway.', isError: true);
    } catch (e) {
      _showSnack('Error: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleTestConnection() async {
    if (_isTestingPing) return;
    if (_secretController.text.trim().isEmpty) {
      _showSnack('Please enter your Gateway Secret Key first.', isError: true);
      return;
    }

    setState(() {
      _isTestingPing = true;
      _lastPing = null;
    });

    try {
      final saved = await _persistConfig();
      final result = await widget.bridge.pingServer(
        baseUrl: saved.baseUrl,
        secretKey: saved.secretKey,
        deviceName: saved.deviceName,
        simLabel: saved.simLabel,
      );
      if (!mounted) return;
      setState(() => _lastPing = result);
      _showSnack(result.message, isError: !result.ok);
    } finally {
      if (mounted) setState(() => _isTestingPing = false);
    }
  }

  Future<void> _handleQueueTestViaServer() async {
    if (_isSendingTest) return;
    final normalized =
        GatewayBridge.normalizePhilippineNumber(_testPhoneController.text);
    if (normalized == null) {
      _showSnack(
        'Enter a valid PH mobile number (e.g., 09171234567 or +639171234567).',
        isError: true,
      );
      return;
    }
    if (_secretController.text.trim().isEmpty) {
      _showSnack('Enter your Gateway Secret Key first.', isError: true);
      return;
    }

    setState(() => _isSendingTest = true);
    try {
      final saved = await _persistConfig();
      final res = await widget.bridge.enqueueServerTestSms(
        baseUrl: saved.baseUrl,
        secretKey: saved.secretKey,
        recipient: normalized,
        deviceName: saved.deviceName,
      );
      _showSnack(res.message, isError: !res.ok);
      if (res.ok && _logTabIndex == 1) {
        await _loadServerOutbox();
      }
    } finally {
      if (mounted) setState(() => _isSendingTest = false);
    }
  }

  Future<void> _handleDirectSimTest() async {
    if (_isSendingTest) return;
    final normalized =
        GatewayBridge.normalizePhilippineNumber(_testPhoneController.text);
    if (normalized == null) {
      _showSnack(
        'Enter a valid PH mobile number (e.g., 09171234567 or +639171234567).',
        isError: true,
      );
      return;
    }

    setState(() => _isSendingTest = true);
    try {
      await _persistConfig();
      final res = await widget.bridge.sendDirectTestSms(
        phone: normalized,
        message:
            'PSARS SMS Gateway Direct SIM Test: Your DITO/PH SIM sender is working!',
        subscriptionId: _selectedSubId,
      );
      if (res.success) {
        _showSnack('Direct SMS sent to $normalized via $_selectedSimLabel!');
      } else {
        _showSnack(res.error ?? 'Failed to send direct SMS.', isError: true);
      }
    } finally {
      if (mounted) setState(() => _isSendingTest = false);
    }
  }

  Future<void> _loadServerOutbox() async {
    if (_isLoadingOutbox) return;
    if (_secretController.text.trim().isEmpty) {
      _showSnack('Enter your Gateway Secret Key to load server queue.',
          isError: true);
      return;
    }
    setState(() => _isLoadingOutbox = true);
    try {
      final items = await widget.bridge.fetchRecentQueue(
        baseUrl: _baseUrlController.text,
        secretKey: _secretController.text,
      );
      if (mounted) {
        setState(() => _serverOutbox = items);
      }
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _isLoadingOutbox = false);
    }
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor:
            isError ? const Color(0xFFB42318) : const Color(0xFF0F766E),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Row(
          children: [
            Icon(Icons.sms_rounded, color: Color(0xFF2DD4BF), size: 22),
            SizedBox(width: 10),
            Text(
              'PSARS SMS Gateway',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh permissions & SIMs',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _refreshPermissionsAndSims,
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            _buildHeroStatusCard(),
            const SizedBox(height: 16),
            _buildPermissionsCard(),
            const SizedBox(height: 16),
            _buildSimSelectorCard(),
            const SizedBox(height: 16),
            _buildServerSettingsCard(),
            const SizedBox(height: 16),
            _buildTestSmsCard(),
            const SizedBox(height: 16),
            _buildLogsCard(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroStatusCard() {
    final running = _state.isRunning;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: running
              ? const [Color(0xFF0F172A), Color(0xFF0F766E)]
              : const [Color(0xFF1E293B), Color(0xFF334155)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.22),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: running
                      ? const Color(0xFF10B981).withValues(alpha: 0.22)
                      : Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: running
                        ? const Color(0xFF34D399)
                        : Colors.white.withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: running
                            ? const Color(0xFF34D399)
                            : const Color(0xFF94A3B8),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      running ? 'GATEWAY RUNNING' : 'GATEWAY STOPPED',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 11,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Text(
                _selectedSimLabel,
                style: const TextStyle(
                  color: Color(0xFF99F6E4),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Text(
            'DITO / PH SIM OTP Sender',
            style: TextStyle(
              color: Colors.white,
              fontSize: 21,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            running
                ? 'Polling ${_baseUrlController.text.trim()} every ${_pollIntervalSeconds}s for website forgot-password SMS codes.'
                : 'Start the gateway to automatically send queued OTP SMS codes using this phone\'s SIM.',
            style: const TextStyle(
              color: Color(0xFFCBD5E1),
              fontSize: 13,
              height: 1.4,
            ),
          ),
          if (_state.lastError != null && _state.lastError!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFDC2626).withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: const Color(0xFFFCA5A5).withValues(alpha: 0.5),
                ),
              ),
              child: Text(
                'Last error: ${_state.lastError}',
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              _statBox('Sent', '${_state.sessionSentCount}', const Color(0xFF34D399)),
              const SizedBox(width: 10),
              _statBox('Failed', '${_state.sessionFailedCount}', const Color(0xFFFCA5A5)),
              const SizedBox(width: 10),
              _statBox('Last Poll', _state.lastPollAt ?? '--', Colors.white),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _isBusy ? null : _handleToggleGateway,
              style: FilledButton.styleFrom(
                backgroundColor:
                    running ? const Color(0xFFDC2626) : const Color(0xFF14B8A6),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: Icon(
                running ? Icons.stop_circle_rounded : Icons.play_arrow_rounded,
              ),
              label: Text(
                running ? 'Stop SMS Gateway' : 'Start SMS Gateway',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statBox(String label, String value, Color valueColor) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(
                color: Color(0xFFCBD5E1),
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: valueColor,
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPermissionsCard() {
    return _SectionCard(
      title: '1. Phone Permissions & Background Health',
      subtitle: 'Required so Android allows sending SMS while the screen is off.',
      icon: Icons.verified_user_rounded,
      child: Column(
        children: [
          _permissionTile(
            label: 'Send SMS Permission (Required)',
            granted: _permissions.sendSms,
          ),
          _permissionTile(
            label: 'Read SIM Cards (Dual-SIM / DITO Selector)',
            granted: _permissions.readPhoneState,
          ),
          _permissionTile(
            label: 'Notifications (Keep Background Service Alive)',
            granted: _permissions.postNotifications,
          ),
          _permissionTile(
            label: 'Battery Unrestricted (Recommended for 24/7)',
            granted: _permissions.batteryUnrestricted,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _requestPermissions,
                  icon: const Icon(Icons.security_rounded, size: 18),
                  label: const Text('Grant Permissions'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () =>
                      widget.bridge.openBatteryOptimizationSettings(),
                  icon: const Icon(Icons.battery_saver_rounded, size: 18),
                  label: const Text('Battery Mode'),
                ),
              ),
            ],
          ),
          if (!_permissions.sendSms) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Android 13/14/15 Sideload Tip:',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF92400E),
                    ),
                  ),
                  const SizedBox(height: 3),
                  const Text(
                    'If SMS permission is grayed out ("Restricted setting"), tap Open App Info -> tap ⋮ (top-right) -> Allow restricted settings, then grant SMS.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF78350F),
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextButton.icon(
                    onPressed: () => widget.bridge.openAppDetailsSettings(),
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.settings_applications_rounded, size: 16),
                    label: const Text('Open App Info'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _permissionTile({required String label, required bool granted}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            granted ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
            size: 18,
            color: granted ? const Color(0xFF15803D) : const Color(0xFFD97706),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 13, color: Color(0xFF334155)),
            ),
          ),
          Text(
            granted ? 'OK' : 'Needed',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color:
                  granted ? const Color(0xFF15803D) : const Color(0xFFD97706),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSimSelectorCard() {
    return _SectionCard(
      title: '2. Select Sender SIM Card (DITO)',
      subtitle: 'Choose the SIM card with your Unli All-Net Text promo.',
      icon: Icons.sim_card_rounded,
      trailing: TextButton(
        onPressed: _refreshPermissionsAndSims,
        child: const Text('Refresh'),
      ),
      child: RadioGroup<int>(
        groupValue: _selectedSubId,
        onChanged: (val) {
          if (val == null) return;
          if (val == -1) {
            setState(() {
              _selectedSubId = -1;
              _selectedSimLabel = 'Default SIM';
            });
          } else {
            final match = _sims.where((s) => s.subscriptionId == val).toList();
            setState(() {
              _selectedSubId = val;
              _selectedSimLabel =
                  match.isNotEmpty ? match.first.label : 'SIM $val';
            });
          }
          _persistConfig();
        },
        child: Column(
          children: [
            const RadioListTile<int>(
              value: -1,
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                'Phone Default SMS SIM',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
              ),
              subtitle: Text(
                'Uses whichever SIM is set as default in Android Settings',
                style: TextStyle(fontSize: 12),
              ),
            ),
            for (final sim in _sims)
              RadioListTile<int>(
                value: sim.subscriptionId,
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Row(
                  children: [
                    Flexible(
                      child: Text(
                        sim.label,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                    ),
                    if (sim.isDito) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFECFDF5),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: const Color(0xFFA7F3D0)),
                        ),
                        child: const Text(
                          'DITO DETECTED',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF065F46),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                subtitle: Text(
                  'Slot ${sim.slotNumber} · Subscription ID: ${sim.subscriptionId}',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            if (_sims.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Grant "Read SIM Cards" permission above to list individual Dual-SIM slots (SIM 1 / SIM 2).',
                  style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildServerSettingsCard() {
    return _SectionCard(
      title: '3. PSARS Server Connection',
      subtitle: 'Must match SMS_GATEWAY_SECRET inside BACKEND-PSARS .env',
      icon: Icons.cloud_sync_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _baseUrlController,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Backend API Base URL',
              hintText: 'https://psar.site/api',
              prefixIcon: Icon(Icons.link_rounded),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              ActionChip(
                label: const Text('Production (psar.site)'),
                onPressed: () {
                  setState(() {
                    _baseUrlController.text = 'https://psar.site/api';
                  });
                },
              ),
              ActionChip(
                label: const Text('Local LAN Example'),
                onPressed: () {
                  setState(() {
                    _baseUrlController.text = 'http://192.168.1.5:8000/api';
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _secretController,
            obscureText: _obscureSecret,
            decoration: InputDecoration(
              labelText: 'Gateway Secret Key (SMS_GATEWAY_SECRET)',
              hintText: 'Paste the exact secret from .env',
              prefixIcon: const Icon(Icons.key_rounded),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscureSecret
                      ? Icons.visibility_off_rounded
                      : Icons.visibility_rounded,
                ),
                onPressed: () =>
                    setState(() => _obscureSecret = !_obscureSecret),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _deviceNameController,
            decoration: const InputDecoration(
              labelText: 'Gateway Device Name',
              hintText: 'e.g., DITO-Gateway-Phone',
              prefixIcon: Icon(Icons.phone_android_rounded),
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Poll Interval',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color(0xFF334155),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [2, 3, 5, 10].map((sec) {
              final selected = _pollIntervalSeconds == sec;
              return ChoiceChip(
                label: Text('${sec}s'),
                selected: selected,
                onSelected: (_) {
                  setState(() => _pollIntervalSeconds = sec);
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Auto-start Gateway after phone reboot',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
            subtitle: const Text(
              'Useful if leaving a spare DITO phone plugged in 24/7',
              style: TextStyle(fontSize: 12),
            ),
            value: _autoStartOnBoot,
            onChanged: (v) => setState(() => _autoStartOnBoot = v),
          ),
          if (_lastPing != null) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _lastPing!.ok
                    ? const Color(0xFFECFDF5)
                    : const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _lastPing!.ok
                      ? const Color(0xFFA7F3D0)
                      : const Color(0xFFFECACA),
                ),
              ),
              child: Text(
                _lastPing!.ok
                    ? '${_lastPing!.message} Driver: ${_lastPing!.driver} · Pending: ${_lastPing!.pending} · Sent today: ${_lastPing!.sentToday}'
                    : _lastPing!.message,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _lastPing!.ok
                      ? const Color(0xFF065F46)
                      : const Color(0xFFB42318),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _isBusy ? null : _handleSaveSettings,
                  icon: const Icon(Icons.save_rounded, size: 18),
                  label: const Text('Save Settings'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isTestingPing ? null : _handleTestConnection,
                  icon: _isTestingPing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_tethering_rounded, size: 18),
                  label: const Text('Test Ping'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTestSmsCard() {
    return _SectionCard(
      title: '4. Send Test SMS (Any PH SIM)',
      subtitle:
          'Verify delivery to Globe, TM, Smart, TNT, Sun, or DITO numbers.',
      icon: Icons.send_to_mobile_rounded,
      child: Column(
        children: [
          TextField(
            controller: _testPhoneController,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'Recipient PH Mobile Number',
              hintText: '09171234567 or +639171234567',
              prefixIcon: Icon(Icons.phone_rounded),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _isSendingTest ? null : _handleQueueTestViaServer,
                  icon: const Icon(Icons.cloud_upload_rounded, size: 18),
                  label: const Text('Test via Server'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isSendingTest ? null : _handleDirectSimTest,
                  icon: const Icon(Icons.sim_card_alert_rounded, size: 18),
                  label: const Text('Direct SIM Test'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLogsCard() {
    return _SectionCard(
      title: '5. Live Activity & Outbox',
      subtitle: 'Track website forgot-password SMS OTPs in real time.',
      icon: Icons.receipt_long_rounded,
      trailing: _logTabIndex == 0
          ? TextButton(
              onPressed: () => widget.bridge.clearLogs(),
              child: const Text('Clear'),
            )
          : TextButton(
              onPressed: _isLoadingOutbox ? null : _loadServerOutbox,
              child: const Text('Refresh'),
            ),
      child: Column(
        children: [
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('Device Log')),
              ButtonSegment(value: 1, label: Text('Server Outbox')),
            ],
            selected: {_logTabIndex},
            onSelectionChanged: (set) {
              final next = set.first;
              setState(() => _logTabIndex = next);
              if (next == 1) {
                _loadServerOutbox();
              }
            },
          ),
          const SizedBox(height: 12),
          if (_logTabIndex == 0) _buildDeviceLogsList() else _buildServerQueueList(),
        ],
      ),
    );
  }

  Widget _buildDeviceLogsList() {
    if (_state.logs.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Text(
          'No activity yet. Start the gateway or send a test SMS to see logs here.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
        ),
      );
    }

    return Column(
      children: _state.logs.take(25).map((entry) {
        final color = switch (entry.level) {
          'success' => const Color(0xFF15803D),
          'error' => const Color(0xFFB42318),
          _ => const Color(0xFF0F766E),
        };
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      entry.title,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                        color: color,
                      ),
                    ),
                  ),
                  Text(
                    entry.time,
                    style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                  ),
                ],
              ),
              if (entry.detail.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  entry.detail,
                  style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
                ),
              ],
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildServerQueueList() {
    if (_isLoadingOutbox) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    if (_serverOutbox.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Text(
          'No SMS records loaded yet. Tap Refresh after configuring your server secret.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
        ),
      );
    }

    return Column(
      children: _serverOutbox.map((item) {
        final badgeBg = switch (item.status) {
          'sent' => const Color(0xFFECFDF5),
          'failed' => const Color(0xFFFEF2F2),
          'processing' => const Color(0xFFEFF6FF),
          _ => const Color(0xFFFFFBEB),
        };
        final badgeFg = switch (item.status) {
          'sent' => const Color(0xFF065F46),
          'failed' => const Color(0xFFB42318),
          'processing' => const Color(0xFF1D4ED8),
          _ => const Color(0xFF92400E),
        };

        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '#${item.id} · ${item.recipient}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      item.status.toUpperCase(),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: badgeFg,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                item.message,
                style: const TextStyle(fontSize: 12, color: Color(0xFF334155)),
              ),
              if (item.errorMessage != null && item.errorMessage!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Error: ${item.errorMessage}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFFB42318),
                  ),
                ),
              ],
            ],
          ),
        );
      }).toList(),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.child,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F766E).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: const Color(0xFF0F766E), size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    );
  }
}
