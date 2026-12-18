# Traza de la investigación (no hay Diseño Funcional de origen)

A diferencia de `zfi_fm_paylot_reverse` y `zfi_fm_payment_lot_clarify2`,
que parten de un Diseño Funcional escrito, este desarrollo (`SAP_ATC_007`,
Ola 2) no tiene DF. Según confirmó Diego (mensaje directo, sin
documento): no hay documentación, son las transacciones estándar del
sistema las que hay que exponer; la entrada es la de la pantalla de la
transacción, y la salida debe llevar el mensaje de SAP y el código de
retorno, tanto en el caso OK como en el de error.

Este documento sustituye al "Resumen del Diseño Funcional" de los otros
dos desarrollos, dejando trazabilidad de por qué el código hace lo que
hace, ya que aquí no hay ningún documento de negocio del que partir.

## Cómo encontrar un OPBEL válido para pruebas

**No** buscar en `ERCH` (documentos de cálculo) ni en `DFKKOP`
(partidas FI-CA en general) — ninguna de las dos es la tabla de
documentos de impresión/factura, y dan `OPBEL` que `ZFI_FM_INVOICE_
REPRINT` no reconoce ("No existe el documento de impresión").

Forma correcta, rápida y sin depender de encontrar una tabla por
SE16N: llamar directamente a la función que usa nuestro propio RFC
por dentro.

1. **SE37** → función **`ISU_S_EITERDK_SELECT_ALL`** → pestaña de
   prueba.
2. Rellenar **solo** `X_INVOICED = 'X'`, dejando todo lo demás vacío
   (incluida la tabla `XT_OPBEL`, sin filas — sin filtro por
   documento).
3. Ejecutar (F8).
4. Coger cualquier `OPBEL` de la tabla de resultado `YT_EITERDK`.

Ese `OPBEL` es garantizado válido para `I_OPBEL` (misma función, mismo
filtro que usa el RFC por dentro). Confirmado funcionando así el
18/12/2026.

## Transacción de origen

**EA60** — "Enviar duplicado de factura" (según nomenclatura de Eva en
el correo de Diego), con la opción de reimprimir.

## Pasos de la investigación

1. **SE93** sobre `EA60` → programa **`REAPRIN0`**, pantalla **1000**.
2. El nombre del programa **no lleva el prefijo `SAPL`** (a diferencia
   de `SAPLEA02` para EA00, o `SAPLFKZ0` para FPCPL) → no es el
   programa principal de un grupo de función con módulos de diálogo, es
   un **report independiente**. La pantalla 1000 de un report sin
   `SAPL` es, casi siempre, la pantalla de selección estándar generada
   automáticamente a partir de `PARAMETERS`/`SELECT-OPTIONS` — se
   confirmó leyendo el programa completo.
3. Al ser un report normal (no un módulo de diálogo), **no hizo falta
   depurar** para encontrar la cadena real: está directamente en
   `START-OF-SELECTION`, con llamadas explícitas a `CALL FUNCTION`.
4. Localizada la cadena real:
   - `ISU_S_EITERDK_SELECT_ALL` — selección de los documentos de
     impresión candidatos.
   - `EFG_GET_PRINT_PARAMETERS` — genera los parámetros de impresión
     (normalmente usado desde el botón "..." de la pantalla de
     selección, que abre un popup; tiene parámetros para suprimirlo).
   - `ISU_PRINT_EXPANDED` — motor real de impresión/envío.
   - `EFG_PRINT_CLOSE` — cierre del spool.
5. **SE37** sobre los 4 módulos anteriores:
   - Los 4 son **"Módulo de funciones normal"** (verificado en la
     pestaña Atributos) — no son de acceso remoto (RFC) ni de diálogo.
     Esto no es un problema: solo hace falta que el módulo RFC propio
     (`ZFI_FM_INVOICE_REPRINT`) sea RFC, no los módulos estándar que
     llama internamente (mismo patrón que los otros dos desarrollos).
   - `ISU_PRINT_EXPANDED`: de sus 4 parámetros de import, solo
     `X_PRINTPARAMS` es obligatorio.
   - `EFG_GET_PRINT_PARAMETERS`: tiene un parámetro `X_NO_DIALOG`
     ("Kennzeichen: Kein Dialog") pensado exactamente para evitar el
     popup de selección de impresora. También `X_SUPPRESS_BCI_DIALOG`
     (popup de email/fax) y `X_NO_ARCHIVE` (no ofrecer archivado). Sus
     4 parámetros de export (`Y_PRINTPARAMS`, `Y_ARCHIVE_INDEX`,
     `Y_ARCHIVE_PARAMS`, `Y_RECIPIENT`) encajan exactamente con los 4
     de import de `ISU_PRINT_EXPANDED`.

## Lo que NO se ha verificado todavía

- **Ejecución real**: nada de esta cadena se ha probado en SE37 contra
  el sistema — solo se ha leído el código fuente y comprobado la
  interfaz de los módulos en SE37, sin ejecutar ninguno.
