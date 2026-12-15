FUNCTION zfi_fm_billing_cancel.
*"----------------------------------------------------------------------
*"*"Interfaz local:
*"  IMPORTING
*"     VALUE(I_BELNR) TYPE  ERCH-BELNR
*"  EXPORTING
*"     VALUE(E_RESULT) TYPE  CHAR3
*"     VALUE(ES_ERROR) TYPE  ZFI_DE_XX_WS_ERROR
*"----------------------------------------------------------------------
* Anular cálculo/factura en SAP (equivalente a EA20, anulación de un
* documento concreto). Servicio RFC para SAP_ATC_0031 (Ola 2). Sin
* Diseño Funcional - igual que el resto de desarrollos de esta ola, se
* expone la transacción estándar tal cual. Decisión del usuario: en el
* caso OK no se rellena ES_ERROR (igual que en los otros desarrollos).
*
* ALCANCE (decisión del usuario, 15/12/2026): EA20 (programa SAPLEA02,
* MODULE PAI_100 -> FORM CANCEL_BILLING) tiene dos caminos según el
* radio-button de la pantalla: EBISID-SINGLEBELNRRAD (anular UN
* documento concreto) o EBISID-WHOLERUNRAD (anular TODOS los
* documentos de una tanda de facturación completa). Esta primera
* versión cubre SOLO el camino de un documento concreto.
*
* Cadena real localizada leyendo el código fuente de FORM
* CANCEL_BILLING (SAPLEA02) y de ISU_BILL_CANCELLATION (interfaz y
* código fuente verificados en SE37):
*
*   1. FORM CANCEL_BILLING, camino EBISID-SINGLEBELNRRAD: antes de
*      llamar al motor, genera un número externo para el log de
*      aplicación (GUID_CREATE, tipo EMMA_BPGUID_C) y abre el log
*      (MSG_OPEN, objeto 'IU02' - distinto del 'IU00' de EA00, es el
*      log de aplicación propio de anulaciones), con X_NO_DIALOG (que
*      el estándar no usa, por ser interactivo, pero aquí hace falta
*      para no necesitar confirmación manual).
*   2. Llama a ISU_BILL_CANCELLATION con X_BELNR = EBISID-STORNOBELNR.
*      El resto de parámetros opcionales se dejan todos sin informar,
*      igual que hace el propio CANCEL_BILLING (toman sus valores por
*      defecto: X_F_MDUSKP/X_MDUSREQSEND/X_SINGLE = 'X', resto vacío).
*      X_KPILOGHANDLE tampoco se informa (CANCEL_BILLING declara la
*      variable LOG_HANDLE pero nunca la rellena antes de pasarla):
*      verificado en el código fuente de ISU_BILL_CANCELLATION que, si
*      se deja en blanco, la propia función arranca y cierra su propio
*      proceso KPI internamente (PERFORM START_KPI_PROCESS /
*      END_KPI_PROCESS) - no hace falta gestionar nosotros ningún
*      handle de KPI aquí, a diferencia de ISU_ALL_TRIGG_OF_INSTALL_
*      BILL en ZFI_FM_BILLING_EXECUTE.
*   3. Si OK: COMMIT WORK (igual que CANCEL_BILLING - la función no
*      hace su propio commit internamente, lo delega al llamador).
*   4. Si error (GENERAL_FAULT/SYSTEM_ERROR/NOT_QUALIFIED/
*      FOREIGN_LOCK): ROLLBACK WORK (igual que CANCEL_BILLING). Las
*      excepciones se lanzan con RAISE explícito dentro de
*      ISU_BILL_CANCELLATION (no un MESSAGE TYPE A crudo como el caso
*      de los 31 días de EA00), así que no se espera un SYSTEM_FAILURE
*      por esta vía - pero justo antes de relanzar la excepción,
*      ISU_BILL_CANCELLATION escribe un mensaje genérico de envoltura
*      (AH 613, "Storno con error, Beleg &1") en el log 'IU02' que
*      machaca SY-MSGID/MSGNO, igual que pasaba con AJ 097 en EA00.
*      Mismo mecanismo de recuperación ya validado en QA para
*      ZFI_FM_BILLING_EXECUTE: guardar y cerrar el log (MSG_PREPARE_
*      CLOSE + MSG_ACTION + COMMIT WORK + MSG_CLOSE) justo después de
*      capturar el respaldo SY-MSG*, y leerlo (BAL_DB_SEARCH +
*      BAL_DB_LOAD + BAL_LOG_MSG_READ) para recuperar el mensaje
*      específico real, con el genérico (enriquecido con SY-MSGV1/
*      MSGV2) como respaldo si la lectura no trae nada útil.
*
* NO VERIFICADO / PENDIENTE:
* - No probado todavía en QA (ni camino OK ni NOK) - primera versión,
*   pendiente de activar y probar vía destino RFC real.
* - Autorización RFC del usuario técnico sobre el documento/contrato -
*   no verificado con un caso real que fuerce autorización
*   insuficiente.
* - Anulación de tanda completa (EBISID-WHOLERUNRAD) fuera de alcance,
*   pendiente de que Diego confirme si hace falta.
*----------------------------------------------------------------------*

  DATA: lv_msg_handle    TYPE emsg_gen-handle,
        ls_msg_parm      TYPE eemsg_parm_open,
        lv_extnumber     TYPE emma_bpguid_c,
        lv_log_changed   TYPE regen-kennzx,
        lv_log_closed    TYPE c LENGTH 1,
        lv_desc          TYPE string,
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
  IF i_belnr IS INITIAL.
    e_result             = 'NOK'.
    es_error-code        = '102'.
    es_error-description = 'I_BELNR es obligatorio'.
    RETURN.
  ENDIF.

