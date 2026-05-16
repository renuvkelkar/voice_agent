import 'dart:typed_data';

import 'package:flutter_soloud/flutter_soloud.dart';

class PcmAudioOutput {
  AudioSource? _stream;
  SoundHandle? _handle;
  bool _initialized = false;
  bool _disabled = false;

  Future<void> init() async {
    if (_initialized || _disabled) return;

    try {
      await SoLoud.instance.init(sampleRate: 24000, channels: Channels.mono);
      _initialized = true;
    } catch (_) {
      _disabled = true;
      rethrow;
    }
  }

  Future<void> startStream() async {
    if (_disabled) return;

    try {
      await init();
    } catch (_) {
      return;
    }

    if (_disabled) return;

    await stopStream();

    try {
      final stream = SoLoud.instance.setBufferStream(
        bufferingType: BufferingType.released,
        bufferingTimeNeeds: 0,
        sampleRate: 24000,
        channels: Channels.mono,
        format: BufferType.s16le,
      );

      _stream = stream;
      _handle = await SoLoud.instance.play(stream);
    } catch (_) {
      _stream = null;
      _handle = null;
      _disabled = true;
    }
  }

  void addChunk(Uint8List chunk) {
    final stream = _stream;
    if (_disabled || stream == null || chunk.isEmpty) return;

    SoLoud.instance.addAudioDataStream(stream, chunk);
  }

  Future<void> stopStream() async {
    final stream = _stream;
    final handle = _handle;

    _stream = null;
    _handle = null;

    if (_disabled || !_initialized || stream == null) return;

    SoLoud.instance.setDataIsEnded(stream);

    if (handle != null && SoLoud.instance.getIsValidVoiceHandle(handle)) {
      await SoLoud.instance.stop(handle);
    }
  }

  Future<void> dispose() async {
    await stopStream();

    if (!_disabled && _initialized) {
      await SoLoud.instance.disposeAllSources();
      SoLoud.instance.deinit();
      _initialized = false;
    }
  }
}
