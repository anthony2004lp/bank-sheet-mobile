import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'movement.dart';

const _uuid = Uuid();

Json decodeMap(String data) =>
    (jsonDecode(data) as Map).cast<String, dynamic>();

Json? decodeOptionalMap(String? data) => data == null ? null : decodeMap(data);

class QueueItem {
  QueueItem(QueryRow row)
    : id = row.read('id'),
      entity = row.read('entity'),
      kind = OperationKind.values.byName(row.read('kind')),
      bookScope = row.readNullable<String>('book_scope'),
      payload = decodeMap(row.read('payload')),
      base = decodeOptionalMap(row.readNullable<String>('base')),
      depends = row.readNullable('depends'),
      state = row.read('state'),
      attempts = row.read('attempts'),
      due = row.read('due'),
      error = row.readNullable('error'),
      uncertain = row.read<int>('uncertain') == 1,
      sequence = row.read('seq');
  final String id, entity, state;
  final String? bookScope;
  final OperationKind kind;
  final Json payload;
  final Json? base;
  final String? depends, error;
  final int attempts, due, sequence;
  final bool uncertain;
  bool get needsReconciliation =>
      uncertain || state == 'sending' || _ambiguous(error);
  String? get revision => base?['revision'] as String?;
}

bool _ambiguous(String? code) => {
  'network',
  'mutation_unconfirmed',
  'request_failed',
  'internal',
}.contains(code);

class Conflict {
  Conflict(QueryRow row)
    : operation = row.read('operation'),
      reason = row.read('reason'),
      local = decodeMap(row.read('local')),
      created = row.read('created'),
      server = decodeOptionalMap(row.readNullable<String>('server'));
  final String operation, reason, created;
  final Json local;
  final Json? server;
}

class CacheView {
  const CacheView(
    this.confirmed,
    this.projected,
    this.queue,
    this.conflicts,
    this.catalog,
    this.meta,
  );
  final List<Movement> confirmed, projected;
  final List<QueueItem> queue;
  final List<Conflict> conflicts;
  final Catalog catalog;
  final Map<String, String> meta;
  bool get loaded => meta.containsKey('snapshot_id');
}

class LocalStore extends GeneratedDatabase {
  LocalStore(super.executor);

  factory LocalStore.open() => LocalStore(
    LazyDatabase(() async {
      final dir = await getApplicationSupportDirectory();
      return NativeDatabase.createInBackground(
        File(path.join(dir.path, 'bank_sheet.sqlite')),
        setup: (db) {
          db.execute('PRAGMA busy_timeout=5000');
          db.execute('PRAGMA journal_mode=WAL');
        },
      );
    }),
  );

