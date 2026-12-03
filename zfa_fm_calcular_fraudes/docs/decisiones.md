# Decisiones funcionales recibidas

## Interfaz (Eliza, 18/11/2026)

Se elimina `IV_ID_PROCESO_ATR`: solo se comprobaba que viniera informado.

## Varios cálculos en el periodo (Aleix, 01/12/2026)

No es descarte (fuera el `0109`). Se usan todos los cálculos que solapan: el
consumo se reparte por días con los precios de cada uno; descuentos e
IEE/IEH, por cálculo; una sola factura. Los cálculos manuales no cuentan
como original.

## Expediente y periodo ya facturado (Aleix, 03/12/2026)

- Un expediente puede tener más de una factura: fuera el control de
  expediente repetido (`1006`).
- Si el CUPS tiene una factura manual en el periodo, total o parcialmente,
  error `1009` "periodo ya facturado" → gestión manual. Se mira cualquier
  cálculo manual (`ABRVORG 06`) sin anular de cualquier contrato de la
  instalación.

## Producción solo en simulación (reunión 03/12/2026, correo de Eliza)

- Anomalías y Fraudes llamará en producción en modo simulación y, además,
  SAP simula siempre, venga como venga `IV_SOLO_CALCULO`.
- Interruptor `ZFA_FRAUDES_FACTURAR` en STVARV: solo con `X` se factura;
  sin él, simulación. La facturación definitiva necesita aprobación tras
  las pruebas en producción.
- El aplicativo deja el estado "Pendiente Emitir Factura" con motivo
  "Factura Simulada" y mostrará el importe como **suma de los importes de
  `ET_LINEAS`** (incluida la línea `IV`, que es la cuota de IVA).

## Facturación parcial (Aleix, 03/12/2026)

Parcial = los cálculos originales no cubren todo el periodo del
expediente. Modo `FACTURACION PARCIAL` / `SIMULACION PARCIAL`; si los
cubren, `TOTAL`. El consumo se sigue repartiendo entre los días con cálculo.

## Modo del solo cálculo (Eliza, 19/11/2026)

`0010` (solo cálculo) → `FACTURACION PARCIAL` (cambiado a **`SIMULACION`**
el 03/12 para no confundirlo con facturar parte del periodo, y luego a
**`SIMULACION TOTAL` / `SIMULACION PARCIAL`** según lo que saldría al
facturar, Aleix 03/12); los códigos con factura
(`0000`, `0001`, `0003`, `0004`) → `FACTURACION TOTAL`.

## Decimales (Aleix, 18/11/2026)

Cantidades y precios con 6 decimales: en `ET_LINEAS` el precio salía con 3
(0,115 en vez de 0,1149) y no cuadraba cantidad × precio con el importe.
Internamente la cantidad pasa a 6 decimales y el precio sigue con 8; los
importes, a 2 (moneda).

## Caducidad (David Villa, 16/11/2026)

Tabla parametrizable por provincia (código oficial + descripción) con, en
**meses**, por sector (gas / electricidad) y tipo de factura (fraude /
anomalía):
- **Periodicidad**: hoy 9999 en fraudes y 12 en anomalías (toda España).
- **Antigüedad**: hoy 60, salvo Barcelona y Gerona, que tienen 36.

El tipo sale de `IV_TIPO_FACTURA_ATR` (fraude `11`/`FR`, anomalía `06`/`AN`);
la provincia, de la dirección del suministro. Si caduca parte del periodo,
se prorratea el consumo por días (caducidad parcial).

Sin respuesta a las dudas, lo suponemos nosotros (16/11):
- **Antigüedad** desde hoy (fecha de facturación): `fecha_hasta` anterior a
  hoy − N meses → `0111` (caducado); solo `fecha_desde` → `0112` (parcial).
- **Periodicidad**: máximo de meses refacturables hasta `fecha_hasta`; si
  el periodo es más largo → `0112`.
