import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/controller.dart';
import '../core/movement.dart';
import '../core/store.dart';
import '../core/sync.dart';
import '../theme/app_theme.dart';
import '../widgets/fintech_widgets.dart';
import 'common.dart';
import 'movements.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key, this.setup = false});
  final bool setup;

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final _url = TextEditingController();
  final _key = TextEditingController();
  bool _saving = false;
  bool _disconnecting = false;
  bool _filled = false;

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ledger = ref.watch(controllerProvider);
    final cache = ledger.cache;
    final palette = AppPalette.of(context);
    final connected = ledger.connected;
    final saved = ledger.connection != null;
    final failed =
        connected &&
        !ledger.syncing &&
        ledger.status != null &&
        ledger.status != 'ok';
    if (!_filled && ledger.connection != null) {
      _url.text = ledger.connection!.url;
      _key.text = ledger.connection!.key;
      _filled = true;
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        if (widget.setup) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  palette.heroGradientStart,
                  palette.heroGradientMid,
                  palette.heroGradientEnd,
                ],
              ),
              boxShadow: [
                BoxShadow(
                  color: palette.heroShadow,
                  blurRadius: 20,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    Icons.account_balance_rounded,
                    color: Colors.white,
                    size: 24,
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'BankSheetMobile',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Conecta tu servidor para cargar el historial de Google Sheets.',
                  style: TextStyle(
                    color: Color(0xFFDCE7F7),
                    fontSize: 14,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
        ],
        const SectionHeader(title: 'Conexión al servidor'),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: palette.surfaceCard,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: palette.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _url,
                readOnly: connected,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: 'URL HTTPS del servidor',
                  prefixIcon: const Icon(Icons.link_rounded),
                  suffixIcon: connected
                      ? const Icon(Icons.lock_rounded)
                      : null,
                  helperText: connected
                      ? 'Desconecta para editar la URL.'
                      : saved
                      ? 'Puedes editar la URL y volver a conectar.'
                      : null,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _key,
                readOnly: connected,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'Clave de acceso',
                  prefixIcon: const Icon(Icons.key_rounded),
                  suffixIcon: connected
                      ? const Icon(Icons.lock_rounded)
                      : null,
                  helperText: connected
                      ? 'Desconecta para editar la clave.'
                      : saved
                      ? 'Se conserva la clave guardada; edítala si deseas cambiarla.'
                      : null,
                ),
              ),
              const SizedBox(height: 14),
              FilledButton(
                style: connected && !_saving
                    ? FilledButton.styleFrom(
                        backgroundColor: palette.expenseContainer,
                        foregroundColor: palette.onExpenseContainer,
                      )
                    : null,
                onPressed: _saving || ledger.syncing
                    ? null
                    : () async {
                        final disconnecting = connected;
                        final messenger = ScaffoldMessenger.of(context);
                        void notify(String message) {
                          messenger
                            ..hideCurrentSnackBar()
                            ..showSnackBar(SnackBar(content: Text(message)));
                        }

                        setState(() {
                          _saving = true;
                          _disconnecting = disconnecting;
                        });
                        try {
                          if (disconnecting) {
                            await ledger.disconnect();
                            notify(
                              'Conexión desactivada. Puedes editar los datos y volver a conectar.',
                            );
                          } else {
                            final code = await ledger.configure(
                              _url.text,
                              _key.text,
                            );
                            final current = ledger.connection;
                            if (current != null) {
                              _url.text = current.url;
                              _key.text = current.key;
                              _filled = true;
                            }
                            notify(
                              code == 'ok'
                                  ? 'Conexión guardada y activa.'
                                  : 'Error de conexión: ${syncMessage(code)}',
                            );
                          }
                        } catch (error) {
                          notify(safeError(error));
                        } finally {
                          if (mounted) {
                            setState(() {
                              _saving = false;
                              _disconnecting = false;
                            });
                          }
                        }
                      },
                child: _saving
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            _disconnecting ? 'Desconectando…' : 'Conectando…',
                          ),
                        ],
                      )
                    : Text(connected ? 'Desconectar' : 'Conectar y guardar'),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: failed
                      ? palette.expenseContainer
                      : palette.surfaceSubtle,
                  borderRadius: BorderRadius.circular(12),
                  border: failed
                      ? Border.all(
                          color: palette.expense.withValues(alpha: 0.35),
                        )
                      : null,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      ledger.syncing
                          ? Icons.sync_rounded
                          : !connected
                          ? Icons.link_off_rounded
                          : failed
                          ? Icons.error_outline_rounded
                          : ledger.status == 'ok'
                          ? Icons.cloud_done_rounded
                          : Icons.cloud_outlined,
                      size: 18,
                      color: ledger.syncing
                          ? palette.primaryAccent
                          : !connected
                          ? palette.textSecondary
                          : failed
                          ? palette.expense
                          : ledger.status == 'ok'
                          ? palette.income
                          : palette.textSecondary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        ledger.syncing
                            ? 'Conectando con el servidor…'
                            : !connected && saved
                            ? 'Conexión desactivada. Puedes editar los datos y volver a conectar.'
                            : !connected
                            ? 'Sin conexión. Escribe la URL y la clave para conectar.'
                            : failed
                            ? 'Error de conexión: ${syncMessage(ledger.status)}'
                            : ledger.status == 'ok'
                            ? syncMessage(ledger.status)
                            : 'Conexión guardada. Comprobando el servidor…',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: failed ? FontWeight.w600 : FontWeight.w500,
                          color: failed
                              ? palette.onExpenseContainer
                              : palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const SectionHeader(title: 'Apariencia y preferencias'),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
          decoration: BoxDecoration(
            color: palette.surfaceCard,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: palette.border),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                DropdownButtonFormField<ThemeMode>(
                  initialValue: ledger.theme,
                  decoration: const InputDecoration(
                    labelText: 'Tema',
                    prefixIcon: Icon(Icons.contrast_rounded),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: ThemeMode.system,
                      child: Text('Sistema'),
                    ),
                    DropdownMenuItem(
                      value: ThemeMode.light,
                      child: Text('Claro'),
                    ),
                    DropdownMenuItem(
                      value: ThemeMode.dark,
                      child: Text('Oscuro'),
                    ),
                  ],
                  onChanged: (mode) {
                    if (mode != null) ledger.preference('theme', mode.name);
                  },
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Sincronización automática'),
                  value: ledger.automatic,
                  onChanged: (enabled) =>
                      ledger.preference('automatic', '$enabled'),
                ),
                const Divider(),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Ocultar importes'),
                  value: ledger.hidden,
                  onChanged: (enabled) =>
                      ledger.preference('hide_amounts', '$enabled'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        const SectionHeader(title: 'Datos y soporte'),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: palette.surfaceCard,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: palette.border),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                ListTile(
                  leading: _SettingsIcon(
                    icon: Icons.sync_rounded,
                    color: palette.income,
                    bg: palette.incomeContainer,
                  ),
                  title: const Text('Sincronización'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const SyncPage()),
                  ),
                ),
                const Divider(indent: 16, endIndent: 16),
                ListTile(
                  leading: _SettingsIcon(
                    icon: Icons.delete_outline_rounded,
                    color: palette.textSecondary,
                    bg: palette.surfaceSubtle,
                  ),
                  title: const Text('Inactivos'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const TrashPage()),
                  ),
                ),
                if (cache?.meta['maintenance_enabled'] == 'true') ...[
                  const Divider(indent: 16, endIndent: 16),
                  ListTile(
                    leading: _SettingsIcon(
                      icon: Icons.fingerprint_rounded,
                      color: palette.primaryAccent,
                      bg: palette.incomeContainer,
                    ),
                    title: const Text('Normalizar identificadores'),
                    subtitle: const Text(
                      'Asigna UUID a las filas válidas que aún carecen de identificador.',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: ledger.syncing
                        ? null
                        : () async {
                            if (!await confirm(
                              context,
                              'Normalizar IDs en Google Sheets',
                              'Se escribirá un identificador en cada fila válida sin UUID. Evita editar u ordenar el libro durante el proceso.',
                              'Normalizar',
                            )) {
                              return;
                            }
                            final code = await ledger.sync(normalize: true);
                            if (context.mounted) {
                              feedback(
                                context,
                                code == 'ok'
                                    ? 'Normalización confirmada y caché refrescada.'
                                    : syncMessage(code),
                              );
                            }
                          },
                  ),
                ],
                const Divider(indent: 16, endIndent: 16),
                ListTile(
                  leading: _SettingsIcon(
                    icon: Icons.cleaning_services_outlined,
                    color: palette.expense,
                    bg: palette.expenseContainer,
                  ),
                  enabled: cache?.queue.isEmpty == true && !ledger.syncing,
                  title: const Text('Limpiar caché'),
                  subtitle: const Text(
                    'Disponible cuando no hay operaciones pendientes.',
                  ),
                  onTap: () async {
                    if (!await confirm(
                      context,
                      'Limpiar caché local',
                      'El historial guardado se descargará de nuevo en la próxima sincronización.',
                      'Limpiar',
                      destructive: true,
                    )) {
                      return;
                    }
                    try {
                      await ledger.clear();
                      if (context.mounted) {
                        feedback(context, 'Caché local eliminada.');
                      }
                    } catch (error) {
                      if (context.mounted) feedback(context, safeError(error));
                    }
                  },
                ),
                const Divider(indent: 16, endIndent: 16),
                ListTile(
                  leading: _SettingsIcon(
                    icon: Icons.help_outline_rounded,
                    color: palette.primaryAccent,
                    bg: palette.surfaceSubtle,
                  ),
                  title: const Text('Ayuda y soporte'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const SupportPage()),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SettingsIcon extends StatelessWidget {
  const _SettingsIcon({
    required this.icon,
    required this.color,
    required this.bg,
  });
  final IconData icon;
  final Color color;
  final Color bg;

  @override
  Widget build(BuildContext context) => Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Icon(icon, color: color, size: 19),
  );
}

class SupportPage extends StatelessWidget {
  const SupportPage({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    const items = [
      (
        Icons.link_rounded,
        'Conexión',
        'Introduce en Ajustes la URL HTTPS del servidor y la clave configurada por el propietario. Si cambias la clave, sincroniza de nuevo para comprobar el acceso.',
      ),
      (
        Icons.wifi_off_rounded,
        'Trabajo sin red',
        'Después de la primera descarga puedes consultar y guardar cambios offline. Revisa Sincronización antes de desinstalar o borrar los datos de Android.',
      ),
      (
        Icons.table_chart_outlined,
        'Cambios en Google Sheets',
        'Evita editar u ordenar el libro mientras la app envía cambios. Pulsa Sincronizar ahora después de editarlo. Para recuperar una fila borrada directamente, revisa el historial de versiones de Google.',
      ),
      (
        Icons.compare_arrows_rounded,
        'Movimientos inactivos y conflictos',
        'Puedes restaurar movimientos inactivos. Para revisar cambios concurrentes, abre Sincronización y compara ambas versiones.',
      ),
      (
        Icons.cloud_queue_rounded,
        'Primer contacto con Render',
        'El servidor gratuito puede tardar al reconectar. Los cambios locales siguen guardados en el dispositivo.',
      ),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Ayuda y soporte')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final entry in items)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: palette.surfaceCard,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: palette.border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SettingsIcon(
                    icon: entry.$1,
                    color: palette.income,
                    bg: palette.incomeContainer,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.$2,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          entry.$3,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: palette.textSecondary,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class SyncPage extends ConsumerWidget {
  const SyncPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ledger = ref.watch(controllerProvider);
    final cache = ledger.cache;
    final operations = cache?.queue ?? <QueueItem>[];
    final palette = AppPalette.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Sincronización')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          if (ledger.syncing) ...[
            const ClipRRect(
              borderRadius: BorderRadius.all(Radius.circular(999)),
              child: LinearProgressIndicator(minHeight: 3),
            ),
            const SizedBox(height: 8),
          ],
          DataStatus(ledger),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: palette.surfaceCard,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: palette.border),
            ),
            child: Row(
              children: [
                Icon(
                  ledger.syncing
                      ? Icons.sync_rounded
                      : Icons.info_outline_rounded,
                  size: 18,
                  color: palette.primaryAccent,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    ledger.syncing
                        ? 'Conectando con el servidor…'
                        : syncMessage(ledger.status),
                    style: TextStyle(
                      fontSize: 13.5,
                      color: palette.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (cache?.meta['warnings'] != null &&
              cache!.meta['warnings'] != '[]') ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: palette.warningContainer,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: palette.warning.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: palette.warning,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Algunas filas de Sheets carecen de identificador.',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: palette.onWarningContainer,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Puedes consultarlas. Normaliza los IDs para editarlas.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.onWarningContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          FilledButton.icon(
            icon: const Icon(Icons.sync_rounded),
            label: const Text('Sincronizar ahora'),
            onPressed: ledger.syncing ? null : () => ledger.sync(),
          ),
          const SizedBox(height: 22),
          SectionHeader(
            title: 'Operaciones pendientes',
            subtitle: '${operations.length} en cola local',
          ),
          const SizedBox(height: 10),
          if (operations.isEmpty)
            const EmptyView('No hay operaciones pendientes.'),
          for (final op in operations)
            _OperationTile(
              operation: op,
              conflict: cache?.conflicts
                  .where((c) => c.operation == op.id)
                  .firstOrNull,
            ),
        ],
      ),
    );
  }
}

class _OperationTile extends ConsumerWidget {
  const _OperationTile({required this.operation, this.conflict});
  final QueueItem operation;
  final Conflict? conflict;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ledger = ref.watch(controllerProvider);
    final palette = AppPalette.of(context);
    final label = switch (operation.kind) {
      OperationKind.create => 'Alta',
      OperationKind.update => 'Edición',
      OperationKind.delete => 'Desactivación',
      OperationKind.restore => 'Restauración',
    };
    final item = ledger.cache?.projected
        .where((m) => m.key == operation.entity)
        .firstOrNull;
    final isConflict = conflict != null || operation.state == 'conflict';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: isConflict
                ? palette.expense.withValues(alpha: 0.5)
                : palette.border,
          ),
        ),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 6,
          ),
          title: Text('$label${item == null ? '' : ' · ${item.category}'}'),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 4),
              StatusPill(
                label: operationLabels[operation.state] ?? operation.state,
                color: isConflict
                    ? palette.onExpenseContainer
                    : palette.onWarningContainer,
                backgroundColor: isConflict
                    ? palette.expenseContainer
                    : palette.warningContainer,
              ),
              if (operation.error != null ||
                  operation.depends != null ||
                  (operation.state == 'retry' && operation.due > 0)) ...[
                const SizedBox(height: 5),
                Text(
                  [
                    if (operation.error != null) syncMessage(operation.error),
                    if (operation.depends != null)
                      'Espera la operación anterior',
                    if (operation.state == 'retry' && operation.due > 0)
                      'Reintento a partir de ${seenAt(DateTime.fromMillisecondsSinceEpoch(operation.due).toIso8601String())}',
                  ].join('\n'),
                ),
              ],
            ],
          ),
          trailing: conflict != null
              ? const Icon(Icons.chevron_right_rounded)
              : null,
          onTap: conflict != null
              ? () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        ConflictPage(operation: operation, conflict: conflict!),
                  ),
                )
              : null,
          leading: conflict != null || operation.state == 'sending'
              ? null
              : PopupMenuButton<String>(
                  tooltip: 'Acciones de la operación',
                  itemBuilder: (_) => [
                    if (operation.state == 'attention' &&
                        operation.error != 'uncertain')
                      const PopupMenuItem(
                        value: 'retry',
                        child: Text('Reanudar'),
                      ),
                    if (operation.state == 'pending' ||
                        operation.state == 'attention')
                      const PopupMenuItem(
                        value: 'discard',
                        child: Text('Descartar cambio local'),
                      ),
                    if (operation.state == 'retry')
                      const PopupMenuItem(
                        value: 'sync',
                        child: Text('Verificar conexión'),
                      ),
                  ],
                  onSelected: (value) async {
                    try {
                      if (value == 'retry') await ledger.retry(operation);
                      if (value == 'sync') await ledger.sync();
                      if (context.mounted &&
                          value == 'discard' &&
                          await confirm(
                            context,
                            'Descartar cambio local',
                            'Se descartará esta operación y los cambios locales que dependan de ella.',
                            'Descartar',
                            destructive: true,
                          )) {
                        await ledger.discard(operation);
                      }
                    } catch (error) {
                      if (context.mounted) feedback(context, safeError(error));
                    }
                  },
                ),
        ),
      ),
    );
  }
}

