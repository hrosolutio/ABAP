# Traza de la investigación (no hay Diseño Funcional de origen)

Igual que `zfi_fm_invoice_reprint`, este desarrollo (`SAP_ATC_0051`,
Ola 2) no tiene DF. Mismo criterio de Diego: no hay documentación, son
las transacciones estándar del sistema las que hay que exponer; la
entrada es la de la pantalla de la transacción, y la salida debe llevar
el mensaje de SAP y el código de retorno, tanto en el caso OK como en
el de error (salvo decisión explícita en contra para un desarrollo en
concreto, como pasó con `zfi_fm_invoice_reprint`).

## Transacción de origen

**EA00** — "Ejecutar cálculo" (según nomenclatura de Eva en el correo
de Diego).

## Estado de la investigación: EN CURSO (retomada 01/12/2026)

Investigación empezada antes de aparcarla para centrarnos en probar
`zfi_fm_invoice_reprint` en QA. Lo ya localizado hasta el momento:

- Programa: **`SAPLEA02`** (a diferencia de `REAPRIN0`/EA60, este SÍ es
  un módulo de diálogo con pantallas de verdad, no un report normal con
  pantalla de selección automática) — pendiente de reconfirmar en SE93.
- Dispatch: **`PAI_100`** → **`PROCESS_BILL_SELECTION`** (árbol de
  despacho ya identificado como profundo).
- Detectada mayor complejidad real de la prevista: **secuenciación de
  órdenes de cálculo** y **estados `MDUS`** — pendiente de detallar
  cómo afecta exactamente a la réplica del comportamiento estándar en
  el RFC.

## Árbol de despacho de PROCESS_BILL_SELECTION (01/12/2026)

Confirmado con el código real de la FORM: hay dos ejes que se
combinan, mucho más complejo que el árbol de EA60:

1. **Modo**: facturación/disparo real (`EBISID-BITRIGRAD` o
   `EBISID-SIMMTRAD`) vs. simulación pura (`EBISID-SIMOTRAD`) vs.
   "bigcheck" (validación, `BIGCHECKALL`, se ejecuta siempre al final
   para todos los modos).
2. **Ámbito de selección**: por contrato (`EBISID-VERTRAGRAD`), por
   instalación (`EBISID-ANLAGERAD`), por cuenta contrato
   (`EBISID-ACCOUNTRAD`), o por porción/selección de disparo
   (`EBISID-PORTIONRAD` + `EBISID-PORTION`, o `EBISID-TRIGSELRAD` +
   `IETRG_SELECTION`).

Cada combinación llama a una FORM distinta:
- Modo real: `CONTRACTBILLCONTRACTSIM` / `INSTALLBILLINSTALLSIM` /
  `ACCBILLACCSIM` / `PORTIONBILLPORTIONSIM`.
- Modo simulación pura: `CONTRACTSIMULATION` / `INSTALLATIONSIM` /
  `ACCSIM` / `PORTIONSIM`.

Antes de esto, `DATA_COLLECTION` hace la selección real de contratos
(tabla `IEVER`) a partir de los criterios de `EBISID` — todavía no se
ha visto su código.

## DECISIÓN DE ALCANCE (01/12/2026)

Sin DF ni contexto de Diego que indique otra cosa, se decide acotar
esta primera versión del RFC a **un único camino**: cálculo real de
**un contrato concreto** (`VERTRAG`), no simulación ni los otros
ámbitos de selección (instalación/cuenta/porción). Esto corresponde a
`EBISID-VERTRAGRAD = 'X'` + modo facturación/disparo real → FORM
**`CONTRACTBILLCONTRACTSIM`**.

## DATA_COLLECTION (camino EBISID-VERTRAGRAD) — 01/12/2026

Para nuestro camino (`VERTRAGRAD` + `VERTRAG` informado), la selección
es simple: `ISU_DB_EVER_SINGLE` (`X_ACTUAL = 'X'`) para leer el
contrato. Pero hay filtros **comunes** que se aplican después,
independientemente del camino de selección, y que sí aplican a modo
facturación real (no bigcheck, no simulación pura):
- Se elimina el contrato si no tiene `ANLAGE` (instalación).
- Se elimina el contrato si `EVER-BILLFINIT` (fin técnico de
  facturación) no está vacío.
