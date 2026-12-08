import 'package:lua/lua.dart';
import 'package:test/test.dart';

Object? run(String src, {LuaEnv? env}) =>
    parse(src).evaluate(env: env ?? LuaEnv.withStdlib());

void main() {
  group('method calls', () {
    test('pass the object as self', () {
      expect(
        run('''
          local counter = {n = 0}
          function counter.add(self, k) self.n = self.n + k end
          counter:add(2)
          counter:add(3)
          return counter.n
        '''),
        5,
      );
    });

    test('work on strings through the string library', () {
      expect(run('local s = "abc" return s:upper()'), 'ABC');
      expect(run('return ("a,b"):gsub(",", ";")'), ['a;b', 1]);
      expect(run('local s = "hello" return s:sub(2, 3):upper()'), 'EL');
    });

    test('work as expressions', () {
      expect(
        run('''
          local t = {v = 4}
          function t:get() return self.v end
          return t:get() * 2
        '''),
        8,
      );
    });

    test('chain and give all results in last place', () {
      expect(
        run('''
          local b = {}
          function b:add(x) self[#self + 1] = x return self end
          function b:all() return table.unpack(self) end
          return b:add(1):add(2):all()
        '''),
        [1, 2],
      );
    });

    test('evaluate the object once', () {
      expect(
        run('''
          local calls = 0
          local o = {m = function(self) return self end}
          local function get() calls = calls + 1 return o end
          get():m()
          return calls
        '''),
        1,
      );
    });

    test('a missing method is an error naming it', () {
      expect(
        () => run('local t = {} t:nope()'),
        throwsA(
          isA<EvaluationException>().having(
            (e) => e.message,
            'message',
            contains("method 'nope'"),
          ),
        ),
      );
    });
  });

  group('function names with fields', () {
    test('function a.b.c stores into nested tables', () {
      expect(
        run('''
          local a = {b = {}}
          function a.b.c(x) return x + 1 end
          return a.b.c(1)
        '''),
        2,
      );
    });

    test('function t:m adds self', () {
      expect(
        run('''
          local Account = {balance = 10}
          function Account:deposit(v, ...)
            self.balance = self.balance + v + select("#", ...)
          end
          Account:deposit(5, "x", "y")
          return Account.balance
        '''),
        17,
      );
    });

    test('a field access may end the chunk before whitespace', () {
      expect(run('local c = {n = 1} return c.n\n  '), 1);
    });

    test('format round-trips', () {
      const src = 'function a.b:m(x)\n  return self\nend';
      expect(format(parse(src)), src);
      expect(format(parse('a.b:m(1, 2)')), 'a.b:m(1, 2)');
      expect(format(parse('a:m(); -- note')), 'a:m(); --note');
    });
  });

  group('__index', () {
    test('a table to look in', () {
      expect(
        run('''
          local base = {x = 1, y = 2}
          local t = setmetatable({y = 3}, {__index = base})
          return t.x, t.y, t.z
        '''),
        [1, 3, null],
      );
    });

    test('a function to call', () {
      expect(
        run('''
          local t = setmetatable({}, {__index = function(t, k) return k .. "!" end})
          return t.hi, t[1]
        '''),
        ['hi!', '1!'],
      );
    });

    test('gives classes their methods', () {
      expect(
        run('''
          local Point = {}
          Point.__index = Point
          function Point.new(x) return setmetatable({x = x}, Point) end
          function Point:double() return self.x * 2 end
          return Point.new(21):double()
        '''),
        42,
      );
    });

    test('a loop of tables is an error', () {
      expect(
        () => run('''
          local a = {}
          setmetatable(a, {__index = a})
          return a.x
        '''),
        throwsA(
          isA<EvaluationException>().having(
            (e) => e.message,
            'message',
            contains("'__index' chain too long"),
          ),
        ),
      );
    });
  });
}