- **Provincia**: `ISU_ADDRESS_PROVIDE` de la instalación → dos primeros
  dígitos de `EADRDAT-POST_CODE1` (`EADRDAT` no tiene `REGION`). Sin provincia o sin fila → `2010`.
- El prorrateo de la parte caducada va con los parciales (fase 2).

## Respuestas de Aleix (12/11/2026)

| Pregunta | Respuesta | En el código |
|---|---|---|
| `FACTURACION PARCIAL` | No se automatiza: solo totales | No se devuelve |
| `DESCARTE - EMPLEADO` | `EANLH-TARIFTYP` `E_EMPLE` / `G_EMPLE` en las fechas | Descarte `0110` |
| `DESCARTE - NO TITULAR` | Lo detecta la IA (interlocutor distinto) | Nada en SAP |
| `DESCARTE - CADUCADO` | Eliza (16/11), definición de David: "periodo de irregularidad totalmente prescrito legalmente" | Sin implementar. Si es solo por fechas, SAP lo puede detectar (`fecha_hasta` anterior al plazo de prescripción). Falta: plazo, fecha de referencia y si es igual en luz y gas |
| Status del PDoc | Pasar a `01`. Hoy lo hace una query cambiando el status en `EIDESWTDOC` | `actualizar_pdoc`: `PROC_REF` = `EIDESWTDOC-SWITCHNUM`; las ATR de fraude están en `02` (No/Error). Con `CL_ISU_IDE_SWITCHDOC` (`SELECT` → `SET_STATUS` → `SAVE` → `CLOSE`) solo si está en `02` y solo al emitir factura (`0000`/`0001`/`0003`). Si falla, `0004` (o `0003` con aviso). Probado en QA (PRUEBA028). Pendiente que Aleix confirme si también en descartes |
| Importe con IVA sin contabilizar | Cree que no se puede | Sí se puede: réplica del R413; PRUEBA021 = PRUEBA020 (14,62 €) |

## Respuestas de Aleix (09/11/2026)

| Pregunta | Respuesta | En el código |
|---|---|---|
| Operando de reposición (2.6) | `E_REPOSICI` (luz) / `G_REPOSICI` (gas) | `ETTIFN` con el operando de la división vigente en el periodo → `0106` |
| Derecho al olvido | Cualquier fila de `ZCO_T_OFUSC_CLIE` | Sin filtro por `PROCESADO` |
| Vulnerable | `FKKVKP-ZZVULNERABLE_CC` con valor; esencial si `EANL-ZZVITAL` ≠ `00` | Ya no se mira `EANL-ZZVULNERABLE` |
| Factura ATR y CUPS | Validar que la factura ATR sea del CUPS | `/IDXGC/PRST_INHD-ANLAGE` = instalación del contrato (la del CUPS ya validado) → si no, `1004`. `/IDXGC/PRST_CHRG-EXT_UI` va vacío en QA (4 millones de filas sin informar) |

Pendiente de Eliza: FACTURACION PARCIAL, EMPLEADO / CADUCADO / NO TITULAR
y status del PDoc.

## Solo cálculo con IVA (06/11/2026)

Los cálculos que se devuelven sin facturar (`IV_SOLO_CALCULO`) tienen que ir
**con IVA**. Se calcula con `CALCULATE_TAX_FROM_NET_AMOUNT` por indicador.

