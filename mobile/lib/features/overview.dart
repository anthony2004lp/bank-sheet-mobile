import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/controller.dart';
import '../core/movement.dart';
import 'common.dart';
import 'movements.dart';

class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ledger = ref.watch(controllerProvider);
    final cache = ledger.cache;
    final confirmed = cache?.confirmed ?? [];
    final projected = cache?.projected ?? [];
    final month = isoDay(DateTime.now()).substring(0, 7);
    final monthly = Totals(confirmed.where((m) => m.month == month));
    final history = Totals(confirmed);
    final recent = projected.where((m) => !m.trash).toList()
      ..sort((a, b) => b.orderDate.compareTo(a.orderDate));
    final colors = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
      children: [
        DataStatus(ledger),
        if (cache?.loaded == true) ...[
          Card.filled(
            color: colors.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Balance registrado',
                    style: TextStyle(color: colors.onPrimaryContainer),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    ledger.amount(history.net),
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                  if (cache!.queue.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Balance proyectado · ${ledger.amount(Totals(projected).net)}',
                      style: TextStyle(color: colors.onPrimaryContainer),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            DateFormat.yMMMM('es_PE').format(DateTime.now()),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Metrics(ledger: ledger, totals: monthly),
          if (!ledger.hidden) ...[
            MonthChart(history.months, limit: 6),
            CategoryChart(ledger: ledger, values: monthly.categories, limit: 5),
          ],
          const SizedBox(height: 16),
          Text(
            'Movimientos recientes',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (recent.isEmpty)
            const EmptyView('Aún no hay movimientos activos.'),
          for (final item in recent.take(6))
            MovementTile(
              item: item,
              ledger: ledger,
              onTap: () => showMovement(context, item.key),
            ),
        ],
      ],
    );
  }
}

class Metrics extends StatelessWidget {
  const Metrics({super.key, required this.ledger, required this.totals});
  final LedgerController ledger;
  final Totals totals;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final pair in [
        ('Entradas', ledger.amount(totals.income)),
        ('Salidas', ledger.amount(totals.expense)),
        ('Neto', ledger.amount(totals.net)),
        ('Movimientos', '${totals.count}'),
      ])
        Chip(label: Text('${pair.$1} · ${pair.$2}')),
    ],
  );
}

class MonthChart extends StatelessWidget {
  const MonthChart(this.months, {super.key, this.limit});
  final Map<String, (int, int)> months;
  final int? limit;

