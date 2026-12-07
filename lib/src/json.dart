import 'dart:collection';

import 'package:lua/src/evaluator.dart';

/// Converts decoded JSON (Map, List, num, String, bool, null) into Lua values:
/// a Map becomes a table keyed by its keys, a List a table indexed from 1.
/// Lua tables cannot hold nil, so null entries are left out (a List keeps the
/// other elements at their positions).
Object? luaFromJson(Object? json) {
  switch (json) {
    case null || bool() || num() || String():
      return json;
    case Map():
      final t = TableInstance();
      json.forEach((key, value) {
        if (key != null && value != null) t.fields[key] = luaFromJson(value);
      });
      return t;
    case List():
      final t = TableInstance();
      for (var i = 0; i < json.length; i++) {
        final value = json[i];
        if (value != null) t.fields[i + 1] = luaFromJson(value);
      }
      return t;
    default:
      throw ArgumentError.value(json, 'json', 'not a JSON value');
  }
}

/// Converts a Lua value into JSON-encodable Dart: a table whose keys are
/// exactly 1..n becomes a List, any other table a `Map<String, Object?>` with
/// number and boolean keys written as strings. An empty table becomes an empty
/// Map. Throws [ArgumentError] for functions, table keys, non-finite numbers,
/// keys that collide as strings, and cycles.
Object? luaToJson(Object? value) =>
    _toJson(value, HashSet<TableInstance>.identity());

Object? _toJson(Object? value, Set<TableInstance> open) {
  switch (value) {
    case double(isFinite: false):
      throw ArgumentError.value(value, 'value', 'not a JSON number');
    case null || bool() || num() || String():
      return value;
    case TableInstance():
      if (!open.add(value)) {
        throw ArgumentError.value(value, 'value', 'table contains itself');
      }
      try {
        return _sequence(value, open) ?? _object(value, open);
      } finally {
        open.remove(value);
      }
    default:
      throw ArgumentError.value(value, 'value', 'cannot be converted to JSON');
  }
}

/// The table as a List when its non-nil keys are exactly 1..n, else null.
List<Object?>? _sequence(TableInstance table, Set<TableInstance> open) {
  final n = table.fields.values.where((v) => v != null).length;
  if (n == 0) return null;
  final slots = List<Object?>.filled(n, _empty);
  for (final MapEntry(:key, :value) in table.fields.entries) {
    if (value == null) continue;
    final i = _index(key);
    if (i == null || i < 1 || i > n || slots[i - 1] != _empty) return null;
    slots[i - 1] = value;
  }
  return [for (final v in slots) _toJson(v, open)];
}

const _empty = Object();

Map<String, Object?> _object(TableInstance table, Set<TableInstance> open) {
  final map = <String, Object?>{};
  for (final MapEntry(:key, :value) in table.fields.entries) {
    if (value == null) continue;
    final k = _jsonKey(key);
    if (map.containsKey(k)) {
      throw ArgumentError.value(key, 'key', 'repeats JSON key "$k"');
    }
    map[k] = _toJson(value, open);
  }
  return map;
}

/// A number key with an integral value, as an int: Lua treats 1.0 as 1.
int? _index(Object key) => switch (key) {
  int() => key,
  double() when key.isFinite && key == key.truncateToDouble() => key.toInt(),
  _ => null,
};

String _jsonKey(Object key) => switch (key) {
  String() => key,
  bool() => '$key',
  num() => '${_index(key) ?? key}',
  _ => throw ArgumentError.value(key, 'key', 'table key cannot be a JSON key'),
};
