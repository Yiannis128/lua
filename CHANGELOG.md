## Unreleased

 - `LuaEnv(maxSteps:, maxCallDepth:, maxStringLength:)` with `StepLimitException`, `CallDepthException` and `SizeLimitException`.
 - `return` inside nested blocks leaves the function.
 - No `dart:io`: the library builds for the web. `LuaOutputBuffer(alsoConsole: true)` echoes through `print` line by line; `flush()` echoes an unfinished last line.
 - Host API: an env keeps its globals between evaluations (each chunk's locals stay its own); `LuaEnv.global`, `LuaEnv.setGlobal`, and `LuaEnv.call(function, args)` returning every result. `variables` are read once, when the env is first used.
 - `luaFromJson` and `luaToJson` convert between decoded JSON and Lua values, lists as 1-based tables.
 - `table` library: insert, remove, concat, pack, unpack, sort.
 - `#t` is the border of the sequence (`TableInstance.length`), and positional fields in a constructor are numbered on their own, as in Lua.
 - Assignment to fields and indexes (`a.b[c].d = v`, `TargetAssign`), with Lua 5.4's order in multiple assignment; a call in last place on the right gives all its values.
 - `parse` throws `LuaParseException` (a `FormatException` with `line` and `column`) at the innermost statement that failed, rather than at the top-level one. Breaking: it no longer throws petitparser's `ParserException`.
 - `error`, `assert`, `pcall`, `xpcall`, `select`; errors a script raises reach the host as `LuaError` (its `value` is what `error` was given). `pcall` cannot catch `StepLimitException`. Error messages carry no source position.
 - Reading an unknown global gives nil. A call as the last argument, return value or constructor field gives all its values.
 - Lua patterns, ported from lstrlib.c: `string.find` (with `plain`), `string.match`, `string.gmatch`, `string.gsub` (string, table or function replacement). Matching spends steps, so a pathological pattern stops at the step limit.
 - `string.format` follows C's printf for `%d %i %c %o %x %X %e %E %f %F %g %G %a %A %s %q %p`, with flags, width and precision.
 - `for ... in` takes any iterator function, with Lua's state and control values.
 - Integers and floats are distinct, as in Lua 5.4: `+ - *` keep integers (wrapping on overflow), `/` and `^` give floats, `//` and `%` floor, and `tostring` writes floats with `%.14g` (`1.0`, `1e+15`). Breaking: `10 / 2` prints `5.0`.
 - The package still compiles with dart2js: `math.maxinteger` is 2^53 - 1 on the web, where ints are JavaScript numbers. A test compiles the example to JavaScript.
 - `//`, `& | ~ << >>` and unary `~`, at Lua 5.4's precedence; `2^-1` and repeated unary operators parse.
 - Numerals: hex, exponents, hex floats (`0x1p4`), `.5` and `5.`; strings that read as numbers take part in arithmetic.
 - `math` after lmathlib.c: `type`, `tointeger`, `ult`, `maxinteger`, `mininteger`, `atan(y, x)`, `log(x, base)`, `randomseed`, and `floor`/`ceil` returning integers. `tonumber(s, base)`.
 - The numeric `for` loops over integers when start and step are integers, without overflowing at the limits.
 - Method calls `obj:m(...)`, also on strings (`s:upper()`), the `__index` metamethod, and `function a.b.c()` / `function a.b:m()` (`MethodCall`, `TableFunctionDef`).
 - A field access followed by trailing whitespace at the end of a chunk parses.
 - `and` and `or` give the operand that decides, as in Lua (`t.n or 0`), rather than a boolean.
 - A condition, and `not`, take only the first value of a call.
 - `local x` without a value, and declaring a local again in the same scope. Each loop iteration has its own variables.
 - Reserved words (`end`, `function`, ...) are not names, and a name that starts with one (`done`, `ending`) is not read as the keyword.
 - Names are Lua's (a letter or `_`, then letters, digits and `_`), so `x = i; y = 2` no longer reads a variable named `i;`.
 - Tables are equal only to themselves, as in Lua, and are keys by identity. Breaking: `TableInstance` no longer compares by contents.
 - `next` and `pairs` take constant time per step (`TableInstance.next`), and an entry cleared during a traversal is skipped. `pairs` and `ipairs` return the Lua protocol (`next, t, nil`).
 - A call gives one value wherever one is expected (`f() + 1`, `{x = f()}`, `f():m()`). `until` sees the body's locals. Comparing other types than two numbers or two strings is a Lua error. `string.sub`, `byte`, `rep` and `char` follow Lua's argument rules (`rep` takes a separator).
 - `do ... end` blocks parse. The `__newindex`, `__lt` and `__le` metamethods (`table.sort` honours `__lt`), and `getmetatable` returns the string metatable for a string.
 - The `__eq`, `__concat`, `__len` and `__call` metamethods, and `__metatable`, which `getmetatable` returns and which stops `setmetatable`. `..` is right associative.
 - The arithmetic and bitwise metamethods (`__add` ... `__idiv`, `__unm`, `__band` ... `__shr`, `__bnot`), `__tostring` (`tostring`, `print`, `string.format('%s')`) and `__pairs`. `tostring()` with no argument is an error, as in Lua.
 - `tostring` names a table by its metatable's `__name`. `ipairs` reads through `__index`, and the `table` library reads and writes through `__index`, `__newindex` and `__len`.
 - An integral float table key is the integer (`t[1.0]` is `t[1]`). Concatenating a non-string, non-number is an error.

## 0.2.0

**New features**:
 - arithmetic expressions with precendence checks
 - string escapes and multiple formats
 - table literal and expressions
 - control statements
 - multiple assignments

**Breaking changes**:
 - fixed spelling in classes and methods: `s/Substract/Subtract/`

## 0.1.1

- Started working on `petitparser`-based parsing.
- Started working on (AST) evaluator.

## 0.1.0

- Initial version.
- Formatting `lua` code based on AST.
