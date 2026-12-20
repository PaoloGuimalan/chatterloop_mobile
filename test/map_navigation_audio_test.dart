import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/location/map_navigation_audio.dart';
import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:chatterloop_app/views/map_feed/map_navigation_cue.dart';
import 'package:chatterloop_app/views/settings/map_navigation_audio_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:shared_preferences/shared_preferences.dart';

MapRoute _route() => MapRoute(
      points: const [LatLng(14.5, 121), LatLng(14.49, 121)],
      steps: const [
        MapRouteStep('Head south.', 'depart', 0, 1),
        MapRouteStep('Turn right onto Fifth Avenue.', 'turn_right', 1, 1),
        MapRouteStep('You have arrived at your destination.', 'arrive', 1, 1),
      ],
      meters: 1000,
      seconds: 120,
      label: 'Recommended',
      reason: '',
      hasTolls: false,
      usesFerry: false,
    );

void main() {
  test('audio cues wait for a speed-based distance and play once per maneuver',
      () {
    final tracker = MapNavigationCue();
    final route = _route();
    expect(tracker.setRoute(route), isTrue);
    String? cue(double distance,
            {double speed = 14,
            MapTransport transport = MapTransport.car,
            int step = 1}) =>
        tracker.take(
          stepIndex: step,
          meters: distance,
          speedMetersPerSecond: speed,
          transport: transport,
        );

    expect(cue(10000), isNull);
    expect(cue(175), isNull);
    expect(cue(160), 'In 160 meters. Turn right onto Fifth Avenue.');
    expect(cue(170), isNull);
    expect(cue(145), isNull);
    expect(tracker.setRoute(route), isFalse);
    expect(cue(50), isNull);
    expect(cue(42, step: 2), 'You’ll arrive at your destination in 42 meters.');

    expect(tracker.setRoute(_route()), isTrue);
    expect(cue(420, speed: 30), isNull);
    expect(cue(350, speed: 30), isNotNull);
    expect(tracker.setRoute(_route()), isTrue);
    expect(cue(45, speed: 1.5, transport: MapTransport.walk), isNull);
    expect(cue(24, speed: 1.5, transport: MapTransport.walk), isNotNull);
    expect(tracker.setRoute(null), isTrue);
    expect(cue(20), isNull);
  });

  testWidgets('Audio & Sound saves selections and previews the installed voice',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final calls = <MethodCall>[];
    const channel = MethodChannel('flutter_tts');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'getVoices' => [
            {
              'name': 'English voice',
              'locale': 'en-PH',
              'network_required': '0'
            },
            {
              'name': 'Network voice',
              'locale': 'en-US',
              'network_required': '1'
            },
            {
              'name': 'Spanish voice',
              'locale': 'es-ES',
              'network_required': '0'
            },
          ],
        'getDefaultVoice' => {'name': 'English voice', 'locale': 'en-PH'},
        _ => 1,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final audio = MapNavigationAudio();
    addTearDown(audio.dispose);
    await audio.load();
    await tester.pumpWidget(MapNavigationAudioScope(
      notifier: audio,
      child: MaterialApp(
        theme: buildCLTheme(Brightness.light),
        home: const MapNavigationAudioScreen(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Audio & Sound'), findsOneWidget);
    expect(audio.mode, MapNavigationAudioMode.voice);
    expect((await audio.availableVoices()).map((voice) => voice.name),
        ['English voice']);
    await tester.tap(find.text('System default'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English voice (en-PH)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play sample'));
    await tester.pumpAndSettle();
    final utterance = calls.singleWhere((call) => call.method == 'speak');
    expect(utterance.arguments.toString(), contains('In 200 meters'));

    await tester.tap(find.text('Tone'));
    await tester.pumpAndSettle();
    expect(audio.mode, MapNavigationAudioMode.tone);
    expect(find.text('System default'), findsNothing);
    await tester.tap(find.text('Off'));
    await tester.pumpAndSettle();
    expect(find.text('Play sample'), findsNothing);
    expect(await audio.playGuidance('Turn right.'), isFalse);
    final restored = MapNavigationAudio();
    addTearDown(restored.dispose);
    await restored.load();
    expect(restored.mode, MapNavigationAudioMode.off);
    expect(restored.voiceId, 'en-PH/English voice');
    expect(calls.where((call) => call.method == 'speak'), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
