# ABAP — Desarrollos Ola 2 (contexto para Claude)

Este repositorio contiene servicios RFC que exponen transacciones
estándar de SAP (IS-U / FI-CA) para que MuleSoft los consuma como
agente de IA. **No hay Diseño Funcional**: según indicó Diego, para
Ola 2 se expone la transacción tal cual, con la entrada de la pantalla
y devolviendo mensaje de SAP + código de retorno en caso de error.

Este fichero recoge lo aprendido **entre desarrollos** (bugs
encontrados, metodología, convenciones) y, más abajo, el **detalle
completo de cada uno de los 4 desarrollos** (interfaz, cadena real,
gotchas específicos, estado y pendientes), para que una sesión que
arranque en la raíz del repo tenga todo sin tener que entrar en cada
carpeta. Cada carpeta de desarrollo tiene además su propio `CLAUDE.md`
con ese mismo resumen (se carga automáticamente al trabajar dentro de
esa carpeta en concreto). El narrativo completo, más largo, con la
traza de la investigación, sigue en `<desarrollo>/README.md` y
`<desarrollo>/docs/investigacion.md`.

## Convenciones establecidas (todas las ramas de esta ola)

- `ES_ERROR` usa la estructura DDIC `ZFI_DE_XX_WS_ERROR` (`CODE`
  `NUM3`, `DESCRIPTION` `CHAR75`), reutilizada en todos los
  desarrollos. Se informa **solo en el caso NOK** — decisión explícita
  del usuario en todos los casos, aunque Diego hablara en general de
  "mensaje y código tanto en OK como en error".
- `E_RESULT` es `CHAR3`, valores `'OK'`/`'NOK'`.
- Nunca usar `MESSAGE ID sy-msgid ... INTO ...` para "repetir" un
  mensaje activo — falla. Construir `ES_ERROR-DESCRIPTION` manualmente
  a partir de `SY-MSGID`/`MSGNO`/`MSGTY`/`MSGV1-4` (plantilla string,
  asignación simple al CHAR75 — nunca con offset/longitud).

## Metodología de investigación

- Preferir leer el código fuente real (SE38/SE37) **sin depurar**
  primero; depurar solo cuando el código no basta para confirmar algo.
- **Nunca asumir un nombre de tipo/tabla** sin verificarlo en SE11 —
  varios dumps reales en este proyecto vinieron de asumir mal un tipo
  (`ISU_BILLDOC_NUMBER` como tabla cuando es estructura, `EFG_RANGES`
  vs `ISU_RANGES`, `RFGEN-HEADER` vs `ISUACCADDRDATA`). Verificar
  **toda** la interfaz de una FM en SE37 antes de escribir el código
  que la llama, no solo los parámetros que se van a usar.
- Antes de dar por buena una hipótesis, probarla contra el sistema
  real — no declarar nada "resuelto" sin confirmación explícita.

## Cómo probar de verdad (RFC headless, no interactivo)

- `SE37` en modo diálogo normal **no es representativo** de cómo
  llama MuleSoft — cualquier popup se renderiza en la propia sesión
  del que prueba.
- `CALL FUNCTION ... DESTINATION 'NONE'` desde una sesión SAPGUI
  interactiva es mejor para ver las `EXCEPTIONS` tal cual las vería un
  cliente externo, pero **sigue** mostrando popups si los hay.
- La forma más fiel de simular una llamada externa real sin tener un
  cliente externo a mano: usar el campo **"Sist. dest. RFC"** de la
  propia pestaña de prueba de SE37 (destino RFC real, no `NONE`).

## Bugs/gotchas de SAP encontrados (no intuitivos)

- **`ROLLBACK WORK` resetea `SY-SUBRC` a `0`** como efecto colateral.
  Si hace falta hacer rollback en el camino de error, capturar
  `SY-SUBRC` (y el resto de `SY-MSG*`) en variables locales **antes**
  de la llamada a `ROLLBACK WORK`, nunca después.
- **`BAL_DB_SEARCH`/`BAL_DB_LOAD` leen de base de datos, no del log
  en memoria** que se acaba de abrir con `MSG_OPEN`. Si se necesita
  leer un log recién abierto (para recuperar un mensaje específico),
  hay que guardarlo primero (`MSG_PREPARE_CLOSE` + `MSG_ACTION` acción
  `'017S'` + `COMMIT WORK`) antes de buscarlo/leerlo.
- **Mensaje específico sustituido por uno genérico de envoltura**:
  varios motores estándar de IS-U (`ISU_SCHEMA_EXECUTE` → `AJ 097`,
  `ISU_BILL_CANCELLATION` → `AH 613`) sobrescriben `SY-MSGID`/`MSGNO`
  con un mensaje genérico justo antes de relanzar la excepción, así
  que el mensaje de negocio real se pierde de `SY-MSG*` (aunque sigue
  en el log BAL si se abrió uno con `MSG_OPEN` antes de la llamada).
  Mecanismo de recuperación ya validado en QA: abrir log propio
  (`MSG_OPEN`), y si falla, guardarlo+cerrarlo y leerlo
  (`BAL_DB_SEARCH` + `BAL_DB_LOAD` + `BAL_LOG_MSG_READ`, primer
  mensaje tipo `A`/`E` con texto no vacío) para recuperar el mensaje
  original, con el genérico como respaldo. Ver
  `zfi_fm_billing_execute/docs/investigacion.md` para el detalle
  completo y el código ya escrito (reutilizable).
