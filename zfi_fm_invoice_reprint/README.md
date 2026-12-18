# ZFI_FM_INVOICE_REPRINT — Duplicado de factura en SAP

Implementación del servicio RFC para `SAP_ATC_007` (Enviar duplicado de
factura), sin Diseño Funcional — según indicó Diego, para los servicios
de Ola 2 no hay DF: es exponer la transacción estándar tal cual, con la
entrada de la pantalla, devolviendo mensaje de SAP y código de retorno
en caso de error. **Decisión del usuario**: en el caso OK no se rellena
`ES_ERROR` (queda vacío) — aunque Diego habló en general de "mensaje y
código tanto en OK como en error" para los servicios de Ola 2, para
este desarrollo en concreto se ha decidido no informarlo en el OK.

Replica el comportamiento de la transacción estándar **EA60** (con la
opción de reimprimir) para generar, desde un sistema externo (vía
MuleSoft), un duplicado de una factura ya emitida.

## Estado: VALIDADO en QA (27/11/2026, Base64 confirmado 18/12/2026)

A diferencia de `ZFI_FM_PAYLOT_REVERSE` y `ZFI_FM_PAYMENT_LOT_CLARIFY2`,
la cadena de selección del documento se localizó **leyendo el código
fuente directamente** (programa `REAPRIN0` de la transacción EA60, que
no es un módulo de diálogo sino un report normal). La parte de
impresión/generación del PDF sí hizo falta depurarla a fondo en QA
(mucho más que en los otros dos desarrollos) — ver el detalle completo
en los comentarios del propio `.abap` y en `docs/investigacion.md`.

**Probado en QA contra un documento real**: `E_RESULT = 'OK'`, `E_PDF`
contiene un PDF válido (verificado abriéndolo tras descargarlo con un
report de prueba, `SCMS_XSTRING_TO_BINARY` + `GUI_DOWNLOAD`) con los
datos reales del cliente (nombre, dirección, importes). **Comparado
contra la propia transacción EA60** (imprimiendo el mismo documento de
verdad, sin modo de prueba, y viendo el spool resultante): el
resultado es **visualmente idéntico** — mismo texto, mismo maquetado
"sin estilo" (sin tablas/logo). Esto confirma que no es un fallo
nuestro: así es como este formulario/documento renderiza en este
entorno por la vía de impresión real, y nuestro RFC replica fielmente
ese mismo resultado byte a byte.

**Cambio E_PDF a Base64 (17/12/2026), confirmado en QA (18/12/2026)**:
a petición de MuleSoft, `E_PDF` pasa de `XSTRING` a `STRING`
codificado en Base64 (ver `docs/investigacion.md` para el detalle). Se
probó de nuevo contra un documento real (`CL_HTTP_UTILITY=>DECODE_X_
BASE64` + descarga): el PDF decodificado abre correctamente.

## Contenido del repositorio

```
src/
  LZFI_FG_INV_REPRINTTOP.abap   Include TOP del grupo de función (constantes globales)
  ZFI_FM_INVOICE_REPRINT.abap   Código fuente del módulo de función RFC
docs/
  investigacion.md              Traza de la investigación (no hay DF de origen)
```

## Interfaz del servicio

