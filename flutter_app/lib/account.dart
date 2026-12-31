part of 'main.dart';

const _titles = ['Home', 'Favourites', 'History', 'Profile'];

Widget _tabs(int selected, ValueChanged<int> change) => NavigationBar(
        selectedIndex: selected,
        onDestinationSelected: change,
        destinations: [
          for (final (index, icon) in [
            Icons.home_outlined,
            Icons.favorite_outline,
            Icons.history,
            Icons.person_outline
          ].indexed)
            NavigationDestination(icon: Icon(icon), label: _titles[index]),
        ]);

class _Heart extends ConsumerStatefulWidget {
  const _Heart({super.key, required this.id});
  final String id;
  @override
  ConsumerState<_Heart> createState() => _HeartState();
}

class _HeartState extends ConsumerState<_Heart> {
  bool busy = false;
  @override
  Widget build(BuildContext context) {
    final api = ref.watch(sessionProvider);
    if (api == null) return const SizedBox.shrink();
    final saved = api.favourites.contains(widget.id);
    return IconButton(
        tooltip: saved ? 'Remove from favourites' : 'Save route',
        icon: Icon(saved ? Icons.favorite : Icons.favorite_border,
            color: saved ? Colors.red : null),
        onPressed: busy
            ? null
            : () async {
                setState(() => busy = true);
                try {
                  await api.favourite(widget.id, !saved);
                  if (mounted)
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text(saved
                            ? 'Removed from favourites'
                            : 'Route saved')));
                } catch (_) {
                  if (mounted)
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content:
                            Text('Couldn’t update favourites. Try again.')));
                } finally {
                  if (mounted) setState(() => busy = false);
                }
              });
  }
}

class _Account extends StatefulWidget {
  const _Account({required this.api, required this.tab});
  final EcoRouteApi api;
  final int tab;
  @override
  State<_Account> createState() => _AccountState();
}

class _AccountState extends State<_Account> {
  EcoRouteApi get api => widget.api;
  late int tab = widget.tab;
  late Future<List> rows = load();
  Future<List> load() async {
    if (tab == 3) return api.profile['locations'] ?? [];
    return await api.request('/me/${tab == 1 ? "favourites" : "history"}')
        as List;
  }

