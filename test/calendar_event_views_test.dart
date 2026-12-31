import 'dart:async';

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/redux/types.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/core/requests/map_items_api.dart';
import 'package:chatterloop_app/models/redux_models/dispatch_model.dart';
import 'package:chatterloop_app/models/user_models/realm_model.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:chatterloop_app/views/calendar/calendar_view.dart';
import 'package:chatterloop_app/views/calendar/event_details_view.dart';
import 'package:chatterloop_app/views/calendar/event_form_view.dart';
import 'package:chatterloop_app/views/calendar/event_venue_picker.dart';
import 'package:chatterloop_app/views/calendar/event_widgets.dart';
import 'package:chatterloop_app/views/calendar/profile_events_view.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_event_pins.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_items_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

const _host = EventHost(name: 'Marina Makers', type: 'community');
const _member = RealmPerson(
  entityId: 'member',
  accountId: 'member',
  displayName: 'Jamie Rivera',
  handle: 'jamie',
  entityType: 'user',
);
final _event = CalendarEvent(
  id: 'fixture-event',
  title: 'Saturday Sketch Walk',
  description:
      'Bring a sketchbook and join us for a walk along the waterfront.',
  host: _host,
  canManage: true,
  joined: true,
  startsAt: DateTime(2026, 12, 12, 14),
  endsAt: DateTime(2026, 12, 12, 16),
  repeatFrequency: 'weekly',
  repeatWeekdays: const [6],
  venue: const EventVenue(
    label: 'Harbor Coffee',
    address: '47 Marina View',
    instructions: 'Meet by the patio entrance.',
    placeId: 'fixture-place',
    latitude: 14.6,
    longitude: 121,
  ),
);

class _FixtureApi extends EventApi {
  _FixtureApi() : super(client: Dio());

  final searches = <(CalendarScope, Completer<List<CalendarEvent>>)>[];
  final profileLoads = <Completer<ProfileEventsPage>>[];
  final decisions = <(String, String, String)>[];
  final acknowledgements = <List<String>>[];
  var requestStatus = 'pending';

  @override
  Future<EventPage<EventHost>> hosts(String search, int page) async {
    if (search == 'ride') {
      return (
        items: const [
          EventHost(name: 'Ride planning', type: 'group', realmId: 'chat')
        ],
        more: false,
      );
    }
    return page == 1
        ? (
            items: const [
              EventHost(name: 'Ride planning', type: 'group', realmId: 'chat'),
              EventHost(name: 'Field Notes', type: 'page', realmId: 'page'),
            ],
            more: true,
          )
        : (
            items: const [
              EventHost(
                  name: 'Weekend Riders', type: 'community', realmId: 'riders')
            ],
            more: false,
          );
  }

  @override
  Future<CalendarEvent> detail(String id, {String? occurrenceKey}) async =>
      _event;

  @override
  Future<List<CalendarEvent>> calendar(DateTime start, DateTime end,
      {CalendarScope scope = CalendarScope.all}) {
    final result = Completer<List<CalendarEvent>>();
    searches.add((scope, result));
    return result.future;
  }

  @override
  Future<EventPage<RealmPerson>> members(
          String id, String search, int page) async =>
      (items: const [_member], more: false);

  @override
  Future<ProfileEventsPage> profileEvents(String entityId,
      {ProfileEventScope scope = ProfileEventScope.all,
      int page = 1,
      int pageSize = 20}) {
    final result = Completer<ProfileEventsPage>();
    profileLoads.add(result);
    return result.future;
  }

  @override
  Future<EventNotificationsPage> notifications(String id, int page) async => (
        items: [
          EventNotification(
            id: 'notification-request',
            type: 'event_join_request',
            description: 'Jamie Rivera requested to join Saturday Sketch Walk.',
            actor: _member,
            createdAt: DateTime.now().subtract(const Duration(hours: 1)),
            requestId: 'request-123',
            requestStatus: requestStatus,
          ),
          const EventNotification(
            id: 'notification-event',
            type: 'event_updated',
            description: 'Marina Makers updated the event venue.',
            actor: RealmPerson(
              entityId: 'community',
              accountId: 'community',
              displayName: 'Marina Makers',
              handle: 'marina-makers',
              entityType: 'realm',
              realmType: 'community',
            ),
          ),
        ],
        more: false,
        count: 2,
        activityRevision: 7,
      );

