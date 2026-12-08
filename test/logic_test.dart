import 'package:lua/lua.dart';
import 'package:test/test.dart';

Object? run(String src) => parse(src).evaluate(env: LuaEnv.withStdlib());

void main() {
  group('and/or', () {
    test('give the operand that decides', () {
      expect(run('return 1 and 2'), 2);
      expect(run('return nil and 2'), null);
      expect(run('return false and nil'), false);
      expect(run('return 1 or 2'), 1);
      expect(run('return nil or "x"'), 'x');
      expect(run('return false or nil'), null);
    });

    test('give the default idiom', () {
      expect(run('local t = {} return t.n or 0'), 0);
      expect(run('local x = 5 return x > 3 and "big" or "small"'), 'big');
      expect(run('local x = 1 return x > 3 and "big" or "small"'), 'small');
    });

    test('evaluate no further than needed', () {
      expect(
        run(
          'local n = 0 local function f() n = n + 1 return true end '
          'local _ = f() or f() return n',
        ),
        1,
      );
    });

    test('take only the first value of a call', () {
      expect(
        run('local function f() return nil, 2 end return f() or f()'),
        null,
      );
      expect(run('local function f() return 1, 2 end return 0 and f()'), 1);
    });
  });

  test('conditions take only the first value of a call', () {
    const f = 'local function f() return nil, 2 end ';
    expect(run('${f}return not f()'), true);
    expect(run('${f}if f() then return 1 else return 2 end'), 2);
    expect(run('${f}if false then elseif f() then return 1 end return 2'), 2);
    expect(run('${f}while f() do return 1 end return 2'), 2);
    expect(run('${f}local n = 0 repeat n = n + 1 until not f() return n'), 1);
  });
}
