import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

const eventDetailsFromMap = 'event-details-from-map';
int _eventMapRequest = 0;

void openEventOnMap(BuildContext context, CalendarEvent event,
    {bool returnToMap = false}) {
  if (returnToMap && context.canPop()) {
    context.pop(event);
    return;
  }

  final location = Uri(path: '/map', queryParameters: {
    'event': event.id,
    if (event.occurrenceKey case final slot?) 'occurrence': slot,
  });
  context.go(location.toString(), extra: ++_eventMapRequest);
}
