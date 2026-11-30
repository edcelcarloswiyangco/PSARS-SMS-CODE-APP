import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

class GatewayConfigModel {
  const GatewayConfigModel({
    required this.baseUrl,
    required this.secretKey,
    required this.simSubscriptionId,
    required this.simLabel,
    required this.pollIntervalSeconds,
    required this.autoStartOnBoot,
    required this.deviceName,
  });

  final String baseUrl;
  final String secretKey;
  final int simSubscriptionId;
  final String simLabel;
  final int pollIntervalSeconds;
  final bool autoStartOnBoot;
  final String deviceName;

  factory GatewayConfigModel.fromMap(Map<Object?, Object?> map) {
    return GatewayConfigModel(
      baseUrl: (map['baseUrl'] as String?) ?? 'https://psar.site/api',
      secretKey: (map['secretKey'] as String?) ?? '',
      simSubscriptionId: (map['simSubscriptionId'] as num?)?.toInt() ?? -1,
      simLabel: (map['simLabel'] as String?) ?? 'Default SIM',
      pollIntervalSeconds: (map['pollIntervalSeconds'] as num?)?.toInt() ?? 3,
      autoStartOnBoot: (map['autoStartOnBoot'] as bool?) ?? false,
      deviceName: (map['deviceName'] as String?) ?? 'Android Gateway',
    );
  }

  Map<String, dynamic> toMap() => {
        'baseUrl': baseUrl,
        'secretKey': secretKey,
        'simSubscriptionId': simSubscriptionId,
        'simLabel': simLabel,
        'pollIntervalSeconds': pollIntervalSeconds,
        'autoStartOnBoot': autoStartOnBoot,
        'deviceName': deviceName,
      };
}

class PermissionsStatusModel {
  const PermissionsStatusModel({
    required this.sendSms,
    required this.readPhoneState,
    required this.postNotifications,
    required this.batteryUnrestricted,
  });

  final bool sendSms;
  final bool readPhoneState;
  final bool postNotifications;
  final bool batteryUnrestricted;

  bool get allCriticalGranted => sendSms && postNotifications;

  factory PermissionsStatusModel.fromMap(Map<Object?, Object?> map) {
    return PermissionsStatusModel(
      sendSms: (map['sendSms'] as bool?) ?? false,
      readPhoneState: (map['readPhoneState'] as bool?) ?? false,
      postNotifications: (map['postNotifications'] as bool?) ?? false,
      batteryUnrestricted: (map['batteryUnrestricted'] as bool?) ?? false,
    );
  }
}

class SimCardInfo {
  const SimCardInfo({
    required this.subscriptionId,
    required this.slotNumber,
    required this.carrierName,
    required this.label,
    required this.isDito,
  });

  final int subscriptionId;
  final int slotNumber;
  final String carrierName;
  final String label;
  final bool isDito;

  factory SimCardInfo.fromMap(Map<Object?, Object?> map) {
    return SimCardInfo(
      subscriptionId: (map['subscriptionId'] as num?)?.toInt() ?? -1,
      slotNumber: (map['slotNumber'] as num?)?.toInt() ?? 1,
      carrierName: (map['carrierName'] as String?) ?? 'Unknown Carrier',
      label: (map['label'] as String?) ?? 'SIM',
      isDito: (map['isDito'] as bool?) ?? false,
    );
  }
}

class GatewayLogEntry {
  const GatewayLogEntry({
    required this.time,
    required this.level,
    required this.title,
    required this.detail,
  });

  final String time;
  final String level;
  final String title;
  final String detail;

  factory GatewayLogEntry.fromMap(Map<Object?, Object?> map) {
    return GatewayLogEntry(
      time: (map['time'] as String?) ?? '',
      level: (map['level'] as String?) ?? 'info',
      title: (map['title'] as String?) ?? '',
      detail: (map['detail'] as String?) ?? '',
    );
  }
}

class GatewayStateModel {
  const GatewayStateModel({
    required this.isRunning,
    required this.lastPollAt,
    required this.lastError,
    required this.sessionSentCount,
    required this.sessionFailedCount,
    required this.activeSimLabel,
    required this.logs,
  });

  final bool isRunning;
  final String? lastPollAt;
  final String? lastError;
  final int sessionSentCount;
  final int sessionFailedCount;
  final String activeSimLabel;
  final List<GatewayLogEntry> logs;

  factory GatewayStateModel.initial() => const GatewayStateModel(
        isRunning: false,
        lastPollAt: null,
        lastError: null,
        sessionSentCount: 0,
        sessionFailedCount: 0,
        activeSimLabel: 'Default SIM',
        logs: [],
      );

