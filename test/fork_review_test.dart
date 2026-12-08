import 'package:lua/lua.dart';
import 'package:test/test.dart';

Object? run(String src) => parse(src).evaluate(env: LuaEnv.withStdlib());

Matcher throwsLua(String message) => throwsA(
  isA<EvaluationException>().having(
    (e) => e.message,
    'message',
    contains(message),
  ),
);

void main() {
  const f = 'local function f() return 1, 2 end ';

  test('a call gives one value where one is expected', () {
    expect(run('${f}return f() + 1, f() .. "x", -f(), f() < 2'), [
      2,
      '1x',
      -1,
      true,
    ]);
    expect(run('${f}local t = {x = f(), [f()] = 5} return t.x, t[1]'), [1, 5]);
    expect(run('${f}local t = {10, 20} return t[f()]'), 10);
    expect(
      run(
        'local function g() return {m = function() return 3 end}, 2 end '
        'return g():m()',
      ),
      3,
    );
    expect(run('local function h(...) return ... + 1 end return h(4, 5)'), 5);
  });

  test('a call still gives all its values in last place', () {
    expect(run('${f}return f()'), [1, 2]);
    expect(run('${f}return #{f()}, select("#", f())'), [2, 2]);
  });

  test('next survives a nested traversal of the same table', () {
    expect(
      run('''
        local t = {a = 1, b = 2, c = 3}
        local n = 0
        for k in pairs(t) do
          t[k] = nil
          for _ in pairs(t) do end
          n = n + 1
        end
        return n, next(t)
      '''),
      [3, null],
    );
  });

  test('until sees the body locals', () {
    expect(
      run(
        'local n = 0 repeat local done = n > 0 n = n + 1 until done return n',
      ),
      2,
    );
  });

  test('comparing other types is a Lua error', () {
    expect(
      () => run('return 1 < "x"'),
      throwsLua('compare number with string'),
    );
    expect(() => run('return {} <= {}'), throwsLua('compare two table values'));
    expect(run('return "a" < "b", 2 >= 2.0, 3 > 4'), [true, true, false]);
  });

  test('length of other types names the Lua type', () {
    expect(() => run('return #nil'), throwsLua('length of a nil value'));
  });

  test('string.sub, byte, rep and char follow Lua', () {
    expect(run('return string.sub("abc", 2.0), string.sub("abc", 0)'), [
      'bc',
      'abc',
    ]);
    expect(run('return ("hello"):sub(-3, -2), ("abc"):sub(3, 2)'), ['ll', '']);
    expect(run('return string.byte("abc", -1)'), 99);
    expect(run('return string.byte("abc", 1, -1)'), [97, 98, 99]);
    expect(run('return string.rep("ab", 3, ","), string.rep("x", 0)'), [
      'ab,ab,ab',
      '',
    ]);
    expect(run('return string.char(72, 105.0)'), 'Hi');
    expect(
      () => run('return string.char(256)'),
      throwsLua('value out of range'),
    );
  });
}
