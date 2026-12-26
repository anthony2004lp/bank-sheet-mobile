import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../core/controller.dart';
import '../core/movement.dart';
import '../theme/app_theme.dart';
import '../widgets/fintech_widgets.dart';
import 'common.dart';
import 'overview.dart';

Future<Movement?> editMovement(
  BuildContext context, {
  Movement? item,
  bool resolution = false,
}) => Navigator.push(
  context,
  MaterialPageRoute<Movement>(
    builder: (_) => MovementEditor(item: item, resolution: resolution),
  ),
);

Future<void> showMovement(BuildContext context, String key) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => MovementDetails(identity: key)),
    );

class MovementsPage extends ConsumerStatefulWidget {
  const MovementsPage({super.key});

  @override
  ConsumerState<MovementsPage> createState() => _MovementsPageState();
}

class _MovementsPageState extends ConsumerState<MovementsPage> {
  String _query = '', _kind = '', _category = '';
  DateTimeRange? _range;
  bool _descending = true;

  @override
  Widget build(BuildContext context) {
    final ledger = ref.watch(controllerProvider);
    final all = (ledger.cache?.projected ?? []).where((m) => !m.trash).toList();
    final categories = {'', _category, ...all.map((m) => m.category)}.toList()
      ..sort();
    final items =
        all.where((item) {
          return (_kind.isEmpty || item.kind == _kind) &&
              (_category.isEmpty || item.category == _category) &&
              item.description.toLowerCase().contains(
                _query.trim().toLowerCase(),
              ) &&
              (_range == null ||
                  (item.day.compareTo(isoDay(_range!.start)) >= 0 &&
                      item.day.compareTo(isoDay(_range!.end)) <= 0));
        }).toList()..sort((a, b) {
          final date = a.orderDate.compareTo(b.orderDate);
          return (date == 0 ? a.key.compareTo(b.key) : date) *
              (_descending ? -1 : 1);
        });
    final palette = AppPalette.of(context);
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Column(
              children: [
                DataStatus(ledger),
                const SizedBox(height: 4),
                TextField(
                  onChanged: (value) => setState(() => _query = value),
                  decoration: const InputDecoration(
                    labelText: 'Buscar descripción',
                    prefixIcon: Icon(Icons.search_rounded),
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: palette.surfaceCard,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: palette.border),
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: const EdgeInsets.only(bottom: 12),
                      leading: Icon(
                        Icons.tune_rounded,
                        color: palette.primaryAccent,
                        size: 20,
                      ),
                      title: const Text(
                        'Filtros y orden',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      children: [
                        const SizedBox(height: 4),
                        DropdownButtonFormField<String>(
                          initialValue: _kind,
                          decoration: const InputDecoration(labelText: 'Tipo'),
                          items: [
                            for (final option in ['', 'Entrada', 'Salida'])
                              DropdownMenuItem(
                                value: option,
                                child: Text(option.isEmpty ? 'Todos' : option),
                              ),
                          ],
                          onChanged: (value) => setState(() => _kind = value!),
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: _category,
                          decoration: const InputDecoration(
                            labelText: 'Categoría',
                          ),
                          items: [
                            for (final value in categories)
                              DropdownMenuItem(
                                value: value,
                                child: Text(
                                  value.isEmpty ? 'Todas' : value,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (value) =>
                              setState(() => _category = value!),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            TextButton.icon(
                              icon: const Icon(Icons.date_range_rounded),
                              label: Text(
                                _range == null
                                    ? 'Fechas'
                                    : '${isoDay(_range!.start)} a ${isoDay(_range!.end)}',
                              ),
                              onPressed: () async {
                                final value = await selectRange(
                                  context,
                                  _range,
                                );
                                if (value != null && mounted) {
                                  setState(() => _range = value);
                                }
                              },
                            ),
                            if (_range != null)
                              TextButton(
                                onPressed: () => setState(() => _range = null),
                                child: const Text('Quitar fechas'),
                              ),
                            TextButton.icon(
                              icon: const Icon(Icons.sort_rounded),
                              label: Text(
                                _descending
                                    ? 'Recientes primero'
                                    : 'Antiguos primero',
                              ),
                              onPressed: () =>
                                  setState(() => _descending = !_descending),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      '${items.length} ${items.length == 1 ? 'movimiento' : 'movimientos'}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: palette.textSecondary,
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      label: const Text('Inactivos'),
                      style: TextButton.styleFrom(
                        foregroundColor: palette.textSecondary,
                      ),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const TrashPage()),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (items.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(
              child: EmptyView(
                ledger.cache?.loaded == true
                    ? 'No hay movimientos para estos filtros.'
                    : 'Conecta para cargar tu historial.',
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
            sliver: SliverList.builder(
              itemCount: items.length,
              itemBuilder: (_, index) => MovementTile(
                item: items[index],
                ledger: ledger,
                onTap: () => showMovement(context, items[index].key),
              ),
            ),
          ),
      ],
    );
  }
}

class MovementDetails extends ConsumerStatefulWidget {
  const MovementDetails({super.key, required this.identity});
  final String identity;

  @override
  ConsumerState<MovementDetails> createState() => _MovementDetailsState();
}

class _MovementDetailsState extends ConsumerState<MovementDetails> {
  bool _busy = false;

  Future<void> change(Movement item, LedgerController ledger) async {
    final restoring = item.trash;
    setState(() => _busy = true);
    try {
      final label = restoring ? 'Restaurar' : 'Desactivar';
      final impact = restoring ? item.impact : -item.impact;
      if (!await confirm(
        context,
        '$label el movimiento',
        '${item.calendarLabel} · ${item.kind} · ${money(item.cents)}\n'
            '${item.category}\n${item.description.isEmpty ? 'Sin descripción' : item.description}\n\n'
            'Cambio en el balance al sincronizar: ${money(impact)}.',
        label,
        destructive: !restoring,
      )) {
        return;
      }
      await ledger.queue(
        restoring ? OperationKind.restore : OperationKind.delete,
        item,
      );
      if (mounted) {
        feedback(
          context,
          restoring
              ? 'Restauración guardada en dispositivo.'
              : 'Desactivación guardada en dispositivo.',
        );
        Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) feedback(context, safeError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ledger = ref.watch(controllerProvider);
    final item = ledger.cache?.projected
        .where((m) => m.key == widget.identity)
        .firstOrNull;
    final palette = AppPalette.of(context);
    final isIncome = item?.kind == 'Entrada';
    final accent = isIncome ? palette.income : palette.expense;
    final container = isIncome
        ? palette.incomeContainer
        : palette.expenseContainer;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          item?.trash == true ? 'Movimiento inactivo' : 'Detalle de movimiento',
        ),
      ),
      body: item == null
          ? const Padding(
              padding: EdgeInsets.all(16),
              child: EmptyView('El movimiento ya no está disponible.'),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: palette.surfaceCard,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: palette.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: container,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              categoryIcon(item.category, item.kind),
                              color: accent,
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.category,
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${item.calendarLabel} · ${item.kind}',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: palette.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          ledger.amount(item.impact),
                          style: tabular(
                            (Theme.of(context).textTheme.headlineLarge ??
                                    const TextStyle())
                                .copyWith(
                                  color: accent,
                                  fontWeight: FontWeight.w800,
                                ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      StatusPill(
                        label: item.trash ? 'Inactivo' : item.kind,
                        color: item.trash
                            ? palette.onWarningContainer
                            : (isIncome
                                  ? palette.onIncomeContainer
                                  : palette.onExpenseContainer),
                        backgroundColor: item.trash
                            ? palette.warningContainer
                            : container,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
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
                          leading: const Icon(Icons.notes_rounded),
                          title: const Text('Descripción'),
                          subtitle: Text(
                            item.description.isEmpty
                                ? 'Sin descripción'
                                : item.description,
                          ),
                        ),
                        const Divider(indent: 16, endIndent: 16),
                        ListTile(
                          leading: const Icon(Icons.verified_outlined),
                          title: const Text('Estado'),
                          subtitle: Text(
                            operationLabels[item.syncState] ??
                                (item.editable
                                    ? (item.trash
                                          ? 'Inactivo · Excluido de totales'
                                          : 'Activo · Confirmado')
                                    : 'Sin identificador · normaliza desde Ajustes'),
                          ),
                        ),
                        if ([
                          item.createdAt,
                          item.updatedAt,
                          item.deletedAt,
                        ].any((date) => date != null)) ...[
                          const Divider(indent: 16, endIndent: 16),
                          ListTile(
                            leading: const Icon(Icons.history_rounded),
                            title: const Text('Historial del registro'),
                            subtitle: Text(
                              [
                                if (item.createdAt != null)
                                  'Alta · ${seenAt(item.createdAt)}',
                                if (item.updatedAt != null)
                                  'Última edición · ${seenAt(item.updatedAt)}',
                                if (item.deletedAt != null)
                                  'Desactivación · ${seenAt(item.deletedAt)}',
                              ].join('\n'),
                            ),
                          ),
                        ],
                        if (item.revision != null) ...[
                          const Divider(indent: 16, endIndent: 16),
                          ListTile(
                            leading: const Icon(Icons.tag_rounded),
                            title: const Text('Revisión confirmada'),
                            subtitle: SelectableText(item.revision!),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (item.editable && item.syncState != 'conflict') ...[
                  const SizedBox(height: 18),
                  if (!item.trash) ...[
                    FilledButton.icon(
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Editar'),
                      onPressed: _busy
                          ? null
                          : () => editMovement(context, item: item),
                    ),
                    const SizedBox(height: 10),
                  ],
                  OutlinedButton.icon(
                    style: !item.trash
                        ? OutlinedButton.styleFrom(
                            foregroundColor: palette.expense,
                            side: BorderSide(
                              color: palette.expense.withValues(alpha: 0.5),
                            ),
                          )
                        : null,
                    icon: Icon(
                      item.trash
                          ? Icons.restore_from_trash_rounded
                          : Icons.delete_outline_rounded,
                    ),
                    label: Text(item.trash ? 'Restaurar' : 'Desactivar'),
                    onPressed: _busy ? null : () => change(item, ledger),
                  ),
                ],
              ],
            ),
    );
  }
}

class TrashPage extends ConsumerWidget {
  const TrashPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ledger = ref.watch(controllerProvider);
    final cache = ledger.cache;
    final projected = cache?.projected ?? [];
    final pendingRestores = (cache?.confirmed ?? [])
        .where((m) => m.trash)
        .map((m) => m.key)
        .toSet();
    final items =
        projected
            .where(
              (m) =>
                  m.trash ||
                  m.syncState != null && pendingRestores.contains(m.key),
            )
            .toList()
          ..sort((a, b) => b.orderDate.compareTo(a.orderDate));
    final palette = AppPalette.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Inactivos')),
      body: items.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(16),
              child: EmptyView(
                cache?.loaded == true
                    ? 'No hay movimientos inactivos.'
                    : 'Conecta para cargar los inactivos.',
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: items.length,
              itemBuilder: (_, index) {
                final item = items[index];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MovementTile(
                      item: item,
                      ledger: ledger,
                      onTap: () => showMovement(context, item.key),
                    ),
                    if (item.syncState != null)
                      Padding(
                        padding: const EdgeInsets.only(left: 4, bottom: 12),
                        child: StatusPill(
                          label: item.trash
                              ? 'Traslado o cambio pendiente'
                              : 'Restauración pendiente',
                          color: palette.onWarningContainer,
                          backgroundColor: palette.warningContainer,
                          icon: Icons.schedule_rounded,
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}

class MovementEditor extends ConsumerStatefulWidget {
  const MovementEditor({super.key, this.item, this.resolution = false});
  final Movement? item;
  final bool resolution;

  @override
  ConsumerState<MovementEditor> createState() => _MovementEditorState();
}

class _MovementEditorState extends ConsumerState<MovementEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _category, _amount, _description;
  late final FocusNode _categoryFocus;
  late String _kind, _day;
  bool _dirty = false, _saving = false;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _kind = item?.kind ?? 'Salida';
    _day = item?.day ?? isoDay(DateTime.now());
    _category = TextEditingController(text: item?.category);
    _amount = TextEditingController(
      text: item == null ? '' : decimalAmount(item.cents),
    );
    _description = TextEditingController(text: item?.description);
    _categoryFocus = FocusNode();
  }

  @override
  void dispose() {
    _category.dispose();
    _amount.dispose();
    _description.dispose();
    _categoryFocus.dispose();
    super.dispose();
  }

  void _changed() {
    if (!_dirty) setState(() => _dirty = true);
  }

  Future<void> _save(LedgerController ledger) async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      if (_day.compareTo(isoDay(DateTime.now())) > 0 &&
          !await confirm(
            context,
            'Fecha futura',
            'El movimiento se registrará con fecha $_day.',
            'Continuar',
          )) {
        return;
      }
      final original = widget.item;
      final item = Movement(
        key: original?.key ?? const Uuid().v4(),
        day: _day,
        kind: _kind,
        category: _category.text.trim(),
        cents: parseAmount(_amount.text),
        description: _description.text.trim(),
        revision: original?.revision,
        period: original?.period,
        trash: original?.trash ?? false,
      );
      if (!widget.resolution) {
        final changed = {
          for (final e in item.fields.entries)
            if (e.value != original?.fields[e.key]) e.key: e.value,
        };
        if (original == null) {
          await ledger.queue(OperationKind.create, item);
        } else if (changed.isNotEmpty) {
          await ledger.queue(OperationKind.update, original, changed);
        }
      }
      if (mounted) {
        if (!widget.resolution) feedback(context, 'Guardado en dispositivo.');
        Navigator.pop(context, item);
      }
    } catch (error) {
      if (mounted) feedback(context, safeError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ledger = ref.watch(controllerProvider);
    final cache = ledger.cache;
    final catalog = cache?.catalog ?? Catalog({});
    final options = catalog.options(_kind);
    final maxDescription =
        int.tryParse(cache?.meta['max_description'] ?? '') ?? 500;
    final recent =
        (cache?.projected ?? []).where((item) => item.kind == _kind).toList()
          ..sort((a, b) => b.orderDate.compareTo(a.orderDate));
    final suggested = recent
        .map((item) => item.category)
        .where(options.contains)
        .toSet()
        .take(4);
    final palette = AppPalette.of(context);
    final isIncome = _kind == 'Entrada';
    final accent = isIncome ? palette.income : palette.expense;
    final accentContainer = isIncome
        ? palette.incomeContainer
        : palette.expenseContainer;
    final accentBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: accent, width: 1.8),
    );
    return PopScope<Movement>(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (popped, _) async {
        if (!popped &&
            !_saving &&
            await confirm(
              context,
              'Descartar edición',
              'Se perderán los cambios de este formulario.',
              'Descartar',
              destructive: true,
            ) &&
            context.mounted) {
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.item == null ? 'Nuevo movimiento' : 'Editar movimiento',
          ),
        ),
        body: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              if (widget.item?.syncState != null) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: StatusPill(
                    label: operationLabels[widget.item?.syncState] ?? '',
                    color: palette.onWarningContainer,
                    backgroundColor: palette.warningContainer,
                    icon: Icons.schedule_rounded,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              KindSegmentedToggle(
                value: _kind,
                onChanged: (value) => setState(() {
                  _kind = value;
                  _dirty = true;
                }),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _amount,
                style: tabular(
                  TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
                decoration: InputDecoration(
                  labelText: 'Monto',
                  prefixText: 'S/ ',
                  prefixStyle: tabular(
                    TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: accent,
                    ),
                  ),
                  floatingLabelStyle: TextStyle(
                    color: accent,
                    fontWeight: FontWeight.w700,
                  ),
                  focusedBorder: accentBorder,
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => _changed(),
                validator: (value) {
                  try {
                    parseAmount(value ?? '');
                    return null;
                  } on FormatException catch (error) {
                    return error.message;
                  }
                },
              ),
              const SizedBox(height: 14),
              RawAutocomplete<String>(
                textEditingController: _category,
                focusNode: _categoryFocus,
                optionsBuilder: (input) => options.where(
                  (name) =>
                      name.toLowerCase().contains(input.text.toLowerCase()),
                ),
                onSelected: (_) => _changed(),
                fieldViewBuilder: (context, controller, focus, submit) =>
                    TextFormField(
                      controller: controller,
                      focusNode: focus,
                      decoration: InputDecoration(
                        labelText: 'Categoría',
                        prefixIcon: Icon(
                          categoryIcon(controller.text, _kind),
                          color: accent,
                        ),
                        floatingLabelStyle: TextStyle(
                          color: accent,
                          fontWeight: FontWeight.w600,
                        ),
                        focusedBorder: accentBorder,
                      ),
                      maxLength: 160,
                      onChanged: (_) => _changed(),
                      onFieldSubmitted: (_) => submit(),
                      validator: (value) {
                        final category = value?.trim() ?? '';
                        if (category.isEmpty) return 'Elige una categoría.';
                        final historical =
                            widget.item?.category == category &&
                            widget.item?.kind == _kind;
                        if (!catalog.free &&
                            !historical &&
                            !options.contains(category)) {
                          return 'Elige una categoría de Sheets.';
                        }
                        return null;
                      },
                    ),
                optionsViewBuilder: (context, select, matches) => Align(
                  alignment: Alignment.topLeft,
                  child: Material(
                    elevation: 6,
                    color: palette.surfaceCard,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: palette.border),
                    ),
                    child: SizedBox(
                      width: (MediaQuery.sizeOf(context).width - 32)
                          .clamp(120, 480)
                          .toDouble(),
                      height: 190,
                      child: ListView(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        children: [
                          for (final name in matches)
                            ListTile(
                              leading: CircleAvatar(
                                radius: 16,
                                backgroundColor: accentContainer,
                                child: Icon(
                                  categoryIcon(name, _kind),
                                  size: 16,
                                  color: accent,
                                ),
                              ),
                              title: Text(name),
                              subtitle: Text(_kind),
                              onTap: () => select(name),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (suggested.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Sugerencias recientes',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final option in suggested)
                      ActionChip(
                        avatar: Icon(
                          categoryIcon(option, _kind),
                          size: 16,
                          color: accent,
                        ),
                        label: Text(option),
                        onPressed: () {
                          _category.text = option;
                          _changed();
                        },
                      ),
                  ],
                ),
              ],
              if (options.isEmpty && !catalog.free) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: palette.warningContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Para agregar categorías, actualiza el catálogo autorizado en Google Sheets.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: palette.onWarningContainer,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  backgroundColor: palette.surfaceCard,
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 15,
                  ),
                ),
                icon: Icon(Icons.calendar_today_rounded, color: accent),
                label: Text(
                  _day.isEmpty
                      ? 'Sin fecha exacta · ${widget.item?.period}'
                      : 'Fecha contable · $_day',
                ),
                onPressed: () async {
                  final value = await showDatePicker(
                    context: context,
                    initialDate: _day.isEmpty
                        ? DateTime.now()
                        : DateTime.parse(_day),
                    firstDate: DateTime(1),
                    lastDate: DateTime(9999, 12, 31),
                  );
                  if (value != null && mounted) {
                    setState(() {
                      _day = isoDay(value);
                      _dirty = true;
                    });
                  }
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _description,
                maxLength: maxDescription,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: 'Descripción opcional',
                  alignLabelWithHint: true,
                  focusedBorder: accentBorder,
                  floatingLabelStyle: TextStyle(
                    color: accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onChanged: (_) => _changed(),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: accent.withValues(alpha: 0.55),
                    disabledForegroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _saving ? null : () => _save(ledger),
                  child: _saving
                      ? const Row(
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
                            SizedBox(width: 10),
                            Text('Guardando…'),
                          ],
                        )
                      : Text(
                          widget.resolution ? 'Usar esta versión' : 'Guardar',
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
