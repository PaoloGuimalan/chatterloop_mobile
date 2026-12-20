import 'dart:async';

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/location/map_navigation_audio.dart';
import 'package:flutter/material.dart';

class MapNavigationAudioScreen extends StatefulWidget {
  const MapNavigationAudioScreen({super.key});

  @override
  State<MapNavigationAudioScreen> createState() =>
      _MapNavigationAudioScreenState();
}

class _MapNavigationAudioScreenState extends State<MapNavigationAudioScreen> {
  MapNavigationAudio? _audio;
  Future<List<MapNavigationVoice>>? _voices;
  bool _saving = false;
  bool _sampling = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final audio = MapNavigationAudioScope.maybeOf(context);
    if (_audio != audio) {
      _audio = audio;
      _voices = null;
      if (audio != null) unawaited(audio.load());
    }
  }

  Future<void> _save(Future<void> Function() save) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await save();
    } on Exception {
      if (mounted) _showMessage('Couldn’t save the navigation audio setting.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _playSample(MapNavigationAudio audio) async {
    if (_sampling) return;
    setState(() => _sampling = true);
    final played = await audio.playSample();
    if (!mounted) return;
    setState(() => _sampling = false);
    if (!played) {
      _showMessage(audio.mode == MapNavigationAudioMode.voice
          ? 'Couldn’t play a voice. Check the installed English voices on your phone.'
          : 'Couldn’t play the navigation tone.');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    final audio = _audio;
    if (audio != null) unawaited(audio.stopSample());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final audio = _audio;
    final palette = cl(context);
    return CLScreen(
      appBar: AppBar(title: const Text('Audio & Sound')),
      backgroundColor: palette.bg,
      body: audio == null || !audio.loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('Navigation audio',
                    style: TextStyle(
                      fontSize: CLType.bodySm,
                      fontWeight: FontWeight.w700,
                      color: palette.text2,
                    )),
                const SizedBox(height: 8),
                CLCard(
                  padding: EdgeInsets.zero,
                  child: Material(
                    type: MaterialType.transparency,
                    borderRadius: BorderRadius.circular(CLRadii.md),
                    clipBehavior: Clip.antiAlias,
                    child: Column(children: [
                      for (final option in MapNavigationAudioMode.values) ...[
                        if (option != MapNavigationAudioMode.voice)
                          Divider(
                              height: 1,
                              indent: 14,
                              endIndent: 14,
                              color: palette.border),
                        _modeTile(audio, option, palette),
                      ],
                    ]),
                  ),
                ),
                if (audio.mode != MapNavigationAudioMode.off) ...[
                  const SizedBox(height: 18),
                  if (audio.mode == MapNavigationAudioMode.voice)
                    _voicePicker(audio, palette),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Play sample'),
                      onPressed: _sampling || _saving || !audio.supported
                          ? null
                          : () => _playSample(audio),
                    ),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _modeTile(
    MapNavigationAudio audio,
    MapNavigationAudioMode mode,
    CLPalette palette,
  ) {
    final (icon, description) = switch (mode) {
      MapNavigationAudioMode.voice => (
          Icons.record_voice_over_outlined,
          'Read the upcoming direction aloud.',
        ),
      MapNavigationAudioMode.tone => (
          Icons.notifications_none_rounded,
          'Play a double chime as you approach the maneuver.',
        ),
      MapNavigationAudioMode.off => (
          Icons.volume_off_outlined,
          'Silence navigation audio.',
        ),
    };
    final selected = audio.mode == mode;
    return Semantics(
      selected: selected,
      child: ListTile(
        leading: Icon(icon, color: selected ? palette.brand : palette.text2),
        title: Text(mode.label,
            style: const TextStyle(
                fontSize: CLType.title, fontWeight: FontWeight.w600)),
        subtitle: Text(description,
            style: TextStyle(fontSize: CLType.caption, color: palette.text2)),
        trailing: Icon(
          selected ? Icons.check_circle : Icons.radio_button_unchecked,
          size: 21,
          color: selected ? palette.brand : palette.text3,
        ),
        onTap: _saving ? null : () => _save(() => audio.setMode(mode)),
      ),
    );
  }

  Widget _voicePicker(MapNavigationAudio audio, CLPalette palette) =>
      FutureBuilder<List<MapNavigationVoice>>(
        future: _voices ??= audio.availableVoices(refresh: true),
        builder: (context, snapshot) {
          final voices = snapshot.data ?? const <MapNavigationVoice>[];
          final voiceId = voices.any((voice) => voice.id == audio.voiceId)
              ? audio.voiceId!
              : '';
          return CLCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: voiceId,
                isExpanded: true,
                iconEnabledColor: palette.text2,
                items: [
                  const DropdownMenuItem(
                      value: '', child: Text('System default')),
                  for (final voice in voices)
                    DropdownMenuItem(
                      value: voice.id,
                      child: Text(voice.label,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: _saving || voices.isEmpty
                    ? null
                    : (id) => _save(() => audio.setVoice(id == '' ? null : id)),
              ),
            ),
          );
        },
      );
}
