// Lua 5.4's integer and float arithmetic, after lvm.c and llimits.h, and the
// math library, translated from lmathlib.c.
//
// Copyright (C) 1994-2024 Lua.org, PUC-Rio.
//
// Permission is hereby granted, free of charge, to any person obtaining
// a copy of this software and associated documentation files (the
// "Software"), to deal in the Software without restriction, including
// without limitation the rights to use, copy, modify, merge, publish,
// distribute, sublicense, and/or sell copies of the Software, and to
// permit persons to whom the Software is furnished to do so, subject to
// the following conditions:
//
// The above copyright notice and this permission notice shall be
// included in all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
// EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
// MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
// IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
// CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
// TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
// SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

part of 'evaluator.dart';

/// [v] as a number for arithmetic: a number, or a string that reads as one.
num? _toNumber(Object? v) =>
    v is num ? v : (v is String ? luaParseNumber(v) : null);

/// [v] as an integer when it is one exactly: an int, or a float with an
/// integral value in range.
int? _exactInt(num v) {
  if (v is int) return v;
  if (v == v.truncateToDouble() &&
      v >= -9223372036854775808.0 &&
      v < 9223372036854775808.0) {
    return v.toInt();
  }
  return null;
}

/// Whether [a] < [b] as unsigned 64-bit integers.
bool _unsignedLess(int a, int b) => (a ^ minInteger) < (b ^ minInteger);

num _arithOperand(Object? v) =>
    _toNumber(v) ??
    (throw EvaluationException(
      'attempt to perform arithmetic on a ${_luaType(v)} value',
    ));

(num, num) _arithOperands(Object? a, Object? b) =>
    (_arithOperand(a), _arithOperand(b));

int _bitOperand(Object? v) {
  if (v is int) return v;
  final n = _toNumber(v);
  if (n == null) {
    throw EvaluationException(
      'attempt to perform bitwise operation on a ${_luaType(v)} value',
    );
  }
  return _exactInt(n) ??
      (throw EvaluationException('number has no integer representation'));
}

// Dart's int + int is an int and anything with a double is a double, which
// is Lua's rule for + - *; ints wrap around on overflow as Lua's do.
num _add(Object? a, Object? b) {
  if (a is num && b is num) return a + b;
  final (x, y) = _arithOperands(a, b);
  return x + y;
}

num _subtract(Object? a, Object? b) {
  if (a is num && b is num) return a - b;
  final (x, y) = _arithOperands(a, b);
  return x - y;
}

num _multiply(Object? a, Object? b) {
  if (a is num && b is num) return a * b;
  final (x, y) = _arithOperands(a, b);
  return x * y;
}

double _divide(Object? a, Object? b) {
  final (x, y) = _arithOperands(a, b);
  return x / y;
}

double _power(Object? a, Object? b) {
  final (x, y) = _arithOperands(a, b);
  return pow(x.toDouble(), y.toDouble()).toDouble();
}

/// `//`: the floor of the quotient, an integer for two integers.
num _floorDivide(Object? a, Object? b) {
  final (x, y) = _arithOperands(a, b);
  if (x is int && y is int) {
    if (y == 0) throw EvaluationException("attempt to perform 'n//0'");
    if (y == -1) return -x; // avoids the overflow of minint // -1
    final q = x ~/ y;
    return q * y != x && (x ^ y) < 0 ? q - 1 : q;
  }
  return (x / y).floorToDouble();
}

/// `%`: the remainder with the sign of the divisor, as luaV_mod and
/// luai_nummod.
num _modulo(Object? a, Object? b) {
  final (x, y) = _arithOperands(a, b);
  if (x is int && y is int) {
    if (y == 0) throw EvaluationException("attempt to perform 'n%%0'");
    if (y == -1) return 0;
    final m = x.remainder(y);
    return m != 0 && (m ^ y) < 0 ? m + y : m;
  }
  final d = y.toDouble();
  var m = x.toDouble().remainder(d);
  if (m > 0 ? d < 0 : (m < 0 && d != m)) m += d;
  return m;
}

num _negate(Object? a) => -_arithOperand(a);

int _bitAnd(Object? a, Object? b) => _bitOperand(a) & _bitOperand(b);
int _bitOr(Object? a, Object? b) => _bitOperand(a) | _bitOperand(b);
int _bitXor(Object? a, Object? b) => _bitOperand(a) ^ _bitOperand(b);
int _shl(Object? a, Object? b) => _shiftLeft(_bitOperand(a), _bitOperand(b));
int _shr(Object? a, Object? b) => _shiftLeft(_bitOperand(a), -_bitOperand(b));
int _bitNot(Object? a) => ~_bitOperand(a);

/// [x] shifted left by [n], right (logically) when [n] is negative.
int _shiftLeft(int x, int n) {
  if (n <= -64 || n >= 64) return 0;
  return n >= 0 ? x << n : x >>> -n;
}

/// [v] as Lua's tostring writes a float: `%.14g`, with `.0` on an integral
/// value so that it still reads as a float.
String _floatToString(double v) {
  // Integral and short: %.14g is the integer's digits.
  if (v == v.truncateToDouble() &&
      v.abs() < 1e14 &&
      !(v == 0 && v.isNegative)) {
    return '${v.toInt()}.0';
  }
  if (v.isNaN) return v.isNegative ? '-nan' : 'nan';
  if (v.isInfinite) return v > 0 ? 'inf' : '-inf';
  final s = '${v.isNegative ? '-' : ''}${_general(v.abs(), 14, false)}';
  return s.contains('.') || s.contains('e') ? s : '$s.0';
}

num _numArg(List<Object?> args, int n, String function) {
  final v = args.elementAtOrNull(n - 1);
  final x = _toNumber(v);
  if (x != null) return x;
  _typeError(args, n, function, 'number');
}

