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

## Pendiente / siguiente paso

- Releer (o repegar) el código de `PROCESS_BILL_SELECTION` para
  localizar la cadena real de módulos de función estándar que ejecutan
  el cálculo de facturación, igual que se hizo con `REAPRIN0` para
  EA60.
