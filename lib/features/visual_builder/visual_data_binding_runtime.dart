import 'dart:async';
import 'dart:convert';

import 'visual_preview_runtime.dart';

enum VisualMockApiState { loading, success, error }

class VisualMockEndpoint {
  const VisualMockEndpoint({
    required this.id, required this.name, required this.method, required this.path,
    required this.delayMs, required this.successStatus, required this.successJson,
    required this.errorStatus, required this.errorMessage,
  });
  final String id, name, method, path, successJson, errorMessage;
  final int delayMs, successStatus, errorStatus;

  Map<String, dynamic> toJson() => {
    'id': id, 'name': name, 'method': method, 'path': path, 'delayMs': delayMs,
    'successStatus': successStatus, 'successJson': successJson,
    'errorStatus': errorStatus, 'errorMessage': errorMessage,
  };

  factory VisualMockEndpoint.fromJson(Map<String, dynamic> json) {
    final endpoint = VisualMockEndpoint(
      id: json['id']?.toString() ?? '', name: json['name']?.toString() ?? '',
      method: (json['method']?.toString() ?? 'GET').toUpperCase(),
      path: json['path']?.toString() ?? '/',
      delayMs: ((json['delayMs'] as num?)?.toInt() ?? 300).clamp(0, 30000).toInt(),
      successStatus: (json['successStatus'] as num?)?.toInt() ?? 200,
      successJson: json['successJson']?.toString() ?? '{}',
      errorStatus: (json['errorStatus'] as num?)?.toInt() ?? 500,
      errorMessage: json['errorMessage']?.toString() ?? 'Mock API error',
    );
    endpoint.validate();
    return endpoint;
  }

  void validate() {
    if (id.trim().isEmpty || name.trim().isEmpty) throw const FormatException('Mock endpoint requires an ID and a name.');
    if (!RegExp(r'^[A-Z]+$').hasMatch(method) || !path.startsWith('/') || path.contains('://')) {
      throw const FormatException('Mock endpoint method or local path is invalid.');
    }
    if (successStatus != 200 || !{400, 500}.contains(errorStatus)) throw const FormatException('Use Success 200 and Error 400 or 500.');
    final decoded = jsonDecode(successJson);
    if (decoded is! Map && decoded is! List) throw const FormatException('Success JSON must be an object or a list.');
    if (delayMs < 0 || delayMs > 30000) throw const FormatException('Mock delay must be between 0 and 30000 ms.');
  }
}

class VisualMockApiResult {
  const VisualMockApiResult({required this.state, required this.statusCode, this.data, this.errorMessage, required this.durationMs});
  final VisualMockApiState state;
  final int statusCode;
  final Object? data;
  final String? errorMessage;
  final int durationMs;
  bool get isSuccess => state == VisualMockApiState.success;
}

class VisualMockApiSimulator {
  Future<VisualMockApiResult> execute(VisualMockEndpoint endpoint, {
    required bool succeed, void Function(VisualMockApiResult loading)? onLoading,
  }) async {
    endpoint.validate();
    final watch = Stopwatch()..start();
    onLoading?.call(const VisualMockApiResult(state: VisualMockApiState.loading, statusCode: 0, durationMs: 0));
    if (endpoint.delayMs > 0) await Future<void>.delayed(Duration(milliseconds: endpoint.delayMs));
    watch.stop();
    if (!succeed) return VisualMockApiResult(
      state: VisualMockApiState.error, statusCode: endpoint.errorStatus,
      errorMessage: endpoint.errorMessage, durationMs: watch.elapsedMilliseconds,
    );
    return VisualMockApiResult(
      state: VisualMockApiState.success, statusCode: endpoint.successStatus,
      data: jsonDecode(endpoint.successJson), durationMs: watch.elapsedMilliseconds,
    );
  }
}

class VisualDataBindingResolver {
  const VisualDataBindingResolver();

