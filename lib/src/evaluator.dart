import 'dart:math';

import 'package:collection/collection.dart';
import 'package:lua/src/ast.dart';

extension EvaluateExt on Ast {
  Object? evaluate({LuaEnv? env}) {
    final e = env ?? LuaEnv();
    if (e._depth == 0) e._steps = 0;
    // The chunk's locals live in a scope of their own; its globals in the
    // env's, where later chunks and [LuaEnv.global] find them.
    return _runOutermost(() => visit(e._globals._fork()));
  }
}

/// A Dart function callable from Lua. Returning a Dart List returns its
/// elements as multiple values.
typedef LuaFunction = Object? Function(List<Object?> args);

/// Interface for handling output from Lua programs
abstract class LuaOutputWriter {
  void write(String text);
  void writeLine(String text);
}

/// Default output writer that captures output in a buffer
class LuaOutputBuffer implements LuaOutputWriter {
  final StringBuffer _buffer = StringBuffer();
  final bool _alsoConsole;

  // `print` only writes whole lines, so text is held until a newline ends it.
  final StringBuffer _pendingLine = StringBuffer();

  /// With [alsoConsole], output is also echoed through Dart's `print`, line by
  /// line, which works on every platform including the web.
  LuaOutputBuffer({bool alsoConsole = false}) : _alsoConsole = alsoConsole;

  @override
  void write(String text) {
    _buffer.write(text);
    if (!_alsoConsole) return;
    final lines = text.split('\n');
    for (final line in lines.take(lines.length - 1)) {
      _pendingLine.write(line);
      print(_pendingLine);
      _pendingLine.clear();
    }
    _pendingLine.write(lines.last);
  }

  @override
  void writeLine(String text) => write('$text\n');

  /// Echoes text still waiting for a newline, when [alsoConsole] is on.
  void flush() {
    if (_pendingLine.isNotEmpty) print(_pendingLine);
    _pendingLine.clear();
  }

  /// Get all captured output
  String get output => _buffer.toString();

  /// Get output lines as a list
  List<String> get lines =>
      output.split('\n')..removeLast(); // Remove empty last line

  /// Clear the output buffer
  void clear() {
    _buffer.clear();
    _pendingLine.clear();
  }

  /// Check if buffer has any output
  bool get isEmpty => _buffer.isEmpty;
  bool get isNotEmpty => _buffer.isNotEmpty;
}

/// Default for [LuaEnv.maxStringLength]: 16 MiB of characters.
const defaultMaxStringLength = 16 * 1024 * 1024;

/// Default for [LuaEnv.maxCallDepth], Lua's own `LUAI_MAXCCALLS`.
const defaultMaxCallDepth = 200;

const _noLimit = 0x7fffffffffff;

class LuaEnv {
  /// The initial globals, read once when the env is first used; change globals
  /// afterwards with [setGlobal].
  final Map<String, Object?>? variables;
  final Map<String, LuaFunction>? builtins;
  final LuaOutputWriter output;

  /// How many steps one evaluation may take before it throws
  /// [StepLimitException], or null for no limit. A step is a block entered
  /// (every loop iteration and function body) or a call, and builtins whose
  /// work grows with their input spend a step per element; the count restarts
  /// with each evaluation.
  int? maxSteps;

  /// The longest string one operation may build (`..`, `string.rep`, ...)
  /// before it throws [SizeLimitException].
  int maxStringLength;

  /// How deeply calls may nest before [CallDepthException]. Keeps runaway
  /// recursion from overflowing the Dart stack.
  int maxCallDepth;

  int _steps = 0;
  int _depth = 0;

  LuaEnv({
    this.variables,
    this.builtins,
    LuaOutputWriter? output,
    this.maxSteps,
    this.maxStringLength = defaultMaxStringLength,
    this.maxCallDepth = defaultMaxCallDepth,
  }) : output = output ?? LuaOutputBuffer();

  /// Create a LuaEnv with standard library functions
  factory LuaEnv.withStdlib({
    Map<String, Object?>? variables,
    LuaOutputWriter? output,
    int? maxSteps,
    int maxStringLength = defaultMaxStringLength,
    int maxCallDepth = defaultMaxCallDepth,
  }) {
    final envOutput = output ?? LuaOutputBuffer();
    final stdlibVars = <String, Object?>{};
    stdlibVars.addAll(variables ?? {});
    stdlibVars['math'] = _createMathLibrary();

    final env = LuaEnv(
      variables: stdlibVars,
      builtins: _getStandardLibrary(envOutput),
      output: envOutput,
      maxSteps: maxSteps,
      maxStringLength: maxStringLength,
      maxCallDepth: maxCallDepth,
    );
    stdlibVars['string'] = _createStringLibrary(env);
    stdlibVars['table'] = _createTableLibrary(env);
    env.builtins!.addAll(_createErrorFunctions(env));
    return env;
  }

  _Context? _root;
  _Context get _globals => _root ??= _Context.fromEnv(this);

  /// The global [name] as scripts evaluated in this env left it, or a builtin
  /// of that name, or null.
  Object? global(String name) {
    final vars = _globals.vars;
    return vars.containsKey(name) ? vars[name] : builtins?[name];
  }

  /// Sets the global [name] for scripts evaluated in this env from now on.
  void setGlobal(String name, Object? value) => _globals.vars[name] = value;

  /// Calls [function], a Lua function value such as `global('update')` or a
  /// Dart [LuaFunction], with [args], and returns its results: one entry per
  /// value it returned, `[null]` when it returned nothing. Called from Dart,
  /// it gets a fresh [maxSteps] budget.
  List<Object?> call(Object? function, List<Object?> args) {
    if (_depth == 0) _steps = 0;
    _enterCall();
    try {
      final result = _runOutermost(() => _invoke(function, args));
      return result is List ? List.of(result) : [result];
    } finally {
      _depth--;
    }
  }

  /// Steps taken by the current or last evaluation.
  int get steps => _steps;

  void _step() => _charge(1);

  /// Spends [steps] at once, for builtins whose work grows with their input.
  void _charge(int steps) {
    _steps += steps;
    if (_steps > (maxSteps ?? _noLimit)) throw StepLimitException(maxSteps!);
  }

