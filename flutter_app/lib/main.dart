import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'api.dart';
import 'auth_screen.dart';
import 'models.dart';
part 'account.dart';

const _primaryTileUrl = String.fromEnvironment(
  'MAP_TILE_URL',
  defaultValue: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
);
const _fallbackTileUrl = String.fromEnvironment(
  'MAP_TILE_FALLBACK_URL',
  defaultValue: 'https://tile.openstreetmap.fr/osmfr/{z}/{x}/{y}.png',
);

final apiProvider = Provider.autoDispose<EcoRouteApi>((ref) => EcoRouteApi());
final sessionProvider = StateProvider<EcoRouteApi?>((ref) => null);
final routeSearchProvider = StateNotifierProvider.autoDispose<
    RouteSearchController, AsyncValue<RouteResponse?>>(
  (ref) => RouteSearchController(ref.read(sessionProvider)!),
);

class RouteSearchController extends StateNotifier<AsyncValue<RouteResponse?>> {
  RouteSearchController(this._api) : super(const AsyncData(null));
  final EcoRouteApi _api;

  Future<void> find(
      String source, String destination, List<String> preferences) async {
    state = const AsyncLoading();
    try {
      final result = await _api.findRoutes(source, destination, preferences);
      if (mounted) state = AsyncData(result);
    } catch (error, stackTrace) {
      if (mounted) state = AsyncError(error, stackTrace);
    }
  }
}

void main() => runApp(const ProviderScope(child: EcoRouteApp()));

class EcoRouteApp extends StatelessWidget {
  const EcoRouteApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xff1B8A5A);
    return MaterialApp(
      title: 'EcoRoute',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      themeMode: ThemeMode.system,
      home: Consumer(builder: (context, ref, _) {
        if (ref.watch(sessionProvider) != null) return const HomeScreen();
        return AuthScreen(
            api: ref.watch(apiProvider),
            onLogin: (api) {
              api.onExpired = () {
                if (ref.read(sessionProvider) == api) {
                  Navigator.of(context).popUntil((r) => r.isFirst);
                  ref.read(sessionProvider.notifier).state = null;
                }
              };
              ref.read(sessionProvider.notifier).state = api;
            });
      }),
    );
  }
}

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _source = TextEditingController(text: 'Bengaluru');
  final _destination = TextEditingController(text: 'Indiranagar');
  final _preferences = preferenceLabels.keys.toSet();
  bool _openingResult = false;
  late final EcoRouteApi api;
  @override
  void initState() {
    super.initState();
    api = ref.read(sessionProvider)!;
    applyDefaults();
  }

  void applyDefaults() {
    final saved = api.profile['preferences'];
    if (saved is List && saved.isNotEmpty)
      _preferences
        ..clear()
        ..addAll(saved.cast<String>());
  }

  Future<void> openAccount(int tab) async {
    final old = api.profile['preferences']?.toString();
    final trip = await Navigator.push<Map>(context,
        MaterialPageRoute(builder: (_) => _Account(api: api, tab: tab)));
    if (!mounted) return;
    setState(() {
      if (old != api.profile['preferences']?.toString()) applyDefaults();
      if (trip != null) {
        if (trip['source_label'] != null) _source.text = trip['source_label'];
        if (trip['destination_label'] != null)
          _destination.text = trip['destination_label'];
      }
    });
    if (trip?['source_label'] != null && trip?['destination_label'] != null) {
      await ref
          .read(routeSearchProvider.notifier)
          .find(_source.text, _destination.text, _preferences.toList());
    }
  }

  @override
  void dispose() {
    _source.dispose();
    _destination.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<RouteResponse?>>(routeSearchProvider, (
      previous,
      next,
    ) {
      final result = next.valueOrNull;
      if (result != null && !_openingResult) {
        _openingResult = true;
        Navigator.of(context)
            .push(
              MaterialPageRoute(builder: (_) => ResultsScreen(result: result)),
            )
            .then((_) => _openingResult = false);
      }
      next.whenOrNull(
        error: (error, _) => ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(error is DioException || error is! Exception
                  ? 'Couldn’t load routes. Check your connection and try again.'
                  : error.toString().replaceFirst('Exception: ', ''))),
        ),
      );
    });
    final loading = ref.watch(routeSearchProvider).isLoading;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          Icon(Icons.eco_rounded, color: colors.primary),
          const SizedBox(width: 8),
          const Text('EcoRoute')
        ]),
        actions: [
          IconButton(
            tooltip: 'Log out',
            icon: const Icon(Icons.logout),
            onPressed: () => ref.read(sessionProvider.notifier).state = null,
          ),
          IconButton(
            tooltip: 'About EcoRoute',
            icon: const Icon(Icons.info_outline),
            onPressed: () => showAboutDialog(
              context: context,
              applicationName: 'EcoRoute',
              applicationVersion: '1.0.0',
              children: const [
                Text(
                  'Compare driving routes by air quality, noise and traffic delay.',
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: _tabs(0, (index) {
        if (index != 0 && !loading) openAccount(index);
      }),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                if ((api.profile['username'] ?? '').isNotEmpty)
                  Text('Hello, ${api.profile["username"]}',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(color: colors.primary)),
                Text('Where are you going?',
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 24),
                if ((api.profile['locations'] as List? ?? []).isNotEmpty)
                  Wrap(spacing: 8, children: [
                    for (final place in api.profile['locations'])
                      ActionChip(
                          avatar: const Icon(Icons.place_outlined),
                          label: Text(place['label']),
                          onPressed: () => _destination.text = place['address'])
                  ]),
                _LocationField(
                  controller: _source,
                  label: 'From',
                  icon: Icons.trip_origin_rounded,
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: IconButton.filledTonal(
                    tooltip: 'Swap locations',
                    icon: const Icon(Icons.swap_vert_rounded),
                    onPressed: () => setState(() {
                      final current = _source.text;
                      _source.text = _destination.text;
                      _destination.text = current;
                    }),
                  ),
                ),
                _LocationField(
                  controller: _destination,
                  label: 'To',
                  icon: Icons.location_on_rounded,
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: _setCurrentLocation,
                  icon: const Icon(Icons.my_location),
                  label: const Text('Use current location'),
                ),
                const SizedBox(height: 12),
                Text('What matters to you?',
                    style: Theme.of(context).textTheme.titleMedium),
                Wrap(spacing: 8, children: [
                  for (final entry in preferenceLabels.entries)
                    FilterChip(
                      label: Text(entry.value),
                      selected: _preferences.contains(entry.key),
                      onSelected: loading
                          ? null
                          : (selected) => setState(() {
                                if (selected) {
                                  _preferences.add(entry.key);
                                } else {
                                  _preferences.remove(entry.key);
                                }
                              }),
                    ),
                ]),
                Text(
                    _preferences.isEmpty
                        ? 'Select at least one priority.'
                        : 'Choose one or more.',
                    style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 16),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                  ),
                  onPressed: loading || _preferences.isEmpty
                      ? null
                      : () {
                          FocusScope.of(context).unfocus();
                          final start = _source.text.trim();
                          final end = _destination.text.trim();
                          if (start.isEmpty ||
                              end.isEmpty ||
                              start.toLowerCase() == end.toLowerCase()) {
                            ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                    content: Text(
                                        'Enter two different locations.')));
                            return;
                          }
                          ref
                              .read(routeSearchProvider.notifier)
                              .find(start, end, _preferences.toList());
                        },
                  icon: loading
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.route_outlined),
                  label: Text(
                    loading ? 'Finding routes…' : 'Find EcoRoute',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _setCurrentLocation() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Turn on location services to use your current position.',
            ),
          ),
        );
      }
      return;
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'EcoRoute needs location permission to set your start point.',
            ),
          ),
        );
      }
      return;
    }
    final position = await Geolocator.getCurrentPosition();
    if (mounted) {
      setState(
        () => _source.text =
            '${position.latitude.toStringAsFixed(6)},${position.longitude.toStringAsFixed(6)}',
      );
    }
  }
}

