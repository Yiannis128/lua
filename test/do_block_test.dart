import 'package:lua/src/ast.dart';
import 'package:lua/src/evaluator.dart';
import 'package:lua/src/formatter.dart';
import 'package:lua/src/grammar.dart';
import 'package:test/test.dart';

void main() {
  group('do blocks', () {
    test('parses do ... end', () {
      final ast = parse('do local x = 1 end');

      expect(ast.statements.single, isA<Do>());
    });

    test('locals end with the block', () {
      final result = parse('''
local x = 1
do
  local x = 2
  y = x
end
return x, y
''').evaluate();

      expect(result, [1, 2]);
    });

    test('nested in a loop body', () {
      final result = parse('''
local sum = 0
for i = 1, 3 do
  do
    sum = sum + i
  end
end
return sum
''').evaluate();

      expect(result, 6);
    });

    test('names starting with a keyword are names', () {
      final result = parse('''
local done, ending, breakfast = 0, 0, 0
if true then done = 1 end
do ending = 2 end
while true do breakfast = 3 break end
return done, ending, breakfast
''').evaluate();

      expect(result, [1, 2, 3]);
    });

    test('formats back to the same code', () {
      const code = 'do\n  local x=1\nend';

      expect(parse(code).format(), code);
    });
  });
}