Prueba 21 (11/11): `ERCHZ-MWSKZ` y `ERCHZ-TWAERS` vienen vacíos en BD (el
indicador lo pone la facturación). Ahora:
- `MWSKZ`: réplica del evento **R413** (`ZFA_FM_ISU_SAMPLE_R413`, FQEVENTS),
  que es quien fija el IVA al facturar:
  1. Solo líneas con `BUCHREL = X`.
  2. `ISU_TAX_DETERMINE_CODE_SELECT` (APPLK `R`, sociedad, división,
     `KOFIZ`, `HVORG 0300`, `TVORG` de la línea, `FKKVKP-ASMETH`) → `ERMWSKZ`.
  3. `TE011` vigente a la fecha fiscal → `MWSKZ`. Fecha fiscal = hoy
     (contabilización), porque el cálculo manual va sin `ZRECT_FORZADO`.
  4. Transitorio `ZFA_T_EK02TRANST` (`TVORG` + `ERMWSKZ` + fechas) si se
     cumplen sus condiciones: potencia ≤ 10 (`EPOTP*`), `E_OMIEMES` del mes
     anterior > 45, persona física (CNAE 9810/9820 o `BUT000-NATPERS`).
  - No se llama al FM del evento: escribe en `ZFA_T_LOG_INDIMP` y necesita
    tablas que rellena la facturación.
  - Descartado: `ERCHZ-MWSKZ`/`ERMWSKZ` (vacíos), `DBERDZ` (vacía en QA),
    STVARV fijo (el IVA cambia por factura).
- `WAERS`: `T001-WAERS` de la sociedad del contrato.

## Respuestas de Aleix (29/10/2026)

**Factura ATR y conceptos 1923/1924 (gas):**
- Cabecera en `/IDXGC/PRST_INHD`: el nº de factura ATR es
  `CODIGOFISCALFACTURA`.
- Conceptos en `/IDXGC/PRST_CHRG`: `CONCEPTOREPERCUTIBLE` = `1923` / `1924`.
- Unión por `PROC_REF` + `PROC_STEP_REF` (clave de las dos tablas).
  Importe en `IMPORTETOTALCONCEPTOREPERCUTIB` (texto).
- `/IDXGC/PRST_INHD` tiene el índice `ZCF` por `CODIGOFISCALFACTURA`.
- `PROC_REF` es el **PDoc** (documento de proceso); `PROC_STEP_REF`, el
  paso. El CUPS está en `/IDXGC/PRST_CHRG-EXT_UI`.

**Validaciones de integridad (descartes):**

| Validación | Origen |
|---|---|
| 2.1 Periodo migrado | `EVER-XVERA = 'X'` y fecha hasta < `EVER-EINZDAT_ALT` |
| 2.2 Exención de impuestos | Contrato en `ZFA_T_CIE` para las fechas (ab–bis) |
| 2.3 Derecho al olvido | Cliente en `ZCO_T_OFUSC_CLIE` |
| 2.4 Vulnerable / esencial | `EANL-ZZVITAL` ≠ `00`, filtrando por las fechas de inicio y fin de vital |
| 2.5 Bloqueo cuenta contrato | `DFKKLOCKS`, `LOTYP = '06'`, `LOOBJ1` = vkont + gpart |
| 2.5 Bloqueo contrato | `EVER-ABRSPERR` ≠ blanco |

**Códigos de resultado:** inventados por SAP. Eliza (29/10): les valen;
solo necesitan saber qué códigos indican factura emitida y cuáles no.

## Correo de Eliza (30/10/2026)

- Confirma la lista de modos de facturación (abajo).
- Lista de facturas emitidas por factura ATR, con nº de documento,
  nº oficial, fecha desde, fecha hasta, consumo e importe → es `ET_FACTURAS`.
- Parámetro de entrada para que la IA indique si SAP hace o no la
  facturación completa → `IV_SOLO_CALCULO`.

## Modo de facturación (Eliza, Teams 29/10/2026)

Valores que espera la IA en `EV_MODO_FACTURACION`:
- `FACTURACION TOTAL`
- `FACTURACION PARCIAL`
- `DESCARTE - DERECHO AL OLVIDO`
- `DESCARTE - EMPLEADO`
- `DESCARTE - VULNERABILIDAD`
- `DESCARTE - CADUCADO`
- `DESCARTE - REPOSICION`
- `DESCARTE - ANOMALIA TP`
- `DESCARTE - NO TITULAR`