class _LocationField extends StatelessWidget {
  const _LocationField({
    required this.controller,
    required this.label,
    required this.icon,
  });
  final TextEditingController controller;
  final String label;
  final IconData icon;
  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: Icon(icon),
          border: const OutlineInputBorder(),
        ),
      );
}

class ResultsScreen extends StatelessWidget {
  const ResultsScreen({super.key, required this.result});
  final RouteResponse result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final multiple = result.routes.length > 1;
    return Scaffold(
      appBar: AppBar(title: const Text('Routes'), actions: [
        if (multiple)
          TextButton.icon(
            icon: const Icon(Icons.compare_arrows),
            label: const Text('Compare'),
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => AnalyticsScreen(result: result))),
          )
      ]),
      body: SafeArea(
          child: Center(
              child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Text('${result.source.label} → ${result.destination.label}',
                  style: theme.textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Text(result.routes.first.priorities,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              if (result.isDemo)
                const Text('Offline preview with sample routes.'),
              if (!multiple) const Text('Only one driving route found.'),
              const SizedBox(height: 16),
              for (final route in result.routes)
                _RouteCard(route: route, result: result),
            ]),
      ))),
    );
  }
}

const _labels = {
  ...preferenceLabels,
  'weather': 'Weather',
  'time': 'Travel time'
};
const _icons = {
  'aqi': Icons.air,
  'traffic': Icons.traffic_outlined,
  'noise': Icons.volume_up_outlined,
  'weather': Icons.wb_sunny_outlined,
  'time': Icons.schedule
};

