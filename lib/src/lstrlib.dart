// Lua string patterns and string.format, translated from Lua 5.4's lstrlib.c.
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

const _esc = 0x25; // %
const _maxCaptures = 32;
const _capUnfinished = -1;
const _capPosition = -2;
const _maxMatchDepth = 200;
final _specials = RegExp(r'[\^$*+?.(\[%-]');
final _trailingZeros = RegExp(r'0+$');
final _trailingFraction = RegExp(r'\.?0+$');

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;
bool _isLower(int c) => c >= 0x61 && c <= 0x7a;
bool _isUpper(int c) => c >= 0x41 && c <= 0x5a;
bool _isAlpha(int c) => _isLower(c) || _isUpper(c);
bool _isAlnum(int c) => _isAlpha(c) || _isDigit(c);
bool _isSpace(int c) => c == 0x20 || (c >= 0x09 && c <= 0x0d);
bool _isCntrl(int c) => c < 0x20 || c == 0x7f;
bool _isGraph(int c) => c > 0x20 && c < 0x7f;
bool _isPunct(int c) => _isGraph(c) && !_isAlnum(c);
bool _isXDigit(int c) =>
    _isDigit(c) || (c >= 0x61 && c <= 0x66) || (c >= 0x41 && c <= 0x46);

bool _matchClass(int c, int cl) {
  final bool res;
  switch (_isUpper(cl) ? cl + 0x20 : cl) {
    case 0x61: // a
      res = _isAlpha(c);
    case 0x63: // c
      res = _isCntrl(c);
    case 0x64: // d
      res = _isDigit(c);
    case 0x67: // g
      res = _isGraph(c);
    case 0x6c: // l
      res = _isLower(c);
    case 0x70: // p
      res = _isPunct(c);
    case 0x73: // s
      res = _isSpace(c);
    case 0x75: // u
      res = _isUpper(c);
    case 0x77: // w
      res = _isAlnum(c);
    case 0x78: // x
      res = _isXDigit(c);
    case 0x7a: // z, deprecated in Lua 5.2 but still accepted
      res = c == 0;
    default:
      return cl == c;
  }
  return _isUpper(cl) ? !res : res;
}

/// One match attempt of [pat] against [src], with its captures.
class _MatchState {
  final String src;
  final String pat;
  final void Function() step;
  var matchDepth = _maxMatchDepth;
  var level = 0;
  final _init = List.filled(_maxCaptures, 0);
  final _len = List.filled(_maxCaptures, 0);

  _MatchState(this.src, this.pat, this.step);

  void reset() {
    level = 0;
    matchDepth = _maxMatchDepth;
  }

  int _p(int i) => pat.codeUnitAt(i);

  int _checkCapture(int l) {
    l -= 0x31; // '1'
    if (l < 0 || l >= level || _len[l] == _capUnfinished) {
      throw LuaError('invalid capture index %${l + 1}');
    }
    return l;
  }

  int _captureToClose() {
    for (var l = level - 1; l >= 0; l--) {
      if (_len[l] == _capUnfinished) return l;
    }
    throw LuaError('invalid pattern capture');
  }

  int _classEnd(int p) {
    final c = _p(p++);
    if (c == _esc) {
      if (p >= pat.length) throw LuaError("malformed pattern (ends with '%')");
      return p + 1;
    }
    if (c == 0x5b) {
      if (p < pat.length && _p(p) == 0x5e) p++;
      // The first character after `[` or `[^` is never the closing `]`.
      do {
        if (p >= pat.length) {
          throw LuaError("malformed pattern (missing ']')");
        }
        if (_p(p++) == _esc && p < pat.length) p++;
      } while (p >= pat.length || _p(p) != 0x5d);
      return p + 1;
    }
    return p;
  }

  /// Whether [c] is in the set `[...]` from [p] (at `[`) to [ec] (at `]`).
  bool _matchBracketClass(int c, int p, int ec) {
    var sig = true;
    if (_p(p + 1) == 0x5e) {
      sig = false;
      p++;
    }
    while (++p < ec) {
      if (_p(p) == _esc) {
        p++;
        if (_matchClass(c, _p(p))) return sig;
      } else if (_p(p + 1) == 0x2d && p + 2 < ec) {
        p += 2;
        if (_p(p - 2) <= c && c <= _p(p)) return sig;
      } else if (_p(p) == c) {
        return sig;
      }
    }
    return !sig;
  }

