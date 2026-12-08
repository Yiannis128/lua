import 'package:lua/src/evaluator.dart';
import 'package:lua/src/grammar.dart';
import 'package:test/test.dart';

Object? run(String luaCode) =>
    parse(luaCode).evaluate(env: LuaEnv.withStdlib());

void main() {
  group('__newindex', () {
    test('function is called for a new key', () {
      final result = run('''
local log = {}
local t = setmetatable({}, {__newindex = function(t, k, v) log[#log + 1] = k .. "=" .. v end})
t.x = 1
return rawget(t, "x"), log[1]
''');

      expect(result, [null, 'x=1']);
    });

    test('existing key is assigned directly', () {
      final result = run('''
local called = false
local t = setmetatable({x = 1}, {__newindex = function() called = true end})
t.x = 2
return t.x, called
''');

      expect(result, [2, false]);
    });

    test('table receives the assignment', () {
      final result = run('''
local store = {}
local t = setmetatable({}, {__newindex = store})
t[1] = "a"
function t.f() return "f" end
return rawget(t, 1), store[1], store.f()
''');

      expect(result, [null, 'a', 'f']);
    });

    test('rawset bypasses it', () {
      final result = run('''
local t = setmetatable({}, {__newindex = function() error("no") end})
rawset(t, "x", 1)
return t.x
''');

      expect(result, 1);
    });

    test('a loop of tables is an error', () {
      expect(
        () => run('''
local a, b = {}, {}
setmetatable(a, {__newindex = b})
setmetatable(b, {__newindex = a})
a.x = 1
'''),
        throwsA(isA<EvaluationException>()),
      );
    });
  });

  group('__lt and __le', () {
    const version = '''
local mt = {}
mt.__lt = function(a, b) return a.n < b.n end
mt.__le = function(a, b) return a.n <= b.n end
local function v(n) return setmetatable({n = n}, mt) end
''';

    test('relational operators use them', () {
      final result = run(
        '$version return v(1) < v(2), v(2) < v(1), v(2) <= v(2), v(3) > v(2), v(1) >= v(2)',
      );

      expect(result, [true, false, true, true, false]);
    });

    test('second operand metatable is used', () {
      final result = run('''
local t = setmetatable({}, {__lt = function(a, b) return a == 1 end})
return 1 < t, 2 < t
''');

      expect(result, [true, false]);
    });

    test('result is converted to a boolean', () {
      final result = run('''
local t = setmetatable({}, {__lt = function() return "yes" end})
return t < t
''');

      expect(result, true);
    });

    test('table.sort uses __lt', () {
      final result = run('''
$version
local list = {v(3), v(1), v(2)}
table.sort(list)
return list[1].n, list[2].n, list[3].n
''');

      expect(result, [1, 2, 3]);
    });

    test('__le does not fall back to __lt', () {
      expect(
        () => run('''
local t = setmetatable({}, {__lt = function() return true end})
return t <= t
'''),
        throwsA(isA<EvaluationException>()),
      );
    });
  });
}