Pendiente de aclarar con Eliza: qué es `PARCIAL`, `EMPLEADO`, `CADUCADO`
y `NO TITULAR`, y qué modo llevan nuestros descartes que no están en la
lista (migrado, exención, bloqueos, sin cálculo, varios cálculos).


## Tipo de factura ATR (correo de Eliza, 27/10/2026)

- **Luz:** `06` = anomalía, `11` = fraude.
- **Gas:** la factura ATR es siempre tipo `99` y se distingue por el tipo
  de complementaria. La IA envía en `IV_TIPO_FACTURA_ATR`: `AN` = anomalía,
  `FR` = fraude (propuesta de Eliza, aceptada en SAP).
- `ORIGDOC`: fraude (`11`/`FR`) → `40`; anomalía (`06`/`AN`) → `41`.
  Antes estaba al revés en la clase (se suponía 06 = fraude).

## Respuestas de Aleix a las dudas de Héctor (26/10/2026)

1. **Facturas bloqueadas:** "Si creas la factura debería salir
   contabilizada directamente, solo en el caso de que haya un bloqueo en
   cuenta contrato que lo impida."
   → Decisión: **la factura sale contabilizada**. Las que aparta `ZCICLO`
   (ciclo > 1 año) las libera la propia RFC.
2. **Si falla la facturación:** "Devolver error y anular el cálculo".
   → Hecho: se borra con `ISU_S_MANUBILL_DELETE` y se devuelve `2007`
   (o `2008` si no se puede borrar).
3. **Consumo ATR vs total:** lo controla la IA. SAP factura el consumo que
   le llega. → Validación 1.5 eliminada.
4. **Formulario:** "No toques el formulario" → fuera de alcance.

## Correo "Averías y fraude: DF" (Eliza Grosiak, 26/10/2026, reenviado por Aleix)

Lo acordado en la reunión con la parte de la IA:

1. **Interfaz:**
   - **Fuera** `IV_DESCARTE` e `IV_MARCA_TITULAR`.
   - **Nuevo**: indicador de **Forzado** (`X` o vacío) = **factura a 0**.
     Sustituye a los dos flags (confirmado por Héctor).
2. **Fechas:** la IA ya envía la intersección.
   - Desde = máx(inicio factura ATR, inicio expediente).
   - Hasta = mín(fin factura ATR, fin expediente).
3. **Consumos (total y P1-P6):** los calcula la IA, sin tener en cuenta
   precios.
   - Con detalle por ATR: el mínimo entre el consumo del ATR y el del
     expediente para ese ATR.
   - Con el expediente agregado de varios ATR:
     - si el consumo del expediente es ≥ que la suma de los ATR, el del ATR;
     - si no, reparte el del expediente por días del ATR (de mayor a menor
       peso; a igual peso, por fecha de inicio).
   
   → La validación 1.5 "consumo ATR vs consumo total" la resuelve la IA.
4. **PDoc:** hay que confirmar que **el servicio SAP actualiza el status
   del PDoc** de la factura ATR emitida. Alcance nuevo, falta definir.
5. **Anulaciones:** la IA no las trata. Las hace el BO a mano.

## Correo de Aleix (16/10/2026)

- Solo **"Happy Path"**. Los descartes se irán incorporando según el
  volumen de cálculos manuales. Lo que no sea happy path se sigue haciendo
  como ahora.
- **Mejoras en el formulario → kanban aparte**, fuera de este desarrollo.
- **Tarifa Plana y energía reactiva**, más adelante.
  - Tarifa Plana sigue como descarte (`0107`).
  - Reactiva: pendiente de negocio (¿descarte?).

## Pendiente de aclarar

- **Status del PDoc:**
  - qué PDoc es (cómo se llega desde nº factura ATR / ID proceso);
  - a qué status;
  - con qué FM o clase.
- **Reactiva:** si el ATR trae reactiva, ¿se descarta?