- Hay un `CALL CUSTOMER-FUNCTION '002'` (user-exit) que no se sabe si
  está implementado — no replicado en esta primera versión.
- Si no queda ningún contrato seleccionado → error.

## BILLINGRUNNO — 01/12/2026

Se genera siempre, no es un dato de entrada: `MODULE PAI_100 INPUT`
(caso `WHEN co_prcs`, justo antes de `PROCESS_BILL_SELECTION`) hace
`PERFORM number_get CHANGING billingrunno`, que llama a
`CALL FUNCTION 'ISU_NUMBER_GET'` sobre el objeto de rango de números
`'ISU_BIRUN'`.

## CONTRACTBILLCONTRACTSIM — 01/12/2026

El núcleo real: por cada contrato (en nuestro caso, uno), construye un
filtro (`ISUSE_FILTER`, campos `ABRDATS` y `VERTRAG` confirmados por
el propio código fuente) y llama a `ISU_ALL_TRIGG_OF_INSTALL_BILL`
(`X_SIMULATION = EBISID-SIMMTRAD`, que para facturación real —
`EBISID-BITRIGRAD`— es `space`). Por cada documento generado hace
`BILLINGRUNWRITE` (registra el contrato+documento en la tabla de la
tanda de facturación — bookkeeping de pantalla, no replicado) y
`END_KPI_PROCESS` (cierre de monitorización, diferido porque procesa
varios contratos en bucle — no hace falta en nuestro caso de un solo
contrato, ver más abajo). Termina con `COMMIT WORK`.

## ISU_ALL_TRIGG_OF_INSTALL_BILL — interfaz completa (SE37, 02/12/2026)

Verificada su interfaz y su código fuente completo. Puntos clave:
- `X_WRITE_NO_KPI_END` por defecto (`SPACE`): la propia función abre y
  cierra su KPI sola vía `START_KPI_PROCESS`/`END_KPI_PROCESS`
  internamente. `CONTRACTBILLCONTRACTSIM` pasa `'X'` porque difiere el
  cierre al procesar varios contratos en bucle — como nuestro RFC
  procesa un único contrato por llamada, se deja el valor por defecto
  y no hace falta replicar `END_KPI_PROCESS`.
- `X_AUTH_IEVER` (`OPTIONAL`): si se deja vacío, el bucle de chequeo de
  autorización (`ISU_AUTH_CONTRACT` / `ISU_AUTHORITY_CHECK_REGIOGROUP`)
  simplemente no itera nada — no da error. Decisión consciente: no se
  informa, confiando en que el mecanismo estándar de autorización RFC
  del usuario técnico ya cubre esto.
- `X_NO_INVOICE` por defecto (`SPACE`), igual que
  `CONTRACTBILLCONTRACTSIM`: el cálculo genera también el documento
  facturable en el mismo paso.
- El bloqueo de la instalación (`ENQUEUE`/`DEQUEUE`) lo gestiona la
  propia función internamente.
- `YT_BILLDOC_NUMBER` (TABLES, estructura `ISU_BILLDOC_NUMBER` —
  verificada en SE11: un simple `CHAR12`, campo `BELNR`) se cablea
  directamente como la salida del RFC. Se descarta exponer
  `Y_RTP_BILLDOC` (`ISU_T_RTP_BILLDOC_NUMBER`): además del `BELNR`
  trae datos técnicos del motor de tarificación (`Y_RTPINTF`) con un
  componente `EXEC` que es una **referencia a objeto** — no se puede
  serializar por RFC.

## ET_BELNR: EXPORTING moderno, no TABLES clásico (10/12/2026)

