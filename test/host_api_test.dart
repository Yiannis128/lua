import 'package:lua/lua.dart';
import 'package:test/test.dart';

LuaEnv envWith(String source) {
  final env = LuaEnv.withStdlib();
  parse(source).evaluate(env: env);
  return env;
}

void main() {
  group('globals', () {
    test('a chunk leaves its globals and functions on the env', () {
      final env = envWith('count = 3 function update(d) return d end');
      expect(env.global('count'), 3);
      expect(env.global('update'), isNotNull);
      expect(env.global('missing'), isNull);
    });

    test('later chunks see earlier globals but not locals', () {
      final env = envWith('local hidden = 1 shown = 2');
      expect(env.global('hidden'), isNull);
      expect(parse('return shown').evaluate(env: env), 2);
      expect(
        () => parse('local hidden = 5').evaluate(env: env),
        returnsNormally,
      );
    });

    test('setGlobal is visible to scripts', () {
      final env = LuaEnv.withStdlib();
      env.setGlobal('limit', 10);
      expect(parse('return limit * 2').evaluate(env: env), 20);
    });

    test('builtins read as globals', () {
      expect(LuaEnv.withStdlib().global('print'), isA<LuaFunction>());
    });
  });

  group('call', () {
    test('calls a Lua function with Dart arguments', () {
      final env = envWith('function add(a, b) return a + b end');
      expect(env.call(env.global('add'), [2, 3]), [5]);
    });

    test('returns every value', () {
      final env = envWith('function two() return 1, "x" end');
      expect(env.call(env.global('two'), []), [1, 'x']);
    });

    test('a function returning nothing gives [null]', () {
      final env = envWith('function f() end');
      expect(env.call(env.global('f'), []), [null]);
    });

    test('closures keep their upvalues across calls', () {
      final env = LuaEnv.withStdlib();
      parse('''
        local n = 0
        function bump() n = n + 1 return n end
      ''').evaluate(env: env);
      final bump = env.global('bump');
      env.call(bump, []);
      expect(env.call(bump, []), [2]);
    });

    test('calls a Dart LuaFunction', () {
      final env = LuaEnv();
      expect(env.call((List<Object?> a) => a.length, [1, 2, 3]), [3]);
    });

    test('a value that is not a function throws EvaluationException', () {
      expect(() => LuaEnv().call(42, []), throwsA(isA<EvaluationException>()));
    });

    test('each call gets the step budget afresh', () {
      final env = LuaEnv.withStdlib(maxSteps: 100);
      parse('function spin(n) for i = 1, n do end end').evaluate(env: env);
      final spin = env.global('spin');
      for (var i = 0; i < 5; i++) {
        env.call(spin, [50]);
      }
      expect(() => env.call(spin, [1000]), throwsA(isA<StepLimitException>()));
    });

    test('an update function over JSON data', () {
      final env = LuaEnv.withStdlib();
      parse('''
        function update(data, event)
          if event.type == "next" then
            return { page = data.page + 1, items = data.items }
          end
          return data
        end
      ''').evaluate(env: env);
      final result = env.call(env.global('update'), [
        luaFromJson({
          'page': 1,
          'items': ['a', 'b'],
        }),
        luaFromJson({'type': 'next'}),
      ]);
      expect(luaToJson(result.single), {
        'page': 2,
        'items': ['a', 'b'],
      });
    });
  });

  group('json', () {
    test('lists become 1-based tables and back', () {
      final t = luaFromJson([10, 20, 30]) as TableInstance;
      expect(t.fields, {1: 10, 2: 20, 3: 30});
      expect(luaToJson(t), [10, 20, 30]);
    });

    test('nested maps and lists round trip', () {
      final json = {
        'name': 'x',
        'ok': true,
        'n': 1.5,
        'list': [
          {'a': 1},
          [2, 3],
        ],
        'empty': <String, Object?>{},
      };
      expect(luaToJson(luaFromJson(json)), json);
    });

    test('Lua scripts read converted data with 1-based indexes', () {
      final env = LuaEnv.withStdlib();
      env.setGlobal(
        'd',
        luaFromJson({
          'xs': ['a', 'b'],
        }),
      );
      expect(parse('return d.xs[2] .. #d.xs').evaluate(env: env), 'b2');
    });

    test('null entries are left out', () {
      expect((luaFromJson({'a': null, 'b': 1}) as TableInstance).fields, {
        'b': 1,
      });
      expect((luaFromJson([1, null, 3]) as TableInstance).fields, {1: 1, 3: 3});
    });

    test('a table with holes or other keys becomes a map', () {
      expect(luaToJson(TableInstance.fromMap({1: 'a', 3: 'c'})), {
        '1': 'a',
        '3': 'c',
      });
      expect(luaToJson(TableInstance.fromMap({1: 'a', 'k': 'v'})), {
        '1': 'a',
        'k': 'v',
      });
    });

    test('functions and cycles are refused', () {
      final env = envWith('function f() end');
      expect(() => luaToJson(env.global('f')), throwsArgumentError);
      final t = TableInstance();
      t.fields['self'] = t;
      expect(() => luaToJson(t), throwsArgumentError);
    });

    test('colliding keys and non-finite numbers are refused', () {
      expect(
        () => luaToJson(TableInstance.fromMap({1: 'a', '1': 'b', 'x': 1})),
        throwsArgumentError,
      );
      expect(() => luaToJson(double.nan), throwsArgumentError);
    });

    test('integral float keys index a list', () {
      expect(luaToJson(TableInstance.fromMap({1.0: 'a', 2: 'b'})), ['a', 'b']);
    });

    test('a table shared twice is not a cycle', () {
      final shared = TableInstance.fromList([1]);
      expect(luaToJson(TableInstance.fromMap({'a': shared, 'b': shared})), {
        'a': [1],
        'b': [1],
      });
    });
  });
}
