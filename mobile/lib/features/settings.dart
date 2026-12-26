import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/controller.dart';
import '../core/movement.dart';
import '../core/store.dart';
import '../core/sync.dart';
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
    if (!_filled && ledger.connection != null) {
      _url.text = ledger.connection!.url;
      _filled = true;
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (widget.setup) ...[
          Text(
            'BankSheetMobile',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 8),
          const Text(
            'Conecta tu servidor para cargar el historial de Google Sheets.',
          ),
          const SizedBox(height: 16),
        ],
        TextField(
          controller: _url,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'URL HTTPS del servidor',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _key,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: ledger.connection == null
                ? 'Clave de acceso'
                : 'Nueva clave de acceso',
            helperText: ledger.connection == null
                ? null
                : 'Déjala vacía para conservar la clave de esta URL.',
          ),
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: _saving || ledger.syncing
              ? null
              : () async {
                  setState(() => _saving = true);
                  try {
                    await ledger.configure(_url.text, _key.text);
                    _key.clear();
                    if (context.mounted) {
                      feedback(context, 'Configuración guardada. Conectando…');
                    }
                  } catch (error) {
                    if (context.mounted) feedback(context, safeError(error));
                  } finally {
                    if (mounted) setState(() => _saving = false);
                  }
                },
          child: const Text('Guardar y conectar'),
        ),
        ListTile(
          leading: const Icon(Icons.cloud_outlined),
          title: Text(
            ledger.syncing
                ? 'Conectando con el servidor…'
                : syncMessage(ledger.status),
          ),
        ),
        const Divider(),
        DropdownButtonFormField<ThemeMode>(
          initialValue: ledger.theme,
          decoration: const InputDecoration(labelText: 'Tema'),
          items: const [
            DropdownMenuItem(value: ThemeMode.system, child: Text('Sistema')),
            DropdownMenuItem(value: ThemeMode.light, child: Text('Claro')),
            DropdownMenuItem(value: ThemeMode.dark, child: Text('Oscuro')),
          ],
          onChanged: (mode) {
            if (mode != null) ledger.preference('theme', mode.name);
          },
        ),
        SwitchListTile(
          title: const Text('Sincronización automática'),
          value: ledger.automatic,
          onChanged: (enabled) => ledger.preference('automatic', '$enabled'),
        ),
        SwitchListTile(
          title: const Text('Ocultar importes'),
          value: ledger.hidden,
          onChanged: (enabled) => ledger.preference('hide_amounts', '$enabled'),
        ),
        ListTile(
          leading: const Icon(Icons.sync),
          title: const Text('Sincronización'),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const SyncPage()),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.delete_outline),
          title: const Text('Inactivos'),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const TrashPage()),
          ),
        ),
        if (cache?.meta['maintenance_enabled'] == 'true')
          ListTile(
            leading: const Icon(Icons.fingerprint),
            title: const Text('Normalizar identificadores'),
            subtitle: const Text(
              'Asigna UUID a las filas válidas que aún carecen de identificador.',
            ),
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
        ListTile(
          leading: const Icon(Icons.cleaning_services_outlined),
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
              if (context.mounted) feedback(context, 'Caché local eliminada.');
            } catch (error) {
              if (context.mounted) feedback(context, safeError(error));
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.help_outline),
          title: const Text('Ayuda y soporte'),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const SupportPage()),
          ),
        ),
      ],
    );
  }
}

class SupportPage extends StatelessWidget {
  const SupportPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ayuda y soporte')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: const [
        ListTile(
          title: Text('Conexión'),
          subtitle: Text(
            'Introduce en Ajustes la URL HTTPS del servidor y la clave configurada por el propietario. Si cambias la clave, sincroniza de nuevo para comprobar el acceso.',
          ),
        ),
        ListTile(
          title: Text('Trabajo sin red'),
          subtitle: Text(
            'Después de la primera descarga puedes consultar y guardar cambios offline. Revisa Sincronización antes de desinstalar o borrar los datos de Android.',
          ),
        ),
        ListTile(
          title: Text('Cambios en Google Sheets'),
          subtitle: Text(
            'Evita editar u ordenar el libro mientras la app envía cambios. Pulsa Sincronizar ahora después de editarlo. Para recuperar una fila borrada directamente, revisa el historial de versiones de Google.',
          ),
        ),
        ListTile(
          title: Text('Movimientos inactivos y conflictos'),
          subtitle: Text(
            'Puedes restaurar movimientos inactivos. Para revisar cambios concurrentes, abre Sincronización y compara ambas versiones.',
          ),
        ),
        ListTile(
          title: Text('Primer contacto con Render'),
          subtitle: Text(
            'El servidor gratuito puede tardar al reconectar. Los cambios locales siguen guardados en el dispositivo.',
          ),
        ),
      ],
    ),
  );
}

