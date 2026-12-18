# ABAP — Desarrollos Ola 2 (contexto para Claude)

Este repositorio contiene servicios RFC que exponen transacciones
estándar de SAP (IS-U / FI-CA) para que MuleSoft los consuma como
agente de IA. **No hay Diseño Funcional**: según indicó Diego, para
Ola 2 se expone la transacción tal cual, con la entrada de la pantalla
y devolviendo mensaje de SAP + código de retorno en caso de error.

Este fichero recoge lo aprendido **entre desarrollos** (bugs
encontrados, metodología, convenciones). Cada carpeta de desarrollo
tiene su propio `CLAUDE.md` (se carga automáticamente al trabajar en
esa carpeta) con el resumen operativo de ESE servicio — interfaz,
cadena real, gotchas específicos, estado y pendientes. El narrativo
completo (más largo, con la traza de la investigación) sigue en
`<desarrollo>/README.md` y `<desarrollo>/docs/investigacion.md`.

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
| `zfi_fm_invoice_create/` | EA19 (emitir factura) | Primera versión, sin probar |

Pendientes: `SAP_ATC_0032` (EA13, Anular factura), `SAP_ATC_006`
(bloqueado por Diego), `SAP_ATC_008` (exponer R1 existente).