  Object? resolvePath(Object? source, String path, {Map<String, Object?> scope = const {}}) {
    var normalized = path.trim();
    final dollar = String.fromCharCode(36);
    if (normalized.startsWith('{{') && normalized.endsWith('}}') && normalized.length >= 4) {
      normalized = normalized.substring(2, normalized.length - 2).trim();
    }
    if (normalized.startsWith(dollar + '.')) normalized = normalized.substring(2);
    if (normalized == dollar) return source;
    if (normalized.isEmpty) return null;
    final segments = normalized
        .replaceAllMapped(RegExp(r'\[(\d+)\]'), (match) => '.' + match.group(1)!)
        .split('.')
        .where((part) => part.isNotEmpty);
    Object? current;
    var first = true;
    for (final segment in segments) {
      if (first && scope.containsKey(segment)) {
        current = scope[segment];
      } else if (first) {
        current = _read(source, segment);
      } else {
        current = _read(current, segment);
      }
      first = false;
      if (current == null) return null;
    }
    return current;
  }

  Object? _read(Object? source, String key) {
    if (source is Map) return source[key];
    if (source is List) {
      final index = int.tryParse(key);
      if (index != null && index >= 0 && index < source.length) return source[index];
    }
    return null;
  }

  String interpolate(String template, Object? source, {Map<String, Object?> scope = const {}}) {
    return template.replaceAllMapped(RegExp(r'\{\{\s*([A-Za-z_][A-Za-z0-9_.\[\]]*)\s*\}\}'),
      (match) => resolvePath(source, match.group(1)!, scope: scope)?.toString() ?? '');
  }

  Object? extractField(Object? source, String path, {Map<String, Object?> scope = const {}}) =>
      resolvePath(source, path, scope: scope);

  List<Map<String, Object?>> expandList(Object? source, String path) {
    final value = resolvePath(source, path);
    if (value is! List) return const [];
    return value.whereType<Map>().map((item) => Map<String, Object?>.from(item)).toList();
  }
}

class VisualMockApiExecution {
  const VisualMockApiExecution({required this.runtimeResult, required this.apiResults, required this.states});
  final VisualPreviewResult runtimeResult;
  final Map<String, VisualMockApiResult> apiResults;
  final List<VisualMockApiState> states;
}

class VisualMockApiAstExecutor {
  VisualMockApiAstExecutor({VisualMockApiSimulator? simulator})
      : simulator = simulator ?? VisualMockApiSimulator();
  final VisualMockApiSimulator simulator;

  Future<VisualMockApiExecution> execute(
    List<Map<String, dynamic>> blocks, {
    required Map<String, VisualMockEndpoint> endpoints,
    Map<String, Object?> initialVariables = const {},
    void Function(String endpointId, VisualMockApiResult result)? onState,
    Future<Object?> Function(String, Map<String, dynamic>, Map<String, Object?>)? onExternalOperation,
  }) async {
    final apiResults = <String, VisualMockApiResult>{};
    final states = <VisualMockApiState>[];
    final loadingEffects = <VisualPreviewResult>[];
    final transformed = await _resolveBlocks(
      blocks, endpoints, apiResults, states, onState, loadingEffects, initialVariables,
    );
    final runtimeVariables = <String, Object?>{...initialVariables};
    for (final effect in loadingEffects) {
      runtimeVariables.addAll(effect.variables);
    }
    final result = await VisualPreviewRuntime().executeAsync(
      transformed,
      initialVariables: runtimeVariables,
      onExternalOperation: onExternalOperation,
    );
    final messages = <String>[
      for (final effect in loadingEffects) ...effect.messages,
      ...result.messages,
    ];
    final textUpdates = <int, String>{};
    final colorUpdates = <int, int>{};
    var loadingSteps = 0;
    int? loadingNavigation;
    for (final effect in loadingEffects) {
      textUpdates.addAll(effect.textUpdates);
      colorUpdates.addAll(effect.colorUpdates);
      loadingSteps += effect.steps;
      loadingNavigation = effect.navigationTarget ?? loadingNavigation;
    }
    textUpdates.addAll(result.textUpdates);
    colorUpdates.addAll(result.colorUpdates);
    final combined = VisualPreviewResult(
      variables: result.variables,
      messages: messages,
      textUpdates: textUpdates,
      colorUpdates: colorUpdates,
      navigationTarget: result.navigationTarget ?? loadingNavigation,
      steps: result.steps + loadingSteps,
    );
    return VisualMockApiExecution(
      runtimeResult: combined,
      apiResults: Map.unmodifiable(apiResults),
      states: List.unmodifiable(states),
    );
  }

