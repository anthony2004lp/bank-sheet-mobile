# Rediseño Visual Fintech — `mobile/` (`bank-sheet-mobile`)

Fecha: 2026-12-26

Alcance: **Exclusivamente capa visual** dentro de `mobile/lib/` (Material 3, paleta azul y rojo, temas claro y oscuro).

---

## 1. Mapeo de nombres del proyecto real

Al inspeccionar el repositorio antes de editar, se confirmó que `mobile/` usa la siguiente estructura real (sin `lib/config.dart`, `ApiService` ni `Movimiento` con esos nombres):

| Referencia del prompt | Ubicación real en `mobile/lib/` | Estado |
|---|---|---|
| `backend/` | `backend/` | **Sin cambios** |
| `lib/config.dart` | `lib/core/sync.dart` (`Connection`, `CredentialsStore`) | **Sin cambios** |
| `ApiService` | `lib/core/sync.dart` (`LedgerApi`, `SyncCoordinator`) | **Sin cambios** |
| `Movimiento` | `lib/core/movement.dart` (`Movement`, `Catalog`, `Totals`) | **Sin cambios** |
| Persistencia local | `lib/core/store.dart` (`LocalStore`, `QueueItem`, `Conflict`, `CacheView`) | **Sin cambios** |
| Gestión de estado | `lib/core/controller.dart` (`LedgerController`, `controllerProvider`, `storeProvider`) | **Sin cambios** |
| `pubspec.yaml` | `mobile/pubspec.yaml` | **Sin cambios** |
| `HomeScreen` | `lib/app.dart` (`LedgerHome`) + `lib/features/overview.dart` (`DashboardPage`) | Solo capa visual |
| `NuevoMovimientoSheet` / `FormScreen` | `lib/features/movements.dart` (`MovementEditor`) | Solo capa visual |

---

## 2. Archivos nuevos creados (puramente UI)

| Ruta | Descripción |
|---|---|
| `mobile/lib/theme/app_theme.dart` | Define `AppPalette` (`ThemeExtension<AppPalette>`), `AppTheme.light()` y `AppTheme.dark()` con Material 3, paleta azul/rojo calibrada, `InputDecorationTheme` (`BorderRadius` 14), `CardThemeData`, `NavigationBarThemeData`, helper `tabular(TextStyle)` (`FontFeature.tabularFigures()`) y mapeo `categoryIcon(category, kind)` para íconos circulares por categoría. |
| `mobile/lib/widgets/fintech_widgets.dart` | Widgets de presentación reutilizables que solo reciben datos ya calculados y callbacks: `BalanceCard`, `KindSegmentedToggle`, `MetricCard`, `SectionHeader`, `FintechErrorBanner`, `FintechFab`, `LoadingView` y `StatusPill`. |

---

## 3. Archivos modificados (solo visual)

| Ruta | Cambios visuales aplicados |
|---|---|
| `mobile/lib/app.dart` | Se reemplazó el tema verde semilla por `AppTheme.light()` / `AppTheme.dark()`. Se añadió el botón toggle sol/luna en el `AppBar` de `LedgerHome` reutilizando la preferencia existente `ledger.preference('theme', ...)` (sin añadir estado paralelo ni lógica nueva; alterna al instante según `Theme.of(context).brightness`). Se incorporaron `LoadingView`, `FintechErrorBanner`, `FintechFab`, íconos `selectedIcon` en `NavigationBar` y cabecera con insignia bancaria en la pestaña `Inicio`. Se mantuvieron intactas rutas, `IndexedStack`, `onPressed`, `tooltip` y `didChangeAppLifecycleState`. |
| `mobile/lib/features/common.dart` | Se rediseñaron `DataStatus` (tarjeta compacta con estado semántico por color e insignia de pendientes), `MovementTile` (tarjeta redondeada con ícono circular de categoría, título, subtítulo descripción + fecha, `StatusPill` opcional y monto alineado a la derecha con `FontFeature.tabularFigures()` en azul/rojo) y `EmptyView` (contenedor centrado con ícono circular). `seenAt`, `confirm`, `feedback` y `safeError` conservaron exactamente sus firmas, botones (`OutlinedButton` / `FilledButton`) y comportamiento. |
| `mobile/lib/features/overview.dart` | En `DashboardPage` se integró `BalanceCard` (gradiente azul profundo, `BorderRadius` 20, sombra suave, monto principal tabular, proyección condicional y subtotales de Entradas y Salidas con íconos en contenedor circular dentro de la tarjeta). `Metrics` pasó a una grilla 2×2 de `MetricCard`. `MonthChart` y `CategoryChart` se presentaron en tarjetas con bordes sutiles, barras redondeadas azul/rojo, leyenda clara y líneas de progreso semánticas. `StatisticsPage` agrupó los filtros en tarjeta y mantuvo intactos los cálculos, filtros y selectores. |
| `mobile/lib/features/movements.dart` | En `MovementsPage` se estilizó el buscador, el panel `Filtros y orden` y la alineación de tarjetas. En `MovementDetails` se añadió tarjeta cabecera con ícono de categoría, monto tabular y sección agrupada de detalles (conservando `FilledButton` `Editar` y `OutlinedButton` `Desactivar`/`Restaurar` requeridos por `integration_test/offline_flow_test.dart`). En `TrashPage` se añadieron márgenes y `StatusPill` de estado pendiente. En `MovementEditor` se sustituyó visualmente el selector de tipo por `KindSegmentedToggle` (acento azul para `Entrada`, rojo para `Salida`, misma variable `_kind`), se dio formato tabular con prefijo `S/ ` al monto, bordes `BorderRadius` 14, chips de sugerencias con ícono, botón de fecha estilizado y botón principal de ancho completo con `CircularProgressIndicator` pequeño vinculado al mismo booleano `_saving`. Se conservaron intactos todos los `validator`, `PopScope`, `RawAutocomplete`, `_save()` y llamadas a `ledger.queue(...)`. |
| `mobile/lib/features/settings.dart` | Se agruparon `SettingsPage`, `SupportPage`, `SyncPage`, `_OperationTile` y `ConflictPage` en tarjetas limpias Material 3 con íconos en contenedores redondeados (`_SettingsIcon`), cabecera con gradiente para el modo `setup`, indicador de carga en `Guardar y conectar`, banner ámbar para advertencias de Sheets y tarjetas comparativas con badge `Diferencia` en resolución de conflictos. Toda la lógica de conexión, preferencias, sincronización, normalización y conflictos permaneció intacta. |

