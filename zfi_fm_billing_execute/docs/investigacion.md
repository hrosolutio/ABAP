# Traza de la investigación (no hay Diseño Funcional de origen)

Igual que `zfi_fm_invoice_reprint`, este desarrollo (`SAP_ATC_0051`,
Ola 2) no tiene DF. Mismo criterio de Diego: no hay documentación, son
las transacciones estándar del sistema las que hay que exponer; la
entrada es la de la pantalla de la transacción, y la salida debe llevar
el mensaje de SAP y el código de retorno, tanto en el caso OK como en
el de error (salvo decisión explícita en contra para un desarrollo en
concreto, como pasó con `zfi_fm_invoice_reprint`).

## Transacción de origen

**EA00** — "Ejecutar cálculo" (según nomenclatura de Eva en el correo
de Diego).

## Estado de la investigación: EN CURSO (retomada 01/12/2026)

Investigación empezada antes de aparcarla para centrarnos en probar
`zfi_fm_invoice_reprint` en QA. Lo ya localizado hasta el momento:

- Programa: **`SAPLEA02`** (a diferencia de `REAPRIN0`/EA60, este SÍ es
  un módulo de diálogo con pantallas de verdad, no un report normal con
  pantalla de selección automática) — pendiente de reconfirmar en SE93.
- Dispatch: **`PAI_100`** → **`PROCESS_BILL_SELECTION`** (árbol de
  despacho ya identificado como profundo).
- Detectada mayor complejidad real de la prevista: **secuenciación de
  órdenes de cálculo** y **estados `MDUS`** — pendiente de detallar
  cómo afecta exactamente a la réplica del comportamiento estándar en
  el RFC.

## Árbol de despacho de PROCESS_BILL_SELECTION (01/12/2026)

Confirmado con el código real de la FORM: hay dos ejes que se
combinan, mucho más complejo que el árbol de EA60:

1. **Modo**: facturación/disparo real (`EBISID-BITRIGRAD` o
   `EBISID-SIMMTRAD`) vs. simulación pura (`EBISID-SIMOTRAD`) vs.
   "bigcheck" (validación, `BIGCHECKALL`, se ejecuta siempre al final
   para todos los modos).
2. **Ámbito de selección**: por contrato (`EBISID-VERTRAGRAD`), por
   instalación (`EBISID-ANLAGERAD`), por cuenta contrato
   (`EBISID-ACCOUNTRAD`), o por porción/selección de disparo
   (`EBISID-PORTIONRAD` + `EBISID-PORTION`, o `EBISID-TRIGSELRAD` +
   `IETRG_SELECTION`).

Cada combinación llama a una FORM distinta:
- Modo real: `CONTRACTBILLCONTRACTSIM` / `INSTALLBILLINSTALLSIM` /
  `ACCBILLACCSIM` / `PORTIONBILLPORTIONSIM`.
- Modo simulación pura: `CONTRACTSIMULATION` / `INSTALLATIONSIM` /
  `ACCSIM` / `PORTIONSIM`.

Antes de esto, `DATA_COLLECTION` hace la selección real de contratos
(tabla `IEVER`) a partir de los criterios de `EBISID` — todavía no se
ha visto su código.

## DECISIÓN DE ALCANCE (01/12/2026)

Sin DF ni contexto de Diego que indique otra cosa, se decide acotar
esta primera versión del RFC a **un único camino**: cálculo real de
**un contrato concreto** (`VERTRAG`), no simulación ni los otros
ámbitos de selección (instalación/cuenta/porción). Esto corresponde a
`EBISID-VERTRAGRAD = 'X'` + modo facturación/disparo real → FORM
**`CONTRACTBILLCONTRACTSIM`**.

## Pendiente / siguiente paso

- Ver el código de `DATA_COLLECTION` (selección del contrato a partir
  de los criterios de `EBISID`).
- Ver el código de `CONTRACTBILLCONTRACTSIM` (cadena real de módulos
  de función estándar que ejecutan el cálculo para un contrato).
