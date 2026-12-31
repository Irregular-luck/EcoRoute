import 'dart:math' as math;
import 'package:dio/dio.dart';

import 'models.dart';

class EcoRouteApi {
  EcoRouteApi()
      : _client = Dio(
          BaseOptions(
            baseUrl: const String.fromEnvironment(
              'API_BASE_URL',
              defaultValue: 'http://10.0.2.2:8000/api',
            ),
            connectTimeout: const Duration(seconds: 8),
            receiveTimeout: const Duration(seconds: 60),
          ),
        );
  final Dio _client;
  String? _refresh;
  String? _access;
  void Function()? onExpired;

  Future<void> register(String email, String password, String username,
      String confirmation) async {
    await _client.post('/auth/register', data: {
      'email': email,
      'password': password,
      'username': username,
      'confirm_password': confirmation
    });
  }

  Future<void> login(String email, String password) async {
    final response = await _client.post<Map<String, dynamic>>('/auth/token',
        data: {'username': email.trim().toLowerCase(), 'password': password});
    _refresh = response.data!['refresh'] as String;
    _access = response.data!['access'] as String;
    await loadAccount();
  }

  Map<String, dynamic> profile = {};
  final Set<String> favourites = {};
  Future<void> loadAccount([Map<String, dynamic>? changes]) async {
    profile = await request('/me',
        method: changes == null ? 'GET' : 'PATCH', data: changes);
    favourites
      ..clear()
      ..addAll((profile['favourites'] as List).cast<String>());
  }

  Future<dynamic> request(String path,
      {String method = 'GET', Map<String, dynamic>? data}) async {
    Future<dynamic> send() async => (await _client.request(path,
            data: data,
            options: Options(
                method: method, headers: {'Authorization': 'Bearer $_access'})))
        .data;
    try {
      return await send();
    } on DioException catch (error) {
      if (error.response?.statusCode != 401) rethrow;
      try {
        final tokens = await _client.post<Map<String, dynamic>>(
            '/auth/token/refresh',
            data: {'refresh': _refresh});
        _access = tokens.data!['access'] as String;
        return await send();
      } on DioException catch (retry) {
        if (retry.response?.statusCode == 401) onExpired?.call();
        rethrow;
      }
    }
  }

  Future<void> favourite(String id, bool save, {String? nickname}) async {
    await request('/me/favourites/$id',
        method: save ? 'PUT' : 'DELETE',
        data: nickname == null ? null : {'nickname': nickname});
    if (save) {
      favourites.add(id);
    } else {
      favourites.remove(id);
    }
  }

  Future<RouteResponse> findRoutes(
      String source, String destination, List<String> preferences) async {
    try {
      return RouteResponse.fromJson(await request('/routes',
          method: 'POST',
          data: {
            'source': source,
            'destination': destination,
            'preferences': preferences
          }));
    } on DioException catch (error) {
      final body = error.response?.data;
      if (body is Map && body['detail'] is String) {
        throw Exception(body['detail']);
      }
      if (error.response == null &&
          const bool.fromEnvironment('USE_DEMO_DATA')) {
        return _demoResponse(source, destination, preferences);
      }
      rethrow;
    }
  }

  RouteResponse _demoResponse(
      String source, String destination, List<String> preferences) {
    final start = Endpoint(
      label: source,
      coordinates: const [12.9716, 77.5946],
    );
    final end = Endpoint(
      label: destination,
      coordinates: const [12.9784, 77.6408],
    );
    RouteInfo make(
      String id,
      String name,
      double distance,
      int mins,
      int aqi,
      int traffic,
      double db,
      int risk,
      List<String> badges,
      List<List<double>> points,
    ) =>
        RouteInfo(
          id: id,
          name: name,
          coordinates: points,
          distanceKm: distance,
          durationMinutes: mins,
          aqi: Aqi(aqi, aqi + 14, aqi < 51 ? 'Good' : 'Moderate'),
          traffic: Traffic(
            traffic,
            traffic < 40 ? 'Low' : 'Moderate',
            traffic ~/ 10,
          ),
          weather: const Weather(28, 58, 12, 18, 'partly cloudy', 19),
          noise: Noise(
            db,
            'This route is noisy because of traffic density and motorcycle share.',
            [
              NoiseContributor('Traffic density', traffic * .22),
              const NoiseContributor('Motorcycle share', 4.2),
              const NoiseContributor('Average speed', -1.7),
            ],
          ),
          risk: Risk(
            risk,
            risk < 31 ? 'Safe' : 'Moderate',
            aqi ~/ 3,
            ((db - 45) * 2).round(),
            traffic,
            19,
          ),
          // Median AQI-distance, sound energy and delay for the fixed demo trips.
          contributions: {
            for (final key in preferences)
              key: (switch (key) {
                    'aqi' => aqi * distance / (82 * 5.8),
                    'noise' => mins * math.pow(10, (db - 69) / 10) / 19,
                    _ => (traffic ~/ 10) / 4,
                  }) /
                  preferences.length,
          },
          estimates: const ['aqi', 'noise', 'traffic', 'weather'],
          recommendations: badges,
        );
    return RouteResponse(
      source: start,
      destination: end,
      isDemo: true,
      routes: <RouteInfo>[
        make(
          'a',
          'Route A',
          5.8,
          19,
          82,
          63,
          69,
          49,
          ['Fastest Route'],
          const [
            [77.5946, 12.9716],
            [77.615, 12.968],
            [77.6408, 12.9784],
          ],
        ),
        make(
          'b',
          'Route B',
          6.6,
          24,
          54,
          35,
          60,
          31,
          [
            'Best match',
            'Lowest AQI × distance',
            'Lowest noise exposure',
            'Least delay'
          ],
          const [
            [77.5946, 12.9716],
            [77.612, 12.990],
            [77.6408, 12.9784],
          ],
        ),
        make('c', 'Route C', 7.1, 26, 105, 49, 72, 57, const [], const [
          [77.5946, 12.9716],
          [77.621, 12.954],
          [77.6408, 12.9784],
        ]),
      ]..sort((a, b) => a.cost.compareTo(b.cost)),
    );
  }
}
