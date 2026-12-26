import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../core/controller.dart';
import '../core/movement.dart';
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
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                DataStatus(ledger),
                TextField(
                  onChanged: (value) => setState(() => _query = value),
                  decoration: const InputDecoration(
                    labelText: 'Buscar descripción',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
                ExpansionTile(
                  title: const Text('Filtros y orden'),
                  children: [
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
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _category,
                      decoration: const InputDecoration(labelText: 'Categoría'),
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
                      onChanged: (value) => setState(() => _category = value!),
                    ),
                    Wrap(
                      spacing: 4,
                      children: [
                        TextButton.icon(
                          icon: const Icon(Icons.date_range),
                          label: Text(
                            _range == null
                                ? 'Fechas'
                                : '${isoDay(_range!.start)} a ${isoDay(_range!.end)}',
                          ),
                          onPressed: () async {
                            final value = await selectRange(context, _range);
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
                          icon: const Icon(Icons.sort),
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
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Inactivos'),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const TrashPage()),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (items.isEmpty)
          SliverToBoxAdapter(
            child: EmptyView(
              ledger.cache?.loaded == true
                  ? 'No hay movimientos para estos filtros.'
                  : 'Conecta para cargar tu historial.',
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.only(bottom: 88),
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
    return Scaffold(
      appBar: AppBar(
        title: Text(
          item?.trash == true ? 'Movimiento inactivo' : 'Detalle de movimiento',
        ),
      ),
      body: item == null
          ? const EmptyView('El movimiento ya no está disponible.')
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  ledger.amount(item.impact),
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                ListTile(
                  title: Text(item.category),
                  subtitle: Text('${item.calendarLabel} · ${item.kind}'),
                ),
                ListTile(
                  title: const Text('Descripción'),
                  subtitle: Text(
                    item.description.isEmpty
                        ? 'Sin descripción'
                        : item.description,
                  ),
                ),
                ListTile(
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
                ].any((date) => date != null))
                  ListTile(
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
                if (item.revision != null)
                  ListTile(
                    title: const Text('Revisión confirmada'),
                    subtitle: SelectableText(item.revision!),
                  ),
                if (item.editable && item.syncState != 'conflict') ...[
                  if (!item.trash)
                    FilledButton.icon(
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Editar'),
                      onPressed: _busy
                          ? null
                          : () => editMovement(context, item: item),
                    ),
                  OutlinedButton.icon(
                    icon: Icon(
                      item.trash
                          ? Icons.restore_from_trash
                          : Icons.delete_outline,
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
    return Scaffold(
      appBar: AppBar(title: const Text('Inactivos')),
      body: items.isEmpty
          ? EmptyView(
              cache?.loaded == true
                  ? 'No hay movimientos inactivos.'
                  : 'Conecta para cargar los inactivos.',
            )
          : ListView.builder(
              itemCount: items.length,
              itemBuilder: (_, index) {
                final item = items[index];
                return Column(
                  children: [
                    MovementTile(
                      item: item,
                      ledger: ledger,
                      onTap: () => showMovement(context, item.key),
                    ),
                    if (item.syncState != null)
                      Text(
                        item.trash
                            ? 'Traslado o cambio pendiente'
                            : 'Restauración pendiente',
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
            padding: const EdgeInsets.all(16),
            children: [
              if (widget.item?.syncState != null)
                Text(operationLabels[widget.item?.syncState] ?? ''),
              DropdownButtonFormField<String>(
                initialValue: _kind,
                decoration: const InputDecoration(labelText: 'Tipo'),
                items: const [
                  DropdownMenuItem(value: 'Entrada', child: Text('Entrada')),
                  DropdownMenuItem(value: 'Salida', child: Text('Salida')),
                ],
                onChanged: (value) => setState(() {
                  _kind = value!;
                  _dirty = true;
                }),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.calendar_today),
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
              const SizedBox(height: 12),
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
                      decoration: const InputDecoration(labelText: 'Categoría'),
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
                    elevation: 4,
                    child: SizedBox(
                      width: (MediaQuery.sizeOf(context).width - 32)
                          .clamp(120, 480)
                          .toDouble(),
                      height: 180,
                      child: ListView(
                        children: [
                          for (final name in matches)
                            ListTile(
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
              if (suggested.isNotEmpty)
                Wrap(
                  spacing: 6,
                  children: [
                    for (final option in suggested)
                      ActionChip(
                        label: Text(option),
                        onPressed: () {
                          _category.text = option;
                          _changed();
                        },
                      ),
                  ],
                ),
              if (options.isEmpty && !catalog.free)
                const Text(
                  'Para agregar categorías, actualiza el catálogo autorizado en Google Sheets.',
                ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _amount,
                decoration: const InputDecoration(
                  labelText: 'Monto',
                  prefixText: 'S/ ',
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
              const SizedBox(height: 12),
              TextFormField(
                controller: _description,
                maxLength: maxDescription,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Descripción opcional',
                ),
                onChanged: (_) => _changed(),
              ),
              FilledButton(
                onPressed: _saving ? null : () => _save(ledger),
                child: Text(
                  _saving
                      ? 'Guardando…'
                      : widget.resolution
                      ? 'Usar esta versión'
                      : 'Guardar',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