- No todos los motores hacen esto: `ISU_INV_SINGLE_PROCESSING` usa
  `MAC_MSG_REPEAT` (repite el mensaje tal cual, no lo sustituye) — en
  ese caso basta con `SY-MSG*` directo, sin el mecanismo de log BAL.
- Muchas FM de IS-U/FI-CA gestionan su propio proceso KPI/log
  internamente si se les deja el handle correspondiente en blanco
  (`X_KPILOGHANDLE`, `XY_HANDLE`) — no asumir que hay que abrir uno
  propio sin comprobar primero el código fuente de la FM.

## Dónde encontrar datos de prueba reales

- **Documento de factura/impresión (`OPBEL` para `ZFI_FM_INVOICE_
  REPRINT`)**: NO buscar en `ERCH` (documentos de cálculo) ni
  `DFKKOP` (partidas FI-CA genéricas) — dan números que no sirven.
  Forma correcta: `SE37` → `ISU_S_EITERDK_SELECT_ALL` → solo
  `X_INVOICED = 'X'`, resto vacío → coger un `OPBEL` de `YT_EITERDK`.
- **Contrato/instalación con disparo de facturación pendiente (`EA00`/
  `ZFI_FM_BILLING_EXECUTE`)**: `SE16N` sobre `ETRG` (`TRIGSTAT = 2`),
  coger `ANLAGE`+`ABRDATS`, luego `SE16N` sobre `EVER` filtrando por
  esa `ANLAGE` para sacar el `VERTRAG` activo en esa fecha (`EINZDAT
  <= ABRDATS` y `AUSZDAT` vacío o `>= ABRDATS`). Importante: una
  `ABRDATS` "reciente" no garantiza que el periodo pendiente sea corto
  — eso depende de cuándo se facturó por última vez esa instalación,
  no de la fecha de hoy.
- **Documento de cálculo (`BELNR`) para probar `ZFI_FM_BILLING_
  CANCEL`**: el que genera `ZFI_FM_BILLING_EXECUTE` en su propio
  camino OK.

## Desarrollos de esta ola

| Carpeta | Transacción | Estado |
|---|---|---|
| `zfi_fm_invoice_reprint/` | EA60 (duplicado factura) | Validado en QA |
| `zfi_fm_billing_execute/` | EA00 (ejecutar cálculo) | Validado en QA |
| `zfi_fm_billing_cancel/` | EA20 (anular cálculo) | Validado en QA |
| `zfi_fm_invoice_create/` | EA19 (emitir factura) | Validado en QA (OK y NOK propio) |
| `zfi_fm_invoice_cancel/` | EA13 (anular factura) | Validado en QA |

Pendientes: `SAP_ATC_006` (bloqueado por Diego), `SAP_ATC_008`
(exponer R1 existente).

---

# Detalle completo por desarrollo

Cada sección siguiente es una copia íntegra del `CLAUDE.md` de esa
carpeta (`<carpeta>/CLAUDE.md`) — mantener ambas copias sincronizadas
si se actualiza una.

## zfi_fm_invoice_reprint — contexto (EA60, SAP_ATC_007)

RFC `ZFI_FM_INVOICE_REPRINT`, grupo `ZFI_FG_INV_REPRINT`. Duplicado de
factura ya emitida. **Estado: validado en QA** (27/11/2026, cambio
Base64 confirmado 18/12/2026). Detalle narrativo completo en
`zfi_fm_invoice_reprint/README.md` y
`zfi_fm_invoice_reprint/docs/investigacion.md`.

### Interfaz

