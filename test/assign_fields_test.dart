import 'package:lua/lua.dart';
import 'package:test/test.dart';

Object? run(String src) => parse(src).evaluate(env: LuaEnv.withStdlib());

Object? update(String src, Object? data) {
  final env = LuaEnv.withStdlib();
  parse(src).evaluate(env: env);
  return luaToJson(env.call(env.global('f'), [luaFromJson(data)]).single);
}

void main() {
  group('field and index targets', () {
    test('assigns a field', () {
      expect(
        update('function f(d) d.page = d.page + 1 return d end', {'page': 1}),
        {'page': 2},
      );
    });

    test('appends through an index', () {
      expect(
        update('function f(d) d.items[#d.items + 1] = 3 return d end', {
          'items': [1, 2],
        }),
        {
          'items': [1, 2, 3],
        },
      );
    });

    test('assigns through a local alias', () {
      expect(
        update('function f(d) local t = d.items t[1] = 2 return d end', {
          'items': [1],
        }),
        {
          'items': [2],
        },
      );
    });

    test('assigns inside a block', () {
      expect(
        update('function f(d) if d.x == 1 then d.y = 2 end return d end', {
          'x': 1,
        }),
        {'x': 1, 'y': 2},
      );
    });

    test('assigns through a chain', () {
      expect(run('a = {b = {{}}} a.b[1].d = 5 return a.b[1].d'), 5);
    });

    test('assigning nil removes the entry', () {
      expect(
        run('t = {x = 1} t.x = nil for k in pairs(t) do return k end return 0'),
        0,
      );
    });

    test('indexing a non-table is an error', () {
      expect(
        () => run('local n = 1 n.x = 2'),
        throwsA(isA<EvaluationException>()),
      );
      expect(
        () => run('local t = {} t[nil] = 1'),
        throwsA(isA<EvaluationException>()),
      );
    });
  });

  group('multiple assignment', () {
    test('mixes names, fields and indexes', () {
      expect(
        run('local a, b = {}, {} a.x, b[1], c = 1, 2, 3 return a.x + b[1] + c'),
        6,
      );
    });

    test('evaluates targets before values', () {
      // The key `i` is read before `i` is reassigned.
      expect(
        run('local i = 1 local t = {} i, t[i] = i + 1, 20 return t[1]'),
        20,
      );
    });

    test('stores from right to left', () {
      expect(run('local t = {} t.x, t.x = 1, 2 return t.x'), 1);
    });

    test('a call in last place gives all its values', () {
      expect(
        run(
          'function two() return 1, 2 end local t = {} t.a, t.b = two() return t.b',
        ),
        2,
      );
      expect(
        run('function two() return 1, 2 end local a, b = two() return b'),
        2,
      );
    });

    test('a call elsewhere gives only its first value', () {
      expect(
        run('function two() return 1, 2 end local a, b, c = two(), 5 return b'),
        5,
      );
    });

    test('a call in parentheses gives one value', () {
      expect(
        run('function two() return 1, 2 end local a, b = (two()) return b'),
        isNull,
      );
    });

    test('missing values are nil and extra values are evaluated', () {
      expect(run('local t = {} t.a, t.b = 1 return t.b'), isNull);
      final env = LuaEnv.withStdlib();
      parse(
        'n = 0 function bump() n = n + 1 end local a = 1, bump()',
      ).evaluate(env: env);
      expect(env.global('n'), 1);
    });
  });

  test('keeps an inline comment', () {
    expect(
      (parse('t.x = 1; -- note').statements.single as TargetAssign).comment,
      'note',
    );
  });

  test('a constructor leaves nil fields out and refuses a NaN key', () {
    expect(run('for k in pairs({a = nil, b = 1}) do return k end'), 'b');
    expect(
      () => run('return {[0/0] = 1}'),
      throwsA(isA<EvaluationException>()),
    );
  });

  test('formats back to source', () {
    final code = parse('a.b[1], x = 1, (f())');
    expect(code.statements.single, isA<TargetAssign>());
    expect(parse(format(code)), code);
  });
}
