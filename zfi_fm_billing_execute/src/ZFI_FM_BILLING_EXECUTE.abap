FUNCTION zfi_fm_billing_execute.
*"----------------------------------------------------------------------
*"*"Interfaz local:
*"  IMPORTING
*"     VALUE(I_VERTRAG) TYPE  EVER-VERTRAG
*"     VALUE(I_ABRDATS) TYPE  ETRG-ABRDATS
*"  EXPORTING
*"     VALUE(E_RESULT) TYPE  CHAR3
*"     VALUE(ES_ERROR) TYPE  ZFI_DE_XX_WS_ERROR
*"     VALUE(ET_BELNR) TYPE  T_BC_BELNR_SIM
*"----------------------------------------------------------------------
* Ejecutar cálculo en SAP (equivalente a EA00) para un único contrato.
* Servicio RFC para SAP_ATC_0051 (Ola 2). Sin Diseño Funcional - igual
* que zfi_fm_invoice_reprint, se expone la transacción estándar tal
* cual. Decisión del usuario: en el caso OK no se rellena ES_ERROR
* (igual que en zfi_fm_invoice_reprint).
*
* ALCANCE (decisión del usuario, 01/12/2026): EA00 (programa SAPLEA02,
* MODULE PAI_100 -> PERFORM PROCESS_BILL_SELECTION) tiene un árbol de
* despacho con dos ejes que se combinan: modo (facturación/disparo
* real, simulación pura, bigcheck) x ámbito de selección (contrato,
* instalación, cuenta contrato, porción/selección de disparo) - 8
* combinaciones posibles, cada una con su propia FORM. Sin DF ni
* contexto de Diego que indique otra cosa, esta primera versión cubre
* SOLO un camino: cálculo REAL de UN CONTRATO concreto (no simulación,
* no instalación/cuenta/porción) - el camino de
* EBISID-VERTRAGRAD + EBISID-BITRIGRAD, FORM CONTRACTBILLCONTRACTSIM.
*
* Cadena real localizada leyendo el código fuente de SAPLEA02 (sin
* depurar, igual que con REAPRIN0/EA60):
*
*   1. DATA_COLLECTION (camino EBISID-VERTRAGRAD): ISU_DB_EVER_SINGLE
*      para leer el contrato, más los filtros comunes que se aplican
*      después sea cual sea el ámbito de selección: se descarta si no
*      tiene ANLAGE, y se descarta si EVER-BILLFINIT (fin técnico de
*      facturación) no está vacío - salvo en modo bigcheck/simulación
*      pura, que no es nuestro caso. Hay también un
*      CALL CUSTOMER-FUNCTION '002' (user-exit de cliente) que NO se
*      replica aquí (no se sabe si está implementado en este sistema).
*   2. PAI_100 (MODULE PAI_100 INPUT, caso WHEN co_prcs): genera un
*      número de tanda de facturación nuevo en cada ejecución con
*      PERFORM number_get (CALL FUNCTION 'ISU_NUMBER_GET' sobre el
*      objeto de rango de números 'ISU_BIRUN') - no es un dato de
*      entrada del usuario, se genera siempre.
*   3. CONTRACTBILLCONTRACTSIM: construye un filtro (ISUSE_FILTER) con
*      ABRDATS (fecha de facturación) y VERTRAG, y llama a
*      ISU_ALL_TRIGG_OF_INSTALL_BILL (X_SIMULATION = space, al ser
*      facturación real, no simulación) - esta es la función real que
*      ejecuta el cálculo de todos los triggers pendientes de la
*      instalación del contrato. Después hace COMMIT WORK (es una
*      acción real que graba documentos en BD, no de solo lectura).
*
* Decisiones tomadas al llamar a ISU_ALL_TRIGG_OF_INSTALL_BILL
* (verificada su interfaz completa en SE37, incluyendo su código
* fuente):
* - X_WRITE_NO_KPI_END = 'X' (gc_true). PROBADO EN QA (10/12/2026):
*   dejarlo en su valor por defecto (SPACE) provoca un dump real
*   (CALL_FUNCTION_REMOTE_ERROR / SYSTEM_FAILURE al llamar por RFC de
*   verdad, con DESTINATION) en el escenario de error "Periodo
*   superior a 31 días..." - mirando el código fuente de
*   ISU_ALL_TRIGG_OF_INSTALL_BILL, en la rama de error, si
*   X_WRITE_NO_KPI_END está vacío se ejecuta un END_KPI_PROCESS
*   adicional que el propio comentario del desarrollador de SAP
*   reconoce como fràgil ("se traga el último mensaje puesto") justo
*   antes de relanzar la excepción. CONTRACTBILLCONTRACTSIM evita esa
*   rama pasando 'X'. Con esto no hace falta replicar END_KPI_PROCESS
*   nosotros mismos - queda como pendiente (ver más abajo), es solo
*   bookkeeping de monitorización, no afecta a si se genera el
*   documento o no.
* - X_AUTH_IEVER no se informa (OPTIONAL): el código fuente muestra
*   que, si se deja vacío, el bucle de chequeo de autorización
*   (ISU_AUTH_CONTRACT / ISU_AUTHORITY_CHECK_REGIOGROUP) simplemente
*   no itera nada - no da error, solo deja de chequear. Decisión
*   consciente: la autorización de quien llama al RFC ya la controla
*   el propio mecanismo de autorización RFC de SAP sobre el usuario
*   técnico, no se duplica aquí.
* - X_NO_INVOICE no se informa (usa el valor por defecto, SPACE) -
*   CONTRACTBILLCONTRACTSIM tampoco lo informa, así que se replica el
*   mismo comportamiento: el cálculo estándar de EA00 genera también
*   el documento facturable en el mismo paso.
* - XT_ETRG_SELECTION no se informa (OPTIONAL) - usado internamente
*   por un CALL CUSTOMER-FUNCTION '006' que no conocemos; con la
*   tabla vacía, ese exit no tiene nada sobre lo que actuar.
* - El bloqueo de la instalación (ENQUEUE/DEQUEUE) lo gestiona la
*   propia función internamente, no hace falta bloquear nada aquí.
* - YT_BILLDOC_NUMBER (TABLES, estructura ISU_BILLDOC_NUMBER, un
*   simple CHAR12 con el número de documento - verificado en SE11) se
*   cablea directamente como nuestra propia tabla de salida ET_BELNR,
*   sin pasos intermedios. A diferencia de YT_BILLDOC_NUMBER (sección
*   TABLES clásica, por ser así como lo declara el estándar),
*   ET_BELNR se expone como EXPORTING moderno, tipado con
*   T_BC_BELNR_SIM (tipo tabla estándar de línea ISU_BILLDOC_NUMBER,
*   confirmado en SE11 - usado también internamente en
*   ISU_ALL_TRIGG_OF_INSTALL_BILL para KPI_BILLDOC_NUMBER). Se
*   descarta exponer Y_RTP_BILLDOC
*   (ISU_T_RTP_BILLDOC_NUMBER) tal cual: además del BELNR trae datos
*   técnicos del motor de tarificación (Y_RTPINTF) con un componente
*   que es una referencia a objeto (EXEC) - no se puede serializar por
*   RFC, y no aporta nada útil a quien llama.
*
* LIMITACIÓN ENCONTRADA Y EN TRATAMIENTO - LEER ANTES DE TOCAR ESTO
* (11-14/12/2026): para contratos cuyo periodo pendiente de facturar
* supera los 31 días en ciertas variantes de tarifa (p.ej. Tarifa
* Plana/PSVA, variante Z ISU_ZV_00017), el motor estándar lanza un
* MESSAGE TYPE A ("Periodo superior a 31 días...") muy adentro de la
* cadena, vía la macro estándar MAC_MSG_PUTX del framework de
* variantes de IS-U. Sin más, esto se escapa de esta función entera
* como una excepción SYSTEM_FAILURE del protocolo RFC en vez de un NOK
* nuestro (confirmado con CALL FUNCTION 'ZFI_FM_BILLING_EXECUTE'
* DESTINATION 'NONE' + EXCEPTIONS SYSTEM_FAILURE/COMMUNICATION_FAILURE
* con MESSAGE declaradas).
*
* SE INTENTÓ (11/12/2026) envolver la llamada en SUBMIT ... AND RETURN
* para darle al aborto una pantalla a la que volver - revertido:
* seguía necesitando intervención manual (aceptar un popup, volver
* atrás de una pantalla) y se perdía el mensaje real. Inviable para
* una llamada RFC sin nadie delante.
*
* SOLUCIÓN CONFIRMADA EN QA (14/12/2026), basada en MODULE PAI_100 de
* SAPLEA02: antes de llamar a PROCESS_BILL_SELECTION, PAI_100 abre un
* log de aplicación (BAL) con PERFORM MSG_OPEN (CALL FUNCTION
* 'MSG_OPEN', objeto 'IU00' = CO_MSG_APPL_LOG_BI). Las macros
* MAC_MSG_* comprueban si hay un handle de este tipo abierto antes de
* decidir cómo tratar un mensaje - con uno abierto (como en EA00), lo
* registran en el log y relanzan la excepción con normalidad; sin
* ninguno (nuestro caso hasta el 14/12/2026), caían al aborto crudo.
* Replicado aquí: MSG_OPEN (con X_NO_DIALOG = 'X', que PAI_100 no usa
* por ser interactivo pero nosotros sí necesitamos) antes de llamar al
* motor, y MSG_CLOSE (guardando el log) al final, pase lo que pase.
* CONFIRMADO EN QA (probando con destino RFC, no solo SE37 en modo
* diálogo): ya no da SYSTEM_FAILURE, vuelve NOK limpio.
*
* MENSAJE ESPECÍFICO vs. GENÉRICO: el mensaje que llega por SY-MSG*
* tras la excepción no es el original ("Periodo superior a 31
* días..."), es uno genérico de envoltura que pone ISU_SCHEMA_EXECUTE
* para CUALQUIER fallo de variante (AJ 097, "error en la variante X
* del esquema Y") - sobrescribe SY-MSGID/MSGNO antes de relanzar la
* excepción. El mensaje original SÍ queda en el log BAL que abrimos
* con MSG_OPEN, así que se lee de ahí (BAL_DB_SEARCH + BAL_DB_LOAD +
* BAL_LOG_MSG_READ, tomando el primer mensaje de tipo error/aborto -
* el original, logueado antes del genérico) - si por lo que sea el log
* no trae nada útil, se cae al mensaje genérico (con SY-MSGV1/MSGV2,
* el nombre de la variante/esquema) como respaldo.
*
* IMPORTANTE (probado en QA 14/12/2026): BAL_DB_SEARCH/BAL_DB_LOAD
* leen de BASE DE DATOS, no del buffer en memoria del log que abre
* MSG_OPEN. Mientras no se guarde (MSG_ACTION, acción de guardar '017S'
* - lo que hace MSG_CLOSE normalmente al final), BAL_DB_SEARCH no
* encuentra nada (LOG_NOT_FOUND) y se cae siempre al genérico. Por eso
* aquí, en el camino de error, se guarda y cierra el log (MSG_PREPARE_
* CLOSE + MSG_ACTION + COMMIT WORK + MSG_CLOSE) INMEDIATAMENTE después
* de capturar el respaldo SY-MSG*, ANTES de intentar leer el log - no
* se espera al cierre general del paso 6 (que ahora solo aplica a los
* caminos OK / sin documentos, controlado con LV_LOG_CLOSED para no
* cerrar el mismo handle dos veces).
*
* NO VERIFICADO / PENDIENTE:
* - END_KPI_PROCESS no se llama (ver nota de X_WRITE_NO_KPI_END arriba)
*   - la instalación podría quedar marcada como "en proceso" en algún
*     monitor de KPI que use este framework. No se ha visto el
*     impacto real de esto.
* - Qué hacer si YT_ETRG_ERROR viene con contenido pero SY-SUBRC = 0
*   (éxito parcial - algunos triggers con error, otros facturados
*   correctamente): de momento se trata como NOK si no se ha generado
*   ningún documento, y como OK si se ha generado al menos uno -
*   hipótesis razonada, no confirmada con un caso real.
* - CALL CUSTOMER-FUNCTION '002' (DATA_COLLECTION) y '006'
*   (ISU_ALL_TRIGG_OF_INSTALL_BILL): no se sabe si están implementados
*   en este sistema ni qué harían si lo estuvieran.
* - Autorización RFC del usuario técnico sobre BUKRS/SPARTE/región del
*   contrato: al no informar X_AUTH_IEVER, se confía en que el
*   mecanismo estándar de autorización RFC ya cubre esto - no
*   verificado con un caso real que fuerce una autorización
*   insuficiente.
*----------------------------------------------------------------------*

  DATA: ls_ever          TYPE ever,
        lv_billingrunno  TYPE erch-billingrunno,
        ls_filter        TYPE isuse_filter,
        lt_etrg_error    TYPE STANDARD TABLE OF etrg,
        lv_msg_handle    TYPE emsg_gen-handle,
        ls_msg_parm      TYPE eemsg_parm_open,
        lv_log_changed   TYPE regen-kennzx,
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
        lv_log_closed    TYPE c LENGTH 1.

  CLEAR: e_result, es_error, et_belnr.

*----------------------------------------------------------------------*
* 1. Validación de parámetros obligatorios
*----------------------------------------------------------------------*
  IF i_vertrag IS INITIAL OR i_abrdats IS INITIAL.
    e_result             = 'NOK'.
    es_error-code        = '102'.
    es_error-description = 'I_VERTRAG e I_ABRDATS son obligatorios'.
    RETURN.
  ENDIF.

*----------------------------------------------------------------------*
* 2. Lectura del contrato (equivalente a DATA_COLLECTION, camino
*    EBISID-VERTRAGRAD) con los filtros comunes que aplican siempre
*    que no estemos en modo bigcheck/simulación pura (no es nuestro
*    caso).
*----------------------------------------------------------------------*
  CALL FUNCTION 'ISU_DB_EVER_SINGLE'
    EXPORTING
      x_vertrag    = i_vertrag
      x_actual     = gc_true
    IMPORTING
      y_ever       = ls_ever
    EXCEPTIONS
      not_found    = 1
      system_error = 2
      OTHERS       = 3.

  IF sy-subrc = 1.
    e_result             = 'NOK'.
    es_error-code        = '102'.
    es_error-description = |No existe el contrato { i_vertrag }|.
    RETURN.
  ELSEIF sy-subrc <> 0.
    e_result             = 'NOK'.
    es_error-code        = |{ sy-subrc }|.
    IF sy-msgid IS NOT INITIAL.
      es_error-description = |Error SAP { sy-msgid } { sy-msgno } (tipo { sy-msgty })|.
    ELSE.
      es_error-description = |Error técnico en ISU_DB_EVER_SINGLE (sy-subrc { sy-subrc })|.
    ENDIF.
    RETURN.
  ENDIF.

  IF ls_ever-anlage IS INITIAL.
    e_result             = 'NOK'.
    es_error-code        = '102'.
    es_error-description = |El contrato { i_vertrag } no tiene instalación asociada|.
    RETURN.
  ENDIF.

  IF ls_ever-billfinit IS NOT INITIAL.
    e_result             = 'NOK'.
    es_error-code        = '102'.
    es_error-description = |El contrato { i_vertrag } ya está finalizado para facturación|.
    RETURN.
  ENDIF.

*----------------------------------------------------------------------*
* 3. Número de tanda de facturación. No es un dato de entrada, se
*    genera siempre (igual que hace MODULE PAI_100 antes de llamar a
*    PROCESS_BILL_SELECTION).
*----------------------------------------------------------------------*
  CALL FUNCTION 'ISU_NUMBER_GET'
    EXPORTING
      object                      = 'ISU_BIRUN'
    IMPORTING
      number                      = lv_billingrunno
    EXCEPTIONS
      no_range_number_found       = 1
      number_not_in_intervall     = 2
      interval_not_found          = 3
      quantity_is_0               = 4
      interval_te009_inconsistent = 5
      OTHERS                      = 6.

  IF sy-subrc <> 0.
    e_result             = 'NOK'.
    es_error-code        = |{ sy-subrc }|.
    IF sy-msgid IS NOT INITIAL.
      es_error-description = |Error SAP { sy-msgid } { sy-msgno } (tipo { sy-msgty })|.
    ELSE.
      es_error-description = |Error técnico en ISU_NUMBER_GET (sy-subrc { sy-subrc })|.
    ENDIF.
    RETURN.
  ENDIF.

*----------------------------------------------------------------------*
* 4. Abrir el log de aplicación (BAL) de facturación, igual que hace
*    MODULE PAI_100 antes de llamar a PROCESS_BILL_SELECTION. Ver nota
*    de cabecera: hipótesis de que esto es lo que le falta a nuestra
*    llamada para que el motor trate el error de los 31 días como una
*    excepción normal en vez de un aborto crudo. X_NO_DIALOG = 'X'
*    (que PAI_100 no usa, por ser interactivo) para que no haga falta
*    ninguna confirmación manual.
*----------------------------------------------------------------------*
  CLEAR ls_msg_parm.
  ls_msg_parm-appl_log  = 'IU00'.
  ls_msg_parm-extnumber = lv_billingrunno.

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
* 5. Ejecución del cálculo (equivalente a CONTRACTBILLCONTRACTSIM,
*    camino de facturación real, X_SIMULATION = space).
*----------------------------------------------------------------------*
  CLEAR ls_filter.
  ls_filter-abrdats = i_abrdats.
  ls_filter-vertrag = i_vertrag.

  CALL FUNCTION 'ISU_ALL_TRIGG_OF_INSTALL_BILL'
    EXPORTING
      x_anlage           = ls_ever-anlage
      x_simulation       = space
      x_billingrunno     = lv_billingrunno
      x_filter           = ls_filter
      x_write_no_kpi_end = gc_true
    TABLES
      yt_etrg_error     = lt_etrg_error
      yt_billdoc_number = et_belnr
    EXCEPTIONS
      general_fault     = 1
      OTHERS            = 2.

  IF sy-subrc <> 0.
    e_result      = 'NOK'.
    es_error-code = |{ sy-subrc }|.

*   Guardar YA los campos SY-MSG* como respaldo: ISU_SCHEMA_EXECUTE
*   sobrescribe SY-MSGID/MSGNO con un mensaje genérico de envoltura
*   antes de relanzar la excepción (ver cabecera) - el mensaje
*   ORIGINAL específico (p.ej. "Periodo superior a 31 días...") ya no
*   está en SY-MSG* a estas alturas, pero sí en el log de aplicación
*   (BAL) que hemos abierto con MSG_OPEN. Las llamadas siguientes para
*   leer ese log pueden a su vez pisar SY-MSG*, así que guardamos el
*   respaldo (el mensaje genérico) antes de tocar nada más.
    lv_fb_msgid = sy-msgid.
    lv_fb_msgno = sy-msgno.
    lv_fb_msgty = sy-msgty.
    lv_fb_msgv1 = sy-msgv1.
    lv_fb_msgv2 = sy-msgv2.

*   BAL_DB_SEARCH/BAL_DB_LOAD leen de BD, no del buffer en memoria del
*   log que abrimos con MSG_OPEN - mientras no se guarde (MSG_ACTION,
*   acción de guardar), no hay nada que buscar. Guardamos y cerramos el
*   handle YA (en vez de esperar al paso 6) para poder leer el log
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
*   abrimos en el paso 4 (objeto 'IU00', número externo = nuestro
*   billingrunno), ya guardado en BD. Se toma el primer mensaje de
*   tipo error/aborto (el original, logueado antes del genérico de
*   envoltura).
    CLEAR: lv_bal_msg_text, ls_log_filter.
    ls_obj_range-sign   = 'I'.
    ls_obj_range-option = 'EQ'.
    ls_obj_range-low    = 'IU00'.
    APPEND ls_obj_range TO ls_log_filter-object.

    ls_ext_range-sign   = 'I'.
    ls_ext_range-option = 'EQ'.
    ls_ext_range-low    = lv_billingrunno.
    APPEND ls_ext_range TO ls_log_filter-extnumber.

    CALL FUNCTION 'BAL_DB_SEARCH'
      EXPORTING
        i_s_log_filter     = ls_log_filter
      IMPORTING
        e_t_log_header     = lt_log_header
      EXCEPTIONS
        log_not_found      = 1
        no_filter_criteria = 2
        OTHERS              = 3.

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
          OTHERS              = 4.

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
      es_error-description = |Error técnico en ISU_ALL_TRIGG_OF_INSTALL_BILL (sy-subrc { sy-subrc })|.
    ENDIF.
  ELSEIF et_belnr[] IS INITIAL.
    e_result             = 'NOK'.
    es_error-code        = '102'.
    IF lt_etrg_error IS NOT INITIAL.
      es_error-description = |Contrato { i_vertrag }: triggers de facturación con error|.
    ELSE.
      es_error-description = |Contrato { i_vertrag }: no se generó ningún documento de cálculo|.
    ENDIF.
  ELSE.
*   Resultado OK. Decisión del usuario: en el caso OK no se rellena
*   ES_ERROR (igual que en zfi_fm_invoice_reprint). COMMIT WORK
*   necesario: esta llamada graba documentos de cálculo/facturación
*   reales en BD.
    COMMIT WORK.
    e_result = 'OK'.
  ENDIF.

*----------------------------------------------------------------------*
* 6. Cerrar el log de aplicación, pase lo que pase (OK o NOK). Sin la
*    parte de "mostrar protocolo" de MSG_CLOSE (MSG_ACTION con
*    CO_MSG_DSPL) - no nos interesa en una llamada RFC. En el caso NOK
*    el guardado/cierre ya se hizo más arriba (antes de leer el log),
*    así que aquí solo falta para los caminos OK / sin documentos.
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
