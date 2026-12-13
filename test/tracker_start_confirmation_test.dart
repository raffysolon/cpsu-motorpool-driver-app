import 'dart:async';
import 'dart:convert';

import 'package:cpsumotorpooldriverapp/pages/dashboard.dart';
import 'package:cpsumotorpooldriverapp/services/api_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _email = 'tracker-check@example.test';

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
  setUp(() {
    final scope = ApiConfig.storageNamespace;
    FlutterSecureStorage.setMockInitialValues({
      '$scope:auth_token': 'tracker-check-fixture',
      '$scope:role': 'driver',
      '$scope:email': _email,
    });
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('online start requires a fresh check and submits once', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(440, 1100);
    addTearDown(tester.view.reset);
    final row = <String, dynamic>{
      'id': 4,
      'origin': 'San Carlos',
      'destination': 'Calatrava',
      'status': 'approved',
      'effective_status': 'scheduled',
      'scheduled_departure': DateTime.now().toUtc().toIso8601String(),
      'movements': [
        {'movement_no': 1, 'status': 'scheduled'},
      ],
    };
    final receipt = Completer<http.Response>();
    var submissions = 0;
    final start = find.widgetWithText(ElevatedButton, 'Start Trip');
    await http.runWithClient(
      () async {
        await tester.pumpWidget(const MaterialApp(home: DriverDashboard()));
        await tester.pumpAndSettle();
        await _openStart(tester, start);
        await tester.tap(_confirm, warnIfMissed: false);
        expect(submissions, 0);
        await tester.tap(_checkbox);
        await tester.pump();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(submissions, 0);

        await _openStart(tester, start);
        await tester.tap(_checkbox);
        await tester.pump();
        final confirm = tester.widget<FilledButton>(_confirm).onPressed!;
        confirm();
        confirm();
        await tester.pumpAndSettle();
        expect(submissions, 1);

        await tester.tap(start);
        await tester.pumpAndSettle();
        expect(_confirm, findsNothing);
        expect(submissions, 1);
        row['status'] = 'active';
        row['effective_status'] = 'active';
        row['movements'] = [
          {'movement_no': 1, 'status': 'active'},
        ];
        receipt.complete(_json({'trip': row}));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpWidget(const SizedBox.shrink());
      },
      () => MockClient((request) async {
        if (request.method == 'POST') {
          expect(request.url.path, '/api/trips/4/start');
          expect(request.body, isEmpty);
          submissions++;
          return receipt.future;
        }
        return switch (request.url.pathSegments.last) {
          'my-trips' => _json([row]),
          'notifications' => _json([]),
          'user' => _json({'email': _email, 'role': 'driver'}),
          _ => http.Response('{}', 404),
        };
      }),
    );
  });
}
