# ZFI_FM_BILLING_CANCEL — Anular cálculo en SAP

Implementación del servicio RFC para `SAP_ATC_0031` (Anular cálculo),
sin Diseño Funcional — igual que el resto de desarrollos de Ola 2,
según indicó Diego: es exponer la transacción estándar tal cual, con
la entrada de la pantalla, devolviendo mensaje de SAP y código de
retorno en caso de error.

Replica el comportamiento de la transacción estándar **EA20** para
anular, desde un sistema externo (vía MuleSoft), un documento de
cálculo/facturación concreto.

## Estado: validado en QA (15/12/2026)

Cadena real localizada leyendo el código fuente de `SAPLEA02`
(`FORM CANCEL_BILLING`) y de `ISU_BILL_CANCELLATION`, sin depurar
(igual que con `REAPRIN0`/EA60 y `SAPLEA02`/EA00). Ver el detalle
completo en `docs/investigacion.md` y en los comentarios del propio
`.abap`.

**Probado en QA, vía SE37:**
- Camino OK: `I_BELNR = 510000012417` → `E_RESULT = 'OK'`.
- Camino NOK: el mismo documento ya anulado → `E_RESULT = 'NOK'`,
  mensaje específico real recuperado del log BAL ("Documento de
  cálculo 510000012417 ya anulado"), no el genérico de SAP.

Se encontró y corrigió un bug: `ES_ERROR-CODE` salía siempre `'000'`
en el camino NOK porque `ROLLBACK WORK` se ejecutaba antes de leer
`sy-subrc` (y lo resetea a `0`) — corregido capturando el código en
una variable local antes del `ROLLBACK WORK`. Ver `docs/investigacion.md`
para el detalle.

**Alcance de esta primera versión** (decisión del usuario, sin DF ni
contexto de Diego): `EA20` tiene dos caminos según el radio-button de
la pantalla: anular **un documento concreto**, o anular **todos los
documentos de una tanda de facturación completa**. Esta versión cubre
**solo** la anulación de un documento concreto.

## Contenido del repositorio

```
src/
  LZFI_FG_BILL_CANCTOP.abap    Include TOP del grupo de función (constantes globales)
  ZFI_FM_BILLING_CANCEL.abap   Código fuente del módulo de función RFC
docs/
  investigacion.md              Traza de la investigación (no hay DF de origen)
```

## Interfaz del servicio

| Parámetro | Dirección | Tipo | Obligatorio | Descripción |
|---|---|---|---|---|
| `I_BELNR` | Import | `ERCH-BELNR` | Sí | Documento de cálculo/facturación a anular |
| `E_RESULT` | Export | `CHAR3` | — | `OK` / `NOK` |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` (`CODE`, `DESCRIPTION`) | — | Mensaje de SAP y código, informado **solo en el caso NOK** (decisión del usuario, igual que en el resto de desarrollos) |

## Lógica implementada

1. Valida que `I_BELNR` esté informado.
2. Abre el log de aplicación (BAL) de anulaciones (`MSG_OPEN`, objeto
   `'IU02'`, número externo generado con `GUID_CREATE`), igual que
   hace `FORM CANCEL_BILLING` antes de llamar al motor.
3. Anula el documento con `ISU_BILL_CANCELLATION` (`X_BELNR`; resto de
   parámetros opcionales sin informar, igual que el estándar).
4. Si OK: `COMMIT WORK` y `E_RESULT = 'OK'` (sin rellenar `ES_ERROR`).
   Si NOK: `ROLLBACK WORK`, y se recupera el mensaje específico real
   del log BAL (`BAL_DB_SEARCH` + `BAL_DB_LOAD` + `BAL_LOG_MSG_READ`),
   con el mensaje genérico de SAP como respaldo — mismo mecanismo ya
   validado en QA para `ZFI_FM_BILLING_EXECUTE` (ver su README para el
   detalle del problema y la solución).
5. Cierra el log de aplicación al final, pase lo que pase.

## Instalación en SAP (SE80 / SE37)

1. Crear el grupo de función **`ZFI_FG_BILL_CANC`**.
2. Sustituir el contenido del include TOP del grupo
   (`LZFI_FG_BILL_CANCTOP`) por `src/LZFI_FG_BILL_CANCTOP.abap`.
3. Crear el módulo de función **`ZFI_FM_BILLING_CANCEL`** dentro del
   grupo:
   - Atributos: marcar **"Módulo de función remoto"** (RFC).
   - Pestaña *Import*: `I_BELNR` (obligatorio).
   - Pestaña *Export*: `E_RESULT`, `ES_ERROR` (tipo DDIC
     `ZFI_DE_XX_WS_ERROR`, reutilizado de los otros desarrollos).
   - Pestaña *Código fuente*: pegar `src/ZFI_FM_BILLING_CANCEL.abap`.
