import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/controller.dart';
import 'core/sync.dart';
import 'features/overview.dart';
import 'features/movements.dart';
import 'features/settings.dart';
import 'theme/app_theme.dart';
import 'widgets/fintech_widgets.dart';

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
      if (ledger.automatic && ledger.connected) {
        unawaited(ledger.sync());
      }
      unawaited(ledger.reload());
    }
  }

  @override
  Widget build(BuildContext context) {
    final ledger = ref.watch(controllerProvider);
    return MaterialApp(
      title: 'BankSheetMobile',
      debugShowCheckedModeBanner: false,
      locale: const Locale('es', 'PE'),
      supportedLocales: const [Locale('es', 'PE')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ledger.theme,
      home: ledger.initialized ? const LedgerHome() : const LoadingView(),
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
    final palette = AppPalette.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (setup) {
      return const Scaffold(
        appBar: null,
        body: SafeArea(child: SettingsPage(setup: true)),
      );
    }
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: _tab == 0
            ? Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          palette.heroGradientStart,
                          palette.primaryAccent,
                        ],
                      ),
                    ),
                    child: const Icon(
                      Icons.account_balance_rounded,
                      color: Colors.white,
                      size: 16,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      _titles[_tab],
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              )
            : Text(_titles[_tab]),
        actions: [
          IconButton(
            tooltip: isDark ? 'Cambiar a tema claro' : 'Cambiar a tema oscuro',
            icon: Icon(
              isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
            ),
            onPressed: () =>
                ledger.preference('theme', isDark ? 'light' : 'dark'),
          ),
          if (_tab != 3)
            IconButton(
              tooltip: ledger.hidden ? 'Mostrar importes' : 'Ocultar importes',
              icon: Icon(
                ledger.hidden
                    ? Icons.visibility_off_rounded
                    : Icons.visibility_rounded,
              ),
              onPressed: () =>
                  ledger.preference('hide_amounts', '${!ledger.hidden}'),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: IconButton(
              tooltip: 'Sincronización',
              icon: Icon(
                ledger.syncing
                    ? Icons.sync_rounded
                    : ledger.status == 'ok'
                    ? Icons.cloud_done_rounded
                    : Icons.cloud_outlined,
                color: ledger.syncing
                    ? palette.primaryAccent
                    : ledger.status == 'ok'
                    ? palette.income
                    : null,
              ),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SyncPage()),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (ledger.syncing) const LinearProgressIndicator(minHeight: 2.5),
          if (ledger.loadingError != null)
            FintechErrorBanner(
              message: ledger.loadingError!,
              onRetry: ledger.reload,
            ),
          if (ledger.connected &&
              !ledger.syncing &&
              ledger.status != null &&
              ledger.status != 'ok')
            FintechErrorBanner(
              message: syncMessage(ledger.status),
              onRetry: () => unawaited(ledger.sync()),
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
          ? FintechFab(
              tooltip: 'Añadir movimiento',
              onPressed: () => editMovement(context),
              icon: Icons.add_rounded,
            )
          : null,
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: palette.border)),
        ),
        child: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (index) => setState(() => _tab = index),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.dashboard_outlined),
              selectedIcon: Icon(Icons.dashboard_rounded),
              label: 'Inicio',
            ),
            NavigationDestination(
              icon: Icon(Icons.receipt_long_outlined),
              selectedIcon: Icon(Icons.receipt_long_rounded),
              label: 'Movimientos',
            ),
            NavigationDestination(
              icon: Icon(Icons.bar_chart_outlined),
              selectedIcon: Icon(Icons.bar_chart_rounded),
              label: 'Estadísticas',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings_rounded),
              label: 'Ajustes',
            ),
          ],
        ),
      ),
    );
  }
}
