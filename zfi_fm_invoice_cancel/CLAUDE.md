# zfi_fm_invoice_cancel — contexto (EA13, SAP_ATC_0032)

RFC `ZFI_FM_INVOICE_CANCEL`, grupo `ZFI_FG_INV_CANCEL`. Anular un
documento de factura junto con los documentos de cálculo que
contiene. **Estado: validado en QA** (31/12/2026; OK con
`I_OPBEL=610000009130` — factura sin documentos posteriores, creada
por `ZFI_FM_INVOICE_CREATE` en esta misma ola — + `I_ICREASON='01'`;
NOK confirmado varias veces con documentos reales con cadena de
correcciones, `AH 330`/`AH 332`, siempre limpio gracias al log BAL).
Detalle narrativo completo en `README.md` y `docs/investigacion.md`
de esta carpeta — esto es un resumen operativo.

## Gotcha de tipos ya resuelto (no reabrir)

`ISU_SELECT_BILL_DOC` devuelve `YT_BELNR` tipado `STRUC_BELNR` (campo
`BELNR`); `ISU_REVERSE_CA_BILL_DOC` espera `XT_BELNR` tipado
`INV_OPBEL` (campo `OPBEL`). **Confirmado en SE11 (22/12/2026)**:
mismo `CHAR12`, nombre de campo distinto — mismo tipo de situación que
`RFGEN-HEADER`/`ISUACCADDRDATA` en `zfi_fm_invoice_reprint`. El código
ya declara dos tablas internas distintas y convierte explícitamente
(`LOOP`+`APPEND`, paso 6b) — no reutilizar la misma tabla para las dos
llamadas si se toca este código.

## Alcance (decisión del usuario)

`EA13` (programa `REACAN04`, report con pantalla de selección
clásica, no módulo de diálogo — igual que `REAPRIN0`/EA60) anula el
documento de **factura** junto con los documentos de **cálculo**
(`ERCH`) que contiene — a diferencia de `EA20` (que solo anula un
documento de cálculo todavía sin facturar). Esta versión cubre el
caso simple de **un único documento de factura concreto**, sin
selección manual de documentos de cálculo ni cadenas de correcciones
encadenadas.

## Interfaz

| Parámetro | Dir. | Tipo | Oblig. |
|---|---|---|---|
| `I_OPBEL` | Import | `OPBEL_KK` | Sí |
| `I_AUGBD` | Import | `FKKOP-AUGBD` | No (default hoy) |
| `I_ICREASON` | Import | `ERDK-ICREASON` | Sí (debe existir en `TE272`) |
| `I_ABP_SAVE` | Import | `EINV01-ABP_SAVE` | No (default espacio) |
| `E_RESULT` | Export | `CHAR3` | — |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` | — (solo NOK) |

## Cadena real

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

## Hallazgo importante: `FKK_FIKEY_CHECK` con `I_OPEN_ON_REQUEST='X'` abre un popup real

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

## `ISU_SELECT_BILL_DOC` con `X_DIALOG` por defecto también abre popup

Mismo patrón: `X_DIALOG` tiene `DEFAULT 'X'` y `REACAN04` no lo pasa
explícitamente en su llamada principal (puede abrir un popup/ALV de
selección manual de documentos si hay varios). Nuestro RFC pasa
`X_DIALOG = space` explícito.

## Mensajes de error

Igual que EA19: ni `ISU_SELECT_BILL_DOC` ni `ISU_REVERSE_CA_BILL_DOC`
usan mensaje genérico de envoltura (usan `MAC_MSG_REPEAT`/`MAC_MSG_
OTHERS`) — por eso se usa `SY-MSGID`/`MSGNO`/`MSGTY`/`MSGV1-4` directo,
sin el mecanismo de lectura del log BAL de EA00/EA20. Sin confirmar
con un caso real todavía (mismo pendiente que EA19).

## Hallazgo en QA (30/12/2026) y fix: `I_ICREASON` no puede quedar vacío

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

## Segundo hallazgo en QA (mismo día) y fix definitivo: falta abrir un log BAL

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

## Validado en QA (31/12/2026)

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

## Pendiente / no verificado

- Integración CI deshabilitada deliberadamente, no replicada.
- Selección manual de documentos de cálculo y cadenas de correcciones
  encadenadas (`FORM EVENT_R502`) — fuera de alcance, pero parece ser
  el caso MÁS COMÚN en producción (ver arriba) — a definir con Diego.
- `CORDATE` no expuesto como parámetro (siempre `SY-DATUM`).
- Autorización RFC del usuario técnico — no verificado.
