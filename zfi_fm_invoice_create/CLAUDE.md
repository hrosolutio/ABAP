# zfi_fm_invoice_create — contexto (EA19, SAP_ATC_0052)

RFC `ZFI_FM_INVOICE_CREATE`, grupo `ZFI_FG_INV_CREATE`. Emitir factura
de un socio comercial/cuenta contrato concreto. **Estado: validado en
QA** (22/12/2026; OK con `I_VKONTO=2009763286` →
`ET_OPBEL=610000009130`; NOK con el mismo `I_VKONTO` ya facturado →
`ES_ERROR-CODE='102'`, "No se generó ningún documento de factura").
Ojo: ese NOK es nuestra propia validación, no un error real de SAP vía
`SY-MSG*` — sigue sin confirmarse el caso `MAC_MSG_REPEAT` (ver
abajo). Detalle narrativo completo en
`README.md` y `docs/investigacion.md` de esta carpeta — esto es un
resumen operativo.

## Alcance (decisión del usuario)

`EA19` ("Crear factura - creación individual", programa `REAINV05`)
trabaja a nivel de **socio comercial + cuenta contrato** (FI-CA), a
diferencia de `EA00`/`EA20` (nivel de contrato IS-U). Esta versión
cubre el caso simple de **un único socio/cuenta concreto**, sin
selección masiva por rangos.

## Interfaz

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

## Cadena real (localizada depurando `REAINV05`)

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

## Mensajes de error — DIFERENTE de EA00/EA20 (sin confirmar aún)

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
tal cual, ver sus `CLAUDE.md`).

Las excepciones finales se lanzan con `RAISE` explícito (no `MESSAGE
TYPE A`), así que no se espera `SYSTEM_FAILURE` por esta vía.

## Tipo de salida `ET_OPBEL`

`YT_OPBEL` (parámetro `TABLES` clásico de la FM) usa estructura
`INV_OPBEL` (un campo, `OPBEL` `CHAR12`). Tipo tabla estándar usado:
`TTISU_INVOICE_NUMBER_BR` (nombre sugiere IS-U Brasil/simulador de
facturación, pero estructuralmente es justo lo que hace falta — mismo
caso que `T_BC_BELNR_SIM` en `zfi_fm_billing_execute`).

## Pendiente — ESTO ES LO PRIMERO A HACER

- **Caminos OK y NOK (propio) confirmados en QA.** El NOK probado es
  nuestra validación de `ET_OPBEL` vacío, no un error real de SAP.
- Falta probar un NOK de **error real de SAP** (`ISU_INV_TRIG_
  SELECT_DISTINCT`/`ISU_INV_ACC_PROCESSING`) para confirmar si
  `SY-MSG*` basta (`MAC_MSG_REPEAT`) o hace falta el mecanismo de
  lectura del log BAL (ver sección de arriba).
- Selección masiva/por rangos, simulación con revisión previa, otros
  motivos de emisión (`X_ERGRD` ≠ `'01'`) — fuera de alcance.
- Autorización RFC del usuario técnico — no verificado.
