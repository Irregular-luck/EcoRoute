import 'package:ecoroute/api.dart';
import 'package:ecoroute/main.dart';
import 'package:ecoroute/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class SearchApi extends EcoRouteApi {
  List<String> selection = [];

  @override
  Future<RouteResponse> findRoutes(
      String source, String destination, List<String> preferences) async {
    selection = preferences;
    return RouteResponse(
      source: Endpoint(label: source, coordinates: const [12, 77]),
      destination: Endpoint(label: destination, coordinates: const [13, 78]),
      routes: [
        RouteInfo(
          id: 'a',
          name: 'Route A',
          coordinates: const [
            [77, 12],
            [78, 13]
          ],
          distanceKm: 5,
          durationMinutes: 12,
          aqi: const Aqi(50, 60, 'Good'),
          traffic: const Traffic(25, 'Low', 2),
          weather: const Weather(25, 60, 10, 5, 'Clear', 0),
          noise: const Noise(55, 'Estimated', []),
          risk: const Risk(45, 'Moderate', 0, 0, 0, 0),
          estimates: const ['noise'],
          recommendations: const [],
          contributions: {
            for (final key in preferences) key: 1 / preferences.length
          },
        ),
      ],
    );
  }
}

void main() {
  testWidgets('Select priorities, prevent empty search and show submitted cost',
      (tester) async {
    final api = SearchApi();
    tester.view.physicalSize = const Size(390, 940);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [sessionProvider.overrideWith((ref) => api)],
      child: const EcoRouteApp(),
    ));
    Future<void> tap(String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    for (final label in preferenceLabels.values) {
      await tap(label);
    }
    expect(find.text('Select at least one priority.'), findsOneWidget);
    await tap('Noise');
    await tap('Traffic');
    await tap('Find EcoRoute');
    expect(api.selection, ['noise', 'traffic']);
    expect(find.text('Noise + Traffic'), findsOneWidget);
    expect(find.text('1.00\nCost'), findsOneWidget);
    expect(find.textContaining('Best match'), findsNothing);
  });
}