  bool _singleMatch(int s, int p, int ep) {
    if (s >= src.length) return false;
    final c = src.codeUnitAt(s);
    return switch (_p(p)) {
      0x2e => true, // .
      _esc => _matchClass(c, _p(p + 1)),
      0x5b => _matchBracketClass(c, p, ep - 1),
      final pc => pc == c,
    };
  }

  int? _matchBalance(int s, int p) {
    if (p + 1 >= pat.length) {
      throw LuaError("malformed pattern (missing arguments to '%b')");
    }
    if (s >= src.length || src.codeUnitAt(s) != _p(p)) return null;
    final (b, e) = (_p(p), _p(p + 1));
    var cont = 1;
    while (++s < src.length) {
      final c = src.codeUnitAt(s);
      if (c == e) {
        if (--cont == 0) return s + 1;
      } else if (c == b) {
        cont++;
      }
    }
    return null;
  }

  int? _maxExpand(int s, int p, int ep) {
    var i = 0;
    while (_singleMatch(s + i, p, ep)) {
      i++;
    }
    // Try with the most repetitions first, then fewer.
    for (; i >= 0; i--) {
      final r = match(s + i, ep + 1);
      if (r != null) return r;
    }
    return null;
  }

  int? _minExpand(int s, int p, int ep) {
    while (true) {
      final r = match(s, ep + 1);
      if (r != null) return r;
      if (!_singleMatch(s, p, ep)) return null;
      s++;
    }
  }

  int? _startCapture(int s, int p, int what) {
    if (level >= _maxCaptures) throw LuaError('too many captures');
    _init[level] = s;
    _len[level] = what;
    level++;
    final r = match(s, p);
    if (r == null) level--;
    return r;
  }

  int? _endCapture(int s, int p) {
    final l = _captureToClose();
    _len[l] = s - _init[l];
    final r = match(s, p);
    if (r == null) _len[l] = _capUnfinished;
    return r;
  }

  int? _matchCapture(int s, int l) {
    l = _checkCapture(l);
    final len = _len[l];
    if (src.length - s >= len &&
        src.startsWith(src.substring(_init[l], _init[l] + len), s)) {
      return s + len;
    }
    return null;
  }

  /// The end of the match of the pattern from [p] at [s], or null.
  int? match(int s, int p) {
    if (matchDepth-- == 0) throw LuaError('pattern too complex');
    step();
    try {
      while (p < pat.length) {
        final c = _p(p);
        if (c == 0x28) {
          // (
          return p + 1 < pat.length && _p(p + 1) == 0x29
              ? _startCapture(s, p + 2, _capPosition)
              : _startCapture(s, p + 1, _capUnfinished);
        }
        if (c == 0x29) return _endCapture(s, p + 1); // )
        if (c == 0x24 && p + 1 == pat.length) {
          return s == src.length ? s : null; // $ at the end
        }
        if (c == _esc && p + 1 < pat.length) {
          final next = _p(p + 1);
          if (next == 0x62) {
            // %b
            final e = _matchBalance(s, p + 2);
            if (e == null) return null;
            s = e;
            p += 4;
            continue;
          }
          if (next == 0x66) {
            // %f
            p += 2;
            if (p >= pat.length || _p(p) != 0x5b) {
              throw LuaError("missing '[' after '%f' in pattern");
            }
            final ep = _classEnd(p);
            final prev = s == 0 ? 0 : src.codeUnitAt(s - 1);
            final cur = s < src.length ? src.codeUnitAt(s) : 0;
            if (_matchBracketClass(prev, p, ep - 1) ||
                !_matchBracketClass(cur, p, ep - 1)) {
              return null;
            }
            p = ep;
            continue;
          }
          if (_isDigit(next)) {
            // %0-9
            final e = _matchCapture(s, next);
            if (e == null) return null;
            s = e;
            p += 2;
            continue;
          }
        }
        final ep = _classEnd(p);
        final epc = ep < pat.length ? _p(ep) : -1;
        if (!_singleMatch(s, p, ep)) {
          // *, ? and - accept zero repetitions.
          if (epc == 0x2a || epc == 0x3f || epc == 0x2d) {
            p = ep + 1;
            continue;
          }
          return null;
        }
        switch (epc) {
          case 0x3f: // ?
            final r = match(s + 1, ep + 1);
            if (r != null) return r;
            p = ep + 1;
          case 0x2b: // +
            return _maxExpand(s + 1, p, ep);
          case 0x2a: // *
            return _maxExpand(s, p, ep);
          case 0x2d: // -
            return _minExpand(s, p, ep);
          default:
            s++;
            p = ep;
        }
      }
      return s;
    } finally {
      matchDepth++;
    }
  }