  void _enterCall() {
    _step();
    if (++_depth > maxCallDepth) {
      _depth--;
      throw CallDepthException(maxCallDepth);
    }
  }

  void _checkRepeat(int unit, int count) {
    if (count > maxStringLength ~/ unit) {
      throw SizeLimitException(maxStringLength);
    }
  }

  void _checkLength(int length) {
    if (length > maxStringLength) {
      throw SizeLimitException(maxStringLength);
    }
  }

  /// Get output as string (convenience method for LuaOutputBuffer)
  String getOutput() {
    if (output is LuaOutputBuffer) {
      return (output as LuaOutputBuffer).output;
    }
    return '';
  }

  /// Get output lines (convenience method for LuaOutputBuffer)
  List<String> getOutputLines() {
    if (output is LuaOutputBuffer) {
      return (output as LuaOutputBuffer).lines;
    }
    return [];
  }

  /// Clear output (convenience method for LuaOutputBuffer)
  void clearOutput() {
    if (output is LuaOutputBuffer) {
      (output as LuaOutputBuffer).clear();
    }
  }
}

class _Context extends Visitor<Object?> {
  final _Context? parent;
  final vars = <String, Object?>{};
  final Map<String, LuaFunction> builtins;
  final LuaOutputWriter output;
  final LuaEnv env;

  _Context.fromEnv(this.env)
    : parent = null,
      builtins = env.builtins ?? {},
      output = env.output {
    vars.addAll(env.variables ?? const {});
  }

  _Context({required _Context this.parent})
    : builtins = parent.builtins,
      output = parent.output,
      env = parent.env;

  _Context _fork() {
    return _Context(parent: this);
  }

  Object? lookup(String name) {
    if (vars.containsKey(name)) {
      return vars[name];
    } else if (parent != null) {
      return parent!.lookup(name);
    } else {
      return builtins[name]; // an unknown global is nil
    }
  }

  @override
  Object? visitBlock(Block value) {
    env._step();
    Object? lastValue;
    for (final s in value.statements) {
      lastValue = s.visit(this);
    }
    return lastValue;
  }

  @override
  Object? visitReturn(Return value) {
    final exprs = value.values ?? const [];
    if (exprs.length == 1 && !isMultiValued(exprs.single)) {
      throw _ReturnException(exprs.single.visit(this));
    }
    final values = _values(exprs);
    throw _ReturnException(switch (values) {
      [] => null,
      [final single] => single,
      _ => values,
    });
  }

  @override
  Object? visitBreak(Break value) {
    throw _BreakException();
  }

  @override
  Object? visitNil(Nil value) => null;

  @override
  Object? visitBool(Bool value) => value.value;

  @override
  Object? visitNumber(Number value) => value.value;

  @override
  Object? visitString(LuaString value) => value.value;

  @override
  Object? visitTable(Table value) {
    final t = TableInstance();
    var position = 0; // only positional fields count, as in Lua
    final fields = value.fields;
    for (var n = 0; n < fields.length; n++) {
      final f = fields[n];
      final index = f.index;
      if (f.name != null || index != null) {
        t.set(f.name ?? index!.visit<Object?>(this), f.value.visit(this));
        continue;
      }
      final v = f.value.visit(this);
      if (v is List && n == fields.length - 1 && isMultiValued(f.value)) {
        for (final each in v) {
          t.set(++position, each);
        }
      } else {
        t.set(
          ++position,
          v is List && isMultiValued(f.value) ? v.firstOrNull : v,
        );
      }
    }
    return t;
  }

  @override
  Object? visitIndex(Index value) {
    final table = value.table.visit(this);
    if (table is TableInstance) {
      final key = value.key.visit(this);
      return table.fields[key];
    } else if (table is LuaExternalObject) {
      final key = value.key.visit(this);
      if (key is String) {
        return table.getProperty(key);
      }
      throw EvaluationException(
        'External object index must be a string, got: $key',
      );
    }
    throw EvaluationException('Cannot index non-table value: $table');
  }

  @override
  Object? visitFieldAccess(FieldAccess value) {
    final table = value.table.visit(this);
    if (table is TableInstance) {
      return table.fields[value.field];
    } else if (table is LuaExternalObject) {
      return table.getProperty(value.field);
    }
    throw EvaluationException('Cannot access field on non-table value: $table');
  }

  @override
  bool visitAnd(And value) {
    for (final i in value.items) {
      final v = i.visit(this);
      if (_isFalse(v)) {
        return false;
      }
    }
    return true;
  }

  @override
  bool visitOr(Or value) {
    for (final i in value.items) {
      final v = i.visit(this);
      if (!_isFalse(v)) {
        return true;
      }
    }
    return false;
  }

  @override
  bool visitNot(Not value) {
    final v = value.value.visit(this);
    return _isFalse(v);
  }

  @override
  Object? visitVarRef(VarRef value) => lookup(value.name);

  @override
  List<Object?> visitVariadicArgs(VariadicArgs value) {
    final variadicArgs = vars['...'];
    if (variadicArgs is List<Object?>) {
      return variadicArgs;
    }
    throw EvaluationException(
      'Variadic arguments (...) can only be used inside variadic functions',
    );
  }

  @override
  Object? visitNegative(Negative value) {
    final v = value.value.visit(this);
    return -(v as num);
  }

  @override
  Object? visitEquals(Equals value) {
    return value.left.visit(this) == value.right.visit(this);
  }

  @override
  Object? visitNotEquals(NotEquals value) {
    return value.left.visit(this) != value.right.visit(this);
  }

  @override
  Object? visitLess(Less value) {
    return (value.left.visit(this) as Comparable).compareTo(
          value.right.visit(this),
        ) <
        0;
  }

  @override
  Object? visitLessEq(LessEq value) {
    return (value.left.visit(this) as Comparable).compareTo(
          value.right.visit(this),
        ) <=
        0;
  }

  @override
  Object? visitGreater(Greater value) {
    return (value.left.visit(this) as Comparable).compareTo(
          value.right.visit(this),
        ) >
        0;
  }

  @override
  Object? visitGreaterEq(GreaterEq value) {
    return (value.left.visit(this) as Comparable).compareTo(
          value.right.visit(this),
        ) >=
        0;
  }

  @override
  Object? visitConcatenate(Concatenate value) {
    final out = StringBuffer();
    for (final e in value.values) {
      out.write(e.visit(this));
      env._checkLength(out.length);
    }
    return out.toString();
  }