  Future<List<Map<String, dynamic>>> _resolveBlocks(
    List<Map<String, dynamic>> blocks,
    Map<String, VisualMockEndpoint> endpoints,
    Map<String, VisualMockApiResult> apiResults,
    List<VisualMockApiState> states,
    void Function(String, VisualMockApiResult)? onState,
    List<VisualPreviewResult> loadingEffects,
    Map<String, Object?> initialVariables,
  ) async {
    final output = <Map<String, dynamic>>[];
    for (final raw in blocks) {
      final block = Map<String, dynamic>.from(raw);
      final inputs = Map<String, dynamic>.from((block['inputs'] as Map?) ?? const {});
      final type = block['type']?.toString() ?? '';
      if (type == 'mockApiRequest' || type == 'awaitResult' || type == 'await') {
        final endpointId = inputs['endpointId']?.toString() ?? '';
        final endpoint = endpoints[endpointId];
        if (endpoint == null) {
          const error = VisualMockApiResult(
            state: VisualMockApiState.error,
            statusCode: 404,
            errorMessage: 'Mock endpoint not found.',
            durationMs: 0,
          );
          apiResults[endpointId] = error;
          states.add(error.state);
          onState?.call(endpointId, error);
          output.addAll(await _resolveBlocks(
            _asBlocks(block['errorChildren'] ?? block['errorBlocks']),
            endpoints, apiResults, states, onState, loadingEffects, initialVariables,
          ));
          final name = inputs['errorVariable']?.toString();
          if (name != null && name.isNotEmpty) {
            output.add({'type': 'setVariable', 'inputs': {'name': name, 'expression': error.errorMessage}});
          }
          continue;
        }

        // Execute the Loading branch before awaiting the configured mock delay.
        // Its variables and visual effects are merged into the final preview result.
        final loadingBlocks = _asBlocks(block['loadingBlocks'] ?? block['loadingChildren']);
        if (loadingBlocks.isNotEmpty) {
          loadingEffects.add(VisualPreviewRuntime().execute(
            loadingBlocks,
            initialVariables: initialVariables,
          ));
        }

        final response = await simulator.execute(
          endpoint,
          succeed: inputs['mockState']?.toString() != 'error',
          onLoading: (loading) {
            states.add(loading.state);
            onState?.call(endpointId, loading);
          },
        );
        states.add(response.state);
        apiResults[endpointId] = response;
        onState?.call(endpointId, response);
        if (response.isSuccess) {
          final name = inputs['resultVariable']?.toString();
          if (name != null && name.isNotEmpty) {
            output.add({
              'type': 'setVariable',
              'inputs': {
                'name': name,
                'expression': {'type': 'literal', 'inputs': {'value': response.data}},
              },
            });
          }
          output.addAll(await _resolveBlocks(
            _asBlocks(block['successChildren'] ?? block['successBlocks'] ?? block['children']),
            endpoints, apiResults, states, onState, loadingEffects, initialVariables,
          ));
        } else {
          final name = inputs['errorVariable']?.toString();
          if (name != null && name.isNotEmpty) {
            output.add({'type': 'setVariable', 'inputs': {'name': name, 'expression': response.errorMessage}});
          }
          output.addAll(await _resolveBlocks(
            _asBlocks(block['errorChildren'] ?? block['errorBlocks']),
            endpoints, apiResults, states, onState, loadingEffects, initialVariables,
          ));
        }
        continue;
      }

      if (inputs['elseBlocks'] is List) {
        inputs['elseBlocks'] = await _resolveBlocks(
          _asBlocks(inputs['elseBlocks']), endpoints, apiResults, states, onState,
          loadingEffects, initialVariables,
        );
        block['inputs'] = inputs;
      }
      if (block['next'] is Map) {
        block['next'] = (await _resolveBlocks(
          [Map<String, dynamic>.from(block['next'] as Map)],
          endpoints, apiResults, states, onState, loadingEffects, initialVariables,
        )).first;
      }
      for (final key in [
        'children', 'elseChildren', 'successChildren', 'errorChildren',
        'catchChildren', 'successBlocks', 'errorBlocks', 'catchBlocks',
      ]) {
        if (block[key] is List) {
          block[key] = await _resolveBlocks(
            _asBlocks(block[key]), endpoints, apiResults, states, onState,
            loadingEffects, initialVariables,
          );
        }
      }
      final rawElseIf = block['elseIfBranches'] ?? block['elseIf'];
      if (rawElseIf is List) {
        final branches = <Map<String, dynamic>>[];
        for (final rawBranch in rawElseIf.whereType<Map>()) {
          final branch = Map<String, dynamic>.from(rawBranch);
          if (branch['children'] is List) {
            branch['children'] = await _resolveBlocks(
              _asBlocks(branch['children']), endpoints, apiResults, states, onState,
              loadingEffects, initialVariables,
            );
          }
          branches.add(branch);
        }
        if (block.containsKey('elseIfBranches')) {
          block['elseIfBranches'] = branches;
        } else {
          block['elseIf'] = branches;
        }
      }
      output.add(block);
    }
    return output;
  }

