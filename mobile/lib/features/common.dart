import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../core/controller.dart';
import '../core/movement.dart';
import '../theme/app_theme.dart';
import '../widgets/fintech_widgets.dart';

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
    final palette = AppPalette.of(context);
    final pending = data?.queue.length ?? 0;
    final isSynced = ledger.status == 'ok' && !ledger.syncing;
    final isOfflineWarning =
        !ledger.syncing &&
        data?.loaded == true &&
        ledger.status != null &&
        ledger.status != 'ok';
    final accent = ledger.syncing
        ? palette.primaryAccent
        : isSynced
        ? palette.income
        : isOfflineWarning
        ? palette.warning
        : palette.textSecondary;
    final bg = ledger.syncing
        ? palette.incomeContainer
        : isSynced
        ? palette.incomeContainer
        : isOfflineWarning
        ? palette.warningContainer
        : palette.surfaceSubtle;
    final subtitle = ledger.syncing
        ? 'Conectando con el servidor…'
        : data?.loaded != true
        ? 'Conecta para cargar tu historial.'
        : ledger.status != null && ledger.status != 'ok'
        ? 'Datos guardados · ${seenAt(data?.meta['fetched_at'])}'
        : 'Última sincronización · ${seenAt(data?.meta['fetched_at'])}';
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: palette.surfaceCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: bg,
              shape: BoxShape.circle,
            ),
            child: Icon(
              ledger.syncing
                  ? Icons.sync_rounded
                  : isSynced
                  ? Icons.cloud_done_rounded
                  : isOfflineWarning
                  ? Icons.cloud_off_rounded
                  : Icons.cloud_outlined,
              size: 18,
              color: accent,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$pending operaciones pendientes',
                  style: TextStyle(
                    fontSize: 12,
                    color: pending > 0
                        ? palette.warning
                        : palette.textSecondary,
                    fontWeight: pending > 0
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
          if (pending > 0)
            StatusPill(
              label: '$pending',
              color: palette.onWarningContainer,
              backgroundColor: palette.warningContainer,
              icon: Icons.schedule_rounded,
            ),
        ],
      ),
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
    final palette = AppPalette.of(context);
    final isIncome = item.kind == 'Entrada';
    final accent = isIncome ? palette.income : palette.expense;
    final container = isIncome
        ? palette.incomeContainer
        : palette.expenseContainer;
    final tag = !item.editable
        ? 'Sin identificador'
        : operationLabels[item.syncState];
    final details = [
      if (item.description.isNotEmpty) item.description,
      item.calendarLabel,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: palette.surfaceCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: palette.border),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: container,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    categoryIcon(item.category, item.kind),
                    color: accent,
                    size: 21,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.category,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        details,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.textSecondary,
                          height: 1.3,
                        ),
                      ),
                      if (tag != null) ...[
                        const SizedBox(height: 6),
                        StatusPill(
                          label: tag,
                          color: item.syncState == 'conflict'
                              ? palette.onExpenseContainer
                              : palette.onWarningContainer,
                          backgroundColor: item.syncState == 'conflict'
                              ? palette.expenseContainer
                              : palette.warningContainer,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      ledger.amount(item.impact),
                      style: tabular(
                        TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: accent,
                        ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      item.kind,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class EmptyView extends StatelessWidget {
  const EmptyView(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      decoration: BoxDecoration(
        color: palette.surfaceCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: palette.surfaceSubtle,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.inbox_rounded,
              color: palette.textSecondary,
              size: 26,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: palette.textSecondary,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
