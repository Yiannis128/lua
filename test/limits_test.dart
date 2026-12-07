import 'package:lua/lua.dart';
import 'package:test/test.dart';

Object? run(String src, LuaEnv env) => parse(src).evaluate(env: env);

void main() {
  group('step limit', () {
    test('stops an endless while loop', () {
      final env = LuaEnv.withStdlib(maxSteps: 1000);
      expect(
        () => run('while true do end', env),
        throwsA(isA<StepLimitException>()),
      );
    });

    test('stops repeat, numeric for and for-in loops', () {
      for (final src in [
        'repeat local x = 1 until false',
        'for i = 1, 1000000000 do end',
        'for k, v in pairs({1, 2, 3}) do while true do end end',
      ]) {
        final env = LuaEnv.withStdlib(maxSteps: 50);
        expect(
          () => run(src, env),
          throwsA(isA<StepLimitException>()),
          reason: src,
        );
      }
    });

    test('stops recursion that stays shallow', () {
      final env = LuaEnv.withStdlib(maxSteps: 500, maxCallDepth: 1000000);
      expect(
        () => run('''
          function f(n) if n > 0 then return f(n - 1) end return 0 end
          function g() for i = 1, 10 do f(5) end g() end
          g()
        ''', env),
        throwsA(isA<StepLimitException>()),
      );
    });

    test('is an EvaluationException', () {
      final env = LuaEnv(maxSteps: 1);
      expect(
        () => run('for i = 1, 2 do end', env),
        throwsA(isA<EvaluationException>()),
      );
    });

    test('lets a script within the budget finish and counts steps', () {
      final env = LuaEnv.withStdlib(maxSteps: 1000);
      expect(
        run('local s = 0 for i = 1, 10 do s = s + i end return s', env),
        55,
      );
      expect(env.steps, greaterThan(10));
      expect(env.steps, lessThan(1000));
    });

    test('restarts with each evaluation', () {
      final env = LuaEnv.withStdlib(maxSteps: 100);
      for (var i = 0; i < 5; i++) {
        expect(run('for i = 1, 50 do end return 1', env), 1);
      }
    });
  });

  test('a host function re-entering evaluate keeps the outer budget', () {
    late LuaEnv env;
    env = LuaEnv(
      maxSteps: 30,
      builtins: {'inner': (args) => parse('x = 1').evaluate(env: env)},
    );
    expect(
      () => run('while true do inner() end', env),
      throwsA(isA<StepLimitException>()),
    );
  });

  group('call depth', () {
    test('turns runaway recursion into CallDepthException', () {
      final env = LuaEnv.withStdlib();
      expect(
        () => run('function f() return f() end return f()', env),
        throwsA(isA<CallDepthException>()),
      );
    });

    test('allows recursion within the limit', () {
      final env = LuaEnv.withStdlib(maxCallDepth: 100);
      expect(
        run(
          'function f(n) if n == 0 then return 0 end return 1 + f(n - 1) end '
          'return f(90)',
          env,
        ),
        90,
      );
    });
  });

  group('size limit', () {
    test('string.rep refuses results over the limit', () {
      final env = LuaEnv.withStdlib(maxStringLength: 100);
      expect(run('return string.rep("ab", 50)', env), hasLength(100));
      expect(
        () => run('return string.rep("ab", 51)', env),
        throwsA(isA<SizeLimitException>()),
      );
      expect(
        () => run('return string.rep("x", 1000000000000)', env),
        throwsA(isA<SizeLimitException>()),
      );
      expect(
        () => run('return string.rep("ab", 4611686018427387904)', env),
        throwsA(isA<SizeLimitException>()),
      );
      expect(run('return string.rep("", 1000000000000)', env), '');
    });

    test('doubling a string by concatenation hits the limit', () {
      final env = LuaEnv.withStdlib(maxStringLength: 1 << 16);
      expect(
        () => run('local s = "x" while true do s = s .. s end', env),
        throwsA(isA<SizeLimitException>()),
      );
    });
  });
}