  @override
  Widget build(BuildContext context) {
    if (months.isEmpty) return const SizedBox.shrink();
    final keys = months.keys.toList()..sort();
    final shown = limit == null
        ? keys
        : keys.reversed.take(limit!).toList().reversed.toList();
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text(
          'Entradas y salidas por mes',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const Text('Primera barra: entradas. Segunda barra: salidas.'),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: (shown.length * 68).clamp(240, 200000).toDouble(),
            height: 165,
            child: BarChart(
              BarChartData(
                borderData: FlBorderData(show: false),
                gridData: const FlGridData(drawVerticalLine: false),
                barTouchData: BarTouchData(enabled: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(),
                  rightTitles: const AxisTitles(),
                  leftTitles: const AxisTitles(),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 28,
                      getTitlesWidget: (value, meta) => Text(
                        shown[value.toInt()],
                        style: const TextStyle(fontSize: 10),
                      ),
                    ),
                  ),
                ),
                barGroups: [
                  for (var index = 0; index < shown.length; index++)
                    BarChartGroupData(
                      x: index,
                      barRods: [
                        BarChartRodData(
                          toY: months[shown[index]]!.$1 / 100,
                          color: scheme.primary,
                          width: 10,
                        ),
                        BarChartRodData(
                          toY: months[shown[index]]!.$2 / 100,
                          color: scheme.tertiary,
                          width: 10,
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
        ExpansionTile(
          title: const Text('Importes por mes'),
          children: [
            for (final key in shown)
              ListTile(
                title: Text(key),
                subtitle: Text(
                  'Entradas ${money(months[key]!.$1)} · Salidas ${money(months[key]!.$2)}',
                ),
                trailing: Text(money(months[key]!.$1 - months[key]!.$2)),
              ),
          ],
        ),
      ],
    );
  }
}

class CategoryChart extends StatelessWidget {
  const CategoryChart({
    super.key,
    required this.ledger,
    required this.values,
    this.limit,
  });
  final LedgerController ledger;
  final Map<String, int> values;
  final int? limit;

  @override
  Widget build(BuildContext context) {
    final entries = values.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final sum = entries.fold<int>(0, (total, item) => total + item.value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (entries.isNotEmpty)
          Text(
            'Distribución por categoría',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        for (final item in limit == null ? entries : entries.take(limit!))
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${item.key} · ${ledger.amount(item.value)}'),
                if (!ledger.hidden)
                  LinearProgressIndicator(
                    value: item.value / sum,
                    semanticsLabel: item.key,
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class StatisticsPage extends ConsumerStatefulWidget {
  const StatisticsPage({super.key});

  @override
  ConsumerState<StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends ConsumerState<StatisticsPage> {
  String _mode = 'Mes';
  String _month = isoDay(DateTime.now()).substring(0, 7);
  DateTimeRange? _range;

  @override
  Widget build(BuildContext context) {
    final ledger = ref.watch(controllerProvider);
    final cache = ledger.cache;
    bool inPeriod(Movement item) {
      if (_mode == 'Mes') return item.month == _month;
      if (_mode == 'Intervalo' && _range != null) {
        return item.day.compareTo(isoDay(_range!.start)) >= 0 &&
            item.day.compareTo(isoDay(_range!.end)) <= 0;
      }
      return true;
    }

    final totals = Totals((cache?.confirmed ?? []).where(inPeriod));
    final months = {
      isoDay(DateTime.now()).substring(0, 7),
      _month,
      for (final item in cache?.confirmed ?? <Movement>[]) item.month,
    }.toList()..sort((a, b) => b.compareTo(a));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        DataStatus(ledger),
        DropdownButtonFormField<String>(
          initialValue: _mode,
          decoration: const InputDecoration(labelText: 'Periodo'),
          items: [
            for (final label in ['Mes', 'Intervalo', 'Historial completo'])
              DropdownMenuItem(value: label, child: Text(label)),
          ],
          onChanged: (value) => setState(() => _mode = value!),
        ),
        const SizedBox(height: 12),
        if (_mode == 'Mes')
          DropdownButtonFormField<String>(
            initialValue: _month,
            decoration: const InputDecoration(labelText: 'Mes contable'),
            items: [
              for (final month in months)
                DropdownMenuItem(value: month, child: Text(month)),
            ],
            onChanged: (value) => setState(() => _month = value!),
          ),
        if (_mode == 'Intervalo')
          OutlinedButton.icon(
            icon: const Icon(Icons.date_range),
            label: Text(
              _range == null
                  ? 'Elegir intervalo'
                  : '${isoDay(_range!.start)} a ${isoDay(_range!.end)}',
            ),
            onPressed: () async {
              final value = await selectRange(context, _range);
              if (value != null && mounted) setState(() => _range = value);
            },
          ),
        if (cache?.loaded == true &&
            (_mode != 'Intervalo' || _range != null)) ...[
          const SizedBox(height: 16),
          Text(
            'Confirmado en Google Sheets',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Metrics(ledger: ledger, totals: totals),
          if (totals.count == 0)
            const EmptyView('No hay movimientos confirmados en este periodo.'),
          if (cache!.queue.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              'Proyección con pendientes',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Metrics(
              ledger: ledger,
              totals: Totals(cache.projected.where(inPeriod)),
            ),
          ],
          if (!ledger.hidden) MonthChart(totals.months),
          CategoryChart(ledger: ledger, values: totals.categories),
        ],
      ],
    );
  }
}

Future<DateTimeRange?> selectRange(
  BuildContext context,
  DateTimeRange? initial,
) => showDateRangePicker(
  context: context,
  firstDate: DateTime(1),
  lastDate: DateTime(9999, 12, 31),
  initialDateRange: initial,
);
