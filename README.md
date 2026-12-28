# ABAP

Repositorio de desarrollos ABAP/SAP. Cada carpeta de primer nivel es un
desarrollo independiente (normalmente derivado de un Diseño Funcional),
con su propio código fuente, documentación y README de instalación.

## Desarrollos

Esta rama (`claude/sap-wave2-service-estimates-3q1ptz`) contiene solo
los desarrollos de **Ola 2** (estimaciones y construcción de los
nuevos servicios RFC pedidos por Diego). Los desarrollos de otras
olas/proyectos viven en sus propias ramas, no en esta.

| Carpeta | Descripción |
|---|---|
| [`zfi_fm_invoice_reprint/`](zfi_fm_invoice_reprint/README.md) | RFC `ZFI_FM_INVOICE_REPRINT`: duplicado de factura en SAP (EA60), Ola 2 `SAP_ATC_007` — **validado en QA** |
| [`zfi_fm_billing_execute/`](zfi_fm_billing_execute/README.md) | RFC `ZFI_FM_BILLING_EXECUTE`: ejecutar cálculo en SAP (EA00), Ola 2 `SAP_ATC_0051` — **validado en QA** |
| [`zfi_fm_billing_cancel/`](zfi_fm_billing_cancel/README.md) | RFC `ZFI_FM_BILLING_CANCEL`: anular cálculo en SAP (EA20), Ola 2 `SAP_ATC_0031` — **validado en QA** |
| [`zfi_fm_invoice_create/`](zfi_fm_invoice_create/README.md) | RFC `ZFI_FM_INVOICE_CREATE`: emitir factura en SAP (EA19), Ola 2 `SAP_ATC_0052` — **validado en QA** |
| [`zfi_fm_invoice_cancel/`](zfi_fm_invoice_cancel/README.md) | RFC `ZFI_FM_INVOICE_CANCEL`: anular factura en SAP (EA13), Ola 2 `SAP_ATC_0032` — primera versión, **no activar todavía** (pendiente verificar tipos) |