  @override
  Object? visitAdd(Add value) {
    return value.values
        .map((e) => e.visit(this) as num)
        .reduce((sum, e) => sum + e);
  }

  @override
  Object? visitSubtract(Subtract value) {
    return (value.left.visit(this) as num) - (value.right.visit(this) as num);
  }

  @override
  Object? visitMultiply(Multiply value) {
    return value.values
        .map((e) => e.visit(this) as num)
        .reduce((prod, e) => prod * e);
  }

  @override
  Object? visitDivide(Divide value) {
    return (value.left.visit(this) as num) / (value.right.visit(this) as num);
  }

  @override
  Object? visitModulo(Modulo value) {
    return (value.left.visit(this) as num) % (value.right.visit(this) as num);
  }

  @override
  Object? visitExponent(Exponent value) {
    return pow(value.left.visit(this) as num, value.right.visit(this) as num);
  }

  @override
  Object? visitDo(Do value) {
    return value.block.visit(_fork());
  }

  @override
  Object? visitAssign(Assign value) {
    final values = _adjust(value.values, value.names.length);
    for (int i = 0; i < value.names.length; i++) {
      final v = values[i];
      _set(value.isLocal, value.names[i], v);
    }
    return values.length == 1 ? values.single : values;
  }

  @override
  Object? visitTargetAssign(TargetAssign value) {
    // Lua 5.4's order: each target's table and key left to right, then the
    // values, then the stores from right to left.
    final stores = [
      for (final target in value.targets)
        switch (target) {
          VarRef(:final name) => (Object? v) => _set(false, name, v),
          FieldAccess() => _storeTo(target.table.visit(this), target.field),
          Index() => _storeTo(target.table.visit(this), target.key.visit(this)),
          _ => throw EvaluationException('cannot assign to $target'),
        },
    ];
    final values = _adjust(value.values, stores.length);
    for (var i = stores.length - 1; i >= 0; i--) {
      stores[i](values[i]);
    }
    return values.length == 1 ? values.single : values;
  }

  void Function(Object?) _storeTo(Object? table, Object? key) =>
      (value) => switch (table) {
        TableInstance() => table.set(key, value),
        LuaExternalObject() when key is String => table.setProperty(key, value),
        LuaExternalObject() => throw EvaluationException(
          'External object index must be a string, got: $key',
        ),
        _ => throw EvaluationException(
          'attempt to index a ${_luaType(table)} value',
        ),
      };

  /// Evaluates [expressions] left to right: a call or `...` in last place
  /// gives all its values, elsewhere only its first.
  List<Object?> _values(List<Expression> expressions) {
    final values = <Object?>[];
    for (var i = 0; i < expressions.length; i++) {
      final e = expressions[i];
      final v = e.visit(this);
      if (v is! List || !isMultiValued(e)) {
        values.add(v);
      } else if (i == expressions.length - 1) {
        values.addAll(v);
      } else {
        values.add(v.firstOrNull);
      }
    }
    return values;
  }

  /// [_values] cut or padded with nil to exactly [count].
  List<Object?> _adjust(List<Expression> expressions, int count) {
    final values = _values(expressions);
    if (values.length > count) {
      values.length = count;
    }
    while (values.length < count) {
      values.add(null);
    }
    return values;
  }

  @override
  Object? visitParen(Paren value) {
    final v = value.value.visit(this);
    return v is List ? v.firstOrNull : v;
  }

  @override
  Object? visitCall(Call value) {
    final function = lookup(value.name);
    return _call(
      function,
      value.args,
      () =>
          'attempt to call a ${_luaType(function)} value '
          "(global '${value.name}')",
    );
  }

  @override
  Object? visitCallFieldAccess(CallFieldAccess value) {
    final function = value.fieldAccess.visit(this);
    return _call(
      function,
      value.args,
      () => 'Cannot call field access result: $function',
    );
  }

  @override
  Object? visitCallExpression(CallExpression value) {
    final function = value.function.visit(this);
    return _call(
      function,
      value.args,
      () => 'Cannot call expression result: $function',
    );
  }

  Object? _call(
    Object? function,
    List<Expression> argExprs,
    String Function() error,
  ) {
    final args = _values(argExprs);
    env._enterCall();
    try {
      final result = _invoke(function, args, error);
      // One value in a list is that value.
      if (result is List && result.length == 1) {
        return result.first;
      }
      return result;
    } finally {
      env._depth--;
    }
  }

  @override
  Object? visitWhile(While value) {
    Object? lastValue;
    for (;;) {
      final expr = value.condition.visit(this);
      if (_isFalse(expr)) {
        return lastValue;
      }
      try {
        lastValue = value.block.visit(_fork());
      } on _BreakException {
        return lastValue;
      }
    }
  }

  @override
  Object? visitRepeat(Repeat value) {
    Object? lastValue;
    for (;;) {
      try {
        lastValue = value.block.visit(_fork());
      } on _BreakException {
        return lastValue;
      }
      final expr = value.condition.visit(this);
      if (!_isFalse(expr)) {
        return lastValue;
      }
    }
  }

  @override
  Object? visitLength(Length value) {
    final v = value.value.visit(this);
    if (v is TableInstance) {
      return v.length;
    } else if (v is String) {
      return v.length;
    }
    throw EvaluationException('attempt to get length of a ${v.runtimeType}');
  }

  @override
  Object? visitIf(If value) {
    final condition = value.condition.visit(this);
    if (!_isFalse(condition)) {
      final result = value.block.visit(_fork());
      if (result is List && result.length == 1) {
        return result.first;
      }
      return result;
    }

    if (value.elseIfs != null) {
      for (final elseIf in value.elseIfs!) {
        final elseIfCondition = elseIf.condition.visit(this);
        if (!_isFalse(elseIfCondition)) {
          final result = elseIf.block.visit(_fork());
          if (result is List && result.length == 1) {
            return result.first;
          }
          return result;
        }
      }
    }

    if (value.elseBlock != null) {
      final result = value.elseBlock!.visit(_fork());
      if (result is List && result.length == 1) {
        return result.first;
      }
      return result;
    }

    return null;
  }

