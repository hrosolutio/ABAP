# Chuleta del sistema (IS-U / FI-CA)

Lo que hemos ido descubriendo del sistema y vale para cualquier desarrollo.
Todo comprobado en QA salvo que ponga otra cosa. El detalle de cada caso
está en los `docs/` del desarrollo donde salió (sobre todo
`zfa_fm_calcular_fraudes/docs/`).

## Release y diccionario

- **ABAP 7.40 SP08**: SQL con `@` e `INTO` al final, `VALUE`, `COND`,
  `SWITCH`, `REDUCE` e inline sí. Nada de 7.50+.
- **Tablas transparentes:** el tipo predefinido `SSTRING` **no** deja
  ponerlo. Para textos largos, `CHAR 255`. Ojo: existe un *elemento de
  datos* llamado `SSTRING` que es un `CHAR 20` (RSRSCAN1): no confundir.
- Nombres de campo de más de 16 caracteres en tablas: **sí** los admite
  (p. ej. `IV_TIPO_FACTURA_ATR`).
- Campos `QUAN` (`MENGE_D`…) piden campo de unidad (`MEINS`) en la propia
  tabla; `CURR` piden campo de moneda. Si no hace falta unidad, `DEC`
  predefinido.
- Tabla con "Visualización/actualización permitida **con restricciones**":
  la SM30 da "sólo permitido limitadamente". Para logs está bien así; se
  consultan con la SE16N.
- Al **cambiar la clave** o renombrar campos de una tabla con datos: SE14,
  *Activar y ajustar BD*. Renombrar = borrar + crear: se pierde esa columna.
- **Clave duplicada** (`DBSQL_DUPLICATE_KEY_ERROR`) en un `INSERT … FROM
  TABLE`: revisar que todos los campos que distinguen las filas están
  marcados como clave en la SE11.

## SE37 y depuración

- **Dump en `<FM>=====FT`, `FORM EXPORT_IMPORT`, al elegir datos de
  prueba:** son juegos de datos guardados con la interfaz antigua. Borrarlos
  (*Directorio datos de prueba*) y guardarlos de nuevo.
- **Error real tapado por "Error al grabar" (`E9 063`)** en
  `ISU_S_MANUBILL_CREATE`: viene con `x_no_message`. Break en la grabación
  del estándar y F7 hasta el mensaje de verdad.
- Si una RFC devuelve **HTTP 500** desde Mulesoft, casi siempre es un dump:
  mirar la ST22 a esa hora.

## Contrato, CUPS y direcciones

- **CUPS → instalación:** `EUITRANS` (`EXT_UI` → `INT_UI`, con
  `DATEFROM`/`DATETO`) → `EUIINSTLN` (`INT_UI` → `ANLAGE`, con fechas).
- **Contrato:** `EVER` (`ANLAGE`, `EINZDAT` alta, `AUSZDAT` baja). Los
  campos `Inicio` / `Fin contr.` del listado no son el alta y la baja.
- **Tipo de tarifa por fechas:** `EANLH` (`ANLAGE`, `AB`, `BIS`,
  `TARIFTYP`). Ahí van cosas comerciales: `E_PLANA`/`G_PLANA` (Tarifa
  Plana), `E_EMPLE`/`G_EMPLE` (empleado).
- **Operandos por fechas:** `ETTIFN` (p. ej. `E_REPOSICI` / `G_REPOSICI`).
- **Dirección / provincia:** `ISU_ADDRESS_PROVIDE` con `X_ADDRESS_TYPE =
  'I'` y `X_ANLAGE` → `Y_EADRDAT`. `EADRDAT` **no trae región**: la
  provincia son los dos primeros dígitos de `POST_CODE1`.
- Tipos de dirección (`EADR_TYPE`): `I` instalación, `B` interlocutor,
  `C` objeto de conexión, `P` punto de suministro, `T` cuenta contrato.

## Cálculos (ERCH / ERCHZ)

- **Cabecera `ERCH`**: `BEGABRPE`/`ENDABRPE` periodo, `STORNODAT` anulado,
  `SIMULATION`, `ABRVORG` (`01` periódico, `06` manual), `ORIGDOC`
  (`40` fraude, `41` anomalía/avería, 31-34 y 42 otros manuales).
- **Líneas `ERCHZ` = estructura.** En BD van repartidas en
  **`DBERCHZ1`…`DBERCHZ8`**, clave `BELNR` + `BELZEILE`. Se juntan con
  `MOVE-CORRESPONDING`. En BD la cantidad va partida en `V_ABRMENGE`
  (enteros) + `N_ABRMENGE` (decimales).
  - Importe `NETTOBTR`, precio `PREISBTR`, cantidad `I_ABRMENGE`.
  - `MWSKZ` y `ERMWSKZ` **van vacíos**: el IVA lo pone la facturación.
  - `TWAERS` puede ir vacío según la `DBERCHZn`: moneda de `T001-WAERS`.
  - Cada línea lleva su `TARIFTYP`, `TVORG`, `BUCHREL` (contabilizable).