`ISU_BILLDOC_NUMBER` es una estructura, no un tipo tabla — para la
sección `TABLES` clásica de `ISU_ALL_TRIGG_OF_INSTALL_BILL` eso basta
(SAP trata una estructura ahí como tabla estándar de esa línea por
debajo), pero para nuestro propio RFC no tiene sentido seguir ese
patrón antiguo. Se encontró **`T_BC_BELNR_SIM`**, un tipo tabla
estándar de línea `ISU_BILLDOC_NUMBER` (confirmado en SE11, y usado
también así internamente por `ISU_ALL_TRIGG_OF_INSTALL_BILL` para su
variable `KPI_BILLDOC_NUMBER`) — con eso, `ET_BELNR` se expone como un
`EXPORTING` normal y moderno, tipado `T_BC_BELNR_SIM`, en vez de una
sección `TABLES`. La llamada a `ISU_ALL_TRIGG_OF_INSTALL_BILL` sigue
pasando `et_belnr` tal cual a su parámetro `TABLES yt_billdoc_number`
(sigue siendo una tabla estándar internamente, compatible en tipo de
línea), así que no cambia nada ahí.

## Dump real en prueba RFC: X_WRITE_NO_KPI_END (10/12/2026)

Probado contra un contrato con un escenario de error real ("Periodo
superior a 31 días no permitido en TP / PSVA" - confirmado que `EA00`
estándar da el mismo error con el mismo contrato/fecha, cancelando el
contrato de forma controlada). Al probar nuestro RFC con una llamada
RFC de verdad (`CALL FUNCTION 'ZFI_FM_BILLING_EXECUTE' DESTINATION
'NONE'`, con `EXCEPTIONS SYSTEM_FAILURE`/`COMMUNICATION_FAILURE`
declaradas), el resultado fue un fallo de `SYSTEM_FAILURE` con el
mismo texto de error — es decir, un dump real dentro de nuestra
función, no un `NOK` controlado.

Causa encontrada en el código fuente de `ISU_ALL_TRIGG_OF_INSTALL_BILL`,
rama de error (`IF SY-SUBRC <> 0`): si `X_WRITE_NO_KPI_END` está vacío
(nuestro valor inicial, pensando que así la función gestionaba su KPI
sola), se ejecuta un `END_KPI_PROCESS` adicional ahí mismo que el
propio comentario del desarrollador de SAP señala como frágil ("se
traga el último mensaje puesto") justo antes de relanzar la excepción.
`CONTRACTBILLCONTRACTSIM` evita esa rama pasando `X_WRITE_NO_KPI_END =
'X'`. Cambiado a `'X'` (constante `gc_true`) en nuestra llamada —
pendiente de volver a probar para confirmar que ya no dumpa.

Se acepta como pendiente no replicar `END_KPI_PROCESS` nosotros mismos
(bookkeeping de monitorización, no afecta a si se genera el documento).

## CAMBIO DE ARQUITECTURA: clase + SUBMIT (11/12/2026)

Depurado paso a paso (varias horas) el origen real del `SYSTEM_FAILURE`:
el mensaje "Periodo superior a 31 días..." se lanza dentro de
`ISU_ZV_00017` (variante Z de tarifa, `FUNCTION` que incluye
`IEVARBASIC`, el include estándar de variantes IS-U) vía la macro
estándar `MAC_MSG_PUTX`. Por su comportamiento (aparece en la barra de
estado y aborta todo el proceso en vez de seguir a la siguiente línea),
es casi seguro un `MESSAGE TYPE A` ("Abbruch"). Confirmado contra
`EA00` estándar: con el mismo contrato/fecha, da el mismo mensaje pero
de forma controlada (log + "Procesamiento de contrato ... cancelado" +
"Fin del cálculo") — porque `EA00` SÍ tiene una pantalla a la que el
aborto puede volver.

Confirmado con el report de prueba (`CALL FUNCTION
'ZFI_FM_BILLING_EXECUTE' DESTINATION 'NONE'` con `EXCEPTIONS
SYSTEM_FAILURE`/`COMMUNICATION_FAILURE` declaradas): el mismo mensaje
llega, pero como excepción `SYSTEM_FAILURE` del protocolo RFC — se
escapa de la función entera, nunca llega a nuestro propio `IF sy-subrc
<> 0`. Ni `X_WRITE_NO_KPI_END = 'X'` ni `DEQUEUE_ALL` (probado por
analogía con `zfa_fm_calcular_fraudes`, que usa ese patrón para un
problema de bloqueos distinto) cambiaron nada — confirma que no es
ajustable desde nuestra propia llamada.

**Intento de solución (probado y revertido)**: se movió la lógica real
a una clase (`ZCL_FI_BILLING_EXECUTE`, mismo patrón que
`ZCL_FA_CALCULO_FRAUDES`), invocada desde `ZFI_FM_BILLING_EXECUTE` vía
`SUBMIT zfi_r_billing_exec_run ... AND RETURN` en vez de llamarla
directamente, para darle al aborto una pantalla a la que volver sin
tirar abajo la llamada RFC.

Nota: `CALL FUNCTION ... DESTINATION 'NONE'` (como en
`zfa_fm_calcular_fraudes`) **no sirve aquí** — ese patrón resuelve
choques de bloqueos (una sesión ya tiene `ENQUEUE` de facturación
activo y otra choca), no el problema de "necesita una pantalla a la
que abortar". Ya lo probamos (es básicamente lo que hace
`ZTEST_BILLING_EXECUTE`) y seguía dando `SYSTEM_FAILURE`.