  List<Map<String, dynamic>> _asBlocks(Object? raw) => raw is List
      ? raw.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
      : <Map<String, dynamic>>[];
}
), '');
    if (normalized.startsWith(r'$.' )) normalized = normalized.substring(2);
    if (normalized == r'
    Object? current;
    var first = true;
    for (final segment in segments) {
      if (first && scope.containsKey(segment)) {
        current = scope[segment];
      } else if (first) {
        current = _read(source, segment);
      } else {
        current = _read(current, segment);
      }
      first = false;
    }
    return current;
  }

  Object? _read(Object? source, String key) {
    if (source is Map) return source[key];
    if (source is List) {
      final index = int.tryParse(key);
      if (index != null && index >= 0 && index < source.length) return source[index];
    }
    return null;
  }

  String interpolate(String template, Object? source, {Map<String, Object?> scope = const {}}) {
    return template.replaceAllMapped(RegExp(r'\{\{\s*([A-Za-z_][A-Za-z0-9_.\[\]]*)\s*\}\}'),
      (match) => resolvePath(source, match.group(1)!, scope: scope)?.toString() ?? '');
  }

  List<Map<String, Object?>> expandList(Object? source, String path) {
    final value = resolvePath(source, path);
    if (value is! List) return const [];
    return value.whereType<Map>().map((item) => Map<String, Object?>.from(item)).toList();
  }
}

class VisualMockApiExecution {
  const VisualMockApiExecution({required this.runtimeResult, required this.apiResults, required this.states});
  final VisualPreviewResult runtimeResult;
  final Map<String, VisualMockApiResult> apiResults;
  final List<VisualMockApiState> states;
}

class VisualMockApiAstExecutor {
  VisualMockApiAstExecutor({VisualMockApiSimulator? simulator})
      : simulator = simulator ?? VisualMockApiSimulator();
  final VisualMockApiSimulator simulator;