- **`X_NO_DIALOG` + `X_SUPPRESS_BCI_DIALOG` + `X_NO_ARCHIVE` bastan de
  verdad** para que `EFG_GET_PRINT_PARAMETERS` no abra ningún diálogo:
  solo se ha comprobado que el parámetro existe con ese propósito
  declarado, no que el comportamiento real lo confirme.
- **Contenido de `XT_RANGES`** en `ISU_PRINT_EXPANDED`: en `REAPRIN0`
  lo construye la FORM `SET_PRINT_PARAMETERS`, cuyo código fuente no se
  ha leído todavía. Se ha aproximado en el RFC reutilizando el mismo
  rango de `OPBEL` de la selección, sin confirmar que sea correcto.
- **Lógica de negocio de `REAPRIN0` no replicada**: `dpp_check`
  (interlocutor bloqueado), `reversal_check` (documento ya
  anulado/reimpreso), bloqueos (`enqueue_ca`/`enqueue_bupa`) y
  actualización en BD tras imprimir (`print_updates`) — ninguna de
  estas FORMs se ha leído todavía, así que no están en la primera
  versión del RFC.
- **`X_INVOICED = 'X'`** en la selección: asumido para traer solo
  documentos de factura reales, no simulaciones — no verificado con un
  caso real.
- **`XT_ERGRD` vacío**: en la pantalla de EA60 el campo es obligatorio;
  aquí se asume que no hace falta al filtrar directamente por `OPBEL`
  — no verificado.

## Datos de prueba: resuelto

Comprobado inicialmente (28/07-03/08/2026): el sistema de integración
usado al principio de esta investigación no tenía documentos de
factura de IS-U cargados (`ERDK` vacía). Posteriormente se probó contra
un entorno QA con datos reales de facturación, donde sí se pudo probar
`ZFI_FM_INVOICE_REPRINT` de principio a fin contra un `OPBEL` real.

## Prueba de principio a fin (27/11/2026): OK

`E_RESULT = 'OK'`, `E_PDF` contiene un PDF válido con los datos reales
del cliente (nombre, dirección, importes) — verificado descargándolo
con un report de prueba (`SCMS_XSTRING_TO_BINARY` + `GUI_DOWNLOAD`) y
abriéndolo. Comparado además contra la propia transacción `EA60`
imprimiendo el mismo documento de verdad (sin modo de prueba): el
resultado es visualmente idéntico en ambos. El camino real hasta
llegar aquí (bastante más largo que la investigación inicial de más
abajo, con varios callejones sin salida depurando `EFG_PRINT` a fondo)
está documentado en el README del desarrollo, sección "Historia de la
depuración en QA".

## Cambio E_PDF a Base64 (17/12/2026)

MuleSoft confirmó por correo que necesitan recibir `E_PDF` como
`STRING` codificado en Base64, no como binario, para poder tratarlo
en su integración sin riesgo de corrupción. Aclarado con ellos: por
RFC directo el `XSTRING` ya viaja como binario puro (no hay riesgo de
corrupción en el transporte en sí), pero su conector/flujo posterior
necesita el dato representado como texto igualmente.

Cambios: `E_PDF` pasa de `XSTRING` a `STRING`; se codifica con
`CL_HTTP_UTILITY=>ENCODE_X_BASE64` justo antes de devolver el
resultado OK. Además, MuleSoft pidió que si el PDF supera cierto
tamaño se devuelva un error controlado en vez de una respuesta
truncada — el límite relevante es el **nuestro** (somos el servidor
RFC; límites técnicos de este sistema SAP: memoria del work process,
tamaño máximo de mensaje RFC/gateway), no uno que deba facilitar
MuleSoft. Se añade `GC_MAX_PDF_SIZE` (constante del TOP include,
valor puesto de momento prudente por defecto, pendiente de ajustar
según los límites técnicos reales de este sistema) y una validación
antes de codificar: si se supera, `NOK` con código `103`.

**Probado en QA (18/12/2026)**: `E_RESULT = 'OK'`, `E_PDF` decodificado
(Base64 → XSTRING con `CL_HTTP_UTILITY=>DECODE_X_BASE64`, report de
prueba) y abierto correctamente como PDF válido. Documento usado para
la prueba encontrado con el método correcto (llamar directamente a
`ISU_S_EITERDK_SELECT_ALL` en SE37 con solo `X_INVOICED = 'X'`, sin
más filtros, y coger un `OPBEL` real de `YT_EITERDK`) — no probado
todavía el camino NOK de la validación de tamaño máximo
(`GC_MAX_PDF_SIZE`), al no tener a mano un PDF que lo supere.

## Estimación de esfuerzo (para referencia interna)

Calibrado sobre el desarrollo de `ZFI_FM_PAYMENT_LOT_CLARIFY2` (~5 días
reales, con depuración incluida): la investigación inicial (selección
del documento, sin depurar) se ajustó a 3 días, pero la parte de
impresión/generación del PDF resultó mucho más compleja de lo previsto
(varios días más de depuración en QA para llegar al diseño final por
spool + `CONVERT_OTFSPOOLJOB_2_PDF`). La estimación de 3 días para todo
el desarrollo se queda corta — más cercana a 6-7 días reales contando
toda la depuración.
