# ZFI_FM_INVOICE_CANCEL — Anular factura en SAP

Implementación del servicio RFC para `SAP_ATC_0032` (Anular factura),
sin Diseño Funcional — igual que el resto de desarrollos de Ola 2,
según indicó Diego: es exponer la transacción estándar tal cual, con
la entrada de la pantalla, devolviendo mensaje de SAP y código de
retorno en caso de error.

Replica el comportamiento de la transacción estándar **EA13**
("Anulación doc.facturación y event.doc.cálculo - anulación
individual") para anular, desde un sistema externo (vía MuleSoft), un
documento de factura concreto junto con los documentos de cálculo que
contiene.

## Estado: validado en QA (31/12/2026)

OK confirmado con `I_OPBEL=610000009130` (factura generada por
`ZFI_FM_INVOICE_CREATE` en esta misma ola, sin documentos posteriores
todavía) + `I_ICREASON='01'` → `E_RESULT='OK'`, `ES_ERROR` vacío
(`CODE='000'`). NOK confirmado varias veces con documentos reales que
tenían correcciones/documentos encadenados (fuera de alcance, ver
abajo) — `E_RESULT='NOK'` limpio en todos los casos, sin cortar la
ejecución (mensajes reales `AH 330`/`AH 332`/`005` "existe mín. un
documento subsiguiente"). El mecanismo del log BAL (ver más abajo)
funciona: a veces recupera el texto completo del mensaje desde el log,
a veces cae al respaldo `SY-MSG*` (solo el número de mensaje y el
documento afectado, sin texto humano) si el mensaje no quedó bien
registrado en el log — ambos casos dan un `NOK` limpio, que es lo que
importa.

Confirmado en SE11 (22/12/2026): `STRUC_BELNR` (salida de
`ISU_SELECT_BILL_DOC`) tiene el campo `BELNR`, distinto de `INV_OPBEL`
(campo `OPBEL`, entrada de `ISU_REVERSE_CA_BILL_DOC`) — mismo `CHAR12`
pero nombres de campo distintos. El código ya convierte explícitamente
entre ambas tablas (no reutiliza la misma), así que no es bloqueante
para activar y probar.

**Probado en QA (30/12/2026) con `I_ICREASON` vacío**: la anulación en
sí **funcionó** (factura y documentos de cálculo quedaron anulados
correctamente, verificado en `ERDK`/`ERCHC` — mismo número y fecha de
anulación en los tres documentos), pero algo posterior revienta en
bruto (no da un `NOK` limpio) porque un motivo de anulación vacío no
tiene fila en la tabla de motivos (`TE272`/`V_TE272_INV`) en este
sistema. **Corregido**: `I_ICREASON` pasa a ser **obligatorio**, con
una validación propia (replicando la que hace `REACAN04` en su propia
pantalla) que da `NOK` limpio si el motivo no existe, antes de llamar
a nada.

**Segundo hallazgo en QA, mismo día**: con un motivo distinto pero
inválido en otro sentido de negocio (documento de cálculo con otro
posterior sin anular aún, mensaje `AH 330`), la ejecución también se
cortó por completo en vez de devolver un `NOK` — confirmando que el
problema de fondo no era solo el motivo vacío, sino la falta de un
**log de aplicación (BAL)** abierto. `REACAN04` sí abre uno
(`MSG_OPEN`, objeto `'IU21'`) en su propia `INITIALIZATION`, antes de
llamar a nada — sin reproducirlo, estos errores escapan como un
`MESSAGE` en bruto. **Corregido**: se abre el mismo log (objeto
`'IU21'`) antes de las llamadas de riesgo, con el mismo mecanismo de
recuperación de mensaje específico (guardar+cerrar+leer el log BAL)
ya validado en `zfi_fm_billing_execute`/`zfi_fm_billing_cancel`.

Ver `docs/investigacion.md` para el detalle completo de ambos
hallazgos y del fix.

Cadena real localizada leyendo el código fuente de `REACAN04` y de
las FM que llama (sin depurar, salvo dos constantes puntuales
verificadas con breakpoint). Ver el detalle completo en
`docs/investigacion.md` y en los comentarios del propio `.abap`.

**Alcance de esta primera versión** (decisión del usuario, sin DF ni
contexto de Diego): `EA13` anula un documento de factura junto con
los documentos de cálculo que contiene (a diferencia de `EA20`, que
solo anula un documento de cálculo sin facturar). Esta versión cubre
el caso simple de **un único documento de factura concreto**, sin
selección manual de documentos de cálculo ni cadenas de correcciones
encadenadas. **Importante de cara a producción**: en las pruebas de
QA, la mayoría de las facturas reales localizadas vía
`ISU_S_EITERDK_SELECT_ALL` tenían ya documentos encadenados (dan `NOK`
con `AH 330`/`AH 332`, correctamente) — solo las facturas muy
recientes (sin corrección posterior todavía) caen dentro del alcance
actual. Si Diego confirma que hace falta cubrir también el caso con
cadena de correcciones, sería una ampliación de alcance posterior.

## Contenido del repositorio

```
src/
  LZFI_FG_INV_CANCELTOP.abap   Include TOP del grupo de función (constantes globales)
  ZFI_FM_INVOICE_CANCEL.abap   Código fuente del módulo de función RFC
docs/
  investigacion.md              Traza de la investigación (no hay DF de origen)
```

## Interfaz del servicio

| Parámetro | Dirección | Tipo | Obligatorio | Descripción |
|---|---|---|---|---|
| `I_OPBEL` | Import | `OPBEL_KK` | Sí | Documento de factura a anular |
| `I_AUGBD` | Import | `FKKOP-AUGBD` | No (default hoy) | Fecha de anulación |
| `I_ICREASON` | Import | `ERDK-ICREASON` | Sí | Motivo de anulación (debe existir en `TE272`; probado en QA que no puede quedar vacío — ver abajo) |
| `I_ABP_SAVE` | Import | `EINV01-ABP_SAVE` | No (default espacio) | Mantener plan de cuotas fijas |
| `E_RESULT` | Export | `CHAR3` | — | `OK` / `NOK` |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` (`CODE`, `DESCRIPTION`) | — | Mensaje de SAP y código, informado **solo en el caso NOK** (decisión del usuario, igual que en el resto de desarrollos) |

## Lógica implementada

1. Valida que `I_OPBEL` e `I_ICREASON` estén informados, y que
   `I_ICREASON` exista en `V_TE272_INV` (replica la validación de
   `REACAN04` en pantalla — ver "Estado" arriba).
2. Determina la clase de documento por defecto con
   `ISU_DB_TE507_04_SINGLE` (si falla, se deja en blanco sin cortar
   el proceso, igual que `REACAN04`).
3. Genera la clave de reconciliación con `FKK_CALL_EVENT_1113`
   (`I_HERKF='R9'`, `I_APPLK='R'`).
4. Construye `ISU21_CANC_PARAM` (equivalente a `FORM SET_CANC_PARAM`
   de `REACAN04`).
5. Comprueba/abre la clave de reconciliación con `ISU_INV_CHECK_
   FIKEY_FOR_BW` + `FKK_FIKEY_CHECK` — con `I_OPEN_ON_REQUEST = space`
   + `I_OPEN_WITHOUT_DIALOG = 'X'` (deliberadamente distinto de
   `REACAN04`, que usa `I_OPEN_ON_REQUEST = 'X'` y abriría un popup
   interactivo real — ver `docs/investigacion.md`).
6. Selecciona los documentos de cálculo de la factura con
   `ISU_SELECT_BILL_DOC` (`X_DIALOG = space` explícito, para evitar
   otro popup que `REACAN04` tampoco evita en su llamada principal).
7. Anula la factura y sus documentos de cálculo con
   `ISU_REVERSE_CA_BILL_DOC` (`X_EA13_CALL = 'X'`,
   `NO_ISU2CI_TRANSFER = 'X'`). Si falla específicamente con
   `GENERAL_FAULT_BILL`, hace `ROLLBACK WORK` (el lado de factura ya
   quedó confirmado por su cuenta, solo hay que deshacer el de
   cálculo — ver `docs/investigacion.md`).
8. Si OK: `COMMIT WORK` y `E_RESULT = 'OK'` (sin rellenar `ES_ERROR`).

Desde el paso 1c, toda la ejecución transcurre con un **log de
aplicación (BAL) abierto** (`MSG_OPEN`, objeto `'IU21'`) — igual que
`REACAN04` en su propia `INITIALIZATION` —, imprescindible para que un
error dentro de `ISU_SELECT_BILL_DOC`/`ISU_REVERSE_CA_BILL_DOC` sea
una excepción capturable en vez de un `MESSAGE` en bruto (probado en
QA, ver "Estado" arriba). En esos dos pasos, si falla, se guarda y
cierra el log antes de leerlo (`BAL_DB_SEARCH`+`BAL_DB_LOAD`+
`BAL_LOG_MSG_READ`) para recuperar el mensaje específico real.

## Instalación en SAP (SE80 / SE37)

1. Crear el grupo de función **`ZFI_FG_INV_CANCEL`**.
2. Sustituir el contenido del include TOP del grupo
   (`LZFI_FG_INV_CANCELTOP`) por `src/LZFI_FG_INV_CANCELTOP.abap`.
3. Crear el módulo de función **`ZFI_FM_INVOICE_CANCEL`** dentro del
   grupo:
   - Atributos: marcar **"Módulo de función remoto"** (RFC).
   - Pestaña *Import*: `I_OPBEL`, `I_ICREASON` (obligatorios),
     `I_AUGBD`, `I_ABP_SAVE` (opcionales).
   - Pestaña *Export*: `E_RESULT`, `ES_ERROR` (tipo DDIC
     `ZFI_DE_XX_WS_ERROR`, reutilizado de los otros desarrollos).
   - Pestaña *Código fuente*: pegar `src/ZFI_FM_INVOICE_CANCEL.abap`.