  @override
  int get schemaVersion => 4;
  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await _v1();
      await _v2();
      await _v3();
      await _v4();
    },
    onUpgrade: (_, from, to) async {
      if (from < 2) await _v2();
      if (from < 3) await _v3();
      if (from < 4) await _v4();
    },
  );

  Future<void> _v3() => customStatement(
    'ALTER TABLE outbox ADD COLUMN uncertain INTEGER NOT NULL DEFAULT 0',
  );

  Future<void> _v4() async {
    await customStatement('ALTER TABLE outbox ADD COLUMN book_scope TEXT');
    await customStatement(
      "UPDATE outbox SET book_scope=(SELECT value FROM sync_meta WHERE key='book_scope') WHERE book_scope IS NULL",
    );
  }

  Future<void> _v1() async {
    for (final sql in [
      'CREATE TABLE confirmed_movements(key TEXT PRIMARY KEY, day TEXT NOT NULL, kind TEXT NOT NULL, category TEXT NOT NULL, cents INTEGER NOT NULL CHECK(cents > 0), state TEXT NOT NULL, data TEXT NOT NULL)',
      'CREATE INDEX confirmed_filter ON confirmed_movements(state, day, kind, category)',
      'CREATE INDEX confirmed_date ON confirmed_movements(day)',
      'CREATE INDEX confirmed_category ON confirmed_movements(category)',
      'CREATE INDEX confirmed_type ON confirmed_movements(kind)',
      'CREATE TABLE outbox(seq INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT UNIQUE NOT NULL, entity TEXT NOT NULL, kind TEXT NOT NULL, payload TEXT NOT NULL, base TEXT, depends TEXT, state TEXT NOT NULL, attempts INTEGER NOT NULL DEFAULT 0, due INTEGER NOT NULL DEFAULT 0, error TEXT, created TEXT NOT NULL)',
      'CREATE INDEX outbox_entity ON outbox(entity, seq)',
      'CREATE INDEX outbox_retry ON outbox(state, due, seq)',
      'CREATE TABLE sync_conflicts(operation TEXT PRIMARY KEY, local TEXT NOT NULL, base TEXT, server TEXT, reason TEXT NOT NULL, created TEXT NOT NULL, resolution TEXT)',
      'CREATE TABLE cached_catalogs(key TEXT PRIMARY KEY, data TEXT NOT NULL)',
      'CREATE TABLE sync_meta(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    ]) {
      await customStatement(sql);
    }
  }

  Future<void> _v2() => customStatement(
    'CREATE TABLE sync_lease(id INTEGER PRIMARY KEY CHECK(id=1), owner TEXT NOT NULL, expires INTEGER NOT NULL)',
  );

  Future<List<QueryRow>> _rows(String sql, [List<Variable> args = const []]) =>
      customSelect(sql, variables: args).get();

  Future<List<QueueItem>> queue() async => (await _rows(
    "SELECT * FROM outbox WHERE state != 'synced' ORDER BY seq",
  )).map(QueueItem.new).toList();

  Future<List<Movement>> confirmed() async =>
      (await _rows('SELECT * FROM confirmed_movements'))
          .map(
            (row) => Movement.fromJson({
              ...decodeMap(row.read('data')),
              'monto': decimalAmount(row.read<int>('cents')),
            }),
          )
          .toList();

  Future<Map<String, String>> metadata() async => {
    for (final row in await _rows('SELECT * FROM sync_meta'))
      row.read<String>('key'): row.read<String>('value'),
  };

  Future<void> meta(String key, String value) => customStatement(
    'INSERT OR REPLACE INTO sync_meta VALUES (?, ?)',
    [key, value],
  );

  Future<CacheView> view() => transaction(() async {
    final base = await confirmed();
    final operations = await queue();
    final projected = {for (final item in base) item.key: item};
    for (final operation in operations) {
      final current =
          projected[operation.entity] ??
          (operation.base == null ? null : Movement.fromJson(operation.base!));
      if (operation.kind == OperationKind.create) {
        projected[operation.entity] = Movement.fromJson(
          operation.payload,
        ).project({}, false, operation.state);
      } else if (current != null) {
        projected[operation.entity] = current.project(
          operation.payload,
          operation.kind == OperationKind.delete ||
              (operation.kind != OperationKind.restore && current.trash),
          operation.state,
        );
      }
    }
    final catalog = await _rows('SELECT data FROM cached_catalogs');
    final conflicts = await _rows(
      'SELECT * FROM sync_conflicts WHERE resolution IS NULL ORDER BY created',
    );
    return CacheView(
      base,
      projected.values.toList(),
      operations,
      conflicts.map(Conflict.new).toList(),
      Catalog(catalog.isEmpty ? {} : decodeMap(catalog.first.read('data'))),
      await metadata(),
    );
  });

  Future<void> put(Movement item) => customStatement(
    'INSERT OR REPLACE INTO confirmed_movements VALUES (?, ?, ?, ?, ?, ?, ?)',
    [
      item.key,
      item.day,
      item.kind,
      item.category,
      item.cents,
      item.trash ? 'papelera' : 'activo',
      jsonEncode(item.json),
    ],
  );

  Future<void> applySnapshot(Json data, String owner) => transaction(() async {
    await assertLease(owner);
    if (data['complete'] != true ||
        data['snapshot_id'] is! String ||
        data['fetched_at'] is! String ||
        data['schema_version'] is! String ||
        data['warnings'] is! List) {
      throw const FormatException('Foto incompleta');
    }
    final active = (data['movimientos'] as List)
        .map((m) => Movement.fromJson(m as Json))
        .toList();
    final trash = (data['papelera'] as List)
        .map((m) => Movement.fromJson(m as Json))
        .toList();
    final catalog = data['catalogos'] as Json;
    if (catalog['items'] is! List ||
        catalog['version'] is! String ||
        catalog['allow_free'] is! bool) {
      throw const FormatException('Catálogo incompleto');
    }
    final entries = [...active, ...trash];
    if (active.any((m) => m.trash) ||
        trash.any((m) => !m.trash || !m.editable) ||
        entries.any((m) => m.revision == null || m.category.isEmpty) ||
        entries.map((m) => m.key).toSet().length != entries.length) {
      throw const FormatException('Foto inválida');
    }
    await customStatement('DELETE FROM confirmed_movements');
    for (final item in entries) {
      await put(item);
    }
    await customStatement(
      'INSERT OR REPLACE INTO cached_catalogs VALUES (?, ?)',
      ['main', jsonEncode(catalog)],
    );
    for (final key in ['snapshot_id', 'fetched_at', 'schema_version']) {
      await meta(key, data[key] as String);
    }
    await meta('warnings', jsonEncode(data['warnings']));
  });

  Future<void> enqueue(OperationKind kind, Movement item, [Json? changes]) =>
      transaction(() async {
        final scope = (await metadata())['book_scope'];
        if (scope == null) {
          throw StateError('Conecta el libro antes de registrar movimientos.');
        }
        if (!item.editable) {
          throw StateError('Normaliza el identificador en Sheets.');
        }
        final existing = (await queue())
            .where((op) => op.entity == item.key)
            .toList();
        if (existing.any((op) => op.state == 'conflict')) {
          throw StateError('Resuelve primero el conflicto del movimiento.');
        }
        final payload =
            changes ??
            (kind == OperationKind.create ? item.json : <String, dynamic>{});
        await _insert(
          kind,
          item.key,
          scope,
          payload,
          kind == OperationKind.create ? null : item.json,
          existing.isEmpty ? null : existing.last.id,
        );
      });

  Future<void> _insert(
    OperationKind kind,
    String key,
    String bookScope,
    Json payload,
    Json? base,
    String? depends,
  ) => customStatement(
    "INSERT INTO outbox(id,entity,kind,book_scope,payload,base,depends,state,created) VALUES (?,?,?,?,?,?,?,'pending',?)",
    [
      _uuid.v4(),
      key,
      kind.name,
      bookScope,
      jsonEncode(payload),
      base == null ? null : jsonEncode(base),
      depends,
      DateTime.now().toUtc().toIso8601String(),
    ],
  );

  Future<bool> acquire(String owner) => transaction(() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await customStatement(
      'INSERT INTO sync_lease VALUES (1, ?, ?) ON CONFLICT(id) DO UPDATE SET owner=excluded.owner, expires=excluded.expires WHERE sync_lease.expires <= ?',
      [owner, now + 300000, now],
    );
    final rows = await _rows('SELECT owner FROM sync_lease WHERE id=1');
    return rows.single.read<String>('owner') == owner;
  });

  Future<void> assertLease(String owner) async {
    final rows = await _rows(
      'SELECT id FROM sync_lease WHERE owner=? AND expires>?',
      [Variable(owner), Variable(DateTime.now().millisecondsSinceEpoch)],
    );
    if (rows.isEmpty) {
      throw StateError('La sincronización perdió la reserva local.');
    }
  }

  Future<void> renew(String owner) => transaction(() async {
    await assertLease(owner);
    await customStatement('UPDATE sync_lease SET expires=? WHERE owner=?', [
      DateTime.now().millisecondsSinceEpoch + 300000,
      owner,
    ]);
  });

  Future<void> release(String owner) =>
      customStatement('DELETE FROM sync_lease WHERE owner=?', [owner]);

  Future<bool> sending(QueueItem item, String owner) => transaction(() async {
    await assertLease(owner);
    final rows = await _rows(
      "SELECT id FROM outbox WHERE id=? AND state IN ('pending','retry','sending')",
      [Variable(item.id)],
    );
    if (rows.isEmpty) return false;
    await customStatement(
      "UPDATE outbox SET state='sending',attempts=attempts+1 WHERE id=?",
      [item.id],
    );
    return true;
  });

  Future<void> confirm(
    QueueItem op,
    Movement item,
    String owner,
  ) => transaction(() async {
    await assertLease(owner);
    await put(item);
    await customStatement(
      "UPDATE outbox SET state='synced', error=NULL WHERE id=?",
      [op.id],
    );
    await customStatement(
      'UPDATE outbox SET depends=NULL,base=? WHERE depends=?',
      [jsonEncode(item.json), op.id],
    );
    await customStatement(
      "DELETE FROM outbox WHERE state='synced' AND seq NOT IN (SELECT seq FROM outbox WHERE state='synced' ORDER BY seq DESC LIMIT 100)",
    );
  });

  Future<void> fail(
    QueueItem op,
    String state,
    String code,
    int due,
    String owner, {
    Movement? server,
  }) => transaction(() async {
    await assertLease(owner);
    await customStatement(
      'UPDATE outbox SET state=?,error=?,due=?,uncertain=? WHERE id=?',
      [
        state,
        code,
        due,
        op.needsReconciliation || _ambiguous(code) ? 1 : 0,
        op.id,
      ],
    );
    if (state == 'conflict') {
      final local = op.kind == OperationKind.create
          ? op.payload
          : {
              ...(op.base ?? {}),
              ...op.payload,
              if (op.kind == OperationKind.delete) 'estado': 'papelera',
              if (op.kind == OperationKind.restore) 'estado': 'activo',
            };
      await customStatement(
        'INSERT OR REPLACE INTO sync_conflicts VALUES (?,?,?,?,?,?,NULL)',
        [
          op.id,
          jsonEncode(local),
          op.base == null ? null : jsonEncode(op.base),
          server == null ? null : jsonEncode(server.json),
          code,
          DateTime.now().toUtc().toIso8601String(),
        ],
      );
    }
  });

  Future<void> resume(String id) => customStatement(
    "UPDATE outbox SET state='retry',due=0,attempts=1 WHERE id=? AND state='attention' AND error != 'uncertain'",
    [id],
  );

  Future<void> discard(QueueItem op, {String resolution = 'discard'}) =>
      transaction(() async {
        final current = (await queue())
            .where((x) => x.entity == op.entity && x.sequence >= op.sequence)
            .toList();
        if (current.isEmpty ||
            current.any(
              (x) =>
                  x.state == 'sending' ||
                  (x.state == 'retry' && x.attempts > 0),
            )) {
          throw StateError(
            'Sincroniza o revisa el último envío antes de descartar.',
          );
        }
        await _discardChain(op, resolution);
      });

  Future<void> _discardChain(QueueItem op, String resolution) async {
    await customStatement(
      'UPDATE sync_conflicts SET resolution=? WHERE operation=?',
      [resolution, op.id],
    );
    await customStatement(
      "DELETE FROM outbox WHERE entity=? AND seq>=? AND state!='synced'",
      [op.entity, op.sequence],
    );
  }

  Future<void> resolve(QueueItem op, Conflict conflict, Movement desired) =>
      transaction(() async {
        final scope = op.bookScope;
        if (scope == null) {
          throw StateError('La operación no tiene alcance de libro.');
        }
        final current = (await queue()).where(
          (x) => x.id == op.id && x.state == 'conflict',
        );
        if (current.isEmpty) throw StateError('El conflicto ya fue resuelto.');
        final server = conflict.server == null
            ? null
            : Movement.fromJson(conflict.server!);
        if (server == null &&
            !{
              'revision_conflict',
              'manual_absence',
            }.contains(conflict.reason)) {
          throw StateError('Se requiere revisar el resultado en Sheets.');
        }
        await _discardChain(op, 'keep_local');
        if (server == null) {
          final key = _uuid.v4();
          await _insert(
            OperationKind.create,
            key,
            scope,
            {...desired.json, 'id': key, 'local_key': key, 'estado': 'activo'},
            null,
            null,
          );
        } else if (desired.trash != server.trash) {
          await _insert(
            desired.trash ? OperationKind.delete : OperationKind.restore,
            server.key,
            scope,
            {},
            server.json,
            null,
          );
        } else if (!server.trash) {
          await _insert(
            OperationKind.update,
            server.key,
            scope,
            desired.fields,
            server.json,
            null,
          );
        }
      });

  Future<void> clearCache() => transaction(() async {
    if ((await queue()).isNotEmpty ||
        (await _rows('SELECT id FROM sync_lease WHERE expires>?', [
          Variable(DateTime.now().millisecondsSinceEpoch),
        ])).isNotEmpty) {
      throw StateError(
        'Espera a que termine la sincronización y resuelve los pendientes.',
      );
    }
    await customStatement('DELETE FROM confirmed_movements');
    await customStatement('DELETE FROM cached_catalogs');
    await customStatement('DELETE FROM sync_meta');
    await customStatement('DELETE FROM sync_conflicts');
    await customStatement('DELETE FROM outbox');
  });
}
