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

  /// The first value [function] returns when called with [args].
  Object? _callFirst(Object? function, List<Object?> args) =>
      _first(_invokeCounted(function, args));

  /// Whether [function] called with [a] and [b] returns a true value.
  bool _callsTrue(Object? function, Object? a, Object? b) =>
      !_isFalse(_callFirst(function, [a, b]));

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

  /// `table[key]` as Lua reads it: a table's own entry, else what its
  /// metatable's `__index` gives, a table to look in or a function to call.
  Object? _index(Object? table, Object? key) {
    // Lua's MAXTAGLOOP: a longer chain of `__index` tables is taken as a loop.
    for (var i = 0; i < 2000; i++) {
      final Object? handler;
      if (table is TableInstance) {
        final value = table.fields[key];
        if (value != null) return value;
        handler = table.metatable?.fields['__index'];
        if (handler == null) return null;
      } else if (table is LuaExternalObject) {
        if (key is String) return table.getProperty(key);
        throw EvaluationException(
          'External object index must be a string, got: $key',
        );
      } else {
        handler = _metamethod(table, '__index');
        if (handler == null) {
          throw EvaluationException(
            'attempt to index a ${_luaType(table)} value',
          );
        }
      }
      if (_isCallable(handler)) {
        return _callFirst(handler, [table, key]);
      }
      table = handler;
    }
    throw EvaluationException("'__index' chain too long; possibly a loop");
  }

  /// `table[key] = value` as Lua writes it: into a table's own entry if it
  /// has one, else where its metatable's `__newindex` says, a table to write
  /// to or a function to call.
  void _store(Object? table, Object? key, Object? value) {
    for (var i = 0; i < 2000; i++) {
      final Object? handler;
      if (table is TableInstance) {
        handler = table.metatable?.fields['__newindex'];
        if (handler == null || table.fields[key] != null) {
          return table.set(key, value);
        }
      } else if (table is LuaExternalObject) {
        if (key is String) return table.setProperty(key, value);
        throw EvaluationException(
          'External object index must be a string, got: $key',
        );
      } else {
        handler = _metamethod(table, '__newindex');
        if (handler == null) {
          throw EvaluationException(
            'attempt to index a ${_luaType(table)} value',
          );
        }
      }
      if (_isCallable(handler)) {
        _invokeCounted(handler, [table, key, value]);
        return;
      }
      table = handler;
    }
    throw EvaluationException("'__newindex' chain too long; possibly a loop");
  }

  /// Lua's `a == b`: raw equality, else for two tables a `__eq` of either.
  bool _equals(Object? a, Object? b) {
    if (a == b) return true;
    if (a is! TableInstance || b is! TableInstance) return false;
    final handler = _binaryMetamethod(a, b, '__eq');
    return handler != null && _callsTrue(handler, a, b);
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
    if (handler != null) return _callsTrue(handler, a, b);
    final (ta, tb) = (_luaType(a), _luaType(b));
    throw EvaluationException(
      ta == tb
          ? 'attempt to compare two $ta values'
          : 'attempt to compare $ta with $tb',
    );
  }

  /// Lua's `v1 .. v2 .. vn`, which is right associative: `a .. b .. c` is
  /// `a .. (b .. c)`.
  Object? _concatAll(List<Object?> values) {
    if (values.isEmpty) return '';
    var result = values.last;
    for (var i = values.length - 2; i >= 0; i--) {
      result = _concat(values[i], result);
    }
    return result;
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
    return _callFirst(handler, [a, b]);
  }

  /// `#value` as the table library takes it, after luaL_len: an integer.
  int _integerLength(Object? value) {
    final n = _length(value);
    return (n is num ? _exactInt(n) : null) ??
        (throw EvaluationException('object length is not an integer'));
  }

  /// One step of `ipairs`: the entry after the index [args] holds, read
  /// through `__index`, until one is nil.
  Object? _ipairsStep(List<Object?> args) {
    final i = _intArg(args, 2, 'ipairs') + 1;
    final value = _index(args.firstOrNull, i);
    return value == null ? null : [i, value];
  }

  /// Lua's `#value`: a string's length, else a table's `__len` or border.
  Object? _length(Object? value) {
    if (value is String) return value.length;
    final handler = _metamethod(value, '__len');
    if (handler != null) return _callFirst(handler, [value]);
    if (value is TableInstance) return value.length;
    throw EvaluationException(
      'attempt to get length of a ${_luaType(value)} value',
    );
  }

  /// The arithmetic or bitwise [raw] operation on [a] and [b], or, where an
  /// operand is neither a number nor a string, the [event] metamethod of
  /// either. [raw] raises the error when there is none.
  Object? _arith(
    String event,
    Object? a,
    Object? b,
    Object? Function(Object?, Object?) raw,
  ) {
    if ((a is num || a is String) && (b is num || b is String)) {
      return raw(a, b);
    }
    final handler = _binaryMetamethod(a, b, event);
    return handler == null ? raw(a, b) : _callFirst(handler, [a, b]);
  }

  /// `-a` or `~a` as [_arith] does them; the metamethod gets [a] twice, as
  /// in Lua.
  Object? _unaryArith(String event, Object? a, Object? Function(Object?) raw) {
    if (a is num || a is String) return raw(a);
    final handler = _metamethod(a, event);
    return handler == null ? raw(a) : _callFirst(handler, [a, a]);
  }

  /// Lua's `tostring(value)`: what a `__tostring` returns (a string or a
  /// number), else the raw text, named by a `__name` if there is one.
  String _toString(Object? value) {
    if (value is num || value is String) return _luaToString(value);
    final handler = _metamethod(value, '__tostring');
    if (handler == null) {
      final name = _metamethod(value, '__name');
      return name is String
          ? '$name: ${_address(value!)}'
          : _luaToString(value);
    }
    final text = _callFirst(handler, [value]);
    if (text is! String && text is! num) {
      throw EvaluationException("'__tostring' must return a string");
    }
    return _luaToString(text);
  }
}

/// The basic functions a metatable changes: `print` and `tostring` honour
/// `__tostring` and `__name`, `pairs` honours `__pairs`, `ipairs` reads
/// through `__index`, and `getmetatable` and
/// `setmetatable` honour a `__metatable` field, which `getmetatable` returns
/// in place of the metatable and which forbids changing it.
Map<String, LuaFunction> _createMetatableFunctions(LuaEnv env) => {
  'print': (args) {
    env.output.writeLine(args.map(env._toString).join('\t'));
    return null;
  },
  'tostring': (args) {
    if (args.isEmpty) _badArgument(1, 'tostring', 'value expected');
    return env._toString(args.first);
  },
  'pairs': (args) {
    final handler = env._metamethod(args.firstOrNull, '__pairs');
    if (handler == null) return [_next, _tableArg(args, 1, 'pairs'), null];
    final results = _asList(env._invokeCounted(handler, [args.first]));
    return [for (var i = 0; i < 3; i++) results.elementAtOrNull(i)];
  },
  'ipairs': (args) {
    if (args.isEmpty) _badArgument(1, 'ipairs', 'value expected');
    return [env._ipairsStep, args.first, 0];
  },
  'getmetatable': (args) {
    final value = args.firstOrNull;
    return env._metamethod(value, '__metatable') ?? env._metatable(value);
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
    if (env._metamethod(table, '__metatable') != null) {
      throw EvaluationException('cannot change a protected metatable');
    }
    table.metatable = metatable as TableInstance?;
    return table;
  },
};
