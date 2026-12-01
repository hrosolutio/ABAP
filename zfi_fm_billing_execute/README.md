# ZFI_FM_BILLING_EXECUTE — Ejecutar cálculo en SAP

Implementación del servicio RFC para `SAP_ATC_0051` (Ejecutar cálculo),
sin Diseño Funcional — igual que `zfi_fm_invoice_reprint`, según indicó
Diego, para los servicios de Ola 2 no hay DF: es exponer la transacción
estándar tal cual, con la entrada de la pantalla, devolviendo mensaje
de SAP y código de retorno en caso de error.

Replica el comportamiento de la transacción estándar **EA00** para
ejecutar, desde un sistema externo (vía MuleSoft), el cálculo de
facturación de un contrato/cuenta.

## Estado: EN INVESTIGACIÓN, sin código todavía

Ver el detalle de lo investigado hasta el momento en
`docs/investigacion.md`.

## Contenido del repositorio

```
src/
  (pendiente — todavía no hay código fuente)
docs/
  investigacion.md              Traza de la investigación (no hay DF de origen)
```
