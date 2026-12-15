# ZFI_FM_BILLING_EXECUTE — Ejecutar cálculo en SAP

Implementación del servicio RFC para `SAP_ATC_0051` (Ejecutar cálculo),
sin Diseño Funcional — igual que `zfi_fm_invoice_reprint`, según indicó
Diego, para los servicios de Ola 2 no hay DF: es exponer la transacción
estándar tal cual, con la entrada de la pantalla, devolviendo mensaje
de SAP y código de retorno en caso de error.

Replica el comportamiento de la transacción estándar **EA00** para
ejecutar, desde un sistema externo (vía MuleSoft), el cálculo de
facturación de un contrato/cuenta.

## Estado: validado en QA (15/12/2026)

Cadena real localizada leyendo el código fuente de `SAPLEA02`, sin
depurar (igual que con `REAPRIN0`/EA60). Ver el detalle completo en
`docs/investigacion.md` y en los comentarios del propio `.abap`.

**Probado en QA, vía destino RFC real (no SE37 en modo diálogo):**
- Camino OK: `I_VERTRAG = 3012505457`, `I_ABRDATS = 20261130` →
  `E_RESULT = 'OK'`, `ET_BELNR` con el documento generado
  (`510000012417`).
- Camino NOK (error de negocio real, periodo > 31 días en tarifa
  Plana/PSVA): `I_VERTRAG = 3004151019`, `I_ABRDATS = 20261124` →
  `E_RESULT = 'NOK'`, `ES_ERROR-DESCRIPTION` con el mensaje específico
  real ("ERROR - Periodo superior a 31 días no permitido en TP /
  PSVA"), sin `SYSTEM_FAILURE` ni cuelgue. Ver la sección siguiente
  para el detalle de esta limitación y su solución.
- Otros candidatos de prueba dieron `NOK` por otras validaciones de
  negocio reales de SAP (p.ej. secuencia/selección de órdenes de
  cálculo, mensaje estándar `AH 371`) — confirmado que la transacción
  estándar `EA00` falla exactamente igual con esos mismos datos, así
  que no son bugs del RFC.

**Alcance de esta primera versión** (decisión del usuario, sin DF ni
contexto de Diego): EA00 tiene un árbol de despacho con 8 caminos
posibles (modo real/simulación/bigcheck × ámbito contrato/instalación/
cuenta/porción). Esta versión cubre **solo uno**: cálculo **real** de
**un contrato concreto** (no simulación, no los otros ámbitos de
selección).

## Contenido del repositorio

```
src/
  LZFI_FG_BILL_EXECTOP.abap     Include TOP del grupo de función (constantes globales)
  ZFI_FM_BILLING_EXECUTE.abap   Código fuente del módulo de función RFC
docs/
  investigacion.md              Traza de la investigación (no hay DF de origen)
```

## Interfaz del servicio

| Parámetro | Dirección | Tipo | Obligatorio | Descripción |
|---|---|---|---|---|
| `I_VERTRAG` | Import | `EVER-VERTRAG` | Sí | Contrato a facturar |
| `I_ABRDATS` | Import | `ETRG-ABRDATS` | Sí | Fecha de facturación |
| `E_RESULT` | Export | `CHAR3` | — | `OK` / `NOK` |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` (`CODE`, `DESCRIPTION`) | — | Mensaje de SAP y código, informado **solo en el caso NOK** (decisión del usuario, igual que en `zfi_fm_invoice_reprint`) |
| `ET_BELNR` | Export | `T_BC_BELNR_SIM` (tipo tabla estándar, línea `ISU_BILLDOC_NUMBER`) | — | Documento(s) de cálculo/facturación generados |

## Lógica implementada

1. Valida que `I_VERTRAG` e `I_ABRDATS` estén informados.
2. Lee el contrato con `ISU_DB_EVER_SINGLE` (`X_ACTUAL = 'X'`).
   Descarta si no tiene `ANLAGE`, o si `BILLFINIT` (fin técnico de
   facturación) no está vacío.
3. Genera un número de tanda de facturación nuevo con `ISU_NUMBER_GET`
   sobre el objeto `'ISU_BIRUN'` (no es un dato de entrada, EA00 lo
   genera siempre).
4. Ejecuta el cálculo real con `ISU_ALL_TRIGG_OF_INSTALL_BILL`
   (`X_SIMULATION = space`), con un filtro por `VERTRAG` + `ABRDATS`,
   recogiendo `YT_BILLDOC_NUMBER` directamente como `ET_BELNR`.
5. Si no se generó ningún documento → `NOK`. Si no, `COMMIT WORK` y
   `E_RESULT = 'OK'` (sin rellenar `ES_ERROR`).

## Limitación conocida: errores tipo "Periodo superior a 31 días"

Probado en QA (10-11/12/2026): para contratos cuyo periodo pendiente
de facturar supera los 31 días en ciertas variantes de tarifa (Tarifa
Plana/PSVA, variante Z `ISU_ZV_00017`), el motor estándar de
facturación lanza un `MESSAGE TYPE A` (aborto) muy adentro de la
cadena, usando la macro estándar `MAC_MSG_PUTX` del framework de
variantes de IS-U. Un `MESSAGE TYPE A` necesita una pantalla a la que
volver al abortar — en una llamada RFC pura (sin pantalla) esto se
escapa de la función entera como una excepción `SYSTEM_FAILURE` del
propio protocolo RFC, no como un `NOK` nuestro (confirmado llamando con
`CALL FUNCTION 'ZFI_FM_BILLING_EXECUTE' DESTINATION 'NONE'` con
`EXCEPTIONS SYSTEM_FAILURE`/`COMMUNICATION_FAILURE` declaradas: devuelve
`sy-subrc=1` y el texto real del error, de forma limpia y no
interactiva — esto SÍ replica fielmente cómo llamará MuleSoft de
verdad).

Se probaron y descartaron dos vías para intentar capturarlo como `NOK`
propio:
- `X_WRITE_NO_KPI_END = 'X'` y soltar bloqueos (`DEQUEUE_ALL`, patrón
  usado en otro desarrollo del repositorio para un problema distinto,
  de bloqueos de sesión) — no cambiaron nada.
- Envolver la llamada en `SUBMIT ... AND RETURN` (a un report que
  llamaba a una clase con la lógica, para darle al aborto una pantalla
  a la que volver) — probado con `DESTINATION 'NONE'` (la forma
  correcta de simular una llamada RFC real): seguía necesitando
  intervención manual (aceptar un popup, volver atrás de una pantalla)
  y encima se perdía el mensaje real. Revertido.

**MuleSoft necesita los campos del RFC siempre rellenos** (no acepta
tratar `SYSTEM_FAILURE` como alternativa a `ES_ERROR`), así que esta
limitación no se podía dejar así.

**Solución confirmada en QA (14/12/2026)**: `MODULE PAI_100` de
`SAPLEA02`, antes de llamar a `PROCESS_BILL_SELECTION`, abre un log de
aplicación (BAL) con `MSG_OPEN` (objeto `'IU00'`). Las macros
`MAC_MSG_*` comprueban si hay un handle de este tipo abierto antes de
decidir si registran el mensaje de forma controlada (como en `EA00`) o
abortan en bruto (nuestro caso original, al no abrir nunca este log).
Replicado: se abre el log con `MSG_OPEN` (`X_NO_DIALOG = 'X'`, que
`PAI_100` no usa por ser interactivo pero aquí hace falta para no
necesitar confirmación manual) antes de llamar a
`ISU_ALL_TRIGG_OF_INSTALL_BILL`, y se cierra con `MSG_PREPARE_CLOSE` +
`MSG_ACTION` (guardando el log) + `MSG_CLOSE` al final, pase lo que
pase. **Probado con una llamada RFC real** (vía destino RFC desde
SE37, no SE37 interactivo) contra el contrato con el problema de los
31 días: ya no se cuelga ni escapa como `SYSTEM_FAILURE`; devuelve
`E_RESULT = 'NOK'` limpio.

**Mensaje específico vs. genérico**: con el fix anterior el error ya
no rompe la RFC, pero el mensaje capturado en `SY-MSGID`/`MSGNO` no es
el original ("Periodo superior a 31 días...", `ZFA_MC_001` 055), sino
uno genérico (`AJ` 097, "error en variante X esquema Y"), porque
`ISU_SCHEMA_EXECUTE` sobrescribe `SY-MSGID`/`MSGNO` con ese mensaje
genérico antes de relanzar la excepción `GENERAL_FAULT`. Para
recuperar el mensaje original se lee el log BAL que hemos abierto
nosotros mismos: `BAL_DB_SEARCH` (filtro objeto `'IU00'` +
`EXTNUMBER` = número de run de facturación) → `BAL_DB_LOAD` →
`BAL_LOG_MSG_READ` por cada mensaje (ordenados por `MSGNUMBER`
ascendente), tomando el primer mensaje de tipo `A` o `E` con texto
renderizado (`E_TXT_MSG`) no vacío — se asume que es el mensaje
original, registrado antes que el genérico de `ISU_SCHEMA_EXECUTE`. Si
la lectura del log no da nada útil, se usa como respaldo el mensaje
genérico enriquecido con `SY-MSGV1`/`MSGV2` (capturados justo después
del fallo, antes de que las llamadas a BAL puedan pisar `SY-MSG*`).

**Importante (probado en QA 14/12/2026)**: `BAL_DB_SEARCH`/
`BAL_DB_LOAD` leen de base de datos, no del log todavía abierto en
memoria. Hasta que no se guarda (`MSG_ACTION`, acción `'017S'` — lo
que normalmente hace `MSG_CLOSE` al final) no hay nada que buscar y la
lectura siempre caía al mensaje genérico. Por eso, en el camino de
error, el guardado y cierre del log (`MSG_PREPARE_CLOSE` +
`MSG_ACTION` + `COMMIT WORK` + `MSG_CLOSE`) se hace justo después de
capturar el respaldo `SY-MSG*` y ANTES de intentar leer el log — no se
espera al cierre general del final de la función (que ahora solo
aplica a los caminos OK / sin documentos).

## Instalación en SAP (SE80 / SE37)

1. Crear el grupo de función **`ZFI_FG_BILL_EXEC`**.
2. Sustituir el contenido del include TOP del grupo
   (`LZFI_FG_BILL_EXECTOP`) por `src/LZFI_FG_BILL_EXECTOP.abap`.
3. Crear el módulo de función **`ZFI_FM_BILLING_EXECUTE`** dentro del
   grupo:
   - Atributos: marcar **"Módulo de función remoto"** (RFC).
   - Pestaña *Import*: `I_VERTRAG` (obligatorio), `I_ABRDATS`
     (obligatorio).
   - Pestaña *Export*: `E_RESULT`, `ES_ERROR` (tipo DDIC
     `ZFI_DE_XX_WS_ERROR`, reutilizado de los otros desarrollos).
   - Pestaña *Export*: también `ET_BELNR`, tipo `T_BC_BELNR_SIM` (no
     usar la pestaña *Tablas* clásica — `ET_BELNR` es un `EXPORTING`
     moderno, tipado con el tipo tabla estándar `T_BC_BELNR_SIM`, cuya
     línea es `ISU_BILLDOC_NUMBER`).
   - Pestaña *Código fuente*: pegar `src/ZFI_FM_BILLING_EXECUTE.abap`.
4. Activar y probar contra un contrato real con triggers de
   facturación pendientes.

## Pendiente / a definir con el cliente

- Confirmar con MuleSoft que su conector captura correctamente
  `SYSTEM_FAILURE`/`COMMUNICATION_FAILURE` (ver limitación conocida
  arriba) y que el mensaje llega legible a su lado.
- **No probado todavía en SE37** contra el sistema real — primera
  versión completa, pendiente de la primera prueba.
- Qué hacer si `YT_ETRG_ERROR` viene con contenido pero la llamada no
  da excepción (éxito parcial): tratado como `NOK` si no se generó
  ningún documento, `OK` si se generó al menos uno — hipótesis
  razonada, no confirmada con un caso real.
- `CALL CUSTOMER-FUNCTION '002'` (en la selección del contrato) y
  `'006'` (dentro de `ISU_ALL_TRIGG_OF_INSTALL_BILL`): no se sabe si
  están implementados en este sistema ni qué harían si lo estuvieran.
- Autorización RFC del usuario técnico sobre `BUKRS`/`SPARTE`/región
  del contrato: al no informar `X_AUTH_IEVER` a
  `ISU_ALL_TRIGG_OF_INSTALL_BILL`, se confía en que el mecanismo
  estándar de autorización RFC ya cubre esto — no verificado.
- Los otros 7 caminos de EA00 (simulación, bigcheck, selección por
  instalación/cuenta/porción) no están cubiertos por esta primera
  versión — a definir con Diego si hacen falta.
- Autorización RFC del usuario técnico (`COMMUSER` u otro) sobre el
  grupo de función.
- Alta del objeto en el sistema de transporte correspondiente al
  proyecto.
