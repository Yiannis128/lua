import 'package:lua/lua.dart';
import 'package:test/test.dart';

Matcher failsAt(int line, int column) => throwsA(
  isA<LuaParseException>()
      .having((e) => e.line, 'line', line)
      .having((e) => e.column, 'column', column),
);

void main() {
  test('points at the statement inside a function that failed', () {
    expect(
      () => parse(
        'function f(d)\n  local a = 1\n  d.page = = 2\n  return d\nend',
      ),
      failsAt(3, 3),
    );
  });

  test('points at trailing input that is not a statement', () {
    expect(() => parse('x = 1 +'), failsAt(1, 7));
    expect(() => parse('x = 1\ny = )'), failsAt(2, 1));
    expect(() => parse('   x = = 1'), failsAt(1, 4));
  });

  test('a missing end is reported at the end of input', () {
    expect(
      () => parse('if x then y = 1'),
      throwsA(
        isA<LuaParseException>().having(
          (e) => e.message,
          'message',
          'unexpected end of input',
        ),
      ),
    );
  });

  test('is a FormatException carrying the source and offset', () {
    try {
      parse('a = 1\n  b = = 2');
      fail('should not parse');
    } on FormatException catch (e) {
      expect(e.offset, 8);
      expect(e.source, 'a = 1\n  b = = 2');
      expect(e.message, contains('b = = 2'));
    }
  });

  test('a chunk that parses is unaffected', () {
    expect(parse('x = 1').statements, hasLength(1));
  });
}
