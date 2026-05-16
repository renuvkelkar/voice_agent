import 'package:firebase_ai/firebase_ai.dart';

class VoiceNote {
  const VoiceNote({required this.id, required this.title, required this.body});

  final String id;
  final String title;
  final String body;
}

class VoiceTask {
  const VoiceTask({
    required this.id,
    required this.title,
    this.dueDate,
    this.priority,
  });

  final String id;
  final String title;
  final String? dueDate;
  final String? priority;
}

class AgentToolResult {
  const AgentToolResult({required this.response, required this.summary});

  final FunctionResponse response;
  final String summary;
}

class VoiceAgentTools {
  final List<VoiceNote> _notes = [];
  final List<VoiceTask> _tasks = [];
  int _nextNoteId = 1;
  int _nextTaskId = 1;

  List<Tool> get tools => [
    Tool.functionDeclarations([
      FunctionDeclaration(
        'create_note',
        'Save a note dictated by the user.',
        parameters: {
          'title': Schema.string(description: 'Short title for the note.'),
          'body': Schema.string(description: 'Full note content to save.'),
        },
      ),
      FunctionDeclaration(
        'create_task',
        'Create a todo task from the user voice request.',
        parameters: {
          'title': Schema.string(description: 'The task to remember.'),
          'dueDate': Schema.string(
            description:
                'Optional due date or time in natural language, for example tomorrow 9am.',
          ),
          'priority': Schema.enumString(
            enumValues: ['low', 'medium', 'high'],
            description: 'Optional task priority.',
          ),
        },
        optionalParameters: ['dueDate', 'priority'],
      ),
      FunctionDeclaration(
        'list_saved_items',
        'List the notes and tasks currently saved by this voice agent.',
        parameters: {},
      ),
    ]),
  ];

  Future<AgentToolResult> handleFunctionCall(FunctionCall functionCall) async {
    switch (functionCall.name) {
      case 'create_note':
        return _createNote(functionCall);
      case 'create_task':
        return _createTask(functionCall);
      case 'list_saved_items':
        return _listSavedItems(functionCall);
      default:
        final response = FunctionResponse(functionCall.name, {
          'ok': false,
          'error': 'Unknown tool: ${functionCall.name}',
        }, id: functionCall.id);

        return AgentToolResult(
          response: response,
          summary: 'Unknown tool requested: ${functionCall.name}',
        );
    }
  }

  AgentToolResult _createNote(FunctionCall functionCall) {
    final args = functionCall.args;
    final title = _readString(args['title']) ?? 'Untitled note';
    final body = _readString(args['body']) ?? '';
    final note = VoiceNote(id: 'note-${_nextNoteId++}', title: title, body: body);

    _notes.add(note);

    final responseBody = {
      'ok': true,
      'type': 'note',
      'id': note.id,
      'title': note.title,
      'body': note.body,
      'message': 'Saved note "${note.title}".',
    };

    return AgentToolResult(
      response: FunctionResponse(
        functionCall.name,
        responseBody,
        id: functionCall.id,
      ),
      summary: 'Created note: ${note.title}',
    );
  }

  AgentToolResult _createTask(FunctionCall functionCall) {
    final args = functionCall.args;
    final title = _readString(args['title']) ?? 'Untitled task';
    final dueDate = _readString(args['dueDate']);
    final priority = _readString(args['priority']);
    final task = VoiceTask(
      id: 'task-${_nextTaskId++}',
      title: title,
      dueDate: dueDate,
      priority: priority,
    );

    _tasks.add(task);

    final responseBody = {
      'ok': true,
      'type': 'task',
      'id': task.id,
      'title': task.title,
      if (task.dueDate != null) 'dueDate': task.dueDate,
      if (task.priority != null) 'priority': task.priority,
      'message': 'Created task "${task.title}".',
    };

    return AgentToolResult(
      response: FunctionResponse(
        functionCall.name,
        responseBody,
        id: functionCall.id,
      ),
      summary: 'Created task: ${task.title}',
    );
  }

  AgentToolResult _listSavedItems(FunctionCall functionCall) {
    final responseBody = {
      'ok': true,
      'notes': _notes
          .map((note) => {
            'id': note.id,
            'title': note.title,
            'body': note.body,
          })
          .toList(),
      'tasks': _tasks
          .map((task) => {
            'id': task.id,
            'title': task.title,
            if (task.dueDate != null) 'dueDate': task.dueDate,
            if (task.priority != null) 'priority': task.priority,
          })
          .toList(),
    };

    return AgentToolResult(
      response: FunctionResponse(
        functionCall.name,
        responseBody,
        id: functionCall.id,
      ),
      summary: 'Listed ${_notes.length} notes and ${_tasks.length} tasks',
    );
  }

  String? _readString(Object? value) {
    if (value is String && value.isNotEmpty) return value;
    return null;
  }
}
