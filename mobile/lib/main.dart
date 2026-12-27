import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workmanager/workmanager.dart';

import 'app.dart';
import 'core/store.dart';
import 'core/sync.dart';

@pragma('vm:entry-point')
void backgroundDispatcher() {
  Workmanager().executeTask((task, input) async {
    final store = LocalStore.open();
    try {
      const credentials = CredentialsStore();
      final meta = await store.metadata();
      if (meta['automatic'] != 'false' &&
          await credentials.isActive() &&
          await credentials.read() != null) {
        await SyncCoordinator(store, credentials).run();
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      await store.close();
    }
  });
}

Future<void> scheduleBackground() async {
  if (!Platform.isAndroid) return;
  try {
    await Workmanager().initialize(backgroundDispatcher);
    await Workmanager().registerPeriodicTask(
      'banksheet-refresh',
      'refresh',
      frequency: const Duration(minutes: 30),
      constraints: Constraints(networkType: NetworkType.connected),
    );
  } catch (_) {
    // Foreground synchronization continues when Android cannot schedule work.
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: BankSheetApp()));
  unawaited(scheduleBackground());
}
