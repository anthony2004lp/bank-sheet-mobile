import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import 'movement.dart';
import 'store.dart';

class Connection {
  Connection(this.url, this.key);
  final String url, key;

  factory Connection.parse(String raw, String key) {
    final uri = Uri.tryParse(raw.trim());
    final host = uri?.host ?? '';
    final private =
        host == 'localhost' ||
        host == '::1' ||
        RegExp(
              r'^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)',
            ).hasMatch(host) &&
            InternetAddress.tryParse(host) != null;
    if (uri == null ||
        host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        !{'', '/'}.contains(uri.path) ||
        (uri.scheme != 'https' &&
            !(kDebugMode && private && uri.scheme == 'http'))) {
      throw const FormatException(
        'Ingresa la URL HTTPS del servidor, sin ruta.',
      );
    }
    final trimmed = key.trim();
    if (trimmed.length < 32 ||
        trimmed.length > 512 ||
        !RegExp(r'^[!-~]+$').hasMatch(trimmed)) {
      throw const FormatException('Ingresa una clave de acceso válida.');
    }
    return Connection(uri.origin, trimmed);
  }
}

class CredentialsStore {
  const CredentialsStore();
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  Future<Connection?> read() async {
    final value = await _storage.read(key: 'connection');
    if (value == null) return null;
    final data = decodeMap(value);
    return Connection.parse(data['url'] as String, data['key'] as String);
  }

  Future<void> save(Connection connection) => _storage.write(
    key: 'connection',
    value: jsonEncode({'url': connection.url, 'key': connection.key}),
  );

  Future<bool> isActive() async =>
      await _storage.read(key: 'connection_active') != 'false';

  Future<void> setActive(bool active) =>
      _storage.write(key: 'connection_active', value: '$active');

  Future<void> delete() => _storage.delete(key: 'connection');
}

class RemoteFailure implements Exception {
  const RemoteFailure(this.code, this.status, this.retry, this.transient);
  final String code;
  final int? status, retry;
  final bool transient;
}

String syncMessage(String? code) => switch (code) {
  null => 'Sin conexión comprobada',
  'ok' => 'Servidor disponible en la última sincronización',
  'network' || 'google_unavailable' =>
    'No se pudo conectar con el servidor. Revisa tu conexión a internet e inténtalo de nuevo.',
  'request_failed' => 'El servidor devolvió un error inesperado.',
  'http_error' => 'La operación no está disponible en el servidor.',
  'local_error' => 'No se pudo completar la sincronización. Inténtalo de nuevo.',
  'invalid_snapshot' => 'La respuesta del servidor no tiene el formato esperado.',
  'invalid_key' || 'auth_unconfigured' => 'Revisa la credencial en Ajustes.',
  'google_quota' || 'rate_limit' => 'Límite temporal de solicitudes.',
  'google_access' ||
  'google_unconfigured' => 'Revisa el acceso del servidor a Google Sheets.',
  'schema_unprepared' => 'Revisa el esquema y el mapeo en Google Sheets.',
  'writes_disabled' => 'El servidor todavía no permite escrituras.',
  'trash_disabled' => 'La papelera requiere una estrategia aprobada.',
  'maintenance_disabled' => 'El mantenimiento está desactivado en el servidor.',
  'invalid_category' => 'Revisa la categoría en el catálogo de Google Sheets.',
  'revision_conflict' ||
  'manual_absence' ||
  'state_conflict' => 'La versión de Google Sheets cambió.',
  'manual_change' => 'El libro cambió mientras se revisaba. Intenta de nuevo.',
  'uncertain' ||
  'mutation_unconfirmed' ||
  'duplicate_id' ||
  'restore_slot_used' =>
    'Revisa el resultado en Google Sheets antes de continuar.',
  'different_book' =>
    'El servidor apunta a otro libro. Conserva los pendientes y revisa la configuración.',
  'invalid_snapshot' ||
  'snapshot_limit' => 'Se conservó la última foto completa. Revisa el origen.',
  'configuration' => 'Configura la conexión en Ajustes.',
  'sync_busy' => 'Hay otra sincronización en curso.',
  _ => 'Se requiere revisar la operación o la configuración.',
};

