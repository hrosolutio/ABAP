# ZFI_FM_INVOICE_CREATE — Emitir factura en SAP

Implementación del servicio RFC para `SAP_ATC_0052` (Emitir factura),
sin Diseño Funcional — igual que el resto de desarrollos de Ola 2,
según indicó Diego: es exponer la transacción estándar tal cual, con
la entrada de la pantalla, devolviendo mensaje de SAP y código de
retorno en caso de error.

Replica el comportamiento de la transacción estándar **EA19**
("Crear factura - creación individual") para emitir, desde un sistema
externo (vía MuleSoft), la factura de un socio comercial/cuenta
contrato concreto.

## Estado: camino OK validado en QA (22/12/2026)

Cadena real localizada depurando `REAINV05` y leyendo el código
fuente de `ISU_INV_SINGLE_PROCESSING`. Ver el detalle completo en
`docs/investigacion.md` y en los comentarios del propio `.abap`.

**Probado en QA, vía SE37:**
- Camino OK: `I_VKONTO = 2009763286` (cuenta del contrato
  `3012505457`, con un documento de cálculo recién generado sin
  facturar) → `E_RESULT = 'OK'`, `ET_OPBEL` con el documento de
  factura generado (`610000009130`).
- Camino NOK: mismo `I_VKONTO = 2009763286` otra vez (ya facturado,
  nada pendiente) → `E_RESULT = 'NOK'`, `ES_ERROR-CODE = '102'`,
  `ES_ERROR-DESCRIPTION = "No se generó ningún documento de factura"`
  — tal cual esperado (nuestra propia validación de `ET_OPBEL` vacío).
  Sigue sin confirmarse un caso NOK que venga de un error real de SAP
  vía `SY-MSG*`/`MAC_MSG_REPEAT` (ver `docs/investigacion.md`).

Por el camino se encontró y corrigió un bug de diseño: `X_FIKEY`
(clave de reconciliación) no se podía dejar vacía como se asumió al
principio — ver `docs/investigacion.md` para el detalle del fix
(`FKK_CALL_EVENT_1113`).

**Alcance de esta primera versión** (decisión del usuario, sin DF ni
contexto de Diego): `EA19` trabaja a nivel de socio comercial + cuenta
contrato (facturación FI-CA), a diferencia de `EA00`/`EA20` (nivel de
contrato IS-U). Esta versión cubre el caso simple de **un único socio
comercial/cuenta contrato concreto**, sin selección masiva por rangos.

## Contenido del repositorio

```
src/
  LZFI_FG_INV_CREATETOP.abap   Include TOP del grupo de función (constantes globales)
  ZFI_FM_INVOICE_CREATE.abap   Código fuente del módulo de función RFC
docs/
  investigacion.md              Traza de la investigación (no hay DF de origen)
```

## Interfaz del servicio

| Parámetro | Dirección | Tipo | Obligatorio | Descripción |
|---|---|---|---|---|
| `I_PARTNER` | Import | `ERDK-PARTNER` | No* | Socio comercial |
| `I_VKONTO` | Import | `ERDK-VKONT` | No* | Cuenta contrato |
| `I_BLDAT` | Import | `BLDAT` | No (default hoy) | Fecha de documento |
| `I_BUDAT` | Import | `BUDAT_KK` | No (default hoy) | Fecha de contabilización |
| `I_SIMULATED` | Import | `SIMULATED` | No (default espacio) | `X` = simular, no generar factura real |
| `E_RESULT` | Export | `CHAR3` | — | `OK` / `NOK` |
| `ES_ERROR` | Export | `ZFI_DE_XX_WS_ERROR` (`CODE`, `DESCRIPTION`) | — | Mensaje de SAP y código, informado **solo en el caso NOK** (decisión del usuario, igual que en el resto de desarrollos) |
| `ET_OPBEL` | Export | `TTISU_INVOICE_NUMBER_BR` (tipo tabla estándar, línea `INV_OPBEL`) | — | Documento(s) de factura generados |

*Al menos uno de los dos (`I_PARTNER`/`I_VKONTO`) obligatorio.

## Lógica implementada

1. Valida que al menos `I_PARTNER` o `I_VKONTO` esté informado.
2. Aplica fecha de hoy si `I_BLDAT`/`I_BUDAT` vienen vacíos.
3. Genera la clave de reconciliación con `FKK_CALL_EVENT_1113`
   (`I_HERKF='R4'`, `I_APPLK='R'`) — **probado en QA que no se puede
   dejar vacía** (ver `docs/investigacion.md`).
4. Llama a `ISU_INV_SINGLE_PROCESSING` con `X_DIALOG = space` y
   `X_SHOW_RESULTS = space` (para evitar cualquier pantalla
   interactiva y forzar que las excepciones se propaguen con `RAISE`
   explícito), pasando la clave generada como `X_FIKEY`. `XY_HANDLE`
   y `X_LOG_OBJECT` no se informan: la propia función gestiona su
   propio log de aplicación internamente.
5. Si `SY-SUBRC <> 0`, o si no se generó ningún documento de factura
   (`ET_OPBEL` vacío con `SY-SUBRC = 0`): `NOK`. El mensaje se
   construye directamente de `SY-MSGID`/`MSGNO`/`MSGTY`/`MSGV1-4` (sin
   el mecanismo de lectura del log BAL de `ZFI_FM_BILLING_EXECUTE`/
   `ZFI_FM_BILLING_CANCEL` — pendiente de confirmar si hace falta
   aquí también, ver `docs/investigacion.md`).
6. Si OK: `COMMIT WORK` y `E_RESULT = 'OK'` (sin rellenar `ES_ERROR`).

## Instalación en SAP (SE80 / SE37)

1. Crear el grupo de función **`ZFI_FG_INV_CREATE`**.
2. Sustituir el contenido del include TOP del grupo
   (`LZFI_FG_INV_CREATETOP`) por `src/LZFI_FG_INV_CREATETOP.abap`.
3. Crear el módulo de función **`ZFI_FM_INVOICE_CREATE`** dentro del
   grupo:
   - Atributos: marcar **"Módulo de función remoto"** (RFC).
   - Pestaña *Import*: `I_PARTNER`, `I_VKONTO`, `I_BLDAT`, `I_BUDAT`,
     `I_SIMULATED` (todos opcionales).
   - Pestaña *Export*: `E_RESULT`, `ES_ERROR` (tipo DDIC
     `ZFI_DE_XX_WS_ERROR`, reutilizado de los otros desarrollos),
     `ET_OPBEL` (tipo `TTISU_INVOICE_NUMBER_BR`).
   - Pestaña *Código fuente*: pegar `src/ZFI_FM_INVOICE_CREATE.abap`.
