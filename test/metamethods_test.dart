import 'package:lua/src/evaluator.dart';
import 'package:lua/src/grammar.dart';
import 'package:test/test.dart';

Object? run(String luaCode) =>
    parse(luaCode).evaluate(env: LuaEnv.withStdlib());

void main() {
  group('__newindex', () {
    test('function is called for a new key', () {
      final result = run('''
local log = {}
local t = setmetatable({}, {__newindex = function(t, k, v) log[#log + 1] = k .. "=" .. v end})
t.x = 1
return rawget(t, "x"), log[1]
''');

      expect(result, [null, 'x=1']);
    });

    test('existing key is assigned directly', () {
      final result = run('''
local called = false
local t = setmetatable({x = 1}, {__newindex = function() called = true end})
t.x = 2
return t.x, called
''');

      expect(result, [2, false]);
    });

    test('table receives the assignment', () {
      final result = run('''
local store = {}
local t = setmetatable({}, {__newindex = store})
t[1] = "a"
function t.f() return "f" end
return rawget(t, 1), store[1], store.f()
''');

      expect(result, [null, 'a', 'f']);
    });

    test('rawset bypasses it', () {
      final result = run('''
local t = setmetatable({}, {__newindex = function() error("no") end})
rawset(t, "x", 1)
return t.x
''');

      expect(result, 1);
    });

    test('a loop of tables is an error', () {
      expect(
        () => run('''
local a, b = {}, {}
setmetatable(a, {__newindex = b})
setmetatable(b, {__newindex = a})
a.x = 1
'''),
        throwsA(isA<EvaluationException>()),
      );
    });
  });

  group('__lt and __le', () {
    const version = '''
local mt = {}
mt.__lt = function(a, b) return a.n < b.n end
mt.__le = function(a, b) return a.n <= b.n end
local function v(n) return setmetatable({n = n}, mt) end
''';

    test('relational operators use them', () {
      final result = run(
        '$version return v(1) < v(2), v(2) < v(1), v(2) <= v(2), v(3) > v(2), v(1) >= v(2)',
      );

      expect(result, [true, false, true, true, false]);
    });

    test('second operand metatable is used', () {
      final result = run('''
local t = setmetatable({}, {__lt = function(a, b) return a == 1 end})
return 1 < t, 2 < t
''');

      expect(result, [true, false]);
    });

    test('result is converted to a boolean', () {
      final result = run('''
local t = setmetatable({}, {__lt = function() return "yes" end})
return t < t
''');

      expect(result, true);
    });

    test('table.sort uses __lt', () {
      final result = run('''
$version
local list = {v(3), v(1), v(2)}
table.sort(list)
return list[1].n, list[2].n, list[3].n
''');

      expect(result, [1, 2, 3]);
    });

    test('__le does not fall back to __lt', () {
      expect(
        () => run('''
local t = setmetatable({}, {__lt = function() return true end})
return t <= t
'''),
        throwsA(isA<EvaluationException>()),
      );
    });
  });

  group('__eq', () {
    const point = '''
local mt = {__eq = function(a, b) return a.x == b.x end}
local function p(x) return setmetatable({x = x}, mt) end
''';

    test('== and ~= use it for two tables', () {
      final result = run(
        '$point return p(1) == p(1), p(1) == p(2), p(1) ~= p(1)',
      );

      expect(result, [true, false, false]);
    });

    test('a table never equals another type', () {
      final result = run('$point return p(1) == 1, p(1) ~= "x"');

      expect(result, [false, true]);
    });

    test('the same table is equal without calling it', () {
      final result = run('''
local t = setmetatable({}, {__eq = function() error("called") end})
return t == t
''');

      expect(result, true);
    });
  });

  group('__concat', () {
    test('is used when an operand is not a string or number', () {
      final result = run('''
local mt = {__concat = function(a, b)
  local function s(v) return type(v) == "table" and v.name or v end
  return s(a) .. s(b)
end}
local t = setmetatable({name = "t"}, mt)
return t .. "!", "<" .. t, 1 .. t .. 2
''');

      expect(result, ['t!', '<t', '1t2']);
    });

    test('is right associative', () {
      final result = run('''
local log = {}
local mt = {__concat = function(a, b)
  log[#log + 1] = type(a) .. "," .. type(b)
  return "x"
end}
local t = setmetatable({}, mt)
local r = "a" .. "b" .. t
return r, log[1], log[2]
''');

      expect(result, ['ax', 'string,table', null]);
    });

    test('without one is an error', () {
      expect(
        () => run('return "a" .. {}'),
        throwsA(
          isA<EvaluationException>().having(
            (e) => e.message,
            'message',
            'attempt to concatenate a table value',
          ),
        ),
      );
    });
  });

  group('__len', () {
    test('# uses it for a table', () {
      final result = run('''
local t = setmetatable({1, 2, 3}, {__len = function(t) return 42 end})
return #t
''');

      expect(result, 42);
    });

    test('a string ignores it', () {
      final result = run('return #"abc"');

      expect(result, 3);
    });
  });

  group('__call', () {
    test('a table is called with itself first', () {
      final result = run('''
local counter = setmetatable({n = 10}, {__call = function(self, k) return self.n + k end})
return counter(5)
''');

      expect(result, 15);
    });

    test('a callable table works as a method and an iterator', () {
      final result = run('''
local step = setmetatable({}, {__call = function(_, limit, i)
  if i < limit then return i + 1 end
end})
local sum = 0
for i in step, 3, 0 do sum = sum + i end
local obj = {f = setmetatable({}, {__call = function(_, self) return self.v end}), v = 7}
return sum, obj:f(), pcall(step, 1, 0)
''');

      expect(result, [6, 7, true, 1]);
    });

    test('a table without one is an error', () {
      expect(
        () => run('local t = {}; t()'),
        throwsA(isA<EvaluationException>()),
      );
    });
  });

  group('__metatable', () {
    test('getmetatable returns it in place of the metatable', () {
      final result = run('''
local t = setmetatable({}, {__metatable = "locked"})
return getmetatable(t)
''');

      expect(result, 'locked');
    });

    test('setmetatable refuses to change a protected metatable', () {
      expect(
        () => run('''
local t = setmetatable({}, {__metatable = false})
setmetatable(t, {})
'''),
        throwsA(
          isA<EvaluationException>().having(
            (e) => e.message,
            'message',
            'cannot change a protected metatable',
          ),
        ),
      );
    });
  });

  group('arithmetic metamethods', () {
    const vector = '''
local V = {}
local function v(x) return setmetatable({x = x}, V) end
local function x(a) return type(a) == "table" and a.x or a end
V.__add = function(a, b) return v(x(a) + x(b)) end
V.__sub = function(a, b) return v(x(a) - x(b)) end
V.__mul = function(a, b) return v(x(a) * x(b)) end
V.__div = function(a, b) return v(x(a) / x(b)) end
V.__mod = function(a, b) return v(x(a) % x(b)) end
V.__pow = function(a, b) return v(x(a) ^ x(b)) end
V.__idiv = function(a, b) return v(x(a) // x(b)) end
V.__unm = function(a) return v(-a.x) end
''';

    test('each operator uses its metamethod', () {
      final result = run('''
$vector
return (v(7) + v(2)).x, (v(7) - v(2)).x, (v(7) * v(2)).x, (v(7) / v(2)).x,
  (v(7) % v(2)).x, (v(7) ^ v(2)).x, (v(7) // v(2)).x, (-v(7)).x
''');

      expect(result, [9, 5, 14, 3.5, 1, 49.0, 3, -7]);
    });

    test('either operand may carry it', () {
      final result = run(
        '$vector return (1 + v(2)).x, (v(2) + 1).x, (2 * v(3) * 4).x',
      );

      expect(result, [3, 3, 24]);
    });

    test('numbers and numeric strings do not consult it', () {
      final result = run('return 1 + 2, "10" + 1');

      expect(result, [3, 11]);
    });

    test('without one is an error', () {
      expect(
        () => run('return {} + 1'),
        throwsA(
          isA<EvaluationException>().having(
            (e) => e.message,
            'message',
            'attempt to perform arithmetic on a table value',
          ),
        ),
      );
    });
  });

  group('bitwise metamethods', () {
    test('each operator uses its metamethod', () {
      final result = run('''
local mt = {}
for _, event in ipairs({"__band", "__bor", "__bxor", "__shl", "__shr", "__bnot"}) do
  mt[event] = function() return event end
end
local t = setmetatable({}, mt)
return t & 1, 1 | t, t ~ 1, t << 1, t >> 1, ~t
''');

      expect(result, ['__band', '__bor', '__bxor', '__shl', '__shr', '__bnot']);
    });

    test('a float without an integer value is still an error', () {
      expect(() => run('return 1.5 & 1'), throwsA(isA<EvaluationException>()));
    });
  });

  group('__tostring', () {
    const named = '''
local t = setmetatable({}, {__tostring = function(self) return "<named>" end})
''';

    test('tostring and string.format use it', () {
      final result = run('$named return tostring(t), string.format("%s!", t)');

      expect(result, ['<named>', '<named>!']);
    });

    test('print uses it', () {
      final env = LuaEnv.withStdlib();
      parse('$named print(t, 1)').evaluate(env: env);

      expect(env.getOutput(), '<named>\t1\n');
    });

    test('tostring needs an argument', () {
      expect(
        () => run('return tostring()'),
        throwsA(isA<EvaluationException>()),
      );
    });

    test('may return a number but nothing else', () {
      final result = run(
        'return tostring(setmetatable({}, {__tostring = function() return 42 end}))',
      );

      expect(result, '42');
      expect(
        () => run(
          'return tostring(setmetatable({}, {__tostring = function() return {} end}))',
        ),
        throwsA(isA<EvaluationException>()),
      );
    });
  });

  group('__pairs', () {
    test('pairs returns what it gives', () {
      final result = run('''
local proxy = setmetatable({}, {__pairs = function(t)
  local function step(_, i)
    if i < 3 then return i + 1, (i + 1) * 10 end
  end
  return step, t, 0
end})
local sum = 0
for k, v in pairs(proxy) do sum = sum + k + v end
return sum
''');

      expect(result, 66);
    });

    test('a table without one is walked as usual', () {
      final result = run('''
local n = 0
for _ in pairs(setmetatable({1, 2}, {})) do n = n + 1 end
return n
''');

      expect(result, 2);
    });
  });

  group('__name', () {
    test('tostring names the table by it', () {
      final result = run(r'''
local t = setmetatable({}, {__name = "Point"})
return tostring(t):match("^Point: %x+$") ~= nil
''');

      expect(result, true);
    });

    test('__tostring wins over it, and a non-string is ignored', () {
      final result = run('''
local named = setmetatable({}, {__name = "Point", __tostring = function() return "p" end})
local odd = setmetatable({}, {__name = 1})
return tostring(named), tostring(odd):match("^table: ") ~= nil
''');

      expect(result, ['p', true]);
    });
  });

  group('table access through metamethods', () {
    const proxy = '''
local backing = {"a", "b", "c"}
local proxy = setmetatable({}, {
  __index = function(_, i) return backing[i] end,
  __len = function() return #backing end,
})
''';

    test('ipairs reads through __index', () {
      final result = run('''
$proxy
local out = {}
for i, v in ipairs(proxy) do out[#out + 1] = i .. v end
return table.concat(out, ",")
''');

      expect(result, '1a,2b,3c');
    });

    test('ipairs takes any value it can index', () {
      final result = run('''
local n = 0
for _ in ipairs("abc") do n = n + 1 end
return n
''');

      expect(result, 0);
    });

    test('table.concat reads through __index and __len', () {
      final result = run(
        '$proxy return table.concat(proxy, "-"), table.concat(proxy, "", 2)',
      );

      expect(result, ['a-b-c', 'bc']);
    });

    test('table.concat does not ask for the length when given the end', () {
      final result = run('''
local t = setmetatable({"x", "y"}, {__len = function() error("asked") end})
return table.concat(t, "", 1, 2)
''');

      expect(result, 'xy');
    });

    const logged = '''
local backing, writes = {}, {}
local proxy = setmetatable({}, {
  __index = function(_, i) return backing[i] end,
  __newindex = function(_, i, v) writes[#writes + 1] = i; backing[i] = v end,
  __len = function() return #backing end,
})
''';

    test('table.insert and table.remove go through __newindex', () {
      final result = run('''
$logged
table.insert(proxy, "a")
table.insert(proxy, "c")
table.insert(proxy, 2, "b")
local removed = table.remove(proxy, 1)
return removed, backing[1], backing[2], backing[3], rawget(proxy, 1), #writes > 0
''');

      expect(result, ['a', 'b', 'c', null, null, true]);
    });

    test('table.unpack and table.sort read through __index and __len', () {
      final result = run('''
$logged
backing[1], backing[2], backing[3] = 3, 1, 2
table.sort(proxy)
return table.unpack(proxy)
''');

      expect(result, [1, 2, 3]);
    });

    test('a length that is not an integer is an error', () {
      expect(
        () => run(
          'return table.concat(setmetatable({}, {__len = function() return "x" end}))',
        ),
        throwsA(
          isA<EvaluationException>().having(
            (e) => e.message,
            'message',
            'object length is not an integer',
          ),
        ),
      );
    });
  });
}
