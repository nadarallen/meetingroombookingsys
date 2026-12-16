import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meeting_room_booking/features/maps/services/directions_api_service.dart';

void main() {
  group('DirectionsApiService', () {
    const origin = LatLng(14.5995, 120.9842);
    const destination = LatLng(14.6091, 121.0223);

    test('null apiKey throws error without HTTP call', () async {
      var httpCalls = 0;
      final client = MockClient((_) async {
        httpCalls += 1;
        return http.Response('{}', 200);
      });
      final service = DirectionsApiService(apiKey: null, client: client);

      await expectLater(
        service.getDirections(origin: origin, destination: destination),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'toString',
            contains('Google Maps API key not configured'),
          ),
        ),
      );
      expect(httpCalls, 0);
    });

    test('parses polyline response fixture and strips HTML instructions',
        () async {
      late Uri requestedUri;
      final client = MockClient((request) async {
        requestedUri = request.url;
        return http.Response(
          jsonEncode({
            'status': 'OK',
            'routes': [
              {
                'overview_polyline': {
                  'points': '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
                },
                'legs': [
                  {
                    'distance': {'text': '4.2 km', 'value': 4200},
                    'duration': {'text': '12 mins', 'value': 720},
                    'steps': [
                      {
                        'html_instructions':
                            '<b>Head north</b>&nbsp;on Main Ave',
                        'distance': {'text': '1.2 km'},
                        'duration': {'text': '4 mins'},
                      },
                    ],
                  },
                ],
              },
            ],
          }),
          200,
        );
      });

      final service = DirectionsApiService(
        apiKey: 'fake-maps-key',
        client: client,
      );
      final route = await service.getDirections(
        origin: origin,
        destination: destination,
      );

      expect(requestedUri.queryParameters['key'], 'fake-maps-key');
      expect(route.distance, '4.2 km');
      expect(route.distanceMeters, 4200);
      expect(route.duration, '12 mins');
      expect(route.durationSeconds, 720);
      expect(route.polylinePoints, hasLength(3));
      expect(route.steps, hasLength(1));
      expect(route.steps.first.instructions, 'Head north on Main Ave');
    });

    test('non-200 response maps to error', () async {
      final client = MockClient(
        (_) async => http.Response('Service Unavailable', 503),
      );
      final service = DirectionsApiService(
        apiKey: 'fake-maps-key',
        client: client,
      );

      await expectLater(
        service.getDirections(origin: origin, destination: destination),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'toString',
            contains('Failed to get directions'),
          ),
        ),
      );
    });
  });
}
