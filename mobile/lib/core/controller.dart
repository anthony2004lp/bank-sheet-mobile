import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'movement.dart';
import 'store.dart';
import 'sync.dart';

final storeProvider = Provider<LocalStore>((ref) {
  final store = LocalStore.open();
  ref.onDispose(() => unawaited(store.close()));
  return store;
});

final controllerProvider = ChangeNotifierProvider<LedgerController>((ref) {
  return LedgerController(ref.watch(storeProvider), const CredentialsStore());
});

class LedgerController extends ChangeNotifier {
  LedgerController(this.store, this.credentials)
    : coordinator = SyncCoordinator(store, credentials);
  final LocalStore store;
  final CredentialsStore credentials;
  final SyncCoordinator coordinator;
  CacheView? cache;
  Connection? connection;
  String? status, loadingError;
  bool syncing = false;
  bool initialized = false;
  bool _disposed = false;
  Timer? _timer;
  StreamSubscription<List<ConnectivityResult>>? _connectivity;

  ThemeMode get theme =>
      ThemeMode.values
          .where((t) => t.name == cache?.meta['theme'])
          .firstOrNull ??
      ThemeMode.system;
  bool get automatic => cache?.meta['automatic'] != 'false';
  bool get hidden => cache?.meta['hide_amounts'] == 'true';
  String amount(int cents) => hidden ? 'S/ ••••' : money(cents);

  Future<void> start() async {
    try {
      await reload();
      connection = await credentials.read();
    } catch (_) {
      status = 'configuration';
    } finally {
      initialized = true;
      _notify();
    }
    _connectivity = Connectivity().onConnectivityChanged.listen((results) {
      if (automatic && results.any((r) => r != ConnectivityResult.none)) {
        unawaited(sync());
      }
    }, onError: (Object _) {});
    _timer = Timer.periodic(const Duration(seconds: 90), (_) {
      if (automatic &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(sync());
      }
    });
    if (automatic && connection != null) unawaited(sync());
  }

  Future<void> reload() async {
    try {
      cache = await store.view();
      loadingError = null;
    } catch (_) {
      loadingError = 'No se pudo leer el almacenamiento del dispositivo.';
    }
    _notify();
  }

  Future<String> sync({bool normalize = false}) async {
    if (syncing) return 'sync_busy';
    syncing = true;
    _notify();
    try {
      return status = await coordinator.run(
        onChange: () => unawaited(reload()),
        normalize: normalize,
      );
    } catch (_) {
      return status = 'local_error';
    } finally {
      syncing = false;
      await reload();
    }
  }

  Future<void> configure(String url, String key) async {
    final sameUrl =
        connection != null &&
        connection!.url == url.trim().replaceFirst(RegExp(r'/$'), '');
    final next = Connection.parse(
      url,
      key.trim().isEmpty && sameUrl ? connection!.key : key,
    );
    await credentials.save(next);
    connection = next;
    status = null;
    _notify();
    unawaited(sync());
  }

  Future<void> preference(String key, String value) async {
    await store.meta(key, value);
    await reload();
    if (key == 'automatic' && value == 'true') unawaited(sync());
  }

  Future<void> queue(OperationKind kind, Movement item, [Json? changes]) async {
    await store.enqueue(kind, item, changes);
    await reload();
    if (automatic) unawaited(sync());
  }

  Future<void> retry(QueueItem operation) async {
    await store.resume(operation.id);
    await reload();
    unawaited(sync());
  }

  Future<void> discard(QueueItem operation) async {
    await store.discard(operation);
    await reload();
  }

  Future<void> resolve(
    QueueItem operation,
    Conflict conflict,
    Movement desired,
  ) async {
    await store.resolve(operation, conflict, desired);
    await reload();
    if (automatic) unawaited(sync());
  }

  Future<void> clear() async {
    await store.clearCache();
    status = null;
    await reload();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    unawaited(_connectivity?.cancel());
    super.dispose();
  }
}
