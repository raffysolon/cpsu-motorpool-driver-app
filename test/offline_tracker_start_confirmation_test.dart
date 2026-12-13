import 'dart:convert';

import 'package:cpsumotorpooldriverapp/pages/offline_trips_page.dart';
import 'package:cpsumotorpooldriverapp/services/api_config.dart';
import 'package:cpsumotorpooldriverapp/services/offline_trips.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _email = 'tracker-check@example.test';
const _passphrase = 'fixture offline passphrase';

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);

final _confirm = find.widgetWithText(FilledButton, 'Confirm & Start Trip');
final _checkbox = find.byType(CheckboxListTile);

Future<void> _openStart(WidgetTester tester, Finder start) async {
  await tester.ensureVisible(start);
  await tester.tap(start);
  await tester.pumpAndSettle();
  expect(tester.widget<CheckboxListTile>(_checkbox).value, isFalse);
  expect(tester.widget<FilledButton>(_confirm).onPressed, isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    final scope = ApiConfig.storageNamespace;
    FlutterSecureStorage.setMockInitialValues({
      '$scope:auth_token': 'tracker-check-fixture',
      '$scope:role': 'driver',
      '$scope:email': _email,
    });
    SharedPreferences.setMockInitialValues({});
  });

  group('offline start', () {
    final service = OfflineTrips.instance;
    late DateTime now;
    setUp(() async {
      now = DateTime.now().toUtc();
      await http.runWithClient(
        () => service.enroll(_passphrase),
        () => MockClient(
          (_) async => _json({
            'driver_id': 17,
            'issued_at': now.toIso8601String(),
            'expires_at': now.add(const Duration(hours: 1)).toIso8601String(),
            'trips': [
              {
                'id': 31,
                'vehicle_id': 10,
                'status': 'approved',
                'origin': 'San Carlos',
                'destination': 'Calatrava',
                'scheduled_departure': now.toIso8601String(),
                'offline_grant': 'fixture grant',
              },
            ],
          }),
        ),
      );
      service.lock();
    });

    testWidgets('confirmation records one normal outbound start', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1000);
      addTearDown(tester.view.reset);
      var uploads = 0;
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            const MaterialApp(home: OfflineTripsPage(initiallyOffline: true)),
          );
          await tester.enterText(find.byType(TextField), _passphrase);
          await tester.tap(find.text('Unlock trips'));
          final start = find.widgetWithText(OutlinedButton, 'Start Trip');
          for (
            var attempt = 0;
            attempt < 20 && start.evaluate().isEmpty;
            attempt++
          ) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 100)),
            );
            await tester.pump();
          }
          expect(start, findsOneWidget);
          await _openStart(tester, start);
          await tester.tap(_checkbox);
          await tester.pump();
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          expect(find.text('0 trip actions awaiting sync'), findsOneWidget);

          await _openStart(tester, start);
          await tester.tap(_checkbox);
          await tester.pump();
          final confirm = tester.widget<FilledButton>(_confirm).onPressed!;
          confirm();
          confirm();
          await tester.pumpAndSettle();
          var queue = offlineRows((await service.view(_email))['queue']);
          for (var attempt = 0; attempt < 30 && queue.isEmpty; attempt++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 100)),
            );
            await tester.pump(const Duration(milliseconds: 400));
            queue = offlineRows((await service.view(_email))['queue']);
          }
          expect(queue, hasLength(1));
          final action = queue.single;
          expect(action['trip_id'], 31);
          expect(action['sequence'], 1);
          expect(action['status'], 'pending');
          expect(
            DateTime.parse(action['occurred_at'] as String).isBefore(now),
            isFalse,
          );
          expect(uploads, 0);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        () => MockClient((request) async {
          if (request.method == 'POST') uploads++;
          throw http.ClientException('Offline fixture');
        }),
      );
    });
  });
}