  /// Capture [i] of a match from [s] to [e]; with no captures, capture 0 is
  /// the whole match.
  Object? capture(int i, int s, int e) {
    if (i >= level) {
      if (i != 0) throw LuaError('invalid capture index %${i + 1}');
      return src.substring(s, e);
    }
    final len = _len[i];
    if (len == _capUnfinished) throw LuaError('unfinished capture');
    if (len == _capPosition) return _init[i] + 1;
    return src.substring(_init[i], _init[i] + len);
  }

  /// The captures of a match from [s] to [e], or the whole match when there
  /// are none and [whole] is set.
  List<Object?> captures(int s, int e, {bool whole = true}) => [
    for (var i = 0; i < (level == 0 && whole ? 1 : level); i++)
      capture(i, s, e),
  ];
}

String _strArg(List<Object?> args, int n, String function) {
  final v = args.elementAtOrNull(n - 1);
  if (v is String) return v;
  if (v is num) return _luaToString(v);
  final got = n > args.length ? 'no value' : _luaType(v);
  _badArgument(n, function, 'string expected, got $got');
}

/// A 1-based start position [pos] made relative to a string of [length], as
/// lstrlib.c's posrelatI.
int _startPosition(int pos, int length) {
  if (pos > 0) return pos;
  if (pos == 0 || pos < -length) return 1;
  return length + pos + 1;
}

/// A 1-based end position [pos] made relative to a string of [length], as
/// lstrlib.c's getendpos.
int _endPosition(int pos, int length) {
  if (pos > length) return length;
  if (pos >= 0) return pos;
  if (pos < -length) return 0;
  return length + pos + 1;
}

/// string.find and string.match.
Object? _strFind(LuaEnv env, List<Object?> args, {required bool find}) {
  final name = find ? 'find' : 'match';
  final s = _strArg(args, 1, name);
  final p = _strArg(args, 2, name);
  final init = _startPosition(_intArg(args, 3, name, 1), s.length) - 1;
  if (init > s.length) return null;
  final plain = args.length > 3 && !_isFalse(args[3]);
  if (find && (plain || !p.contains(_specials))) {
    env._charge(s.length - init);
    final i = s.indexOf(p, init);
    return i < 0 ? null : [i + 1, i + p.length];
  }
  final ms = _MatchState(s, p, env._step);
  final anchor = p.startsWith('^');
  var start = init;
  do {
    ms.reset();
    final e = ms.match(start, anchor ? 1 : 0);
    if (e != null) {
      if (!find) return ms.captures(start, e);
      return [start + 1, e, ...ms.captures(start, e, whole: false)];
    }
  } while (start++ < s.length && !anchor);
  return null;
}

LuaFunction _strGmatch(LuaEnv env, List<Object?> args) {
  final s = _strArg(args, 1, 'gmatch');
  final p = _strArg(args, 2, 'gmatch');
  var pos = _startPosition(_intArg(args, 3, 'gmatch', 1), s.length) - 1;
  int? lastMatch;
  final ms = _MatchState(s, p, env._step);
  return (_) {
    for (; pos <= s.length; pos++) {
      ms.reset();
      final e = ms.match(pos, 0);
      if (e != null && e != lastMatch) {
        final start = pos;
        pos = lastMatch = e;
        return ms.captures(start, e);
      }
    }
    return null;
  };
}

