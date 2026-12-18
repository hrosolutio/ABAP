# zfi_fm_billing_execute — contexto (EA00, SAP_ATC_0051)

RFC `ZFI_FM_BILLING_EXECUTE`, grupo `ZFI_FG_BILL_EXEC`. Ejecutar
cálculo de facturación. **Estado: validado en QA** (15/12/2026).
Detalle narrativo completo en `README.md` y `docs/investigacion.md` de
esta carpeta — esto es un resumen operativo.

## Alcance (decisión del usuario)

`EA00` (programa `SAPLEA02`, `MODULE PAI_100` → `PROCESS_BILL_
SELECTION`) tiene 8 caminos (modo real/simulación/bigcheck × ámbito
contrato/instalación/cuenta/porción). Esta versión cubre **solo**:
cálculo **real** de **un contrato concreto** (`EBISID-VERTRAGRAD` +
`EBISID-BITRIGRAD`, FORM `CONTRACTBILLCONTRACTSIM`).

## Interfaz

| Parámetro | Dir. | Tipo | Oblig. |
|---|---|---|---|
| `I_VERTRAG` | Import | `EVER-VERTRAG` | Sí |
| `I_ABRDATS` | Import | `ETRG-ABRDATS` | Sí |
| `E_RESULT` | Export | `CHAR3` | — |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` | — (solo NOK) |
| `ET_BELNR` | Export | `T_BC_BELNR_SIM` (línea `ISU_BILLDOC_NUMBER`) | — |

## Cadena real

1. `ISU_DB_EVER_SINGLE` (`X_ACTUAL='X'`) — lee contrato. Descarta si
   sin `ANLAGE` o si `BILLFINIT` no vacío.
2. `ISU_NUMBER_GET` (objeto `'ISU_BIRUN'`) — número de tanda, siempre
   generado, no es dato de entrada.
3. **`MSG_OPEN`** (objeto `'IU00'`, `X_NO_DIALOG='X'`) — ver "Fix
   SYSTEM_FAILURE" abajo, imprescindible.
4. `ISU_ALL_TRIGG_OF_INSTALL_BILL` (`X_SIMULATION=space`, filtro
   `VERTRAG`+`ABRDATS`, `X_WRITE_NO_KPI_END='X'`) — motor real.
   `YT_BILLDOC_NUMBER` → `ET_BELNR` directo.
5. Si falla o `ET_BELNR` vacío → `NOK` (ver recuperación de mensaje
   abajo). Si OK → `COMMIT WORK`.
6. Cierre del log (`MSG_PREPARE_CLOSE`+`MSG_ACTION`+`MSG_CLOSE`), pase
   lo que pase (si no se cerró ya en el camino de error).

## Fix SYSTEM_FAILURE (crítico, no quitar)

Para contratos con periodo pendiente > 31 días en ciertas tarifas
(Tarifa Plana/PSVA, variante Z `ISU_ZV_00017`), el motor estándar
(`ISU_SCHEMA_EXECUTE` vía macro `MAC_MSG_PUTX`) lanza un aborto que,
**sin un log BAL abierto**, escapa como `SYSTEM_FAILURE` del protocolo
RFC en vez de un `NOK` (confirmado con `DESTINATION 'NONE'` +
`EXCEPTIONS SYSTEM_FAILURE`). MuleSoft no acepta esto como alternativa
a `ES_ERROR` — es un fallo real que había que arreglar, no una
limitación a documentar.

**Solución**: abrir un log de aplicación (`MSG_OPEN`, objeto `'IU00'`)
ANTES de llamar a `ISU_ALL_TRIGG_OF_INSTALL_BILL` (con `X_NO_DIALOG=
'X'`, que el programa real no necesita por ser interactivo pero
nosotros sí). Con el log abierto, el motor trata el error como
excepción normal (`GENERAL_FAULT`), igual que hace `EA00` real.

**Vías descartadas que NO funcionaron** (no las repitas):
`X_WRITE_NO_KPI_END='X'` + `DEQUEUE_ALL` (sin efecto); envolver en
`SUBMIT ... AND RETURN` a una clase+report (seguía necesitando
intervención manual y perdía el mensaje real).

## Mensaje específico vs. genérico (patrón reutilizado en otros devs)

Con el fix de arriba el error ya no rompe la RFC, pero
`ISU_SCHEMA_EXECUTE` sobrescribe `SY-MSGID`/`MSGNO` con un mensaje
genérico (`AJ 097`) antes de relanzar, perdiendo el mensaje de negocio
real (`ZFA_MC_001` 055, "Periodo superior a 31 días..."). Recuperado
leyendo el log BAL que abrimos nosotros:

1. Capturar `SY-MSG*` en variables locales (respaldo) ANTES de tocar
   nada más.
2. **Guardar y cerrar el log YA** (`MSG_PREPARE_CLOSE` + `MSG_ACTION`
   acción `'017S'` + `COMMIT WORK` + `MSG_CLOSE`) — **crítico**:
   `BAL_DB_SEARCH`/`BAL_DB_LOAD` leen de BASE DE DATOS, no del buffer
   en memoria; sin este guardado previo, la búsqueda siempre devuelve
   vacío y cae al respaldo genérico (bug real encontrado en QA).
3. `BAL_DB_SEARCH` (filtro objeto `'IU00'` + `EXTNUMBER`=billingrunno)
   → `BAL_DB_LOAD` → `BAL_LOG_MSG_READ` por mensaje (orden
   `MSGNUMBER` ascendente), primer mensaje tipo `A`/`E` con texto no
   vacío = el original.
4. Si no hay nada útil, usar el respaldo genérico (enriquecido con
   `SY-MSGV1`/`MSGV2`).

Este código (ya escrito y probado) es reutilizable tal cual para
cualquier otro desarrollo con el mismo problema (ver
`zfi_fm_billing_cancel`, que lo reutiliza con objeto `'IU02'`).

## Cómo encontrar datos de prueba

`SE16N` sobre `ETRG` (`TRIGSTAT=2`) → coger `ANLAGE`+`ABRDATS` → `SE16N`
sobre `EVER` filtrando esa `ANLAGE` → `VERTRAG` activo en esa fecha
(`EINZDAT<=ABRDATS` y `AUSZDAT` vacío o `>=ABRDATS`). Una `ABRDATS`
reciente NO garantiza periodo pendiente corto (depende de cuándo se
facturó por última vez esa instalación, no de la fecha de hoy) — para
el camino OK, mejor buscar una instalación con **factura reciente ya
emitida** y coger su siguiente disparo pendiente.

## Pendiente / no verificado

- Qué hacer si `YT_ETRG_ERROR` tiene contenido pero sin excepción
  (éxito parcial): tratado como NOK si no se generó documento, OK si
  al menos uno — no confirmado con caso real.
- `CALL CUSTOMER-FUNCTION '002'`/`'006'`: no se sabe si implementados.
- Autorización RFC (`X_AUTH_IEVER` no informado, se confía en el
  mecanismo estándar RFC) — no verificado.
- Los otros 7 caminos de EA00 (simulación, bigcheck, instalación/
  cuenta/porción) fuera de alcance — a definir con Diego.
