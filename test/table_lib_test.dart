import 'package:lua/lua.dart';
import 'package:test/test.dart';

Object? run(String src, {LuaEnv? env}) =>
    parse(src).evaluate(env: env ?? LuaEnv.withStdlib());

Object? json(String src) => luaToJson(run(src));

void main() {
  group('insert', () {
    test('appends', () {
      expect(json('local t = {1, 2} table.insert(t, 3) return t'), [1, 2, 3]);
    });

    test('inserts at a position, shifting up', () {
      expect(json('local t = {1, 3} table.insert(t, 2, 2) return t'), [
        1,
        2,
        3,
      ]);
      expect(json('local t = {2} table.insert(t, 1, 1) return t'), [1, 2]);
      expect(json('local t = {1} table.insert(t, 2, 2) return t'), [1, 2]);
    });

    test('shifting elements spends steps', () {
      final env = LuaEnv.withStdlib(maxSteps: 5000);
      expect(
        () => run(
          'local t = {} for i = 1, 1000 do table.insert(t, 1, i) end',
          env: env,
        ),
        throwsA(isA<StepLimitException>()),
      );
    });

    test('takes a numeric string position', () {
      expect(json('local t = {2} table.insert(t, "1", 1) return t'), [1, 2]);
    });

    test('refuses a position out of bounds and wrong arity', () {
      expect(
        () => run('table.insert({1}, 5, 0)'),
        throwsA(
          isA<EvaluationException>().having(
            (e) => e.message,
            'message',
            contains('position out of bounds'),
          ),
        ),
      );
      expect(
        () => run('table.insert({1}, nil, 2)'),
        throwsA(
          isA<EvaluationException>().having(
            (e) => e.message,
            'message',
            contains('number expected, got nil'),
          ),
        ),
      );
      expect(
        () => run('table.insert({1})'),
        throwsA(isA<EvaluationException>()),
      );
      expect(
        () => run('table.insert(nil, 1)'),
        throwsA(isA<EvaluationException>()),
      );
    });
  });

  group('remove', () {
    test('removes the last element by default and returns it', () {
      final env = LuaEnv.withStdlib();
      expect(run('t = {1, 2, 3} return table.remove(t)', env: env), 3);
      expect(luaToJson(env.global('t')), [1, 2]);
    });

    test('removes at a position, shifting down', () {
      final env = LuaEnv.withStdlib();
      expect(run('t = {1, 2, 3} return table.remove(t, 1)', env: env), 1);
      expect(luaToJson(env.global('t')), [2, 3]);
    });

    test('on an empty table gives nil', () {
      expect(run('return table.remove({})'), isNull);
    });

    test('refuses a position out of bounds', () {
      expect(
        () => run('table.remove({1, 2}, 5)'),
        throwsA(isA<EvaluationException>()),
      );
    });
  });

  group('concat', () {
    test('joins strings and numbers with a separator', () {
      expect(run('return table.concat({"a", 1, "b"}, ", ")'), 'a, 1, b');
      expect(run('return table.concat({"a", "b"})'), 'ab');
      expect(run('return table.concat({})'), '');
    });

    test('takes a range', () {
      expect(run('return table.concat({1, 2, 3, 4}, "-", 2, 3)'), '2-3');
    });

    test('refuses a value that is not a string or number', () {
      expect(
        () => run('return table.concat({1, {}, 3})'),
        throwsA(
          isA<EvaluationException>().having(
            (e) => e.message,
            'message',
            contains('at index 2'),
          ),
        ),
      );
    });

    test('is bounded by maxStringLength', () {
      final env = LuaEnv.withStdlib(maxStringLength: 10);
      expect(
        () => run('return table.concat({"abcdef", "ghijkl"})', env: env),
        throwsA(isA<SizeLimitException>()),
      );
    });
  });

  group('pack and unpack', () {
    test('pack records n', () {
      final t = run('return table.pack(1, nil, 3)') as TableInstance;
      expect(t.fields, {1: 1, 2: null, 3: 3, 'n': 3});
    });

    test('unpack returns every element', () {
      final env = LuaEnv.withStdlib();
      run('function f() return table.unpack({1, 2, 3}) end', env: env);
      expect(env.call(env.global('f'), []), [1, 2, 3]);
      run('function g() return table.unpack({1, 2, 3}, 2) end', env: env);
      expect(env.call(env.global('g'), []), [2, 3]);
    });

    test('unpack refuses huge ranges', () {
      expect(
        () => run('return table.unpack({}, 1, 100000000)'),
        throwsA(isA<EvaluationException>()),
      );
      expect(
        () => run(
          'return table.unpack({}, -4611686018427387904, 4611686018427387904)',
        ),
        throwsA(isA<EvaluationException>()),
      );
    });
  });

  group('sort', () {
    test('sorts numbers and strings ascending', () {
      expect(json('local t = {3, 1, 2} table.sort(t) return t'), [1, 2, 3]);
      expect(json('local t = {"b", "c", "a"} table.sort(t) return t'), [
        'a',
        'b',
        'c',
      ]);
    });

    test('sorts with a comparator', () {
      expect(
        json(
          'local t = {1, 3, 2} '
          'table.sort(t, function(a, b) return a > b end) return t',
        ),
        [3, 2, 1],
      );
    });

    test('sorts records by a field', () {
      expect(
        json('''
          local t = {{n = "b", a = 2}, {n = "a", a = 1}}
          table.sort(t, function(x, y) return x.a < y.a end)
          return t
        '''),
        [
          {'n': 'a', 'a': 1},
          {'n': 'b', 'a': 2},
        ],
      );
    });

    test('mixed types cannot be compared', () {
      expect(
        () => run('table.sort({1, "a"})'),
        throwsA(
          isA<EvaluationException>().having(
            (e) => e.message,
            'message',
            contains('attempt to compare'),
          ),
        ),
      );
    });

    test('the comparator counts against the step limit', () {
      final env = LuaEnv.withStdlib(maxSteps: 50);
      expect(
        () => run(
          'table.sort({5, 4, 3, 2, 1, 9, 8, 7, 6}, '
          'function(a, b) return a < b end)',
          env: env,
        ),
        throwsA(isA<StepLimitException>()),
      );
    });
  });

  test('# is the border of the sequence', () {
    expect(run('return #{1, 2, nil, 4}'), anyOf(2, 4));
    expect(
      run('local t = {} for i = 1, 1000 do table.insert(t, i) end return #t'),
      1000,
    );
    expect(run('return #{n = 1}'), 0);
  });
}
