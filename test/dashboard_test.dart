import 'dart:convert';

import 'package:cpsumotorpooldriverapp/services/api_config.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cpsumotorpooldriverapp/pages/dashboard.dart';
import 'package:cpsumotorpooldriverapp/pages/loginpage.dart';
import 'package:cpsumotorpooldriverapp/pages/offline_trips_page.dart';

void main() {
  testWidgets('mobile login opens the dashboard and Offline Trips opens on tap', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(440, 1100);
    addTearDown(tester.view.reset);

    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          MaterialApp(
            home: const LoginPage(),
            routes: {'/dashboard': (_) => const DriverDashboard()},
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField).first,
          'driver@example.test',
        );
        await tester.enterText(
          find.byType(TextField).last,
          'Fixture-password123!',
        );
        final login = find.widgetWithText(ElevatedButton, 'Log in');
        await tester.ensureVisible(login);
        await tester.tap(login);
        await tester.pumpAndSettle();

        expect(find.byType(DriverDashboard), findsOneWidget);
        expect(find.byType(OfflineTripsPage), findsNothing);
        await tester.tap(find.byTooltip('Offline Trips'));
        await tester.pumpAndSettle();
        expect(find.byType(OfflineTripsPage), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      () => MockClient((request) async {
        return switch (request.url.pathSegments.last) {
          'login' => http.Response(
            '{"token":"driver-fixture","role":"driver","name":"Driver Fixture"}',
            200,
          ),
          'user' => http.Response(
            '{"name":"Driver Fixture","email":"driver@example.test","role":"driver"}',
            200,
          ),
          'my-trips' || 'notifications' => http.Response('[]', 200),
          _ => http.Response('{}', 404),
        };
      }),
    );
  });

  testWidgets('dashboard shows trip buttons without the active trips tile', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: DriverDashboard()));

    expect(find.text('Create Trip Ticket'), findsNothing);
    expect(find.text('My Trips'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Scheduled Trips'), findsOneWidget);
    expect(find.text('Active Trips'), findsNothing);
  });
  testWidgets(
    'dashboard refreshes an ongoing trip and removes the card details on completion',
    (tester) async {
      final scope = ApiConfig.storageNamespace;
      FlutterSecureStorage.setMockInitialValues({
        '$scope:auth_token': 'dashboard fixture',
        '$scope:email': 'driver@example.test',
        '$scope:role': 'driver',
      });
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(440, 1100);
      addTearDown(tester.view.reset);
      final row = <String, dynamic>{
        'id': 4,
        'origin': 'San Carlos',
        'destination': 'Calatrava',
        'status': 'approved',
        'effective_status': 'scheduled',
        'scheduled_departure': DateTime.now()
            .toUtc()
            .add(const Duration(days: 2))
            .toIso8601String(),
        'movements': [
          {'movement_no': 1, 'status': 'scheduled'},
        ],
      };
      final client = MockClient((request) async {
        if (request.url.path.endsWith('my-trips')) {
          return http.Response(jsonEncode([row]), 200);
        }
        if (request.url.path.endsWith('notifications')) {
          return http.Response('[]', 200);
        }
        return http.Response('{}', 404);
      });
      await http.runWithClient(() async {
        await tester.pumpWidget(const MaterialApp(home: DriverDashboard()));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('SCHEDULED'), findsOneWidget);
        expect(find.text('APPROVED'), findsOneWidget);
        expect(find.text('IN PROGRESS'), findsNothing);
        final scheduledCard = find.widgetWithText(
          ElevatedButton,
          'Scheduled Trips',
        );
        final count = find.descendant(
          of: scheduledCard,
          matching: find.text('1'),
        );
        final cardIcon = find.descendant(
          of: scheduledCard,
          matching: find.byIcon(Icons.schedule_outlined),
        );
        expect(
          tester.getRect(count).bottom,
          lessThan(tester.getRect(cardIcon).top),
        );
        expect(
          tester.getCenter(count).dx,
          greaterThan(tester.getCenter(cardIcon).dx),
        );
        final start = find.widgetWithText(ElevatedButton, 'Start Trip');
        expect(tester.widget<ElevatedButton>(start).onPressed, isNull);
        row['status'] = 'active';
        row['effective_status'] = 'active';
        row['movements'] = [
          {'movement_no': 1, 'status': 'active'},
        ];
        await tester.pump(const Duration(seconds: 15));
        await tester.pump();
        expect(find.text('IN PROGRESS'), findsWidgets);
        expect(find.text('SCHEDULED'), findsNothing);
        expect(find.widgetWithText(ElevatedButton, 'End Trip'), findsOneWidget);
        row['status'] = 'completed';
        row['effective_status'] = 'completed';
        row['movements'] = [
          {'movement_no': 1, 'status': 'completed'},
          {'movement_no': 2, 'status': 'completed'},
        ];
        await tester.pump(const Duration(seconds: 15));
        await tester.pump();
        expect(find.text('No active trips right now'), findsOneWidget);
        expect(find.text('COMPLETED'), findsNothing);
        expect(find.widgetWithText(ElevatedButton, 'End Trip'), findsNothing);
        final history = find.widgetWithText(ElevatedButton, 'History');
        expect(
          find.descendant(of: history, matching: find.text('1')),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }, () => client);
    },
  );
}
