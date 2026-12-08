import 'package:lua/lua.dart';
import 'package:test/test.dart';

/// Matches a table with these [fields], whose values may themselves be
/// matchers such as a nested [isTable]. A nil value means the key is absent.
Matcher isTable(Map<Object?, Object?> fields) => isA<TableInstance>().having(
  (t) => t.fields,
  'fields',
  equals({
    for (final e in fields.entries)
      if (e.value != null) e.key: e.value,
  }),
);