| Parámetro | Dir. | Tipo | Oblig. |
|---|---|---|---|
| `I_OPBEL` | Import | `OPBEL_KK` | Sí |
| `E_RESULT` | Export | `CHAR3` | — |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` | — (solo NOK) |
| `E_PDF` | Export | `STRING` (Base64, cambio 17/12/2026 — antes `XSTRING`) | — |

### Cadena real (programa `REAPRIN0`, report normal, no módulo de diálogo)

1. `ISU_S_EITERDK_SELECT_ALL` (`X_INVOICED='X'`) — selecciona el
   documento por `OPBEL`.
2. `ISU_GET_ACC_ADRESS_DATA` — datos de dirección/envío de la cuenta.
3. `EFG_GET_PRINT_PARAMETERS` (`X_NO_DIALOG`/`X_SUPPRESS_BCI_DIALOG`/
   `X_NO_ARCHIVE` = `'X'`) — dispositivo dummy `'LOCL'` (constante
   `gc_tddest_dummy`), `TDNEWID='X'`.
4. `FORMKEY` = `EITERDK-FORMKEY`; `FORMCLASS` vía `EFG_DB_EFRM_SELECT`
   con ese `FORMKEY` (si no, mensaje `EZ 823`).
5. `EFG_PRINT_EXPANDED` (no `ISU_PRINT_EXPANDED`, que no devuelve el
   spool) — una vez por destinatario. Imprime de verdad a spool (no
   se pide `TDGETOTF`, ver "callejón sin salida" abajo).
6. `EFG_PRINT_CLOSE` — cierra/finaliza el spool (`EFRM-OCL_CONTROL='X'`
   difiere el cierre), recoge `Y_TAB_SPOOLID`.
7. `CONVERT_OTFSPOOLJOB_2_PDF` (no `CONVERT_ABAPSPOOLJOB_2_PDF`, que es
   para listas ABAP clásicas) con `PDF_DESTINATION='X'` → `BIN_FILE`
   (XSTRING).
8. Valida tamaño (`GC_MAX_PDF_SIZE`, TOP include) → si excede, `NOK`
   código `103`.
9. Codifica Base64 (`CL_HTTP_UTILITY=>ENCODE_X_BASE64`) → `E_PDF`.

### Callejón sin salida (no repetir)

Pedir el OTF directamente en memoria (`X_PRINTPARAMS-TDGETOTF='X'`)
**no funciona** para este formulario: `EFRM-OCL_CONTROL='X'` + que
`EFG_GET_PRINT_PARAMETERS`/`EFG_PRINT_EXPANDED` fuerzan siempre
dispositivo `PRINTER` → fuerza `NO_CLOSE_FORM='X'` → el `CLOSE_FORM`
que volcaría el OTF nunca se ejecuta. `EFG_PRINT_CLOSE` tampoco sirve
de respaldo: su resultado real son variables locales sin parámetro de
export. Solución real: dejar que imprima a spool de verdad y leer ESE
spool ya cerrado (pasos 5-7 arriba).

### Gotcha de tipos (no asumir por un `MOVE` que compartan tipo)

`X_HEADER` de `EFG_PRINT_EXPANDED` es `RFGEN-HEADER`, NO
`ISUACCADDRDATA` — en `REAPRIN0` se ve `l_header = xt_addressdata`,
un `MOVE` clásico válido en runtime por compatibilidad de memoria
entre dos tipos distintos, que no implica que compartan tipo. Asumir
lo contrario dio `CALL_FUNCTION_CONFLICT_TYPE`.

### Cómo encontrar un `OPBEL` de prueba válido

NO usar `ERCH` (documentos de cálculo) ni `DFKKOP` (partidas FI-CA
genéricas) — dan números que no sirven. Forma correcta: `SE37` →
`ISU_S_EITERDK_SELECT_ALL` → solo `X_INVOICED='X'`, resto vacío →
coger un `OPBEL` de `YT_EITERDK`.

### Pendiente / no verificado

- Contenido real de `XT_RANGES` de `EFG_PRINT_EXPANDED` (se aproxima
  con un rango de `OPBEL`, FORM `SET_PRINT_PARAMETERS` de `REAPRIN0`
  no vista completa).
- No replicados: `dpp_check`, `reversal_check`, `enqueue_ca`/
  `enqueue_bupa`, `print_updates` (código fuente no visto).
- `GC_MAX_PDF_SIZE`: valor puesto prudente por defecto, ajustar según
  límites técnicos reales del sistema (no depende de MuleSoft, somos
  el servidor RFC).
- `XT_ERGRD` vacío (obligatorio en pantalla EA60, aquí se asume
  innecesario al filtrar directo por `OPBEL`) — no confirmado.

## zfi_fm_billing_execute — contexto (EA00, SAP_ATC_0051)

RFC `ZFI_FM_BILLING_EXECUTE`, grupo `ZFI_FG_BILL_EXEC`. Ejecutar
cálculo de facturación. **Estado: validado en QA** (15/12/2026).
Detalle narrativo completo en `zfi_fm_billing_execute/README.md` y
`zfi_fm_billing_execute/docs/investigacion.md`.

### Alcance (decisión del usuario)

`EA00` (programa `SAPLEA02`, `MODULE PAI_100` → `PROCESS_BILL_
SELECTION`) tiene 8 caminos (modo real/simulación/bigcheck × ámbito
contrato/instalación/cuenta/porción). Esta versión cubre **solo**:
cálculo **real** de **un contrato concreto** (`EBISID-VERTRAGRAD` +
`EBISID-BITRIGRAD`, FORM `CONTRACTBILLCONTRACTSIM`).

### Interfaz

| Parámetro | Dir. | Tipo | Oblig. |
|---|---|---|---|
| `I_VERTRAG` | Import | `EVER-VERTRAG` | Sí |
| `I_ABRDATS` | Import | `ETRG-ABRDATS` | Sí |
| `E_RESULT` | Export | `CHAR3` | — |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` | — (solo NOK) |
| `ET_BELNR` | Export | `T_BC_BELNR_SIM` (línea `ISU_BILLDOC_NUMBER`) | — |

### Cadena real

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

### Fix SYSTEM_FAILURE (crítico, no quitar)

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

