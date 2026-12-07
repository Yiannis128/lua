import 'dart:async';

import 'package:lua/lua.dart';
import 'package:test/test.dart';

void main() {
  test('alsoConsole echoes whole lines through print', () {
    final printed = <String>[];
    final buffer = LuaOutputBuffer(alsoConsole: true);
    runZoned(
      () {
        buffer.write('a');
        buffer.write('b\nc');
        buffer.writeLine('d');
        buffer.writeLine('e');
        buffer.write('f');
        buffer.flush();
        buffer.write('g');
        buffer.clear();
        buffer.flush();
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.add(line),
      ),
    );
    expect(printed, ['ab', 'cd', 'e', 'f']);
    expect(buffer.output, '');
  });
}