  @override
  Future<void> acknowledgeNotifications(
      String id, int activityRevision, List<String> notificationIds) async {
    expect(id, _event.id);
    expect(activityRevision, 7);
    acknowledgements.add(notificationIds);
  }

  @override
  Future<void> decide(String id, String inviteId, String action) async {
    decisions.add((id, inviteId, action));
    requestStatus = action == 'approve' ? 'accepted' : 'declined';
  }
}

Future<void> _mount(WidgetTester tester, Widget widget,
        {TargetPlatform? platform}) =>
    tester.pumpWidget(
      MaterialApp(
          theme: buildCLTheme(Brightness.light).copyWith(platform: platform),
          home: widget),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Create for keeps the active Page first and groups paged hosts',
      (tester) async {
    await _mount(
      tester,
      EventFormScreen(
        api: _FixtureApi(),
        identity:
            const EventHost(name: 'Field Notes', type: 'page', realmId: 'page'),
        deviceTimeZone: 'Asia/Manila',
      ),
    );
    await tester.tap(find.text('Field Notes'));
    await tester.pumpAndSettle();

    final sheet = find.byType(EventSearchPicker<EventHost>);
    Finder inPicker(String label) =>
        find.descendant(of: sheet, matching: find.text(label));
    expect(inPicker('Field Notes'), findsOneWidget);
    expect(inPicker('Your page'), findsOneWidget);
    await tester.tap(inPicker('Load more'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(inPicker('Your page')).dy,
        lessThan(tester.getTopLeft(inPicker('Communities')).dy));
    expect(tester.getTopLeft(inPicker('Weekend Riders')).dy,
        lessThan(tester.getTopLeft(inPicker('Other realms')).dy));

    await tester.enterText(
      find.descendant(of: sheet, matching: find.byType(TextField)),
      'ride',
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 350));
    expect(inPicker('Field Notes'), findsOneWidget);
    expect(inPicker('Communities'), findsNothing);
    await tester.tap(inPicker('Ride planning'));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(find.text('Ride planning'), findsOneWidget);
  });

  testWidgets('profile Events stays visible through loading, retry and refresh',
      (tester) async {
    final previousAuth = appStore.state.userAuth;
    appStore.dispatch(DispatchModel(
        setUserAuthT,
        UserAuth(
            true,
            UserAccount.fromDjangoJwt({'id': 'member', 'username': 'jamie'},
                personalEntityId: 'viewer-entity'))));
    addTearDown(
        () => appStore.dispatch(DispatchModel(setUserAuthT, previousAuth)));

    final api = _FixtureApi();
    final router = GoRouter(routes: [
      GoRoute(
          path: '/',
          builder: (_, __) => Scaffold(
              body: ProfileEventsWidget(entityId: 'profile', api: api))),
      GoRoute(
          path: '/events/profile/profile',
          builder: (_, __) => const Scaffold(body: Text('All profile events'))),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(
      routerConfig: router,
      theme: buildCLTheme(Brightness.light),
    ));

    final skeleton = find.byType(CLSkeleton);
    final viewMore = find.widgetWithText(TextButton, 'View more');
    expect(find.text('Events'), findsOneWidget);
    expect(tester.widget<TextButton>(viewMore).onPressed, isNotNull);
    expect(skeleton, findsNWidgets(2)); // Title and date in one event row.
    expect(find.text('No upcoming events'), findsNothing);

    api.profileLoads.single.completeError(StateError('Connection interrupted'));
    await tester.pumpAndSettle();
    expect(find.text('Events'), findsOneWidget);
    expect(find.text('Couldn’t load events'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(skeleton, findsNWidgets(2));

    final owner = ProfileEventOwner.fromJson({'id': 'profile'});
    final item = ProfileEvent.fromJson({
      'id': 'harbor-sketch-walk',
      'title': 'Harbor sketch walk',
      'starts_at': '2027-01-09T10:00:00',
    });
    api.profileLoads.last.complete((owner: owner, items: [item], more: false));
    await tester.pumpAndSettle();
    expect(find.text(item.title), findsOneWidget);
    expect(skeleton, findsNothing);

    await tester.tap(viewMore);
    await tester.pumpAndSettle();
    expect(find.text('All profile events'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(api.profileLoads, hasLength(3));
    expect(find.text(item.title), findsOneWidget);
    expect(skeleton, findsNothing);

    api.profileLoads.last
        .complete((owner: owner, items: <ProfileEvent>[], more: false));
    await tester.pumpAndSettle();
    expect(find.text('Events'), findsOneWidget);
    expect(find.text('No upcoming events'), findsOneWidget);
  });

  testWidgets('Event form blocks reversed times and accepts an overnight date',
      (tester) async {
    await _mount(
        tester,
        EventFormScreen(
            api: _FixtureApi(),
            identity: _host,
            deviceTimeZone: 'Asia/Manila',
            initialDay: DateTime(2027, 1, 1),
            now: () => DateTime.utc(2026, 12, 12)));
    await tester.pumpAndSettle();
    Future<void> tapPicker(Finder target) async {
      final scroll = find.byType(Scrollable).first;
      if (target.evaluate().isEmpty) {
        await tester.scrollUntilVisible(target, 120, scrollable: scroll);
      }
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    final material =
        MaterialLocalizations.of(tester.element(find.byType(EventFormScreen)));
    await tapPicker(find
        .text(material.formatTimeOfDay(const TimeOfDay(hour: 8, minute: 0))));
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pumpAndSettle();
    final dialog = find.byType(TimePickerDialog);
    final timeInputs =
        find.descendant(of: dialog, matching: find.byType(TextField));
    await tester.enterText(timeInputs.first, '10');
    await tester.enterText(timeInputs.last, '00');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    const error = 'Choose an end date and time after the start.';
    expect(find.text(error), findsOneWidget);
    final save = find.widgetWithText(CLBtn, 'Create event');
    await tester.scrollUntilVisible(save, 200,
        scrollable: find.byType(Scrollable).first);
    expect(tester.widget<CLBtn>(save).onPressed, isNull);

    final endDate = find.text('End date');
    await tester.scrollUntilVisible(endDate, -180,
        scrollable: find.byType(Scrollable).first);
    final endPicker =
        find.ancestor(of: endDate, matching: find.byType(Column)).first;
    await tapPicker(
        find.descendant(of: endPicker, matching: find.byType(InkWell)));
    await tester.tap(find.descendant(
        of: find.byType(DatePickerDialog), matching: find.text('2')));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text(error), findsNothing);
    await tester.scrollUntilVisible(save, 200,
        scrollable: find.byType(Scrollable).first);
    expect(tester.widget<CLBtn>(save).onPressed, isNotNull);
  });

  testWidgets(
      'Venue search requests up to 10 results and shows saved Places first',
      (tester) async {
    final requests = <RequestOptions>[];
    final client = Dio();
    addTearDown(client.close);
    client.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      requests.add(request);
      handler.resolve(Response<EventJson>(requestOptions: request, data: {
        'places': [
          {'name': 'Harbor Gallery', 'place_token': 'provider-token'},
          {
            'name': 'Harbor Coffee',
            'address': '47 Marina View',
            'place_id': 'fixture-place',
            'type': 'amenity',
            'is_verified': true,
          },
        ],
      }));
    }));
    final api = EventApi(client: client);
    EventVenue? chosen;
    await _mount(
        tester,
        Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () async {
                      chosen = (await showEventVenuePicker(context, api: api))
                          ?.venue;
                    },
                    child: const Text('Choose venue')))));
    await tester.tap(find.text('Choose venue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search Places'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Harbor');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(requests.single.path, '/api/maps/places');
    expect(requests.single.queryParameters, {'q': 'Harbor', 'limit': 10});
    expect(tester.getTopLeft(find.text('Suggested places')).dy,
        lessThan(tester.getTopLeft(find.text('More places')).dy));
    expect(tester.getTopLeft(find.text('Harbor Coffee')).dy,
        lessThan(tester.getTopLeft(find.text('Harbor Gallery')).dy));
    await tester.tap(find.text('Harbor Coffee'));
    await tester.pumpAndSettle();
    expect(chosen?.placeId, 'fixture-place');
  });

  testWidgets('Calendar grid stays in place during initial and scope loading',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = _FixtureApi();
    await _mount(
        tester,
        CalendarScreen(
          api: api,
          identity: _host,
          now: () => DateTime(2026, 12, 12),
        ));
    await tester.pump(const Duration(milliseconds: 200));
    final weekday = find.text('Sun');
    final firstDay = find.text('12');
    final top = tester.getTopLeft(weekday);
    final dayTop = tester.getTopLeft(firstDay).dy;
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('No events on this day.'), findsNothing);

    api.searches.single.$2.complete([_event]);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(weekday), top);
    expect(tester.getTopLeft(firstDay).dy, dayTop);
    expect(find.text(_event.title), findsOneWidget);

    await tester.tap(find.text('Joined'));
    await tester.pump(const Duration(milliseconds: 180));
    expect(api.searches.last.$1, CalendarScope.joined);
    expect(tester.getTopLeft(weekday), top);
    expect(tester.getTopLeft(firstDay).dy, dayTop);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    api.searches.last.$2.complete([]);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(weekday), top);
    expect(tester.getTopLeft(firstDay).dy, dayTop);
    expect(find.text('No events on this day.'), findsOneWidget);
  });

  testWidgets('Event management opens members and acts on the exact request',
      (tester) async {
    tester.view.physicalSize = const Size(390, 910);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = _FixtureApi();
    await _mount(tester, EventDetailsScreen(api: api, eventId: _event.id));
    await tester.pumpAndSettle();
    final management = find.byWidgetPredicate(
        (widget) => widget is EventSection && widget.title == 'Manage event');
    final notifications =
        find.descendant(of: management, matching: find.text('Notifications'));
    expect(notifications, findsOneWidget);
    expect(tester.getTopLeft(notifications).dy,
        lessThan(tester.getTopLeft(find.text('Join requests')).dy));
    expect(tester.getCenter(find.text('Edit event')).dy,
        tester.getCenter(find.text('Cancel event')).dy);

    await tester.ensureVisible(notifications);
    await tester.tap(notifications);
    await tester.pumpAndSettle();
    expect(api.acknowledgements.single,
        ['notification-request', 'notification-event']);
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(api.decisions.single, (_event.id, 'request-123', 'approve'));
    expect(find.textContaining('Approved'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Joined members'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Joined members'));
    await tester.pumpAndSettle();
    expect(find.text('Jamie Rivera'), findsOneWidget);
  });

  testWidgets('Event pin stays rose when the event is the route destination',
      (tester) async {
    tester.view.physicalSize = const Size(320, 750);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = MapFeedItemsController(MapItemsApi(client: Dio()), null);
    addTearDown(controller.dispose);
    final pin = MapEventPin(
        id: 'map-pin',
        point: const LatLng(14.6, 121),
        host: _host,
        events: [_event],
        placeId: 'fixture-place');
    controller.projectedEvents.value = [
      (pin: pin, point: const Offset(190, 266), atEdge: true)
    ];
    controller.selectEvent(pin.id, linked: pin);
    var opened = false;
    Widget buildMap() => Scaffold(
          body: Stack(children: [
            const Positioned.fill(child: ColoredBox(color: Colors.green)),
            Positioned.fill(
              child: MapEventPins(
                  controller: controller,
                  insets: EdgeInsets.zero,
                  rightControls: const [],
                  onTap: (_) {}),
            ),
            if (controller.selectedEvent != null)
              Positioned(
                left: 12,
                right: 12,
                bottom: 20,
                child: MapEventPanel(
                    pin: pin,
                    onClose: () {},
                    onOpen: (_) => opened = true,
                    onDirections: () {},
                    onPlace: () {}),
              ),
          ]),
        );
    await _mount(tester, buildMap());
    await tester.pumpAndSettle();
    final pinFinder = find.byKey(const ValueKey('event:map-pin'));
    Color? pinColor() => tester
        .widget<Material>(find
            .descendant(of: pinFinder, matching: find.byType(Material))
            .first)
        .color;
    final rose = eventRose(tester.element(pinFinder));
    expect(pinColor(), rose);
    expect(find.text('Hosted by'), findsOneWidget);
    expect(find.text(_host.name), findsOneWidget);
    expect(find.text('When'), findsOneWidget);
    expect(find.text('Event access'), findsOneWidget);
    expect(find.text('Attendance'), findsOneWidget);
    expect(find.text('Joined'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Attendance')).dy,
      greaterThan(tester.getTopLeft(find.text('When')).dy),
    );
    final viewEvent = tester.getCenter(find.text('View event'));
    final directions = tester.getCenter(find.text('Directions'));
    final viewPlace = tester.getCenter(find.text('View Place'));
    expect([directions.dy, viewPlace.dy], everyElement(viewEvent.dy));
    expect(directions.dx, greaterThan(viewEvent.dx));
    expect(viewPlace.dx, greaterThan(directions.dx));
    await tester.tap(find.text('View event'));
    expect(opened, isTrue);

    controller.selectEvent(null);
    controller.routeEvent = pin;
    await _mount(tester, buildMap());
    await tester.pumpAndSettle();
    expect(pinColor(), rose);
  });

  testWidgets('Venue picker returns the updated pin coordinates',
      (tester) async {
    tester.view.physicalSize = const Size(390, 750);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    EventVenue? confirmed;
    const mapKey = ValueKey('fixture-venue-map');
    await _mount(tester, Scaffold(body: Builder(builder: (context) {
      return Center(
          child: TextButton(
        onPressed: () async {
          final selection = await showEventVenuePicker(context,
              api: _FixtureApi(),
              current: _event.venue,
              pinMapBuilder: (selected, onTap) => GestureDetector(
                    key: mapKey,
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) => onTap(LatLng(
                        14.6 + details.localPosition.dy / 10000,
                        121 + details.localPosition.dx / 10000)),
                    child: Stack(children: [
                      const Positioned.fill(
                          child: ColoredBox(color: Colors.green)),
                      if (selected != null)
                        Positioned(
                          left: (selected.longitude - 121) * 10000 - 11,
                          top: (selected.latitude - 14.6) * 10000 - 19,
                          child: Icon(Icons.location_pin,
                              color: eventRose(context)),
                        ),
                    ]),
                  ));
          confirmed = selection?.venue;
        },
        child: const Text('Choose venue'),
      ));
    })), platform: TargetPlatform.iOS);
    await tester.tap(find.text('Choose venue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pin on map'));
    await tester.pumpAndSettle();
    final back =
        find.widgetWithIcon(BackButton, Icons.arrow_back_ios_new_rounded);
    expect(back, findsOneWidget);
    await tester.tap(back);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pin on map'));
    await tester.pumpAndSettle();
    final map = find.byKey(mapKey);
    await tester.tapAt(tester.getTopLeft(map) + const Offset(150, 110));
    await tester.pumpAndSettle();
    expect(find.text('14.61100, 121.01500'), findsOneWidget);
    await tester.tap(find.text('Use this location'));
    await tester.pumpAndSettle();
    expect(confirmed?.latitude, closeTo(14.611, .000001));
    expect(confirmed?.longitude, closeTo(121.015, .000001));
  });
}