String _reading(RouteInfo route, String key) => switch (key) {
      'time' => '${route.durationMinutes} min',
      'aqi' => '${route.aqi.average} AQI',
      'traffic' => '${route.traffic.delayMinutes} min delay',
      'noise' => '${route.noise.decibels.round()} dB',
      'weather' => '${route.weather.temperature.round()}°C',
      _ => throw ArgumentError.value(key),
    };

String _sourceLabel(RouteInfo route, String key) {
  if (route.estimates.contains(key)) return 'Sample data';
  if (key == 'noise') return 'Forecast';
  return '';
}

class _RouteCard extends StatelessWidget {
  const _RouteCard({required this.route, required this.result});
  final RouteInfo route;
  final RouteResponse result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final best = route.recommended;
    final fastest = route.recommendations.contains('Fastest') ||
        route.recommendations.contains('Fastest Route');
    final keys = preferenceLabels.keys.where(route.contributions.containsKey);
    final simulated = keys.any(route.estimates.contains);
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      elevation: 0,
      color: best
          ? colors.primaryContainer.withOpacity(.32)
          : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side:
              BorderSide(color: best ? colors.primary : colors.outlineVariant)),
      child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 6,
                  children: [
                    if (!result.isDemo)
                      _Heart(key: ValueKey(route.id), id: route.id),
                    Text(route.name,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold)),
                    if (best || fastest)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                            color: best
                                ? colors.primary
                                : colors.secondaryContainer,
                            borderRadius: BorderRadius.circular(20)),
                        child: Text(
                            best
                                ? (simulated
                                    ? 'Best match · sample data'
                                    : 'Best match')
                                : 'Fastest',
                            style: theme.textTheme.labelMedium?.copyWith(
                                color: best
                                    ? colors.onPrimary
                                    : colors.onSecondaryContainer)),
                      ),
                  ]),
              const SizedBox(height: 8),
              Wrap(
                  spacing: 14,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(_reading(route, 'time'),
                        style: theme.textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.bold)),
                    Text('${route.distanceKm.toStringAsFixed(1)} km',
                        style: theme.textTheme.titleMedium),
                  ]),
              const Divider(height: 24),
              for (final key in keys) _ReadingRow(route: route, metric: key),
              const SizedBox(height: 12),
              Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    TextButton(
                        onPressed: () => _showDetails(context, route),
                        child: const Text('Details')),
                    FilledButton.icon(
                      icon: const Icon(Icons.map_outlined, size: 18),
                      label: const Text('View on map'),
                      onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => EcoMapScreen(
                                  routes: result.routes,
                                  source: result.source,
                                  destination: result.destination,
                                  selected: route))),
                    ),
                  ]),
            ],
          )),
    );
  }
}

class _ReadingRow extends StatelessWidget {
  const _ReadingRow({required this.route, required this.metric});
  final RouteInfo route;
  final String metric;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final source = _sourceLabel(route, metric);
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Icon(_icons[metric],
              size: 19, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(child: Text(_labels[metric]!)),
          const SizedBox(width: 6),
          Expanded(
              child:
                  Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(_reading(route, metric),
                textAlign: TextAlign.end, style: theme.textTheme.titleSmall),
            if (source.isNotEmpty)
              Text(source,
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ])),
        ]));
  }
}

void _showDetails(BuildContext context, RouteInfo route) {
  final theme = Theme.of(context);
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${route.name} details', style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            for (final metric in _labels.keys)
              _ReadingRow(route: route, metric: metric),
            const Divider(height: 28),
            Text('How routes are compared', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            const Text(
                'Your choices count equally. Air quality takes distance into account. Noise includes time on the road. Traffic compares minutes of delay.'),
            if (route.estimates.isNotEmpty)
              const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: Text(
                      'Sample data fills gaps in available readings and may affect the ranking.')),
            if (!route.estimates.contains('noise'))
              const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: Text(
                      'Noise is a monthly forecast based on nearby monitoring stations.')),
            ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Score breakdown'),
                children: [
                  for (final term in route.contributions.entries)
                    ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(_labels[term.key]!),
                        trailing: Text(term.value.toStringAsFixed(3))),
                  Text(
                      'Total ${route.costText} · Lower scores rank first for this trip.'),
                ]),
          ],
        )),
  );
}

class EcoMapScreen extends StatefulWidget {
  const EcoMapScreen({
    super.key,
    required this.routes,
    required this.source,
    required this.destination,
    required this.selected,
  });
  final List<RouteInfo> routes;
  final Endpoint source;
  final Endpoint destination;
  final RouteInfo selected;

  @override
  State<EcoMapScreen> createState() => _EcoMapScreenState();
}

enum MapLayer { routes, aqi, traffic, noise }

