# Investigación — ZFI_FM_BILLING_CANCEL (SAP_ATC_0031, EA20)

Sin Diseño Funcional de origen. Investigación hecha leyendo código
fuente real en SE38/SE37 (sin depurar), siguiendo el mismo método que
en `zfi_fm_invoice_reprint` y `zfi_fm_billing_execute`.

## Localización de la cadena real

`EA20` (Anular cálculo) comparte **el mismo programa** que `EA00`
(`SAPLEA02`) — mismo `MODULE PAI_100`, distinto modo de despacho
(`co_rev`, reversión), que llama a `PERFORM CANCEL_BILLING`.

`FORM CANCEL_BILLING` (fuente completo verificado) tiene **dos
caminos** según el radio-button marcado en pantalla:

- `EBISID-SINGLEBELNRRAD`: anula **un documento concreto**
  (`EBISID-STORNOBELNR`) → `CALL FUNCTION 'ISU_BILL_CANCELLATION'`
  con `X_BELNR`.
- `EBISID-WHOLERUNRAD`: anula **todos los documentos de una tanda de
  facturación completa** (bucle sobre `IBILLRUN`, de más reciente a
  más antigua) → `ISU_BILL_CANCELLATION` por cada uno.

**Decisión de alcance (usuario, 15/12/2026)**: esta primera versión
cubre solo el camino de **un documento concreto** (`SINGLEBELNRRAD`),
igual que se acotó `EA00` a un solo camino de los 8 posibles. La
anulación de tanda completa queda pendiente de que Diego confirme si
hace falta.

## FORM CANCEL_BILLING — detalle relevante

- Antes de llamar al motor, genera un número externo para el log de
  aplicación con `GUID_CREATE` (`EV_GUID_32`, tipo del parámetro del
  propio FORM: `EMMA_BPGUID_C`) y abre el log con `MSG_OPEN` (objeto
  `'IU02'` — `CO_MSG_APPL_LOG_CANC`, distinto del `'IU00'` de EA00).
  Escribe un primer mensaje informativo (`I903(AJ)`) para que el log
  no quede vacío.
- Llama a `ISU_BILL_CANCELLATION` con `X_BELNR` + `X_KPILOGHANDLE =
  log_handle` — pero `log_handle` (`TYPE BALLOGHNDL`) se **declara
  pero nunca se rellena** en el FORM, así que se pasa vacío.
- Excepciones `GENERAL_FAULT`/`SYSTEM_ERROR`/`NOT_QUALIFIED`/
  `FOREIGN_LOCK` (los números de excepción varían de orden entre el
  camino single y whole-run, pero eso no afecta — cada `CALL FUNCTION`
  mapea sus propias excepciones).
- Si OK (`SY-SUBRC = 0`): `COMMIT WORK` + mensaje de éxito
  (`S061(AJ)`/`S062(AJ)`).
- Si `SY-SUBRC = 5` (`OTHERS`): `ROLLBACK WORK` + mensaje genérico
  (`MAC_MSG_OTHERS`).
- Si `SY-SUBRC` 1-4: `ROLLBACK WORK`, marca `EBISID-ERROR_FLAG` — la
  línea que repetiría el mensaje (`mac_msg_repeat`) está **comentada**
  en el estándar: no hace nada especial con el mensaje aquí, confía en
  que ya quedó en `SY-MSG*`/el log por la propia función.
- Siempre, al final: `PERFORM MSG_CLOSE` (mismo handle), tanto para el
  camino single como whole-run.

## ISU_BILL_CANCELLATION — interfaz y código fuente

Interfaz completa verificada en SE37 (todos los parámetros `OPTIONAL`
salvo `X_BELNR`; defaults relevantes: `X_F_MDUSKP = 'X'`,
`X_MDUSREQSEND = 'X'`, `X_SINGLE = 'X'`, `X_COLOGRP_INST = SPACE`).
`CANCEL_BILLING` solo informa `X_BELNR` (y `X_KPILOGHANDLE`, vacío) —
el resto se deja todo en su valor por defecto, replicado así.

Nota del propio código fuente (`note 929157`): la lógica real vive
ahora en `ISU_BILL_CANCELLATION_INTERN` (código no verificado, interno
a la nota) — `ISU_BILL_CANCELLATION` solo arranca/cierra el proceso
KPI y delega el resto. El código fuente visible de la parte antigua
(pre-nota, antes de moverse a `_INTERN`) está comentado/histórico, no
se ejecuta.

**Gestión del handle KPI**: si `X_KPILOGHANDLE` se deja en blanco
(nuestro caso, igual que `CANCEL_BILLING`), la propia función arranca
su propio proceso KPI (`PERFORM START_KPI_PROCESS`) y lo cierra al
final (`PERFORM END_KPI_PROCESS`) — no hace falta que gestionemos
nosotros ningún handle, a diferencia de `ISU_ALL_TRIGG_OF_INSTALL_BILL`
en `ZFI_FM_BILLING_EXECUTE`.

