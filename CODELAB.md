# Build a Flutter Gemini Live Voice Agent

This codelab records the project setup step by step so it can become an article
or workshop later.

## What We Are Building

A beginner-friendly Flutter app that opens a Gemini Live session with Firebase AI
Logic. The first working version connects to Gemini Live and sends a text test
prompt. The next version will stream microphone PCM audio to Gemini and play the
PCM audio response.

```text
Flutter app
  -> Firebase AI Logic
  -> Gemini Live API
  -> audio/text response back to Flutter
```

## Prerequisites

- Flutter installed and working.
- A Firebase project.
- Firebase CLI installed.
- FlutterFire CLI installed.

```sh
npm install -g firebase-tools
dart pub global activate flutterfire_cli
firebase login
```

## Step 1: Create or Open the Flutter Project

For a brand new project:

```sh
flutter create voice_agent
cd voice_agent
```

This repository already contains the Flutter project, so we continued from the
existing app instead of creating a nested project.

## Step 2: Add Firebase and Voice Dependencies

The app needs Firebase Core, Firebase AI Logic, and microphone permissions:

```sh
flutter pub add firebase_core firebase_ai permission_handler
```

Current dependency versions in this project:

```yaml
dependencies:
  firebase_core: ^4.7.0
  firebase_ai: ^3.11.0
  permission_handler: ^12.0.1
```

## Step 3: Configure Firebase

Connect the Flutter app to your Firebase project:

```sh
flutterfire configure
```

Then open the Firebase console:

1. Select your Firebase project.
2. Go to **Build > Firebase AI Logic**.
3. Enable Firebase AI Logic.
4. Choose the Gemini Developer API for the beginner/demo version.

Gemini Live through Firebase AI Logic is preview functionality, so treat this
project as a learning/demo app first.

## Step 4: Add Microphone Permissions

Android permission in `android/app/src/main/AndroidManifest.xml`:

```xml
<uses-permission android:name="android.permission.RECORD_AUDIO" />
```

iOS permission in `ios/Runner/Info.plist`:

```xml
<key>NSMicrophoneUsageDescription</key>
<string>This app needs microphone access to talk to the Gemini voice agent.</string>
```

## Step 5: Initialize Firebase

The app initializes Firebase before rendering the UI:

```dart
await Firebase.initializeApp();
```

If Firebase is not configured yet, the app still opens and shows a setup message
instead of crashing. After running `flutterfire configure`, restart the app.

## Step 6: Create the Gemini Live Screen

The starter screen lives in `lib/voice_agent_screen.dart`.

It currently does four things:

- Requests microphone permission.
- Creates a Firebase AI Logic `LiveGenerativeModel`.
- Opens a `LiveSession` WebSocket connection with `liveModel.connect()`.
- Sends a text test prompt so we can verify the Live session before adding PCM
  microphone streaming.

Core Gemini Live setup:

```dart
final liveModel = FirebaseAI.googleAI().liveGenerativeModel(
  model: 'gemini-2.5-flash-native-audio-preview-09-2025',
  liveGenerationConfig: LiveGenerationConfig(
    responseModalities: [ResponseModalities.audio],
    outputAudioTranscription: AudioTranscriptionConfig(),
  ),
  systemInstruction: Content.system(
    'You are a helpful voice agent. Keep responses short.',
  ),
);

final session = await liveModel.connect();
```

Text test prompt:

```dart
await session.send(
  input: Content.text(
    'Say hello in one short sentence for a Flutter voice agent demo.',
  ),
  turnComplete: true,
);
```

## Step 7: Run the First Test

Start the app:

```sh
flutter run
```

Then:

1. Tap **Start Talking** to connect, request microphone permission, and start
   streaming 24 kHz mono PCM microphone chunks.
2. Speak into the microphone.
3. Tap **Stop Talking** to stop recording.
4. Confirm the app receives and plays Gemini's audio response.

When the microphone stream is active, the browser should show its microphone
indicator and **Sent microphone bytes** should increase in the app.

## Microphone PCM Streaming

The app uses the `record` package to capture raw PCM audio:

```dart
final micStream = await _recorder.startStream(
  const RecordConfig(
    encoder: AudioEncoder.pcm16bits,
    sampleRate: 24000,
    numChannels: 1,
    echoCancel: true,
    noiseSuppress: true,
  ),
);
```

Each chunk is sent to Gemini Live:

```dart
await session.sendAudioRealtime(
  InlineDataPart('audio/pcm', pcmChunk),
);
```

When the user taps **Stop Talking**, the app stops the microphone stream. Do not
send an extra empty `turnComplete` message after realtime audio; Gemini Live can
reject that as an invalid argument.

## Play Gemini Audio

The app uses `flutter_soloud` to play Gemini's returned PCM audio stream. Gemini
returns audio as `InlineDataPart` chunks, and the app feeds each chunk into a
24 kHz mono signed-16-bit PCM output stream:

```dart
case InlineDataPart(:final bytes):
  audioOutput.addChunk(bytes);
```

For Flutter web, `flutter_soloud` also needs its WASM bootstrap scripts in
`web/index.html`:

```html
<script src="assets/packages/flutter_soloud/web/libflutter_soloud_plugin.js" defer></script>
<script src="assets/packages/flutter_soloud/web/init_module.dart.js" defer></script>
```

The UI tracks:

- **Sent microphone bytes**: microphone data sent to Gemini.
- **Received audio bytes**: audio data returned by Gemini.
- **Played audio bytes**: audio data handed to the PCM player.

## Add An Agent Tool

The app now has a separate tool layer in `lib/agent_tools.dart`. This keeps
tool declarations and tool execution out of the UI screen.

The first tools are real voice-agent actions:

- `create_note`: save a dictated note.
- `create_task`: create a todo item from a voice request.
- `list_saved_items`: list notes and tasks saved in this session.

For example, `create_task` is declared like this:

```dart
Tool.functionDeclarations([
  FunctionDeclaration(
    'create_task',
    'Create a todo task from the user voice request.',
    parameters: {
      'title': Schema.string(description: 'The task to remember.'),
      'dueDate': Schema.string(
        description: 'Optional due date or time in natural language.',
      ),
      'priority': Schema.enumString(
        enumValues: ['low', 'medium', 'high'],
        description: 'Optional task priority.',
      ),
    },
    optionalParameters: ['dueDate', 'priority'],
  ),
])
```

The Live model receives the tool list when the session is created:

```dart
final liveModel = FirebaseAI.googleAI().liveGenerativeModel(
  model: modelName,
  liveGenerationConfig: config,
  tools: agentTools.tools,
);
```

When Gemini asks for a tool call, the app executes it locally and sends the
result back:

```dart
final result = await agentTools.handleFunctionCall(functionCall);
await session.sendToolResponse([result.response]);
```

Use **Create Task With Tool** to ask Gemini to call `create_task`.

## Next Step: Polish the Voice UX

The app can now capture microphone audio, send it to Gemini Live, and play the
returned audio. Next improvements:

- Add a visible "Gemini is speaking" state.
- Disable buttons while connecting.
- Add a simple transcript history.
- Add better error messages for unsupported browsers or denied permissions.
