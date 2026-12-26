import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../core/controller.dart';
import '../core/movement.dart';

String seenAt(String? date) {
  if (date == null) return 'Sin sincronización previa';
  return DateFormat(
    'dd/MM/yyyy HH:mm',
    'es_PE',
  ).format(DateTime.parse(date).toLocal());
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String text,
  String action, {
  bool destructive = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(text)),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(dialog).colorScheme.error,
                    foregroundColor: Theme.of(dialog).colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

void feedback(BuildContext context, String message) {
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

String safeError(Object error) => switch (error) {
  StateError() => error.message,
  FormatException() => error.message,
  _ => 'No se pudo completar la acción. Vuelve a intentarlo.',
};

class DataStatus extends StatelessWidget {
  const DataStatus(this.ledger, {super.key});
  final LedgerController ledger;

  @override
  Widget build(BuildContext context) {
    final data = ledger.cache;
    final subtitle = ledger.syncing
        ? 'Conectando con el servidor…'
        : data?.loaded != true
        ? 'Conecta para cargar tu historial.'
        : ledger.status != null && ledger.status != 'ok'
        ? 'Datos guardados · ${seenAt(data?.meta['fetched_at'])}'
        : 'Última sincronización · ${seenAt(data?.meta['fetched_at'])}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        ledger.status == 'ok'
            ? Icons.cloud_done_outlined
            : Icons.cloud_outlined,
      ),
      title: Text(subtitle),
      subtitle: Text('${data?.queue.length ?? 0} operaciones pendientes'),
    );
  }
}

class MovementTile extends StatelessWidget {
  const MovementTile({
    super.key,
    required this.item,
    required this.ledger,
    this.onTap,
  });
  final Movement item;
  final LedgerController ledger;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tag = !item.editable
        ? 'Sin identificador'
        : operationLabels[item.syncState];
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: colors.secondaryContainer,
        foregroundColor: colors.onSecondaryContainer,
        child: Icon(
          item.kind == 'Entrada' ? Icons.south_west : Icons.north_east,
        ),
      ),
      title: Text(item.category),
      subtitle: Text(
        [
          item.calendarLabel,
          item.kind,
          if (item.description.isNotEmpty) item.description,
          ?tag,
        ].join(' · '),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(ledger.amount(item.impact)),
      onTap: onTap,
    );
  }
}

class EmptyView extends StatelessWidget {
  const EmptyView(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Center(child: Text(message, textAlign: TextAlign.center)),
  );
}
