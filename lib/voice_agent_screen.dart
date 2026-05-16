import 'dart:async';
import 'dart:typed_data';

import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import 'agent_tools.dart';
import 'pcm_audio_output.dart';

class VoiceAgentScreen extends StatefulWidget {
  const VoiceAgentScreen({super.key, this.startupError});

  final Object? startupError;

  @override
  State<VoiceAgentScreen> createState() => _VoiceAgentScreenState();
}

class _VoiceAgentScreenState extends State<VoiceAgentScreen> {
  static const _liveModelName = 'gemini-2.5-flash-native-audio-preview-09-2025';

  final VoiceAgentTools _agentTools = VoiceAgentTools();
  final AudioRecorder _recorder = AudioRecorder();
  final PcmAudioOutput _audioOutput = PcmAudioOutput();
  LiveSession? _session;
  Future<void>? _responseLoop;
  StreamSubscription<Uint8List>? _micSubscription;
  bool _isConnected = false;
  bool _isListening = false;
  String _status = 'Not connected';
  String _lastTranscript = 'No model response yet.';
  String _lastResponseDebug = 'No responses received yet.';
  String _lastToolResult = 'No tool calls yet.';
  int _receivedAudioBytes = 0;
  int _sentAudioBytes = 0;
  int _playedAudioBytes = 0;
  int _receivedResponseCount = 0;

  @override
  void initState() {
    super.initState();

    if (widget.startupError != null) {
      _status = 'Firebase is not configured yet. Run flutterfire configure.';
    }
  }

  @override
  void reassemble() {
    super.reassemble();

    // Flutter web can keep an old State object during hot reload after new
    // fields are added. Reset the counters so debug builds do not render a JS
    // `undefined` value.
    _receivedAudioBytes = 0;
    _sentAudioBytes = 0;
    _playedAudioBytes = 0;
    _receivedResponseCount = 0;
    _lastResponseDebug = 'Hot reloaded. Restart the session to test again.';
  }

  Future<void> _connectToGeminiLive() async {
    if (widget.startupError != null) {
      setState(() {
        _status = 'Firebase setup needed before connecting.';
      });
      return;
    }

    final micPermission = await Permission.microphone.request();

    if (!micPermission.isGranted) {
      setState(() {
        _status = 'Microphone permission denied';
      });
      return;
    }

    try {
      final liveModel = FirebaseAI.googleAI().liveGenerativeModel(
        model: _liveModelName,
        liveGenerationConfig: LiveGenerationConfig(
          responseModalities: [ResponseModalities.audio],
          outputAudioTranscription: AudioTranscriptionConfig(),
        ),
        systemInstruction: Content.system(
          'You are a helpful voice agent. Keep responses short. '
          'Use tools when the user asks you to save a note, create a task, '
          'or list saved notes and tasks. Confirm the result briefly after '
          'the tool response is returned.',
        ),
        tools: _agentTools.tools,
      );

      final session = await liveModel.connect();

      setState(() {
        _session = session;
        _isConnected = true;
        _status = 'Connected to Gemini Live';
      });

      _responseLoop ??= _listenToGeminiResponses(session);
    } catch (error) {
      setState(() {
        _status = 'Connection failed: $error';
      });
    }
  }

  Future<void> _listenToGeminiResponses(LiveSession session) async {
    try {
      while (mounted && identical(session, _session)) {
        await for (final response in session.receive()) {
          if (!mounted || !identical(session, _session)) return;
          _handleLiveResponse(response);
        }
      }
    } catch (error) {
      if (!mounted || !identical(session, _session)) return;

      setState(() {
        _status = 'Response error: $error';
      });
    } finally {
      if (identical(session, _session)) {
        _responseLoop = null;
      }
    }
  }

  void _handleLiveResponse(LiveServerResponse response) {
    final message = response.message;

    switch (message) {
      case LiveServerContent(
        :final modelTurn,
        :final outputTranscription,
        :final turnComplete,
      ):
        final textParts = <String>[];
        var audioBytes = 0;
        String? audioMimeType;

        for (final part in modelTurn?.parts ?? const <Part>[]) {
          switch (part) {
            case TextPart(:final text):
              textParts.add(text);
            case InlineDataPart(:final mimeType, :final bytes):
              audioMimeType = mimeType;
              audioBytes += bytes.length;
              _audioOutput.addChunk(bytes);
            default:
              break;
          }
        }

        setState(() {
          _receivedResponseCount++;
          _receivedAudioBytes += audioBytes;
          _playedAudioBytes += audioBytes;
          if (outputTranscription?.text case final transcript?) {
            _lastTranscript = transcript;
          } else if (textParts.isNotEmpty) {
            _lastTranscript = textParts.join('\n');
          }
          _status = turnComplete == true
              ? 'Gemini finished responding'
              : 'Receiving Gemini response...';
          _lastResponseDebug =
              'responses=$_receivedResponseCount, lastAudioBytes=$audioBytes'
              '${audioMimeType == null ? '' : ', mime=$audioMimeType'}';
        });
      case LiveServerToolCall():
        unawaited(_handleToolCall(message));
      case LiveServerToolCallCancellation():
        setState(() {
          _receivedResponseCount++;
          _lastResponseDebug =
              'responses=$_receivedResponseCount, tool call cancelled';
          _status = 'Gemini cancelled a tool call';
        });
      case GoingAwayNotice(:final timeLeft):
        setState(() {
          _receivedResponseCount++;
          _lastResponseDebug =
              'responses=$_receivedResponseCount, going away notice';
          _status = 'Gemini Live session ending soon: ${timeLeft ?? 'soon'}';
        });
      default:
        setState(() {
          _receivedResponseCount++;
          _lastResponseDebug = 'responses=$_receivedResponseCount, setup event';
          _status = 'Gemini Live setup complete';
        });
    }
  }

