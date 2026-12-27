import 'dart:async';

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/profile_api.dart';
import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:chatterloop_app/core/requests/map_items_api.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_camera.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_directions_controller.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_directions_view.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_items_controller.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_items_widgets.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_location_overlays.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_mode_picker.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_pin_gesture.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_style.dart';
import 'package:chatterloop_app/views/map_feed/map_palm_tree_icon.dart';
import 'package:chatterloop_app/views/map_feed/map_place_icon.dart';
import 'package:chatterloop_app/views/shell/map_feed_tab_bar.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:chatterloop_app/models/user_models/realm_model.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _origin = LatLng(14.48, 121.04);

class _MapRealmProfileResponse extends ProfileApi {
  @override
  Future<RealmProfile?> getRealmProfileRequest(String handle, {bool forManage = false}) async =>
      handle == 'ridersjournal' ? RealmProfile.fromJson({
        'entity': 'page-entity', 'cover_photo': 'https://example.test/page-cover.png',
      }) : null;
}
const _destination =
    MapPlace('Alabang', 'Muntinlupa, Metro Manila', LatLng(14.44, 121.04));
const _primary = MapRoute(
  points: [_origin, LatLng(14.46, 121.04), LatLng(14.44, 121.04)],
  steps: [
    MapRouteStep('Drive south.', 'depart', 0, 1),
    MapRouteStep('Turn right.', 'turn_right', 1, 2),
  ],
  meters: 4900,
  seconds: 780,
  label: 'Recommended',
  reason: '',
  hasTolls: true,
  usesFerry: false,
);
const _alternative = MapRoute(
  points: [_origin, LatLng(14.46, 121.038), LatLng(14.44, 121.04)],
  steps: [],
  meters: 4700,
  seconds: 900,
  label: 'Shorter distance',
  reason: '',
  hasTolls: false,
  usesFerry: false,
);

class _Api extends MapDirectionsApi {
  _Api() : super(client: Dio());

  final searches = <({
    String query,
    CancelToken cancel,
    Completer<List<MapPlace>> result
  })>[];
  final requests =
      <({bool reroute, MapTransport transport, Set<MapAvoid> avoid})>[];
  final registrations = <String>[];

  @override
  Future<MapPlace> saveRouteDestination(String placeToken, CancelToken cancel) async {
    registrations.add(placeToken);
    return const MapPlace('Alabang', '', LatLng(14.44, 121.04),
        placeId: 'shared-alabang');
  }

  @override
  Future<List<MapPlace>> search(String query, CancelToken cancel) {
    final result = Completer<List<MapPlace>>();
    searches.add((query: query, cancel: cancel, result: result));
    return result.future;
  }

  @override
  Future<List<MapRoute>> directions({
    required LatLng origin,
    required LatLng destination,
    required MapTransport mode,
    required Set<MapAvoid> avoid,
    required bool reroute,
    required CancelToken cancel,
  }) async {
    requests.add((reroute: reroute, transport: mode, avoid: avoid));
    return reroute || mode == MapTransport.walk
        ? [_primary]
        : [_primary, _alternative];
  }
}

class _ItemsApi extends MapItemsApi {
  _ItemsApi(this.sourceCount, {this.canCreate = false}) : super(client: Dio());

  final int sourceCount;
  final bool canCreate;
  Map<String, Object>? filter;

  @override
  Future<List<MapItemIcon>> icons(CancelToken cancel) async =>
      const [MapItemIcon('pin', 'Pin', 'location_on', null)];

  @override
  Future<MapItemSources> sources(CancelToken cancel) async => (
        personal: const MapItemSource(
            'personal', 'My profile', 'me', null, false, true, false),
        realms: [
          for (var number = 1; number <= sourceCount; number++)
            MapItemSource('community-$number', 'Community $number',
                'community-$number', null, true, canCreate, false,
                realmType: 'community'),
        ],
      );

  @override
  Future<MapItemPage> list(
      Map<String, Object> filter, int page, CancelToken cancel) async {
    this.filter = filter;
    return (items: const <MapItem>[], more: false);
  }
}

Position _fix(DateTime at, LatLng point, {double accuracy = 8}) => Position(
      latitude: point.latitude,
      longitude: point.longitude,
      timestamp: at,
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 6,
      speedAccuracy: 0,
    );

