# Guía de carga de movimientos locales

Esta guía describe la carga manual futura. No importa datos reales ni automatiza la carga.

## Esquema real

La hoja `Movimientos` usa:

| Orden | Encabezado | Uso |
|---:|---|---|
| 1 | `ID` | fórmula, no sobrescribir |
| 2 | `Fecha` | fecha contable |
| 3 | `Periodo` | texto `YYYY-MM` |
| 4 | `Tipo` | `Ingreso` o `Salida` |
| 5 | `Categoría` | categoría del catálogo |
| 6 | `Descripción` | opcional |
| 7 | `Monto (S/)` | importe positivo |
| 8 | `Impacto Neto (S/)` | fórmula, no sobrescribir |
| 9 | `Saldo Acum. (S/)` | fórmula, no sobrescribir |
| 10 | `Persona / Entidad` | opcional |
| 11 | `Observaciones` | opcional |
| 12 | `BSM_ID` | UUID4 técnico |
| 13 | `BSM_CREATED_AT` | UTC técnico |
| 14 | `BSM_UPDATED_AT` | UTC técnico |
| 15 | `BSM_LAST_OP` | operación técnica |
| 16 | `BSM_ESTADO` | `ACTIVO` o `INACTIVO` |
| 17 | `BSM_DELETED_AT` | UTC técnico |

La región contable es `A4:Q599`, con encabezado en fila 4 y primera fila de datos en 5. La plantilla está en fila 600.

## Campos obligatorios y opcionales

Obligatorios para una operación válida:

- `Fecha`
- `Tipo`
- `Categoría`
- `Monto (S/)`

Opcionales:

- `Descripción`
- `Persona / Entidad`
- `Observaciones`
- `Periodo`, aunque debe coincidir con la fecha si se completa

El backend limita `Descripción` a 500 caracteres mediante la configuración actual.

## Formatos

### Fecha

El mapeo usa almacenamiento serial de Google Sheets. En la interfaz, muestra la fecha como `YYYY-MM-DD`. No pegues texto con otra forma. Verifica que la celda sea una fecha real y no texto.

`Periodo` debe ser `YYYY-MM`, por ejemplo `2026-12`.

### Importe

- número positivo;
- máximo diez dígitos enteros y dos decimales;
- sin símbolo de moneda;
- decimal con punto en el valor interno;
- se muestra con formato de soles en la hoja.

### Tipo

En la hoja se usan:

- `Ingreso`
- `Salida`

El backend convierte esas etiquetas a `Entrada` y `Salida`. `Sueldo` es alias de `Entrada`.

### Categorías permitidas

- Alimentación y Bebidas
- Auto / Vehículo
- Bebé / Aria
- Compras Personales
- Cuidado Personal
- Educación y Trámites
- Entretenimiento y Salidas
- Familia y Hogar
- Otros / Por Clasificar
- Préstamos y Deudas
- Regalos y Celebraciones
- Salud y Dental
- Servicios (Internet/Celular)
- Sueldo / Remuneración
- Tecnología y Suscripciones
- Transporte y Taxis

El catálogo actual no permite categorías libres.

## Identificadores

- `ID` no es el UUID; es una fórmula de visualización.
- `BSM_ID` sí es el UUID4 técnico.
- `BSM_ID` debe ser único entre movimientos activos y en papelera.
- `BSM_CREATED_AT`, `BSM_UPDATED_AT`, `BSM_LAST_OP` y `BSM_DELETED_AT` deben mantenerse como metadatos técnicos.

Para movimientos pegados sin `BSM_ID`, el procedimiento aprobado de normalización puede asignar UUID. No se debe inventar un UUID manualmente.

## Fórmulas que no deben sobrescribirse

### Plantilla fila 600

`ID`:

```text
=IF(G600="","","M-"&TEXT(ROW()-4,"000"))
```

`Impacto Neto (S/)`:

```text
=IF($P600="INACTIVO",0,IF(OR(D600="",G600=""),"",IF(D600="Salida",-G600,G600)))
```

`Saldo Acum. (S/)`:

```text
=IF(H600="","",I599+H600)
```

En la primera fila, el saldo se ajusta a la fórmula relativa correspondiente. No pegar valores sobre `ID`, `Impacto Neto` o `Saldo Acum.`.

No modificar `Dashboard` ni `Resumen_Mensual`. Sus fórmulas están selladas por huellas del proyecto.

## Procedimiento recomendado

1. Exportar una copia de `Movimientos` antes de tocar el archivo.
2. Preparar el archivo local con las columnas lógicas en el mismo orden.
3. Validar fechas, tipos, categorías, importes y duplicados.
4. Pegar únicamente datos lógicos en filas libres de la región.
5. Dejar `ID`, `Impacto Neto`, `Saldo Acum.` y metadatos técnicos intactos.
6. Revisar la primera fila y una fila intermedia.
7. Ejecutar la normalización aprobada para asignar UUID si corresponde.
8. Conciliar antes de cerrar la carga.

## Validación de duplicados

El backend rechaza UUID duplicados en `BSM_ID`, pero no identifica duplicados por contenido financiero. Antes de pegar:

- eliminar filas completamente repetidas;
- comprobar `Fecha + Tipo + Categoría + Monto + Descripción`;
- revisar movimientos similares en el mismo día;
- comprobar que `BSM_ID` no se repite.

## Conciliación

Antes de la carga, registrar:

- cantidad de movimientos activos;
- suma de entradas;
- suma de salidas;
- saldo neto;
- totales por mes;
- totales por categoría;
- saldo acumulado final.

Después:

- comparar cantidad esperada;
- verificar que entradas/salidas aumentaron exactamente por los nuevos datos;
- confirmar que el saldo neto esperado coincide;
- confirmar que los totales por mes y categoría coinciden;
- verificar que el último `Saldo Acum.` coincide con la suma de impactos;
- comprobar que `Dashboard` y `Resumen_Mensual` siguen sin cambios no autorizados.

No realizar esta carga hasta que se haya revisado manualmente el archivo local y el procedimiento aprobado.
