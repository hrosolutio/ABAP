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
  (verificado), así que `ICREASON` se queda siempre en su valor de
  pantalla por defecto (`SPACE`). No hay lógica de negocio oculta que
  replicar aquí.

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
  `ISU_SELECT_BILL_DOC` (ver arriba) — **pendiente de confirmar si
  son campo-compatibles o si hace falta convertir explícitamente**.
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

## Pendiente / no verificado

- **BLOQUEANTE, verificar antes de activar/probar**: estructura real
  de `STRUC_BELNR` (campo(s) exacto(s)) — si no es compatible con
  `INV_OPBEL` (campo `OPBEL`), hace falta declarar dos tablas internas
  distintas y convertir explícitamente entre ellas antes de pasar los
  datos de `ISU_SELECT_BILL_DOC` a `ISU_REVERSE_CA_BILL_DOC`.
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