  factory GatewayStateModel.fromMap(Map<Object?, Object?> map) {
    final rawLogs = (map['logs'] as List<Object?>?) ?? const [];
    return GatewayStateModel(
      isRunning: (map['isRunning'] as bool?) ?? false,
      lastPollAt: map['lastPollAt'] as String?,
      lastError: map['lastError'] as String?,
      sessionSentCount: (map['sessionSentCount'] as num?)?.toInt() ?? 0,
      sessionFailedCount: (map['sessionFailedCount'] as num?)?.toInt() ?? 0,
      activeSimLabel: (map['activeSimLabel'] as String?) ?? 'Default SIM',
      logs: rawLogs
          .whereType<Map<Object?, Object?>>()
          .map(GatewayLogEntry.fromMap)
          .toList(),
    );
  }
}

class ServerOutboxItem {
  const ServerOutboxItem({
    required this.id,
    required this.recipient,
    required this.message,
    required this.purpose,
    required this.status,
    required this.attempts,
    this.errorMessage,
    this.simSlot,
    this.sentAt,
    this.createdAt,
  });

  final int id;
  final String recipient;
  final String message;
  final String purpose;
  final String status;
  final int attempts;
  final String? errorMessage;
  final String? simSlot;
  final String? sentAt;
  final String? createdAt;

  factory ServerOutboxItem.fromJson(Map<String, dynamic> json) {
    return ServerOutboxItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      recipient: (json['recipient'] as String?) ?? '',
      message: (json['message'] as String?) ?? '',
      purpose: (json['purpose'] as String?) ?? 'otp',
      status: (json['status'] as String?) ?? 'pending',
      attempts: (json['attempts'] as num?)?.toInt() ?? 0,
      errorMessage: json['error_message'] as String?,
      simSlot: json['sim_slot'] as String?,
      sentAt: json['sent_at'] as String?,
      createdAt: json['created_at'] as String?,
    );
  }
}

class PingResult {
  const PingResult({
    required this.ok,
    required this.message,
    this.driver,
    this.pending = 0,
    this.sentToday = 0,
    this.failedToday = 0,
  });

  final bool ok;
  final String message;
  final String? driver;
  final int pending;
  final int sentToday;
  final int failedToday;
}

class GatewayBridge {
  GatewayBridge({http.Client? httpClient})
      : _httpClient = httpClient ?? http.Client();

  static const MethodChannel methodChannel =
      MethodChannel('site.psar.psars_sms_code_app/gateway');
  static const EventChannel eventChannel =
      EventChannel('site.psar.psars_sms_code_app/events');

  final http.Client _httpClient;

  Stream<GatewayStateModel> watchState() {
    return eventChannel.receiveBroadcastStream().map((event) {
      if (event is Map<Object?, Object?>) {
        return GatewayStateModel.fromMap(event);
      }
      return GatewayStateModel.initial();
    });
  }

  Future<GatewayConfigModel> getConfig() async {
    final result = await methodChannel.invokeMethod<Map<Object?, Object?>>('getConfig');
    if (result == null) {
      return const GatewayConfigModel(
        baseUrl: 'https://psar.site/api',
        secretKey: '',
        simSubscriptionId: -1,
        simLabel: 'Default SIM',
        pollIntervalSeconds: 3,
        autoStartOnBoot: false,
        deviceName: 'Android Gateway',
      );
    }
    return GatewayConfigModel.fromMap(result);
  }

  Future<GatewayConfigModel> saveConfig(GatewayConfigModel config) async {
    final result = await methodChannel.invokeMethod<Map<Object?, Object?>>(
      'saveConfig',
      config.toMap(),
    );
    return result != null ? GatewayConfigModel.fromMap(result) : config;
  }

  Future<PermissionsStatusModel> getPermissionsStatus() async {
    final result = await methodChannel
        .invokeMethod<Map<Object?, Object?>>('getPermissionsStatus');
    return result != null
        ? PermissionsStatusModel.fromMap(result)
        : const PermissionsStatusModel(
            sendSms: false,
            readPhoneState: false,
            postNotifications: false,
            batteryUnrestricted: false,
          );
  }

  Future<PermissionsStatusModel> requestPermissions() async {
    final result = await methodChannel
        .invokeMethod<Map<Object?, Object?>>('requestPermissions');
    return result != null
        ? PermissionsStatusModel.fromMap(result)
        : const PermissionsStatusModel(
            sendSms: false,
            readPhoneState: false,
            postNotifications: false,
            batteryUnrestricted: false,
          );
  }

  Future<void> openBatteryOptimizationSettings() async {
    await methodChannel.invokeMethod<void>('openBatteryOptimizationSettings');
  }

  Future<void> openAppDetailsSettings() async {
    await methodChannel.invokeMethod<void>('openAppDetailsSettings');
  }

  Future<List<SimCardInfo>> getAvailableSims() async {
    final raw = await methodChannel.invokeMethod<List<Object?>>('getAvailableSims');
    if (raw == null) return const [];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(SimCardInfo.fromMap)
        .toList();
  }

  Future<GatewayStateModel> getGatewayState() async {
    final result = await methodChannel
        .invokeMethod<Map<Object?, Object?>>('getGatewayState');
    return result != null
        ? GatewayStateModel.fromMap(result)
        : GatewayStateModel.initial();
  }

