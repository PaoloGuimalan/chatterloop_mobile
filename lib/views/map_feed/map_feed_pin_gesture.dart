import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Gives the platform map the gesture unless the second tap is held in place.
class MapFeedPinGesture extends StatefulWidget {
  const MapFeedPinGesture({
    super.key,
    required this.enabled,
    required this.onPin,
    required this.child,
    this.onSecondPressChanged,
  });

  final bool enabled;
  final ValueChanged<Offset> onPin;
  final Widget child;
  final ValueChanged<bool>? onSecondPressChanged;

  @override
  State<MapFeedPinGesture> createState() => _MapFeedPinGestureState();
}

class _MapFeedPinGestureState extends State<MapFeedPinGesture> {
  static const _holdSlop = 8.0;
  static const _tapSeparation = 40.0;
  final _touches = <int>{};
  PointerDownEvent? _tapStart;
  PointerUpEvent? _previousTap;
  int? _secondPress;

  bool _canHold(PointerDownEvent event) {
    final previousTap = _previousTap;
    return widget.enabled &&
        _touches.isEmpty &&
        previousTap != null &&
        event.timeStamp - previousTap.timeStamp <= kDoubleTapTimeout &&
        (event.position - previousTap.position).distance <= _tapSeparation;
  }

  void _down(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    final secondPress = _canHold(event);
    if (secondPress) {
      _secondPress = event.pointer;
      widget.onSecondPressChanged?.call(true);
    }
    _tapStart = _touches.isEmpty && !secondPress ? event : null;
    _previousTap = null;
    _touches.add(event.pointer);
  }

  void _move(PointerMoveEvent event) {
    final start = _tapStart;
    if (start != null &&
        start.pointer == event.pointer &&
        (event.position - start.position).distance > _holdSlop) {
      _tapStart = null;
    }
  }

  void _end(PointerEvent event) {
    _touches.remove(event.pointer);
    if (_secondPress == event.pointer) {
      _secondPress = null;
      widget.onSecondPressChanged?.call(false);
    }
    final start = _tapStart;
    if (start == null || start.pointer != event.pointer) return;
    _tapStart = null;
    if (event is PointerUpEvent &&
        event.timeStamp - start.timeStamp < kDoubleTapTimeout &&
        (event.position - start.position).distance <= _holdSlop) {
      _previousTap = event;
    }
  }

  @override
  void dispose() {
    if (_secondPress != null) widget.onSecondPressChanged?.call(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _end,
        onPointerCancel: _end,
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: {
            _SecondPressHold:
                GestureRecognizerFactoryWithHandlers<_SecondPressHold>(
              _SecondPressHold.new,
              (_SecondPressHold recognizer) => recognizer
                ..canHold = _canHold
                ..onPin = widget.onPin,
            ),
          },
          child: widget.child,
        ),
      );
}

class _SecondPressHold extends OneSequenceGestureRecognizer {
  _SecondPressHold() : super(supportedDevices: {PointerDeviceKind.touch});

  late bool Function(PointerDownEvent) canHold;
  late ValueChanged<Offset> onPin;
  PointerDownEvent? _press;
  ({int pointer, Offset offset})? _pin;
  int? _acceptedPointer;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      canHold(event) && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _press = event;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    final press = _press;
    if (press == null || press.pointer != event.pointer) return;
    final moved = (event.position - press.position).distance >
        _MapFeedPinGestureState._holdSlop;
    final ended = event is PointerUpEvent || event is PointerCancelEvent;
    if (!ended && !moved) return;
    final held = event is PointerUpEvent &&
        !moved &&
        event.timeStamp - press.timeStamp >= kLongPressTimeout;
    _press = null;
    if (held && _acceptedPointer == event.pointer) {
      onPin(event.localPosition);
    } else if (held) {
      _pin = (pointer: event.pointer, offset: event.localPosition);
      resolvePointer(event.pointer, GestureDisposition.accepted);
    } else {
      resolvePointer(event.pointer, GestureDisposition.rejected);
    }
    _acceptedPointer = null;
    stopTrackingPointer(event.pointer);
  }

  @override
  void acceptGesture(int pointer) {
    final pin = _pin;
    if (pin != null && pin.pointer == pointer) {
      _pin = null;
      onPin(pin.offset);
    } else if (_press?.pointer == pointer) {
      _acceptedPointer = pointer;
    }
  }

  @override
  void rejectGesture(int pointer) {
    if (_press?.pointer == pointer) _press = null;
    if (_pin?.pointer == pointer) _pin = null;
    if (_acceptedPointer == pointer) _acceptedPointer = null;
    stopTrackingPointer(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'map pin on held second press';
}
