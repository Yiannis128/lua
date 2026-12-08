part of 'evaluator.dart';

/// The operations a metatable can change, as Lua 5.4's lvm.c and ltm.c do
/// them: each falls back to a metamethod of its operands where the raw
/// operation does not apply.
extension _Metamethods on LuaEnv {
  /// The metatable of [value]: a table's own, or the one strings share.
  TableInstance? _metatable(Object? value) => switch (value) {
    TableInstance() => value.metatable,
    String() => _stringMetatable,
    _ => null,
  };

  Object? _metamethod(Object? value, String event) =>
      _metatable(value)?.fields[event];

  /// The metamethod for [event] of [a], else of [b].
  Object? _binaryMetamethod(Object? a, Object? b, String event) =>
      _metamethod(a, event) ?? _metamethod(b, event);

  /// Whether [function] called with [a] and [b] returns a true value.
  bool _test(Object? function, Object? a, Object? b) =>
      !_isFalse(_first(_invokeCounted(function, [a, b])));

  /// Calls [function], or a table through its `__call`, which gets the table
  /// before [args].
  Object? _invoke(
    Object? function,
    List<Object?> args, [
    String Function()? error,
  ]) {
    switch (function) {
      case _LuaFunction():
        return function.call(args);
      case LuaFunction():
        return function(args);
      case LuaExternalObject():
        return function.call(args);
    }
    final handler = _metamethod(function, '__call');
    if (handler == null) {
      throw EvaluationException(
        error?.call() ?? 'attempt to call a ${_luaType(function)} value',
      );
    }
    // Counted, so a `__call` that is itself a callable table cannot recurse
    // past maxCallDepth.
    return _invokeCounted(handler, [function, ...args], error);
  }

  /// Lua's `a == b`: raw equality, else for two tables a `__eq` of either.
  bool _equals(Object? a, Object? b) {
    if (a == b) return true;
    if (a is! TableInstance || b is! TableInstance) return false;
    final handler = _binaryMetamethod(a, b, '__eq');
    return handler != null && _test(handler, a, b);
  }

  /// Lua's `a < b`, or `a <= b` with [orEqual]: numbers and strings compare
  /// by value, anything else through a `__lt` (`__le`) of either operand.
  bool _lessThan(Object? a, Object? b, {bool orEqual = false}) {
    if (a is num && b is num) return orEqual ? a <= b : a < b;
    if (a is String && b is String) {
      final c = a.compareTo(b);
      return orEqual ? c <= 0 : c < 0;
    }
    final handler = _binaryMetamethod(a, b, orEqual ? '__le' : '__lt');
    if (handler != null) return _test(handler, a, b);
    final (ta, tb) = (_luaType(a), _luaType(b));
    throw EvaluationException(
      ta == tb
          ? 'attempt to compare two $ta values'
          : 'attempt to compare $ta with $tb',
    );
  }

  /// Lua's `a .. b`: strings and numbers join, anything else goes through a
  /// `__concat` of either operand.
  Object? _concat(Object? a, Object? b) {
    if ((a is String || a is num) && (b is String || b is num)) {
      final text = _luaToString(a) + _luaToString(b);
      _checkLength(text.length);
      return text;
    }
    final handler = _binaryMetamethod(a, b, '__concat');
    if (handler == null) {
      final culprit = a is String || a is num ? b : a;
      throw EvaluationException(
        'attempt to concatenate a ${_luaType(culprit)} value',
      );
    }
    return _first(_invokeCounted(handler, [a, b]));
  }

  /// Lua's `#value`: a string's length, else a table's `__len` or border.
  Object? _length(Object? value) {
    if (value is String) return value.length;
    final handler = _metamethod(value, '__len');
    if (handler != null) return _first(_invokeCounted(handler, [value]));
    if (value is TableInstance) return value.length;
    throw EvaluationException(
      'attempt to get length of a ${_luaType(value)} value',
    );
  }
}

/// `getmetatable` and `setmetatable`, honouring a `__metatable` field, which
/// `getmetatable` returns in place of the metatable and which forbids
/// changing it.
Map<String, LuaFunction> _createMetatableFunctions(LuaEnv env) => {
  'getmetatable': (args) {
    final metatable = env._metatable(args.firstOrNull);
    return metatable?.fields['__metatable'] ?? metatable;
  },
  'setmetatable': (args) {
    if (args.length < 2) return args.isNotEmpty ? args[0] : null;
    final table = args[0];
    final metatable = args[1];
    if (table is! TableInstance) {
      throw EvaluationException('setmetatable() requires a table');
    }
    if (metatable != null && metatable is! TableInstance) {
      throw EvaluationException('metatable must be a table or nil');
    }
    if (table.metatable?.fields['__metatable'] != null) {
      throw EvaluationException('cannot change a protected metatable');
    }
    table.metatable = metatable as TableInstance?;
    return table;
  },
};