  @override
  Object? visitFor(For value) {
    final initValue = value.init.visit(this) as num;
    final stopValue = value.stop.visit(this) as num;
    final incrementValue = value.increment?.visit(this) as num? ?? 1;
    if (incrementValue == 0) {
      throw EvaluationException("'for' step is zero");
    }
    final ascending = incrementValue > 0;

    Object? lastValue;
    final forked = _fork();
    for (
      num i = initValue;
      ascending ? i <= stopValue : i >= stopValue;
      i += incrementValue
    ) {
      forked.vars[value.name] = i;
      try {
        lastValue = value.block.visit(forked);
      } on _BreakException {
        break;
      }
    }
    return lastValue;
  }

  @override
  Object? visitForEach(ForEach value) {
    if (value.values.length != 1) {
      throw EvaluationException(
        'For-in loops currently support only single iterator expression',
      );
    }

    final iterator = value.values.first.visit(this);
    final List<Object?> Function() next = switch (iterator) {
      _LuaPairsIterator() => iterator.next,
      _LuaIpairsIterator() => iterator.next,
      _ => throw EvaluationException(
        'For-in loop requires an iterator (use pairs() or ipairs())',
      ),
    };

    final context = _fork();
    while (true) {
      final result = next();
      if (result.length == 1 && result[0] == null) {
        break; // End of iteration
      }
      for (int i = 0; i < value.names.length && i < result.length; i++) {
        context.vars[value.names[i]] = result[i];
      }
      try {
        value.block.visit(context);
      } on _BreakException {
        break;
      }
    }
    return null;
  }

  @override
  Object? visitFunctionDef(FunctionDef value) {
    final function = _LuaFunction(
      value.args,
      value.body,
      this,
      hasVariadicArgs: value.hasVariadicArgs,
    );
    if (value.isLocal) {
      vars[value.name] = function;
    } else {
      _Context? c = this;
      while (c?.parent != null) {
        c = c!.parent;
      }
      c!.vars[value.name] = function;
    }
    return function;
  }

  @override
  Object? visitInlineFunction(InlineFunction value) {
    return _LuaFunction(value.args, value.body, this);
  }

  @override
  Object? visitSingleLineComment(SingleLineComment value) {
    return null;
  }

  @override
  Object? visitMultiLineComment(MultiLineComment value) {
    return null;
  }

  void _set(bool isLocal, String name, Object? value) {
    if (isLocal) {
      if (vars.containsKey(name)) {
        throw ArgumentError('Cannot override local scope "$name".');
      }
      vars[name] = value;
    } else {
      // For non-local assignment, try to find existing variable in scope chain
      _Context? c = this;
      while (c != null) {
        if (c.vars.containsKey(name)) {
          c.vars[name] = value;
          return;
        }
        c = c.parent;
      }
      // If variable doesn't exist anywhere, create it as global (in root scope)
      _Context root = this;
      while (root.parent != null) {
        root = root.parent!;
      }
      root.vars[name] = value;
    }
  }
}

bool _isFalse(Object? v) => v == null || v == false;

/// Runs a chunk or a function called from Dart, turning control flow that
/// escaped it into its result or an error.
Object? _runOutermost(Object? Function() body) {
  try {
    return body();
  } on _ReturnException catch (r) {
    return r.value;
  } on _BreakException {
    throw EvaluationException('break outside a loop');
  }
}

Object? _invoke(
  Object? function,
  List<Object?> args, [
  String Function()? error,
]) => switch (function) {
  _LuaFunction() => function.call(args),
  LuaFunction() => function(args),
  LuaExternalObject() => function.call(args),
  _ => throw EvaluationException(
    error?.call() ?? 'attempt to call a ${_luaType(function)} value',
  ),
};

class TableInstance {
  final fields = <Object, Object?>{};
  TableInstance? metatable;

  TableInstance();

  /// Stores [value] under [key] as Lua's `t[key] = value` does: nil removes
  /// the entry, and a nil or NaN key is an error.
  void set(Object? key, Object? value) {
    if (key == null) throw EvaluationException('table index is nil');
    if (key is double && key.isNaN) {
      throw EvaluationException('table index is NaN');
    }
    if (value == null) {
      fields.remove(key);
    } else {
      fields[key] = value;
    }
  }

  /// The length `#` gives: a border, the n where `t[n]` is not nil and
  /// `t[n + 1]` is (0 when `t[1]` is nil).
  int get length {
    // A pure sequence's border is its size; check that first.
    final size = fields.length;
    if (size == 0 || (fields[size] != null && fields[size + 1] == null)) {
      return size;
    }
    // Unbound search, as Lua's ltable.c does without an array part: double j
    // until t[j] is nil, then bisect; t[i] stays non-nil (or i is 0).
    var (i, j) = (0, 1);
    while (fields[j] != null) {
      i = j;
      j *= 2;
    }
    while (j - i > 1) {
      final m = (i + j) ~/ 2;
      if (fields[m] == null) {
        j = m;
      } else {
        i = m;
      }
    }
    return i;
  }

  TableInstance.fromList(Iterable values) {
    values.forEachIndexed((index, element) {
      fields[index + 1] = element;
    });
  }

  TableInstance.fromMap(Map values) {
    values.forEach((key, value) {
      fields[key] = value;
    });
  }

  @override
  int get hashCode =>
      Object.hashAllUnordered(fields.entries.expand((e) => [e.key, e.value]));

  @override
  bool operator ==(Object other) {
    if (other is! TableInstance) {
      return false;
    }
    for (final e in fields.entries) {
      final ov = other.fields[e.key];
      if (e.value == null) {
        if (ov == null) {
          continue;
        } else {
          return false;
        }
      }
      if (e.value != ov) {
        return false;
      }
    }

    for (final e in other.fields.entries) {
      if (fields.containsKey(e.key)) {
        continue;
      }
      if (e.value != null) {
        return false;
      }
    }

    return true;
  }

  @override
  String toString() => fields.toString();
}

class EvaluationException implements Exception {
  final String message;

  EvaluationException(this.message);

  @override
  String toString() => '$runtimeType: $message';
}

/// An error raised by a script with `error(value)`, or any runtime error as
/// `pcall` sees it. [value] is what `pcall` returns: the value given to
/// `error`, which need not be a string.
class LuaError extends EvaluationException {
  final Object? value;

