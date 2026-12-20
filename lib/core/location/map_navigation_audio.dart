import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum MapNavigationAudioMode {
  voice('Voice'),
  tone('Tone'),
  off('Off');

  const MapNavigationAudioMode(this.label);
  final String label;
}

class MapNavigationVoice {
  const MapNavigationVoice(this.name, this.locale, this.identifier);

  final String name;
  final String locale;
  final String? identifier;
  String get id => identifier ?? '$locale/$name';
  String get label => '$name ($locale)';

  Map<String, String> get platformVoice => {
        'name': name,
        'locale': locale,
        if (identifier != null) 'identifier': identifier!,
      };
}

class MapNavigationAudio extends ChangeNotifier {
  static const _modeKey = 'map_feed_navigation_audio_mode';
  static const _voiceKey = 'map_feed_navigation_voice';
  static const _sample = 'In 200 meters. Turn right onto Fifth Avenue.';

  MapNavigationAudioMode _mode = MapNavigationAudioMode.voice;
  MapNavigationAudioMode get mode => _mode;
  String? _voiceId;
  String? get voiceId => _voiceId;

  Future<void>? _loading;
  bool _loaded = false;
  bool get loaded => _loaded;
  bool _disposed = false;
  FlutterTts? _speech;
  AudioPlayer? _tone;
  bool _iosSpeechSession = false;
  bool _playingVoice = false;
  bool _playingTone = false;
  bool _guidanceRequested = false;
  int _request = 0;
  Future<void> _playbackQueue = Future<void>.value();
  List<MapNavigationVoice>? _voices;