**Probado en QA (11/12/2026) y REVERTIDO**: llamando a
`ZFI_FM_BILLING_EXECUTE` (la propia RFC) con `DESTINATION 'NONE'` —
que es la forma correcta de simular cómo llama MuleSoft de verdad, no
probarlo solo por `SE37` en modo diálogo — el `SUBMIT` seguía
necesitando intervención manual (aceptar el popup de KPI/Emma, volver
atrás de la pantalla en blanco con el error) antes de devolver
control. Para una llamada RFC real sin nadie delante, esto se habría
quedado colgado esperando un clic que nunca llega — peor que el
`SYSTEM_FAILURE` de antes. Y encima, al volver del `SUBMIT`,
`SY-MSGID`/`MSGNO`/`MSGTY` ya estaban vacíos (el retorno de pantalla
los limpia) — ni siquiera se recuperaba el mensaje genérico de
respaldo. Revertido a la versión directa (sin clase, sin `SUBMIT`).

**Aclarado por el usuario (14/12/2026)**: MuleSoft no trata
`SYSTEM_FAILURE` como alternativa válida — espera los campos del RFC
siempre rellenos (`E_RESULT`/`ES_ERROR`); cualquier otra cosa la
tratan como un fallo de SAP, no como un resultado de negocio. Así que
"aceptar la limitación" no es una opción real — hay que resolverlo de
verdad.

## Nueva hipótesis: MSG_OPEN/MSG_CLOSE (14/12/2026)

Revisando `MODULE PAI_100` de nuevo: antes de llamar a
`PROCESS_BILL_SELECTION`, hace `PERFORM msg_open USING msg_handle
extnumber co_msg_appl_log_bi` — abre un log de aplicación (BAL) con
`CALL FUNCTION 'MSG_OPEN'` (objeto `CO_MSG_APPL_LOG_BI = 'IU00'`,
verificado en el código fuente). Hipótesis: las macros `MAC_MSG_*`
(incluida `MAC_MSG_PUTX`, la que lanza el mensaje de los 31 días)
puede que comprueben si hay un handle de este tipo abierto antes de
decidir cómo tratar un mensaje de error — con uno abierto (como pasa
siempre en `EA00`), lo registran en el log y relanzan la excepción con
normalidad; sin ninguno (nuestro caso hasta ahora, nunca llamábamos a
nada parecido a `MSG_OPEN`), caen al aborto crudo que estamos viendo.