double _floatArg(List<Object?> args, int n, String function) =>
    _numArg(args, n, function).toDouble();

/// [d] as an integer when it fits, else as the float, as lua_Number2Integer
/// is used by floor and ceil.
num _floatToInt(double d) => _exactInt(d) ?? d;

TableInstance _createMathLibrary() {
  var random = Random();

  /// A random integer in [low, up], as lmathlib.c's project.
  int project(int low, int up) {
    final range = up - low; // as unsigned
    if (range >= 0 && range < 0xffffffff) {
      return low + random.nextInt(range + 1);
    }
    // Smallest 2^b - 1 not below range, then draw until inside it.
    var mask = range;
    for (var shift = 1; shift < 64; shift <<= 1) {
      mask |= mask >>> shift;
    }
    while (true) {
      final r =
          ((random.nextInt(1 << 32) << 32) | random.nextInt(1 << 32)) & mask;
      if (!_unsignedLess(range, r)) return low + r;
    }
  }

  num minMax(List<Object?> args, String function, bool max) {
    var best = _numArg(args, 1, function);
    for (var i = 2; i <= args.length; i++) {
      final v = _numArg(args, i, function);
      if (max ? best < v : v < best) best = v;
    }
    return best;
  }

  double unary(List<Object?> args, String f, double Function(double) op) =>
      op(_floatArg(args, 1, f));

  final math = TableInstance();
  math.fields.addAll({
    'pi': pi,
    'huge': double.infinity,
    'maxinteger': maxInteger,
    'mininteger': minInteger,
    'abs': (List<Object?> args) {
      final x = _numArg(args, 1, 'abs');
      return x is int ? (x < 0 ? -x : x) : x.abs();
    },
    'ceil': (List<Object?> args) {
      final x = _numArg(args, 1, 'ceil');
      return x is int ? x : _floatToInt(x.toDouble().ceilToDouble());
    },
    'floor': (List<Object?> args) {
      final x = _numArg(args, 1, 'floor');
      return x is int ? x : _floatToInt(x.toDouble().floorToDouble());
    },
    'fmod': (List<Object?> args) {
      final x = _numArg(args, 1, 'fmod');
      final y = _numArg(args, 2, 'fmod');
      if (x is int && y is int) {
        if (y == 0) _badArgument(2, 'fmod', 'zero');
        return y == -1 ? 0 : x.remainder(y); // C's %, truncating
      }
      return x.toDouble().remainder(y.toDouble());
    },
    'modf': (List<Object?> args) {
      final x = _numArg(args, 1, 'modf');
      if (x is int) return [x, 0.0];
      final d = x.toDouble();
      final n = d < 0 ? d.ceilToDouble() : d.floorToDouble();
      return [n, n == d ? 0.0 : d - n];
    },
    'sqrt': (List<Object?> args) => unary(args, 'sqrt', sqrt),
    'exp': (List<Object?> args) => unary(args, 'exp', exp),
    'sin': (List<Object?> args) => unary(args, 'sin', sin),
    'cos': (List<Object?> args) => unary(args, 'cos', cos),
    'tan': (List<Object?> args) => unary(args, 'tan', tan),
    'asin': (List<Object?> args) => unary(args, 'asin', asin),
    'acos': (List<Object?> args) => unary(args, 'acos', acos),
    'atan': (List<Object?> args) {
      final y = _floatArg(args, 1, 'atan');
      final x = args.length > 1 && args[1] != null
          ? _floatArg(args, 2, 'atan')
          : 1.0;
      return atan2(y, x);
    },
    'log': (List<Object?> args) {
      final x = _floatArg(args, 1, 'log');
      if (args.length < 2 || args[1] == null) return log(x);
      final base = _floatArg(args, 2, 'log');
      if (base == 2) return log(x) / ln2;
      if (base == 10) return log(x) / ln10;
      return log(x) / log(base);
    },
    'tointeger': (List<Object?> args) {
      if (args.isEmpty) _badArgument(1, 'tointeger', 'value expected');
      final n = _toNumber(args.first);
      return n == null ? null : _exactInt(n);
    },
    'type': (List<Object?> args) {
      if (args.isEmpty) _badArgument(1, 'type', 'value expected');
      return switch (args.first) {
        int() => 'integer',
        double() => 'float',
        _ => null,
      };
    },
    'ult': (List<Object?> args) =>
        _unsignedLess(_intArg(args, 1, 'ult'), _intArg(args, 2, 'ult')),
    'max': (List<Object?> args) => minMax(args, 'max', true),
    'min': (List<Object?> args) => minMax(args, 'min', false),
    'random': (List<Object?> args) {
      final int low, up;
      switch (args.length) {
        case 0:
          return random.nextDouble();
        case 1:
          low = 1;
          up = _intArg(args, 1, 'random');
          if (up == 0) return project(minInteger, maxInteger);
        case 2:
          low = _intArg(args, 1, 'random');
          up = _intArg(args, 2, 'random');
        default:
          throw EvaluationException('wrong number of arguments');
      }
      if (low > up) _badArgument(1, 'random', 'interval is empty');
      return project(low, up);
    },
    'randomseed': (List<Object?> args) {
      final seed = args.isEmpty ? null : _numArg(args, 1, 'randomseed');
      random = seed == null
          ? Random()
          : Random(_exactInt(seed) ?? seed.hashCode);
      return null;
    },
    // Lua 5.3's, kept for scripts written against it.
    'pow': (List<Object?> args) =>
        pow(_floatArg(args, 1, 'pow'), _floatArg(args, 2, 'pow')).toDouble(),
    'atan2': (List<Object?> args) =>
        atan2(_floatArg(args, 1, 'atan2'), _floatArg(args, 2, 'atan2')),
  });
  return math;
}