  bool get supported => !kIsWeb && (_android || _ios);
  bool get _android => defaultTargetPlatform == TargetPlatform.android;
  bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getString(_modeKey);
      _mode = MapNavigationAudioMode.values
              .where((mode) => mode.name == value)
              .firstOrNull ??
          MapNavigationAudioMode.voice;
      final id = prefs.getString(_voiceKey);
      _voiceId = id == '' ? null : id;
    } on Exception {
      // The default stays available if local preferences cannot be loaded.
    }
    _loaded = true;
    if (!_disposed) notifyListeners();
  }

  Future<void> setMode(MapNavigationAudioMode value) async {
    await load();
    if (mode == value || _disposed) return;
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_modeKey, value.name)) {
      await prefs.reload();
      throw Exception('Couldn’t save navigation audio.');
    }
    _mode = value;
    unawaited(stop());
    if (!_disposed) notifyListeners();
  }

  Future<void> setVoice(String? id) async {
    await load();
    if (voiceId == id || _disposed) return;
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_voiceKey, id ?? '')) {
      await prefs.reload();
      throw Exception('Couldn’t save the navigation voice.');
    }
    _voiceId = id;
    unawaited(stop());
    if (!_disposed) notifyListeners();
  }

  Future<List<MapNavigationVoice>> availableVoices(
      {bool refresh = false}) async {
    if (!supported || _disposed) return [];
    final cached = _voices;
    if (!refresh && cached != null) return cached;
    try {
      final raw = await (_speech ??= FlutterTts()).getVoices;
      if (raw is! List) return [];
      final voices = <String, MapNavigationVoice>{};
      for (final entry in raw.whereType<Map>()) {
        final name = entry['name'];
        final locale = entry['locale'];
        final network = entry['network_required'];
        final features = entry['features'];
        if (name is! String ||
            locale is! String ||
            locale.toLowerCase().split(RegExp('[-_]')).first != 'en' ||
            network == true ||
            network == '1' ||
            features.toString().contains('notInstalled')) {
          continue;
        }
        final voice =
            MapNavigationVoice(name, locale, entry['identifier'] as String?);
        voices[voice.id] = voice;
      }
      return _voices = voices.values.toList()
        ..sort((a, b) => a.label.compareTo(b.label));
    } on Exception {
      return [];
    }
  }

  Future<bool> playSample() => _play(_sample, guidance: false);

  Future<bool> playGuidance(String instruction) =>
      _play(instruction, guidance: true);

  Future<bool> _play(String text, {required bool guidance}) async {
    if (!supported ||
        !_loaded ||
        _disposed ||
        mode == MapNavigationAudioMode.off) {
      return false;
    }
    final request = ++_request;
    _guidanceRequested = guidance;
    bool isCurrent() => !_disposed && request == _request;

    return _enqueue(() async {
      if (!isCurrent()) return false;
      try {
        await _stopPlayback();
        if (!isCurrent()) return false;
        if (mode == MapNavigationAudioMode.tone) {
          final player = _tone ??= AudioPlayer();
          await player.setAudioContext(AudioContext(
            android: const AudioContextAndroid(
              contentType: AndroidContentType.sonification,
              usageType: AndroidUsageType.assistanceNavigationGuidance,
              audioFocus: AndroidAudioFocus.none,
            ),
            iOS: AudioContextIOS(
              category: AVAudioSessionCategory.playback,
              options: const {AVAudioSessionOptions.mixWithOthers},
            ),
          ));
          if (!isCurrent()) return false;
          _playingTone = true;
          await player.play(AssetSource('sounds/navigation_chime.wav'));
          return true;
        }

        final speech = _speech ??= FlutterTts();
        if (!await _selectVoice(speech) || !isCurrent()) return false;
        if (_android) {
          await speech.setAudioAttributesForNavigation();
        } else {
          await speech.setIosAudioCategory(
            IosTextToSpeechAudioCategory.playback,
            [
              IosTextToSpeechAudioCategoryOptions.duckOthers,
              IosTextToSpeechAudioCategoryOptions
                  .interruptSpokenAudioAndMixWithOthers,
            ],
            IosTextToSpeechAudioMode.voicePrompt,
          );
          if (!isCurrent()) return false;
          _iosSpeechSession = await speech.setSharedInstance(true) == 1;
          speech.setCompletionHandler(() => _iosSpeechSession = false);
        }
        if (!isCurrent()) return false;
        _playingVoice = true;
        final started = await speech.speak(text, focus: _android) == 1;
        if (!started) await _stopPlayback();
        return started;
      } on Exception {
        await _stopPlayback();
        return false;
      }
    });
  }

  Future<bool> _selectVoice(FlutterTts speech) async {
    final voices = await availableVoices();
    if (voices.isEmpty) return false;
    final selected = voices.where((voice) => voice.id == voiceId).firstOrNull;
    if (selected != null &&
        await speech.setVoice(selected.platformVoice) == 1) {
      return true;
    }
    final defaultVoice = _android ? await speech.getDefaultVoice : null;
    final locale =
        WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag();
    final system = defaultVoice is Map
        ? voices
            .where((voice) =>
                voice.name == defaultVoice['name'] &&
                voice.locale == defaultVoice['locale'])
            .firstOrNull
        : null;
    final fallback = system ??
        voices.where((voice) => voice.locale == locale).firstOrNull ??
        voices.where((voice) => voice.locale == 'en-US').firstOrNull ??
        voices.first;
    return await speech.setVoice(fallback.platformVoice) == 1;
  }

  Future<void> stopGuidance() async {
    if (_guidanceRequested) await stop();
  }

  Future<void> stopSample() async {
    if (!_guidanceRequested && _request != 0) await stop();
  }

  Future<void> stop() {
    _request++;
    _guidanceRequested = false;
    return _enqueue(_stopPlayback);
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final next = _playbackQueue.then((_) => action());
    _playbackQueue =
        next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  Future<void> _stopPlayback() async {
    try {
      if (_playingVoice) {
        _playingVoice = false;
        await _speech?.stop();
      }
      if (_iosSpeechSession) {
        _iosSpeechSession = false;
        await _speech?.setSharedInstance(false);
      }
      if (_playingTone) {
        _playingTone = false;
        await _tone?.stop();
      }
    } on Exception {
      // Audio can be interrupted by the system or the player can detach.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop().then((_) => _tone?.dispose()));
    super.dispose();
  }
}

class MapNavigationAudioScope extends InheritedNotifier<MapNavigationAudio> {
  const MapNavigationAudioScope({
    super.key,
    required MapNavigationAudio super.notifier,
    required super.child,
  });

  static MapNavigationAudio? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<MapNavigationAudioScope>()
      ?.notifier;
}