Verificada en SE37 la interfaz completa de `MSG_OPEN` (función
estándar, no custom): `Y_MSG_HANDLE LIKE EMSG_GEN-HANDLE`, `XY_PARM
TYPE EEMSG_PARM_OPEN` (campos `APPL_LOG`/`EXTNUMBER` confirmados por
el propio `PAI_100`), y un parámetro que `PAI_100` no usa pero
nosotros sí necesitamos: `X_NO_DIALOG` (para que no haga falta ninguna
confirmación manual, al ser una llamada RFC sin pantalla). También
`CO_MSG_SAVE = '017S'` (constante usada por `MSG_CLOSE` al llamar a
`MSG_ACTION` para guardar el log).

Replicado en `ZFI_FM_BILLING_EXECUTE`: `MSG_OPEN` (`X_NO_DIALOG='X'`,
`X_LOG='X'`, `APPL_LOG='IU00'`, `EXTNUMBER=<billingrunno>`) antes de
llamar a `ISU_ALL_TRIGG_OF_INSTALL_BILL`, y `MSG_PREPARE_CLOSE` +
`MSG_ACTION` (guardado) + `MSG_CLOSE` al final, pase lo que pase (OK o
NOK) — sin la parte de "mostrar protocolo" de `MSG_CLOSE`, que no
interesa en RFC.

**Confirmado en QA (14/12/2026)**, probando con destino RFC real desde
SE37 (no SE37 en modo diálogo) contra el caso real de los 31 días
(contrato `3004151019`, `ABRDATS 20261124`): ya NO se cuelga ni escapa
como `SYSTEM_FAILURE`. Resultado observado: `E_RESULT = 'NOK'`,
`ES_ERROR-CODE = '001'`, `ES_ERROR-DESCRIPTION = "Error SAP AJ 097
(tipo E)"`, `ET_BELNR` con 0 entradas. La hipótesis MSG_OPEN/MSG_CLOSE
queda confirmada para el problema del aborto/`SYSTEM_FAILURE`.

## Mensaje genérico vs. mensaje específico (14/12/2026)

