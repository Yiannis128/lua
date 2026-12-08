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
