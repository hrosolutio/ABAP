# Investigación — ZFI_FM_INVOICE_CANCEL (SAP_ATC_0032, EA13)

Sin Diseño Funcional de origen. Investigación hecha leyendo código
fuente real en SE38/SE37 (sin depurar, salvo dos constantes puntuales
verificadas con breakpoint), siguiendo el mismo método que en los
desarrollos anteriores.

## Localización de la cadena real

`EA13` ("Anulación doc.facturación y event.doc.cálculo - anulación
individual") es el programa **`REACAN04`** — report con pantalla de
selección clásica (`PARAMETERS`), igual que `REAPRIN0`/EA60, **no**
módulo de diálogo.

Campos de pantalla: `Fecha de anulación`, `Clave reconciliación`
(obligatoria, autogenerada), `Clase de documento` (autogenerada,
`'SE'` en este sistema), `Motivo de anulación`, `Nº doc.impresión`
(la condición de selección - `OPBEL`, el mismo tipo de documento que
usa `ZFI_FM_INVOICE_REPRINT`), `Mantener plan cuotas fijas` (checkbox).

**Diferencia clave con EA20** (`ZFI_FM_BILLING_CANCEL`): EA13 anula el
documento de **FACTURA** junto con los documentos de **CÁLCULO**
(`ERCH`) que contiene — EA20 solo anula un documento de cálculo que
**todavía no se ha facturado**. Son operaciones distintas sobre
distintos tipos de documento, a pesar de que ambas transacciones
"anulan" algo.

## INITIALIZATION (código fuente completo de REACAN04 verificado)

- `CALL FUNCTION 'FKK_CALL_EVENT_1113'` (`I_HERKF = CO_HERKF_CAN`,
  `I_APPLK = CO_APPLK_ISU`) — misma FM que usa `REAINV05`/EA19 para
  generar el valor por defecto de `FIKEY`, pero con un origen
  (`HERKF`) distinto: **`CO_HERKF_CAN = 'R9'`** (verificado con
  breakpoint), frente a `'R4'` en EA19. No se comprueba `SY-SUBRC`
  tras esta llamada en el código real (comentario `EXCEPTIONS OTHERS
  = 1` sin IF después) — nuestro RFC sí lo comprueba, por seguridad
  (si falla, `NOK`).
- `CALL FUNCTION 'ISU_DB_TE507_04_SINGLE'` (sin parámetros de
  entrada) → `Y_TE507_04-BLART_CANC` = valor por defecto de clase de
  documento. **Verificado en SE37 contra este sistema**: devuelve
  `'SE'` (coincide con lo que se ve en pantalla). Si esta llamada
  falla, `REACAN04` deja `BLART` en blanco sin cortar el proceso (no
  hay `ELSE`/mensaje de error) — replicado igual, no es una
  validación bloqueante.
- `PERFORM set_icreason` → llama a `PERFORM set_ic_reason IN PROGRAM
  zzmeacan IF FOUND` — **`ZZMEACAN` no existe en este sistema**
  (verificado), así que `ICREASON` se queda siempre en `SPACE` como
  propuesta de pantalla en `REACAN04`. **Importante, probado en QA
  (30/12/2026)**: eso NO significa que `SPACE` sea un valor válido
  para ejecutar — `REACAN04` tiene su PROPIA validación en `AT
  SELECTION-SCREEN` (`SELECT SINGLE * FROM v_te272_inv WHERE
  bcreason = icreason. IF sy-subrc NE 0. MESSAGE e305(eb) WITH
  icreason. ENDIF.`) que se aplica siempre, independientemente de
  cómo se haya rellenado `ICREASON` — y en este sistema **no existe
  una fila en `V_TE272_INV` para `BCREASON = SPACE`**. Ver sección
  "Hallazgo en QA" más abajo: sin replicar esta validación, el
  problema no se ve de forma limpia, revienta en bruto más adelante.

## FORM SET_CANC_PARAM (propio de REACAN04, código fuente verificado)

FORM local (no una FM estándar), sin lógica oculta — asigna 12
parámetros posicionales campo a campo a `ISU21_CANC_PARAM`:

```
p_canc_param-augbd    = p_augbd.      " fecha de anulación
p_canc_param-ccounter = p_ccounter.   " CO_CCOUNTER_ONE = 1 (verificado con breakpoint)
p_canc_param-exlog    = p_exlog.      " 'X'
p_canc_param-fikey    = p_fikey.      " el generado en INITIALIZATION
p_canc_param-resky    = p_resky.      " ' '
p_canc_param-einzel   = p_einzel.     " CO_TRUE = 'X'
p_canc_param-abp_save = p_abp_save.   " checkbox "Mantener plan cuotas fijas"
p_canc_param-blart    = p_blart.      " el determinado (o blanco)
p_canc_param-run_no   = p_run_no.     " ' '
p_canc_param-tcode    = p_tcode.      " 'EA13' hardcodeado en REACAN04
p_canc_param-icreason = p_reason.     " siempre SPACE en este sistema (ver arriba)
p_canc_param-cordate  = p_cordate.    " SY-DATUM por defecto
```

Replicado construyendo `ISU21_CANC_PARAM` directamente con estos
mismos valores (sin llamar a ningún FORM, ya que no es una FM
reutilizable). Se añade también `NO_ISU2CI_TRANSFER = 'X'` (ver
sección de integración CI más abajo), igual que hace `REACAN04` justo
después de `set_canc_param` (`canc_param-no_isu2ci_transfer =
co_true.`).

## FKK_FIKEY_CHECK — el hallazgo importante de este desarrollo

Interfaz completa y código fuente verificados en SE37. `REACAN04`
llama a esta función con `I_OPEN_ON_REQUEST = 'X'` (sin
`I_OPEN_WITHOUT_DIALOG`). Leyendo el código fuente de `FKK_FIKEY_
CHECK`:

```
IF sy-subrc NE 0 OR (i_open_on_request = space AND i_open_without_dialog = space).
  ... MESSAGE e038 ... RAISING non_existing (o EXIT si i_non_existing_allowed='X')
ENDIF.
...
IF i_open_on_request = 'X'.
  CALL FUNCTION 'POPUP_TO_CONFIRM_STEP' ...   " <- POPUP REAL
ELSE.
  answer = 'J'.
ENDIF.
```

Con `I_OPEN_ON_REQUEST = 'X'` (lo que hace `REACAN04`), si la clave
de reconciliación no existe todavía, la función abre un **popup
interactivo real** (`POPUP_TO_CONFIRM_STEP`) preguntando si se quiere
crear — esto colgaría una llamada RFC sin pantalla. La única
combinación que evita el popup Y evita salir con "no existe" es
`I_OPEN_ON_REQUEST = space` + `I_OPEN_WITHOUT_DIALOG = 'X'` (entra en
el `ELSE` → `answer = 'J'` directo, sin popup) — **exactamente la
misma combinación que ya verificamos funciona en EA19/
ISU_INV_SINGLE_PROCESSING**. Por eso nuestro RFC pasa deliberadamente
`I_OPEN_ON_REQUEST = space` (no `'X'` como el estándar) +
`I_OPEN_WITHOUT_DIALOG = 'X'` — una diferencia intencionada y
necesaria frente a `REACAN04`, no un descuido.

(Nota menor: la interfaz de `FKK_FIKEY_CHECK` solo declara la
excepción `NON_EXISTING`, pero `REACAN04` la mapea con el nombre local
`error_message = 1` en su propio `CALL FUNCTION` — no afecta a
nuestro código, que usa el nombre real de la excepción declarada.)

## ISU_SELECT_BILL_DOC — interfaz y código fuente

Interfaz y código fuente verificados en SE37. `X_DIALOG` tiene
`DEFAULT 'X'` — si no se pasa explícitamente, y hay más de un
documento de cálculo elegible, abre un popup/ALV de selección manual
(`ISU_INV_SELECT_ERCH` o `EBA_SELECTION_LIST`, según versión de
Enhancement Package). **`REACAN04`, en su llamada principal, NO pasa
`X_DIALOG` explícitamente** (usa el default `'X'` sin que parezca
intencionado — probablemente porque la transacción siempre corre de
forma interactiva en su uso normal). Nuestro RFC pasa `X_DIALOG =
space` explícitamente para evitar el popup — con eso, la función
simplemente devuelve todos los documentos de cálculo no revertidos
(`ERCHC-SPCANC = SPACE`) de esa factura, sin preguntar.

`YT_BELNR` (parámetro `TABLES` clásico) tipado `STRUC_BELNR` — **NO
verificado todavía su campo exacto en SE11** (ver sección de
pendientes, es bloqueante).

## ISU_REVERSE_CA_BILL_DOC — interfaz y código fuente

Interfaz y código fuente verificados en SE37. Es el motor real: anula
tanto el documento de factura como los de cálculo asociados. Puntos
clave:

- `X_WRITE_SUCCESS`: se pasa `space`, igual que `REACAN04`.
- `X_EA13_CALL = 'X'`: controla si, al anular documentos
  "dependientes" (cadenas de correcciones encontradas por `PERFORM
  EVENT_R502`, no replicado aquí - ver pendientes), se les ofrece
  selección manual (`'X'`) o se seleccionan todos automáticamente
  (`space`). Para el caso simple (una factura sin cadena de
  correcciones), `itabreversaldocs` solo debería contener el
  documento original, así que esta diferencia no debería aplicar —
  no confirmado con un caso real que sí tenga cadena.
- `XT_BELNR` (parámetro `TABLES` clásico) tipado **`INV_OPBEL`** (un
  único campo, `OPBEL` — confirmado en SE11 para `ZFI_FM_INVOICE_
  CREATE`). Esto es DISTINTO del tipo `STRUC_BELNR` que devuelve
  `ISU_SELECT_BILL_DOC` (ver arriba) — **confirmado en SE11
  (22/12/2026): `STRUC_BELNR` tiene el campo `BELNR`, no `OPBEL`**
  (mismo `CHAR12`, nombre distinto). Se convierte explícitamente
  campo a campo (`LOOP`+`APPEND`) entre las dos tablas, no se
  reutiliza la misma.
- Semántica de error en dos fases (código fuente de `ISU_REVERSE_CA_
  BILL_DOC` y del manejo de errores en `REACAN04` verificados): si
  falla con `GENERAL_FAULT_BILL` (`SY-SUBRC = 6`), el storno del
  documento de FACTURA ya quedó confirmado por su cuenta (según el
  comentario del propio código fuente: "der Druckbelegstorno ist
  durch einen internen Commit/Rollback schon bestätigt") — solo hace
  falta un `ROLLBACK WORK` explícito para deshacer el lado de
  CÁLCULO, que sí falló. Replicado igual.
- `XY_CANC_PARAM-NO_ISU2CI_TRANSFER = 'X'` (puesto en el paso 4,
  antes de esta llamada): evita que la función llame internamente a
  `ISU_INV_ISU2CI_TRANSFER_PROMPT` (integración CI, no replicada en
  esta primera versión).

## Mensajes de error

Ni `ISU_SELECT_BILL_DOC` ni `ISU_REVERSE_CA_BILL_DOC` (código fuente
verificado) usan un mensaje genérico de envoltura — usan `MAC_MSG_
REPEAT`/`MAC_MSG_OTHERS`, misma familia que `ISU_INV_SINGLE_
PROCESSING` (EA19). Por eso esta primera versión usa `SY-MSGID`/
`MSGNO`/`MSGTY`/`MSGV1-4` directo, sin el mecanismo de lectura del
log BAL de EA00/EA20 — **pendiente de confirmar con un caso real que
falle** (mismo pendiente que en EA19, todavía sin resolver tampoco
ahí).

## Hallazgo en QA (30/12/2026): I_ICREASON vacío revienta en bruto

Primera prueba real: `ZFI_FM_INVOICE_CANCEL` con `I_OPBEL =
616500002868`, `I_ICREASON` vacío (siguiendo la hipótesis original de
que `ICREASON` siempre queda en `SPACE` en este sistema). Resultado:
la ejecución "salta" con un error de ayuda F1 `E9011` ("No existe
TE272"), en vez de devolver un `NOK` limpio.

**Depurado con breakpoint**: el error salta dentro de la llamada a
`ISU_REVERSE_CA_BILL_DOC` (código interno no visto, probablemente al
intentar construir un texto a partir del motivo de anulación para un
mensaje/log).

**Verificado en SE16N que la anulación en sí SÍ funcionó**, a pesar
del error:
- `ERDK` (`OPBEL = 616500002868`): `NºDocAnul = 610000009134`,
  columna "A" (anulado) marcada, modificado el día de la prueba.
- `ERCHC` (`OPBEL = 616500002868`): los dos documentos de cálculo
  ligados (`510100273969`, `510100415124`) muestran el MISMO
  `NºDocAnul = 610000009134` y la MISMA `Fe.anul.`/`FeCntbAnul` que la
  factura — consistente, sin ningún documento a medias.

Esto descarta la hipótesis inicial de que hiciera falta un mecanismo
tipo `MSG_OPEN`/log BAL (como en EA00/EA20) — el trabajo real se
completa correctamente; el error salta DESPUÉS, en algo secundario
(probablemente de reporting/mensajería) que no tolera un motivo de
anulación sin fila en `TE272`.

**Repetida la llamada con el MISMO `OPBEL`** (ya anulado): esta vez NO
salta el error — consistente con que el documento ya está anulado y
el código toma otro camino.

**Causa real**: `REACAN04` valida esto él mismo, de forma limpia,
ANTES de llamar a nada (`AT SELECTION-SCREEN`, `SELECT SINGLE * FROM
v_te272_inv WHERE bcreason = icreason`, `MESSAGE e305(eb)` si no
existe) — nosotros no replicábamos esa validación, así que el mismo
problema de fondo (motivo vacío sin fila en `TE272`) nos revienta
tarde y en bruto en vez de limpio y pronto.

**Motivos de anulación válidos en este sistema** (SE16N, tabla
`TE272`): `00` Reclamación Cliente, `01` Cálculo erróneo, `02`
Facturación errónea, `03` Instalación Desconectada, `04` Tarifa
incorrecta. Ninguno es "vacío".

**Decisión del usuario (30/12/2026)**: `I_ICREASON` pasa a ser
**obligatorio** (no se elige un valor por defecto de negocio sin
indicación de Diego). Se añade una validación propia replicando la de
`REACAN04` (`SELECT SINGLE * FROM v_te272_inv WHERE bcreason =
i_icreason`) — si no existe, `NOK` limpio con código `102` antes de
llamar a ninguna FM.

**Importante — documento de prueba "quemado"**: el `OPBEL`
`616500002868` usado en esta prueba quedó anulado de verdad en QA.
Para la próxima prueba (con el fix y un motivo válido) hace falta un
`OPBEL` nuevo, no reutilizar este.

## Segundo hallazgo en QA (30/12/2026) y fix definitivo: falta abrir un log BAL

Con el fix anterior activado (`I_ICREASON` obligatorio) se probó con
otro `OPBEL` y un motivo válido. Esta vez el error fue distinto (no
`TE272`): un popup de "Información" (`"Anulación del documento de
cálculo ... ejecutada correctamente"`) seguido de un mensaje de
negocio real, `AH 330` — *"Ha intentado anular el documento de cálculo
510100297987. Esto no es posible ya que existe un documento de
cálculo 510100656742, cuyo fin del período de cálculo 06.11.2024 es
posterior al período 06.09.2024 del documento de cálculo
510100297987. Procedimiento: Anule primero el documento de cálculo
510100656742."* — una validación de secuencia de documentos de
cálculo, el mismo tipo de regla de negocio que `AH 371` ("secuencia
sin huecos") en `zfi_fm_billing_execute`. Documento de cálculo con
cadena de correcciones encadenadas (fuera de alcance, ver cabecera del
`.abap`), pero el problema real no es de alcance: **la ejecución se
cortó por completo** (no devolvió un `NOK` limpio), confirmado
explícitamente por el usuario.

Esto descarta que el problema de la primera prueba (`TE272`) fuera
solo "el motivo de anulación está vacío" — el patrón de fondo es más
general: **sin un log de aplicación (BAL) abierto, cualquier error
`MAC_MSG_*` dentro de `ISU_REVERSE_CA_BILL_DOC`/
`ISU_REVERSE_CA_BILL_DOC_1` escapa en bruto**, sea cual sea su causa
concreta. Esto es exactamente el mismo problema ya resuelto en
`zfi_fm_billing_execute` (ver su `docs/investigacion.md`) para
`ISU_SCHEMA_EXECUTE` — solo que aquí se había descartado erróneamente
al principio, razonando que como `ISU_SELECT_BILL_DOC`/
`ISU_REVERSE_CA_BILL_DOC` no abren su propio log internamente (a
diferencia de `ISU_INV_SINGLE_PROCESSING` en EA19), no haría falta
abrir uno nosotros. Esa conclusión era incorrecta: `REACAN04` SÍ abre
uno él mismo, en su propia `INITIALIZATION`:

```
PERFORM protocol_init USING g_handle co_msg_appl_log_in ' ' g_error_flag.
```

**Valor de `CO_MSG_APPL_LOG_IN` verificado con breakpoint**: `'IU21'`
(`CONSTANTS: co_msg_appl_log_in TYPE balhdr-object VALUE 'IU21'.`) —
objeto de log de aplicación distinto del `'IU00'` de EA00 y del
`'IU02'` de EA20/EA19, propio de EA13.

**Fix**: se abre un log con `MSG_OPEN` (objeto `'IU21'`, número
externo = `GUID_CREATE` propio, `X_NO_DIALOG='X'`) justo después de
validar `I_OPBEL`/`I_ICREASON` (paso 1c), ANTES de cualquier llamada
real — mismo orden que la `INITIALIZATION` de `REACAN04`. Se cierra en
TODOS los caminos de salida (éxito y cada error). En los dos pasos de
riesgo (`ISU_SELECT_BILL_DOC`, `ISU_REVERSE_CA_BILL_DOC`) se aplica el
mismo mecanismo completo de recuperación de mensaje específico que
`zfi_fm_billing_execute`/`zfi_fm_billing_cancel`: capturar `SY-MSG*`
en variables locales ANTES de tocar nada más, guardar+cerrar el log
(`MSG_PREPARE_CLOSE`+`MSG_ACTION` acción `'017S'`+`COMMIT WORK`+
`MSG_CLOSE` — imprescindible ANTES de leer, `BAL_DB_SEARCH`/
`BAL_DB_LOAD` leen de BD, no de memoria), y buscar el mensaje real
(`BAL_DB_SEARCH`+`BAL_DB_LOAD`+`BAL_LOG_MSG_READ`, primer mensaje tipo
`A`/`E` con texto no vacío), con el respaldo `SY-MSG*` si la lectura no
trae nada útil. En los pasos de FIKEY (`ISU_INV_CHECK_FIKEY_FOR_BW`,
`FKK_FIKEY_CHECK`, `FKK_CALL_EVENT_1113`) basta con cerrar el log sin
leerlo (excepciones `RAISE` explícitas, no `MAC_MSG_*`, menor riesgo de
que escapen en bruto).

**Pendiente de volver a probar** con ambos fixes (`I_ICREASON`
obligatorio + log BAL) y un `OPBEL` nuevo sin cadena de correcciones
encadenadas (para probar primero el camino simple que sí cubrimos).

## Validado en QA (31/12/2026): OK confirmado, NOK confirmado con mecanismo de log BAL funcionando

Con ambos fixes activos, el usuario probó con varios `OPBEL` reales
localizados vía `ISU_S_EITERDK_SELECT_ALL`. **Todos** dieron `NOK` —
pero esta vez limpio, sin cortar la ejecución en ningún caso:

- `I_OPBEL=616500001734`, `I_ICREASON='01'` → `NOK`, `CODE='005'`,
  `DESCRIPTION` = `"Imposible anular documento 616500001734; existe
  mín.un documento subsigui..."` (texto completo recuperado del log
  BAL — el mecanismo de lectura funciona).
- `I_OPBEL=616500001050`, `I_ICREASON='01'` → `NOK`, `CODE='006'`,
  `DESCRIPTION` = `"Error SAP AH 332 (tipo E): 510100279070"` (esta
  vez el log BAL no tenía el mensaje con texto útil — cayó al
  respaldo `SY-MSG*`, que da el número de mensaje y el documento
  afectado pero sin el texto humano completo; sigue siendo un `NOK`
  limpio, que es lo que importa).

Ambos son la MISMA familia de regla de negocio que `AH 330` (ver
hallazgo anterior): el documento tiene uno o más documentos
posteriores/correcciones encadenadas sin anular primero — exactamente
el escenario que esta primera versión deja fuera de alcance
(selección manual de documentos "dependientes", `FORM EVENT_R502`).
Confirma además, de paso, algo importante sobre los datos de prueba de
este sistema: **la mayoría de las facturas reales que aparecen vía
`ISU_S_EITERDK_SELECT_ALL` ya tienen documentos encadenados** — hace
falta una factura MUY reciente (sin corrección posterior todavía) para
caer dentro del alcance actual.

**Camino OK confirmado**: `I_OPBEL=610000009130` (la factura que
generó `ZFI_FM_INVOICE_CREATE` en esta misma ola — recién creada, sin
ningún documento posterior) + `I_ICREASON='01'` → `E_RESULT='OK'`,
`ES_ERROR` vacío (`CODE='000'`). Confirma que, cuando no hay ningún
error, el flujo completo (log BAL abierto → `FKK_FIKEY_CHECK` →
`ISU_SELECT_BILL_DOC` → conversión de tipos → `ISU_REVERSE_CA_BILL_
DOC` → `COMMIT WORK` → cierre del log) funciona de principio a fin sin
abrir ningún popup ni dejar el log sin cerrar.

**Conclusión sobre el alcance**: dado que en la práctica casi todos
los documentos reales de este sistema tienen cadenas de correcciones,
el caso "simple" (sin cadena) cubierto por esta primera versión puede
ser poco representativo del uso real en producción. Pendiente de
trasladar esto a Diego para decidir si hace falta ampliar el alcance a
incluir documentos dependientes (replicar `FORM EVENT_R502`).

## Pendiente / no verificado

- No probado todavía en QA (ni camino OK ni NOK) — primera versión.
- Si el mecanismo simple de `SY-MSG*` basta para el mensaje
  específico, o hace falta el mecanismo de lectura del log BAL (ver
  sección de mensajes de error arriba).
- Integración CI (`ISU_INV_ISU2CI_TRANSFER_PROMPT`) deliberadamente
  deshabilitada — no replicada, impacto no evaluado.
- Selección manual de documentos de cálculo dentro de la factura, y
  anulación de documentos "dependientes" (cadenas de correcciones,
  `FORM EVENT_R502`) — fuera de alcance de esta primera versión.
- `CORDATE` no se expone como parámetro (se usa siempre `SY-DATUM`) —
  no verificado si haría falta en un sistema con el customizing
  `TE503-STSAM` activo (en ese caso, `REACAN04` pide una fecha de
  corrección explícita en pantalla).
- Autorización RFC del usuario técnico sobre el documento/contrato —
  no verificado.
