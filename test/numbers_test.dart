import 'package:lua/lua.dart';
import 'package:test/test.dart';

Object? run(String src, {LuaEnv? env}) =>
    parse(src).evaluate(env: env ?? LuaEnv.withStdlib());

const maxInt = 0x7fffffffffffffff;
const minInt = -0x8000000000000000;

// Cases from Lua 5.4's test suite (math.lua, bitwise.lua) where it applies.
void main() {
  group('literals', () {
    test('integers, floats, hex and exponents', () {
      expect(run('return 10'), isA<int>());
      expect(run('return 10.0'), isA<double>());
      expect(run('return 0x10, 0XfF, 0xA.8p1'), [16, 255, 21.0]);
      expect(run('return 1e2, 1E-2, .5, 5., 3.25e+1'), [
        100.0,
        0.01,
        0.5,
        5.0,
        32.5,
      ]);
      expect(run('return 0xffffffffffffffff'), -1);
      expect(run('return 9223372036854775807'), maxInt);
      expect(run('return 9223372036854775808'), isA<double>());
      expect(run('return -9223372036854775808'), isA<double>());
      expect(run('return math.mininteger'), minInt);
    });
  });

  group('arithmetic', () {
    test('+ - * keep integers, / and ^ give floats', () {
      expect(run('return 2 + 3'), isA<int>());
      expect(run('return 2 + 3.0'), isA<double>());
      expect(run('return 7 * 6, 7 - 10'), [42, -3]);
      expect(run('return 4 / 2'), isA<double>());
      expect(run('return 2 ^ 3'), 8.0);
      expect(run('return 10 ^ 300 > 1e299'), true);
      expect(run('return math.maxinteger + 1 == math.mininteger'), true);
      expect(run('return -math.mininteger == math.mininteger'), true);
    });

    test('strings that read as numbers take part', () {
      expect(run('return "10" + 1, "0x10" * 1, "1e1" + 0'), [11, 16, 10.0]);
      expect(
        () => run('return "abc" + 1'),
        throwsA(isA<EvaluationException>()),
      );
      expect(() => run('return {} + 1'), throwsA(isA<EvaluationException>()));
    });

    test('// floors', () {
      expect(run('return 7 // 2, -7 // 2, 7 // -2, -7 // -2'), [3, -4, -4, 3]);
      expect(run('return 7.0 // 2, -7 // 2.0'), [3.0, -4.0]);
      expect(run('return math.mininteger // -1'), minInt);
      expect(run('return 1 // 0.0, -1 // 0.0'), [
        double.infinity,
        double.negativeInfinity,
      ]);
      expect(
        () => run('return 1 // 0'),
        throwsA(
          isA<EvaluationException>().having(
            (e) => e.message,
            'message',
            contains("'n//0'"),
          ),
        ),
      );
    });

    test('% takes the sign of the divisor', () {
      expect(run('return 5 % 3, -5 % 3, 5 % -3, -5 % -3'), [2, 1, -1, -2]);
      expect(run('return 5.5 % 2, -5.5 % 2'), [1.5, 0.5]);
      expect(run('return math.mininteger % -1'), 0);
      expect(run('return 5 % math.huge, -5 % math.huge'), [
        5.0,
        double.infinity,
      ]);
      expect(() => run('return 1 % 0'), throwsA(isA<EvaluationException>()));
      expect((run('return 1 % 0.0') as double).isNaN, true);
    });

    test('unary minus and exponent precedence', () {
      expect(run('return -2 ^ 2'), -4.0);
      expect(run('return 2 ^ -1'), 0.5);
      expect(run('return 2 ^ 3 ^ 2'), 512.0);
      expect(run('return - -3'), 3);
      expect(run('return not not nil'), false);
      expect(run('local nothing = 5 return nothing'), 5);
    });
  });

  group('bitwise', () {
    test('operators', () {
      expect(run('return 0xF0 & 0x3C, 0xF0 | 0x0F, 0xFF ~ 0x0F'), [
        0x30,
        0xFF,
        0xF0,
      ]);
      expect(run('return ~0, ~5'), [-1, -6]);
      expect(run('return 1 << 4, 256 >> 4, -1 >> 60'), [16, 16, 15]);
      expect(run('return 1 << 64, 1 << 63, 1 >> -2'), [0, minInt, 4]);
      expect(run('return 3.0 & 1, "3" | 4'), [1, 7]);
    });

    test('precedence: shifts below concatenation, & above ~ above |', () {
      expect(run('return 1 | 2 ~ 3 & 4'), 3);
      expect(run('return 1 << 2 + 1'), 8);
      expect(run('return 2 == 1 | 2'), false);
      expect(run('return 1 < 2 == true'), true);
      expect(run('return 5 ~= 4'), true);
    });

    test('operands must be integers', () {
      expect(
        () => run('return 1.5 & 1'),
        throwsA(
          isA<EvaluationException>().having(
            (e) => e.message,
            'message',
            contains('no integer representation'),
          ),
        ),
      );
      expect(() => run('return {} | 1'), throwsA(isA<EvaluationException>()));
    });
  });

  group('tostring', () {
    test('floats keep their kind', () {
      expect(run('return tostring(1.0), tostring(-0.0), tostring(10 / 2)'), [
        '1.0',
        '-0.0',
        '5.0',
      ]);
      expect(run('return tostring(0.1), tostring(1/3)'), [
        '0.1',
        '0.33333333333333',
      ]);
      expect(run('return tostring(1e15), tostring(1e100), tostring(2^63)'), [
        '1e+15',
        '1e+100',
        '9.2233720368548e+18',
      ]);
      expect(run('return tostring(1/0), tostring(-1/0)'), ['inf', '-inf']);
      expect(run('return 1 .. "", 1.5 .. "|" .. 2.0'), ['1', '1.5|2.0']);
    });

    test('concatenating nil is an error', () {
      expect(
        () => run('return "a" .. nil'),
        throwsA(isA<EvaluationException>()),
      );
    });
  });

  group('tonumber', () {
    test('reads Lua numerals', () {
      expect(run('return tonumber("10"), tonumber("  0x1F  ")'), [10, 31]);
      expect(run('return tonumber("1e1"), tonumber(".5")'), [10.0, 0.5]);
      expect(run('return tonumber("inf"), tonumber("1e"), tonumber("")'), [
        null,
        null,
        null,
      ]);
      expect(run('return tonumber({})'), isNull);
    });

    test('with a base', () {
      expect(run('return tonumber("ff", 16), tonumber("777", 8)'), [255, 511]);
      expect(run('return tonumber("zz", 36), tonumber("-101", 2)'), [1295, -5]);
      expect(run('return tonumber("8", 8)'), isNull);
      expect(
        () => run('return tonumber("1", 99)'),
        throwsA(isA<EvaluationException>()),
      );
    });
  });

  group('math', () {
    test('type and tointeger', () {
      expect(run('return math.type(1), math.type(1.0), math.type("1")'), [
        'integer',
        'float',
        null,
      ]);
      expect(run('return math.tointeger(3.0), math.tointeger(3.5)'), [3, null]);
      expect(run('return math.tointeger("8"), math.tointeger(2^63)'), [
        8,
        null,
      ]);
    });

    test('floor and ceil give integers when they fit', () {
      expect(run('return math.floor(3.7), math.ceil(3.2)'), [3, 4]);
      expect(run('return math.type(math.floor(3.7))'), 'integer');
      expect(run('return math.floor(-3.5), math.ceil(-3.5)'), [-4, -3]);
      expect(run('return math.floor(1e100)'), 1e100);
      expect(run('return math.floor(5)'), 5);
    });

    test('abs, max, min keep the kind', () {
      expect(run('return math.abs(-3), math.abs(-3.5)'), [3, 3.5]);
      expect(run('return math.max(1, 3.5, 2), math.min(4, 2, 3)'), [3.5, 2]);
      expect(run('return math.type(math.max(1, 2))'), 'integer');
      expect(
        () => run('return math.max()'),
        throwsA(isA<EvaluationException>()),
      );
    });

    test('fmod, modf, ult', () {
      expect(run('return math.fmod(7, 3), math.fmod(-7, 3)'), [1, -1]);
      expect(run('return math.fmod(-7.5, 2)'), -1.5);
      expect(
        () => run('return math.fmod(1, 0)'),
        throwsA(isA<EvaluationException>()),
      );
      expect(run('return math.modf(3.7)'), [3.0, closeTo(0.7, 1e-12)]);
      expect(run('return math.modf(-3.7)'), [-3.0, closeTo(-0.7, 1e-12)]);
      expect(run('return math.modf(5)'), [5, 0.0]);
      expect(run('return math.type(math.modf(5))'), 'integer');
      expect(run('return math.ult(1, -1), math.ult(-1, 1)'), [true, false]);
    });

    test('log bases, atan with two arguments', () {
      expect(run('return math.log(8, 2), math.log(100, 10)'), [3.0, 2.0]);
      expect(run('return math.atan(1, 1) * 4 == math.pi'), true);
    });

    test('random stays in range and repeats under a seed', () {
      expect(
        run('''
          local r, f = 0, 0
          for _ = 1, 100 do
            r = math.random(3, 5)
            if r < 3 or r > 5 or math.type(r) ~= "integer" then return false end
            f = math.random()
            if f < 0 or f >= 1 then return false end
          end
          return true
        '''),
        true,
      );
      expect(
        run(
          'math.randomseed(42) local a = math.random(1, 1000000) '
          'math.randomseed(42) return a == math.random(1, 1000000)',
        ),
        true,
      );
      expect(
        run('return math.random(math.mininteger, math.maxinteger) ~= nil'),
        true,
      );
      expect(
        () => run('return math.random(5, 1)'),
        throwsA(isA<EvaluationException>()),
      );
    });
  });

  group('numeric for', () {
    test('integer and float loops', () {
      expect(run('local s = 0 for i = 1, 10 do s = s + i end return s'), 55);
      expect(
        run('local t = {} for i = 1, 2, 0.5 do t[#t + 1] = i end return #t'),
        3,
      );
      expect(
        run('local k = nil for i = 1, 3 do k = math.type(i) end return k'),
        'integer',
      );
      expect(
        run('local k = nil for i = 1.0, 3 do k = math.type(i) end return k'),
        'float',
      );
      expect(run('local n = 0 for i = 1, 3.9 do n = n + 1 end return n'), 3);
    });

    test('does not overflow at the integer limits', () {
      expect(
        run('''
          local n = 0
          for i = math.maxinteger - 2, math.maxinteger do n = n + 1 end
          for i = math.mininteger + 2, math.mininteger, -1 do n = n + 1 end
          return n
        '''),
        6,
      );
      expect(
        run(
          'local n = 0 for i = 1, math.huge do n = n + 1 if n == 5 then break end end return n',
        ),
        5,
      );
    });

    test('a float limit past every integer', () {
      expect(
        run(
          'local n = 0 for i = math.mininteger, -1/0 do n = n + 1 end return n',
        ),
        0,
      );
      expect(
        run(
          'local n = 0 for i = math.maxinteger, 1/0, -1 do n = n + 1 end return n',
        ),
        0,
      );
    });

    test('zero step is an error', () {
      expect(
        () => run('for i = 1, 2, 0 do end'),
        throwsA(isA<EvaluationException>()),
      );
    });
  });

  group('formatting', () {
    test('double minus keeps a space', () {
      expect(format(parse('return - -3')), contains('- -3'));
      expect(run(format(parse('return - -3'))), 3);
    });
  });

  test('string.format reads numbers as Lua does', () {
    expect(run('return string.format("%.1f", "0x10")'), '16.0');
    expect(
      () => run('return string.format("%f", "Infinity")'),
      throwsA(isA<EvaluationException>()),
    );
  });

  group('table keys', () {
    test('rawset normalises keys and removes on nil', () {
      expect(
        run(
          'local t = {} rawset(t, 1.0, "a") rawset(t, 2, "b") rawset(t, 2, nil) '
          'return math.type(next(t)), #t',
        ),
        ['integer', 1],
      );
    });

    test('an integral float key is the integer', () {
      expect(run('local t = {} t[1.0] = "a" return t[1], math.type(next(t))'), [
        'a',
        'integer',
      ]);
      expect(run('local t = {10, 20} return t[2.0]'), 20);
    });
  });
}
