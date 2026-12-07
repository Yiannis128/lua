import 'package:lua/lua.dart';
import 'package:test/test.dart';

Object? run(String src, {LuaEnv? env}) =>
    parse(src).evaluate(env: env ?? LuaEnv.withStdlib());

void main() {
  group('error and pcall', () {
    test('pcall returns true and the results', () {
      expect(
        run(
          'local ok, v = pcall(function(a, b) return a + b end, 2, 3) '
          'return tostring(ok) .. v',
        ),
        'true5',
      );
    });

    test('pcall catches error with its value', () {
      expect(
        run(
          'local ok, e = pcall(function() error("boom") end) '
          'return tostring(ok) .. e',
        ),
        'falseboom',
      );
      expect(
        run(
          'local ok, e = pcall(function() error({code = 7}) end) '
          'return e.code',
        ),
        7,
      );
    });

    test('pcall catches runtime errors as messages', () {
      expect(
        run(
          'local ok, e = pcall(function() local t = nil return t.x end) '
          'return type(e)',
        ),
        'string',
      );
      expect(
        run('local ok, e = pcall(function() undefined() end) return e'),
        contains("global 'undefined'"),
      );
    });

    test('error escapes to the host as LuaError', () {
      expect(
        () => run('error({1})'),
        throwsA(
          isA<LuaError>().having((e) => e.value, 'value', isA<TableInstance>()),
        ),
      );
    });

    test('pcall does not catch the step limit', () {
      final env = LuaEnv.withStdlib(maxSteps: 200);
      expect(
        () => run(
          'while true do pcall(function() while true do end end) end',
          env: env,
        ),
        throwsA(isA<StepLimitException>()),
      );
    });

    test('pcall catches runaway recursion', () {
      expect(
        run(
          'local function f() return f() end '
          'local ok = pcall(f) return ok',
        ),
        false,
      );
    });

    test('xpcall passes the error through the handler', () {
      final env = LuaEnv.withStdlib();
      run('''
        function g()
          return xpcall(function() error("x") end,
                        function(m) return "handled " .. m end)
        end
      ''', env: env);
      expect(env.call(env.global('g'), []), [false, 'handled x']);
    });

    test('an error in the xpcall handler is returned, not raised', () {
      expect(
        run(
          'local ok, e = xpcall(function() error("a") end, '
          'function() error("b") end) return tostring(ok) .. e',
        ),
        'falseb',
      );
    });

    test('calling a non-function names its Lua type', () {
      expect(run('local ok, e = pcall(42) return e'), contains('number'));
    });
  });

  group('assert', () {
    test('returns its arguments when true', () {
      final env = LuaEnv.withStdlib();
      run('function f() return assert(1, "m") end', env: env);
      expect(env.call(env.global('f'), []), [1, 'm']);
    });

    test('raises the message or a default', () {
      expect(
        () => run('assert(false, "nope")'),
        throwsA(isA<LuaError>().having((e) => e.value, 'value', 'nope')),
      );
      expect(
        () => run('assert(nil)'),
        throwsA(
          isA<LuaError>().having((e) => e.value, 'value', 'assertion failed!'),
        ),
      );
    });
  });

  group('select', () {
    test('counts with #', () {
      expect(run('return select("#", 1, nil, 3)'), 3);
      expect(
        run('local function f(...) return select("#", ...) end return f()'),
        0,
      );
    });

    test('returns from the nth argument', () {
      expect(run('return select(2, "a", "b") .. "x"'), 'bx');
      expect(run('local a, b = select(2, 1, 2, 3) return a + b'), 5);
    });

    test('counts from the end with a negative index', () {
      expect(run('return select(-1, "a", "b")'), 'b');
    });

    test('refuses index 0', () {
      expect(
        () => run('return select(0, 1)'),
        throwsA(isA<EvaluationException>()),
      );
    });
  });

  group('multiple values', () {
    test('a call as the last argument passes all its values', () {
      expect(run('return select("#", table.unpack({1, 2, 3}))'), 3);
    });

    test('a call as the last constructor field gives all its values', () {
      expect(run('return #{table.unpack({1, 2, 3})}'), 3);
      expect(run('return #{table.unpack({1, 2, 3}), 9}'), 2);
    });

    test('return passes a call through', () {
      final env = LuaEnv.withStdlib();
      run(
        'function two() return 1, 2 end function f() return 0, two() end',
        env: env,
      );
      expect(env.call(env.global('f'), []), [0, 1, 2]);
    });
  });

  test('an unknown global is nil', () {
    expect(run('return undefined_name == nil'), true);
  });
}
