# Investigación — ZFI_FM_INVOICE_CREATE (SAP_ATC_0052, EA19)

Sin Diseño Funcional de origen. Investigación hecha depurando en vivo
(a diferencia de EA00/EA20, localizados leyendo código fuente sin
depurar) más lectura de código fuente real en SE37, siguiendo el mismo
método que en los desarrollos anteriores.

## Localización de la cadena real

`EA19` ("Crear factura (creación individual)") es una pantalla
Fiori/WebGUI sobre el programa **`REAINV05`** — a diferencia de
`EA00`/`EA20` (programa `SAPLEA02`, nivel de contrato IS-U), `EA19`
trabaja a nivel de **socio comercial + cuenta contrato** (facturación
FI-CA).

Campos de pantalla: `Fecha de documento`, `Fe.contabilización`,
`Clave reconciliación` (obligatoria en pantalla), `Lugar comercial`,
`Socio comercial`, `Cuenta contrato`, `Documento simulado`.

Depurando `MODULE PAI` (pantalla 1000):

1. `FORM SET_INVOICE_PARAM` (include `MEAINV01`) arma la estructura
   `ISU21_INVOICE_PARAM` a partir de los campos de pantalla.
2. `CALL FUNCTION 'ISU_INV_SINGLE_PROCESSING'` con `X_VKONTO`/
   `X_PARTNER` (valores sueltos), `X_DIALOG = invoice_param-dialog`
   (siempre `'X'` en la pantalla real, al ser interactiva), `TABLES
   YT_OPBEL`, `CHANGING XY_HANDLE`/`XY_PARAM`.
3. Tras la llamada: `CASE SY-SUBRC. WHEN 0. READ TABLE t_opbel ...
   INDEX 1. IF SY-SUBRC <> 0. "No invoice document was created. Handle
   this status like an error!" g_error_flag = co_true. ENDIF. WHEN 1
   OR 2. g_error_flag = co_true. WHEN OTHERS. mac_msg_others ...
   ENDCASE.` — confirma que SY-SUBRC=0 con tabla de resultado vacía
   también se trata como error.

## ISU_INV_SINGLE_PROCESSING — interfaz y código fuente

Interfaz completa y código fuente verificados en SE37. Puntos clave:

- `X_VKONTO`/`X_PARTNER` (valores sueltos, `OPTIONAL`): la propia
  función los convierte en tablas de rango internamente (`XT_VKONT`/
  `XT_PARTNER`, `ISU_RANGES`) - no hace falta construir rangos
  nosotros.
- Validación propia: si `XT_VKONT[]` y `XT_PARTNER[]` quedan ambas
  vacías tras esa conversión → `MESSAGE e002(fkkinv)` (error). Por eso
  exigimos al menos uno de los dos en nuestro propio RFC.
- `X_DIALOG` (`DEFAULT 'X'`): si se deja en `'X'` (su valor por
  defecto), al final cae en la rama que llama a
  `ISU_INV_SHOW_RESULTS` (pantalla interactiva de resultados) en vez
  de relanzar la excepción. Hay que pasar explícitamente `space` para
  evitarlo (el `DEFAULT` del interface solo aplica si el parámetro NO
  se informa en absoluto, no si se informa vacío).
- `X_SHOW_RESULTS` (`DEFAULT 'X'`): mismo razonamiento, hay que pasar
  `space` explícito.
