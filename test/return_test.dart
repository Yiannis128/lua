import 'package:lua/lua.dart';
import 'package:test/test.dart';

Object? run(String src) => parse(src).evaluate(env: LuaEnv.withStdlib());

void main() {
  test('return inside if leaves the function', () {
    expect(
      run(
        'function f(n) if n > 0 then return "pos" end return "neg" end '
        'return f(1)',
      ),
      'pos',
    );
  });

  test('return inside a loop leaves the function', () {
    expect(
      run(
        'function f() for i = 1, 10 do if i == 3 then return i end end '
        'return 0 end return f()',
      ),
      3,
    );
  });

  test('return at top level inside a loop ends the chunk', () {
    expect(run('while true do return 7 end'), 7);
  });

  test('recursion with an early return', () {
    expect(
      run(
        'function f(n) if n == 0 then return 0 end return 1 + f(n - 1) end '
        'return f(20)',
      ),
      20,
    );
  });

  test('break outside a loop is an EvaluationException', () {
    expect(() => run('break'), throwsA(isA<EvaluationException>()));
  });
}
