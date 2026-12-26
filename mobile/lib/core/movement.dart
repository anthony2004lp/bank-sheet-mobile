import 'package:intl/intl.dart';

typedef Json = Map<String, dynamic>;

enum OperationKind { create, update, delete, restore }

const operationLabels = {
  'pending': 'Guardado en dispositivo',
  'sending': 'Enviando',
  'retry': 'En espera de reintento',
  'conflict': 'Conflicto',
  'attention': 'Requiere atención',
  'synced': 'Sincronizado',
};

String decimalAmount(int cents) =>
    '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';

int parseAmount(String source) {
  final text = source.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d{1,10}(\.\d{1,2})?$').hasMatch(text)) {
    throw const FormatException('Ingresa un monto con hasta dos decimales.');
  }
  final parts = text.split('.');
  final value =
      int.parse(parts.first) * 100 +
      (parts.length == 2 ? int.parse(parts.last.padRight(2, '0')) : 0);
  if (value <= 0) {
    throw const FormatException('El monto debe ser mayor que cero.');
  }
  return value;
}

final _grouping = NumberFormat.decimalPattern('es_PE');

String money(int cents) {
  final absolute = cents.abs();
  return '${cents < 0 ? '−' : ''}S/ ${_grouping.format(absolute ~/ 100)}'
      '.${(absolute % 100).toString().padLeft(2, '0')}';
}

String isoDay(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

class Movement {
  const Movement({
    required this.key,
    required this.day,
    required this.kind,
    required this.category,
    required this.cents,
    required this.description,
    this.revision,
    this.period,
    this.createdAt,
    this.updatedAt,
    this.deletedAt,
    this.trash = false,
    this.editable = true,
    this.syncState,
  });

  factory Movement.fromJson(Json json) {
    final id = json['id'] as String?;
    final day = json['fecha'] as String? ?? '';
    final period = json['periodo'] as String?;
    final kind = json['tipo'] as String;
    final state = json['estado'] as String;
    if ((day.isEmpty
            ? !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(period ?? '')
            : isoDay(DateTime.parse(day)) != day) ||
        !{'Entrada', 'Salida'}.contains(kind) ||
        !{'activo', 'papelera'}.contains(state)) {
      throw const FormatException('Movimiento inválido');
    }
    return Movement(
      key: id ?? json['local_key'] as String,
      day: day,
      kind: kind,
      category: json['categoria'] as String,
      cents: parseAmount(json['monto'] as String),
      description: json['descripcion'] as String,
      revision: json['revision'] as String?,
      period: period,
      createdAt: json['created_at'] as String?,
      updatedAt: json['updated_at'] as String?,
      deletedAt: json['deleted_at'] as String?,
      trash: state == 'papelera',
      editable: json['editable'] as bool? ?? id != null,
    );
  }

  final String key, day, kind, category, description;
  final int cents;
  final String? revision, syncState;
  final String? period, createdAt, updatedAt, deletedAt;
  final bool trash, editable;

  int get impact => kind == 'Entrada' ? cents : -cents;
  String get month => period ?? day.substring(0, 7);
  String get orderDate => day.isEmpty ? month : day;
  String get calendarLabel =>
      day.isEmpty ? 'Periodo $month · Sin fecha exacta' : day;

  Json get fields => {
    'fecha': day.isEmpty ? null : day,
    'tipo': kind,
    'categoria': category,
    'monto': decimalAmount(cents),
    'descripcion': description,
  };

  Json get json => {
    ...fields,
    'id': editable ? key : null,
    'local_key': key,
    'revision': revision,
    'periodo': period,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'deleted_at': deletedAt,
    'estado': trash ? 'papelera' : 'activo',
    'editable': editable,
  };

  Movement project(Json changes, bool inTrash, String state) {
    final updated = Movement.fromJson({...json, ...changes});
    return Movement(
      key: key,
      day: updated.day,
      kind: updated.kind,
      category: updated.category,
      cents: updated.cents,
      description: updated.description,
      revision: revision,
      period: updated.day != day && updated.day.isNotEmpty
          ? updated.day.substring(0, 7)
          : period,
      createdAt: createdAt,
      updatedAt: updatedAt,
      deletedAt: deletedAt,
      editable: editable,
      trash: inTrash,
      syncState: state,
    );
  }
}

class Catalog {
  Catalog(this.data);
  final Json data;
  bool get free => data['allow_free'] == true;
  List<String> options(String kind) =>
      ((data['items'] as List?) ?? const [])
          .where((item) => item['tipo'] == null || item['tipo'] == kind)
          .map((item) => item['categoria'] as String)
          .toSet()
          .toList()
        ..sort();
}

class Totals {
  int income = 0;
  int expense = 0;
  int count = 0;
  final categories = <String, int>{};
  final months = <String, (int, int)>{};
  int get net => income - expense;

  Totals(Iterable<Movement> items) {
    for (final item in items.where((m) => !m.trash)) {
      count++;
      final month = item.month;
      final (entries, exits) = months[month] ?? (0, 0);
      if (item.kind == 'Entrada') {
        income += item.cents;
        months[month] = (entries + item.cents, exits);
      } else {
        expense += item.cents;
        months[month] = (entries, exits + item.cents);
      }
      categories.update(
        '${item.kind} · ${item.category}',
        (sum) => sum + item.cents,
        ifAbsent: () => item.cents,
      );
    }
  }
}