class ConflictPage extends ConsumerStatefulWidget {
  const ConflictPage({
    super.key,
    required this.operation,
    required this.conflict,
  });
  final QueueItem operation;
  final Conflict conflict;

  @override
  ConsumerState<ConflictPage> createState() => _ConflictPageState();
}

class _ConflictPageState extends ConsumerState<ConflictPage> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final ledger = ref.watch(controllerProvider);
    final conflict = widget.conflict;
    final local = Movement.fromJson(conflict.local);
    final server = conflict.server == null
        ? null
        : Movement.fromJson(conflict.server!);
    final allowLocal = {
      'revision_conflict',
      'manual_absence',
      'state_conflict',
    }.contains(conflict.reason);
    final canEdit = allowLocal && !local.trash;
    final fields = [
      ('Fecha', local.calendarLabel, server?.calendarLabel),
      ('Tipo', local.kind, server?.kind),
      ('Categoría', local.category, server?.category),
      (
        'Monto',
        ledger.amount(local.cents),
        server == null ? null : ledger.amount(server.cents),
      ),
      ('Descripción', local.description, server?.description),
      (
        'Estado',
        local.trash ? 'Inactivo' : 'Activo',
        server == null
            ? null
            : server.trash
            ? 'Inactivo'
            : 'Activo',
      ),
    ];

    Future<void> finish(String action) async {
      setState(() => _busy = true);
      try {
        var desired = local;
        if (action == 'edit') {
          final picked = await editMovement(
            context,
            item: local,
            resolution: true,
          );
          if (picked == null || !context.mounted) return;
          desired = picked;
        }
        final discard = action == 'server';
        final label = discard
            ? 'Descartar cambio local'
            : server == null
            ? 'Recrear'
            : 'Aplicar nueva versión';
        if (!await confirm(
          context,
          label,
          discard
              ? 'Se descartará este cambio y sus operaciones dependientes.'
              : server == null
              ? 'Se creará otro movimiento con un UUID nuevo.'
              : 'Se enviará una nueva operación basada en la versión de Sheets que estás viendo. Los cambios locales posteriores de esta entidad se descartarán.',
          label,
          destructive: true,
        )) {
          return;
        }
        if (discard) {
          await ledger.discard(widget.operation);
        } else {
          await ledger.resolve(widget.operation, conflict, desired);
        }
        if (context.mounted) Navigator.pop(context);
      } catch (error) {
        if (context.mounted) feedback(context, safeError(error));
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }

    final palette = AppPalette.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Resolver conflicto')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: palette.expenseContainer,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: palette.expense.withValues(alpha: 0.35),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.warning_rounded,
                      color: palette.expense,
                      size: 22,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        syncMessage(conflict.reason),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: palette.onExpenseContainer,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  seenAt(conflict.created),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: palette.onExpenseContainer,
                  ),
                ),
                if (server == null) ...[
                  const SizedBox(height: 6),
                  Text(
                    allowLocal
                        ? 'Movimiento ausente en Sheets.'
                        : 'No hay una versión de Sheets comprobada.',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: palette.onExpenseContainer,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          for (final field in fields)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: palette.surfaceCard,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: field.$2 != field.$3
                      ? palette.expense.withValues(alpha: 0.45)
                      : palette.border,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        field.$1,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: palette.textPrimary,
                        ),
                      ),
                      if (field.$2 != field.$3) ...[
                        const SizedBox(width: 8),
                        StatusPill(
                          label: 'Diferencia',
                          color: palette.onExpenseContainer,
                          backgroundColor: palette.expenseContainer,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Dispositivo: ${field.$2}',
                    style: TextStyle(fontSize: 13, color: palette.textPrimary),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Google Sheets: ${field.$3 ?? 'Sin dato'}',
                    style: TextStyle(
                      fontSize: 13,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: _busy ? null : () => finish('server'),
            child: Text(
              server == null
                  ? 'Descartar cambio local'
                  : 'Conservar Google Sheets',
            ),
          ),
          if (allowLocal && (server != null || !local.trash)) ...[
            const SizedBox(height: 10),
            FilledButton(
              onPressed: _busy ? null : () => finish('local'),
              child: Text(
                server == null
                    ? 'Recrear con nuevo ID'
                    : 'Conservar versión local',
              ),
            ),
          ],
          if (canEdit) ...[
            const SizedBox(height: 6),
            TextButton(
              onPressed: _busy ? null : () => finish('edit'),
              child: const Text('Editar y resolver'),
            ),
          ],
        ],
      ),
    );
  }
}
