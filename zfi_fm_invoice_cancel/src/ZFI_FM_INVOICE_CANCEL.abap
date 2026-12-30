FUNCTION zfi_fm_invoice_cancel.
*"----------------------------------------------------------------------
*"*"Interfaz local:
*"  IMPORTING
*"     VALUE(I_OPBEL) TYPE  OPBEL_KK
*"     VALUE(I_AUGBD) TYPE  FKKOP-AUGBD OPTIONAL
*"     VALUE(I_ICREASON) TYPE  ERDK-ICREASON
*"     VALUE(I_ABP_SAVE) TYPE  EINV01-ABP_SAVE OPTIONAL
*"  EXPORTING
*"     VALUE(E_RESULT) TYPE  CHAR3
*"     VALUE(ES_ERROR) TYPE  ZFI_DE_XX_WS_ERROR
*"----------------------------------------------------------------------
* Anular factura en SAP (equivalente a EA13, "Anulación doc.
* facturación y event.doc.cálculo - anulación individual"). Servicio
* RFC para SAP_ATC_0032 (Ola 2). Sin Diseño Funcional - igual que el
* resto de desarrollos de esta ola, se expone la transacción estándar
* tal cual. Decisión del usuario: en el caso OK no se rellena
* ES_ERROR (igual que en el resto de desarrollos).
*
* ALCANCE: EA13 (programa REACAN04, report con pantalla de selección
* clásica - no módulo de diálogo, igual que REAPRIN0/EA60) anula a la
* vez el documento de FACTURA (OPBEL) Y los documentos de CÁLCULO
* (ERCH) que contiene - a diferencia de EA20 (ZFI_FM_BILLING_CANCEL),
* que solo anula un documento de cálculo todavía sin facturar. Esta
* primera versión cubre el caso simple de anular UN documento de
* factura concreto (REACAN04 también permite, vía un popup de
* selección, elegir manualmente qué documentos de cálculo incluir
* dentro de esa factura, o anular documentos "dependientes" cuando hay
* cadenas de correcciones encadenadas - ninguno de los dos casos se
* replica aquí, ver más abajo).
*
* Cadena real localizada leyendo el código fuente de REACAN04 (sin
* depurar, salvo para dos constantes puntuales verificadas con
* breakpoint: CO_HERKF_CAN y CO_CCOUNTER_ONE) y de las FM que llama
* (interfaz y código fuente verificados en SE37):
*
*   1. INITIALIZATION: genera el valor por defecto de FIKEY con
*      CALL FUNCTION 'FKK_CALL_EVENT_1113' (I_HERKF = 'R9', constante
*      CO_HERKF_CAN - distinta de la 'R4' que usa EA19/ZFI_FM_INVOICE_
*      CREATE, I_APPLK = 'R', constante CO_APPLK_ISU) - misma FM que
*      en EA19, replicada igual. Determina BLART (clase de documento)
*      por defecto con CALL FUNCTION 'ISU_DB_TE507_04_SINGLE'
*      (verificado en SE37 contra este sistema: devuelve BLART_CANC =
*      'SE', coincide con lo que se ve en la pantalla de EA13) - si
*      esta llamada falla, REACAN04 simplemente deja BLART en blanco
*      sin cortar el proceso (no es una validación, es solo un valor
*      sugerido) - replicado igual aquí.
*   2. FORM SET_CANC_PARAM (propio de REACAN04, no una FM estándar,
*      código fuente verificado): rellena la estructura ISU21_CANC_
*      PARAM campo a campo a partir de 12 parámetros posicionales -
*      sin lógica oculta, replicado aquí construyendo la estructura
*      directamente. Mapeo real: AUGBD (fecha anulación), CCOUNTER=1
*      (constante CO_CCOUNTER_ONE), EXLOG='X', FIKEY (el generado),
*      RESKY=' ', EINZEL='X' (CO_TRUE), ABP_SAVE (checkbox "Mantener
*      plan cuotas fijas"), BLART (el determinado), RUN_NO=' ',
*      TCODE='EA13' (igual que el real, para que el log/auditoría
*      quede consistente con lo que vería EA13), ICREASON (motivo de
*      anulación - ver más abajo, PROBADO EN QA que NO puede quedar
*      vacío), CORDATE=SY-DATUM (fecha de corrección - solo
*      relevante si hay customizing específico de IVA por fecha de
*      facturación, TE503-STSAM; no se expone como parámetro, se
*      asume el mismo comportamiento que tendría dejarlo con su
*      default en pantalla).
*   3. CALL FUNCTION 'ISU_INV_CHECK_FIKEY_FOR_BW' + CALL FUNCTION
*      'FKK_FIKEY_CHECK' - IMPORTANTE (interfaz completa de FKK_FIKEY_
*      CHECK verificada en SE37, código fuente leído): REACAN04 pasa
*      I_OPEN_ON_REQUEST = 'X', lo que SÍ abre un popup interactivo
*      real (CALL FUNCTION 'POPUP_TO_CONFIRM_STEP') si la clave no
*      existe todavía - inviable para una llamada RFC sin pantalla.
*      Esta función SOLO evita el popup si I_OPEN_ON_REQUEST = space Y
*      (para no caer en el "no existe, salir") I_OPEN_WITHOUT_DIALOG =
*      'X' - exactamente la misma combinación seminterna que ya
*      verificamos funciona en EA19/ISU_INV_SINGLE_PROCESSING. Por eso
*      aquí se pasa deliberadamente I_OPEN_ON_REQUEST = space (no 'X'
*      como REACAN04) + I_OPEN_WITHOUT_DIALOG = 'X' - una diferencia
*      intencionada frente al estándar, necesaria para evitar el
*      popup.
*   4. CALL FUNCTION 'ISU_SELECT_BILL_DOC' (X_OPBEL) - selecciona los
*      documentos de cálculo (ERCH) de esa factura. IMPORTANTE: su
*      parámetro X_DIALOG tiene DEFAULT 'X' (puede abrir un popup/ALV
*      de selección manual de documentos) - REACAN04, en su llamada
*      principal, NO lo pasa explícitamente (usa el default 'X' sin
*      darse cuenta del riesgo, al ejecutarse siempre de forma
*      interactiva en su uso normal). Aquí se pasa explícitamente
*      X_DIALOG = space para evitar cualquier popup - con ello, la
*      función simplemente coge TODOS los documentos de cálculo no
*      revertidos (ERCHC-SPCANC = space) de esa factura, sin preguntar.
*   5. CALL FUNCTION 'ISU_REVERSE_CA_BILL_DOC' (X_OPBEL, X_WRITE_
*      SUCCESS = space -igual que REACAN04-, X_EA13_CALL = 'X') - el
*      motor real que anula ambos documentos (factura + cálculo)
*      juntos. CHANGING XY_CANC_PARAM con NO_ISU2CI_TRANSFER = 'X'
*      (para que no llame internamente a ISU_INV_ISU2CI_TRANSFER_
*      PROMPT - integración CI no replicada en esta primera versión,
*      ver NO VERIFICADO/PENDIENTE). Semántica de error en dos fases
*      (verificada en su código fuente): si falla específicamente con
*      GENERAL_FAULT_BILL (subrc=6), el storno del documento de
*      FACTURA ya quedó confirmado por su cuenta (commit/rollback
*      interno propio), así que hace falta un ROLLBACK WORK explícito
*      para el lado de CÁLCULO que sí falló - replicado igual que
*      REACAN04.
*
* ICREASON (motivo de anulación) - PROBADO EN QA (30/12/2026): dejarlo
* vacío NO es válido en este sistema - no hay fila en la tabla de
* motivos (TE272/V_TE272_INV) para motivo vacío. El error no se ve
* limpio: salta DESPUÉS de que la anulación real ya se ha hecho (se
* comprobó en SE16N, ERDK/ERCHC: la factura Y los documentos de
* cálculo quedan anulados correctamente, con el mismo número y fecha
* de anulación) - algo posterior (probablemente construir un texto a
* partir del motivo para un mensaje/log) revienta en bruto al no
* encontrar la fila. REACAN04 tiene su propia validación en pantalla
* (AT SELECTION-SCREEN: SELECT SINGLE * FROM v_te272_inv WHERE
* bcreason = icreason, MESSAGE e305 si no existe) que TAMBIÉN
* rechazaría un motivo vacío en este sistema - solo que de forma
* controlada, ANTES de llamar a nada. Decisión del usuario: I_ICREASON
* pasa a ser OBLIGATORIO (no hay valor por defecto razonable que
* podamos elegir nosotros sin indicación de Diego) - se replica la
* misma validación de REACAN04 contra V_TE272_INV antes de llamar a
* cualquier FM, para devolver un NOK limpio en vez de dejar que
* reviente en bruto. Motivos válidos en este sistema (SE16N, tabla
* TE272): '00' Reclamación Cliente, '01' Cálculo erróneo, '02'
* Facturación errónea, '03' Instalación Desconectada, '04' Tarifa
* incorrecta.
*
* CONVERSIÓN DE TIPOS (confirmado en SE11, 22/12/2026): ISU_SELECT_
* BILL_DOC devuelve YT_BELNR tipado STRUC_BELNR (campo BELNR), pero
* ISU_REVERSE_CA_BILL_DOC espera XT_BELNR tipado INV_OPBEL (campo
* OPBEL) - mismo CHAR12 pero campos con nombre distinto, igual que
* RFGEN-HEADER/ISUACCADDRDATA en zfi_fm_invoice_reprint. Se convierte
* explícitamente campo a campo (ver paso 6b), no se reutiliza la
* misma tabla para las dos llamadas.
*
* MENSAJES DE ERROR: ni ISU_SELECT_BILL_DOC ni ISU_REVERSE_CA_BILL_DOC
* (código fuente verificado) usan un mensaje genérico de envoltura
* (MAC_MSG_PUTX/MAC_MSG_PUTX_WP) - usan MAC_MSG_REPEAT/MAC_MSG_OTHERS,
* igual familia que ISU_INV_SINGLE_PROCESSING (EA19). PROBADO EN QA que
* SY-MSG* no basta de todas formas - ver el apartado "LOG DE
* APLICACIÓN" justo abajo: sin log BAL abierto, ciertos errores
* escapan en bruto en vez de ser una excepción capturable.
*
* LOG DE APLICACIÓN (BAL) - PROBADO EN QA (30/12/2026) que hace falta:
* sin un log abierto, un error real (motivo de anulación sin fila en
* TE272, ver arriba - pero podría ser cualquier otro MAC_MSG_* interno
* de ISU_REVERSE_CA_BILL_DOC_1, código no visto) escapa en bruto como
* un MESSAGE sin capturar (ayuda F1 tipo "Performance Assistant"),
* interrumpiendo la ejecución en vez de devolver un NOK limpio -
* aunque el trabajo real ya se hubiera completado correctamente
* (verificado en ERDK/ERCHC). REACAN04 SÍ abre un log de este tipo él
* mismo en su INITIALIZATION (PERFORM protocol_init USING g_handle
* co_msg_appl_log_in ' ' g_error_flag) - constante CO_MSG_APPL_LOG_IN
* verificada con breakpoint: objeto 'IU21'. Replicado aquí con
* MSG_OPEN (objeto 'IU21', número externo = GUID propio vía
* GUID_CREATE, X_NO_DIALOG='X'), abierto ANTES de cualquier llamada
* real (igual orden que REACAN04), cerrado en todos los caminos de
* salida. Mismo mecanismo de recuperación de mensaje específico que
* EA00/EA20 (guardar+cerrar ANTES de leer - BAL_DB_SEARCH/BAL_DB_LOAD
* leen de BD, no de memoria) aplicado a los dos pasos de riesgo
* (ISU_SELECT_BILL_DOC, ISU_REVERSE_CA_BILL_DOC); los pasos de FIKEY
* (ISU_INV_CHECK_FIKEY_FOR_BW, FKK_FIKEY_CHECK, FKK_CALL_EVENT_1113)
* usan excepciones RAISE explícitas, no MAC_MSG_*, así que ahí basta
* con cerrar el log y usar SY-MSG* directo.
*
* NO VERIFICADO / PENDIENTE:
* - No probado todavía en QA (ni camino OK ni NOK) - primera versión.
* - Integración CI (ISU_INV_ISU2CI_TRANSFER_PROMPT) deliberadamente
*   deshabilitada (NO_ISU2CI_TRANSFER = 'X') - no replicada, impacto
*   no evaluado.
* - Selección manual de documentos de cálculo dentro de la factura
*   (popup real de EA13) y anulación de documentos "dependientes"
*   (cadenas de correcciones, FORM EVENT_R502 dentro de ISU_REVERSE_
*   CA_BILL_DOC) fuera de alcance - se asume el caso simple de una
*   factura con sus propios documentos de cálculo, sin cadenas.
* - CORDATE (fecha de corrección) no se expone como parámetro, se usa
*   SY-DATUM siempre - no verificado si haría falta en un sistema con
*   el customizing TE503-STSAM activo.
* - Autorización RFC del usuario técnico sobre el documento/contrato -
*   no verificado.
*----------------------------------------------------------------------*

  DATA: lv_fikey         TYPE fikey_kk,
        lv_augbd         TYPE fkkop-augbd,
        ls_te507_04      TYPE te507_04,
*       CONFIRMADO EN SE11 (22/12/2026): STRUC_BELNR tiene el campo
*       BELNR (CHAR12), NO OPBEL - distinto de INV_OPBEL (campo
*       OPBEL, mismo CHAR12). Mismo tipo de situación que RFGEN-HEADER
*       /ISUACCADDRDATA en zfi_fm_invoice_reprint: mismo tamaño de
*       memoria, pero NO es seguro asumir que un MOVE/reutilización
*       directa entre ellos sea correcto solo por eso - se usan dos
*       tablas distintas y se convierte explícitamente campo a campo.
        lt_belnr         TYPE STANDARD TABLE OF struc_belnr,
        ls_belnr         TYPE struc_belnr,
        lt_opbel_canc    TYPE STANDARD TABLE OF inv_opbel,
        ls_opbel_canc    TYPE inv_opbel,
        lt_st_opbel      TYPE e_printdoc_tab,
        ls_canc_param    TYPE isu21_canc_param,
        ls_te272_inv     TYPE v_te272_inv,
        lv_desc          TYPE string,
*       Log de aplicación (BAL) - ver cabecera, mismo mecanismo que
*       EA00/EA20 (objeto 'IU21' en vez de 'IU00'/'IU02').
        lv_msg_handle    TYPE emsg_gen-handle,
        ls_msg_parm      TYPE eemsg_parm_open,
        lv_extnumber     TYPE emma_bpguid_c,
        lv_log_changed   TYPE regen-kennzx,
        lv_log_closed    TYPE c LENGTH 1,
        ls_log_filter    TYPE bal_s_lfil,
        ls_obj_range     LIKE LINE OF ls_log_filter-object,
        ls_ext_range     LIKE LINE OF ls_log_filter-extnumber,
        lt_log_header    TYPE balhdr_t,
        lt_bal_loghandle TYPE bal_t_logh,
        lt_bal_msghandle TYPE bal_t_msgh,
        lt_bal_msgh_sort TYPE STANDARD TABLE OF balmsghndl,
        ls_bal_msghandle TYPE balmsghndl,
        ls_bal_msg       TYPE bal_s_msg,
        lv_bal_msg_text  TYPE c LENGTH 200,
        lv_fb_msgid      TYPE sy-msgid,
        lv_fb_msgno      TYPE sy-msgno,
        lv_fb_msgty      TYPE sy-msgty,
        lv_fb_msgv1      TYPE sy-msgv1,
        lv_fb_msgv2      TYPE sy-msgv2,
        lv_subrc         TYPE sy-subrc.

  CLEAR: e_result, es_error.

*----------------------------------------------------------------------*
* 1. Validación de parámetros obligatorios
*----------------------------------------------------------------------*
  IF i_opbel IS INITIAL.
    e_result             = 'NOK'.
    es_error-code        = '102'.
    es_error-description = 'I_OPBEL es obligatorio'.
    RETURN.
  ENDIF.

  IF i_icreason IS INITIAL.
    e_result             = 'NOK'.
    es_error-code        = '102'.
    es_error-description = 'I_ICREASON es obligatorio'.
    RETURN.
  ENDIF.

*----------------------------------------------------------------------*
* 1b. Validar que el motivo de anulación existe (ver cabecera: replica
*     la validación AT SELECTION-SCREEN de REACAN04 - probado en QA
*     que un motivo sin fila en esta tabla revienta en bruto más
*     adelante, en vez de dar un NOK limpio).
*----------------------------------------------------------------------*
  SELECT SINGLE * FROM v_te272_inv INTO ls_te272_inv WHERE bcreason = i_icreason.
  IF sy-subrc <> 0.
    e_result             = 'NOK'.
    es_error-code        = '102'.
    es_error-description = |Motivo de anulación { i_icreason } no válido|.
    RETURN.
  ENDIF.

  lv_augbd = i_augbd.
  IF lv_augbd IS INITIAL.
    lv_augbd = sy-datlo.
  ENDIF.

*----------------------------------------------------------------------*
* 1c. Abrir el log de aplicación (BAL), igual que REACAN04 en su propia
*     INITIALIZATION (ver cabecera) - imprescindible para que los
*     errores de las llamadas siguientes sean una excepción capturable
*     en vez de un MESSAGE en bruto.
*----------------------------------------------------------------------*
  CALL FUNCTION 'GUID_CREATE'
    IMPORTING
      ev_guid_32 = lv_extnumber.

  CLEAR ls_msg_parm.
  ls_msg_parm-appl_log  = 'IU21'.
  ls_msg_parm-extnumber = lv_extnumber.

  CALL FUNCTION 'MSG_OPEN'
    EXPORTING
      x_no_dialog  = gc_true
      x_log        = gc_true
    IMPORTING
      y_msg_handle = lv_msg_handle
    CHANGING
      xy_parm      = ls_msg_parm
    EXCEPTIONS
      failed       = 1
      subs_invalid = 2
      log_invalid  = 3
      OTHERS       = 4.

  IF sy-subrc <> 0.
    e_result             = 'NOK'.
    es_error-code        = |{ sy-subrc }|.
    IF sy-msgid IS NOT INITIAL.
      es_error-description = |Error SAP { sy-msgid } { sy-msgno } (tipo { sy-msgty })|.
    ELSE.
      es_error-description = |Error técnico en MSG_OPEN (sy-subrc { sy-subrc })|.
    ENDIF.
    RETURN.
  ENDIF.

*----------------------------------------------------------------------*
* 2. Clase de documento por defecto (ver cabecera: si falla, se deja
*    en blanco sin cortar el proceso, igual que REACAN04).
*----------------------------------------------------------------------*
  CALL FUNCTION 'ISU_DB_TE507_04_SINGLE'
    IMPORTING
      y_te507_04   = ls_te507_04
    EXCEPTIONS
      not_found    = 1
      system_error = 2
      OTHERS       = 3.

*----------------------------------------------------------------------*
* 3. Generar clave de reconciliación (misma llamada que en EA19, con
*    el origen 'R9' de anulación en vez de 'R4').
*----------------------------------------------------------------------*
  CALL FUNCTION 'FKK_CALL_EVENT_1113'
    EXPORTING
      i_herkf       = 'R9'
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

    CALL FUNCTION 'MSG_PREPARE_CLOSE'
      EXPORTING
        x_msg_handle   = lv_msg_handle
      IMPORTING
        y_changed      = lv_log_changed
      EXCEPTIONS
        not_found      = 1
        handle_invalid = 2
        OTHERS         = 3.

    IF lv_log_changed IS NOT INITIAL.
      CALL FUNCTION 'MSG_ACTION'
        EXPORTING
          x_msg_handle         = lv_msg_handle
          x_action             = '017S'
        EXCEPTIONS
          action_not_supported = 1
          handle_invalid       = 2
          not_found            = 3
          OTHERS               = 4.
      COMMIT WORK.
    ENDIF.

    CALL FUNCTION 'MSG_CLOSE'
      EXPORTING
        x_msg_handle   = lv_msg_handle
      EXCEPTIONS
        not_found      = 1
        handle_invalid = 2
        OTHERS         = 3.

    lv_log_closed = gc_true.
    RETURN.
  ENDIF.

*----------------------------------------------------------------------*
* 4. Construcción de ISU21_CANC_PARAM (equivalente a FORM
*    SET_CANC_PARAM de REACAN04).
*----------------------------------------------------------------------*
  CLEAR ls_canc_param.
  ls_canc_param-augbd    = lv_augbd.
  ls_canc_param-ccounter = 1.
  ls_canc_param-exlog    = gc_true.
  ls_canc_param-fikey    = lv_fikey.
  ls_canc_param-resky    = space.
  ls_canc_param-einzel   = gc_true.
  ls_canc_param-abp_save = i_abp_save.
  ls_canc_param-blart    = ls_te507_04-blart_canc.
  ls_canc_param-run_no   = space.
  ls_canc_param-tcode    = 'EA13'.
  ls_canc_param-icreason = i_icreason.
  ls_canc_param-cordate  = sy-datum.
  ls_canc_param-no_isu2ci_transfer = gc_true.

*----------------------------------------------------------------------*
* 5. Comprobar/abrir la clave de reconciliación. X_NO_DIALOG real: ver
*    cabecera - I_OPEN_ON_REQUEST = space (no 'X' como REACAN04) +
*    I_OPEN_WITHOUT_DIALOG = 'X' para no abrir ningún popup.
*----------------------------------------------------------------------*
  CALL FUNCTION 'ISU_INV_CHECK_FIKEY_FOR_BW'
    EXPORTING
      x_fikey             = ls_canc_param-fikey
    EXCEPTIONS
      fikey_in_bw_trigger = 1
      OTHERS              = 2.

  IF sy-subrc <> 0.
    e_result      = 'NOK'.
    es_error-code = |{ sy-subrc }|.
    IF sy-msgid IS NOT INITIAL.
      lv_desc = |Error SAP { sy-msgid } { sy-msgno } (tipo { sy-msgty }): { sy-msgv1 } { sy-msgv2 }|.
      es_error-description = lv_desc.
    ELSE.
      es_error-description = |Error técnico en ISU_INV_CHECK_FIKEY_FOR_BW (sy-subrc { sy-subrc })|.
    ENDIF.

    CALL FUNCTION 'MSG_PREPARE_CLOSE'
      EXPORTING
        x_msg_handle   = lv_msg_handle
      IMPORTING
        y_changed      = lv_log_changed
      EXCEPTIONS
        not_found      = 1
        handle_invalid = 2
        OTHERS         = 3.

    IF lv_log_changed IS NOT INITIAL.
      CALL FUNCTION 'MSG_ACTION'
        EXPORTING
          x_msg_handle         = lv_msg_handle
          x_action             = '017S'
        EXCEPTIONS
          action_not_supported = 1
          handle_invalid       = 2
          not_found            = 3
          OTHERS               = 4.
      COMMIT WORK.
    ENDIF.

    CALL FUNCTION 'MSG_CLOSE'
      EXPORTING
        x_msg_handle   = lv_msg_handle
      EXCEPTIONS
        not_found      = 1
        handle_invalid = 2
        OTHERS         = 3.

    lv_log_closed = gc_true.
    RETURN.
  ENDIF.

  CALL FUNCTION 'FKK_FIKEY_CHECK'
    EXPORTING
      i_fikey               = ls_canc_param-fikey
      i_open_on_request     = space
      i_open_without_dialog = gc_true
    EXCEPTIONS
      non_existing          = 1
      OTHERS                = 2.

  IF sy-subrc <> 0.
    e_result      = 'NOK'.
    es_error-code = |{ sy-subrc }|.
    IF sy-msgid IS NOT INITIAL.
      lv_desc = |Error SAP { sy-msgid } { sy-msgno } (tipo { sy-msgty }): { sy-msgv1 } { sy-msgv2 }|.
      es_error-description = lv_desc.
    ELSE.
      es_error-description = |Error técnico en FKK_FIKEY_CHECK (sy-subrc { sy-subrc })|.
    ENDIF.

    CALL FUNCTION 'MSG_PREPARE_CLOSE'
      EXPORTING
        x_msg_handle   = lv_msg_handle
      IMPORTING
        y_changed      = lv_log_changed
      EXCEPTIONS
        not_found      = 1
        handle_invalid = 2
        OTHERS         = 3.

    IF lv_log_changed IS NOT INITIAL.
      CALL FUNCTION 'MSG_ACTION'
        EXPORTING
          x_msg_handle         = lv_msg_handle
          x_action             = '017S'
        EXCEPTIONS
          action_not_supported = 1
          handle_invalid       = 2
          not_found            = 3
          OTHERS               = 4.
      COMMIT WORK.
    ENDIF.

    CALL FUNCTION 'MSG_CLOSE'
      EXPORTING
        x_msg_handle   = lv_msg_handle
      EXCEPTIONS
        not_found      = 1
        handle_invalid = 2
        OTHERS         = 3.

    lv_log_closed = gc_true.
    RETURN.
  ENDIF.

  COMMIT WORK.

*----------------------------------------------------------------------*
* 6. Selección de los documentos de cálculo de la factura. X_DIALOG =
*    space explícito (ver cabecera): REACAN04 no lo pasa y usa el
*    default 'X', que abriría un popup de selección manual.
*----------------------------------------------------------------------*
  CALL FUNCTION 'ISU_SELECT_BILL_DOC'
    EXPORTING
      x_opbel             = i_opbel
      x_dialog            = space
    TABLES
      yt_belnr            = lt_belnr
    EXCEPTIONS
      ca_doc_not_found    = 1
      bill_doc_not_found  = 2
      print_doc_not_found = 3
      cancelled           = 4
      general_fault       = 5
      OTHERS              = 6.

  IF sy-subrc <> 0.
*   Capturar YA sy-subrc y SY-MSG* en variables locales, ANTES de
*   tocar nada más (las llamadas siguientes para guardar/leer el log
*   pueden pisar SY-MSG*) - mismo mecanismo que EA00/EA20.
    lv_subrc    = sy-subrc.
    lv_fb_msgid = sy-msgid.
    lv_fb_msgno = sy-msgno.
    lv_fb_msgty = sy-msgty.
    lv_fb_msgv1 = sy-msgv1.
    lv_fb_msgv2 = sy-msgv2.

    e_result      = 'NOK'.
    es_error-code = |{ lv_subrc }|.

*   Guardar y cerrar el log YA (BAL_DB_SEARCH/BAL_DB_LOAD leen de BD,
*   no del buffer en memoria) para poder leer a continuación el
*   mensaje específico real, si lo hay.
    CALL FUNCTION 'MSG_PREPARE_CLOSE'
      EXPORTING
        x_msg_handle   = lv_msg_handle
      IMPORTING
        y_changed      = lv_log_changed
      EXCEPTIONS
        not_found      = 1
        handle_invalid = 2
        OTHERS         = 3.

    IF lv_log_changed IS NOT INITIAL.
      CALL FUNCTION 'MSG_ACTION'
        EXPORTING
          x_msg_handle         = lv_msg_handle
          x_action             = '017S'
        EXCEPTIONS
          action_not_supported = 1
          handle_invalid       = 2
          not_found            = 3
          OTHERS               = 4.
      COMMIT WORK.
    ENDIF.

    CALL FUNCTION 'MSG_CLOSE'
      EXPORTING
        x_msg_handle   = lv_msg_handle
      EXCEPTIONS
        not_found      = 1
        handle_invalid = 2
        OTHERS         = 3.

    lv_log_closed = gc_true.

*   Buscar el mensaje específico real en el log 'IU21' (número externo
*   = nuestro GUID), ya guardado en BD. Primer mensaje tipo A/E con
*   texto no vacío.
    CLEAR: lv_bal_msg_text, ls_log_filter.
    ls_obj_range-sign   = 'I'.
    ls_obj_range-option = 'EQ'.
    ls_obj_range-low    = 'IU21'.
    APPEND ls_obj_range TO ls_log_filter-object.

    ls_ext_range-sign   = 'I'.
    ls_ext_range-option = 'EQ'.
    ls_ext_range-low    = lv_extnumber.
    APPEND ls_ext_range TO ls_log_filter-extnumber.

    CALL FUNCTION 'BAL_DB_SEARCH'
      EXPORTING
        i_s_log_filter     = ls_log_filter
      IMPORTING
        e_t_log_header     = lt_log_header
      EXCEPTIONS
        log_not_found      = 1
        no_filter_criteria = 2
        OTHERS             = 3.

    IF sy-subrc = 0.
      CALL FUNCTION 'BAL_DB_LOAD'
        EXPORTING
          i_t_log_header     = lt_log_header
        IMPORTING
          e_t_log_handle     = lt_bal_loghandle
          e_t_msg_handle     = lt_bal_msghandle
        EXCEPTIONS
          no_logs_specified  = 1
          log_not_found      = 2
          log_already_loaded = 3
          OTHERS             = 4.

      IF sy-subrc = 0.
        lt_bal_msgh_sort = lt_bal_msghandle.
        SORT lt_bal_msgh_sort BY msgnumber ASCENDING.
        LOOP AT lt_bal_msgh_sort INTO ls_bal_msghandle.
          CLEAR: ls_bal_msg, lv_bal_msg_text.
          CALL FUNCTION 'BAL_LOG_MSG_READ'
            EXPORTING
              i_s_msg_handle = ls_bal_msghandle
            IMPORTING
              e_s_msg        = ls_bal_msg
              e_txt_msg      = lv_bal_msg_text
            EXCEPTIONS
              log_not_found = 1
              msg_not_found = 2
              OTHERS        = 3.
          IF sy-subrc = 0
             AND ( ls_bal_msg-msgty = 'A' OR ls_bal_msg-msgty = 'E' )
             AND lv_bal_msg_text IS NOT INITIAL.
            EXIT.
          ENDIF.
          CLEAR lv_bal_msg_text.
        ENDLOOP.
      ENDIF.
    ENDIF.

    IF lv_bal_msg_text IS NOT INITIAL.
      es_error-description = lv_bal_msg_text.
    ELSEIF lv_fb_msgid IS NOT INITIAL.
      lv_desc = |Error SAP { lv_fb_msgid } { lv_fb_msgno } (tipo { lv_fb_msgty }): { lv_fb_msgv1 } { lv_fb_msgv2 }|.
      es_error-description = lv_desc.
    ELSE.
      es_error-description = |Error técnico en ISU_SELECT_BILL_DOC (sy-subrc { lv_subrc })|.
    ENDIF.
    RETURN.
  ENDIF.

*----------------------------------------------------------------------*
* 6b. Conversión de STRUC_BELNR (BELNR) a INV_OPBEL (OPBEL) - ver nota
*     en la declaración de datos: no son el mismo tipo, aunque ambos
*     sean CHAR12.
*----------------------------------------------------------------------*
  LOOP AT lt_belnr INTO ls_belnr.
    CLEAR ls_opbel_canc.
    ls_opbel_canc-opbel = ls_belnr-belnr.
    APPEND ls_opbel_canc TO lt_opbel_canc.
  ENDLOOP.

*----------------------------------------------------------------------*
* 7. Anulación real de la factura y de los documentos de cálculo
*    asociados (equivalente al núcleo de REACAN04).
*----------------------------------------------------------------------*
  CALL FUNCTION 'ISU_REVERSE_CA_BILL_DOC'
    EXPORTING
      x_opbel            = i_opbel
      x_write_success    = space
      x_ea13_call        = gc_true
    IMPORTING
      yt_st_opbel        = lt_st_opbel
    TABLES
      xt_belnr           = lt_opbel_canc
    CHANGING
      xy_canc_param      = ls_canc_param
    EXCEPTIONS
      ca_doc_not_found   = 1
      bill_doc_not_found = 2
      general_fault      = 3
      foreign_lock       = 4
      general_fault_inv  = 5
      general_fault_bill = 6
      OTHERS             = 7.

  IF sy-subrc <> 0.
*   Capturar YA sy-subrc y SY-MSG* en variables locales, ANTES del
*   ROLLBACK WORK condicional (que resetea SY-SUBRC a 0 como efecto
*   colateral, bug ya conocido de zfi_fm_billing_cancel) y antes de
*   tocar nada más para guardar/leer el log.
    lv_subrc    = sy-subrc.
    lv_fb_msgid = sy-msgid.
    lv_fb_msgno = sy-msgno.
    lv_fb_msgty = sy-msgty.
    lv_fb_msgv1 = sy-msgv1.
    lv_fb_msgv2 = sy-msgv2.

*   GENERAL_FAULT_BILL (6): el storno de la FACTURA ya quedó
*   confirmado por su cuenta (commit/rollback interno propio) - solo
*   hace falta deshacer el lado de CÁLCULO que falló. Replica
*   exactamente el comentario/lógica de REACAN04.
    IF lv_subrc = 6.
      ROLLBACK WORK.
    ENDIF.

    e_result      = 'NOK'.
    es_error-code = |{ lv_subrc }|.

*   Guardar y cerrar el log YA (BAL_DB_SEARCH/BAL_DB_LOAD leen de BD,
*   no del buffer en memoria) para poder leer a continuación el
*   mensaje específico real, si lo hay - mismo mecanismo que en
*   ISU_SELECT_BILL_DOC (paso 6) y que EA00/EA20.
    CALL FUNCTION 'MSG_PREPARE_CLOSE'
      EXPORTING
        x_msg_handle   = lv_msg_handle
      IMPORTING
        y_changed      = lv_log_changed
      EXCEPTIONS
        not_found      = 1
        handle_invalid = 2
        OTHERS         = 3.

    IF lv_log_changed IS NOT INITIAL.
      CALL FUNCTION 'MSG_ACTION'
        EXPORTING
          x_msg_handle         = lv_msg_handle
          x_action             = '017S'
        EXCEPTIONS
          action_not_supported = 1
          handle_invalid       = 2
          not_found            = 3
          OTHERS               = 4.
      COMMIT WORK.
    ENDIF.

    CALL FUNCTION 'MSG_CLOSE'
      EXPORTING
        x_msg_handle   = lv_msg_handle
      EXCEPTIONS
        not_found      = 1
        handle_invalid = 2
        OTHERS         = 3.

    lv_log_closed = gc_true.

*   Buscar el mensaje específico real en el log 'IU21' (número externo
*   = nuestro GUID), ya guardado en BD. Primer mensaje tipo A/E con
*   texto no vacío.
    CLEAR: lv_bal_msg_text, ls_log_filter.
    ls_obj_range-sign   = 'I'.
    ls_obj_range-option = 'EQ'.
    ls_obj_range-low    = 'IU21'.
    APPEND ls_obj_range TO ls_log_filter-object.

    ls_ext_range-sign   = 'I'.
    ls_ext_range-option = 'EQ'.
    ls_ext_range-low    = lv_extnumber.
    APPEND ls_ext_range TO ls_log_filter-extnumber.

    CALL FUNCTION 'BAL_DB_SEARCH'
      EXPORTING
        i_s_log_filter     = ls_log_filter
      IMPORTING
        e_t_log_header     = lt_log_header
      EXCEPTIONS
        log_not_found      = 1
        no_filter_criteria = 2
        OTHERS             = 3.

    IF sy-subrc = 0.
      CALL FUNCTION 'BAL_DB_LOAD'
        EXPORTING
          i_t_log_header     = lt_log_header
        IMPORTING
          e_t_log_handle     = lt_bal_loghandle
          e_t_msg_handle     = lt_bal_msghandle
        EXCEPTIONS
          no_logs_specified  = 1
          log_not_found      = 2
          log_already_loaded = 3
          OTHERS             = 4.

      IF sy-subrc = 0.
        lt_bal_msgh_sort = lt_bal_msghandle.
        SORT lt_bal_msgh_sort BY msgnumber ASCENDING.
        LOOP AT lt_bal_msgh_sort INTO ls_bal_msghandle.
          CLEAR: ls_bal_msg, lv_bal_msg_text.
          CALL FUNCTION 'BAL_LOG_MSG_READ'
            EXPORTING
              i_s_msg_handle = ls_bal_msghandle
            IMPORTING
              e_s_msg        = ls_bal_msg
              e_txt_msg      = lv_bal_msg_text
            EXCEPTIONS
              log_not_found = 1
              msg_not_found = 2
              OTHERS        = 3.
          IF sy-subrc = 0
             AND ( ls_bal_msg-msgty = 'A' OR ls_bal_msg-msgty = 'E' )
             AND lv_bal_msg_text IS NOT INITIAL.
            EXIT.
          ENDIF.
          CLEAR lv_bal_msg_text.
        ENDLOOP.
      ENDIF.
    ENDIF.

    IF lv_bal_msg_text IS NOT INITIAL.
      es_error-description = lv_bal_msg_text.
    ELSEIF lv_fb_msgid IS NOT INITIAL.
      lv_desc = |Error SAP { lv_fb_msgid } { lv_fb_msgno } (tipo { lv_fb_msgty }): { lv_fb_msgv1 } { lv_fb_msgv2 }|.
      es_error-description = lv_desc.
    ELSE.
      es_error-description = |Error técnico en ISU_REVERSE_CA_BILL_DOC (sy-subrc { lv_subrc })|.
    ENDIF.
    RETURN.
  ENDIF.

*----------------------------------------------------------------------*
* 8. Resultado OK. Decisión del usuario: en el caso OK no se rellena
*    ES_ERROR (igual que en el resto de desarrollos).
*----------------------------------------------------------------------*
  COMMIT WORK.
  e_result = 'OK'.

*----------------------------------------------------------------------*
* 9. Cerrar el log de aplicación, pase lo que pase. En el camino NOK
*    el guardado/cierre ya se hizo más arriba (antes de leerlo), así
*    que aquí solo falta para el camino OK.
*----------------------------------------------------------------------*
  IF lv_log_closed IS INITIAL.
    CALL FUNCTION 'MSG_PREPARE_CLOSE'
      EXPORTING
        x_msg_handle   = lv_msg_handle
      IMPORTING
        y_changed      = lv_log_changed
      EXCEPTIONS
        not_found      = 1
        handle_invalid = 2
        OTHERS         = 3.

    IF lv_log_changed IS NOT INITIAL.
      CALL FUNCTION 'MSG_ACTION'
        EXPORTING
          x_msg_handle         = lv_msg_handle
          x_action             = '017S'
        EXCEPTIONS
          action_not_supported = 1
          handle_invalid       = 2
          not_found            = 3
          OTHERS               = 4.
    ENDIF.

    CALL FUNCTION 'MSG_CLOSE'
      EXPORTING
        x_msg_handle   = lv_msg_handle
      EXCEPTIONS
        not_found      = 1
        handle_invalid = 2
        OTHERS         = 3.
  ENDIF.

ENDFUNCTION.
