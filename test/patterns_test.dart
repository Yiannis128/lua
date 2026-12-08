import 'package:lua/lua.dart';
import 'package:test/test.dart';

Object? run(String src, {LuaEnv? env}) =>
    parse(src).evaluate(env: env ?? LuaEnv.withStdlib());

// Cases from Lua 5.4's test suite (pm.lua and strings.lua) where it applies.
void main() {
  group('string.find', () {
    test('plain and special', () {
      expect(run('return string.find("", "")'), [1, 0]);
      expect(run('return string.find("alo", "")'), [1, 0]);
      expect(run(r'return string.find("a\0o a\0o a\0o", "a", 1)'), [1, 1]);
      expect(run('return string.find("alo123alo", "12")'), [4, 5]);
      expect(run('return string.find("alo123alo", "^12")'), isNull);
      expect(run('return string.find("a.b", ".", 1, true)'), [2, 2]);
      expect(run('return string.find("abc", "b", -1)'), isNull);
      expect(run('return string.find("abc", "", 10)'), isNull);
      expect(run('return string.find("abc", "", 4)'), [4, 3]);
    });

    test('returns captures after the positions', () {
      expect(run('return string.find("hello world", "(o)(r)")'), [
        8,
        9,
        'o',
        'r',
      ]);
    });
  });

  group('string.match', () {
    String? m(String s, String p) =>
        run('return string.match(${_q(s)}, ${_q(p)})') as String?;

    test('classes and repetitions', () {
      expect(m('aaab', 'a*'), 'aaa');
      expect(m('aaa', r'^.*$'), 'aaa');
      expect(m('aaa', 'b*'), '');
      expect(m('aaa', 'ab*a'), 'aa');
      expect(m('aba', 'ab*a'), 'aba');
      expect(m('aaab', 'a+'), 'aaa');
      expect(m('aaa', r'^.+$'), 'aaa');
      expect(m('aaa', 'b+'), isNull);
      expect(m('aaab', 'a?'), 'a');
      expect(m('aaa', r'^.?$'), isNull);
      expect(m('aaab', '.-b'), 'aaab');
      expect(m('aaa', r'^.-$'), 'aaa');
      expect(m('alo xo', r'.o$'), 'xo');
      expect(m(' \n isto é assim', '%S%S*'), 'isto');
      expect(m(' \n isto é assim', r'%S*$'), 'assim');
      expect(m('um caracter ? extra', '[^%sa-z]'), '?');
      expect(m('', 'a?'), '');
      expect(m('0alo alo', '%x*'), '0a');
      expect(m('alo alo', '%C+'), 'alo alo');
      expect(m('(álo)', '%(á'), '(á');
    });

    test('captures', () {
      expect(run('return string.match("hello world", "(h)(e)")'), ['h', 'e']);
      expect(run('return string.match("  key = value", "(%w+)%s*=%s*(%w+)")'), [
        'key',
        'value',
      ]);
      expect(run('return string.match("hello", "()ll()")'), [3, 5]);
      expect(run('return string.match("abba", "(.)(.)%2%1")'), ['a', 'b']);
      expect(run('return string.match("alo", "()")'), 1);
    });

    test('balance and frontier', () {
      expect(run('return string.match("f(a(b)c) d", "%b()")'), '(a(b)c)');
      expect(run('return string.match("THE (quick) fox", "%f[%a]%a+")'), 'THE');
      expect(
        run('return string.match("THE (quick) fox", "%f[%l]%a+")'),
        'quick',
      );
      expect(run('return string.find("a", "%f[a]")'), [1, 0]);
      expect(run('return string.find("a", "%f[^%z]")'), [1, 0]);
      expect(run('return string.find("a", "%f[^%l]")'), [2, 1]);
    });

    test('init argument', () {
      expect(run('return string.match("abc", ".", 2)'), 'b');
      expect(run('return string.match("abc", ".", -1)'), 'c');
    });

    test('malformed patterns are errors', () {
      for (final p in ['(', '%', '[a', '[]', '[^]', '(()', 'a)', '%1', '%b']) {
        expect(
          () => run('return string.match("a", ${_q(p)})'),
          throwsA(isA<LuaError>()),
          reason: p,
        );
      }
    });
  });

  group('string.gmatch', () {
    test('iterates the matches', () {
      expect(
        run('''
          local t = {}
          for w in string.gmatch("one two three", "%a+") do
            t[#t + 1] = w
          end
          return table.concat(t, ",")
        '''),
        'one,two,three',
      );
    });

    test('with captures', () {
      expect(
        run('''
          local s = ""
          for k, v in string.gmatch("a=1, b=2", "(%w+)=(%w+)") do
            s = s .. k .. v .. ";"
          end
          return s
        '''),
        'a1;b2;',
      );
    });

    test('empty matches advance', () {
      expect(
        run('''
          local n = 0
          for _ in string.gmatch("abc", "") do n = n + 1 end
          return n
        '''),
        4,
      );
    });
  });

  group('string.gsub', () {
    test('string replacements', () {
      expect(run('return string.gsub("hello world", "o", "0")'), [
        'hell0 w0rld',
        2,
      ]);
      expect(run('return string.gsub("hello world", "(%w+)", "<%1>")'), [
        '<hello> <world>',
        2,
      ]);
      expect(run('return string.gsub("abc", "%w", "%0%0")'), ['aabbcc', 3]);
      expect(run('return string.gsub("abc", "", "-")'), ['-a-b-c-', 4]);
      expect(run('return string.gsub("hello", "l", "L", 1)'), ['heLlo', 1]);
      expect(run('return string.gsub("abc", "^a", "x")'), ['xbc', 1]);
      expect(run('return string.gsub("50%", "%%", "%%%%")'), ['50%%', 1]);
      expect(run('return string.gsub("um (dois) tres", "(%b())", "")'), [
        'um  tres',
        1,
      ]);
    });

    test('table and function replacements', () {
      expect(
        run(
          r'return string.gsub("$name is $age", "%$(%w+)", '
          '{name = "Ann", age = 7})',
        ),
        ['Ann is 7', 2],
      );
      expect(
        run(
          'return string.gsub("abc", "%w", '
          'function(c) return string.upper(c) .. "." end)',
        ),
        ['A.B.C.', 3],
      );
      // false or nil keeps the match.
      expect(
        run(
          'return string.gsub("abc", "%w", '
          'function(c) if c == "b" then return "B" end end)',
        ),
        ['aBc', 3],
      );
    });

    test('bad replacements are errors', () {
      expect(
        () => run('return string.gsub("abc", "%w", "%2")'),
        throwsA(isA<LuaError>()),
      );
      expect(
        () => run('return string.gsub("abc", "%w", "%")'),
        throwsA(isA<LuaError>()),
      );
      expect(
        () => run('return string.gsub("abc", "%w", function() return {} end)'),
        throwsA(isA<LuaError>()),
      );
      expect(
        () => run('return string.gsub("abc", "%w")'),
        throwsA(isA<EvaluationException>()),
      );
    });

    test('a pathological pattern stops at the step limit', () {
      final env = LuaEnv.withStdlib()..maxSteps = 10000;
      expect(
        () => run(
          'return string.find(string.rep("a", 40), string.rep("a*", 20) .. "b")',
          env: env,
        ),
        throwsA(isA<StepLimitException>()),
      );
    });
  });

  group('generic for', () {
    test('takes an iterator function with state and control', () {
      expect(
        run('''
          local function iter(t, i)
            i = i + 1
            if t[i] then return i, t[i] end
            return nil, 0
          end
          local s = 0
          for i, v in iter, {10, 20, 30}, 0 do s = s + i * v end
          return s
        '''),
        140,
      );
    });

    test('names with no value are nil on every pass', () {
      expect(
        run('''
          local n = 0
          local function iter()
            n = n + 1
            if n == 1 then return 1, 2 elseif n == 2 then return 3 end
          end
          local seen = ""
          for a, b in iter do seen = seen .. tostring(b) end
          return seen
        '''),
        '2nil',
      );
    });

    test('iterator calls count toward the limits', () {
      expect(
        () => run('function f() for x in f do end end f()'),
        throwsA(isA<CallDepthException>()),
      );
      final env = LuaEnv.withStdlib()
        ..maxSteps = 1000
        ..setGlobal('forever', (List<Object?> args) => 1);
      expect(
        () => run('for x in forever do end', env: env),
        throwsA(isA<StepLimitException>()),
      );
    });
  });

  group('string.format', () {
    String f(String args) => run('return string.format($args)') as String;

    test('integers', () {
      expect(f('"%d", 42'), '42');
      expect(f('"%5d|%-5d|%05d", 42, 42, 42'), '   42|42   |00042');
      expect(f('"%+d % d", 5, 5'), '+5  5');
      expect(f('"%.3d", 7'), '007');
      expect(f('"%x %X %o", 255, 255, 8'), 'ff FF 10');
      expect(f('"%#x %#o", 255, 8'), '0xff 010');
      expect(f('"%x", -1'), 'ffffffffffffffff');
      expect(f('"%d", 3.0'), '3');
      expect(f('"%c%c", 65, 66'), 'AB');
    });

    test('floats', () {
      expect(f('"%f", 3.14159'), '3.141590');
      expect(f('"%.2f", 3.14159'), '3.14');
      expect(f('"%8.3f|%-8.3f|", 3.14159, 3.14159'), '   3.142|3.142   |');
      expect(f('"%e", 12345.678'), '1.234568e+04');
      expect(f('"%.0e", 0.0001'), '1e-04');
      expect(f('"%g %g %g", 100000, 1000000, 0.0001'), '100000 1e+06 0.0001');
      expect(f('"%g %g", 0.5, 1/3'), '0.5 0.333333');
      expect(f('"%.3g", 1234.5'), '1.23e+03');
      expect(f('"%g", 0'), '0');
      expect(f('"%f %f", 1/0, -1/0'), 'inf -inf');
      expect(f('"%a %a %a", 1, 0.5, 3'), '0x1p+0 0x1p-1 0x1.8p+1');
      expect(f('"%.1f", 10.0 ^ 300').length, 303);
      expect(f('"%.25f", 0.5'), '0.${'5'.padRight(25, '0')}');
      expect(f('"%c", 321'), 'A');
      expect(f('"%#.0e %#.0f %#a", 1, 1, 1'), '1.e+00 1. 0x1.p+0');
    });

    test('strings', () {
      expect(f('"%s and %s", "a", 1'), 'a and 1');
      expect(f('"%5s|%-5s|", "ab", "ab"'), '   ab|ab   |');
      expect(f('"%.2s", "abcdef"'), 'ab');
      expect(f('"%s %s", nil, true'), 'nil true');
      expect(f('"%%"'), '%');
    });

    test('%q', () {
      expect(
        f(r'"%q", "a\"b\\c\nd\r\0e\0001"'),
        r'"a\"b\\c\'
        '\n'
        r'd\13\0e\0001"',
      );
      expect(f('"%q", 42'), '42');
      expect(f('"%q", 0.5'), '0x1p-1');
      expect(f('"%q", 1/0'), '1e9999');
      expect(f('"%q", nil'), 'nil');
    });

    test('errors', () {
      expect(() => f('"%d"'), throwsA(isA<EvaluationException>()));
      expect(
        () => f('"%d"'),
        throwsA(
          isA<EvaluationException>().having(
            (e) => e.message,
            'message',
            contains('no value'),
          ),
        ),
      );
      expect(() => f('"%d", 1.5'), throwsA(isA<EvaluationException>()));
      expect(() => f('"%y", 1'), throwsA(isA<LuaError>()));
      expect(() => f('"%100d", 1'), throwsA(isA<LuaError>()));
      expect(() => f('"%10q", "a"'), throwsA(isA<LuaError>()));
      expect(() => f('"%q", {}'), throwsA(isA<EvaluationException>()));
    });
  });
}

/// [s] as a Lua string literal.
String _q(String s) =>
    '"${s.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll('\n', r'\n')}"';