class SyncPage extends ConsumerWidget {
  const SyncPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ledger = ref.watch(controllerProvider);
    final cache = ledger.cache;
    final operations = cache?.queue ?? <QueueItem>[];
    return Scaffold(
      appBar: AppBar(title: const Text('Sincronización')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (ledger.syncing) const LinearProgressIndicator(),
          DataStatus(ledger),
          Text(
            ledger.syncing
                ? 'Conectando con el servidor…'
                : syncMessage(ledger.status),
          ),
          if (cache?.meta['warnings'] != null &&
              cache!.meta['warnings'] != '[]')
            const ListTile(
              leading: Icon(Icons.warning_amber),
              title: Text('Algunas filas de Sheets carecen de identificador.'),
              subtitle: Text(
                'Puedes consultarlas. Normaliza los IDs para editarlas.',
              ),
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            icon: const Icon(Icons.sync),
            label: const Text('Sincronizar ahora'),
            onPressed: ledger.syncing ? null : () => ledger.sync(),
          ),
          const SizedBox(height: 16),
          Text(
            'Operaciones pendientes',
            style: Theme.of(context).textTheme.titleLarge,
          ),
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
    final label = switch (operation.kind) {
      OperationKind.create => 'Alta',
      OperationKind.update => 'Edición',
      OperationKind.delete => 'Desactivación',
      OperationKind.restore => 'Restauración',
    };
    final item = ledger.cache?.projected
        .where((m) => m.key == operation.entity)
        .firstOrNull;
    return Card(
      child: ListTile(
        title: Text('$label${item == null ? '' : ' · ${item.category}'}'),
        subtitle: Text(
          [
            operationLabels[operation.state] ?? operation.state,
            if (operation.error != null) syncMessage(operation.error),
            if (operation.depends != null) 'Espera la operación anterior',
            if (operation.state == 'retry' && operation.due > 0)
              'Reintento a partir de ${seenAt(DateTime.fromMillisecondsSinceEpoch(operation.due).toIso8601String())}',
          ].join('\n'),
        ),
        trailing: conflict != null ? const Icon(Icons.chevron_right) : null,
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

    return Scaffold(
      appBar: AppBar(title: const Text('Resolver conflicto')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            syncMessage(conflict.reason),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Text(seenAt(conflict.created)),
          if (server == null)
            Text(
              allowLocal
                  ? 'Movimiento ausente en Sheets.'
                  : 'No hay una versión de Sheets comprobada.',
            ),
          for (final field in fields)
            ListTile(
              title: Text(
                '${field.$1}${field.$2 != field.$3 ? ' · Diferencia' : ''}',
              ),
              subtitle: Text(
                'Dispositivo: ${field.$2}\nGoogle Sheets: ${field.$3 ?? 'Sin dato'}',
              ),
            ),
          OutlinedButton(
            onPressed: _busy ? null : () => finish('server'),
            child: Text(
              server == null
                  ? 'Descartar cambio local'
                  : 'Conservar Google Sheets',
            ),
          ),
          if (allowLocal && (server != null || !local.trash))
            FilledButton(
              onPressed: _busy ? null : () => finish('local'),
              child: Text(
                server == null
                    ? 'Recrear con nuevo ID'
                    : 'Conservar versión local',
              ),
            ),
          if (canEdit)
            TextButton(
              onPressed: _busy ? null : () => finish('edit'),
              child: const Text('Editar y resolver'),
            ),
        ],
      ),
    );
  }
}