List<Object?> _strGsub(LuaEnv env, List<Object?> args) {
  final s = _strArg(args, 1, 'gsub');
  final p = _strArg(args, 2, 'gsub');
  final repl = args.elementAtOrNull(2);
  if (repl is! String &&
      repl is! num &&
      repl is! TableInstance &&
      !_isCallable(repl)) {
    _badArgument(
      3,
      'gsub',
      'string/function/table expected, got '
          '${args.length < 3 ? 'no value' : _luaType(repl)}',
    );
  }
  final maxN = _intArg(args, 4, 'gsub', s.length + 1);
  final anchor = p.startsWith('^');
  final ms = _MatchState(s, p, env._step);
  final out = StringBuffer();
  var (src, n) = (0, 0);
  int? lastMatch;

  final r = repl is String || repl is num ? _luaToString(repl) : null;

  void addValue(int start, int e) {
    final Object? value;
    if (r != null) {
      for (var i = 0; i < r.length; i++) {
        final c = r.codeUnitAt(i);
        if (c != _esc) {
          out.writeCharCode(c);
          continue;
        }
        if (++i == r.length) {
          throw LuaError("invalid use of '%' in replacement string");
        }
        final d = r.codeUnitAt(i);
        if (d == _esc) {
          out.write('%');
        } else if (d == 0x30) {
          out.write(s.substring(start, e));
        } else if (_isDigit(d)) {
          out.write(_luaToString(ms.capture(d - 0x31, start, e)));
        } else {
          throw LuaError("invalid use of '%' in replacement string");
        }
      }
      return;
    } else if (repl is TableInstance) {
      value = repl.fields[ms.capture(0, start, e)];
    } else {
      final result = env._invokeCounted(repl, ms.captures(start, e));
      value = result is List ? result.firstOrNull : result;
    }
    if (_isFalse(value)) {
      out.write(s.substring(start, e)); // keep the original text
    } else if (value is String || value is num) {
      out.write(_luaToString(value));
    } else {
      throw LuaError('invalid replacement value (a ${_luaType(value)})');
    }
  }

  while (n < maxN) {
    ms.reset();
    final e = ms.match(src, anchor ? 1 : 0);
    if (e != null && e != lastMatch) {
      n++;
      addValue(src, e);
      src = lastMatch = e;
    } else if (src < s.length) {
      out.writeCharCode(s.codeUnitAt(src++));
    } else {
      break;
    }
    env._checkLength(out.length);
    if (anchor) break;
  }
  if (src < s.length) out.write(s.substring(src));
  env._checkLength(out.length);
  return [out.toString(), n];
}

/// string.format, after lstrlib.c's str_format.
String _strFormat(LuaEnv env, List<Object?> args) {
  final format = _strArg(args, 1, 'format');
  final out = StringBuffer();
  var arg = 1;

  Object? next() {
    if (++arg > args.length) _badArgument(arg, 'format', 'no value');
    return args[arg - 1];
  }

  int integer() {
    next();
    return _intArg(args, arg, 'format');
  }

  double number() {
    next();
    return _floatArg(args, arg, 'format');
  }

  for (var i = 0; i < format.length; i++) {
    final c = format.codeUnitAt(i);
    if (c != _esc) {
      out.writeCharCode(c);
      continue;
    }
    if (++i == format.length) {
      throw LuaError("invalid conversion '%' to 'format'");
    }
    if (format.codeUnitAt(i) == _esc) {
      out.write('%');
      continue;
    }
    // %[flags][width][.precision]conversion; lstrlib.c allows two digits
    // for each number.
    final start = i;
    while (i < format.length && '-+ #0'.contains(format[i])) {
      i++;
    }
    final flags = format.substring(start, i);
    int? digits(int max) {
      final from = i;
      while (i < format.length &&
          i - from < max &&
          _isDigit(format.codeUnitAt(i))) {
        i++;
      }
      return i == from ? null : int.parse(format.substring(from, i));
    }

    final width = digits(2) ?? 0;
    int? precision;
    if (i < format.length && format[i] == '.') {
      i++;
      precision = digits(2) ?? 0;
    }
    final spec = i < format.length ? format[i] : '';
    if (spec.isEmpty || (i < format.length && _isDigit(format.codeUnitAt(i)))) {
      throw LuaError(
        "invalid conversion '%${format.substring(start, min(i + 1, format.length))}' to 'format'",
      );
    }
    final f = _FormatSpec(flags, width, precision);
    switch (spec) {
      case 'c':
        out.write(f.pad(String.fromCharCode(integer() & 0xff)));
      case 'd' || 'i':
        out.write(f.integer(integer()));
      case 'o' || 'x' || 'X':
        out.write(f.unsigned(integer(), spec));
      case 'a' || 'A' || 'e' || 'E' || 'f' || 'F' || 'g' || 'G':
        out.write(f.float(number(), spec));
      case 'p':
        final v = next();
        out.write(
          f.pad(
            v is TableInstance || _isCallable(v)
                ? '0x${v.hashCode.toRadixString(16).padLeft(8, '0')}'
                : '(null)',
          ),
        );
      case 'q':
        if (i > start) {
          throw LuaError("specifier '%q' cannot have modifiers");
        }
        out.write(_quoted(next(), arg));
      case 's':
        var s = _luaToString(next());
        if (precision != null && s.length > precision) {
          s = s.substring(0, precision);
        }
        out.write(f.pad(s));
      default:
        throw LuaError(
          "invalid conversion '%${format.substring(start, i + 1)}' to 'format'",
        );
    }
    env._checkLength(out.length);
  }
  return out.toString();
}