---

## 4. Paleta de colores aplicada

| Token | Modo Claro (`ThemeMode.light`) | Modo Oscuro (`ThemeMode.dark`) |
|---|---|---|
| Azul principal (marca / estructura) | `#0F2C59` | `#3B82F6` |
| Azul acento / Entradas | `#1565C0` | `#60A5FA` |
| Rojo principal / Salidas / Alertas | `#C62828` (acento hero `#D32F2F`) | `#EF5350` |
| Fondo de pantalla | `#F5F7FA` | `#0B0F17` |
| Tarjetas / Superficies | `#FFFFFF` | `#131A26` |
| Texto principal | `#111827` | `#F9FAFB` |
| Texto secundario | `#4B5563` | `#9CA3AF` |
| Bordes sutiles | `#E2E8F0` | `#243044` |

---

## 5. Confirmación de integridad (lógica NO alterada)

Se verificó explícitamente con `git status --short`, `git diff --name-only` y `git diff -- backend/ mobile/pubspec.yaml mobile/lib/core/ mobile/lib/main.dart mobile/test/ mobile/integration_test/`:

- **0 cambios** en `backend/`
- **0 cambios** en `mobile/pubspec.yaml` (no se agregaron dependencias)
- **0 cambios** en `mobile/lib/main.dart`
- **0 cambios** en `mobile/lib/core/` (`controller.dart`, `movement.dart`, `store.dart`, `sync.dart`)
- **0 cambios** en `mobile/test/` ni `mobile/integration_test/`
- **0 cambios** en firmas públicas de widgets, constructores, parámetros, validadores (`validator`), llamadas HTTP, persistencia local, cálculos de `Totals`, filtros, ordenamientos o llamadas a `Navigator`.
- Nota sobre el toggle de tema: `LedgerController` ya gestionaba `ledger.theme` y `ledger.preference('theme', value)` sin disparar red ni alterar lógica de negocio. Se reutilizó ese mecanismo existente en el `IconButton` del `AppBar` de `LedgerHome` para mantener sincronizado el selector de `Ajustes` y persistir la preferencia, sin añadir un `ValueNotifier` paralelo que pudiera desincronizarse.

---

## 6. Resultados de validación

### `flutter analyze` (en `mobile/`)

```text
Analyzing mobile...
No issues found! (ran in 10.8s)
```

- **0 errores**
- **0 advertencias**
- **0 `info`**

### `flutter test` (en `mobile/`)

```text
00:00 +0: loading test/store_test.dart
00:00 +0: test/store_test.dart: Importes en céntimos y validación de precisión
00:00 +1: test/store_test.dart: La foto incompleta conserva la foto anterior y la cola
00:00 +2: test/sync_test.dart: Un timeout tras aplicar conserva el UUID y evita un alta duplicada
00:00 +3: test/store_test.dart: Retiene ENVIANDO y el mismo UUID tras reabrir
00:00 +4: test/store_test.dart: Retiene ENVIANDO y el mismo UUID tras reabrir
00:00 +5: test/store_test.dart: La revisión de una operación confirmada alimenta al dependiente
00:00 +6: All tests passed!
```

### `git status --short`

```text
 M mobile/lib/app.dart
 M mobile/lib/features/common.dart
 M mobile/lib/features/movements.dart
 M mobile/lib/features/overview.dart
 M mobile/lib/features/settings.dart
?? docs/REDISENO_UI_FINTECH.md
?? mobile/lib/theme/
?? mobile/lib/widgets/
```
