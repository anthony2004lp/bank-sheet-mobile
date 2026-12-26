import 'package:banksheetmobile/core/movement.dart';
import 'package:banksheetmobile/core/store.dart';
import 'package:banksheetmobile/core/sync.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'store_test.dart' as fixture;

class FakeCredentials extends CredentialsStore {
  @override
  Future<Connection?> read() async => Connection(
    'https://fixture.invalid',
    'synthetic-test-credential-with-32-bytes',
  );
}

class FakeApi implements LedgerApi {
  FakeApi({this.dropFirst = false, this.scope = 'fixture'});
  final bool dropFirst;
  final String scope;
  final operations = <String>[];
  Movement? remote;
  String? binding;

  @override
  void bindBook(String identification) => binding = identification;

  @override
  Future<Json> status() async => {'ready': true, 'book_scope': scope};

  @override
  Future<Json> snapshot() async => {
    ...fixture.snapshot(),
    'book_scope': scope,
    'movimientos': [if (remote != null) remote!.json],
  };

  @override
  Future<Movement> send(QueueItem item) async {
    operations.add(item.id);
    remote ??= fixture.item;
    if (dropFirst && operations.length == 1) {
      throw const RemoteFailure('network', null, null, true);
    }
    return remote!;
  }

  @override
  Future<Json> call(
    String method,
    String path, {
    Json? data,
    Json? headers,
  }) async => throw UnsupportedError('Fixture sin red para esta operación');

  @override
  void close() {}
}

void main() {
  test(
    'Un timeout tras aplicar conserva el UUID y evita un alta duplicada',
    () async {
      final store = LocalStore(NativeDatabase.memory());
      addTearDown(store.close);
      await store.meta('book_scope', 'fixture');
      await store.enqueue(OperationKind.create, fixture.item);
      final api = FakeApi(dropFirst: true);
      final sync = SyncCoordinator(
        store,
        FakeCredentials(),
        connect: (_) => api,
      );
      expect(await sync.run(), 'network');
      final queued = (await store.queue()).single;
      expect(queued.state, 'retry');
      expect((await store.view()).projected.single.key, fixture.item.key);
      await store.customStatement('UPDATE outbox SET due=0');
      await store.meta('remote_retry_at', '0');
      expect(await sync.run(), 'ok');
      expect(api.operations, [queued.id, queued.id]);
      expect(await store.queue(), isEmpty);
      expect((await store.confirmed()).single.key, fixture.item.key);
    },
  );

  test('Un cambio de libro conserva la foto y evita enviar la cola', () async {
    final store = LocalStore(NativeDatabase.memory());
    addTearDown(store.close);
    await store.meta('book_scope', 'fixture');
    await store.enqueue(OperationKind.create, fixture.item);
    final api = FakeApi(scope: 'other');
    final sync = SyncCoordinator(store, FakeCredentials(), connect: (_) => api);
    expect(await sync.run(), 'different_book');
    expect(api.operations, isEmpty);
    expect((await store.queue()).single.entity, fixture.item.key);
  });
}
