import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:psars_sms_code_app/main.dart';
import 'package:psars_sms_code_app/services/gateway_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(GatewayBridge.methodChannel, (call) async {
      switch (call.method) {
        case 'getConfig':
          return {
            'baseUrl': 'https://psar.site/api',
            'secretKey': 'demo-secret',
            'simSubscriptionId': 1,
            'simLabel': 'SIM 1 · DITO',
            'pollIntervalSeconds': 3,
            'autoStartOnBoot': false,
            'deviceName': 'Test DITO Phone',
          };
        case 'getPermissionsStatus':
          return {
            'sendSms': true,
            'readPhoneState': true,
            'postNotifications': true,
            'batteryUnrestricted': true,
          };
        case 'getAvailableSims':
          return [
            {
              'subscriptionId': 1,
              'slotNumber': 1,
              'carrierName': 'DITO',
              'label': 'SIM 1 · DITO',
              'isDito': true,
            },
          ];
        case 'getGatewayState':
          return {
            'isRunning': false,
            'lastPollAt': null,
            'lastError': null,
            'sessionSentCount': 0,
            'sessionFailedCount': 0,
            'activeSimLabel': 'SIM 1 · DITO',
            'logs': <Map<String, Object>>[],
          };
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(GatewayBridge.methodChannel, null);
  });

  test('normalizes Philippine mobile numbers into E.164', () {
    expect(GatewayBridge.normalizePhilippineNumber('09912345678'), '+639912345678');
    expect(GatewayBridge.normalizePhilippineNumber('9912345678'), '+639912345678');
    expect(GatewayBridge.normalizePhilippineNumber('639912345678'), '+639912345678');
    expect(GatewayBridge.normalizePhilippineNumber('+63 991-234-5678'), '+639912345678');
    expect(GatewayBridge.normalizePhilippineNumber('12345'), isNull);
  });

  testWidgets('renders PSARS SMS Gateway dashboard and detects DITO SIM', (tester) async {
    await tester.pumpWidget(const PsarsSmsGatewayApp());
    await tester.pumpAndSettle();

    expect(find.text('PSARS SMS Gateway'), findsOneWidget);
    expect(find.text('Start SMS Gateway'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('DITO DETECTED'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('DITO DETECTED'), findsOneWidget);
    expect(find.text('SIM 1 · DITO'), findsWidgets);
  });
}
