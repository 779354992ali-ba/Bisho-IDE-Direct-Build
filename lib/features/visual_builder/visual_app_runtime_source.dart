/// Source template copied into every generated Flutter project.
class VisualAppRuntimeSource {
  const VisualAppRuntimeSource();

  static const String generatedSource = r'''import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Shared application state used by every generated screen.
class VisualAppState extends ChangeNotifier {
  Future<void> restoreAuthSession() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('visual_auth_current_user_v1');
    if (raw == null || raw.isEmpty) {
      write('currentUser.isLoggedIn', false);
      return;
    }
    try {
      final session = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final token = await const FlutterSecureStorage().read(key: 'visual_auth_token_v1');
      write('currentUser.isLoggedIn', true);
      write('currentUser.id', session['id']);
      write('currentUser.email', session['email']);
      write('currentUser.role', session['role']);
      write('currentUser.token', token);
    } catch (_) {
      await prefs.remove('visual_auth_current_user_v1');
      await const FlutterSecureStorage().delete(key: 'visual_auth_token_v1');
      write('currentUser.isLoggedIn', false);
    }
  }

  final Map<String, Object?> _values = <String, Object?>{};
  final Map<String, ValueNotifier<Object?>> _keyNotifiers = <String, ValueNotifier<Object?>>{};
  final Map<String, Object?> _keyFallbacks = <String, Object?>{};

  ValueListenable<Object?> listenable(String key, {Object? fallback}) {
    if (key.trim().isEmpty) throw ArgumentError.value(key, 'key', 'State keys cannot be empty.');
    final existing = _keyNotifiers[key];
    if (existing != null) return existing;
    _keyFallbacks[key] = fallback;
    final notifier = ValueNotifier<Object?>(_values.containsKey(key) ? _values[key] : fallback);
    _keyNotifiers[key] = notifier;
    return notifier;
  }

  T read<T>(String key, T fallback) {
    final value = _values[key];
    if (value is T) return value;
    if (T == int && value is num) return value.toInt() as T;
    if (T == double && value is num) return value.toDouble() as T;
    if (T == String && value != null) return value.toString() as T;
    if (T == bool && value is String) {
      return (value.toLowerCase() == 'true') as T;
    }
    return fallback;
  }

  bool get isAuthenticated => read<bool>('currentUser.isLoggedIn', false);
  String get currentRole => read<String>('currentUser.role', '');
  bool hasAnyRole(List<String> roles) => isAuthenticated && roles.contains(currentRole);
  bool canAccess({required String accessLevel, String requiredRole = ''}) {
    switch (accessLevel) {
      case 'public':
        return true;
      case 'authenticated':
        return isAuthenticated;
      case 'role':
        return requiredRole.trim().isNotEmpty &&
            isAuthenticated &&
            currentRole == requiredRole.trim();
      default:
        return false;
    }
  }

  Object? operator [](String key) => _values[key];

  void write(String key, Object? value) {
    if (key.trim().isEmpty) {
      throw ArgumentError.value(key, 'key', 'State keys cannot be empty.');
    }
    if (_values.containsKey(key) && _values[key] == value) return;
    _values[key] = value;
    _keyNotifiers[key]?.value = value;
    notifyListeners();
  }

  bool contains(String key) => _values.containsKey(key);

  bool remove(String key) {
    if (!_values.containsKey(key)) return false;
    _values.remove(key);
    _keyNotifiers[key]?.value = _keyFallbacks[key];
    notifyListeners();
    return true;
  }

  Map<String, Object?> snapshot() =>
      Map<String, Object?>.unmodifiable(_values);

  void replaceAll(Map<String, Object?> values) {
    _values
      ..clear()
      ..addAll(values);
    for (final entry in _keyNotifiers.entries) {
      entry.value.value = _values.containsKey(entry.key)
          ? _values[entry.key]
          : _keyFallbacks[entry.key];
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _values.clear();
    for (final notifier in _keyNotifiers.values) { notifier.dispose(); }
    _keyNotifiers.clear();
    _keyFallbacks.clear();
    super.dispose();
  }
}

/// Text field synchronized with a key in the shared application state.
class VisualSharedTextField extends StatefulWidget {
  const VisualSharedTextField({
    super.key,
    required this.appState,
    required this.stateKey,
    this.initialValue = '',
    this.obscureText = false,
    this.decoration,
    this.onChanged,
  });

  final VisualAppState appState;
  final String stateKey;
  final String initialValue;
  final bool obscureText;
  final InputDecoration? decoration;
  final ValueChanged<String>? onChanged;

  @override
  State<VisualSharedTextField> createState() => _VisualSharedTextFieldState();
}

class _VisualSharedTextFieldState extends State<VisualSharedTextField> {
  late final TextEditingController _controller;
  late ValueListenable<Object?> _listenable;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.appState.read<String>(widget.stateKey, widget.initialValue),
    );
    _bind();
  }

  void _bind() {
    _listenable = widget.appState.listenable(
      widget.stateKey,
      fallback: widget.initialValue,
    );
    _listenable.addListener(_syncFromState);
  }

  void _syncFromState() {
    final nextText = _listenable.value?.toString() ?? widget.initialValue;
    if (nextText == _controller.text) return;
    final oldOffset = _controller.selection.baseOffset;
    final nextOffset = oldOffset < 0
        ? nextText.length
        : oldOffset.clamp(0, nextText.length).toInt();
    _controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextOffset),
    );
  }

  @override
  void didUpdateWidget(covariant VisualSharedTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.appState != widget.appState ||
        oldWidget.stateKey != widget.stateKey) {
      _listenable.removeListener(_syncFromState);
      _bind();
      _syncFromState();
    }
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _controller,
        obscureText: widget.obscureText,
        decoration: widget.decoration,
        onChanged: (value) {
          widget.appState.write(widget.stateKey, value);
          widget.onChanged?.call(value);
        },
      );

  @override
  void dispose() {
    _listenable.removeListener(_syncFromState);
    _controller.dispose();
    super.dispose();
  }
}
''';
}