  LuaError(this.value) : super(_luaToString(value));
}

/// Thrown when an evaluation takes more than [LuaEnv.maxSteps] steps.
class StepLimitException extends EvaluationException {
  final int maxSteps;

  StepLimitException(this.maxSteps) : super('step limit of $maxSteps exceeded');
}

/// Thrown when an operation would build a string longer than
/// [LuaEnv.maxStringLength].
class SizeLimitException extends EvaluationException {
  final int maxLength;

  SizeLimitException(this.maxLength)
    : super('resulting string too large (limit $maxLength)');
}

/// Thrown when calls nest deeper than [LuaEnv.maxCallDepth].
class CallDepthException extends EvaluationException {
  final int maxDepth;

  CallDepthException(this.maxDepth) : super('stack overflow (depth $maxDepth)');
}

class _ReturnException implements Exception {
  final Object? value;

  _ReturnException(this.value);
}

class _BreakException implements Exception {}

class _LuaFunction {
  final List<String> parameters;
  final Block body;
  final _Context closure;
  final bool hasVariadicArgs;

  _LuaFunction(
    this.parameters,
    this.body,
    this.closure, {
    this.hasVariadicArgs = false,
  });

  Object? call(List<Object?> args) {
    final functionContext = _Context(parent: closure);

    // Bind regular parameters
    for (int i = 0; i < parameters.length; i++) {
      functionContext.vars[parameters[i]] = i < args.length ? args[i] : null;
    }

    // Handle variadic arguments
    if (hasVariadicArgs) {
      // Collect extra arguments into a list
      final variadicArgs = <Object?>[];
      for (int i = parameters.length; i < args.length; i++) {
        variadicArgs.add(args[i]);
      }
      // Store variadic arguments in a special variable
      functionContext.vars['...'] = variadicArgs;
    }

    try {
      return body.visit(functionContext);
    } on _ReturnException catch (e) {
      return e.value;
    }
  }
}

/// Base class for external objects that can be called from Lua
abstract class LuaExternalObject {
  Object? call(List<Object?> args);
  Object? getProperty(String name);
  void setProperty(String name, Object? value);
}

/// Implementation of a Dart object wrapper for Lua
class LuaDartObject extends LuaExternalObject {
  final Object dartObject;
  final Map<String, Function> methods;
  final Map<String, Object? Function()> getters;
  final Map<String, void Function(Object?)> setters;

  LuaDartObject(
    this.dartObject, {
    this.methods = const {},
    this.getters = const {},
    this.setters = const {},
  });

  @override
  Object? call(List<Object?> args) {
    if (dartObject is Function) {
      // For functions that expect a List<Object?> as single parameter
      final func = dartObject as Function;
      if (func is Object? Function(List<Object?>)) {
        return func(args);
      }
      // For functions that expect individual parameters
      return Function.apply(func, args);
    }
    throw EvaluationException('Object $dartObject is not callable');
  }

  @override
  Object? getProperty(String name) {
    if (methods.containsKey(name)) {
      return methods[name];
    }
    if (getters.containsKey(name)) {
      return getters[name]!();
    }
    throw EvaluationException('Property $name not found on $dartObject');
  }

  @override
  void setProperty(String name, Object? value) {
    if (setters.containsKey(name)) {
      setters[name]!(value);
    } else {
      throw EvaluationException(
        'Property $name is not settable on $dartObject',
      );
    }
  }
}

/// Standard library functions for Lua
/// Iterator for pairs() function - iterates over all key-value pairs in a table
class _LuaPairsIterator {
  final TableInstance table;
  int _index = 0;

  _LuaPairsIterator(this.table);

  List<Object?> next() {
    final entries = table.fields.entries.toList();
    if (_index >= entries.length) {
      return [null]; // End of iteration
    }
    final entry = entries[_index++];
    return [entry.key, entry.value];
  }
}

/// Iterator for ipairs() function - iterates over numeric indices only
class _LuaIpairsIterator {
  final TableInstance table;
  int _index = 1; // Lua arrays start at 1

  _LuaIpairsIterator(this.table);

  List<Object?> next() {
    final value = table.fields[_index];
    if (value == null) {
      return [null]; // End of iteration
    }
    return [_index++, value];
  }
}

// Helper function for next() implementation
List<Object?> _nextTableEntry(TableInstance table, Object? currentKey) {
  final entries = table.fields.entries.toList();

  if (currentKey == null) {
    // Return first entry if available
    if (entries.isNotEmpty) {
      final first = entries.first;
      return [first.key, first.value];
    }
    return [null];
  }

  // Find current key and return next entry
  for (int i = 0; i < entries.length; i++) {
    if (entries[i].key == currentKey) {
      if (i + 1 < entries.length) {
        final next = entries[i + 1];
        return [next.key, next.value];
      }
      break;
    }
  }

  return [null]; // End of iteration or key not found
}

