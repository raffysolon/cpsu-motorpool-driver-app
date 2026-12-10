import 'dart:convert';

import 'package:cpsumotorpooldriverapp/pages/History.dart';
import 'package:cpsumotorpooldriverapp/services/api_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const trip = {
  'id': 42,
  'origin': 'San Carlos',
  'destination': 'Kabankalan',
  'vehicle': {'name': 'Honda Civic', 'plate_no': 'ABC 1234'},
  'purpose': 'Campus meeting',
  'source': 'admin',
  'scheduled_departure': '2026-12-09 08:00:00',
  'return_scheduled_departure': '2026-12-09 15:00:00',
  'passengers': [
    {'name': 'Casey Santos', 'designation': 'Faculty'},
    {'name': 'Jamie Cruz'},
  ],
  'movements': [
    {
      'movement_no': 1,
      'origin': 'San Carlos',
      'destination': 'Kabankalan',
      'actual_departure_at': '2026-12-09T00:02:00Z',
      'actual_arrival_at': '2026-12-09T03:00:00Z',
    },
    {
      'movement_no': 2,
      'origin': 'Kabankalan',
      'destination': 'San Carlos',
      'actual_departure_at': '2026-12-09T07:10:00Z',
      'actual_arrival_at': '2026-12-09T10:00:00Z',
    },
  ],
};

void main() {
  setUp(() {
    final scope = ApiConfig.storageNamespace;
    FlutterSecureStorage.setMockInitialValues({
      '$scope:auth_token': 'history-fixture',
      '$scope:name': 'Fixture Driver',
    });
  });

  testWidgets('mobile history shows complete details and the GPS route', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 760);
    addTearDown(tester.view.reset);
    var routeRequests = 0;
    await http.runWithClient(
      () async {
        await tester.pumpWidget(const MaterialApp(home: HistoryPage()));
        await tester.pumpAndSettle();
        final search = tester.getRect(find.byType(TextField));
        expect(search.left, 24);
        expect(search.right, 336);
        expect(routeRequests, 0);

        await tester.tap(find.text('View Details'));
        await tester.pumpAndSettle();
        expect(find.text('Trip Details'), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byType(BackButton), findsOneWidget);
        expect(find.text('Trip information'), findsOneWidget);
        expect(find.text('Passengers'), findsOneWidget);
        expect(find.text('Planned schedule'), findsOneWidget);
        expect(find.text('Actual travel'), findsOneWidget);
        expect(find.text('Fixture Driver'), findsOneWidget);
        expect(find.text('Honda Civic · ABC 1234'), findsOneWidget);
        expect(find.text('Campus meeting'), findsOneWidget);
        expect(find.text('Casey Santos · Faculty'), findsOneWidget);
        expect(find.text('Jamie Cruz'), findsOneWidget);
        expect(find.text('Scheduled return departure'), findsOneWidget);
        expect(find.text('Dec 9, 2026 3:00 PM PHT'), findsOneWidget);
        expect(find.text('Kabankalan to San Carlos'), findsOneWidget);
        await tester.ensureVisible(find.text('Actual route'));
        await tester.pumpAndSettle();
        expect(find.byType(FlutterMap), findsOneWidget);
        final route = tester.widget<PolylineLayer>(find.byType(PolylineLayer));
        expect(route.polylines, hasLength(2));
        expect(routeRequests, 1);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.text('View Details'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      () => MockClient((request) async {
        if (request.url.path.endsWith('/my-trips')) {
          expect(request.url.queryParameters['status'], 'completed');
          return http.Response(jsonEncode([trip]), 200);
        }
        expect(request.url.path, '/api/my-trips/42/recorded-route');
        expect(request.headers['Authorization'], 'Bearer history-fixture');
        routeRequests++;
        const live = [
          {'latitude': 10.3, 'longitude': 123.1},
          {'latitude': 10.4, 'longitude': 123.2},
        ];
        const recovered = [
          {'latitude': 10.5, 'longitude': 123.3},
          {'latitude': 10.6, 'longitude': 123.4},
        ];
        return http.Response(
          jsonEncode({
            'legs': [
              {
                'points': [...live, ...recovered],
                'segments': [
                  {'delivery': 'live', 'points': live},
                  {'delivery': 'deferred', 'points': recovered},
                ],
              },
            ],
          }),
          200,
        );
      }),
    );
  });

  testWidgets(
    'an unavailable route can be retried without losing trip details',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 850);
      addTearDown(tester.view.reset);
      var routeRequests = 0;
      await http.runWithClient(
        () async {
          await tester.pumpWidget(const MaterialApp(home: HistoryPage()));
          await tester.pumpAndSettle();
          await tester.tap(find.text('View Details'));
          await tester.pumpAndSettle();
          expect(find.text('Casey Santos · Faculty'), findsOneWidget);
          expect(
            find.text('Unable to load the recorded route.'),
            findsOneWidget,
          );
          final retry = find.widgetWithText(TextButton, 'Retry');
          await tester.ensureVisible(retry);
          await tester.tap(retry);
          await tester.pumpAndSettle();
          expect(
            find.text('No GPS points have been uploaded for this route yet.'),
            findsOneWidget,
          );
          expect(routeRequests, 2);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        () => MockClient((request) async {
          if (request.url.path.endsWith('/my-trips'))
            return http.Response(jsonEncode([trip]), 200);
          return ++routeRequests == 1
              ? http.Response('{}', 404)
              : http.Response('{"legs":[]}', 200);
        }),
      );
    },
  );
}
