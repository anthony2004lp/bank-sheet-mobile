import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/controller.dart';
import 'features/overview.dart';
import 'features/movements.dart';
import 'features/settings.dart';

class BankSheetApp extends ConsumerStatefulWidget {
  const BankSheetApp({super.key});

  @override
  ConsumerState<BankSheetApp> createState() => _BankSheetAppState();
}

class _BankSheetAppState extends ConsumerState<BankSheetApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(controllerProvider).start());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final ledger = ref.read(controllerProvider);
      if (ledger.automatic && ledger.connection != null) {
        unawaited(ledger.sync());
      }
      unawaited(ledger.reload());
    }
  }

  @override
  Widget build(BuildContext context) {
    final ledger = ref.watch(controllerProvider);
    ThemeData theme(Brightness brightness) => ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff166753),
        brightness: brightness,
      ),
      useMaterial3: true,
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
      ),
    );
    return MaterialApp(
      title: 'BankSheetMobile',
      locale: const Locale('es', 'PE'),
      supportedLocales: const [Locale('es', 'PE')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      themeMode: ledger.theme,
      home: ledger.initialized
          ? const LedgerHome()
          : const Scaffold(body: Center(child: CircularProgressIndicator())),
    );
  }
}

class LedgerHome extends ConsumerStatefulWidget {
  const LedgerHome({super.key});

  @override
  ConsumerState<LedgerHome> createState() => _LedgerHomeState();
}

class _LedgerHomeState extends ConsumerState<LedgerHome> {
  int _tab = 0;
  static const _titles = ['Inicio', 'Movimientos', 'Estadísticas', 'Ajustes'];

  @override
  Widget build(BuildContext context) {
    final ledger = ref.watch(controllerProvider);
    final setup = ledger.connection == null && ledger.cache?.loaded != true;
    if (setup) {
      return const Scaffold(
        appBar: null,
        body: SafeArea(child: SettingsPage(setup: true)),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(_titles[_tab]),
        actions: [
          if (_tab != 3)
            IconButton(
              tooltip: ledger.hidden ? 'Mostrar importes' : 'Ocultar importes',
              icon: Icon(
                ledger.hidden
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              onPressed: () =>
                  ledger.preference('hide_amounts', '${!ledger.hidden}'),
            ),
          IconButton(
            tooltip: 'Sincronización',
            icon: Icon(ledger.syncing ? Icons.sync : Icons.cloud_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SyncPage()),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (ledger.syncing) const LinearProgressIndicator(),
          if (ledger.loadingError != null)
            ListTile(
              leading: const Icon(Icons.error_outline),
              title: Text(ledger.loadingError!),
              trailing: TextButton(
                onPressed: ledger.reload,
                child: const Text('Reintentar'),
              ),
            ),
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: const [
                DashboardPage(),
                MovementsPage(),
                StatisticsPage(),
                SettingsPage(),
              ],
            ),
          ),
        ],
      ),
      floatingActionButton: _tab <= 1 && ledger.cache?.loaded == true
          ? FloatingActionButton(
              tooltip: 'Añadir movimiento',
              onPressed: () => editMovement(context),
              child: const Icon(Icons.add),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) => setState(() => _tab = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            label: 'Inicio',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            label: 'Movimientos',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            label: 'Estadísticas',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            label: 'Ajustes',
          ),
        ],
      ),
    );
  }
}