// Create math library table
TableInstance _createMathLibrary() {
  final mathTable = TableInstance();
  mathTable.fields.addAll({
    // Constants
    'pi': pi,
    'huge': double.infinity,

    // Basic arithmetic functions
    'abs': (List<Object?> args) {
      if (args.isEmpty) return 0;
      final value = args.first;
      if (value is num) return value.abs();
      throw EvaluationException('math.abs requires a number');
    },
    'ceil': (List<Object?> args) {
      if (args.isEmpty) return 0;
      final value = args.first;
      if (value is num) return value.ceil();
      throw EvaluationException('math.ceil requires a number');
    },
    'floor': (List<Object?> args) {
      if (args.isEmpty) return 0;
      final value = args.first;
      if (value is num) return value.floor();
      throw EvaluationException('math.floor requires a number');
    },
    'max': (List<Object?> args) {
      if (args.isEmpty) return double.negativeInfinity;
      num maxVal = double.negativeInfinity;
      for (final arg in args) {
        if (arg is num) {
          if (arg > maxVal) maxVal = arg;
        } else {
          throw EvaluationException('math.max requires numbers');
        }
      }
      return maxVal;
    },
    'min': (List<Object?> args) {
      if (args.isEmpty) return double.infinity;
      num minVal = double.infinity;
      for (final arg in args) {
        if (arg is num) {
          if (arg < minVal) minVal = arg;
        } else {
          throw EvaluationException('math.min requires numbers');
        }
      }
      return minVal;
    },

    // Power and logarithm functions
    'pow': (List<Object?> args) {
      if (args.length < 2) return 1;
      final base = args[0];
      final exponent = args[1];
      if (base is num && exponent is num) {
        return pow(base, exponent);
      }
      throw EvaluationException('math.pow requires two numbers');
    },
    'sqrt': (List<Object?> args) {
      if (args.isEmpty) return 0;
      final value = args.first;
      if (value is num) return sqrt(value);
      throw EvaluationException('math.sqrt requires a number');
    },
    'log': (List<Object?> args) {
      if (args.isEmpty) return double.nan;
      final value = args.first;
      if (value is num) {
        if (args.length > 1) {
          final base = args[1];
          if (base is num) {
            return log(value) / log(base);
          }
        }
        return log(value);
      }
      throw EvaluationException('math.log requires a number');
    },
    'exp': (List<Object?> args) {
      if (args.isEmpty) return 1;
      final value = args.first;
      if (value is num) return exp(value);
      throw EvaluationException('math.exp requires a number');
    },

    // Trigonometric functions
    'sin': (List<Object?> args) {
      if (args.isEmpty) return 0;
      final value = args.first;
      if (value is num) return sin(value);
      throw EvaluationException('math.sin requires a number');
    },
    'cos': (List<Object?> args) {
      if (args.isEmpty) return 1;
      final value = args.first;
      if (value is num) return cos(value);
      throw EvaluationException('math.cos requires a number');
    },
    'tan': (List<Object?> args) {
      if (args.isEmpty) return 0;
      final value = args.first;
      if (value is num) return tan(value);
      throw EvaluationException('math.tan requires a number');
    },
    'asin': (List<Object?> args) {
      if (args.isEmpty) return 0;
      final value = args.first;
      if (value is num) return asin(value);
      throw EvaluationException('math.asin requires a number');
    },
    'acos': (List<Object?> args) {
      if (args.isEmpty) return pi / 2;
      final value = args.first;
      if (value is num) return acos(value);
      throw EvaluationException('math.acos requires a number');
    },
    'atan': (List<Object?> args) {
      if (args.isEmpty) return 0;
      final value = args.first;
      if (value is num) return atan(value);
      throw EvaluationException('math.atan requires a number');
    },
    'atan2': (List<Object?> args) {
      if (args.length < 2) return 0;
      final y = args[0];
      final x = args[1];
      if (y is num && x is num) return atan2(y, x);
      throw EvaluationException('math.atan2 requires two numbers');
    },

    // Rounding functions
    'fmod': (List<Object?> args) {
      if (args.length < 2) return 0;
      final x = args[0];
      final y = args[1];
      if (x is num && y is num) return x % y;
      throw EvaluationException('math.fmod requires two numbers');
    },
    'modf': (List<Object?> args) {
      if (args.isEmpty) return [0, 0];
      final value = args.first;
      if (value is num) {
        final intPart = value.truncate();
        final fracPart = value - intPart;
        return [intPart, fracPart];
      }
      throw EvaluationException('math.modf requires a number');
    },

    // Random functions
    'random': (List<Object?> args) {
      final random = Random();
      if (args.isEmpty) {
        return random.nextDouble();
      } else if (args.length == 1) {
        final max = args[0];
        if (max is int && max > 0) {
          return random.nextInt(max) + 1; // Lua random(n) returns 1 to n
        }
      } else if (args.length >= 2) {
        final min = args[0];
        final max = args[1];
        if (min is int && max is int && min <= max) {
          return random.nextInt(max - min + 1) + min;
        }
      }
      throw EvaluationException('math.random requires valid integer arguments');
    },
    'randomseed': (List<Object?> args) {
      // Note: Dart's Random doesn't support setting seed after creation
      // This is a simplified implementation
      return null;
    },
  });
  return mathTable;
}

/// Results `table.unpack` may return at once, Lua's `LUAI_MAXSTACK`.
const _maxUnpack = 1000000;

Never _badArgument(int n, String function, String message) =>
    throw EvaluationException("bad argument #$n to '$function' ($message)");

TableInstance _tableArg(List<Object?> args, int n, String function) {
  final t = args.elementAtOrNull(n - 1);
  if (t is TableInstance) return t;
  final got = n > args.length ? 'no value' : _luaType(t);
  _badArgument(n, function, 'table expected, got $got');
}

/// Argument [n] as an integer; nil gives [byDefault], or is refused when that
/// is null.
int _intArg(List<Object?> args, int n, String function, [int? byDefault]) {
  final arg = args.elementAtOrNull(n - 1);
  if (arg == null && byDefault != null) return byDefault;
  final v = arg is String ? num.tryParse(arg.trim()) : arg;
  if (v is! num) {
    _badArgument(n, function, 'number expected, got ${_luaType(arg)}');
  }
  if (v is int) return v;
  if (v.isFinite && v == v.truncateToDouble()) return v.toInt();
  _badArgument(n, function, 'number has no integer representation');
}

