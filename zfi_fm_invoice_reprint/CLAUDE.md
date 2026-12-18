# zfi_fm_invoice_reprint — contexto (EA60, SAP_ATC_007)

RFC `ZFI_FM_INVOICE_REPRINT`, grupo `ZFI_FG_INV_REPRINT`. Duplicado de
factura ya emitida. **Estado: validado en QA** (27/11/2026, cambio
Base64 confirmado 18/12/2026). Detalle narrativo completo en
`README.md` y `docs/investigacion.md` de esta carpeta — esto es un
resumen operativo.

## Interfaz

| Parámetro | Dir. | Tipo | Oblig. |
|---|---|---|---|
| `I_OPBEL` | Import | `OPBEL_KK` | Sí |
| `E_RESULT` | Export | `CHAR3` | — |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` | — (solo NOK) |
| `E_PDF` | Export | `STRING` (Base64, cambio 17/12/2026 — antes `XSTRING`) | — |

## Cadena real (programa `REAPRIN0`, report normal, no módulo de diálogo)

1. `ISU_S_EITERDK_SELECT_ALL` (`X_INVOICED='X'`) — selecciona el
   documento por `OPBEL`.
2. `ISU_GET_ACC_ADRESS_DATA` — datos de dirección/envío de la cuenta.
3. `EFG_GET_PRINT_PARAMETERS` (`X_NO_DIALOG`/`X_SUPPRESS_BCI_DIALOG`/
   `X_NO_ARCHIVE` = `'X'`) — dispositivo dummy `'LOCL'` (constante
   `gc_tddest_dummy`), `TDNEWID='X'`.
4. `FORMKEY` = `EITERDK-FORMKEY`; `FORMCLASS` vía `EFG_DB_EFRM_SELECT`
   con ese `FORMKEY` (si no, mensaje `EZ 823`).
5. `EFG_PRINT_EXPANDED` (no `ISU_PRINT_EXPANDED`, que no devuelve el
   spool) — una vez por destinatario. Imprime de verdad a spool (no
   se pide `TDGETOTF`, ver "callejón sin salida" abajo).
6. `EFG_PRINT_CLOSE` — cierra/finaliza el spool (`EFRM-OCL_CONTROL='X'`
   difiere el cierre), recoge `Y_TAB_SPOOLID`.
7. `CONVERT_OTFSPOOLJOB_2_PDF` (no `CONVERT_ABAPSPOOLJOB_2_PDF`, que es
   para listas ABAP clásicas) con `PDF_DESTINATION='X'` → `BIN_FILE`
   (XSTRING).
8. Valida tamaño (`GC_MAX_PDF_SIZE`, TOP include) → si excede, `NOK`
   código `103`.
9. Codifica Base64 (`CL_HTTP_UTILITY=>ENCODE_X_BASE64`) → `E_PDF`.

## Callejón sin salida (no repetir)

Pedir el OTF directamente en memoria (`X_PRINTPARAMS-TDGETOTF='X'`)
**no funciona** para este formulario: `EFRM-OCL_CONTROL='X'` + que
`EFG_GET_PRINT_PARAMETERS`/`EFG_PRINT_EXPANDED` fuerzan siempre
dispositivo `PRINTER` → fuerza `NO_CLOSE_FORM='X'` → el `CLOSE_FORM`
que volcaría el OTF nunca se ejecuta. `EFG_PRINT_CLOSE` tampoco sirve
de respaldo: su resultado real son variables locales sin parámetro de
export. Solución real: dejar que imprima a spool de verdad y leer ESE
spool ya cerrado (pasos 5-7 arriba).

## Gotcha de tipos (no asumir por un `MOVE` que compartan tipo)

`X_HEADER` de `EFG_PRINT_EXPANDED` es `RFGEN-HEADER`, NO
`ISUACCADDRDATA` — en `REAPRIN0` se ve `l_header = xt_addressdata`,
un `MOVE` clásico válido en runtime por compatibilidad de memoria
entre dos tipos distintos, que no implica que compartan tipo. Asumir
lo contrario dio `CALL_FUNCTION_CONFLICT_TYPE`.

## Cómo encontrar un `OPBEL` de prueba válido

NO usar `ERCH` (documentos de cálculo) ni `DFKKOP` (partidas FI-CA
genéricas) — dan números que no sirven. Forma correcta: `SE37` →
`ISU_S_EITERDK_SELECT_ALL` → solo `X_INVOICED='X'`, resto vacío →
coger un `OPBEL` de `YT_EITERDK`.

## Pendiente / no verificado

- Contenido real de `XT_RANGES` de `EFG_PRINT_EXPANDED` (se aproxima
  con un rango de `OPBEL`, FORM `SET_PRINT_PARAMETERS` de `REAPRIN0`
  no vista completa).
- No replicados: `dpp_check`, `reversal_check`, `enqueue_ca`/
  `enqueue_bupa`, `print_updates` (código fuente no visto).
- `GC_MAX_PDF_SIZE`: valor puesto prudente por defecto, ajustar según
  límites técnicos reales del sistema (no depende de MuleSoft, somos
  el servidor RFC).
- `XT_ERGRD` vacío (obligatorio en pantalla EA60, aquí se asume
  innecesario al filtrar directo por `OPBEL`) — no confirmado.
