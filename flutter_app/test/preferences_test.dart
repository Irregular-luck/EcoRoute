import 'package:ecoroute/api.dart';
import 'package:ecoroute/main.dart';
import 'package:ecoroute/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class SearchApi extends EcoRouteApi {
  List<String> selection = [];
  @override
  Future<void> loadAccount([Map<String, dynamic>? changes]) async {
    if (changes != null) profile.addAll(changes);
  }

  @override
  Future<void> favourite(String id, bool save, {String? nickname}) async {
    if (save) {
      favourites.add(id);
    } else {
      favourites.remove(id);
    }
  }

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
  testWidgets('Edit an existing profile and use a saved destination',
      (tester) async {
    final api = SearchApi();
    api.profile = {
      'email': 'test@example.com',
      'username': '',
      'preferences': ['traffic'],
      'locations': [
        {'id': 1, 'label': 'College', 'address': 'Delhi'}
      ]
    };
    await tester.pumpWidget(ProviderScope(
        overrides: [sessionProvider.overrideWith((ref) => api)],
        child: const EcoRouteApp()));
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('test@example.com'), findsOneWidget);
    await tester.tap(find.text('Edit profile'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'TestUser');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Noise'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.profile['preferences'], contains('noise'));
    await tester.tap(find.text('College'));
    await tester.pumpAndSettle();
    expect(find.text('Hello, TestUser'), findsOneWidget);
    expect(find.text('Delhi'), findsOneWidget);
  });

  testWidgets('Show selected priorities and keep scores inside details',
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
    expect(find.text('1.00\nCost'), findsNothing);
    expect(find.text('Sample data'), findsOneWidget);
    expect(find.text('2 min delay'), findsOneWidget);
    expect(find.text('Air quality'), findsNothing);
    expect(find.textContaining('Best match'), findsNothing);
    await tester.tap(find.byTooltip('Save route'));
    await tester.pumpAndSettle();
    expect(api.favourites, contains('a'));
    await tester.tap(find.byTooltip('Remove from favourites'));
    await tester.pumpAndSettle();
    expect(api.favourites, isEmpty);
    await tap('Details');
    expect(find.text('Weather'), findsOneWidget);
    await tap('Score breakdown');
    expect(find.textContaining('Total 1.00'), findsOneWidget);
  });

  testWidgets('Compact route cards and comparison on a narrow phone',
      (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final trip = await SearchApi()
        .findRoutes('Bengaluru', 'Indiranagar', ['aqi', 'traffic', 'noise']);
    final first = trip.routes.first;
    final other = RouteInfo(
      id: 'b',
      name: 'Route B',
      coordinates: first.coordinates,
      distanceKm: 7.1,
      durationMinutes: 15,
      aqi: first.aqi,
      traffic: first.traffic,
      weather: first.weather,
      noise: first.noise,
      risk: first.risk,
      estimates: const ['weather'],
      recommendations: const ['Best match'],
      contributions: first.contributions,
    );
    await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
            home: ResultsScreen(
                result: RouteResponse(
      source: trip.source,
      destination: trip.destination,
      routes: [other, first],
    )))));
    expect(find.text('Best match'), findsOneWidget);
    expect(find.text('Forecast'), findsOneWidget);
    expect(find.text('Weather'), findsNothing);
    expect(find.text('Route A'), findsOneWidget);
    await tester.tap(find.text('Compare'));
    await tester.pumpAndSettle();
    expect(find.text('Compare routes'), findsOneWidget);
    expect(find.text('Travel time'), findsOneWidget);
    expect(find.text('15 min'), findsOneWidget);
    expect(find.text('12 min'), findsOneWidget);
  });
}