// The `table` library, after Lua 5.4's ltablib.c.
TableInstance _createTableLibrary(LuaEnv env) {
  bool lessThan(Object? a, Object? b, Object? comparator) {
    if (comparator != null) {
      return !_isFalse(env.call(comparator, [a, b]).first);
    }
    if (a is num && b is num) return a < b;
    if (a is String && b is String) return a.compareTo(b) < 0;
    final (ta, tb) = (_luaType(a), _luaType(b));
    throw EvaluationException(
      ta == tb
          ? 'attempt to compare two $ta values'
          : 'attempt to compare $ta with $tb',
    );
  }

  return TableInstance()
    ..fields.addAll({
      'insert': (List<Object?> args) {
        final t = _tableArg(args, 1, 'insert');
        final end = t.length + 1; // first empty element
        switch (args.length) {
          case 2:
            t.fields[end] = args[1];
          case 3:
            final pos = _intArg(args, 2, 'insert');
            if (pos < 1 || pos > end) {
              _badArgument(2, 'insert', 'position out of bounds');
            }
            env._charge(end - pos);
            for (var i = end; i > pos; i--) {
              t.fields[i] = t.fields[i - 1];
            }
            t.fields[pos] = args[2];
          default:
            throw EvaluationException("wrong number of arguments to 'insert'");
        }
        return null;
      },
      'remove': (List<Object?> args) {
        final t = _tableArg(args, 1, 'remove');
        final size = t.length;
        var pos = _intArg(args, 2, 'remove', size);
        if (pos != size && (pos < 1 || pos > size + 1)) {
          _badArgument(2, 'remove', 'position out of bounds');
        }
        final removed = t.fields[pos];
        if (pos < size) env._charge(size - pos);
        for (; pos < size; pos++) {
          t.fields[pos] = t.fields[pos + 1];
        }
        t.fields.remove(pos);
        return removed;
      },
      'concat': (List<Object?> args) {
        final t = _tableArg(args, 1, 'concat');
        final sep = args.elementAtOrNull(1) ?? '';
        if (sep is! String && sep is! num) {
          _badArgument(2, 'concat', 'string expected, got ${_luaType(sep)}');
        }
        final first = _intArg(args, 3, 'concat', 1);
        final last = _intArg(args, 4, 'concat', t.length);
        if (last >= first) env._charge(last - first);
        final separator = _luaToString(sep);
        final out = StringBuffer();
        for (var i = first; i <= last; i++) {
          final v = t.fields[i];
          if (v is! String && v is! num) {
            throw EvaluationException(
              "invalid value (at index $i) in table for 'concat'",
            );
          }
          out.write(_luaToString(v));
          if (i < last) out.write(separator);
          env._checkLength(out.length);
        }
        return out.toString();
      },
      'pack': (List<Object?> args) =>
          TableInstance.fromList(args)..fields['n'] = args.length,
      'unpack': (List<Object?> args) {
        final t = _tableArg(args, 1, 'unpack');
        final first = _intArg(args, 2, 'unpack', 1);
        final last = _intArg(args, 3, 'unpack', t.length);
        if (first > last) return <Object?>[];
        final count = last - first; // negative when it overflowed
        if (count < 0 || count >= _maxUnpack) {
          throw EvaluationException('too many results to unpack');
        }
        env._charge(count);
        return [for (var i = first; i <= last; i++) t.fields[i]];
      },
      'sort': (List<Object?> args) {
        final t = _tableArg(args, 1, 'sort');
        final comparator = args.elementAtOrNull(1);
        if (comparator != null && _luaType(comparator) != 'function') {
          _badArgument(
            2,
            'sort',
            'function expected, got ${_luaType(comparator)}',
          );
        }
        final n = t.length;
        env._charge(n);
        final values = [for (var i = 1; i <= n; i++) t.fields[i]];
        // Lua's sort only asks "less than?", and is not stable either.
        values.sort((a, b) => lessThan(a, b, comparator) ? -1 : 1);
        for (var i = 0; i < n; i++) {
          t.fields[i + 1] = values[i];
        }
        return null;
      },
    });
}

/// Whether a script may catch [e]: not the step limit, which would otherwise
/// be no limit, nor failures of the Dart VM itself.
bool _isCatchable(Object e) => switch (e) {
  StepLimitException() || StackOverflowError() || OutOfMemoryError() => false,
  Exception() || Error() => true,
  _ => false,
};

/// What `pcall` hands the script for a caught error [e].
Object? _errorValue(Object e) => switch (e) {
  LuaError() => e.value,
  EvaluationException() => e.message,
  _ => '$e',
};

// error, assert, pcall, xpcall and select, after Lua 5.4's lbaselib.c.
Map<String, LuaFunction> _createErrorFunctions(LuaEnv env) {
  List<Object?> protectedCall(Object? function, List<Object?> args) {
    try {
      return env.call(function, args)..insert(0, true);
    } catch (e) {
      if (!_isCatchable(e)) rethrow;
      return [false, _errorValue(e)];
    }
  }

  return {
    'error': (args) => throw LuaError(args.firstOrNull),
    'assert': (args) {
      if (args.isEmpty) _badArgument(1, 'assert', 'value expected');
      if (!_isFalse(args.first)) return args;
      throw LuaError(args.length > 1 ? args[1] : 'assertion failed!');
    },
    'pcall': (args) {
      if (args.isEmpty) _badArgument(1, 'pcall', 'value expected');
      return protectedCall(args.first, args.sublist(1));
    },
    'xpcall': (args) {
      if (args.length < 2) _badArgument(2, 'xpcall', 'value expected');
      final handler = args[1];
      final result = protectedCall(args.first, args.sublist(2));
      if (result.first == true) return result;
      // An error in the handler is an error in error handling, as in Lua.
      final handled = protectedCall(handler, [result[1]]);
      return [false, handled.length > 1 ? handled[1] : null];
    },
    'select': (args) {
      final n = args.firstOrNull;
      final count = args.length - 1;
      if (n == '#') return count;
      final i = _intArg(args, 1, 'select');
      if (i < 0) {
        if (-i > count) _badArgument(1, 'select', 'index out of range');
        return args.sublist(args.length + i);
      }
      if (i == 0) _badArgument(1, 'select', 'index out of range');
      return i > count ? <Object?>[] : args.sublist(i);
    },
  };
}