void main() {
  test('zooming past a tilted camera keeps the marker on the same edge', () {
    const viewport = Size(393, 780);
    const center = LatLng(14.42, 121.04);
    const behind = LatLng(14.417, 121.04);
    const bottomProjection = Offset(196.5, 4367.2078);
    const mirroredProjection = Offset(196.5, -1237.4020);
    expect(
      mapFeedAnchorOffset(
          bottomProjection,
          behind,
          const CameraPosition(target: center, zoom: 18, tilt: 60),
          viewport,
          EdgeInsets.zero),
      bottomProjection,
    );
    final corrected = mapFeedAnchorOffset(
        mirroredProjection,
        behind,
        const CameraPosition(target: center, zoom: 19, tilt: 60),
        viewport,
        EdgeInsets.zero)!;
    expect(corrected.dx, closeTo(viewport.width / 2, .001));
    expect(corrected.dy, greaterThan(viewport.height));

    const rotatedCamera = CameraPosition(
        target: LatLng(14.42, 121.043), zoom: 19, bearing: 90, tilt: 60);
    final rotated = mapFeedAnchorOffset(
        mirroredProjection, center, rotatedCamera, viewport, EdgeInsets.zero)!;
    expect(rotated.dy, greaterThan(viewport.height));

    const aheadProjection = Offset(196.5, -36.2061);
    expect(
      mapFeedAnchorOffset(
          aheadProjection,
          const LatLng(14.423, 121.04),
          const CameraPosition(target: center, zoom: 19, tilt: 60),
          viewport,
          EdgeInsets.zero),
      aheadProjection,
    );
  });

  testWidgets(
      'held second press drops a pin and leaves quick taps and drags to the map',
      (tester) async {
    final pins = <Offset>[];
    var taps = 0;
    var drags = 0;
    await tester.pumpWidget(MapFeedPinGesture(
      enabled: true,
      onPin: pins.add,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => taps++,
        onPanStart: (_) => drags++,
        child: const SizedBox.expand(),
      ),
    ));

    const point = Offset(120, 180);
    Future<TestGesture> start(int milliseconds) async {
      final gesture = await tester.createGesture();
      await gesture.down(point,
          timeStamp: Duration(milliseconds: milliseconds));
      return gesture;
    }

    Future<void> tap(int milliseconds) async {
      final gesture = await start(milliseconds);
      await gesture.up(timeStamp: Duration(milliseconds: milliseconds + 30));
    }

    await tap(0);
    await tap(120);
    expect(taps, 2);
    expect(pins, isEmpty);

    final singleHold = await start(1000);
    await singleHold.up(timeStamp: const Duration(milliseconds: 1600));
    expect(pins, isEmpty);

    await tap(2000);
    final secondHold = await start(2100);
    await tester.pump(const Duration(milliseconds: 600));
    expect(pins, isEmpty);
    await secondHold.up(timeStamp: const Duration(milliseconds: 2700));
    expect(pins, [point]);

    await tap(3100);
    final drag = await start(3200);
    await drag.moveBy(const Offset(0, 36),
        timeStamp: const Duration(milliseconds: 3350));
    await drag.moveBy(const Offset(0, 45),
        timeStamp: const Duration(milliseconds: 3450));
    await drag.up(timeStamp: const Duration(milliseconds: 3900));
    expect(drags, 1);
    expect(pins, [point]);
  });

  testWidgets(
      'dropped pin keeps the search prompt and requests directions on demand',
      (tester) async {
    final api = _Api();
    final directions = MapFeedDirectionsController(api);
    addTearDown(directions.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: buildCLTheme(Brightness.light),
      home: Scaffold(
          body: MapFeedDirectionsView(
        directions: directions,
        mode: MapFeedMode.casual,
        tabProgress: 0,
        onModeChanged: (_) {},
        onStart: () {},
        onEnableLocation: () {},
        onLayout: (_) {},
      )),
    ));
    final pin =
        MapPlace.fromJson(MapPlace.droppedPin(_destination.point).toJson());
    expect(pin.isDroppedPin, isTrue);
    expect(const MapPlace('Dropped pin', '', _origin).isDroppedPin, isFalse);
    directions.selectPlace(pin);
    directions.updatePosition(_fix(DateTime.now(), _origin), foreground: true);
    await tester.pumpAndSettle();
    expect(find.text('Search for a place'), findsOneWidget);
    expect(find.text('Dropped pin'), findsOneWidget);
    expect(find.text('14.44000, 121.04000'), findsOneWidget);
    expect(api.searches, isEmpty);
    expect(api.requests, isEmpty);
    await tester.tap(find.text('Directions'));
    await tester.pumpAndSettle();
    expect(api.requests, hasLength(1));
    expect(directions.routes, [_primary]);
    directions.startGuidance();
    await tester.pump();
    expect(api.registrations, isEmpty);
  });

  testWidgets('an active route saves its search destination without replacing the route',
      (tester) async {
    final api = _Api();
    final directions = MapFeedDirectionsController(api);
    addTearDown(directions.dispose);
    const searched = MapPlace('Alabang', 'Muntinlupa', LatLng(14.44, 121.04),
        placeToken: 'signed-result');
    directions.selectPlace(searched);
    directions.updatePosition(_fix(DateTime.now(), _origin), foreground: true);
    directions.requestDirections();
    await tester.pumpAndSettle();
    expect(api.registrations, isEmpty);
    expect(directions.route, same(_primary));

    directions.startGuidance();
    directions.startGuidance();
    await tester.pumpAndSettle();
    expect(api.registrations, ['signed-result']);
    expect(directions.guiding, isTrue);
    expect(directions.destination?.placeId, 'shared-alabang');
    expect(directions.destination?.point, searched.point);
    expect(directions.destination?.placeToken, isNull);
    expect(directions.route, same(_primary));
  });

  testWidgets('search debounces, cancels old work and ignores stale results',
      (tester) async {
    final api = _Api();
    final directions = MapFeedDirectionsController(api);
    addTearDown(directions.dispose);
    directions.openSearch();
    directions.typeQuery('Ala');
    await tester.pump(const Duration(milliseconds: 200));
    directions.typeQuery('Alabang');
    await tester.pump(const Duration(milliseconds: 349));
    expect(api.searches, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(api.searches.single.query, 'Alabang');
    directions.typeQuery('Festival', submit: true);
    expect(api.searches.first.cancel.isCancelled, isTrue);
    api.searches.last.result.complete([_destination]);
    await tester.pump();
    api.searches.first.result.complete([]);
    await tester.pump();
    expect(directions.places, [_destination]);
    directions.typeQuery('');
    expect(directions.searchLoading, isFalse);
    expect(directions.places, isEmpty);
    directions.closeSearch();
    expect(directions.searching, isFalse);
  });

  testWidgets('search marks Places from the shared table and keeps provider pins',
      (tester) async {
    final api = _Api();
    final directions = MapFeedDirectionsController(api);
    addTearDown(directions.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: buildCLTheme(Brightness.light),
      home: Scaffold(
          body: MapFeedDirectionsView(
        directions: directions,
        mode: MapFeedMode.casual,
        tabProgress: 0,
        onModeChanged: (_) {},
        onStart: () {},
        onEnableLocation: () {},
        onLayout: (_) {},
      )),
    ));
    const verified = MapPlace('Shared verified', '', _origin,
        placeId: 'verified', isVerified: true);
    const unverified =
        MapPlace('Shared unverified', '', _origin, placeId: 'unverified');
    const provider =
        MapPlace('Provider result', '', _origin, placeToken: 'candidate');

    directions.openSearch();
    directions.typeQuery('Shared', submit: true);
    api.searches.single.result.complete([provider, verified, unverified]);
    await tester.pumpAndSettle();

    expect(find.text('Suggested places'), findsOneWidget);
    expect(find.text('More places'), findsOneWidget);
    expect(tester.getTopLeft(find.text(unverified.name)).dy,
        lessThan(tester.getTopLeft(find.text('More places')).dy));
    expect(tester.getTopLeft(find.text('More places')).dy,
        lessThan(tester.getTopLeft(find.text(provider.name)).dy));
    Finder inResult(String name, Finder child) => find.descendant(
          of: find.widgetWithText(InkWell, name),
          matching: child,
        );
    for (final place in [verified, unverified]) {
      expect(inResult(place.name, find.byType(MapPlaceIcon)), findsOneWidget);
      final badge = tester.widget<MapPlaceBadge>(
          inResult(place.name, find.byType(MapPlaceBadge)));
      expect(badge.verified, place.isVerified);
    }
    expect(
        inResult(provider.name, find.byIcon(Icons.location_on)), findsOneWidget);
    expect(inResult(provider.name, find.byType(MapPlaceBadge)), findsNothing);
  });

  testWidgets(
      'reroutes only after three reliable fixes off the path for five seconds',
      (tester) async {
    var now = DateTime(2026);
    final api = _Api();
    final directions = MapFeedDirectionsController(api, now: () => now);
    addTearDown(directions.dispose);
    void update(int seconds, LatLng point, {double accuracy = 8}) {
      now = now.add(Duration(seconds: seconds));
      directions.updatePosition(_fix(now, point, accuracy: accuracy),
          foreground: true);
    }

    update(0, _origin);
    directions.setDriving(true);
    directions.selectPlace(_destination);
    expect(api.requests, isEmpty);
    directions.requestDirections();
    await tester.pump();
    directions.startGuidance();
    const nearStart = LatLng(14.48, 121.04055);
    update(1, nearStart);
    update(3, nearStart);
    update(3, nearStart);
    expect(api.requests.length, 1);
    const distant = LatLng(14.46, 121.042);
    update(1, distant);
    update(4, distant);
    expect(api.requests.length, 1);
    update(1, distant, accuracy: 90);
    update(1, distant);
    update(2, distant);
    update(3, distant);
    expect(api.requests.where((request) => request.reroute).length, 1);
    await tester.pump();
    update(1, distant);
    update(2, distant);
    update(3, distant);
    expect(api.requests.where((request) => request.reroute).length, 1);
  });

  test('route overlay keeps alternate geometry and highlights the selection',
      () {
    final routes = [_primary, _alternative];
    final features = mapFeedRouteData(routes, 1)['features'] as List;
    expect(features[0]['properties'],
        {'route': 0, 'selected': false, 'dotted': false});
    expect(features[1]['properties'],
        {'route': 1, 'selected': true, 'dotted': false});
    expect(
        mapFeedRouteData(routes, 1, guiding: true)['features'], hasLength(1));
    for (final mode in [MapTransport.walk, MapTransport.hike]) {
      final preview = mapFeedRouteData(routes, 1, transport: mode);
      expect(preview['features'].map((feature) => feature['properties']), [
        {'route': 0, 'selected': false, 'dotted': true},
        {'route': 1, 'selected': true, 'dotted': true},
      ]);
      final active = mapFeedRouteData(routes, 1,
          guiding: true,
          transport: mode,
          progress: (
            completed: _primary.points,
            remaining: _alternative.points
          ));
      expect(active['features'].map((feature) => feature['properties']), [
        {'route': 1, 'selected': true, 'dotted': true},
        {'completed': true, 'dotted': true},
      ]);
    }
  });

  testWidgets('priority picker explains personal and community visibility', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildCLTheme(Brightness.light),
      home: Scaffold(
          body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: SaveMapPlacePanel(
          api: _ItemsApi(1, canCreate: true),
          place: _destination,
          onClose: () {},
          onSaved: (_) {},
          onDeleted: () {},
        ),
      )),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Low'));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'Visible at any zoom while in view, for everyone in its audience.'),
        findsOneWidget);
    expect(
        find.text(
            'Any zoom for you while in view. If shared with Connections, they need to zoom in.'),
        findsOneWidget);
    await tester.tap(find.widgetWithText(MenuItemButton, 'Main'));
    await tester.pumpAndSettle();
    expect(find.text('Main'), findsOneWidget);
    await tester.tap(find.text('Save to'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Community 1', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.text('Main'), findsNothing);
    await tester.tap(find.text('High'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(MenuItemButton, 'Main'), findsNothing);
    expect(find.widgetWithText(MenuItemButton, 'High'), findsOneWidget);
    expect(find.text('Visible only when zoomed in and the item is in view.'),
        findsOneWidget);
    expect(find.textContaining('If shared with Connections'), findsNothing);
  });

  testWidgets('saved pin categories render their exact glyphs without images',
      (tester) async {
    const glyphs = {
      'content_cut': Icons.content_cut,
      'terrain': Icons.terrain,
      'route': Icons.route,
      'shopping_bag': Icons.shopping_bag,
    };
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Row(children: [
          for (final name in glyphs.keys)
            MapItemArt(MapItemIcon(name, name, name, null)),
        ]),
      ),
    ));
    for (final glyph in glyphs.values) {
      expect(find.byIcon(glyph), findsOneWidget);
    }
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('bundled palm artwork uses the map item size and icon theme',
      (tester) async {
    const color = Color(0xFF99A1B1);
    await tester.pumpWidget(const MaterialApp(
      home: Center(
        child: IconTheme(
          data: IconThemeData(color: color),
          child: SizedBox.square(
            dimension: 42,
            child: MapItemArt(
                MapItemIcon('palm_tree', 'Palm tree', 'palm_tree', null)),
          ),
        ),
      ),
    ));
    final palm = find.byType(MapPalmTreeIcon);
    expect(tester.widget<MapPalmTreeIcon>(palm).color, color);
    final art = find.descendant(of: palm, matching: find.byType(CustomPaint));
    expect(tester.getSize(art), const Size.square(21));
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('image pin art keeps the icon size and tint inside a picker tile',
      (tester) async {
    const tileSize = 42.0;
    const iconSize = 20.0;
    const color = Color(0xFF5B606B);
    await tester.pumpWidget(const MaterialApp(
      home: Center(
        child: SizedBox.square(
          dimension: tileSize,
          child: MapItemArt(
            MapItemIcon('barber', 'Barber shop', 'storefront',
                'https://example.test/barber.png'),
            size: iconSize,
            color: color,
          ),
        ),
      ),
    ));
    final art = find.byType(Image);
    expect(tester.getSize(art), const Size.square(iconSize * .85));
    final image = tester.widget<Image>(art);
    expect(image.color, color);
    expect(image.colorBlendMode, BlendMode.srcIn);
  });

  testWidgets('the location profile switches all identity fields to the active page', (tester) async {
    final realm = _MapRealmProfileResponse();
    final location = ValueNotifier<Offset?>(const Offset(200, 200));
    addTearDown(location.dispose);
    UserAccount user([ActiveEntity? active]) => UserAccount.fromNodeJwt({
      '_id': 'account', 'userID': 'personal',
      'fullname': {'firstName': 'Personal', 'lastName': 'Account'},
      'profile': 'https://example.test/personal-photo.png',
      'coverphoto': 'https://example.test/personal-cover.png',
    }, personalEntityId: 'personal-entity', activeEntity: active);
    Widget preview(UserAccount identity) => MaterialApp(
      theme: buildCLTheme(Brightness.light),
      home: Scaffold(body: MapFeedLocationOverlays(point: location, user: identity,
          speedKmh: null, showProfile: true, showSpeed: false, profileApi: realm)),
    );

    await tester.pumpWidget(preview(user()));
    await tester.pumpAndSettle();
    expect(find.text('Personal Account'), findsOneWidget);
    expect(find.text('@personal (You)'), findsOneWidget);
    await tester.pumpWidget(preview(user(const ActiveEntity(id: 'page-entity', type: 'realm',
        realmType: 'page', name: 'Riders Journal', slug: 'ridersjournal', profile: 'https://example.test/page-photo.png'))));
    await tester.pumpAndSettle();

    expect(find.text('Riders Journal'), findsOneWidget);
    expect(find.text('@ridersjournal (You)'), findsOneWidget);
    expect(find.text('@personal (You)'), findsNothing);
    expect(tester.widget<CLAvatar>(find.byType(CLAvatar)).src, 'https://example.test/page-photo.png');
    expect(tester.widget<CLNetworkImage>(find.byType(CLNetworkImage)).src, 'https://example.test/page-cover.png');
  });

  testWidgets('map pins distinguish realm types from shared personal pins',
      (tester) async {
    final controller = MapFeedItemsController(_ItemsApi(0), null);
    addTearDown(controller.dispose);
    const owner = MapItemSource('owner', 'Pin Owner', 'pin-owner', null,
        false, true, false);
    MapItem pin(String name, MapItemAudience audience, {bool owned = true}) => MapItem(
        name,
        MapPlace(name, '', _origin),
        '',
        const MapItemIcon('home', 'Home', 'home', null),
        audience,
        owner,
        owned);
    MapItem realmPin(String name, String type) => MapItem(
        name,
        MapPlace(name, '', _origin),
        '',
        const MapItemIcon('home', 'Home', 'home', null),
        MapItemAudience.members,
        MapItemSource(type, name, type, null, true, false, false,
            realmType: type),
        false);
    controller.projected.value = [
      (
        item: pin('Shared home', MapItemAudience.connections, owned: false),
        point: const Offset(100, 150),
      ),
      (
        item: pin('Private home', MapItemAudience.private),
        point: const Offset(200, 150),
      ),
      (item: realmPin('Clubhouse', 'community'), point: const Offset(300, 150)),
      (item: realmPin('Office', 'page'), point: const Offset(400, 150)),
      (item: realmPin('Server', 'server'), point: const Offset(500, 150)),
      (
        item: pin('My shared home', MapItemAudience.connections),
        point: const Offset(600, 150),
      ),
    ];
    await tester.pumpWidget(MaterialApp(
      theme: buildCLTheme(Brightness.light),
      home: Scaffold(
        body: MapItemPins(
          controller: controller,
          onTap: (_, __) {},
          viewportInsets: EdgeInsets.zero,
          rightControls: const [],
        ),
      ),
    ));
    final avatar = find.descendant(
        of: find.byTooltip('Shared home'), matching: find.byType(CLAvatar));
    expect(tester.widget<CLAvatar>(avatar).name, owner.name);
    expect(
        find.descendant(
            of: find.byTooltip('My shared home'), matching: find.byType(CLAvatar)),
        findsNothing);
    expect(find.byType(CLAvatar), findsNWidgets(4));
    final badges = {
      'Clubhouse': Icons.groups_outlined,
      'Office': Icons.flag_outlined,
    };
    for (final entry in badges.entries) {
      final pin = find.byTooltip(entry.key);
      final badge = find.descendant(of: pin, matching: find.byIcon(entry.value));
      final ownerAvatar =
          find.descendant(of: pin, matching: find.byType(CLAvatar));
      expect(tester.getCenter(badge).dx, lessThan(tester.getCenter(pin).dx));
      expect(tester.getCenter(ownerAvatar).dx, greaterThan(tester.getCenter(pin).dx));
      expect(find.byIcon(entry.value), findsOneWidget);
    }
  });

  testWidgets('only owned Main and focused items get edge markers in the feed',
      (tester) async {
    final controller = MapFeedItemsController(_ItemsApi(0), null);
    addTearDown(controller.dispose);
    MapItem item(String name, MapItemPriority priority, {bool owned = true}) =>
        MapItem(
          name,
          MapPlace(name, '', _origin),
          '',
          const MapItemIcon('pin', 'Pin', 'pin', null),
          owned ? MapItemAudience.private : MapItemAudience.connections,
          const MapItemSource('owner', 'Owner', 'owner', null, false, true, false),
          owned,
          priority: priority,
        );
    final main = item('Main pin', MapItemPriority.main);
    final sharedMain =
        item('Shared Main pin', MapItemPriority.main, owned: false);
    final high = item('High pin', MapItemPriority.high);
    final focused = item('Focused pin', MapItemPriority.low);
    controller.selected = focused;
    controller.projected.value = [
      (item: main, point: const Offset(-100, 250)),
      (item: sharedMain, point: const Offset(-100, 300)),
      (item: high, point: const Offset(900, 250)),
      (item: focused, point: const Offset(900, 250)),
    ];
    String? edgeTap;
    await tester.pumpWidget(MaterialApp(
        theme: buildCLTheme(Brightness.dark),
        home: Scaffold(
            body: MapItemPins(
          controller: controller,
          rightControls: const [],
          viewportInsets: EdgeInsets.zero,
          onTap: (item, edge) {
            if (edge) edgeTap = item.id;
          },
        ))));
    expect(find.byTooltip('High pin'), findsNothing);
    expect(find.byTooltip('Shared Main pin'), findsNothing);
    expect(tester.getCenter(find.byTooltip('Main pin')).dx, lessThan(50));
    expect(
        tester.getCenter(find.byTooltip('Focused pin')).dx, greaterThan(750));
    for (final label in ['Main pin', 'Focused pin']) {
      final opacity = find.descendant(
          of: find.byTooltip(label), matching: find.byType(Opacity));
      expect(tester.widget<Opacity>(opacity).opacity, .7);
    }
    await tester.tap(find.byTooltip('Focused pin'));
    expect(edgeTap, focused.id);
    controller.projected.value = [(item: high, point: const Offset(400, 250))];
    await tester.pump();
    final pin = find.descendant(
        of: find.byTooltip('High pin'), matching: find.byType(Material));
    expect(tester.widget<Material>(pin).color,
        Color.alphaBlend(CLPalette.dark.brandSoft, CLPalette.dark.surface));
    final opacity = find.descendant(
        of: find.byTooltip('High pin'), matching: find.byType(Opacity));
    expect(tester.widget<Opacity>(opacity).opacity, 1);
    final art = find.descendant(
        of: find.byTooltip('High pin'), matching: find.byType(MapItemArt));
    expect(tester.widget<MapItemArt>(art).color, CLPalette.dark.brand);
  });

  testWidgets(
      'Casual transport stays synchronized and route options dismiss outside',
      (tester) async {
    final api = _Api();
    final directions = MapFeedDirectionsController(api);
    addTearDown(directions.dispose);
    directions.updatePosition(_fix(DateTime.now(), _origin), foreground: true);
    directions.selectPlace(_destination);
    directions.requestDirections();
    await tester.pumpWidget(MaterialApp(
      theme: buildCLTheme(Brightness.light),
      home: Scaffold(
          body: MapFeedDirectionsView(
        directions: directions,
        mode: MapFeedMode.casual,
        tabProgress: 0,
        onModeChanged: (_) {},
        onStart: directions.startGuidance,
        onEnableLocation: () {},
        onLayout: (_) {},
      )),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Casual transport: Walk'));
    await tester.pumpAndSettle();
    expect(find.text('You are on a'), findsOneWidget);
    await tester.tap(find.widgetWithText(MenuItemButton, 'Transit'));
    await tester.pumpAndSettle();
    expect(directions.transport, MapTransport.transit);
    await tester.tap(find.text('Hike'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Casual transport: Hike'), findsOneWidget);
    await tester.tap(find.byTooltip('Route options'));
    await tester.pumpAndSettle();
    expect(find.text('Route options'), findsOneWidget);
    await tester.tapAt(const Offset(390, 180));
    await tester.pumpAndSettle();
    expect(find.text('Route options'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'pinning and retapping a route are separate from loading directions',
      (tester) async {
    final api = _Api();
    final directions = MapFeedDirectionsController(api);
    addTearDown(directions.dispose);
    directions.selectPlace(_destination);
    expect(directions.previewing, isTrue);
    expect(directions.directionsRequested, isFalse);
    expect(directions.destination?.point, _destination.point);
    directions.updatePosition(_fix(DateTime.now(), _origin), foreground: true);
    expect(api.requests, isEmpty);
    directions.requestDirections();
    await tester.pump();
    final version = directions.overviewVersion;
    final geometry = directions.geometryVersion;
    directions.selectRoute(directions.selected);
    expect(directions.overviewVersion, version + 1);
    expect(directions.geometryVersion, geometry);
    expect(api.requests, hasLength(1));
  });

  testWidgets('directions menus use their anchor position with a right margin',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.reset);
    final directions = MapFeedDirectionsController(_Api())..setDriving(true);
    addTearDown(directions.dispose);
    directions.updatePosition(_fix(DateTime.now(), _origin), foreground: true);
    directions.selectPlace(_destination);
    directions.requestDirections();
    directions.setExpanded(true);
    await tester.pumpWidget(MaterialApp(
      theme: buildCLTheme(Brightness.light),
      home: Scaffold(
          body: MapFeedDirectionsView(
        directions: directions,
        mode: MapFeedMode.driving,
        tabProgress: 1,
        onModeChanged: (_) {},
        onStart: directions.startGuidance,
        onEnableLocation: () {},
        onLayout: (_) {},
      )),
    ));
    await tester.pumpAndSettle();
    directions.routes = [_primary];
    directions.selectRoute(0);
    await tester.pumpAndSettle();

    Rect menuRect(String title) => tester.getRect(find
        .ancestor(of: find.text(title), matching: find.byType(Material))
        .first);

    for (final (trigger, title) in [
      ('Vehicle: Car', 'Vehicle'),
      ('Route options', 'Route options'),
    ]) {
      final button = find.byTooltip(trigger);
      final anchor = tester.getRect(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      final menu = menuRect(title);
      expect(menu.right, closeTo(378, 1));
      expect(menu.left, lessThanOrEqualTo(anchor.left));
      expect(menu.right, greaterThan(anchor.center.dx));
      if (title == 'Route options') {
        expect(menu.bottom, closeTo(anchor.top, 1));
      } else {
        expect(menu.top, closeTo(anchor.bottom + 6, 1));
      }
      await tester.tapAt(const Offset(80, 160));
      await tester.pumpAndSettle();
    }

    tester.view.physicalSize = const Size(800, 390);
    await tester.pumpAndSettle();
    final vehicle = find.byTooltip('Vehicle: Car');
    final anchor = tester.getRect(vehicle);
    await tester.tap(vehicle);
    await tester.pumpAndSettle();
    expect(menuRect('Vehicle').left, closeTo(anchor.left, 1));
    await tester.tapAt(const Offset(650, 190));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Route options'));
    await tester.pumpAndSettle();
    final landscapeMenu = menuRect('Route options');
    expect(landscapeMenu.top, greaterThanOrEqualTo(0));
    expect(landscapeMenu.bottom, lessThanOrEqualTo(390));
    await tester.tap(find.widgetWithText(MenuItemButton, 'Avoid ferries'));
    await tester.pumpAndSettle();
    expect(directions.avoid, contains(MapAvoid.ferries));
    expect(find.text('Route options'), findsOneWidget);
  });

  for (final count in [2, 16]) {
    testWidgets(
        'Map Items source menu fits above the trigger with $count communities',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 740);
      addTearDown(tester.view.reset);
      final api = _ItemsApi(count);
      final source = ValueNotifier<MapItemSource?>(null);
      addTearDown(source.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: buildCLTheme(Brightness.light),
        home: Scaffold(
          body: MapFeedTabBar(
            bar: const SizedBox(height: MapFeedTabBar.barHeight),
            content: Stack(
              children: [
                Positioned(
                  bottom: MapFeedTabBar.barHeight,
                  left: 12,
                  right: 12,
                  child: MapItemsPanel(
                    api: api,
                    handle: null,
                    source: source,
                    selectedId: null,
                    onSelect: (_) {},
                    onClose: () {},
                    onAddPin: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final trigger = find.byTooltip('Change Map Items source');
      final anchor = tester.getRect(trigger);
      await tester.tap(trigger);
      await tester.pumpAndSettle();

      final firstOption = find.widgetWithText(MenuItemButton, 'Your Places');
      expect(firstOption, findsOneWidget);
      expect(find.text('Joined communities'), findsOneWidget);
      final menu = tester.getRect(find
          .ancestor(of: firstOption, matching: find.byType(Material))
          .first);
      expect(menu.bottom, closeTo(anchor.top - 8, 1));
      expect(menu.top, greaterThan(0));
      expect(
          find.descendant(of: firstOption, matching: find.byIcon(Icons.person)),
          findsOneWidget);

      final lastOption = find.ancestor(
        of: find.textContaining('Community $count', findRichText: true),
        matching: find.byType(MenuItemButton),
      );
      expect(lastOption, findsOneWidget);
      if (count > 2) {
        expect(lastOption.hitTestable(), findsNothing);
        await tester.dragFrom(menu.center, const Offset(0, -650));
        await tester.pumpAndSettle();
      } else {
        expect(menu.bottom - tester.getRect(lastOption).bottom,
            inInclusiveRange(0, 8));
      }
      await tester.tap(lastOption.hitTestable());
      await tester.pumpAndSettle();
      expect(api.filter, {'entity_id': 'community-$count'});
      expect(firstOption, findsNothing);
    });
  }

  test('route overview stays overhead and shifts into the uncovered area', () {
    const viewport = Size(390, 828);
    final center =
        mapFeedRouteOverview(_primary.points, viewport, EdgeInsets.zero)!;
    final portrait = mapFeedRouteOverview(
        _primary.points, viewport, const EdgeInsets.fromLTRB(24, 88, 66, 333))!;
    final landscape = mapFeedRouteOverview(_primary.points,
        const Size(820, 390), const EdgeInsets.fromLTRB(330, 105, 25, 65))!;
    expect(portrait.zoom, lessThan(center.zoom));
    expect(portrait.tilt, 0);
    expect(portrait.bearing, 0);
    expect(portrait.target.latitude, lessThan(center.target.latitude));
    expect(landscape.target.longitude, lessThan(center.target.longitude));
  });

  testWidgets('active trip restores locally and clears on arrival',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = _Api();
    final current = MapFeedDirectionsController(api)..setAccount('trip-test');
    await tester.pump();
    current.updatePosition(_fix(DateTime.now(), _origin), foreground: true);
    current.setDriving(true);
    current.selectPlace(_destination);
    current.requestDirections();
    await tester.pump();
    current.startGuidance();
    await tester.pump();
    current.dispose();

    final restored = MapFeedDirectionsController(api)..setAccount('trip-test');
    await tester.pump();
    expect(restored.resumeAvailable, isTrue);
    expect(restored.destination?.name, _destination.name);
    expect(restored.transport, MapTransport.car);
    restored.updatePosition(_fix(DateTime.now(), _origin), foreground: true);
    restored.startGuidance();
    restored.updatePosition(_fix(DateTime.now(), _destination.point),
        foreground: true);
    expect(restored.arrived, isTrue);
    await tester.pump();
    restored.dispose();
    final cleared = MapFeedDirectionsController(api)..setAccount('trip-test');
    await tester.pump();
    expect(cleared.resumeAvailable, isFalse);
    expect(api.requests, hasLength(1));
    cleared.dispose();
  });
}