  Future<VisualMockApiExecution> execute(
    List<Map<String, dynamic>> blocks, {
    required Map<String, VisualMockEndpoint> endpoints,
    Map<String, Object?> initialVariables = const {},
    void Function(String endpointId, VisualMockApiResult result)? onState,
    Future<Object?> Function(String, Map<String, dynamic>, Map<String, Object?>)? onExternalOperation,
  }) async {
    final apiResults = <String, VisualMockApiResult>{};
    final states = <VisualMockApiState>[];
    final loadingEffects = <VisualPreviewResult>[];
    final transformed = await _resolveBlocks(
      blocks, endpoints, apiResults, states, onState, loadingEffects, initialVariables,
    );
    final runtimeVariables = <String, Object?>{...initialVariables};
    for (final effect in loadingEffects) {
      runtimeVariables.addAll(effect.variables);
    }
    final result = await VisualPreviewRuntime().executeAsync(
      transformed,
      initialVariables: runtimeVariables,
      onExternalOperation: onExternalOperation,
    );
    final messages = <String>[
      for (final effect in loadingEffects) ...effect.messages,
      ...result.messages,
    ];
    final textUpdates = <int, String>{};
    final colorUpdates = <int, int>{};
    var loadingSteps = 0;
    int? loadingNavigation;
    for (final effect in loadingEffects) {
      textUpdates.addAll(effect.textUpdates);
      colorUpdates.addAll(effect.colorUpdates);
      loadingSteps += effect.steps;
      loadingNavigation = effect.navigationTarget ?? loadingNavigation;
    }
    textUpdates.addAll(result.textUpdates);
    colorUpdates.addAll(result.colorUpdates);
    final combined = VisualPreviewResult(
      variables: result.variables,
      messages: messages,
      textUpdates: textUpdates,
      colorUpdates: colorUpdates,
      navigationTarget: result.navigationTarget ?? loadingNavigation,
      steps: result.steps + loadingSteps,
    );
    return VisualMockApiExecution(
      runtimeResult: combined,
      apiResults: Map.unmodifiable(apiResults),
      states: List.unmodifiable(states),
    );
  }