class _EcoMapScreenState extends State<EcoMapScreen> {
  late RouteInfo _selected = widget.selected;
  MapLayer _layer = MapLayer.routes;

  @override
  Widget build(BuildContext context) {
    final points = widget.routes
        .expand((r) => r.coordinates)
        .map((p) => LatLng(p[1], p[0]))
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Route map')),
      body: Stack(
        children: [
          FlutterMap(
            options: MapOptions(
                initialCameraFit: CameraFit.bounds(
                    bounds: LatLngBounds.fromPoints(points),
                    padding: const EdgeInsets.fromLTRB(38, 90, 38, 174),
                    maxZoom: 16)),
            children: [
              TileLayer(
                urlTemplate: _primaryTileUrl,
                fallbackUrl: _fallbackTileUrl,
                userAgentPackageName: 'com.ecoroute.app',
              ),
              PolylineLayer(
                polylines: widget.routes
                    .map(
                      (route) => Polyline(
                        points: route.coordinates
                            .map((point) => LatLng(point[1], point[0]))
                            .toList(),
                        color: route.id == _selected.id
                            ? Theme.of(context).colorScheme.primary
                            : Colors.blueGrey.withOpacity(.55),
                        strokeWidth: route.id == _selected.id ? 6 : 3,
                      ),
                    )
                    .toList(),
              ),
              if (_layer != MapLayer.routes)
                CircleLayer(circles: _overlayPoints()),
              MarkerLayer(
                markers: [
                  _marker(
                    widget.source,
                    Icons.trip_origin,
                    Colors.green.shade700,
                  ),
                  _marker(
                    widget.destination,
                    Icons.location_on,
                    Colors.red.shade700,
                  ),
                ],
              ),
            ],
          ),
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<MapLayer>(
                segments: const [
                  ButtonSegment(
                    value: MapLayer.routes,
                    icon: Icon(Icons.route),
                    label: Text('Routes'),
                  ),
                  ButtonSegment(
                    value: MapLayer.aqi,
                    icon: Icon(Icons.air),
                    label: Text('AQI'),
                  ),
                  ButtonSegment(
                    value: MapLayer.traffic,
                    icon: Icon(Icons.traffic),
                    label: Text('Traffic'),
                  ),
                  ButtonSegment(
                    value: MapLayer.noise,
                    icon: Icon(Icons.volume_up),
                    label: Text('Noise'),
                  ),
                ],
                selected: {_layer},
                onSelectionChanged: (value) =>
                    setState(() => _layer = value.first),
              ),
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 16,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButton<RouteInfo>(
                      isExpanded: true,
                      value: _selected,
                      items: widget.routes
                          .map(
                            (route) => DropdownMenuItem(
                              value: route,
                              child: Text(
                                '${route.name} · ${route.durationMinutes} min · ${route.distanceKm.toStringAsFixed(1)} km',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (value) => setState(() => _selected = value!),
                    ),
                    if (_layer == MapLayer.routes)
                      Text(_selected.priorities)
                    else
                      _ReadingRow(route: _selected, metric: _layer.name),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Marker _marker(Endpoint location, IconData icon, Color color) => Marker(
        point: LatLng(location.coordinates[0], location.coordinates[1]),
        width: 42,
        height: 42,
        child: Icon(icon, color: color, size: 34),
      );

  List<CircleMarker> _overlayPoints() {
    final color = switch (_layer) {
      MapLayer.aqi => Colors.teal,
      MapLayer.traffic => Colors.orange,
      MapLayer.noise => Colors.purple,
      _ => Colors.blue,
    };
    return _selected.coordinates.map((point) {
      return CircleMarker(
        point: LatLng(point[1], point[0]),
        radius: 18,
        color: color.withOpacity(.38),
        borderStrokeWidth: 1,
        borderColor: color,
      );
    }).toList();
  }
}

class AnalyticsScreen extends StatelessWidget {
  const AnalyticsScreen({super.key, required this.result});
  final RouteResponse result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Compare routes')),
      body: SafeArea(
          child: Center(
              child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text('${result.source.label} → ${result.destination.label}',
              style: theme.textTheme.titleLarge),
          const SizedBox(height: 14),
          for (final metric in [
            'time',
            ...result.routes.first.contributions.keys
          ])
            Card(
                elevation: 0,
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_labels[metric]!,
                            style: theme.textTheme.titleMedium),
                        for (final route in result.routes)
                          Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Row(children: [
                                Expanded(child: Text(route.name)),
                                Expanded(
                                    flex: 2,
                                    child: Text(
                                        [
                                          _reading(route, metric),
                                          _sourceLabel(route, metric)
                                        ]
                                            .where((s) => s.isNotEmpty)
                                            .join(' · '),
                                        textAlign: TextAlign.end)),
                              ])),
                      ]),
                )),
        ]),
      ))),
    );
  }
}
