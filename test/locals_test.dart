import 'package:lua/lua.dart';
import 'package:test/test.dart';

Object? run(String src) => parse(src).evaluate(env: LuaEnv.withStdlib());

void main() {
  group('local declarations', () {
    test('may have no values', () {
      expect(run('local x return x'), null);
      expect(run('local a, b a = 1 return a, b'), [1, null]);
      expect(run('local x x = 2 return x'), 2);
    });

    test('without values are local', () {
      expect(run('x = 1 if true then local x x = 2 end return x'), 1);
    });

    test('a bare name without local is not a statement', () {
      expect(() => parse('x'), throwsA(isA<LuaParseException>()));
    });

    test('may declare a name again in the same scope', () {
      expect(run('local x = 1 local x = x + 1 return x'), 2);
      expect(run('local a, a = 1, 2 return a'), 2);
      expect(
        run(
          'local function f() return 1 end '
          'local function f() return 2 end return f()',
        ),
        2,
      );
    });

    test('declared again leave closures over the old one alone', () {
      expect(
        run('''
          local x = 1
          local function get() return x end
          local x = 2
          return get(), x
        '''),
        [1, 2],
      );
    });

    test('may be declared again in every loop iteration', () {
      expect(
        run('local s = 0 for i = 1, 3 do local x = i s = s + x end return s'),
        6,
      );
      expect(
        run(
          'local s = 0 for _, v in ipairs({1, 2}) do local x = v s = s + x '
          'end return s',
        ),
        3,
      );
    });

    test('are new in each loop iteration', () {
      expect(
        run('''
          local fs = {}
          for i = 1, 3 do fs[i] = function() return i end end
          for _, v in ipairs({4, 5}) do fs[#fs + 1] = function() return v end end
          return fs[1](), fs[3](), fs[4](), fs[5]()
        '''),
        [1, 3, 4, 5],
      );
    });

    test('format round-trips', () {
      expect(format(parse('local a, b')), 'local a, b');
    });
  });

  test('reserved words are not names', () {
    for (final src in [
      'local function f() return 1 + end',
      'local end',
      'x = end',
    ]) {
      expect(() => parse(src), throwsA(isA<LuaParseException>()), reason: src);
    }
  });

  test('a semicolon ends a name', () {
    final result = parse(
      'local i = 5; local w = {}; w[1] = i; w[2] = i; return w[1], w[2]',
    ).evaluate();

    expect(result, [5, 5]);
  });
}