El resultado anterior es limpio (`NOK` en vez de `SYSTEM_FAILURE`),
pero el mensaje (`AJ` 097) no es el original de negocio ("Periodo
superior a 31 días...", `ZFA_MC_001` 055) sino el genérico que
`ISU_SCHEMA_EXECUTE` construye en su rama `WHEN OTHERS`:

```
mac_msg_text 'ISU_BI_009' ...
mac_err_parm '097' 'AJ' wss-programm wss-schemanr ... general_fault
```

Esto sobrescribe `SY-MSGID`/`SY-MSGNO` con `AJ`/`097` antes de
relanzar `GENERAL_FAULT`, perdiendo el mensaje original de
`SY-MSG*` — aunque el mensaje original SÍ queda grabado en el log BAL
que abrimos nosotros con `MSG_OPEN`, porque se registra antes de que
`ISU_SCHEMA_EXECUTE` lo sobrescriba.

El usuario pidió explícitamente la solución completa (recuperar el
mensaje real), no un parche barato (enriquecer el genérico con
`SY-MSGV1`/`MSGV2`). Implementado así:

1. Nada más fallar `ISU_ALL_TRIGG_OF_INSTALL_BILL`, se guardan
   `SY-MSGID`/`MSGNO`/`MSGTY`/`MSGV1`/`MSGV2` en variables locales
   (`lv_fb_*`) — de respaldo, y porque las llamadas BAL siguientes
   pueden pisar `SY-MSG*`.
2. Se construye un filtro BAL (`BAL_S_LFIL`) por objeto `'IU00'` +
   `EXTNUMBER` = número de run de facturación (el mismo que se pasó a
   `MSG_OPEN`).
3. `BAL_DB_SEARCH` (interfaz verificada en SE37) → `E_T_LOG_HEADER`.
4. `BAL_DB_LOAD` (interfaz verificada en SE37) → `E_T_LOG_HANDLE` +
   `E_T_MSG_HANDLE` (uno por mensaje grabado en el log).
5. Los `MSG_HANDLE` se ordenan por `MSGNUMBER` ascendente y se leen
   uno a uno con `BAL_LOG_MSG_READ` (interfaz verificada en SE37),
   tomando el primero de tipo `A` o `E` con `E_TXT_MSG` (texto
   renderizado, con variables ya sustituidas) no vacío — se asume que
   es el mensaje original de negocio, grabado antes que el genérico.
6. Si se encuentra, `ES_ERROR-DESCRIPTION` = ese texto. Si no, se cae
   al mensaje genérico enriquecido con `lv_fb_msgv1`/`msgv2`. Si
   tampoco hay nada, un texto técnico genérico final.

**Primera prueba en QA (14/12/2026)**: seguía saliendo el genérico
(`AJ 097`). Causa encontrada: `BAL_DB_SEARCH`/`BAL_DB_LOAD` leen de
BASE DE DATOS, no del buffer en memoria del log que abre `MSG_OPEN` —
mientras no se guarde (`MSG_ACTION`, acción `'017S'`, lo que hace
`MSG_CLOSE` normalmente al final) no hay nada que encontrar
(`BAL_DB_SEARCH` devuelve `LOG_NOT_FOUND`), así que siempre caía al
respaldo genérico. Corregido: en el camino de error se guarda y cierra
el log (`MSG_PREPARE_CLOSE` + `MSG_ACTION` + `COMMIT WORK` +
`MSG_CLOSE`) justo después de capturar el respaldo `SY-MSG*`, ANTES de
intentar leer el log — ya no se espera al cierre general del final de
la función (que ahora solo aplica a los caminos OK / sin documentos,
controlado con una variable `LV_LOG_CLOSED` para no cerrar el mismo
handle dos veces).

**Confirmado en QA (14/12/2026)**, tras el fix de guardado/cierre
reordenado: `ES_ERROR-DESCRIPTION` = `"ERROR - Periodo superior a 31
días no permitido en TP / PSVA"` — el mensaje específico real, no el
genérico `AJ 097`. Caso de los 31 días cerrado.

## Camino OK confirmado en QA (15/12/2026)

Búsqueda de un candidato sin el problema de los 31 días, vía `SE16N`
sobre `ETRG` (`TRIGSTAT = 2`, `ABRVORG` reciente) + `EVER` (contrato
activo para la `ANLAGE` del trigger). Varios candidatos intermedios
fallaron por **otras validaciones de negocio reales** (no bugs
nuestros, confirmado comparando contra la transacción estándar `EA00`
con los mismos datos — falla igual):

- `ANLAGE 6100870332` / `ANLAGE 6100870558` (operación de cálculo
  `03`): mensaje `AH 371` - "Orden cálc.p.inst.&1, fe.cálc.planif.&2,
  op.cálc.&3 no está en selección" (validación estándar de SAP sobre
  secuencia/selección de órdenes de cálculo - confirmado también en
  `EA00` directamente, mismo error). No se investigó más a fondo el
  porqué de fondo (posible consulta MDUS pendiente u otra condición),
  al no ser un problema de nuestro RFC.

Candidato bueno encontrado con operación `01` y contrato activo sin
fecha de baja: `VERTRAG = 3012505457`, `ANLAGE = 6100870556`,
`I_ABRDATS = 20261130`. Resultado: `E_RESULT = 'OK'`, `ES_ERROR-CODE =
'000'` (sin descripción), `ET_BELNR` con 1 entrada (`BELNR =
510000012417`). **Camino OK confirmado de punta a punta**: genera el
documento de facturación real y hace `COMMIT WORK`.

## Pendiente / no verificado

- Qué hacer si `YT_ETRG_ERROR` viene con contenido pero `SY-SUBRC = 0`
  (éxito parcial): tratado como NOK si no se generó ningún documento,
  OK si se generó al menos uno — hipótesis razonada, no confirmada con
  un caso real.
- `CALL CUSTOMER-FUNCTION '002'` (en `DATA_COLLECTION`) y `'006'` (en
  `ISU_ALL_TRIGG_OF_INSTALL_BILL`): no se sabe si están implementados
  en este sistema.
- Autorización RFC del usuario técnico sobre `BUKRS`/`SPARTE`/región
  del contrato (al no informar `X_AUTH_IEVER`) — no verificado con un
  caso real que fuerce una autorización insuficiente.
