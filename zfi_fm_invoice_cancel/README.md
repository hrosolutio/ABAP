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

## Estado: PRIMERA VERSIÓN, **NO ACTIVAR TODAVÍA EN SAP**

Hay un punto pendiente de verificar que puede requerir cambios en el
código antes de poder probarlo (ver `docs/investigacion.md`, sección
"Pendiente"): la estructura real de `STRUC_BELNR` (salida de
`ISU_SELECT_BILL_DOC`) frente a `INV_OPBEL` (entrada de
`ISU_REVERSE_CA_BILL_DOC`) — si sus campos no son compatibles, hace
falta ajustar el código antes de activarlo.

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
encadenadas.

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
| `I_ICREASON` | Import | `ERDK-ICREASON` | No (default espacio) | Motivo de anulación |
| `I_ABP_SAVE` | Import | `EINV01-ABP_SAVE` | No (default espacio) | Mantener plan de cuotas fijas |
| `E_RESULT` | Export | `CHAR3` | — | `OK` / `NOK` |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` (`CODE`, `DESCRIPTION`) | — | Mensaje de SAP y código, informado **solo en el caso NOK** (decisión del usuario, igual que en el resto de desarrollos) |

## Lógica implementada

1. Valida que `I_OPBEL` esté informado.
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

## Instalación en SAP (SE80 / SE37)

**No crear/activar todavía** — ver el aviso de "Estado" arriba.
Cuando se confirme la estructura de `STRUC_BELNR` y se ajuste el
código si hace falta:

1. Crear el grupo de función **`ZFI_FG_INV_CANCEL`**.
2. Sustituir el contenido del include TOP del grupo
   (`LZFI_FG_INV_CANCELTOP`) por `src/LZFI_FG_INV_CANCELTOP.abap`.
3. Crear el módulo de función **`ZFI_FM_INVOICE_CANCEL`** dentro del
   grupo:
   - Atributos: marcar **"Módulo de función remoto"** (RFC).
   - Pestaña *Import*: `I_OPBEL` (obligatorio), `I_AUGBD`,
     `I_ICREASON`, `I_ABP_SAVE` (opcionales).
   - Pestaña *Export*: `E_RESULT`, `ES_ERROR` (tipo DDIC
     `ZFI_DE_XX_WS_ERROR`, reutilizado de los otros desarrollos).
   - Pestaña *Código fuente*: pegar `src/ZFI_FM_INVOICE_CANCEL.abap`.