  Future<void> _handleToolCall(LiveServerToolCall toolCall) async {
    final session = _session;
    final functionCalls = toolCall.functionCalls;
    if (session == null || functionCalls == null || functionCalls.isEmpty) {
      return;
    }

    final results = <AgentToolResult>[];

    for (final functionCall in functionCalls) {
      results.add(await _agentTools.handleFunctionCall(functionCall));
    }

    await session.sendToolResponse(
      results.map((result) => result.response).toList(),
    );

    if (!mounted) return;

    setState(() {
      _receivedResponseCount++;
      _lastToolResult = results.map((result) => result.summary).join('\n');
      _lastResponseDebug =
          'responses=$_receivedResponseCount, tool responses sent';
      _status = 'Tool call completed';
    });
  }

  Future<void> _startTalking() async {
    if (!_isConnected) {
      await _connectToGeminiLive();
    }

    if (!_isConnected) return;

    setState(() {
      _isListening = true;
      _status = 'Starting microphone stream...';
    });

    try {
      await _audioOutput.startStream();
      await _micSubscription?.cancel();

      if (await _recorder.isRecording()) {
        await _recorder.stop();
      }

      final micStream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 24000,
          numChannels: 1,
          echoCancel: true,
          noiseSuppress: true,
        ),
      );

      _micSubscription = micStream.listen(
        (chunk) {
          if (chunk.isEmpty) return;

          unawaited(
            _session?.sendAudioRealtime(InlineDataPart('audio/pcm', chunk)),
          );

          if (mounted) {
            setState(() {
              _sentAudioBytes += chunk.length;
              _status = 'Streaming microphone to Gemini...';
            });
          }
        },
        onError: (error) {
          if (!mounted) return;

          setState(() {
            _isListening = false;
            _status = 'Microphone stream error: $error';
          });
        },
        cancelOnError: true,
      );
    } catch (error) {
      setState(() {
        _isListening = false;
        _status = 'Could not start microphone: $error';
      });
    }
  }

  Future<void> _sendTextTestPrompt() async {
    if (!_isConnected) {
      await _connectToGeminiLive();
    }

    final session = _session;
    if (session == null) return;

    try {
      await _audioOutput.startStream();
      await session.send(
        input: Content.text(
          'Say hello in one short sentence for a Flutter voice agent demo.',
        ),
        turnComplete: true,
      );

      setState(() {
        _status = 'Sent test prompt to Gemini';
      });
    } catch (error) {
      setState(() {
        _status = 'Send failed: $error';
      });
    }
  }

  Future<void> _sendToolTestPrompt() async {
    if (!_isConnected) {
      await _connectToGeminiLive();
    }

    final session = _session;
    if (session == null) return;

    try {
      await _audioOutput.startStream();
      await session.send(
        input: Content.text(
          'Create a high priority task to prepare the Gemini voice agent demo '
          'tomorrow morning, then briefly confirm it.',
        ),
        turnComplete: true,
      );

      setState(() {
        _status = 'Sent tool test prompt to Gemini';
      });
    } catch (error) {
      setState(() {
        _status = 'Tool test failed: $error';
      });
    }
  }

  Future<void> _stopTalking() async {
    await _micSubscription?.cancel();
    _micSubscription = null;

    if (await _recorder.isRecording()) {
      await _recorder.stop();
    }

    setState(() {
      _isListening = false;
      _status = 'Stopped listening';
    });
  }

  Future<void> _closeSession() async {
    final session = _session;
    await _micSubscription?.cancel();
    _micSubscription = null;

    if (await _recorder.isRecording()) {
      await _recorder.stop();
    }
    await _audioOutput.stopStream();

    setState(() {
      _session = null;
      _isConnected = false;
      _isListening = false;
      _status = 'Session closed';
    });

    await session?.close();
    _responseLoop = null;
  }

  @override
  void dispose() {
    unawaited(_micSubscription?.cancel());
    unawaited(_recorder.dispose());
    unawaited(_audioOutput.dispose());
    unawaited(_session?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: const Color(0xFFF7F7FB),
      appBar: AppBar(
        title: const Text('Gemini Live Voice Agent'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    _isListening ? Icons.mic : Icons.mic_none,
                    size: 100,
                    color: _isListening ? Colors.redAccent : Colors.blueAccent,
                  ),
                  const SizedBox(height: 24),
                  Text(
                    _status,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 16),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Last response',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 8),
                          Text(_lastTranscript),
                          const SizedBox(height: 8),
                          Text('Sent microphone bytes: $_sentAudioBytes'),
                          const SizedBox(height: 8),
                          Text('Received audio bytes: $_receivedAudioBytes'),
                          const SizedBox(height: 8),
                          Text('Played audio bytes: $_playedAudioBytes'),
                          const SizedBox(height: 8),
                          Text(_lastToolResult),
                          const SizedBox(height: 8),
                          Text(_lastResponseDebug),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 32),
                  ElevatedButton.icon(
                    onPressed: _isListening ? _stopTalking : _startTalking,
                    icon: Icon(_isListening ? Icons.stop : Icons.mic),
                    label: Text(
                      _isListening ? 'Stop Talking' : 'Start Talking',
                    ),
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size(double.infinity, 54),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: _sendTextTestPrompt,
                    icon: const Icon(Icons.chat_bubble_outline),
                    label: const Text('Send Text Test Prompt'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(double.infinity, 54),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: _sendToolTestPrompt,
                    icon: const Icon(Icons.checklist_outlined),
                    label: const Text('Create Task With Tool'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(double.infinity, 54),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _closeSession,
                    icon: const Icon(Icons.close),
                    label: const Text('Close Session'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(double.infinity, 54),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
