# ZFI_FM_BILLING_EXECUTE — Ejecutar cálculo en SAP

Implementación del servicio RFC para `SAP_ATC_0051` (Ejecutar cálculo),
sin Diseño Funcional — igual que `zfi_fm_invoice_reprint`, según indicó
Diego, para los servicios de Ola 2 no hay DF: es exponer la transacción
estándar tal cual, con la entrada de la pantalla, devolviendo mensaje
de SAP y código de retorno en caso de error.

Replica el comportamiento de la transacción estándar **EA00** para
ejecutar, desde un sistema externo (vía MuleSoft), el cálculo de
facturación de un contrato/cuenta.

## Estado: PRIMERA VERSIÓN, sin probar

Cadena real localizada leyendo el código fuente de `SAPLEA02`, sin
depurar (igual que con `REAPRIN0`/EA60). **No probado todavía en
SE37.** Ver el detalle completo en `docs/investigacion.md` y en los
comentarios del propio `.abap`.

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
  ZFI_FM_BILLING_EXECUTE.abap   Código fuente del módulo de función RFC (envoltorio fino)
  ZCL_FI_BILLING_EXECUTE.abap   Clase con la lógica de negocio real (método EJECUTAR)
  ZFI_R_BILLING_EXEC_RUN.abap   Report envoltorio de pantalla (SUBMIT ... AND RETURN)
docs/
  investigacion.md              Traza de la investigación (no hay DF de origen)
```

**Arquitectura (cambio del 11/12/2026)**: a diferencia de
`zfi_fm_invoice_reprint` (todo el código en el propio FM), aquí la
lógica de negocio vive en una **clase** (`ZCL_FI_BILLING_EXECUTE`,
mismo patrón que `ZCL_FA_CALCULO_FRAUDES` de otro desarrollo del
repositorio), y el RFC la invoca indirectamente vía
`SUBMIT ... AND RETURN` sobre un report envoltorio
(`ZFI_R_BILLING_EXEC_RUN`), no llamándola directamente. El motivo es
técnico, no de estilo — ver la sección "Por qué el SUBMIT" más abajo.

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

## Por qué el SUBMIT (no es solo estilo)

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
`EXCEPTIONS SYSTEM_FAILURE`/`COMMUNICATION_FAILURE` declaradas: el
mensaje real llegaba, pero como fallo de comunicación RFC, no como
`ES_ERROR`).

Ni cambiar `X_WRITE_NO_KPI_END` ni soltar bloqueos (`DEQUEUE_ALL`,
patrón usado en otro desarrollo del repositorio para un problema
distinto, de bloqueos) cambiaron nada — confirma que no es algo que se
pueda arreglar ajustando parámetros de nuestra propia llamada.

Solución: `ZFI_FM_BILLING_EXECUTE` invoca la lógica real
(`ZCL_FI_BILLING_EXECUTE=>EJECUTAR`) indirectamente, vía
`SUBMIT zfi_r_billing_exec_run ... AND RETURN` — el report le da al
aborto una pantalla a la que volver, sin tirar abajo la llamada RFC
entera. Si el report nunca llega a exportar su resultado a memoria
(porque abortó antes), `ZFI_FM_BILLING_EXECUTE` lo detecta y
reconstruye el error real a partir de `SY-MSGID`/`MSGNO`/`MSGTY`, que
siguen vivos tras el aborto. **Pendiente de confirmar en QA que este
mecanismo funciona de verdad** contra el caso real de los 31 días.

## Instalación en SAP (SE80 / SE37)

1. Crear el grupo de función **`ZFI_FG_BILL_EXEC`**.
2. Sustituir el contenido del include TOP del grupo
   (`LZFI_FG_BILL_EXECTOP`) por `src/LZFI_FG_BILL_EXECTOP.abap`.
3. Crear la clase **`ZCL_FI_BILLING_EXECUTE`** (SE24) con el contenido
   de `src/ZCL_FI_BILLING_EXECUTE.abap`.
4. Crear el report **`ZFI_R_BILLING_EXEC_RUN`** (SE38, "Programa
   ejecutable") con el contenido de `src/ZFI_R_BILLING_EXEC_RUN.abap`.
5. Crear el módulo de función **`ZFI_FM_BILLING_EXECUTE`** dentro del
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
6. Activar todo y probar contra un contrato real con triggers de
   facturación pendientes.

## Pendiente / a definir con el cliente

- **Pendiente de confirmar en QA el mecanismo del `SUBMIT`** frente al
  caso real de los 31 días (contrato `3004151019`, `ABRDATS
  20261124`): que `E_RESULT = 'NOK'` con el mensaje real en
  `ES_ERROR-DESCRIPTION`, en vez de una excepción `SYSTEM_FAILURE`.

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
