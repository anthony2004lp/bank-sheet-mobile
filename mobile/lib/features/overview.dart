import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/controller.dart';
import '../core/movement.dart';
import '../theme/app_theme.dart';
import '../widgets/fintech_widgets.dart';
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
    final monthName = DateFormat.yMMMM('es_PE').format(DateTime.now());
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      children: [
        DataStatus(ledger),
        if (cache?.loaded == true) ...[
          const SizedBox(height: 6),
          BalanceCard(
            balanceText: ledger.amount(history.net),
            incomeText: ledger.amount(monthly.income),
            expenseText: ledger.amount(monthly.expense),
            projectedText: cache!.queue.isNotEmpty
                ? ledger.amount(Totals(projected).net)
                : null,
            monthLabel: monthName,
            countLabel:
                '${monthly.count} ${monthly.count == 1 ? 'mov.' : 'movs.'}',
          ),
          const SizedBox(height: 20),
          SectionHeader(
            title: '${monthName[0].toUpperCase()}${monthName.substring(1)}',
            subtitle: 'Resumen confirmado del mes',
          ),
          const SizedBox(height: 12),
          Metrics(ledger: ledger, totals: monthly),
          if (!ledger.hidden) ...[
            MonthChart(history.months, limit: 6),
            CategoryChart(ledger: ledger, values: monthly.categories, limit: 5),
          ],
          const SizedBox(height: 22),
          SectionHeader(
            title: 'Movimientos recientes',
            subtitle: recent.isEmpty
                ? null
                : 'Últimos ${recent.take(6).length} registrados',
          ),
          const SizedBox(height: 12),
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
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final netPositive = totals.net >= 0;
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: MetricCard(
                label: 'Entradas',
                value: ledger.amount(totals.income),
                icon: Icons.south_west_rounded,
                accentColor: palette.income,
                iconBg: palette.incomeContainer,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricCard(
                label: 'Salidas',
                value: ledger.amount(totals.expense),
                icon: Icons.north_east_rounded,
                accentColor: palette.expense,
                iconBg: palette.expenseContainer,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: MetricCard(
                label: 'Neto',
                value: ledger.amount(totals.net),
                icon: netPositive
                    ? Icons.trending_up_rounded
                    : Icons.trending_down_rounded,
                accentColor: netPositive ? palette.income : palette.expense,
                iconBg: netPositive
                    ? palette.incomeContainer
                    : palette.expenseContainer,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricCard(
                label: 'Movimientos',
                value: '${totals.count}',
                icon: Icons.receipt_long_rounded,
                accentColor: palette.primaryAccent,
                iconBg: palette.surfaceSubtle,
              ),
            ),
          ],
        ),
      ],
    );
  }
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
    final palette = AppPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      decoration: BoxDecoration(
        color: palette.surfaceCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.border),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Entradas y salidas por mes',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _LegendDot(color: palette.income, label: 'Entradas'),
                const SizedBox(width: 16),
                _LegendDot(color: palette.expense, label: 'Salidas'),
              ],
            ),
            const SizedBox(height: 16),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: (shown.length * 68).clamp(240, 200000).toDouble(),
                height: 170,
                child: BarChart(
                  BarChartData(
                    borderData: FlBorderData(show: false),
                    gridData: FlGridData(
                      drawVerticalLine: false,
                      getDrawingHorizontalLine: (_) => FlLine(
                        color: palette.border,
                        strokeWidth: 1,
                        dashArray: [4, 4],
                      ),
                    ),
                    barTouchData: BarTouchData(enabled: false),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(),
                      rightTitles: const AxisTitles(),
                      leftTitles: const AxisTitles(),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 28,
                          getTitlesWidget: (value, meta) => Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              shown[value.toInt()],
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    barGroups: [
                      for (var index = 0; index < shown.length; index++)
                        BarChartGroupData(
                          x: index,
                          barsSpace: 4,
                          barRods: [
                            BarChartRodData(
                              toY: months[shown[index]]!.$1 / 100,
                              color: palette.income,
                              width: 11,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(5),
                              ),
                            ),
                            BarChartRodData(
                              toY: months[shown[index]]!.$2 / 100,
                              color: palette.expense,
                              width: 11,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(5),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            const Divider(),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text(
                'Importes por mes',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              children: [
                for (final key in shown)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(key),
                    subtitle: Text(
                      'Entradas ${money(months[key]!.$1)} · Salidas ${money(months[key]!.$2)}',
                    ),
                    trailing: Text(
                      money(months[key]!.$1 - months[key]!.$2),
                      style: tabular(
                        TextStyle(
                          fontWeight: FontWeight.w700,
                          color: months[key]!.$1 >= months[key]!.$2
                              ? palette.income
                              : palette.expense,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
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
    if (entries.isEmpty) return const SizedBox.shrink();
    final sum = entries.fold<int>(0, (total, item) => total + item.value);
    final palette = AppPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surfaceCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Distribución por categoría',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          for (final item in limit == null ? entries : entries.take(limit!))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.key,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        ledger.amount(item.value),
                        style: tabular(
                          TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: item.key.startsWith('Entrada · ')
                                ? palette.income
                                : palette.expense,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (!ledger.hidden) ...[
                    const SizedBox(height: 7),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        minHeight: 7,
                        value: sum == 0 ? 0 : item.value / sum,
                        color: item.key.startsWith('Entrada · ')
                            ? palette.income
                            : palette.expense,
                        backgroundColor: palette.surfaceSubtle,
                        semanticsLabel: item.key,
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: palette.textSecondary,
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
    final palette = AppPalette.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        DataStatus(ledger),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: palette.surfaceCard,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: palette.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _mode,
                decoration: const InputDecoration(
                  labelText: 'Periodo',
                  prefixIcon: Icon(Icons.calendar_view_month_rounded),
                ),
                items: [
                  for (final label in [
                    'Mes',
                    'Intervalo',
                    'Historial completo',
                  ])
                    DropdownMenuItem(value: label, child: Text(label)),
                ],
                onChanged: (value) => setState(() => _mode = value!),
              ),
              const SizedBox(height: 12),
              if (_mode == 'Mes')
                DropdownButtonFormField<String>(
                  initialValue: _month,
                  decoration: const InputDecoration(
                    labelText: 'Mes contable',
                    prefixIcon: Icon(Icons.event_rounded),
                  ),
                  items: [
                    for (final month in months)
                      DropdownMenuItem(value: month, child: Text(month)),
                  ],
                  onChanged: (value) => setState(() => _month = value!),
                ),
              if (_mode == 'Intervalo')
                OutlinedButton.icon(
                  icon: const Icon(Icons.date_range_rounded),
                  label: Text(
                    _range == null
                        ? 'Elegir intervalo'
                        : '${isoDay(_range!.start)} a ${isoDay(_range!.end)}',
                  ),
                  onPressed: () async {
                    final value = await selectRange(context, _range);
                    if (value != null && mounted) {
                      setState(() => _range = value);
                    }
                  },
                ),
            ],
          ),
        ),
        if (cache?.loaded == true &&
            (_mode != 'Intervalo' || _range != null)) ...[
          const SizedBox(height: 20),
          const SectionHeader(
            title: 'Confirmado en Google Sheets',
            subtitle: 'Cifras consolidadas del periodo',
          ),
          const SizedBox(height: 12),
          Metrics(ledger: ledger, totals: totals),
          if (totals.count == 0)
            const EmptyView('No hay movimientos confirmados en este periodo.'),
          if (cache!.queue.isNotEmpty) ...[
            const SizedBox(height: 20),
            const SectionHeader(
              title: 'Proyección con pendientes',
              subtitle: 'Incluye operaciones locales en cola',
            ),
            const SizedBox(height: 10),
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
