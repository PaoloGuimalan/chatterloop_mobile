import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/core/routes/app_router.dart' show CLPage;
import 'package:chatterloop_app/core/routes/map_feed_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

const _event = CalendarEvent(
  id: 'sketch',
  title: 'Sketch walk',
  occurrenceKey: '2027-01-09',
  host: EventHost(name: 'Maya', type: 'user'),
);

class _MapTab extends StatefulWidget {
  const _MapTab({required this.onMount, required this.onVenue});

  final VoidCallback onMount;
  final ValueChanged<CalendarEvent> onVenue;

  @override
  State<_MapTab> createState() => _MapTabState();
}

class _MapTabState extends State<_MapTab> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: () async {
          final selected = await context.push<CalendarEvent>(_event.location,
              extra: eventDetailsFromMap);
          if (mounted && selected != null) widget.onVenue(selected);
        },
        child: const Text('Open event from map'),
      );
}

void main() {
  testWidgets('event map links activate the existing tab and can be reopened',
      (tester) async {
    var mapMounts = 0;
    CalendarEvent? focused;
    final router = GoRouter(initialLocation: '/home', routes: [
      ShellRoute(builder: (_, __, child) => child, routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, __, shell) => Scaffold(
            body: shell,
            bottomNavigationBar: Row(children: [
              TextButton(
                  onPressed: () => shell.goBranch(0),
                  child: const Text('Home tab')),
              TextButton(
                  onPressed: () => shell.goBranch(1),
                  child: const Text('Map tab')),
            ]),
          ),
          branches: [
            StatefulShellBranch(routes: [
              GoRoute(
                  path: '/home',
                  builder: (context, _) => TextButton(
                        onPressed: () => context.push<void>(_event.location),
                        child: const Text('Open event from home'),
                      ))
            ]),
            StatefulShellBranch(routes: [
              GoRoute(
                  path: '/map',
                  builder: (_, __) => _MapTab(
                        onMount: () => mapMounts++,
                        onVenue: (event) => focused = event,
                      ))
            ]),
          ],
        ),
        GoRoute(
            path: '/events/:id',
            pageBuilder: (context, state) => CLPage(
                  key: state.pageKey,
                  child: Scaffold(
                      body: TextButton(
                    onPressed: () => openEventOnMap(context, _event,
                        returnToMap: state.extra == eventDetailsFromMap),
                    child: const Text('View on map'),
                  )),
                )),
      ]),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    // Open an existing map tab again through Event details, then leave it.
    await tap('Map tab');
    await tap('Home tab');
    await tap('Open event from home');
    await tap('View on map');
    final firstMap = router.routerDelegate.currentConfiguration;
    expect(firstMap.uri.path, '/map');
    expect(firstMap.uri.queryParameters,
        {'event': 'sketch', 'occurrence': '2027-01-09'});
    expect(mapMounts, 1);

    await tap('Home tab');
    await tap('Map tab');
    expect(find.text('Open event from map'), findsOneWidget);
    expect(mapMounts, 1);

    // The same link is a fresh request when the user deliberately opens it again.
    await tap('Home tab');
    await tap('Open event from home');
    await tap('View on map');
    final secondMap = router.routerDelegate.currentConfiguration;
    expect(secondMap.extra, isNot(firstMap.extra));

    // An event opened from a pin returns its venue to the same map route.
    await tap('Open event from map');
    await tap('View on map');
    expect(focused, same(_event));
    expect(router.routerDelegate.currentConfiguration.uri, secondMap.uri);
    expect(mapMounts, 1);
  });
}
