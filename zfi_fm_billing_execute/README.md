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