  Future<List<Map<String, dynamic>>> _resolveBlocks(
    List<Map<String, dynamic>> blocks,
    Map<String, VisualMockEndpoint> endpoints,
    Map<String, VisualMockApiResult> apiResults,
    List<VisualMockApiState> states,
    void Function(String, VisualMockApiResult)? onState,
    List<VisualPreviewResult> loadingEffects,
    Map<String, Object?> initialVariables,
  ) async {
    final output = <Map<String, dynamic>>[];
    for (final raw in blocks) {
      final block = Map<String, dynamic>.from(raw);
      final inputs = Map<String, dynamic>.from((block['inputs'] as Map?) ?? const {});
      final type = block['type']?.toString() ?? '';
      if (type == 'mockApiRequest' || type == 'awaitResult' || type == 'await') {
        final endpointId = inputs['endpointId']?.toString() ?? '';
        final endpoint = endpoints[endpointId];
        if (endpoint == null) {
          const error = VisualMockApiResult(
            state: VisualMockApiState.error,
            statusCode: 404,
            errorMessage: 'Mock endpoint not found.',
            durationMs: 0,
          );
          apiResults[endpointId] = error;
          states.add(error.state);
          onState?.call(endpointId, error);
          output.addAll(await _resolveBlocks(
            _asBlocks(block['errorChildren'] ?? block['errorBlocks']),
            endpoints, apiResults, states, onState, loadingEffects, initialVariables,
          ));
          final name = inputs['errorVariable']?.toString();
          if (name != null && name.isNotEmpty) {
            output.add({'type': 'setVariable', 'inputs': {'name': name, 'expression': error.errorMessage}});
          }
          continue;
        }

        // Execute the Loading branch before awaiting the configured mock delay.
        // Its variables and visual effects are merged into the final preview result.
        final loadingBlocks = _asBlocks(block['loadingBlocks'] ?? block['loadingChildren']);
        if (loadingBlocks.isNotEmpty) {
          loadingEffects.add(VisualPreviewRuntime().execute(
            loadingBlocks,
            initialVariables: initialVariables,
          ));
        }

        final response = await simulator.execute(
          endpoint,
          succeed: inputs['mockState']?.toString() != 'error',
          onLoading: (loading) {
            states.add(loading.state);
            onState?.call(endpointId, loading);
          },
        );
        states.add(response.state);
        apiResults[endpointId] = response;
        onState?.call(endpointId, response);
        if (response.isSuccess) {
          final name = inputs['resultVariable']?.toString();
          if (name != null && name.isNotEmpty) {
            output.add({
              'type': 'setVariable',
              'inputs': {
                'name': name,
                'expression': {'type': 'literal', 'inputs': {'value': response.data}},
              },
            });
          }
          output.addAll(await _resolveBlocks(
            _asBlocks(block['successChildren'] ?? block['successBlocks'] ?? block['children']),
            endpoints, apiResults, states, onState, loadingEffects, initialVariables,
          ));
        } else {
          final name = inputs['errorVariable']?.toString();
          if (name != null && name.isNotEmpty) {
            output.add({'type': 'setVariable', 'inputs': {'name': name, 'expression': response.errorMessage}});
          }
          output.addAll(await _resolveBlocks(
            _asBlocks(block['errorChildren'] ?? block['errorBlocks']),
            endpoints, apiResults, states, onState, loadingEffects, initialVariables,
          ));
        }
        continue;
      }

      if (inputs['elseBlocks'] is List) {
        inputs['elseBlocks'] = await _resolveBlocks(
          _asBlocks(inputs['elseBlocks']), endpoints, apiResults, states, onState,
          loadingEffects, initialVariables,
        );
        block['inputs'] = inputs;
      }
      if (block['next'] is Map) {
        block['next'] = (await _resolveBlocks(
          [Map<String, dynamic>.from(block['next'] as Map)],
          endpoints, apiResults, states, onState, loadingEffects, initialVariables,
        )).first;
      }
      for (final key in [
        'children', 'elseChildren', 'successChildren', 'errorChildren',
        'catchChildren', 'successBlocks', 'errorBlocks', 'catchBlocks',
      ]) {
        if (block[key] is List) {
          block[key] = await _resolveBlocks(
            _asBlocks(block[key]), endpoints, apiResults, states, onState,
            loadingEffects, initialVariables,
          );
        }
      }
      final rawElseIf = block['elseIfBranches'] ?? block['elseIf'];
      if (rawElseIf is List) {
        final branches = <Map<String, dynamic>>[];
        for (final rawBranch in rawElseIf.whereType<Map>()) {
          final branch = Map<String, dynamic>.from(rawBranch);
          if (branch['children'] is List) {
            branch['children'] = await _resolveBlocks(
              _asBlocks(branch['children']), endpoints, apiResults, states, onState,
              loadingEffects, initialVariables,
            );
          }
          branches.add(branch);
        }
        if (block.containsKey('elseIfBranches')) {
          block['elseIfBranches'] = branches;
        } else {
          block['elseIf'] = branches;
        }
      }
      output.add(block);
    }
    return output;
  }

  List<Map<String, dynamic>> _asBlocks(Object? raw) => raw is List
      ? raw.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
      : <Map<String, dynamic>>[];
}
) return source;
    if (normalized.isEmpty) return null;
    // Traverse one key/index at a time; missing paths safely resolve to null.
    final segments = normalized
        .replaceAllMapped(RegExp(r'\[(\d+)\]'), (match) => '.' + match.group(1)!)
        .split('.').where((part) => part.isNotEmpty);
    Object? current;
    var first = true;
    for (final segment in segments) {
      if (first && scope.containsKey(segment)) {
        current = scope[segment];
      } else if (first) {
        current = _read(source, segment);
      } else {
        current = _read(current, segment);
      }
      first = false;
    }
    return current;
  }

  Object? _read(Object? source, String key) {
    if (source is Map) return source[key];
    if (source is List) {
      final index = int.tryParse(key);
      if (index != null && index >= 0 && index < source.length) return source[index];
    }
    return null;
  }

  String interpolate(String template, Object? source, {Map<String, Object?> scope = const {}}) {
    return template.replaceAllMapped(RegExp(r'\{\{\s*([A-Za-z_][A-Za-z0-9_.\[\]]*)\s*\}\}'),
      (match) => resolvePath(source, match.group(1)!, scope: scope)?.toString() ?? '');
  }

  List<Map<String, Object?>> expandList(Object? source, String path) {
    final value = resolvePath(source, path);
    if (value is! List) return const [];
    return value.whereType<Map>().map((item) => Map<String, Object?>.from(item)).toList();
  }
}