class LedgerApi {
  LedgerApi(Connection connection)
    : _client = Dio(
        BaseOptions(
          baseUrl: '${connection.url}/api/v1',
          headers: {'X-API-Key': connection.key},
          connectTimeout: const Duration(seconds: 20),
          sendTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 80),
          followRedirects: false,
        ),
      );

  final Dio _client;
  void close() => _client.close(force: true);
  void bindBook(String scope) => _client.options.headers['X-BSM-Book'] = scope;

  Future<Json> call(
    String method,
    String path, {
    Json? data,
    Json? headers,
  }) async {
    try {
      final reply = await _client.request<Json>(
        path,
        data: data,
        options: Options(method: method, headers: headers),
      );
      return reply.data ?? (throw const FormatException('Respuesta vacía'));
    } on DioException catch (error) {
      final response = error.response;
      final status = response?.statusCode;
      final body = response?.data;
      final code = body is Map && body['error'] is Map
          ? body['error']['code']
          : null;
      final retryHeader = response?.headers.value('retry-after');
      int? retry = int.tryParse(retryHeader ?? '');
      if (retry == null && retryHeader != null) {
        try {
          retry = HttpDate.parse(
            retryHeader,
          ).difference(DateTime.now()).inSeconds;
        } on FormatException {
          retry = null;
        }
      }
      throw RemoteFailure(
        code is String
            ? code
            : status == null
            ? 'network'
            : 'request_failed',
        status,
        retry,
        status == null ||
            {429, 502, 503, 504}.contains(status) &&
                (code == null ||
                    {
                      'google_unavailable',
                      'google_quota',
                      'rate_limit',
                      'mutation_unconfirmed',
                    }.contains(code)),
      );
    }
  }

  Future<Json> status() => call('GET', '/status');
  Future<Json> snapshot() => call('GET', '/sync/snapshot');

  Future<Movement> send(QueueItem op) async {
    final base = '/movimientos/${op.entity}';
    final Json headers = {
      if (op.needsReconciliation) 'X-BSM-Reconcile': 'true',
    };
    final Json payload = {
      'expected_revision': op.revision,
      'operation_id': op.id,
    };
    final reply = switch (op.kind) {
      OperationKind.create => await call(
        'POST',
        '/movimientos',
        headers: headers,
        data: {
          for (final key in [
            'fecha',
            'tipo',
            'categoria',
            'monto',
            'descripcion',
          ])
            key: op.payload[key],
          'id': op.entity,
          'operation_id': op.id,
        },
      ),
      OperationKind.update => await call(
        'PATCH',
        base,
        headers: headers,
        data: {...op.payload, ...payload},
      ),
      OperationKind.delete => await call(
        'DELETE',
        base,
        headers: {
          ...headers,
          'If-Match': op.revision,
          'Idempotency-Key': op.id,
        },
      ),
      OperationKind.restore => await call(
        'POST',
        '/papelera/${op.entity}/restaurar',
        headers: headers,
        data: payload,
      ),
    };
    final item = Movement.fromJson(reply['movimiento'] as Json);
    if (reply['ok'] != true ||
        reply['operation_id'] != op.id ||
        item.key != op.entity ||
        item.revision == null ||
        reply['revision'] != item.revision ||
        item.trash != (op.kind == OperationKind.delete)) {
      throw const RemoteFailure('uncertain', 409, null, false);
    }
    return item;
  }
}

class SyncCoordinator {
  SyncCoordinator(
    this.store,
    this.credentials, {
    LedgerApi Function(Connection)? connect,
  }) : _connect = connect ?? LedgerApi.new;
  final LocalStore store;
  final CredentialsStore credentials;
  final LedgerApi Function(Connection) _connect;
  final _random = Random();