  Future<void> clearLogs() async {
    await methodChannel.invokeMethod<void>('clearLogs');
  }

  Future<void> startGateway() async {
    await methodChannel.invokeMethod<void>('startGateway');
  }

  Future<void> stopGateway() async {
    await methodChannel.invokeMethod<void>('stopGateway');
  }

  Future<({bool success, String? error})> sendDirectTestSms({
    required String phone,
    required String message,
    required int subscriptionId,
  }) async {
    final result = await methodChannel.invokeMethod<Map<Object?, Object?>>(
      'sendDirectTestSms',
      {
        'phone': phone,
        'message': message,
        'subscriptionId': subscriptionId,
      },
    );
    final ok = (result?['success'] as bool?) ?? false;
    final error = result?['error'] as String?;
    return (success: ok, error: error);
  }

  static String normalizeBaseUrl(String raw) {
    final trimmed = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return 'https://psar.site/api';
    final withScheme = trimmed.contains('://') ? trimmed : 'https://$trimmed';
    return withScheme.endsWith('/api') ? withScheme : '$withScheme/api';
  }

  static String? normalizePhilippineNumber(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D+'), '');
    if (digits.length == 11 && digits.startsWith('09')) {
      return '+63${digits.substring(1)}';
    }
    if (digits.length == 10 && digits.startsWith('9')) {
      return '+63$digits';
    }
    if (digits.length == 12 && digits.startsWith('639')) {
      return '+$digits';
    }
    return null;
  }

  Future<PingResult> pingServer({
    required String baseUrl,
    required String secretKey,
    required String deviceName,
    required String simLabel,
  }) async {
    final cleanBase = normalizeBaseUrl(baseUrl);
    try {
      final response = await _httpClient
          .get(
            Uri.parse('$cleanBase/sms-gateway/ping'),
            headers: {
              'Accept': 'application/json',
              'X-SMS-Gateway-Key': secretKey.trim(),
              'X-SMS-Gateway-Device': deviceName,
              'X-SMS-Gateway-Sim': simLabel,
            },
          )
          .timeout(const Duration(seconds: 12));

      final decoded = _tryDecodeJson(response.body);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final stats = (decoded?['stats'] as Map<String, dynamic>?) ?? const {};
        return PingResult(
          ok: true,
          message: 'Connected to PSARS server!',
          driver: decoded?['driver'] as String?,
          pending: (stats['pending'] as num?)?.toInt() ?? 0,
          sentToday: (stats['sent_today'] as num?)?.toInt() ?? 0,
          failedToday: (stats['failed_today'] as num?)?.toInt() ?? 0,
        );
      }

      final err = (decoded?['message'] as String?) ??
          'Server returned HTTP ${response.statusCode}';
      return PingResult(ok: false, message: err);
    } catch (e) {
      return PingResult(
        ok: false,
        message: 'Connection failed: $e',
      );
    }
  }

  Future<List<ServerOutboxItem>> fetchRecentQueue({
    required String baseUrl,
    required String secretKey,
  }) async {
    final cleanBase = normalizeBaseUrl(baseUrl);
    final response = await _httpClient
        .get(
          Uri.parse('$cleanBase/sms-gateway/recent?limit=30'),
          headers: {
            'Accept': 'application/json',
            'X-SMS-Gateway-Key': secretKey.trim(),
          },
        )
        .timeout(const Duration(seconds: 12));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final decoded = _tryDecodeJson(response.body);
      throw Exception(
        (decoded?['message'] as String?) ??
            'Failed to load queue (HTTP ${response.statusCode})',
      );
    }

    final decoded = _tryDecodeJson(response.body);
    final items = (decoded?['messages'] as List<dynamic>?) ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(ServerOutboxItem.fromJson)
        .toList();
  }

  Future<({bool ok, String message})> enqueueServerTestSms({
    required String baseUrl,
    required String secretKey,
    required String recipient,
    required String deviceName,
  }) async {
    final cleanBase = normalizeBaseUrl(baseUrl);
    try {
      final response = await _httpClient
          .post(
            Uri.parse('$cleanBase/sms-gateway/test'),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'X-SMS-Gateway-Key': secretKey.trim(),
              'X-SMS-Gateway-Device': deviceName,
            },
            body: jsonEncode({
              'recipient': recipient,
            }),
          )
          .timeout(const Duration(seconds: 12));

      final decoded = _tryDecodeJson(response.body);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return (
          ok: true,
          message: (decoded?['message'] as String?) ??
              'Test SMS queued! Your gateway phone will send it shortly.',
        );
      }

      return (
        ok: false,
        message: (decoded?['message'] as String?) ??
            'Failed to queue test SMS (HTTP ${response.statusCode})',
      );
    } catch (e) {
      return (ok: false, message: 'Network error: $e');
    }
  }

  Map<String, dynamic>? _tryDecodeJson(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } catch (_) {}
    return null;
  }
}
