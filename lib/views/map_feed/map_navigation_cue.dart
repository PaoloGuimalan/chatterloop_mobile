import 'package:chatterloop_app/core/requests/map_directions_api.dart';

class MapNavigationCue {
  MapRoute? _route;
  int? _announcedStep;

  bool setRoute(MapRoute? route) {
    if (identical(_route, route)) return false;
    _route = route;
    _announcedStep = null;
    return true;
  }

  String? take({
    required int stepIndex,
    required double meters,
    required double speedMetersPerSecond,
    required MapTransport transport,
  }) {
    final route = _route;
    if (route == null ||
        stepIndex < 0 ||
        stepIndex >= route.steps.length ||
        (_announcedStep != null && stepIndex <= _announcedStep!) ||
        !meters.isFinite ||
        meters <= 0 ||
        meters > leadDistance(transport, speedMetersPerSecond)) {
      return null;
    }
    final step = route.steps[stepIndex];
    final instruction = step.instruction.trim();
    if (instruction.isEmpty) return null;
    _announcedStep = stepIndex;
    final rounded = meters.round().clamp(1, 500);
    final distance = '$rounded ${rounded == 1 ? 'meter' : 'meters'}';
    return step.maneuver == 'arrive'
        ? 'You’ll arrive at your destination in $distance.'
        : 'In $distance. $instruction';
  }

  static double leadDistance(MapTransport transport, double speed) {
    final metersPerSecond = speed.isFinite && speed > 0 ? speed : 0.0;
    final walking =
        transport == MapTransport.walk || transport == MapTransport.hike;
    return walking
        ? (metersPerSecond * 15).clamp(25.0, 40.0)
        : (metersPerSecond * 12).clamp(150.0, 500.0);
  }
}