/// The flags, width and precision of one `%` conversion.
class _FormatSpec {
  final String flags;
  final int width;
  final int? precision;

  _FormatSpec(this.flags, this.width, this.precision);

  bool get _left => flags.contains('-');

  String pad(String s) => _left ? s.padRight(width) : s.padLeft(width);

  /// [sign], [prefix] and [body] padded to the width, with zeros between the
  /// prefix and the body under the `0` flag.
  String _number(String sign, String prefix, String body, {bool zeros = true}) {
    if (zeros && flags.contains('0') && !_left) {
      body = body.padLeft(width - sign.length - prefix.length, '0');
    }
    return pad('$sign$prefix$body');
  }

  String _sign(bool negative) => negative
      ? '-'
      : flags.contains('+')
      ? '+'
      : flags.contains(' ')
      ? ' '
      : '';

  String _digits(String digits) {
    final p = precision;
    if (p == null) return digits;
    if (p == 0 && digits == '0') return '';
    return digits.padLeft(p, '0');
  }

  String integer(int n) {
    final digits = n < 0 ? n.toString().substring(1) : n.toString();
    return _number(_sign(n < 0), '', _digits(digits), zeros: precision == null);
  }

  String unsigned(int n, String spec) {
    final radix = spec == 'o' ? 8 : 16;
    var digits = n >= 0
        ? n.toRadixString(radix)
        : BigInt.from(n).toUnsigned(64).toRadixString(radix);
    if (spec == 'X') digits = digits.toUpperCase();
    digits = _digits(digits);
    var prefix = '';
    if (flags.contains('#')) {
      if (spec == 'o' && !digits.startsWith('0')) digits = '0$digits';
      if (spec != 'o' && n != 0) prefix = spec == 'X' ? '0X' : '0x';
    }
    return _number('', prefix, digits, zeros: precision == null);
  }

  String float(double v, String spec) {
    final upper = spec == spec.toUpperCase();
    final sign = _sign(v.isNegative && !v.isNaN);
    if (!v.isFinite) {
      final s = v.isNaN ? 'nan' : 'inf';
      return _number(sign, '', upper ? s.toUpperCase() : s, zeros: false);
    }
    final a = v.abs();
    var body = switch (spec.toLowerCase()) {
      'a' => _hexFloat(a, precision),
      'e' => _exponential(a, precision ?? 6),
      'f' => _fixed(a, precision ?? 6),
      _ => _general(a, precision ?? 6, flags.contains('#')),
    };
    if (flags.contains('#') &&
        !body.contains('.') &&
        spec != 'g' &&
        spec != 'G') {
      // An exponent's letter; a hex body without '.' has no digit e in it.
      final e = body.indexOf(spec == 'a' || spec == 'A' ? 'p' : 'e');
      body = e < 0 ? '$body.' : '${body.substring(0, e)}.${body.substring(e)}';
    }
    if (upper) body = body.toUpperCase();
    if (spec.toLowerCase() == 'a') {
      return _number(sign, upper ? '0X' : '0x', body.substring(2));
    }
    return _number(sign, '', body);
  }
}