// Create string library table
TableInstance _createStringLibrary(LuaEnv env) {
  final stringTable = TableInstance();
  stringTable.fields.addAll({
    'len': (List<Object?> args) {
      if (args.isEmpty) return 0;
      final value = args.first;
      if (value is String) return value.length;
      throw EvaluationException('string.len requires a string');
    },
    'upper': (List<Object?> args) {
      if (args.isEmpty) return '';
      final value = args.first;
      if (value is String) return value.toUpperCase();
      throw EvaluationException('string.upper requires a string');
    },
    'lower': (List<Object?> args) {
      if (args.isEmpty) return '';
      final value = args.first;
      if (value is String) return value.toLowerCase();
      throw EvaluationException('string.lower requires a string');
    },
    'sub': (List<Object?> args) {
      if (args.isEmpty) return '';
      final str = args[0];
      if (str is! String) {
        throw EvaluationException('string.sub requires a string');
      }

      int start = 1;
      int end = str.length;

      if (args.length > 1 && args[1] is int) {
        start = args[1] as int;
      }
      if (args.length > 2 && args[2] is int) {
        end = args[2] as int;
      }

      // Convert to 0-based indexing (Lua uses 1-based)
      start = (start > 0) ? start - 1 : str.length + start;
      end = (end > 0) ? end : str.length + end + 1;

      start = start.clamp(0, str.length);
      end = end.clamp(0, str.length);

      if (start > end) return '';
      return str.substring(start, end);
    },
    'find': (List<Object?> args) {
      if (args.length < 2) return null;
      final str = args[0];
      final pattern = args[1];
      if (str is! String || pattern is! String) {
        throw EvaluationException('string.find requires two strings');
      }

      int startPos = 0;
      if (args.length > 2 && args[2] is int) {
        startPos = (args[2] as int) - 1; // Convert to 0-based
        startPos = startPos.clamp(0, str.length);
      }

      final index = str.indexOf(pattern, startPos);
      if (index == -1) return null;
      return [index + 1, index + pattern.length]; // Convert back to 1-based
    },
    'rep': (List<Object?> args) {
      if (args.length < 2) return '';
      final str = args[0];
      final count = args[1];
      if (str is! String || count is! int) {
        throw EvaluationException('string.rep requires a string and number');
      }
      if (count <= 0 || str.isEmpty) return '';
      env._checkRepeat(str.length, count);
      return str * count;
    },
    'reverse': (List<Object?> args) {
      if (args.isEmpty) return '';
      final value = args.first;
      if (value is String) {
        return value.split('').reversed.join();
      }
      throw EvaluationException('string.reverse requires a string');
    },
    'char': (List<Object?> args) {
      final result = StringBuffer();
      for (final arg in args) {
        if (arg is int && arg >= 0 && arg <= 255) {
          result.writeCharCode(arg);
        } else {
          throw EvaluationException(
            'string.char requires valid character codes',
          );
        }
      }
      return result.toString();
    },
    'byte': (List<Object?> args) {
      if (args.isEmpty) return null;
      final str = args[0];
      if (str is! String) {
        throw EvaluationException('string.byte requires a string');
      }

      int pos = 1;
      if (args.length > 1 && args[1] is int) {
        pos = args[1] as int;
      }

      // Convert to 0-based indexing
      pos = pos - 1;
      if (pos < 0 || pos >= str.length) return null;

      return str.codeUnitAt(pos);
    },
    'format': (List<Object?> args) {
      // Simplified format implementation - just basic %s, %d, %f support
      if (args.isEmpty) return '';
      final format = args[0];
      if (format is! String) {
        throw EvaluationException('string.format requires a format string');
      }

      String result = format;
      int argIndex = 1;

      result = result.replaceAllMapped(RegExp('%[sdqfg]'), (match) {
        if (argIndex < args.length) {
          final arg = args[argIndex++];
          switch (match.group(0)) {
            case '%s':
              return _luaToString(arg);
            case '%d':
              if (arg is num) return arg.toInt().toString();
              return '0';
            case '%f':
            case '%g':
              if (arg is num) return arg.toString();
              return '0';
            case '%q':
              if (arg is String) return '"${arg.replaceAll('"', r'\"')}"';
              return _luaToString(arg);
          }
        }
        return match.group(0) ?? '';
      });

      return result.replaceAll('%%', '%');
    },
  });
  return stringTable;
}

Map<String, LuaFunction> _getStandardLibrary(LuaOutputWriter output) {
  return {
    // Basic functions
    'print': (args) {
      final text = args.map(_luaToString).join('\t');
      output.writeLine(text);
      return null;
    },
    'type': (args) => _luaType(args.firstOrNull),
    'tostring': (args) {
      if (args.isEmpty) return 'nil';
      return _luaToString(args.first);
    },
    'tonumber': (args) {
      if (args.isEmpty) return null;
      final value = args.first;
      if (value is num) return value;
      if (value is String) {
        final parsed = num.tryParse(value);
        return parsed;
      }
      return null;
    },

    // Table iteration functions
    'pairs': (args) {
      if (args.isEmpty) return null;
      final value = args.first;
      if (value is! TableInstance) {
        throw EvaluationException('pairs() requires a table');
      }
      return _LuaPairsIterator(value);
    },
    'ipairs': (args) {
      if (args.isEmpty) return null;
      final value = args.first;
      if (value is! TableInstance) {
        throw EvaluationException('ipairs() requires a table');
      }
      return _LuaIpairsIterator(value);
    },
    'next': (args) {
      if (args.isEmpty) return null;
      final table = args.first;
      if (table is! TableInstance) {
        throw EvaluationException('next() requires a table');
      }
      final key = args.length > 1 ? args[1] : null;
      return _nextTableEntry(table, key);
    },

    // Raw table access functions
    'rawget': (args) {
      if (args.length < 2) return null;
      final table = args[0];
      final key = args[1];
      if (table is! TableInstance) {
        throw EvaluationException('rawget() requires a table');
      }
      return table.fields[key];
    },
    'rawset': (args) {
      if (args.length < 3) return args.isNotEmpty ? args[0] : null;
      final table = args[0];
      final key = args[1];
      final value = args[2];
      if (table is! TableInstance) {
        throw EvaluationException('rawset() requires a table');
      }
      if (key != null) {
        table.fields[key] = value;
      }
      return table;
    },

    // Metatable functions
    'getmetatable': (args) {
      if (args.isEmpty) return null;
      final value = args.first;
      if (value is TableInstance) {
        return value.metatable;
      }
      return null;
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
      table.metatable = metatable as TableInstance?;
      return table;
    },
  };
}

String _luaType(Object? value) => switch (value) {
  null => 'nil',
  bool() => 'boolean',
  num() => 'number',
  String() => 'string',
  TableInstance() => 'table',
  _LuaFunction() || LuaFunction() => 'function',
  _ => 'userdata',
};

String _luaToString(Object? value) {
  if (value == null) return 'nil';
  if (value is bool) return value.toString();
  if (value is num) {
    if (value is int) return value.toString();
    if (value == value.toInt()) return value.toInt().toString();
    return value.toString();
  }
  if (value is String) return value;
  if (value is TableInstance) {
    return 'table: ${value.hashCode.toRadixString(16)}';
  }
  if (value is _LuaFunction || value is LuaFunction) {
    return 'function: ${value.hashCode.toRadixString(16)}';
  }
  if (value is LuaDartObject) return value.dartObject.toString();
  return value.toString();
}