| Parámetro | Dirección | Tipo | Obligatorio | Descripción |
|---|---|---|---|---|
| `I_OPBEL` | Import | `OPBEL_KK` | Sí | Documento de factura a reimprimir/duplicar |
| `E_RESULT` | Export | `CHAR3` | — | `OK` / `NOK` |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` (`CODE`, `DESCRIPTION`) | — | Mensaje de SAP y código, informado **solo en el caso NOK** (igual que en los otros dos desarrollos; decisión explícita del usuario de no rellenarlo en el OK) |
| `E_PDF` | Export | `STRING` | — | El documento (factura) en PDF, **codificado en Base64** (cambio 17/12/2026, a petición de MuleSoft — antes era `XSTRING` binario). **Parámetro nuevo (24/11/2026)** — hay que añadirlo/ajustar a mano en la pestaña Export de SE37, no existía en versiones anteriores |

## Lógica implementada

1. Valida que `I_OPBEL` esté informado.
2. Selecciona el documento de impresión con `ISU_S_EITERDK_SELECT_ALL`
   (módulo de función normal, verificado en SE37), filtrando por
   `I_OPBEL`. Asume `X_INVOICED = 'X'` (solo documentos reales, no
   simulaciones) — no verificado con un caso real.
3. Obtiene los datos de dirección/envío de la cuenta contrato con
   `ISU_GET_ACC_ADRESS_DATA`.
4. Genera los parámetros de impresión con `EFG_GET_PRINT_PARAMETERS`,
   usando `X_NO_DIALOG`, `X_SUPPRESS_BCI_DIALOG` y `X_NO_ARCHIVE` a
   `'X'` para evitar cualquier popup interactivo. Se usa `'LOCL'`
   (constante `gc_tddest_dummy`) como dispositivo de destino de usar y
   tirar, y `TDNEWID = 'X'` para forzar un número de spool nuevo.
5. Determina el formulario a usar: `FORMKEY` de `EITERDK-FORMKEY`
   (directo) y `FORMCLASS` llamando a `EFG_DB_EFRM_SELECT` con ese
   `FORMKEY` (lógica localizada en la FORM `SET_PRINT_PARAMETERS` de
   `REAPRIN0`). Sin esto, el motor de impresión falla internamente
   (mensaje `EZ 823`).
6. Llama a **`EFG_PRINT_EXPANDED`** (no a `ISU_PRINT_EXPANDED`, que no
   devuelve información del spool generado — ver cabecera del `.abap`),
   una vez por cada destinatario de los datos de dirección. Se deja que
   imprima de verdad a un spool (ver "CAMBIO DE DISEÑO 25/11/2026" más
   abajo — se abandonó el intento de pedir el OTF directamente en
   memoria).
7. Llama a `EFG_PRINT_CLOSE` para cerrar/finalizar el spool (necesario
   por `OCL_CONTROL = 'X'` en `EFRM`, ver más abajo), recogiendo
   `Y_TAB_SPOOLID` (el número de spool real generado).
8. Obtiene el PDF a partir de ese spool con **`CONVERT_OTFSPOOLJOB_2_PDF`**
   (no `CONVERT_ABAPSPOOLJOB_2_PDF`, pensada para spools de otro tipo —
   ver más abajo), pidiendo `PDF_DESTINATION = 'X'` para que rellene
   `BIN_FILE` (XSTRING) directamente.
9. Valida que el PDF no supere `GC_MAX_PDF_SIZE` (constante del TOP
   include) — si lo supera, `NOK` controlado en vez de arriesgar una
   respuesta truncada (a petición de MuleSoft).
10. Codifica el PDF en Base64 (`CL_HTTP_UTILITY=>ENCODE_X_BASE64`) y
    devuelve `E_RESULT = 'OK'` con el resultado en `E_PDF` (`STRING`),
    sin rellenar `ES_ERROR`.

## Instalación en SAP (SE80 / SE37)

1. Crear el grupo de función **`ZFI_FG_INV_REPRINT`** (SE80 → Grupo de
   función → Crear).
2. Sustituir el contenido del include TOP del grupo
   (`LZFI_FG_INV_REPRINTTOP`) por `src/LZFI_FG_INV_REPRINTTOP.abap`.
3. Crear el módulo de función **`ZFI_FM_INVOICE_REPRINT`** dentro del
   grupo:
   - Atributos: marcar **"Módulo de función remoto"** (RFC).
   - Pestaña *Import*: `I_OPBEL` (obligatorio), tipo `OPBEL_KK`.
   - Pestaña *Export*: `E_RESULT`, `ES_ERROR` (tipo DDIC
     `ZFI_DE_XX_WS_ERROR`, reutilizado de los otros desarrollos), y
     **`E_PDF`** tipo `STRING` (cambio 17/12/2026 — antes `XSTRING`;
     si el parámetro ya existía como `XSTRING` de una versión
     anterior, hay que cambiarle el tipo en SE37).
   - Pestaña *Código fuente*: pegar `src/ZFI_FM_INVOICE_REPRINT.abap`.
4. Activar y probar contra un documento de factura real ya emitido.

## Historia de la depuración en QA (resuelta)

Esta sección documenta el camino real seguido para llegar al diseño
final (pasos 6-8 de arriba), porque fue largo y con varios callejones
sin salida — queda como referencia si algo similar aparece en los
otros desarrollos de Ola 2.

- **Intento 1 — pedir el OTF directamente en memoria con `TDGETOTF`**:
  tras descartar un dispositivo de salida fijo (constante, `GET
  PARAMETER ID 'PRI'`, tabla Z), se probó `X_PRINTPARAMS-TDGETOTF = 'X'`
  sobre `EFG_PRINT_EXPANDED` para que la cadena no despachara a ningún
  sitio. `TDGETOTF` no evitaba el popup de dispositivo de salida
  (resuelto con `'LOCL'` de usar y tirar), y tras depurar a fondo
  dentro de `EFG_PRINT` (`SAPLEFGP`/`LEFGPU01`) hasta la llamada real
  al SmartForm (`ZFA_SF_FACT_ISU`, función generada
  `/1BCDWB/SF00000005`), se confirmó que `GETOTF` sí llegaba
  correctamente (`CONTROL_PARAMETERS-GETOTF = 'X'`) y el formulario SÍ
  generaba contenido (`TDFPAGES = 1`) — pero el resultado (`OTFDATA`)
  siempre volvía vacío. Causa real: la tabla `EFRM` tiene
  `OCL_CONTROL = 'X'` para este formulario (lógica de apertura/cierre
  diferido, pensada para imprimir muchas facturas seguidas sin reabrir
  sesión) combinado con que `EFG_GET_PRINT_PARAMETERS` y
  `EFG_PRINT_EXPANDED` fuerzan siempre el dispositivo a `PRINTER`
  (ignoran cualquier otro valor) — esto fuerza `NO_CLOSE_FORM = 'X'`
  en la llamada real, así que el `CLOSE_FORM` (quien vuelca el OTF)
  nunca se ejecuta en esa llamada.
- **Intento 2 — `EFG_PRINT_CLOSE` para forzar el cierre diferido**:
  mirando su código fuente se confirmó que esta función sí cierra el
  formulario internamente, pero el resultado (`L_TAB_OTF`/`L_SF_RESULT`/
  `L_STRN_PDF_RESULT`) son variables **locales**, sin ningún parámetro
  de export que las devuelva — solo expone información de spool
  (`Y_TAB_SPOOLID`/`Y_TAB_TSP02`). Callejón sin salida para recuperar
  el documento por esta vía.
- **CAMBIO DE DISEÑO (25/11/2026) — leer el spool real en vez de pedir
  el OTF en memoria**: se abandona `TDGETOTF` del todo. Se deja que
  `EFG_PRINT_EXPANDED` imprima de verdad a spool (dispositivo `'LOCL'`,
  `TDNEWID = 'X'`), se recoge el número de spool de `EFG_PRINT_CLOSE`
  (`Y_TAB_SPOOLID`, que sí expone), y se lee ese spool ya cerrado con
  el conversor estándar de spool a PDF — independiente de toda la
  lógica de OCL/GETOTF anterior.
- **`CONVERT_ABAPSPOOLJOB_2_PDF` → `ERR_NO_ABAP_SPOOLJOB`**: esa
  función está pensada para spools de tipo "lista ABAP" (`WRITE`/
  informe clásico), no para los que genera SmartForms/SAPscript (tipo
  OTF). Se cambia a su equivalente, `CONVERT_OTFSPOOLJOB_2_PDF`
  (verificado en SE37: comprueba explícitamente `C_PDFCNV_JOBTYPE_OTF`).
- **Tabla `PDF` (TLINE) corrompe el contenido binario**: con
  `PDF_DESTINATION` vacío (modo por defecto), el PDF se recogía en la
  tabla `PDF` (tipo `TLINE`, un campo de **caracteres** CHAR134) — en
  este sistema Unicode, cada pareja de bytes se reinterpreta como un
  carácter, viéndose como ideogramas CJK al abrir la tabla en el
  depurador, perdiendo datos reales por el camino. Solución: pedir
  `PDF_DESTINATION = 'X'` (constante `C_PDFCNV_PDFDST_XSTRING`,
  verificada en el depurador) para que rellene `BIN_FILE` (XSTRING)
  directamente, sin pasar por esa tabla.
- **Verificación final**: `E_PDF` descargado y abierto (PDF válido,
  con los datos reales del cliente) y comparado contra la propia
  transacción `EA60` imprimiendo el mismo documento de verdad (sin modo
  de prueba) — resultado visualmente idéntico en ambos. Confirma que
  la cadena está completa y es correcta.
- **Otros dumps encontrados y corregidos por el camino (23-24/11/2026)**:
  `CALL_FUNCTION_CONFLICT_LENG` en `ISU_S_EITERDK_SELECT_ALL` (`XT_OPBEL`
  mal tipado, `ISU_RANGES` no un rango casero);
  `CALL_FUNCTION_PARM_MISSING` (`ISU_GET_ACC_ADRESS_DATA` identificada
  en la investigación pero no implementada en la primera versión);
  mensaje `EZ 823` ("Parámetros X_PRINTPARAMS-FORMCLASS y
  X_PRINTPARAMS-FORMKEY son iniciales") por no informar el formulario
  (resuelto con `EFG_DB_EFRM_SELECT`, ver paso 5); `CALL_FUNCTION_
  CONFLICT_TYPE` por tipar `X_HEADER` como `ISUACCADDRDATA` en vez del
  real `RFGEN-HEADER` (se vio `l_header = xt_addressdata` en `REAPRIN0`,
  un `MOVE` clásico entre tipos distintos válido en tiempo de ejecución
  por compatibilidad de memoria, que no implica que compartan tipo).
  De paso, sustituido en todos los puntos del código que usaban
  `MESSAGE ID sy-msgid ... INTO ... WITH sy-msgv1...` (que "repite" un
  mensaje de SAP, y fallaba él mismo al intentar usarlo) por una
  construcción directa del texto a partir de `sy-msgid`/`sy-msgno`/
  `sy-msgty`.
- **Códigos de error**: `ES_ERROR-CODE` es `NUM3`, no admite texto —
  corregido a `'102'` (código de error genérico hacia MuleSoft, igual
  que los otros dos RFC del repo). El caso `OK` no rellena `ES_ERROR`
  (decisión del usuario).

## Pendiente / a definir con el cliente

- **Contenido de `XT_RANGES` de `EFG_PRINT_EXPANDED`**: el tipo está
  corregido (`EFG_RANGES`), pero el contenido sigue siendo una
  aproximación — en `REAPRIN0` lo construye la FORM
  `SET_PRINT_PARAMETERS`, cuyo código no se ha visto todavía (solo la
  parte de `FORMKEY`/`FORMCLASS`). Aquí se ha aproximado con un rango
  de `OPBEL`, sin confirmar que sea el contenido correcto.
- **`XT_RANGES1-9` y `XT_RECIPIENT` de `EFG_PRINT_EXPANDED`** se dejan
  vacíos, replicando lo que hace `ISU_PRINT_EXPANDED` internamente
  (tampoco los rellena) — asumido opcional, no confirmado.
- **No replicadas en esta primera versión** (código fuente no visto):
  `dpp_check` (interlocutor comercial bloqueado), `reversal_check`
  (documento ya anulado/reimpreso), bloqueos de cuenta/interlocutor
  (`enqueue_ca`/`enqueue_bupa`), y la actualización en BD tras imprimir
  (`print_updates`). Riesgo: se podría generar un duplicado sin alguna
  validación de negocio que sí aplica la transacción estándar. Con el
  cambio de diseño (ya no se contabiliza nada), este riesgo es menor
  que antes, pero sigue sin confirmarse.
- Confirmar si `XT_ERGRD` debe llevar algún filtro (en la pantalla EA60
  es obligatorio; aquí se ha dejado vacío, asumiendo que no hace falta
  al identificar el documento directamente por `OPBEL`).
- Autorización RFC del usuario técnico (`COMMUSER` u otro) sobre el
  grupo de función.
- Alta del objeto en el sistema de transporte correspondiente al
  proyecto.