  void refresh() {
    if (mounted) setState(() => rows = load());
  }

  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
      refresh();
    } catch (e) {
      if (!mounted) return;
      final data = e is DioException ? e.response?.data : null;
      final message = data is Map && data.isNotEmpty ? data.values.first : null;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(message is List
              ? message.join(' ')
              : message is String
                  ? message
                  : 'Couldn’t save your changes. Try again.')));
    }
  }

  Future<void> remove(String title, Future<void> Function() action) async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(title: Text(title), actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Remove')),
            ]));
    if (ok == true && mounted) await run(action);
  }

  Future<void> edit({Map? place, Map? favourite, bool profile = false}) async {
    final locations = !profile && favourite == null;
    String name = profile
        ? api.profile['username'] ?? ''
        : place?['label'] ?? favourite?['nickname'] ?? '';
    String address = place?['address'] ?? '';
    final preferences =
        Set<String>.from(api.profile['preferences'] ?? preferenceLabels.keys);
    final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, update) => AlertDialog(
                    title: Text(profile
                        ? 'Edit profile'
                        : locations
                            ? 'Save a place'
                            : 'Rename route'),
                    content: SingleChildScrollView(
                        child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          TextFormField(
                              initialValue: name,
                              maxLength: profile ? 30 : 64,
                              decoration: InputDecoration(
                                  labelText: profile
                                      ? 'Username'
                                      : locations
                                          ? 'Label (Home, Work…)'
                                          : 'Route name',
                                  helperText: profile
                                      ? '3–30 letters, numbers or underscores'
                                      : null,
                                  helperMaxLines: 2),
                              onChanged: (v) => update(() => name = v.trim())),
                          if (locations)
                            TextFormField(
                                initialValue: address,
                                maxLength: 255,
                                decoration: const InputDecoration(
                                    labelText: 'Address or place'),
                                onChanged: (v) =>
                                    update(() => address = v.trim())),
                          if (profile) ...[
                            const Text('Default travel preferences'),
                            for (final item in preferenceLabels.entries)
                              CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(item.value),
                                  value: preferences.contains(item.key),
                                  onChanged: (v) => update(() {
                                        if (v == true) {
                                          preferences.add(item.key);
                                        } else {
                                          preferences.remove(item.key);
                                        }
                                      })),
                          ],
                        ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Cancel')),
                      FilledButton(
                          onPressed: (name.isEmpty && favourite == null) ||
                                  (locations && address.isEmpty) ||
                                  preferences.isEmpty
                              ? null
                              : () => Navigator.pop(ctx, true),
                          child: const Text('Save')),
                    ])));
    if (ok != true || !mounted) return;
    await run(() async {
      if (profile) {
        await api.loadAccount(
            {'username': name, 'preferences': preferences.toList()});
      } else if (favourite != null) {
        await api.favourite(favourite['id'], true, nickname: name);
      } else {
        await api.request(
            place == null ? '/me/places' : '/me/places/${place["id"]}',
            method: place == null ? 'POST' : 'PUT',
            data: {'label': name, 'address': address});
        await api.loadAccount();
      }
    });
  }

  Future<void> map(Map item) async {
    final data = await api.request('/me/favourites/${item["id"]}');
    final points = (data['coordinates'] as List)
        .map((p) => LatLng((p[1] as num).toDouble(), (p[0] as num).toDouble()))
        .toList();
    if (!mounted) return;
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (ctx) => Scaffold(
                appBar: AppBar(title: const Text('Saved route')),
                body: FlutterMap(
                    options: MapOptions(
                        initialCameraFit: CameraFit.bounds(
                            bounds: LatLngBounds.fromPoints(points),
                            padding: const EdgeInsets.all(36),
                            maxZoom: 16)),
                    children: [
                      TileLayer(
                          urlTemplate: _primaryTileUrl,
                          fallbackUrl: _fallbackTileUrl,
                          userAgentPackageName: 'com.ecoroute.app'),
                      PolylineLayer(polylines: [
                        Polyline(
                            points: points, strokeWidth: 6, color: Colors.teal)
                      ]),
                      MarkerLayer(markers: [
                        for (final point in [points.first, points.last])
                          Marker(
                              point: point,
                              child: Icon(
                                  point == points.first
                                      ? Icons.trip_origin
                                      : Icons.place,
                                  color: Colors.red))
                      ]),
                    ]))));
  }

  Widget profile(List places) {
    final data = api.profile;
    final name = data['username'] ?? '';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const CircleAvatar(
          radius: 34, child: Icon(Icons.person_outline, size: 38)),
      const SizedBox(height: 12),
      Text(name.isEmpty ? 'Choose a username' : name,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge),
      Text(data['email'] ?? '', textAlign: TextAlign.center),
      const SizedBox(height: 20),
      Card(
          child: ListTile(
              title: const Text('Travel preferences'),
              subtitle: Text((data['preferences'] as List? ?? [])
                  .map((k) => preferenceLabels[k])
                  .join(' · ')),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () => edit(profile: true))),
      TextButton(
          onPressed: () => edit(profile: true),
          child: const Text('Edit profile')),
      const Divider(),
      ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Saved locations'),
          trailing: IconButton(
              tooltip: 'Add location',
              icon: const Icon(Icons.add_location_alt_outlined),
              onPressed: () => edit())),
      if (places.isEmpty)
        const Text('Save a place to choose it quickly on Home.'),
      for (final place in places)
        Card(
            child: ListTile(
                title: Text(place['label']),
                subtitle: Text(place['address']),
                onTap: () => Navigator.pop(
                    context, {'destination_label': place['address']}),
                trailing: PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'Edit') {
                        edit(place: place);
                      } else {
                        remove('Remove this place?', () async {
                          await api.request('/me/places/${place["id"]}',
                              method: 'DELETE');
                          await api.loadAccount();
                        });
                      }
                    },
                    itemBuilder: (_) => const [
                          PopupMenuItem(value: 'Edit', child: Text('Edit')),
                          PopupMenuItem(value: 'Remove', child: Text('Remove'))
                        ]))),
    ]);
  }

  Widget trip(Map item) {
    final fav = tab == 1;
    final date =
        DateTime.parse(item[fav ? 'saved_at' : 'created_at']).toLocal();
    final label = MaterialLocalizations.of(context).formatMediumDate(date);
    final path = '${item["source_label"]} → ${item["destination_label"]}';
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (fav && item['nickname'] != '')
                    Text(item['nickname'],
                        style: Theme.of(context).textTheme.titleMedium),
                  Text(path, style: Theme.of(context).textTheme.titleMedium),
                  Text(fav
                      ? 'Saved $label · ${item["distance"]} km · ${item["minutes"]} min at search'
                      : label),
                  Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (fav)
                          TextButton(
                              onPressed: () => run(() => map(item)),
                              child: const Text('Saved map')),
                        TextButton(
                            onPressed: () => Navigator.pop(context, item),
                            child: const Text('Search again')),
                        if (fav)
                          IconButton(
                              tooltip: 'Rename',
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () => edit(favourite: item)),
                        IconButton(
                            tooltip: 'Remove',
                            icon: Icon(
                                fav ? Icons.favorite : Icons.delete_outline),
                            onPressed: () => remove(
                                    fav
                                        ? 'Remove from favourites?'
                                        : 'Remove this search?', () async {
                                  if (fav) {
                                    await api.favourite(item['id'], false);
                                  } else {
                                    await api.request(
                                        '/me/history/${item["id"]}',
                                        method: 'DELETE');
                                  }
                                })),
                      ]),
                ])));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: Text(_titles[tab]), actions: [
        if (tab == 2)
          TextButton(
              onPressed: () => remove(
                      'Clear history? Favourites will stay saved.', () async {
                    await api.request('/me/history', method: 'DELETE');
                  }),
              child: const Text('Clear all')),
      ]),
      bottomNavigationBar: _tabs(tab, (index) {
        if (index == 0) {
          Navigator.pop(context);
        } else {
          tab = index;
          refresh();
        }
      }),
      body: SafeArea(
          child: FutureBuilder<List>(
              future: rows,
              builder: (ctx, snapshot) {
                if (snapshot.connectionState != ConnectionState.done)
                  return const Center(child: CircularProgressIndicator());
                if (snapshot.hasError)
                  return Center(
                      child: TextButton(
                          onPressed: refresh,
                          child: const Text('Couldn’t load. Tap to retry.')));
                final items = snapshot.data!;
                if (tab == 3)
                  return ListView(
                      padding: const EdgeInsets.all(20),
                      children: [profile(items)]);
                if (items.isEmpty)
                  return Center(
                      child: Text(tab == 1
                          ? 'Tap a heart on a route to save it here.'
                          : 'Your searches will appear here.'));
                return ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: items.length,
                    itemBuilder: (_, i) => trip(items[i]));
              })));
}