class VisualMockApiExecution {
  const VisualMockApiExecution({required this.runtimeResult, required this.apiResults, required this.states});
  final VisualPreviewResult runtimeResult;
  final Map<String, VisualMockApiResult> apiResults;
  final List<VisualMockApiState> states;
}

class VisualMockApiAstExecutor {
  VisualMockApiAstExecutor({VisualMockApiSimulator? simulator})
      : simulator = simulator ?? VisualMockApiSimulator();
  final VisualMockApiSimulator simulator;

  Future<VisualMockApiExecution> execute(
    List<Map<String, dynamic>> blocks, {
    required Map<String, VisualMockEndpoint> endpoints,
    Map<String, Object?> initialVariables = const {},
    void Function(String endpointId, VisualMockApiResult result)? onState,
    Future<Object?> Function(String, Map<String, dynamic>, Map<String, Object?>)? onExternalOperation,
  }) async {
    final apiResults = <String, VisualMockApiResult>{};
    final states = <VisualMockApiState>[];
    final loadingEffects = <VisualPreviewResult>[];
    final transformed = await _resolveBlocks(
      blocks, endpoints, apiResults, states, onState, loadingEffects, initialVariables,
    );
    final runtimeVariables = <String, Object?>{...initialVariables};
    for (final effect in loadingEffects) {
      runtimeVariables.addAll(effect.variables);
    }
    final result = await VisualPreviewRuntime().executeAsync(
      transformed,
      initialVariables: runtimeVariables,
      onExternalOperation: onExternalOperation,
    );
    final messages = <String>[
      for (final effect in loadingEffects) ...effect.messages,
      ...result.messages,
    ];
    final textUpdates = <int, String>{};
    final colorUpdates = <int, int>{};
    var loadingSteps = 0;
    int? loadingNavigation;
    for (final effect in loadingEffects) {
      textUpdates.addAll(effect.textUpdates);
      colorUpdates.addAll(effect.colorUpdates);
      loadingSteps += effect.steps;
      loadingNavigation = effect.navigationTarget ?? loadingNavigation;
    }
    textUpdates.addAll(result.textUpdates);
    colorUpdates.addAll(result.colorUpdates);
    final combined = VisualPreviewResult(
      variables: result.variables,
      messages: messages,
      textUpdates: textUpdates,
      colorUpdates: colorUpdates,
      navigationTarget: result.navigationTarget ?? loadingNavigation,
      steps: result.steps + loadingSteps,
    );
    return VisualMockApiExecution(
      runtimeResult: combined,
      apiResults: Map.unmodifiable(apiResults),
      states: List.unmodifiable(states),
    );
  }