### Mensaje específico vs. genérico (patrón reutilizado en otros devs)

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

### Cómo encontrar datos de prueba

`SE16N` sobre `ETRG` (`TRIGSTAT=2`) → coger `ANLAGE`+`ABRDATS` → `SE16N`
sobre `EVER` filtrando esa `ANLAGE` → `VERTRAG` activo en esa fecha
(`EINZDAT<=ABRDATS` y `AUSZDAT` vacío o `>=ABRDATS`). Una `ABRDATS`
reciente NO garantiza periodo pendiente corto (depende de cuándo se
facturó por última vez esa instalación, no de la fecha de hoy) — para
el camino OK, mejor buscar una instalación con **factura reciente ya
emitida** y coger su siguiente disparo pendiente.

### Pendiente / no verificado

- Qué hacer si `YT_ETRG_ERROR` tiene contenido pero sin excepción
  (éxito parcial): tratado como NOK si no se generó documento, OK si
  al menos uno — no confirmado con caso real.
- `CALL CUSTOMER-FUNCTION '002'`/`'006'`: no se sabe si implementados.
- Autorización RFC (`X_AUTH_IEVER` no informado, se confía en el
  mecanismo estándar RFC) — no verificado.
- Los otros 7 caminos de EA00 (simulación, bigcheck, instalación/
  cuenta/porción) fuera de alcance — a definir con Diego.

## zfi_fm_billing_cancel — contexto (EA20, SAP_ATC_0031)

RFC `ZFI_FM_BILLING_CANCEL`, grupo `ZFI_FG_BILL_CANC`. Anular un
documento de cálculo/facturación concreto. **Estado: validado en QA**
(15/12/2026). Detalle narrativo completo en
`zfi_fm_billing_cancel/README.md` y
`zfi_fm_billing_cancel/docs/investigacion.md`.

### Alcance (decisión del usuario)

`EA20` comparte programa con `EA00` (`SAPLEA02`), modo "reversión"
(`PERFORM CANCEL_BILLING`). Tiene dos caminos: anular **un documento
concreto** (`EBISID-SINGLEBELNRRAD`) o **toda una tanda** (`EBISID-
WHOLERUNRAD`). Esta versión cubre **solo** el documento concreto.

### Interfaz

| Parámetro | Dir. | Tipo | Oblig. |
|---|---|---|---|
| `I_BELNR` | Import | `ERCH-BELNR` | Sí |
| `E_RESULT` | Export | `CHAR3` | — |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` | — (solo NOK) |

(Sin tabla de salida — una anulación no genera documentos nuevos.)

### Cadena real

1. `GUID_CREATE` → número externo para el log.
2. `MSG_OPEN` (objeto `'IU02'`, distinto del `'IU00'` de EA00,
   `X_NO_DIALOG='X'`).
3. `ISU_BILL_CANCELLATION` con solo `X_BELNR` — resto de parámetros
   opcionales sin informar, igual que `FORM CANCEL_BILLING` real.
   `X_KPILOGHANDLE` tampoco se informa: si se deja en blanco, la
   propia función arranca/cierra su propio proceso KPI internamente
   (`START_KPI_PROCESS`/`END_KPI_PROCESS`) — no hace falta gestionar
   nosotros ningún handle de KPI aquí (a diferencia de
   `ISU_ALL_TRIGG_OF_INSTALL_BILL` en `zfi_fm_billing_execute`).
4. Si OK: `COMMIT WORK` (la función no comete internamente, lo delega
   al llamador — igual que `CANCEL_BILLING` real).
5. Si NOK: recuperación de mensaje específico (ver abajo) + `ROLLBACK
   WORK`.
6. Cierre del log al final, pase lo que pase.

### Mismo patrón de mensaje específico que EA00 (reutilizado)

`ISU_BILL_CANCELLATION` escribe un mensaje genérico de envoltura
(`AH 613`, "Storno con error, Beleg &1") antes de relanzar la
excepción (vía `RAISE` explícito — no `MESSAGE TYPE A`, así que no
hay riesgo de `SYSTEM_FAILURE` aquí). Mismo mecanismo que en
`zfi_fm_billing_execute` (ver su sección arriba): abrir log (`MSG_
OPEN`), y si falla, **guardar+cerrar el log ANTES de leerlo**
(`BAL_DB_SEARCH` lee de BD, no de memoria) con objeto `'IU02'` y
extnumber=el GUID.

### Bug encontrado y corregido: `ROLLBACK WORK` resetea `SY-SUBRC`

`ES_ERROR-CODE` salía siempre `'000'` en el camino NOK porque se
capturaba `sy-subrc` DESPUÉS de `ROLLBACK WORK`, que lo resetea a `0`
como efecto colateral. Fix: capturar `sy-subrc` (y el respaldo de
`SY-MSG*`) en una variable local **antes** de llamar a `ROLLBACK
WORK`. `zfi_fm_billing_execute` no tiene este problema porque no hace
`ROLLBACK WORK` en su camino de error.

### Cómo encontrar datos de prueba

El `BELNR` que genera `zfi_fm_billing_execute` en su propio camino OK
(o cualquier documento de cálculo real, `ERCH-BELNR`). Para probar el
camino NOK: llamar dos veces con el mismo `BELNR` (la segunda vez da
"ya anulado", mensaje específico real recuperado del log).

### Pendiente / no verificado

- Anulación de tanda completa (`EBISID-WHOLERUNRAD`) fuera de
  alcance — a definir con Diego.
- Autorización RFC del usuario técnico sobre el documento/contrato —
  no verificado.

## zfi_fm_invoice_create — contexto (EA19, SAP_ATC_0052)

RFC `ZFI_FM_INVOICE_CREATE`, grupo `ZFI_FG_INV_CREATE`. Emitir factura
de un socio comercial/cuenta contrato concreto. **Estado: validado en
QA** (22/12/2026; OK con `I_VKONTO=2009763286` →
`ET_OPBEL=610000009130`; NOK con el mismo `I_VKONTO` ya facturado →
`ES_ERROR-CODE='102'`, "No se generó ningún documento de factura").
Ojo: ese NOK es nuestra propia validación, no un error real de SAP vía
`SY-MSG*` — sigue sin confirmarse el caso `MAC_MSG_REPEAT` (ver
abajo). Detalle narrativo completo en
`zfi_fm_invoice_create/README.md` y
`zfi_fm_invoice_create/docs/investigacion.md`.

### Alcance (decisión del usuario)

`EA19` ("Crear factura - creación individual", programa `REAINV05`)
trabaja a nivel de **socio comercial + cuenta contrato** (FI-CA), a
diferencia de `EA00`/`EA20` (nivel de contrato IS-U). Esta versión
cubre el caso simple de **un único socio/cuenta concreto**, sin
selección masiva por rangos.

### Interfaz

| Parámetro | Dir. | Tipo | Oblig. |
|---|---|---|---|
| `I_PARTNER` | Import | `ERDK-PARTNER` | No* |
| `I_VKONTO` | Import | `ERDK-VKONT` | No* |
| `I_BLDAT` | Import | `BLDAT` | No (default hoy) |
| `I_BUDAT` | Import | `BUDAT_KK` | No (default hoy) |
| `I_SIMULATED` | Import | `SIMULATED` | No (default espacio) |
| `E_RESULT` | Export | `CHAR3` | — |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` | — (solo NOK) |
| `ET_OPBEL` | Export | `TTISU_INVOICE_NUMBER_BR` (línea `INV_OPBEL`) | — |