- `X_FIKEY` (clave de reconciliación, `OPTIONAL`): **PROBADO EN QA
  (22/12/2026) que la hipótesis original de abajo era incorrecta**.
  Dejarla vacía da error real: `>0` `594` ("Indique una clave de
  reconciliación"). `I_OPEN_WITHOUT_DIALOG='X'` en `FKK_FIKEY_CHECK`
  NO genera una clave nueva desde la nada - solo evita preguntar si
  hay que abrir/confirmar una que YA se le pasa. Hace falta generar
  el valor nosotros mismos antes de llamar. Localizado depurando
  `REAINV05` (`EVENT INITIALIZATION`, antes de que se muestre la
  pantalla): genera el valor sugerido con
  `CALL FUNCTION 'FKK_CALL_EVENT_1113'` (`I_HERKF='R4'`, `I_APPLK='R'`,
  `IMPORTING E_FIKEY`) - devuelve un valor tipo `AAMMDD-NNN`
  (verificado en el depurador: `"261222-001"` para el 22/12/2026,
  cabe en los 12 caracteres de `FIKEY_KK`). Replicado: se llama a esta
  misma función para generar `X_FIKEY` antes de `ISU_INV_SINGLE_
  PROCESSING`, no se deja vacío. (`FKK_FIKEY_OPEN` se investigó como
  alternativa pero NO sirve: necesita que `I_FIKEY` ya venga
  informado, no genera un valor nuevo por sí sola.)
- `XY_HANDLE` (`LIKE EMSG_GEN-HANDLE DEFAULT ' '`) y `X_LOG_OBJECT`
  (`OPTIONAL`): si ambos quedan vacíos, el código hace:
  ```
  IF xy_handle IS INITIAL AND x_log_object IS INITIAL.
    l_prot_created = 'X'.
    PERFORM protocol_init USING xy_handle co_msg_appl_log_in space g_error_flag.
    mac_msg_putx co_msg_information '900' 'EB' space space space space space.
  ENDIF.
  ```
  La propia función abre su log de aplicación internamente (objeto
  `CO_MSG_APPL_LOG_IN`, constante no verificada su valor literal, pero
  por el patrón de nombres de EA00/EA20 presumiblemente algo como
  `'IU01'`), y más adelante lo cierra ella misma:
  ```
  IF l_prot_created = 'X' OR x_show_results = 'X'.
    PERFORM fill_prot_table TABLES yt_opbel t_prot.
    PERFORM protocol_handling USING xy_handle g_error_flag.
  ENDIF.
  ```
  Como dejamos `XY_HANDLE`/`X_LOG_OBJECT` vacíos, `l_prot_created`
  siempre queda `'X'` para nosotros, así que este bloque de cierre
  siempre se ejecuta - no hace falta que gestionemos nosotros ningún
  handle de log, a diferencia de `ISU_ALL_TRIGG_OF_INSTALL_BILL` en
  `ZFI_FM_BILLING_EXECUTE` (que si necesitaba `MSG_OPEN`/`MSG_CLOSE`
  propios).
- `X_ERGRD` (`DEFAULT '01'`): `'01'` corresponde al `CASE` interno
  `WHEN co_ergrd_01` → texto "Rechnung erstellen" (crear factura) -
  coincide exactamente con el propósito de EA19/creación individual.
  Se omite, dejando que tome su valor por defecto.

**Camino de error** (relevante, código activo):
```
CALL FUNCTION 'ISU_INV_TRIG_SELECT_DISTINCT' ... EXCEPTIONS not_found=1 iu_error=2 system_error=2 OTHERS=3.
CASE sy-subrc.
  WHEN 0.
  WHEN 1. mac_msg_repeat co_msg_error space. g_error_flag = co_true.
  WHEN 2. mac_msg_repeat co_msg_error space. g_error_flag = co_true. iu_error_happens = 'X'.
  WHEN OTHERS. mac_msg_others sy-subrc 'ISU_INV_TRIG_SELECT_DISTINCT'. g_error_flag = co_true.
ENDCASE.
...
CALL FUNCTION 'ISU_INV_ACC_PROCESSING' ... EXCEPTIONS iu_error=1 system_error=2 OTHERS=3.
CASE sy-subrc.
  WHEN 0.
  WHEN 1. mac_msg_repeat co_msg_error space. iu_error_happens = 'X'.
  WHEN 2. mac_msg_repeat co_msg_error space. system_error_happens = 'X'.
  WHEN OTHERS. mac_msg_others sy-subrc 'ISU_INV_ACC_PROCESSING'.
ENDCASE.
...
ELSE.  " x_show_results <> 'X' (nuestro caso)
  IF system_error_happens IS NOT INITIAL. RAISE system_error. ENDIF.
  IF iu_error_happens IS NOT INITIAL. RAISE iu_error. ENDIF.
ENDIF.
```

**Diferencia importante con EA00/EA20**: aquí se usa `MAC_MSG_REPEAT`
(no `MAC_MSG_PUTX`/`MAC_MSG_PUTX_WP` como en `ISU_SCHEMA_EXECUTE`/
`ISU_BILL_CANCELLATION`) — esta macro, por su nombre, **repite** el
mensaje ya activo en `SY-MSG*` tal cual, en vez de sustituirlo por uno
genérico de envoltura. Si esto se confirma en pruebas reales, no
haría falta el mecanismo de lectura del log BAL (`BAL_DB_SEARCH` +
`BAL_DB_LOAD` + `BAL_LOG_MSG_READ`) que sí hizo falta en los otros dos
desarrollos — bastaría con capturar `SY-MSGID`/`MSGNO`/`MSGTY`/
`MSGV1-4` directamente, igual que en `zfi_fm_invoice_reprint`.

Las excepciones finales se lanzan con `RAISE` explícito (no un
`MESSAGE TYPE A` crudo), así que no se espera un `SYSTEM_FAILURE` por
esta vía.

## ET_OPBEL — tipo de salida

`YT_OPBEL` (parámetro `TABLES` clásico de `ISU_INV_SINGLE_
PROCESSING`) usa la estructura `INV_OPBEL` (un solo campo, `OPBEL`
tipo `OPBEL_KK`, `CHAR12` - número de documento de la cuenta corriente
contractual). Para nuestro `ET_OPBEL` (parámetro `EXPORTING` moderno,
igual que `ET_BELNR` en `ZFI_FM_BILLING_EXECUTE`) se usa el tipo tabla
estándar **`TTISU_INVOICE_NUMBER_BR`** (confirmado en SE11: línea
exacta `INV_OPBEL`) — su nombre sugiere que se creó originalmente
para el simulador de facturación de Brasil, pero estructuralmente es
justo lo que necesitamos, mismo caso que `T_BC_BELNR_SIM` en
`ZFI_FM_BILLING_EXECUTE`.

## ¿COMMIT WORK propio?

`ISU_INV_SINGLE_PROCESSING` fuerza `xy_param-inv_commit = co_true`
internamente (junto con `xy_param-einzel = co_true`), sugiriendo que
el motor (`ISU_INV_ACC_PROCESSING`) ya hace su propio `COMMIT WORK`
por cada cuenta procesada. El código de `REAINV05` que llama a esta
función no hace ningún `COMMIT WORK` explícito propio. Por seguridad,
nuestro RFC sí añade un `COMMIT WORK` explícito en el camino OK (no
hace daño si ya estaba comprometido).

No se hace `ROLLBACK WORK` en el camino de error, replicando
fielmente el comportamiento real (ni `REAINV05` ni
`ISU_INV_SINGLE_PROCESSING` lo hacen) — y evitando así el problema que
tuvimos en `ZFI_FM_BILLING_CANCEL` (`ROLLBACK WORK` resetea `SY-SUBRC`
a `0`).

## Probado en QA (22/12/2026)

Camino OK confirmado: `I_VKONTO = 2009763286` (cuenta del contrato
`3012505457`, usado antes en `ZFI_FM_BILLING_EXECUTE` — se le generó
un documento de cálculo fresco sin facturar justo antes de esta
prueba) → `E_RESULT = 'OK'`, `ET_OPBEL` con 1 entrada
(`610000009130`). Confirma que la generación de `X_FIKEY` (ver
sección anterior) soluciona el bloqueo, y que el resto de la cadena
(`ISU_INV_SINGLE_PROCESSING`) funciona correctamente para este caso.

Camino NOK (de nuestra propia validación, no de un error real de SAP):
mismo `I_VKONTO = 2009763286` otra vez (ya facturado, nada pendiente)
→ `E_RESULT = 'NOK'`, `ES_ERROR-CODE = '102'`, `ES_ERROR-DESCRIPTION =
"No se generó ningún documento de factura"` — tal cual esperado.

## Pendiente / no verificado

- Un caso NOK que venga de un **error real de SAP** (vía
  `ISU_INV_TRIG_SELECT_DISTINCT`/`ISU_INV_ACC_PROCESSING`, `SY-MSG*`/
  `MAC_MSG_REPEAT`) sigue sin probarse — lo único probado hasta ahora
  es nuestra propia validación de `ET_OPBEL` vacío, que no pasa por
  esa ruta. Sigue sin confirmarse si `SY-MSG*` basta para el mensaje
  específico o si hace falta el mecanismo de lectura del log BAL (ver
  sección de mensajes de error arriba).
- Selección masiva/por rangos (varios socios comerciales/cuentas a la
  vez), simulación con revisión previa, otros motivos de emisión
  (`X_ERGRD` distinto de `'01'`) fuera de alcance de esta primera
  versión.
- Autorización RFC del usuario técnico sobre el socio/cuenta — no
  verificado con un caso real que fuerce autorización insuficiente.