**Camino de error** (código activo, no el comentado):
```
CALL FUNCTION 'ISU_BILL_CANCELLATION_INTERN' ... EXCEPTIONS ... OTHERS = 5.
subrc = sy-subrc.
...
CALL FUNCTION 'MSG_STATUS_APPL_LOG' EXPORTING x_appl_log = 'IU02' IMPORTING y_exist = lf_exist.

IF x_kpiloghandle IS INITIAL AND ( log_handle IS NOT INITIAL OR lf_exist IS NOT INITIAL ).
  PERFORM end_kpi_process ...
  IF subrc <> 0.
    mac_msg_putx_wp co_msg_information '613' 'AH' x_belnr ... " Storno con error
  ENDIF.
  if subrc = 1. raise general_fault.
  elseif subrc = 2. raise system_error.
  elseif subrc = 3. raise not_qualified.
  elseif subrc = 4. raise foreign_lock.
  elseif subrc > 4. raise general_fault.
  endif.
ELSE.
  " rama que no nos aplica (solo si X_KPILOGHANDLE viene informado)
  ...
ENDIF.
```

Como dejamos `X_KPILOGHANDLE` en blanco (igual que `CANCEL_BILLING`),
siempre caemos en la rama `IF x_kpiloghandle IS INITIAL AND (...)`,
donde las excepciones se lanzan con `RAISE` explícito — **no** un
`MESSAGE TYPE A` crudo como el caso de los 31 días en EA00, así que en
principio no se espera un `SYSTEM_FAILURE` por esta vía.

**Mismo problema que AJ 097 en EA00, distinto mensaje**: justo antes
de los `RAISE`, si hay error (`subrc <> 0`), se escribe un mensaje
genérico de envoltura (`mac_msg_putx_wp ... '613' 'AH'`, "Storno con
error, Beleg &1") en el log `'IU02'` — esto sobrescribe `SY-MSGID`/
`MSGNO` con `AH 613` antes del `RAISE`, perdiendo el mensaje original
específico de `SY-MSG*` (aunque sí queda grabado en el log BAL que
abrimos nosotros con `MSG_OPEN`, igual que en EA00).

## Solución aplicada (reutilizada de ZFI_FM_BILLING_EXECUTE)

Mismo mecanismo ya validado en QA para el caso de EA00:

1. Abrir el log (`MSG_OPEN`, objeto `'IU02'`, `EXTNUMBER` = GUID vía
   `GUID_CREATE`, `X_NO_DIALOG = 'X'`) antes de llamar a
   `ISU_BILL_CANCELLATION`.
2. Si falla: guardar `SY-MSG*` como respaldo, guardar y cerrar el log
   YA (`MSG_PREPARE_CLOSE` + `MSG_ACTION` + `COMMIT WORK` +
   `MSG_CLOSE`) — necesario porque `BAL_DB_SEARCH`/`BAL_DB_LOAD` leen
   de BD, no del buffer en memoria (lección aprendida en EA00).
3. Leer el log (`BAL_DB_SEARCH` + `BAL_DB_LOAD` + `BAL_LOG_MSG_READ`,
   objeto `'IU02'` + extnumber = nuestro GUID) para recuperar el
   mensaje específico real, con el genérico (enriquecido con
   `SY-MSGV1`/`MSGV2`) como respaldo.
4. Si OK: `COMMIT WORK` (la función no hace su propio commit, lo
   delega al llamador, igual que `CANCEL_BILLING`).

## Probado en QA (15/12/2026)

- Camino OK: `I_BELNR = 510000012417` (documento generado por
  `ZFI_FM_BILLING_EXECUTE` en su propia prueba OK) → `E_RESULT = 'OK'`.
- Camino NOK: el mismo `I_BELNR` otra vez (documento ya anulado) →
  `E_RESULT = 'NOK'`, mensaje específico real recuperado correctamente
  del log BAL: `"Documento de cálculo 510000012417 ya anulado"` (no el
  genérico `AH 613`).

**Bug encontrado y corregido**: `ES_ERROR-CODE` salía siempre `'000'`
en el camino NOK. Causa: se hacía `ROLLBACK WORK` **antes** de leer
`sy-subrc` para `ES_ERROR-CODE`, y `ROLLBACK WORK` resetea `SY-SUBRC`
a `0` como efecto colateral. Corregido capturando `sy-subrc` (y los
campos `SY-MSG*` de respaldo) en una variable local **antes** del
`ROLLBACK WORK`. `ZFI_FM_BILLING_EXECUTE` no tiene este problema
porque no hace `ROLLBACK WORK` en su camino de error.

## Pendiente / no verificado

- Anulación de tanda completa (`EBISID-WHOLERUNRAD`) fuera de
  alcance, pendiente de que Diego confirme si hace falta.
- Autorización RFC del usuario técnico sobre el documento/contrato —
  no verificado con un caso real que fuerce autorización
  insuficiente.
- No se ha verificado si existe alguna otra validación de negocio que
  pudiera también machacar `SY-MSG*` con un mensaje distinto (como
  pasó con el mensaje `AH 371` de "secuencia de órdenes de cálculo" en
  EA00) — se irá viendo según los casos de prueba reales.