*Al menos uno de los dos obligatorio.

### Cadena real (localizada depurando `REAINV05`)

1. `FORM SET_INVOICE_PARAM` (include `MEAINV01`) arma `ISU21_
   INVOICE_PARAM` — no replicada tal cual, construimos la llamada
   directo.
2. **`ISU_INV_SINGLE_PROCESSING`** — núcleo real. `X_VKONTO`/
   `X_PARTNER` como valores sueltos (la propia función los convierte
   en rangos internamente, NO hace falta construir `ISU_RANGES`
   nosotros). Decisiones clave:
   - `X_DIALOG = space` (su default es `'X'`) y `X_SHOW_RESULTS =
     space` (su default también `'X'`) — IMPRESCINDIBLES: dejarlos en
     su valor por defecto hace que al final llame a
     `ISU_INV_SHOW_RESULTS` (pantalla interactiva) en vez de relanzar
     con `RAISE` explícito. El `DEFAULT` del interface solo aplica si
     el parámetro no se pasa EN ABSOLUTO, no si se pasa vacío — por
     eso hay que pasarlos explícitamente a `space`.
   - `X_FIKEY`: **PROBADO EN QA que NO se puede dejar vacío** —
     `FKK_FIKEY_CHECK` exige un valor incluso con `X_DIALOG=space`
     (`I_OPEN_WITHOUT_DIALOG='X'` solo evita preguntar al abrir una
     clave YA dada, no genera una desde la nada; da error `>0` `594`
     "Indique una clave de reconciliación"). Se genera con
     `CALL FUNCTION 'FKK_CALL_EVENT_1113'` (`I_HERKF='R4'`,
     `I_APPLK='R'`, `IMPORTING E_FIKEY`) — misma llamada que usa
     `REAINV05` para la propuesta en pantalla, devuelve algo tipo
     `AAMMDD-NNN`. (`FKK_FIKEY_OPEN` NO sirve de alternativa: exige
     que `I_FIKEY` ya venga informado, no genera un valor nuevo.)
   - `XY_HANDLE`/`X_LOG_OBJECT` sin informar: la propia función abre y
     cierra su log de aplicación internamente (`protocol_init`/
     `protocol_handling`) — no gestionar handle propio aquí.
   - `X_ERGRD` sin informar (default `'01'` = "crear factura", coincide
     con el propósito de esta variante de pantalla).
3. Si `SY-SUBRC<>0`, o si `ET_OPBEL` vacío con `SY-SUBRC=0` (igual que
   hace `REAINV05`: "no invoice document was created" se trata como
   error) → `NOK`.
