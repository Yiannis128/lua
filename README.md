Lua language utilities (parser, evaluator, formatter) in Dart.

## Features

- **Parser**: Parse Lua source code into Abstract Syntax Tree (AST)
- **Evaluator**: Execute Lua code with support for variables, expressions, and control flow
- **Formatter**: Format Lua AST back to clean source code
- **Standard Library**: Built-in functions like print, type, tostring, tonumber, pairs, ipairs (limited support, more to come)
- **External Objects**: Integrate Dart objects and functions into Lua environment

## Supported Lua Constructs

- Variables and assignments (local and global)
- Arithmetic expressions (`+, -, *, /, %, ^`)
- Comparison operators (`<, >, <=, >=, ==, ~=`)
- Logical operators (`and, or, not`)
- String operations and concatenation
- Tables (basic support)
- Function calls
- Control flow (if/else, while, numeric for, for-in with pairs/ipairs)
- Function definitions and returns

## Calling a script from Dart

```dart
final env = LuaEnv.withStdlib(maxSteps: 100000);
parse('function update(data, event) return { n = data.n + 1 } end')
    .evaluate(env: env);
final results = env.call(env.global('update'), [
  luaFromJson({'n': 1}),
  luaFromJson({'type': 'tap'}),
]);
print(luaToJson(results.first)); // {n: 2}
```

`maxSteps`, `maxCallDepth` and `maxStringLength` bound what a script may do;
going past one throws `StepLimitException`, `CallDepthException` or
`SizeLimitException`, all `EvaluationException`s.