  Future<List<Map<String, dynamic>>> _resolveBlocks(
    List<Map<String, dynamic>> blocks,
    Map<String, VisualMockEndpoint> endpoints,
    Map<String, VisualMockApiResult> apiResults,
    List<VisualMockApiState> states,
    void Function(String, VisualMockApiResult)? onState,
    List<VisualPreviewResult> loadingEffects,
    Map<String, Object?> initialVariables,
  ) async {
    final output = <Map<String, dynamic>>[];
    for (final raw in blocks) {
      final block = Map<String, dynamic>.from(raw);
      final inputs = Map<String, dynamic>.from((block['inputs'] as Map?) ?? const {});
      final type = block['type']?.toString() ?? '';
      if (type == 'mockApiRequest' || type == 'awaitResult' || type == 'await') {
        final endpointId = inputs['endpointId']?.toString() ?? '';
        final endpoint = endpoints[endpointId];
        if (endpoint == null) {
          const error = VisualMockApiResult(
            state: VisualMockApiState.error,
            statusCode: 404,
            errorMessage: 'Mock endpoint not found.',
            durationMs: 0,
          );
          apiResults[endpointId] = error;
          states.add(error.state);
          onState?.call(endpointId, error);
          output.addAll(await _resolveBlocks(
            _asBlocks(block['errorChildren'] ?? block['errorBlocks']),
            endpoints, apiResults, states, onState, loadingEffects, initialVariables,
          ));
          final name = inputs['errorVariable']?.toString();
          if (name != null && name.isNotEmpty) {
            output.add({'type': 'setVariable', 'inputs': {'name': name, 'expression': error.errorMessage}});
          }
          continue;
        }

        // Execute the Loading branch before awaiting the configured mock delay.
        // Its variables and visual effects are merged into the final preview result.
        final loadingBlocks = _asBlocks(block['loadingBlocks'] ?? block['loadingChildren']);
        if (loadingBlocks.isNotEmpty) {
          loadingEffects.add(VisualPreviewRuntime().execute(
            loadingBlocks,
            initialVariables: initialVariables,
          ));
        }

        final response = await simulator.execute(
          endpoint,
          succeed: inputs['mockState']?.toString() != 'error',
          onLoading: (loading) {
            states.add(loading.state);
            onState?.call(endpointId, loading);
          },
        );
        states.add(response.state);
        apiResults[endpointId] = response;
        onState?.call(endpointId, response);
        if (response.isSuccess) {
          final name = inputs['resultVariable']?.toString();
          if (name != null && name.isNotEmpty) {
            output.add({
              'type': 'setVariable',
              'inputs': {
                'name': name,
                'expression': {'type': 'literal', 'inputs': {'value': response.data}},
              },
            });
          }
          output.addAll(await _resolveBlocks(
            _asBlocks(block['successChildren'] ?? block['successBlocks'] ?? block['children']),
            endpoints, apiResults, states, onState, loadingEffects, initialVariables,
          ));
        } else {
          final name = inputs['errorVariable']?.toString();
          if (name != null && name.isNotEmpty) {
            output.add({'type': 'setVariable', 'inputs': {'name': name, 'expression': response.errorMessage}});
          }
          output.addAll(await _resolveBlocks(
            _asBlocks(block['errorChildren'] ?? block['errorBlocks']),
            endpoints, apiResults, states, onState, loadingEffects, initialVariables,
          ));
        }
        continue;
      }

      if (inputs['elseBlocks'] is List) {
        inputs['elseBlocks'] = await _resolveBlocks(
          _asBlocks(inputs['elseBlocks']), endpoints, apiResults, states, onState,
          loadingEffects, initialVariables,
        );
        block['inputs'] = inputs;
      }
      if (block['next'] is Map) {
        block['next'] = (await _resolveBlocks(
          [Map<String, dynamic>.from(block['next'] as Map)],
          endpoints, apiResults, states, onState, loadingEffects, initialVariables,
        )).first;
      }
      for (final key in [
        'children', 'elseChildren', 'successChildren', 'errorChildren',
        'catchChildren', 'successBlocks', 'errorBlocks', 'catchBlocks',
      ]) {
        if (block[key] is List) {
          block[key] = await _resolveBlocks(
            _asBlocks(block[key]), endpoints, apiResults, states, onState,
            loadingEffects, initialVariables,
          );
        }
      }
      final rawElseIf = block['elseIfBranches'] ?? block['elseIf'];
      if (rawElseIf is List) {
        final branches = <Map<String, dynamic>>[];
        for (final rawBranch in rawElseIf.whereType<Map>()) {
          final branch = Map<String, dynamic>.from(rawBranch);
          if (branch['children'] is List) {
            branch['children'] = await _resolveBlocks(
              _asBlocks(branch['children']), endpoints, apiResults, states, onState,
              loadingEffects, initialVariables,
            );
          }
          branches.add(branch);
        }
        if (block.containsKey('elseIfBranches')) {
          block['elseIfBranches'] = branches;
        } else {
          block['elseIf'] = branches;
        }
      }
      output.add(block);
    }
    return output;
  }

  List<Map<String, dynamic>> _asBlocks(Object? raw) => raw is List
      ? raw.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
      : <Map<String, dynamic>>[];
}
