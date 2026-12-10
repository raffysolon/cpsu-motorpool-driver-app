import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../services/trip_service.dart';
import '../theme/app_theme.dart';

class RecordedTripRoute extends StatefulWidget {
  const RecordedTripRoute({super.key, required this.tripId});

  final String tripId;

  @override
  State<RecordedTripRoute> createState() => _RecordedTripRouteState();
}

class _RecordedTripRouteState extends State<RecordedTripRoute> {
  late Future<List<Map<String, dynamic>>> _route =
      TripService.getMyRecordedRoute(widget.tripId);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _route,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator();
      }
      if (snapshot.hasError) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Unable to load the recorded route.'),
            TextButton(
              onPressed: () => setState(() {
                _route = TripService.getMyRecordedRoute(widget.tripId);
              }),
              child: const Text('Retry'),
            ),
          ],
        );
      }
      return _RouteMap(legs: snapshot.requireData);
    },
  );
}

class _RouteMap extends StatelessWidget {
  const _RouteMap({required this.legs});

  final List<Map<String, dynamic>> legs;

  static const _live = Color(0xFF16A34A);
  static const _recovered = Color(0xFFC0C0C0);

  static Iterable<Map> _rows(Object? value) =>
      value is List ? value.whereType<Map>() : const [];

  static LatLng? _coordinate(Map point) {
    final latitude = double.tryParse('${point['latitude']}');
    final longitude = double.tryParse('${point['longitude']}');
    return latitude != null &&
            longitude != null &&
            latitude.isFinite &&
            longitude.isFinite &&
            latitude.abs() <= 90 &&
            longitude.abs() <= 180
        ? LatLng(latitude, longitude)
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final coordinates = <LatLng>{};
    final lines = <Polyline>[];
    final samples = <Marker>[];
    for (final leg in legs) {
      coordinates.addAll(
        _rows(leg['points']).map(_coordinate).whereType<LatLng>(),
      );
      for (final segment in _rows(leg['segments'])) {
        final delivery = segment['delivery'];
        final color = switch (delivery) {
          'live' => _live,
          'deferred' => _recovered,
          _ => null,
        };
        if (color == null) continue;
        var points = <LatLng>[];
        void flush() {
          if (points.length > 1) {
            lines.add(Polyline(points: points, color: color, strokeWidth: 4));
          } else if (points.isNotEmpty) {
            samples.add(
              Marker(
                point: points.single,
                child: Icon(Icons.circle, color: color, size: 10),
              ),
            );
          }
          points = [];
        }

        for (final point in _rows(segment['points'])) {
          final coordinate = _coordinate(point);
          final provenance = point['original_delivery'];
          final matchingDelivery = provenance == null || provenance == delivery;
          if (coordinate == null ||
              point['gap_before'] == true ||
              !matchingDelivery) {
            flush();
          }
          if (coordinate != null && matchingDelivery) {
            coordinates.add(coordinate);
            points.add(coordinate);
          }
        }
        flush();
      }
    }

    if (coordinates.isEmpty) {
      return const Text('No GPS points have been uploaded for this route yet.');
    }
    // Older trips can have GPS samples without enough information to draw a line.
    if (lines.isEmpty && samples.isEmpty) {
      samples.addAll(
        coordinates.map(
          (point) => Marker(
            point: point,
            child: const Icon(
              Icons.circle,
              color: AppColors.mutedDark,
              size: 8,
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 235,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: FlutterMap(
              options: MapOptions(
                initialCenter: coordinates.first,
                initialZoom: 15,
                initialCameraFit: coordinates.length > 1
                    ? CameraFit.bounds(
                        bounds: LatLngBounds.fromPoints(coordinates.toList()),
                        padding: const EdgeInsets.all(24),
                        maxZoom: 16,
                      )
                    : null,
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.example.cpsumotorpooldriverapp',
                ),
                PolylineLayer(polylines: lines),
                MarkerLayer(markers: samples),
                const Align(
                  alignment: Alignment.bottomRight,
                  child: ColoredBox(
                    color: Colors.white,
                    child: Text('© OpenStreetMap contributors'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (lines.any((line) => line.color == _live))
          const Text('Green: live GPS delivery'),
        if (lines.any((line) => line.color == _recovered))
          const Text('Gray: recovered GPS'),
      ],
    );
  }
}