4. Si OK: `COMMIT WORK` (de seguridad — `XY_PARAM-INV_COMMIT` se
   fuerza a `'X'` dentro de la propia función, sugiere que ya comete
   internamente por cuenta procesada; `REAINV05` no hace su propio
   commit tampoco).

### Mensajes de error — DIFERENTE de EA00/EA20 (sin confirmar aún)

A diferencia de `ISU_SCHEMA_EXECUTE` (EA00, `AJ 097`) e
`ISU_BILL_CANCELLATION` (EA20, `AH 613`), aquí el código usa
`MAC_MSG_REPEAT` (no `MAC_MSG_PUTX`/`MAC_MSG_PUTX_WP`) al propagar
errores de `ISU_INV_TRIG_SELECT_DISTINCT`/`ISU_INV_ACC_PROCESSING` —
por su nombre, repite el mensaje activo tal cual en vez de
sustituirlo por uno genérico. Por eso esta primera versión usa
`SY-MSGID`/`MSGNO`/`MSGTY`/`MSGV1-4` directo (igual que
`zfi_fm_invoice_reprint`), **sin** el mecanismo de lectura del log BAL
de `zfi_fm_billing_execute`/`zfi_fm_billing_cancel`.

**No confirmado todavía con una prueba real** — si al probar sale un
mensaje genérico en vez del específico, aplicar el mismo mecanismo de
`BAL_DB_SEARCH`+`BAL_DB_LOAD`+`BAL_LOG_MSG_READ` ya validado en
`zfi_fm_billing_execute`/`zfi_fm_billing_cancel` (código reutilizable
tal cual, ver sus secciones arriba).

Las excepciones finales se lanzan con `RAISE` explícito (no `MESSAGE
TYPE A`), así que no se espera `SYSTEM_FAILURE` por esta vía.

### Tipo de salida `ET_OPBEL`

`YT_OPBEL` (parámetro `TABLES` clásico de la FM) usa estructura
`INV_OPBEL` (un campo, `OPBEL` `CHAR12`). Tipo tabla estándar usado:
`TTISU_INVOICE_NUMBER_BR` (nombre sugiere IS-U Brasil/simulador de
facturación, pero estructuralmente es justo lo que hace falta — mismo
caso que `T_BC_BELNR_SIM` en `zfi_fm_billing_execute`).

### Pendiente — ESTO ES LO PRIMERO A HACER

- **Caminos OK y NOK (propio) confirmados en QA.** El NOK probado es
  nuestra validación de `ET_OPBEL` vacío, no un error real de SAP.
- Falta probar un NOK de **error real de SAP** (`ISU_INV_TRIG_
  SELECT_DISTINCT`/`ISU_INV_ACC_PROCESSING`) para confirmar si
  `SY-MSG*` basta (`MAC_MSG_REPEAT`) o hace falta el mecanismo de
  lectura del log BAL (ver sección de arriba).
- Selección masiva/por rangos, simulación con revisión previa, otros
  motivos de emisión (`X_ERGRD` ≠ `'01'`) — fuera de alcance.
- Autorización RFC del usuario técnico — no verificado.

## zfi_fm_invoice_cancel — contexto (EA13, SAP_ATC_0032)

RFC `ZFI_FM_INVOICE_CANCEL`, grupo `ZFI_FG_INV_CANCEL`. Anular un
documento de factura junto con los documentos de cálculo que
contiene. **Estado: validado en QA** (31/12/2026; OK con
`I_OPBEL=610000009130` — factura sin documentos posteriores, creada
por `ZFI_FM_INVOICE_CREATE` en esta misma ola — + `I_ICREASON='01'`;
NOK confirmado varias veces con documentos reales con cadena de
correcciones, `AH 330`/`AH 332`, siempre limpio gracias al log BAL).
Detalle narrativo completo en `zfi_fm_invoice_cancel/README.md` y
`zfi_fm_invoice_cancel/docs/investigacion.md`.

### Gotcha de tipos ya resuelto (no reabrir)

`ISU_SELECT_BILL_DOC` devuelve `YT_BELNR` tipado `STRUC_BELNR` (campo
`BELNR`); `ISU_REVERSE_CA_BILL_DOC` espera `XT_BELNR` tipado
`INV_OPBEL` (campo `OPBEL`). **Confirmado en SE11 (22/12/2026)**:
mismo `CHAR12`, nombre de campo distinto — mismo tipo de situación que
`RFGEN-HEADER`/`ISUACCADDRDATA` en `zfi_fm_invoice_reprint`. El código
ya declara dos tablas internas distintas y convierte explícitamente
(`LOOP`+`APPEND`, paso 6b) — no reutilizar la misma tabla para las dos
llamadas si se toca este código.

### Alcance (decisión del usuario)

`EA13` (programa `REACAN04`, report con pantalla de selección
clásica, no módulo de diálogo — igual que `REAPRIN0`/EA60) anula el
documento de **factura** junto con los documentos de **cálculo**
(`ERCH`) que contiene — a diferencia de `EA20` (que solo anula un
documento de cálculo todavía sin facturar). Esta versión cubre el
caso simple de **un único documento de factura concreto**, sin
selección manual de documentos de cálculo ni cadenas de correcciones
encadenadas.