String _fixed(double a, int precision) {
  // Dart stops at 20 digits; past them a double's expansion is nearly all
  // zeros anyway.
  final extra = '0' * max(0, precision - 20);
  if (a < 1e21) return a.toStringAsFixed(min(precision, 20)) + extra;
  // Every double this large is an integer.
  final digits = BigInt.from(a).toString();
  return precision == 0 ? digits : '$digits.${'0' * precision}';
}

/// [a] as C's `%.<precision>e`: at least two exponent digits.
String _exponential(double a, int precision) {
  final s = a.toStringAsExponential(min(precision, 20));
  final e = s.indexOf('e');
  var mantissa = s.substring(0, e);
  if (precision > 20) mantissa += '0' * (precision - 20);
  final exp = int.parse(s.substring(e + 1));
  final expDigits = exp.abs().toString().padLeft(2, '0');
  return '${mantissa}e${exp < 0 ? '-' : '+'}$expDigits';
}

/// [a] as C's `%g`.
String _general(double a, int precision, bool keepZeros) {
  final p = precision == 0 ? 1 : precision;
  final exp = a == 0
      ? 0
      : int.parse(a.toStringAsExponential(min(p - 1, 20)).split('e').last);
  var s = p > exp && exp >= -4
      ? _fixed(a, p - 1 - exp)
      : _exponential(a, p - 1);
  if (!keepZeros && s.contains('.')) {
    final e = s.indexOf('e');
    var (m, tail) = e < 0 ? (s, '') : (s.substring(0, e), s.substring(e));
    m = m.replaceFirst(_trailingFraction, '');
    s = '$m$tail';
  }
  return s;
}

/// [a] as C's `%a` (glibc's form): `0x1.8p+1` for 3.0.
String _hexFloat(double a, [int? precision]) {
  final bits = (ByteData(8)..setFloat64(0, a)).getUint64(0);
  final exp = (bits >> 52) & 0x7ff;
  var mantissa = bits & 0xfffffffffffff;
  final lead = exp == 0 ? 0 : 1;
  final e = a == 0 ? 0 : (exp == 0 ? -1022 : exp - 1023);
  var hex = mantissa.toRadixString(16).padLeft(13, '0');
  if (precision == null) {
    hex = hex.replaceFirst(_trailingZeros, '');
  } else if (precision < 13) {
    // Round half to even at the cut, carrying into the leading digit.
    final drop = (13 - precision) * 4;
    final half = 1 << (drop - 1);
    final rest = mantissa & ((1 << drop) - 1);
    mantissa >>= drop;
    if (rest > half || (rest == half && mantissa.isOdd)) mantissa++;
    final carry = mantissa >> (precision * 4);
    hex = precision == 0
        ? ''
        : (mantissa & ((1 << (precision * 4)) - 1))
              .toRadixString(16)
              .padLeft(precision, '0');
    return '0x${lead + carry}${hex.isEmpty ? '' : '.$hex'}p${e < 0 ? '' : '+'}$e';
  } else {
    hex = hex.padRight(precision, '0');
  }
  return '0x$lead${hex.isEmpty ? '' : '.$hex'}p${e < 0 ? '' : '+'}$e';
}

/// [v] as `%q` writes it: a literal that reads back as the same value.
String _quoted(Object? v, int arg) {
  switch (v) {
    case String():
      final out = StringBuffer('"');
      for (var i = 0; i < v.length; i++) {
        final c = v.codeUnitAt(i);
        if (c == 0x22 || c == 0x5c || c == 0x0a) {
          out
            ..write(r'\')
            ..writeCharCode(c);
        } else if (_isCntrl(c)) {
          final nextIsDigit = i + 1 < v.length && _isDigit(v.codeUnitAt(i + 1));
          out.write(nextIsDigit ? '\\${c.toString().padLeft(3, '0')}' : '\\$c');
        } else {
          out.writeCharCode(c);
        }
      }
      return (out..write('"')).toString();
    case int():
      // The smallest integer has no positive twin to negate.
      return v == minInteger ? '0x8000000000000000' : '$v';
    case double():
      if (v == double.infinity) return '1e9999';
      if (v == double.negativeInfinity) return '-1e9999';
      if (v.isNaN) return '(0/0)';
      return '${v < 0 ? '-' : ''}${_hexFloat(v.abs())}';
    case null || bool():
      return _luaToString(v);
    default:
      _badArgument(arg, 'format', 'value has no literal form');
  }
}
