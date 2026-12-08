@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  // dart2js refuses what the VM accepts, such as an integer literal past
  // 2^53, so the package is compiled for the web here rather than trusted.
  test('the package compiles to JavaScript', () async {
    final out = await Directory.systemTemp.createTemp('lua_web');
    addTearDown(() => out.delete(recursive: true));

    final result = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'js',
      '-o',
      '${out.path}/example.js',
      'example/example.dart',
    ]);

    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