  Future<String> run({VoidCallback? onChange, bool normalize = false}) async {
    final owner = const Uuid().v4();
    if (!await store.acquire(owner)) return 'sync_busy';
    LedgerApi? api;
    var result = 'ok';
    var backoffLimit = 1800;
    try {
      final connection = await credentials.read();
      if (connection == null) return 'configuration';
      final meta = await store.metadata();
      backoffLimit =
          (int.tryParse(meta['max_sync_backoff_seconds'] ?? '') ?? 1800)
              .clamp(60, 3600)
              .toInt();
      final retryAfter = int.tryParse(meta['remote_retry_at'] ?? '') ?? 0;
      if (connection.url == meta['remote_retry_url'] &&
          retryAfter > DateTime.now().millisecondsSinceEpoch) {
        return meta['remote_retry_code'] ?? 'network';
      }
      api = _connect(connection);
      final status = await api.status();
      final scope = status['book_scope'];
      if (status['ready'] != true || scope is! String || scope.isEmpty) {
        throw const FormatException('Servidor no preparado');
      }
      if (meta['book_scope'] != null && meta['book_scope'] != scope) {
        return 'different_book';
      }
      api.bindBook(scope);
      final maxAttempts = (int.tryParse('${status['max_sync_attempts']}') ?? 8)
          .clamp(1, 15);
      backoffLimit =
          (int.tryParse('${status['max_sync_backoff_seconds']}') ?? 1800)
              .clamp(60, 3600)
              .toInt();
      await store.meta('book_scope', scope);
      await store.meta('max_sync_backoff_seconds', '$backoffLimit');
      await store.meta(
        'maintenance_enabled',
        '${status['maintenance_enabled'] == true}',
      );
      await store.meta(
        'max_description',
        '${status['max_description'] ?? 500}',
      );
      if (normalize) {
        await store.renew(owner);
        await api.call('POST', '/sync/normalizar-ids');
      }
      await _refresh(api, owner);
      await store.meta('remote_failures', '0');
      await store.meta('remote_retry_at', '0');
      onChange?.call();
      if (normalize) return 'ok';
      final seen = <String>{};
      final initialQueue = await store.queue();
      for (final initial in initialQueue) {
        if (seen.contains(initial.entity)) continue;
        final current = (await store.queue())
            .where((item) => item.id == initial.id)
            .firstOrNull;
        if (current == null) continue;
        if (current.depends != null ||
            !{'pending', 'retry', 'sending'}.contains(current.state) ||
            (current.state == 'retry' &&
                current.due > DateTime.now().millisecondsSinceEpoch)) {
          seen.add(current.entity);
          continue;
        }
        await store.renew(owner);
        if (!await store.sending(current, owner)) continue;
        try {
          final item = await api.send(current);
          await store.confirm(current, item, owner);
        } on RemoteFailure catch (error) {
          result = error.code;
          if (error.code == 'different_book') {
            await store.fail(current, 'attention', error.code, 0, owner);
            break;
          }
          if (error.status == 409) {
            Movement? server;
            var code = error.code;
            try {
              await _refresh(api, owner);
              server = (await store.confirmed())
                  .where((m) => m.key == current.entity)
                  .firstOrNull;
            } catch (_) {
              code = 'uncertain';
            }
            await store.fail(
              current,
              'conflict',
              code,
              0,
              owner,
              server: server,
            );
          } else if (error.transient) {
            final retry = _next(current.attempts, error.retry, backoffLimit);
            await store.fail(
              current,
              current.attempts + 1 >= maxAttempts ? 'attention' : 'retry',
              error.code,
              retry,
              owner,
            );
            await _defer(connection.url, error.code, retry);
          } else {
            await store.fail(current, 'attention', error.code, 0, owner);
          }
          seen.add(current.entity);
          if (error.transient ||
              error.status == 401 ||
              error.code == 'schema_unprepared') {
            break;
          }
        } on FormatException {
          await store.fail(current, 'conflict', 'uncertain', 0, owner);
          seen.add(current.entity);
          result = 'uncertain';
        }
        onChange?.call();
      }
      if (result == 'ok' && initialQueue.isNotEmpty) await _refresh(api, owner);
      return result;
    } on RemoteFailure catch (error) {
      if (error.transient) {
        final saved = await credentials.read();
        if (saved != null) {
          final meta = await store.metadata();
          final attempts = int.tryParse(meta['remote_failures'] ?? '') ?? 0;
          await store.meta('remote_failures', '${attempts + 1}');
          await _defer(
            saved.url,
            error.code,
            _next(attempts, error.retry, backoffLimit),
          );
        }
      }
      return result = error.code;
    } on FormatException {
      return result = 'invalid_snapshot';
    } catch (_) {
      return result = 'local_error';
    } finally {
      api?.close();
      try {
        await store.release(owner);
      } finally {
        onChange?.call();
      }
    }
  }

  Future<void> _refresh(LedgerApi api, String owner) async {
    await store.renew(owner);
    final snapshot = await api.snapshot();
    if (snapshot['book_scope'] != (await store.metadata())['book_scope']) {
      throw const RemoteFailure('different_book', 409, null, false);
    }
    await store.applySnapshot(snapshot, owner);
  }

  Future<void> _defer(String url, String code, int retryAt) =>
      store.transaction(() async {
        await store.meta('remote_retry_at', '$retryAt');
        await store.meta('remote_retry_url', url);
        await store.meta('remote_retry_code', code);
      });

  int _next(int attempts, int? retry, int limit) {
    final capped = min(
      limit,
      60 * (1 << min(attempts, 5)) + _random.nextInt(20),
    );
    final seconds = max(capped, retry ?? 0);
    return DateTime.now().millisecondsSinceEpoch + seconds * 1000;
  }
}