*----------------------------------------------------------------------*
* 2. Abrir el log de aplicación (BAL) de anulaciones, igual que hace
*    FORM CANCEL_BILLING antes de llamar a ISU_BILL_CANCELLATION.
*    X_NO_DIALOG = 'X' para que no haga falta ninguna confirmación
*    manual (llamada RFC sin pantalla).
*----------------------------------------------------------------------*
  CALL FUNCTION 'GUID_CREATE'
    IMPORTING
      ev_guid_32 = lv_extnumber.

  CLEAR ls_msg_parm.
  ls_msg_parm-appl_log  = 'IU02'.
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
* 3. Anulación del documento (equivalente a CANCEL_BILLING, camino
*    EBISID-SINGLEBELNRRAD). Resto de parámetros opcionales sin
*    informar, igual que el estándar (toman su valor por defecto).
*----------------------------------------------------------------------*
  CALL FUNCTION 'ISU_BILL_CANCELLATION'
    EXPORTING
      x_belnr       = i_belnr
    EXCEPTIONS
      general_fault = 1
      system_error  = 2
      not_qualified = 3
      foreign_lock  = 4
      OTHERS        = 5.

  IF sy-subrc <> 0.
*   Capturar YA sy-subrc y los campos SY-MSG* en variables locales,
*   ANTES del ROLLBACK WORK: ROLLBACK WORK resetea SY-SUBRC a 0 como
*   efecto colateral (comprobado en QA - con ROLLBACK WORK antes de
*   leer sy-subrc, ES_ERROR-CODE salía siempre '000'). Además,
*   ISU_BILL_CANCELLATION sobrescribe SY-MSGID/MSGNO con un mensaje
*   genérico de envoltura (AH 613) antes de relanzar la excepción (ver
*   cabecera) - el mensaje ORIGINAL específico ya no está en SY-MSG* a
*   estas alturas, pero sí en el log de aplicación (BAL) que hemos
*   abierto con MSG_OPEN. Las llamadas siguientes para leer ese log
*   pueden a su vez pisar SY-MSG*, así que guardamos todo el respaldo
*   antes de tocar nada más.
    lv_subrc    = sy-subrc.
    lv_fb_msgid = sy-msgid.
    lv_fb_msgno = sy-msgno.
    lv_fb_msgty = sy-msgty.
    lv_fb_msgv1 = sy-msgv1.
    lv_fb_msgv2 = sy-msgv2.

    ROLLBACK WORK.
    e_result      = 'NOK'.
    es_error-code = |{ lv_subrc }|.

*   BAL_DB_SEARCH/BAL_DB_LOAD leen de BD, no del buffer en memoria del
*   log que abrimos con MSG_OPEN - mientras no se guarde (MSG_ACTION,
*   acción de guardar), no hay nada que buscar. Guardamos y cerramos
*   el handle YA (en vez de esperar al paso 4) para poder leer el log
*   recién persistido a continuación. COMMIT WORK para asegurar que la
*   búsqueda posterior (misma sesión) ve ya los datos guardados.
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

*   Buscar el mensaje específico real en el log de aplicación que
*   abrimos en el paso 2 (objeto 'IU02', número externo = nuestro
*   GUID), ya guardado en BD. Se toma el primer mensaje de tipo
*   error/aborto (el original, logueado antes del genérico AH 613).
    CLEAR: lv_bal_msg_text, ls_log_filter.
    ls_obj_range-sign   = 'I'.
    ls_obj_range-option = 'EQ'.
    ls_obj_range-low    = 'IU02'.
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
      es_error-description = |Error técnico en ISU_BILL_CANCELLATION (sy-subrc { lv_subrc })|.
    ENDIF.
  ELSE.
*   Resultado OK. Decisión del usuario: en el caso OK no se rellena
*   ES_ERROR (igual que en el resto de desarrollos). COMMIT WORK
*   necesario: ISU_BILL_CANCELLATION no hace su propio commit, lo
*   delega al llamador (igual que CANCEL_BILLING).
    COMMIT WORK.
    e_result = 'OK'.
  ENDIF.

*----------------------------------------------------------------------*
* 4. Cerrar el log de aplicación, pase lo que pase (OK o NOK). En el
*    caso NOK el guardado/cierre ya se hizo más arriba (antes de leer
*    el log), así que aquí solo falta para el camino OK.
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
