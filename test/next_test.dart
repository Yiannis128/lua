import 'package:lua/lua.dart';
import 'package:test/test.dart';

Object? run(String src) => parse(src).evaluate(env: LuaEnv.withStdlib());

void main() {
  group('next', () {
    test('walks every entry once, then gives nil', () {
      expect(
        run('''
          local t = {10, 20, x = 1, y = 2}
          local n, sum, k, v = 0, 0, next(t)
          while k ~= nil do
            n, sum = n + 1, sum + v
            k, v = next(t, k)
          end
          return n, sum
        '''),
        [4, 33],
      );
      expect(run('return next({})'), null);
    });

    test('skips entries cleared during a traversal', () {
      expect(
        run('''
          local t = {a = 1, b = 2, c = 3, d = 4}
          local n = 0
          for k in pairs(t) do
            n = n + 1
            for other in pairs({a = 1, b = 1, c = 1, d = 1}) do
              if other ~= k then t[other] = nil end
            end
          end
          return n
        '''),
        1,
      );
    });

    test('refuses a key the table does not have', () {
      expect(
        () => run('return next({a = 1}, "b")'),
        throwsA(
          isA<EvaluationException>().having(
            (e) => e.message,
            'message',
            contains("invalid key to 'next'"),
          ),
        ),
      );
    });

    test('takes an integral float key as the integer', () {
      expect(run('return next({5, 6}, 1.0)'), [2, 6]);
    });

    test('is linear over a whole traversal', () {
      // Quadratic stepping would take minutes here.
      expect(
        run('''
          local t = {}
          for i = 1, 200000 do t["k" .. i] = i end
          local n = 0
          for _ in pairs(t) do n = n + 1 end
          return n
        '''),
        200000,
      );
    });
  });

  group('pairs and ipairs', () {
    test('return the Lua protocol', () {
      expect(
        run(
          'local t = {} local f, s, c = pairs(t) return f == next, s == t, c',
        ),
        [true, true, null],
      );
      expect(run('local f, s, c = ipairs({}) return type(f), c'), [
        'function',
        0,
      ]);
    });

    test('ipairs stops at the first nil', () {
      expect(
        run(
          'local s = 0 for i, v in ipairs({1, 2, nil, 4}) do s = s + v end return s',
        ),
        3,
      );
    });
  });
}
