import 'dart:math';

/// [text] read as a Lua numeral, or null when it is not one: decimal or hex,
/// with an optional sign, fraction and exponent (`p` for hex), surrounding
/// whitespace allowed. Integers stay `int`: a decimal one too large becomes a
/// float, a hex one wraps around, as in Lua 5.4's l_str2int and l_str2d.
num? luaParseNumber(String text) {
  final s = text.trim();
  final m = _numeral.firstMatch(s);
  if (m == null) return null;
  final negative = m[1] == '-';
  if (m[2] != null) return _hex(m[2]!, m[3], m[4], negative);
  final body = m[5]!;
  if (body == '.' || body.isEmpty) return null;
  final isFloat = body.contains('.') || m[6] != null;
  if (!isFloat) {
    final i = int.tryParse(body);
    if (i != null) return negative ? -i : i;
    // The one integer whose digits do not fit until negated.
    if (negative && body == '9223372036854775808') return minInteger;
  }
  final d = double.parse(
    '${body.startsWith('.') ? '0' : ''}$body${m[6] ?? ''}',
  );
  return negative ? -d : d;
}

/// Whether ints are JavaScript numbers, as on the web, where the largest
/// exact one is 2^53 - 1 rather than Lua's 2^63 - 1.
const _webInts = identical(1, 1.0);

// Shifted rather than written out: dart2js refuses a literal it cannot
// represent, even in a branch the web never takes.
const maxInteger = _webInts ? 0x1fffffffffffff : -1 >>> 1;
const minInteger = -maxInteger - 1;

final _numeral = RegExp(
  r'^([+-]?)(?:0[xX]([0-9a-fA-F]*)(?:\.([0-9a-fA-F]*))?(?:[pP]([+-]?\d+))?'
  r'|(\d*\.?\d*)([eE][+-]?\d+)?)$',
);

num? _hex(String whole, String? fraction, String? exponent, bool negative) {
  if (whole.isEmpty && (fraction == null || fraction.isEmpty)) return null;
  if (fraction == null && exponent == null) {
    var n = 0;
    for (final c in whole.codeUnits) {
      n = (n << 4) | digitValue(c)!; // wraps around, as in Lua
    }
    return negative ? -n : n;
  }
  var mantissa = 0.0;
  for (final c in '$whole${fraction ?? ''}'.codeUnits) {
    mantissa = mantissa * 16 + digitValue(c)!;
  }
  final e = int.parse(exponent ?? '0') - 4 * (fraction?.length ?? 0);
  final v = mantissa * pow(2.0, e);
  return negative ? -v : v;
}

/// The value of [c] as a digit in bases up to 36, or null.
int? digitValue(int c) {
  if (c >= 0x30 && c <= 0x39) return c - 0x30;
  final lower = c | 0x20;
  return lower >= 0x61 && lower <= 0x7a ? lower - 0x61 + 10 : null;
}

/// [text] as an integer written in [base], or null; it wraps around on
/// overflow, as luaB_tonumber does.
int? luaParseInteger(String text, int base) {
  var s = text.trim();
  final negative = s.startsWith('-');
  if (negative) s = s.substring(1);
  if (s.isEmpty) return null;
  var n = 0;
  for (final c in s.codeUnits) {
    final d = digitValue(c);
    if (d == null || d >= base) return null;
    n = n * base + d;
  }
  return negative ? -n : n;
}
