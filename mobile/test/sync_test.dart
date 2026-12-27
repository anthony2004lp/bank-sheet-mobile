import 'dart:convert';
import 'dart:io';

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

  test('Connection.parse valida HTTPS, origen y clave', () {
    final key = 'synthetic-test-credential-with-32-bytes';
    expect(
      Connection.parse('https://bank-sheet-mobile.onrender.com/', key).url,
      productionOrigin,
    );
    expect(
      () => Connection.parse('http://bank-sheet-mobile.onrender.com', key),
      throwsFormatException,
    );
    expect(
      () => Connection.parse('https://example.com', key),
      throwsFormatException,
    );
    expect(
      () => Connection.parse('https://bank-sheet-mobile.onrender.com/api', key),
      throwsFormatException,
    );
    expect(
      () => Connection.parse('https://bank-sheet-mobile.onrender.com?x=1', key),
      throwsFormatException,
    );
    expect(
      () =>
          Connection.parse('https://user@bank-sheet-mobile.onrender.com', key),
      throwsFormatException,
    );
    expect(
      () => Connection.parse(productionOrigin, 'short'),
      throwsFormatException,
    );
    expect(
      () => Connection.parse(productionOrigin, key * 20),
      throwsFormatException,
    );
    expect(
      () =>
          Connection.parse(productionOrigin, 'clave con espacios ${'x' * 30}'),
      throwsFormatException,
    );
  });

  test('Los mensajes distinguen red, credencial y cada fallo de Google', () {
    final messages = [
      syncMessage('network'),
      syncMessage('invalid_key'),
      syncMessage('auth_unconfigured'),
      syncMessage('google_unconfigured'),
      syncMessage('google_credentials_invalid'),
      syncMessage('google_auth'),
      syncMessage('google_permission'),
      syncMessage('google_spreadsheet_not_found'),
      syncMessage('google_sheet_missing'),
      syncMessage('google_api_disabled'),
      syncMessage('google_read_error'),
      syncMessage('google_write_error'),
      syncMessage('writes_disabled'),
      syncMessage('schema_unprepared'),
      syncMessage('mutation_unconfirmed'),
    ];
    expect(messages.toSet(), hasLength(messages.length));
    expect(syncMessage('network'), contains('No se pudo conectar'));
    expect(
      syncMessage('google_permission'),
      isNot(contains('No se pudo conectar')),
    );
    expect(syncMessage('google_permission'), contains('permiso'));
    expect(syncMessage('google_access'), contains('permiso'));
    expect(syncMessage('invalid_key'), contains('clave de acceso'));
    expect(syncMessage('google_auth'), contains('autenticación'));
    expect(syncMessage('google_sheet_missing'), contains('pestaña'));
    expect(syncMessage('google_write_error'), contains('escritura'));
    expect(syncMessage('mutation_unconfirmed'), contains('Google Sheets'));
    expect(syncMessage('server_unavailable'), contains('servidor'));
    expect(syncMessage('unknown_future_code'), isNotEmpty);
  });

  test(
    'LedgerApi conserva códigos del backend y clasifica HTTP sin cuerpo',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <String>[];
      server.listen((request) async {
        requests.add(
          '${request.method} ${request.uri.path} '
          '${request.headers.value('x-api-key')}',
        );
        final response = request.response;
        switch (request.uri.path) {
          case '/api/v1/status':
            response.statusCode = 503;
            response.headers.contentType = ContentType.json;
            response.write(
              jsonEncode({
                'error': {
                  'code': 'google_permission',
                  'message': 'sin permiso',
                },
              }),
            );
          case '/api/v1/movimientos/1':
            response.statusCode = 401;
            response.headers.contentType = ContentType.json;
            response.write(
              jsonEncode({
                'error': {'code': 'invalid_key', 'message': 'clave'},
              }),
            );
          case '/api/v1/sync/snapshot':
            response.statusCode = 500;
          default:
            response.statusCode = 404;
        }
        await response.close();
      });
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previous);
      final api = LedgerApi(
        Connection(
          'http://127.0.0.1:${server.port}',
          'synthetic-test-credential-with-32-bytes',
        ),
      );
      addTearDown(api.close);
      await expectLater(
        api.status(),
        throwsA(
          isA<RemoteFailure>()
              .having((e) => e.code, 'code', 'google_permission')
              .having((e) => e.transient, 'transient', false),
        ),
      );
      await expectLater(
        api.call('GET', '/movimientos/1'),
        throwsA(
          isA<RemoteFailure>()
              .having((e) => e.code, 'code', 'invalid_key')
              .having((e) => e.status, 'status', 401),
        ),
      );
      await expectLater(
        api.snapshot(),
        throwsA(
          isA<RemoteFailure>()
              .having((e) => e.code, 'code', 'server_unavailable')
              .having((e) => e.transient, 'transient', true),
        ),
      );
      await expectLater(
        api.call('GET', '/desconocido'),
        throwsA(
          isA<RemoteFailure>().having(
            (e) => e.code,
            'code',
            'backend_not_found',
          ),
        ),
      );
      expect(
        requests,
        everyElement(endsWith('synthetic-test-credential-with-32-bytes')),
      );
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

  test(
    'Una operación conserva su libro y no cruza al servidor nuevo',
    () async {
      final store = LocalStore(NativeDatabase.memory());
      addTearDown(store.close);
      await store.meta('book_scope', 'original');
      await store.enqueue(OperationKind.create, fixture.item);
      final queued = (await store.queue()).single;
      expect(queued.bookScope, 'original');

      await store.meta('book_scope', 'test');
      final api = FakeApi(scope: 'test');
      final sync = SyncCoordinator(
        store,
        FakeCredentials(),
        connect: (_) => api,
      );
      expect(await sync.run(), 'different_book');
      expect(api.operations, isEmpty);
      final protected = (await store.queue()).single;
      expect(protected.id, queued.id);
      expect(protected.bookScope, 'original');
      expect(protected.state, 'attention');
      expect(protected.error, 'different_book');
    },
  );
}
