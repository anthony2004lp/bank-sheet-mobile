import 'dart:io';

import 'package:banksheetmobile/core/movement.dart';
import 'package:banksheetmobile/core/store.dart';
import 'package:drift/drift.dart' show MigrationStrategy;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

class V3Store extends LocalStore {
  V3Store(super.executor);

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement(
        'CREATE TABLE outbox(seq INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT UNIQUE NOT NULL, entity TEXT NOT NULL, kind TEXT NOT NULL, payload TEXT NOT NULL, base TEXT, depends TEXT, state TEXT NOT NULL, attempts INTEGER NOT NULL DEFAULT 0, due INTEGER NOT NULL DEFAULT 0, error TEXT, created TEXT NOT NULL, uncertain INTEGER NOT NULL DEFAULT 0)',
      );
      await customStatement(
        'CREATE TABLE sync_meta(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
      );
    },
  );
}

const item = Movement(
  key: 'de24656c-e391-4b49-b78d-b76bf1ea2fac',
  day: '2026-02-04',
  kind: 'Salida',
  category: 'Material',
  cents: 210,
  description: 'Práctica',
  revision: 'sample-revision',
);

Json snapshot({bool complete = true}) => {
  'complete': complete,
  'snapshot_id': 'photo',
  'fetched_at': '2026-02-04T12:00:00Z',
  'schema_version': 'scheme',
  'warnings': [],
  'movimientos': [item.json],
  'papelera': [],
  'catalogos': {'items': [], 'version': 'fixture', 'allow_free': true},
};

void main() {
  test('Importes en céntimos y validación de precisión', () {
    expect(parseAmount('0,10') + parseAmount('0.20'), 30);
    expect(() => parseAmount('0.123'), throwsFormatException);
    expect(() => parseAmount('-5'), throwsFormatException);
    expect(() => parseAmount('0'), throwsFormatException);
  });

  test('La foto incompleta conserva la foto anterior y la cola', () async {
    final store = LocalStore(NativeDatabase.memory());
    addTearDown(store.close);
    expect(await store.acquire('owner'), isTrue);
    expect(await store.acquire('other'), isFalse);
    await store.meta('book_scope', 'fixture');
    await store.applySnapshot(snapshot(), 'owner');
    await store.enqueue(OperationKind.delete, item);
    await expectLater(
      store.applySnapshot(snapshot(complete: false), 'owner'),
      throwsFormatException,
    );
    final view = await store.view();
    expect(view.confirmed.single.trash, isFalse);
    expect(view.projected.single.trash, isTrue);
    expect(view.queue.single.kind, OperationKind.delete);
  });

  test('Retiene ENVIANDO y el mismo UUID tras reabrir', () async {
    final directory = await Directory.systemTemp.createTemp('bsm-sqlite');
    addTearDown(() => directory.delete(recursive: true));
    final database = File('${directory.path}/bsm.sqlite');
    final first = LocalStore(NativeDatabase(database));
    await first.meta('book_scope', 'fixture');
    await first.enqueue(OperationKind.create, item);
    final queued = (await first.queue()).single;
    await first.acquire('before');
    await first.sending(queued, 'before');
    await first.release('before');
    await first.close();
    final second = LocalStore(NativeDatabase(database));
    addTearDown(second.close);
    final resumed = (await second.queue()).single;
    expect(resumed.id, queued.id);
    expect(resumed.state, 'sending');
    expect(resumed.attempts, 1);
    expect((await second.view()).projected.single.cents, 210);
  });

  test(
    'La revisión de una operación confirmada alimenta al dependiente',
    () async {
      final store = LocalStore(NativeDatabase.memory());
      addTearDown(store.close);
      await store.meta('book_scope', 'fixture');
      await store.enqueue(OperationKind.create, item);
      await store.enqueue(OperationKind.update, item, {
        'descripcion': 'Otro texto',
      });
      final first = (await store.queue()).first;
      await store.acquire('owner');
      await store.confirm(first, item, 'owner');
      final remaining = (await store.queue()).single;
      expect(remaining.depends, isNull);
      expect(remaining.revision, item.revision);
      expect((await store.view()).projected.single.description, 'Otro texto');
    },
  );

  test('Una operación nueva conserva el alcance de libro', () async {
    final store = LocalStore(NativeDatabase.memory());
    addTearDown(store.close);
    await store.meta('book_scope', 'fixture');
    await store.enqueue(OperationKind.create, item);
    final queued = (await store.queue()).single;
    expect(queued.bookScope, 'fixture');
    expect(queued.id, isNotEmpty);
    expect(queued.revision, isNull);
  });

  test('La migración conserva el alcance de operaciones v3', () async {
    final directory = await Directory.systemTemp.createTemp('bsm-migration');
    addTearDown(() => directory.delete(recursive: true));
    final database = File('${directory.path}/bsm.sqlite');
    final v3 = V3Store(NativeDatabase(database));
    await v3.meta('book_scope', 'original');
    await v3.customStatement(
      "INSERT INTO outbox(id,entity,kind,payload,state,created) VALUES ('operation','entity','create','{}','pending','2026-01-01T00:00:00Z')",
    );
    await v3.close();

    final store = LocalStore(NativeDatabase(database));
    addTearDown(store.close);
    final queued = (await store.queue()).single;
    expect(queued.id, 'operation');
    expect(queued.bookScope, 'original');
  });
}
