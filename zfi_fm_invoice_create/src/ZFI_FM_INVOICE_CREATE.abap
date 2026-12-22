FUNCTION zfi_fm_invoice_create.
*"----------------------------------------------------------------------
*"*"Interfaz local:
*"  IMPORTING
*"     VALUE(I_PARTNER) TYPE  ERDK-PARTNER OPTIONAL
*"     VALUE(I_VKONTO) TYPE  ERDK-VKONT OPTIONAL
*"     VALUE(I_BLDAT) TYPE  BLDAT OPTIONAL
*"     VALUE(I_BUDAT) TYPE  BUDAT_KK OPTIONAL
*"     VALUE(I_SIMULATED) TYPE  SIMULATED OPTIONAL
*"  EXPORTING
*"     VALUE(E_RESULT) TYPE  CHAR3
*"     VALUE(ES_ERROR) TYPE  ZFI_DE_XX_WS_ERROR
*"     VALUE(ET_OPBEL) TYPE  TTISU_INVOICE_NUMBER_BR
*"----------------------------------------------------------------------
* Emitir factura en SAP (equivalente a EA19, creación individual de
* factura). Servicio RFC para SAP_ATC_0052 (Ola 2). Sin Diseño
* Funcional - igual que el resto de desarrollos de esta ola, se
* expone la transacción estándar tal cual. Decisión del usuario: en
* el caso OK no se rellena ES_ERROR (igual que en los otros
* desarrollos).
*
* ALCANCE: EA19 ("Crear factura (creación individual)", programa
* REAINV05) trabaja a nivel de SOCIO COMERCIAL + CUENTA CONTRATO
* (facturación FI-CA), a diferencia de EA00/EA20 que trabajan a nivel
* de contrato IS-U. Esta primera versión cubre el caso simple de un
* único socio comercial/cuenta contrato concreto (no selección masiva
* por rangos, porción, división, etc. - la pantalla real también
* permite eso, pero esos campos ni siquiera se ven en la variante de
* pantalla "creación individual" que usa EA19).
*
* Cadena real localizada depurando REAINV05 (MODULE PAI, pantalla
* 1000) y leyendo el código fuente de ISU_INV_SINGLE_PROCESSING
* (interfaz y código fuente verificados en SE37):
*
*   1. FORM SET_INVOICE_PARAM (include MEAINV01 de REAINV05) arma la
*      estructura ISU21_INVOICE_PARAM a partir de los campos de
*      pantalla (fecha documento, fecha contabilización, clave de
*      reconciliación, simulado, etc.).
*   2. CALL FUNCTION 'ISU_INV_SINGLE_PROCESSING' con X_VKONTO/
*      X_PARTNER (valores sueltos, la propia función los convierte en
*      tablas de rango internamente - no hace falta construir rangos
*      nosotros), X_DIALOG = EBISID/pantalla (en REAINV05 siempre 'X',
*      al ser transacción interactiva).
*
* Decisiones tomadas al llamar a ISU_INV_SINGLE_PROCESSING (verificada
* su interfaz completa y código fuente en SE37):
* - X_DIALOG = space (no 'X', su valor por defecto): con esto se
*   evita el popup adicional de parámetros (ISU_INV_DIALOG_SET_INV_
*   PARAMS, solo se dispara si X_PARAMS_POPUP='X' Y dialog='X' - no es
*   nuestro caso de todas formas) y, sobre todo, hace que al final la
*   función caiga en la rama que lanza RAISE SYSTEM_ERROR/IU_ERROR
*   explícito en vez de abrir una pantalla interactiva de resultados
*   (ISU_INV_SHOW_RESULTS).
* - X_SHOW_RESULTS = space (no 'X', su valor por defecto): por la
*   misma razón - evita la pantalla de resultados interactiva.
* - X_FIKEY (clave de reconciliación): PROBADO EN QA (22/12/2026) que
*   dejarla vacía NO funciona - FKK_FIKEY_CHECK exige un valor no
*   vacío incluso con I_OPEN_WITHOUT_DIALOG='X' (ese flag solo evita
*   preguntar si hay que abrir una clave EXISTENTE sin confirmación,
*   no genera una nueva desde la nada): da error ">0" 594 ("Indique
*   una clave de reconciliación"). Localizado en REAINV05 (depurando)
*   cómo genera el valor por defecto que se ve en pantalla: CALL
*   FUNCTION 'FKK_CALL_EVENT_1113' (I_HERKF='R4', I_APPLK='R') IMPORTING
*   E_FIKEY - devuelve un valor tipo "AAMMDD-NNN" (fecha + contador,
*   verificado en el depurador: "261222-001"). Replicado aquí: se
*   genera con esta misma llamada antes de invocar ISU_INV_SINGLE_
*   PROCESSING, y se pasa como X_FIKEY (no se deja vacío).
* - XY_HANDLE y X_LOG_OBJECT no se informan: el código fuente muestra
*   que, si ambos se dejan vacíos, la propia función abre y cierra su
*   propio log de aplicación internamente (PERFORM protocol_init /
*   protocol_handling) - no hace falta que gestionemos nosotros ningún
*   handle de log aquí, a diferencia de ISU_ALL_TRIGG_OF_INSTALL_BILL
*   en ZFI_FM_BILLING_EXECUTE.
* - X_ERGRD no se informa (usa su valor por defecto, '01' = "Rechnung
*   erstellen"/crear factura) - coincide exactamente con lo que hace
*   REAINV05 para esta variante de pantalla (creación individual de
*   factura, no abschläge/anfordern ni otros motivos).
* - I_BLDAT/I_BUDAT: si no se informan, se usa la fecha actual
*   (SY-DATLO) - replicado manualmente con variables locales, ya que
*   el DEFAULT SY-DATLO de la propia función solo se aplica si el
*   parámetro no se pasa en absoluto, no si se pasa vacío.
*
* MENSAJES DE ERROR: a diferencia de EA00 (ISU_SCHEMA_EXECUTE,
* mensaje genérico AJ 097) y EA20 (ISU_BILL_CANCELLATION, mensaje
* genérico AH 613), el código de ISU_INV_SINGLE_PROCESSING usa la
* macro MAC_MSG_REPEAT (no MAC_MSG_PUTX/MAC_MSG_PUTX_WP) al propagar
* los errores de ISU_INV_TRIG_SELECT_DISTINCT e ISU_INV_ACC_
* PROCESSING - MAC_MSG_REPEAT repite el mensaje ya activo en SY-MSG*
* tal cual, sin sustituirlo por uno genérico de envoltura. Por eso
* esta primera versión usa directamente SY-MSGID/MSGNO/MSGTY/MSGV1-4
* (igual que zfi_fm_invoice_reprint), SIN el mecanismo de lectura del
* log BAL que hizo falta en EA00/EA20. PENDIENTE DE CONFIRMAR EN QA
* que esto es suficiente (si en la práctica sale un mensaje genérico
* en vez del específico, habría que añadir el mismo mecanismo de
* BAL_DB_SEARCH/BAL_DB_LOAD/BAL_LOG_MSG_READ ya probado en los otros
* dos desarrollos).
*
* Si SY-SUBRC = 0 pero no se generó ningún documento de factura
* (ET_OPBEL vacío), se trata igualmente como NOK - replica la lógica
* del propio REAINV05 ("No invoice document was created. Handle this
* status like an error!").
*
* No se hace ROLLBACK WORK explícito en el camino de error: el
* código fuente de ISU_INV_SINGLE_PROCESSING/REAINV05 tampoco lo hace
* (a diferencia de FORM CANCEL_BILLING en EA20, que sí lo hace
* explícitamente). Si se añadiera, habría que capturar SY-SUBRC en una
* variable local ANTES del ROLLBACK WORK (lección aprendida en
* ZFI_FM_BILLING_CANCEL: ROLLBACK WORK resetea SY-SUBRC a 0).
*
* Sí se hace COMMIT WORK explícito en el camino OK, como medida de
* seguridad adicional, aunque XY_PARAM-INV_COMMIT se fuerza a 'X'
* dentro de la propia ISU_INV_SINGLE_PROCESSING (sugiere que el commit
* ya se hace internamente, por cada cuenta procesada).
*
* NO VERIFICADO / PENDIENTE:
* - No probado todavía en QA (ni camino OK ni NOK) - primera versión.
* - Si el mecanismo simple de SY-MSG* es suficiente para recuperar el
*   mensaje específico de negocio, o hace falta el mecanismo de
*   lectura del log BAL (ver nota de MENSAJES DE ERROR arriba).
* - Selección masiva/por rangos (varios socios comerciales/cuentas a
*   la vez), simulación con revisión previa, otros motivos de emisión
*   (X_ERGRD distinto de '01') fuera de alcance.
*----------------------------------------------------------------------*

  DATA: lv_bldat      TYPE bldat,
        lv_budat      TYPE budat_kk,
        lv_handle     TYPE emsg_gen-handle,
        lv_fikey      TYPE fikey_kk,
        ls_invoice_param TYPE isu21_invoice_param,
        lt_opbel      TYPE ttisu_invoice_number_br,
        lv_desc       TYPE string.

  CLEAR: e_result, es_error, et_opbel.

*----------------------------------------------------------------------*
* 1. Validación de parámetros obligatorios: al menos I_PARTNER o
*    I_VKONTO (igual que exige la propia ISU_INV_SINGLE_PROCESSING:
*    MESSAGE e002(fkkinv) si ambos vienen vacíos).
*----------------------------------------------------------------------*
  IF i_partner IS INITIAL AND i_vkonto IS INITIAL.
    e_result             = 'NOK'.
    es_error-code        = '102'.
    es_error-description = 'I_PARTNER o I_VKONTO son obligatorios (al menos uno)'.
    RETURN.
  ENDIF.

*----------------------------------------------------------------------*
* 2. Fechas por defecto: hoy, si no se informan.
*----------------------------------------------------------------------*
  lv_bldat = i_bldat.
  IF lv_bldat IS INITIAL.
    lv_bldat = sy-datlo.
  ENDIF.

  lv_budat = i_budat.
  IF lv_budat IS INITIAL.
    lv_budat = lv_bldat.
  ENDIF.

*----------------------------------------------------------------------*
* 2b. Generar clave de reconciliación (ver cabecera: no se puede dejar
*     vacía, FKK_FIKEY_CHECK la exige incluso sin diálogo). Misma
*     llamada que usa REAINV05 para la propuesta de la pantalla.
*----------------------------------------------------------------------*
  CALL FUNCTION 'FKK_CALL_EVENT_1113'
    EXPORTING
      i_herkf       = 'R4'
      i_applk       = 'R'
    IMPORTING
      e_fikey       = lv_fikey
    EXCEPTIONS
      error_message = 1
      OTHERS        = 2.

  IF sy-subrc <> 0.
    e_result      = 'NOK'.
    es_error-code = |{ sy-subrc }|.
    IF sy-msgid IS NOT INITIAL.
      lv_desc = |Error SAP { sy-msgid } { sy-msgno } (tipo { sy-msgty }): { sy-msgv1 } { sy-msgv2 }|.
      es_error-description = lv_desc.
    ELSE.
      es_error-description = |Error técnico en FKK_CALL_EVENT_1113 (sy-subrc { sy-subrc })|.
    ENDIF.
    RETURN.
  ENDIF.

*----------------------------------------------------------------------*
* 3. Emisión de la factura (equivalente a REAINV05 / EA19, creación
*    individual). XY_HANDLE y X_LOG_OBJECT sin informar (ver
*    cabecera): la propia función los gestiona/genera automáticamente.
*----------------------------------------------------------------------*
  CALL FUNCTION 'ISU_INV_SINGLE_PROCESSING'
    EXPORTING
      x_vkonto       = i_vkonto
      x_partner      = i_partner
      x_bldat        = lv_bldat
      x_budat        = lv_budat
      x_dialog       = space
      x_show_results = space
      x_simulated    = i_simulated
      x_fikey        = lv_fikey
    TABLES
      yt_opbel       = lt_opbel
    CHANGING
      xy_param       = ls_invoice_param
      xy_handle      = lv_handle
    EXCEPTIONS
      iu_error       = 1
      system_error   = 2
      OTHERS         = 3.

  IF sy-subrc <> 0.
    e_result      = 'NOK'.
    es_error-code = |{ sy-subrc }|.
    IF sy-msgid IS NOT INITIAL.
      lv_desc = |Error SAP { sy-msgid } { sy-msgno } (tipo { sy-msgty }): { sy-msgv1 } { sy-msgv2 }|.
      es_error-description = lv_desc.
    ELSE.
      es_error-description = |Error técnico en ISU_INV_SINGLE_PROCESSING (sy-subrc { sy-subrc })|.
    ENDIF.
  ELSEIF lt_opbel[] IS INITIAL.
    e_result             = 'NOK'.
    es_error-code        = '102'.
    es_error-description = 'No se generó ningún documento de factura'.
  ELSE.
*   Resultado OK. Decisión del usuario: en el caso OK no se rellena
*   ES_ERROR (igual que en el resto de desarrollos).
    COMMIT WORK.
    e_result = 'OK'.
    et_opbel = lt_opbel.
  ENDIF.

ENDFUNCTION.
