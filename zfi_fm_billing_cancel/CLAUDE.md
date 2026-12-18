# zfi_fm_billing_cancel — contexto (EA20, SAP_ATC_0031)

RFC `ZFI_FM_BILLING_CANCEL`, grupo `ZFI_FG_BILL_CANC`. Anular un
documento de cálculo/facturación concreto. **Estado: validado en QA**
(15/12/2026). Detalle narrativo completo en `README.md` y
`docs/investigacion.md` de esta carpeta — esto es un resumen
operativo.

## Alcance (decisión del usuario)

`EA20` comparte programa con `EA00` (`SAPLEA02`), modo "reversión"
(`PERFORM CANCEL_BILLING`). Tiene dos caminos: anular **un documento
concreto** (`EBISID-SINGLEBELNRRAD`) o **toda una tanda** (`EBISID-
WHOLERUNRAD`). Esta versión cubre **solo** el documento concreto.

## Interfaz

| Parámetro | Dir. | Tipo | Oblig. |
|---|---|---|---|
| `I_BELNR` | Import | `ERCH-BELNR` | Sí |
| `E_RESULT` | Export | `CHAR3` | — |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` | — (solo NOK) |

(Sin tabla de salida — una anulación no genera documentos nuevos.)

## Cadena real

1. `GUID_CREATE` → número externo para el log.
2. `MSG_OPEN` (objeto `'IU02'`, distinto del `'IU00'` de EA00,
   `X_NO_DIALOG='X'`).
3. `ISU_BILL_CANCELLATION` con solo `X_BELNR` — resto de parámetros
   opcionales sin informar, igual que `FORM CANCEL_BILLING` real.
   `X_KPILOGHANDLE` tampoco se informa: si se deja en blanco, la
   propia función arranca/cierra su propio proceso KPI internamente
   (`START_KPI_PROCESS`/`END_KPI_PROCESS`) — no hace falta gestionar
   nosotros ningún handle de KPI aquí (a diferencia de
   `ISU_ALL_TRIGG_OF_INSTALL_BILL` en `zfi_fm_billing_execute`).
4. Si OK: `COMMIT WORK` (la función no comete internamente, lo delega
   al llamador — igual que `CANCEL_BILLING` real).
5. Si NOK: recuperación de mensaje específico (ver abajo) + `ROLLBACK
   WORK`.
6. Cierre del log al final, pase lo que pase.

## Mismo patrón de mensaje específico que EA00 (reutilizado)

`ISU_BILL_CANCELLATION` escribe un mensaje genérico de envoltura
(`AH 613`, "Storno con error, Beleg &1") antes de relanzar la
excepción (vía `RAISE` explícito — no `MESSAGE TYPE A`, así que no
hay riesgo de `SYSTEM_FAILURE` aquí). Mismo mecanismo que en
`zfi_fm_billing_execute` (ver su `CLAUDE.md`): abrir log (`MSG_OPEN`),
y si falla, **guardar+cerrar el log ANTES de leerlo** (`BAL_DB_SEARCH`
lee de BD, no de memoria) con objeto `'IU02'` y extnumber=el GUID.

## Bug encontrado y corregido: `ROLLBACK WORK` resetea `SY-SUBRC`

`ES_ERROR-CODE` salía siempre `'000'` en el camino NOK porque se
capturaba `sy-subrc` DESPUÉS de `ROLLBACK WORK`, que lo resetea a `0`
como efecto colateral. Fix: capturar `sy-subrc` (y el respaldo de
`SY-MSG*`) en una variable local **antes** de llamar a `ROLLBACK
WORK`. `zfi_fm_billing_execute` no tiene este problema porque no hace
`ROLLBACK WORK` en su camino de error.

## Cómo encontrar datos de prueba

El `BELNR` que genera `zfi_fm_billing_execute` en su propio camino OK
(o cualquier documento de cálculo real, `ERCH-BELNR`). Para probar el
camino NOK: llamar dos veces con el mismo `BELNR` (la segunda vez da
"ya anulado", mensaje específico real recuperado del log).

## Pendiente / no verificado

- Anulación de tanda completa (`EBISID-WHOLERUNRAD`) fuera de
  alcance — a definir con Diego.
- Autorización RFC del usuario técnico sobre el documento/contrato —
  no verificado.