### Interfaz

| Parámetro | Dir. | Tipo | Oblig. |
|---|---|---|---|
| `I_OPBEL` | Import | `OPBEL_KK` | Sí |
| `I_AUGBD` | Import | `FKKOP-AUGBD` | No (default hoy) |
| `I_ICREASON` | Import | `ERDK-ICREASON` | Sí (debe existir en `TE272`) |
| `I_ABP_SAVE` | Import | `EINV01-ABP_SAVE` | No (default espacio) |
| `E_RESULT` | Export | `CHAR3` | — |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` | — (solo NOK) |

### Cadena real

1. `ISU_DB_TE507_04_SINGLE` (sin parámetros) → `BLART_CANC` por
   defecto (verificado en este sistema: `'SE'`). Si falla, se deja
   en blanco sin cortar el proceso (igual que `REACAN04`).
2. `FKK_CALL_EVENT_1113` (`I_HERKF='R9'` — constante `CO_HERKF_CAN`,
   distinta de la `'R4'` de EA19 —, `I_APPLK='R'`) → genera `FIKEY`.
3. Construye `ISU21_CANC_PARAM` directamente (equivalente a `FORM
   SET_CANC_PARAM` de `REACAN04`, un FORM local sin lógica oculta —
   mapeo campo a campo verificado en su código fuente). Incluye
   `NO_ISU2CI_TRANSFER='X'` (evita integración CI interna).
4. `ISU_INV_CHECK_FIKEY_FOR_BW` + `FKK_FIKEY_CHECK` — ver el hallazgo
   importante abajo.
5. `ISU_SELECT_BILL_DOC` (`X_OPBEL`, `X_DIALOG=space` explícito) →
   documentos de cálculo de la factura.
6. `ISU_REVERSE_CA_BILL_DOC` (`X_OPBEL`, `X_WRITE_SUCCESS=space`,
   `X_EA13_CALL='X'`) — motor real, anula ambos documentos.
7. Si falla con `GENERAL_FAULT_BILL` (subrc=6): `ROLLBACK WORK` (el
   lado de factura ya quedó confirmado por su cuenta — comentario del
   propio código fuente de SAP lo confirma).
8. Si OK: `COMMIT WORK`.

### Hallazgo importante: `FKK_FIKEY_CHECK` con `I_OPEN_ON_REQUEST='X'` abre un popup real

`REACAN04` llama a `FKK_FIKEY_CHECK` con `I_OPEN_ON_REQUEST='X'` (sin
`I_OPEN_WITHOUT_DIALOG`). Código fuente verificado: con
`I_OPEN_ON_REQUEST='X'`, si la clave no existe, llama a `CALL
FUNCTION 'POPUP_TO_CONFIRM_STEP'` — un **popup interactivo real**,
que colgaría una llamada RFC sin pantalla. La combinación que evita
el popup sin salir con "no existe" es `I_OPEN_ON_REQUEST=space` +
`I_OPEN_WITHOUT_DIALOG='X'` (entra directo en `answer='J'`, sin
popup) — la misma combinación ya verificada en EA19/
`ISU_INV_SINGLE_PROCESSING`. Diferencia deliberada y necesaria frente
al estándar, no un descuido.

### `ISU_SELECT_BILL_DOC` con `X_DIALOG` por defecto también abre popup

Mismo patrón: `X_DIALOG` tiene `DEFAULT 'X'` y `REACAN04` no lo pasa
explícitamente en su llamada principal (puede abrir un popup/ALV de
selección manual de documentos si hay varios). Nuestro RFC pasa
`X_DIALOG = space` explícito.

### Mensajes de error

Igual que EA19: ni `ISU_SELECT_BILL_DOC` ni `ISU_REVERSE_CA_BILL_DOC`
usan mensaje genérico de envoltura (usan `MAC_MSG_REPEAT`/`MAC_MSG_
OTHERS`) — por eso se usa `SY-MSGID`/`MSGNO`/`MSGTY`/`MSGV1-4` directo,
sin el mecanismo de lectura del log BAL de EA00/EA20. Sin confirmar
con un caso real todavía (mismo pendiente que EA19).

### Hallazgo en QA (30/12/2026) y fix: `I_ICREASON` no puede quedar vacío

Primera prueba real con `I_ICREASON` vacío (hipótesis original: como
`ZZMEACAN` no existe, siempre queda en `SPACE`): la ejecución "salta"
con un error en bruto (`E9011` "No existe TE272") dentro de
`ISU_REVERSE_CA_BILL_DOC`, en vez de un `NOK` limpio. **Verificado en
SE16N que la anulación en sí funcionó correctamente** (`ERDK`/`ERCHC`
de ese `OPBEL` muestran factura y documentos de cálculo anulados de
forma consistente, mismo número y fecha) — el error es posterior al
trabajo real, no deja nada a medias, pero tampoco se captura limpio.

Causa real: motivo de anulación vacío no tiene fila en `TE272`/
`V_TE272_INV` en este sistema — `REACAN04` valida esto él mismo, de
forma limpia, en pantalla (`AT SELECTION-SCREEN`) antes de llamar a
nada; nosotros no lo replicábamos. **Fix**: `I_ICREASON` pasa a ser
**obligatorio** (decisión del usuario — no hay un motivo por defecto
razonable sin indicación de Diego), con validación propia
(`SELECT SINGLE * FROM v_te272_inv WHERE bcreason = i_icreason`) que
da `NOK` limpio si no existe, antes de llamar a ninguna FM. Motivos
válidos en este sistema (tabla `TE272`): `00` Reclamación Cliente,
`01` Cálculo erróneo, `02` Facturación errónea, `03` Instalación
Desconectada, `04` Tarifa incorrecta.

**El `OPBEL` usado en esa primera prueba (`616500002868`) quedó
anulado de verdad en QA** — no reutilizar para la siguiente prueba,
hace falta uno nuevo.

### Segundo hallazgo en QA (mismo día) y fix definitivo: falta abrir un log BAL

Con el fix de `I_ICREASON` activado, probado con otro `OPBEL` y motivo
válido: salió un error DISTINTO (`AH 330`, "documento de cálculo
posterior sin anular primero" — misma familia de regla que `AH 371` en
EA00, documento con cadena de correcciones encadenadas, fuera de
alcance) y **la ejecución igualmente se cortó por completo**, sin
`NOK` limpio. Esto confirma que el problema de fondo NO era solo "el
motivo está vacío" — es más general: **sin un log de aplicación (BAL)
abierto, cualquier error `MAC_MSG_*` dentro de
`ISU_REVERSE_CA_BILL_DOC`/`ISU_REVERSE_CA_BILL_DOC_1` escapa en
bruto**, sea cual sea su causa. Mismo problema ya resuelto en EA00
(`ISU_SCHEMA_EXECUTE`) — se había descartado aquí por error, asumiendo
que como `ISU_SELECT_BILL_DOC`/`ISU_REVERSE_CA_BILL_DOC` no abren su
propio log (a diferencia de `ISU_INV_SINGLE_PROCESSING` en EA19), no
haría falta. Pero `REACAN04` SÍ abre uno él mismo en su propia
`INITIALIZATION` (`PERFORM protocol_init USING g_handle
co_msg_appl_log_in ' ' g_error_flag`) — constante `CO_MSG_APPL_LOG_IN`
verificada con breakpoint: **`'IU21'`**.

**Fix**: `MSG_OPEN` (objeto `'IU21'`, número externo = `GUID_CREATE`
propio, `X_NO_DIALOG='X'`) justo tras validar `I_OPBEL`/`I_ICREASON`,
antes de cualquier llamada real — cerrado en todos los caminos de
salida. Mismo mecanismo completo de recuperación de mensaje específico
que EA00/EA20 aplicado a `ISU_SELECT_BILL_DOC`/
`ISU_REVERSE_CA_BILL_DOC` (capturar `SY-MSG*` antes de tocar nada más,
guardar+cerrar el log ANTES de leerlo, `BAL_DB_SEARCH`+`BAL_DB_LOAD`+
`BAL_LOG_MSG_READ`); en los pasos de FIKEY basta con cerrar el log sin
leerlo (excepciones `RAISE` explícitas, no `MAC_MSG_*`).

### Validado en QA (31/12/2026)

Con ambos fixes activos: OK confirmado (`I_OPBEL=610000009130` +
`I_ICREASON='01'` → `E_RESULT='OK'`, `ES_ERROR` vacío). NOK confirmado
limpio en varios `OPBEL` reales, SIN cortar la ejecución: `CODE='005'`
`"Imposible anular documento ...; existe mín.un documento subsigui..."`
(texto completo recuperado del log BAL) y `CODE='006'` `"Error SAP AH
332 (tipo E): 510100279070"` (esta vez el log BAL no tenía texto útil,
cayó al respaldo `SY-MSG*` — sigue siendo `NOK` limpio).

**Hallazgo relevante para producción**: la mayoría de las facturas
reales de este sistema (localizadas vía `ISU_S_EITERDK_SELECT_ALL`)
YA tienen documentos encadenados — caen fuera del alcance actual
(`AH 330`/`AH 332`). Solo una factura muy reciente, sin corrección
posterior, cae dentro del alcance simple cubierto aquí. Pendiente de
trasladar a Diego si hace falta ampliar el alcance para cubrir también
documentos dependientes (`FORM EVENT_R502`).

### Pendiente / no verificado

- Integración CI deshabilitada deliberadamente, no replicada.
- Selección manual de documentos de cálculo y cadenas de correcciones
  encadenadas (`FORM EVENT_R502`) — fuera de alcance, pero parece ser
  el caso MÁS COMÚN en producción (ver arriba) — a definir con Diego.
- `CORDATE` no expuesto como parámetro (siempre `SY-DATUM`).
- Autorización RFC del usuario técnico — no verificado.