- **Cálculo manual:** `ISU_S_MANUBILL_CREATE` (`X_AUTO`) + `COMMIT WORK
  AND WAIT`. Cabecera con `KOFIZ` (de `EVER`), `HVORG 0300`, `ABRVORG 06`,
  `BELEGART MN`; si falta, `>1 003` (determinación de cuentas `R001`).
  Borrar: `ISU_S_MANUBILL_DELETE`, o EA16 a mano si no está facturado.
- Los campos Z de `ERCH` (`ZSERIE_NOD`, `ZFECHA_OPER_CALC`…) los pisa la
  exit `ZXBI1U01`: para pasarlos hay que ir por memoria (ver
  `zfa_fm_calcular_fraudes/docs/extensiones_z.md`).

## Facturación (ERDK)

- **Facturar un cálculo:** `ISU_INV_SINGLE_PROCESSING`.
- **Documento de impresión** `ERDK` (`OPBEL`, `EXBEL` nº oficial,
  `TOBRELEASD` apartado, `TOTAL_AMNT`/`TOTAL_WAER` con IVA). Las líneas
  `ERDZ` son estructura; `DBERDZ` está **vacía en QA**.
- **Apartadas por `ZCICLO`** (ciclo > 1 año, EA05): se liberan con
  `ISU_OUTSORT_INVOICE_RELEASE` (solo `X_OPBEL` + `X_CREATE_LOG`), **en
  otra sesión** (FM remoto con `DESTINATION 'NONE'` tras `DEQUEUE_ALL`). En
  la misma sesión da `SYSTEM_ERROR`. El nº provisional (62…) cambia al
  definitivo (61…). Motivos en `ERDO` (`VALIDAT_IN`, `MANOUTS_IN`).
- **Anular para repetir pruebas:** EA13 sobre el documento de impresión.
  Anula factura **y** cálculo (`STORNODAT`). Un manual sin facturar se borra
  en la EA16.

## IVA

- El indicador lo decide el **evento R413** (`ZFA_FM_ISU_SAMPLE_R413`):
  1. `ISU_TAX_DETERMINE_CODE_SELECT` (APPLK `R`, sociedad, división,
     `KOFIZ`, `HVORG`, `TVORG`, `FKKVKP-ASMETH`) → `ERMWSKZ`;
  2. `TE011` vigente a la fecha fiscal → `MWSKZ`;
  3. transitorio `ZFA_T_EK02TRANST` (potencia ≤ 10, OMIE `E_OMIEMES` > 45,
     persona física / CNAE 9810-9820) → IVA reducido.
- Fecha fiscal: `ZFECHA_OPER_CALC` si es forzado (`ZRECT_FORZADO`); si no,
  la de contabilización.
- Cuota: `CALCULATE_TAX_FROM_NET_AMOUNT` sobre la base agrupada por
  indicador (`T_MWDAT-MSATZ` = %).
- Eventos FI-CA: transacción **`FQEVENTS`**; los módulos Z van en el bloque
  "específicos de instalación".

## Factura ATR y PDoc (IDEX-GC)

- **Cabecera de factura ATR:** `/IDXGC/PRST_INHD` (índice `ZCF` por
  `CODIGOFISCALFACTURA`). `ANLAGE` puede ir vacío (PDocs sin suministro).
  `MOTIVOFACTURACION`, `FECHADESDEATR`/`FECHAHASTAATR`.
- **Conceptos:** `/IDXGC/PRST_CHRG` (`PROC_REF` + `PROC_STEP_REF`;
  `CONCEPTOREPERCUTIBLE`, importe en `IMPORTETOTALCONCEPTOREPERCUTIB` como
  texto). `EXT_UI` va vacío.
- **PDoc = documento de cambio:** `EIDESWTDOC`, con `SWITCHNUM` =
  `PROC_REF`. Status en `STATUS` (`EIDESWTSTATUS`: `01` OK, `02` error,
  `Z2` pendiente ATR activo…). Las ATR de fraude se quedan en `02`.
- **Cambiar el status:** `CL_ISU_IDE_SWITCHDOC=>SELECT( x_switchnum,
  x_wmode = co_change )` → `GET_STATUS` → `SET_STATUS` → `SAVE` (no hace
  commit: `X_NO_COMMIT` = X por defecto) → `COMMIT WORK` → `CLOSE`.

## Otros

- **Bloqueo cuenta contrato:** `DFKKLOCKS` (`LOTYP 06`, `LOOBJ1` = vkont +
  gpart). Bloqueo de contrato: `EVER-ABRSPERR`.
- **Vulnerable:** `FKKVKP-ZZVULNERABLE_CC`; esencial: `EANL-ZZVITAL` ≠ `00`
  con `ZZINICIO_VITAL`/`ZZFIN_VITAL`.
- **Derecho al olvido:** `ZCO_T_OFUSC_CLIE-PARTNER`.
- **Exención de impuestos:** `ZFA_T_CIE` (contrato, `AB`/`BIS`).
- **Precios por fecha:** `EPREIH` (`PREIS`, `ABDATUM`, `BISDATUM`,
  `PREISBTR`), p. ej. `E_IEELECTR`, `G_IMPHIDC`, `E_OMIEMES`.
- **Producto (CO-PA):** la línea `EPROD`/`GPROD` del cálculo lleva el
  producto en `ZTEXT`, que se valida contra `ZFA_T_RATECAT`
  (`ZFI_FM_ISU_SAMPLE_TE760`).
