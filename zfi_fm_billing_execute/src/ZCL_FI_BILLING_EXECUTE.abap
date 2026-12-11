CLASS zcl_fi_billing_execute DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    CONSTANTS gc_true TYPE c VALUE 'X'.

    "! Ejecuta el cálculo real (equivalente a EA00, camino de un único
    "! contrato) para I_VERTRAG en la fecha I_ABRDATS. Ver cabecera de
    "! ZFI_FM_BILLING_EXECUTE.abap para el detalle completo de la
    "! cadena real replicada y las decisiones de diseño tomadas.
    METHODS ejecutar
      IMPORTING
        iv_vertrag TYPE ever-vertrag
        iv_abrdats TYPE etrg-abrdats
      EXPORTING
        ev_result  TYPE char3
        es_error   TYPE zfi_de_xx_ws_error
        et_belnr   TYPE t_bc_belnr_sim.

ENDCLASS.


CLASS zcl_fi_billing_execute IMPLEMENTATION.

  METHOD ejecutar.

    DATA: ls_ever         TYPE ever,
          lv_billingrunno TYPE erch-billingrunno,
          ls_filter       TYPE isuse_filter,
          lt_etrg_error   TYPE STANDARD TABLE OF etrg.

    CLEAR: ev_result, es_error, et_belnr.

*----------------------------------------------------------------------*
* 1. Validación de parámetros obligatorios
*----------------------------------------------------------------------*
    IF iv_vertrag IS INITIAL OR iv_abrdats IS INITIAL.
      ev_result            = 'NOK'.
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
        x_vertrag    = iv_vertrag
        x_actual     = gc_true
      IMPORTING
        y_ever       = ls_ever
      EXCEPTIONS
        not_found    = 1
        system_error = 2
        OTHERS       = 3.

    IF sy-subrc = 1.
      ev_result            = 'NOK'.
      es_error-code        = '102'.
      es_error-description = |No existe el contrato { iv_vertrag }|.
      RETURN.
    ELSEIF sy-subrc <> 0.
      ev_result            = 'NOK'.
      es_error-code        = |{ sy-subrc }|.
      IF sy-msgid IS NOT INITIAL.
        es_error-description = |Error SAP { sy-msgid } { sy-msgno } (tipo { sy-msgty })|.
      ELSE.
        es_error-description = |Error técnico en ISU_DB_EVER_SINGLE (sy-subrc { sy-subrc })|.
      ENDIF.
      RETURN.
    ENDIF.

    IF ls_ever-anlage IS INITIAL.
      ev_result            = 'NOK'.
      es_error-code        = '102'.
      es_error-description = |El contrato { iv_vertrag } no tiene instalación asociada|.
      RETURN.
    ENDIF.

    IF ls_ever-billfinit IS NOT INITIAL.
      ev_result            = 'NOK'.
      es_error-code        = '102'.
      es_error-description = |El contrato { iv_vertrag } ya está finalizado para facturación|.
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
      ev_result            = 'NOK'.
      es_error-code        = |{ sy-subrc }|.
      IF sy-msgid IS NOT INITIAL.
        es_error-description = |Error SAP { sy-msgid } { sy-msgno } (tipo { sy-msgty })|.
      ELSE.
        es_error-description = |Error técnico en ISU_NUMBER_GET (sy-subrc { sy-subrc })|.
      ENDIF.
      RETURN.
    ENDIF.

*----------------------------------------------------------------------*
* 4. Ejecución del cálculo (equivalente a CONTRACTBILLCONTRACTSIM,
*    camino de facturación real, X_SIMULATION = space).
*
*    PROBADO EN QA (10-11/12/2026): si el periodo pendiente de
*    facturar supera los 31 días para ciertas variantes de tarifa
*    (p.ej. Tarifa Plana/PSVA, ISU_ZV_00017), el motor estándar lanza
*    un mensaje tipo A ("Periodo superior a 31 días...") que, al no
*    haber ninguna pantalla a la que volver (llamada RFC pura), no se
*    puede capturar aquí como una excepción normal - se escapa de esta
*    llamada entera. Por eso este método se invoca desde
*    ZFI_R_BILLING_EXEC_RUN vía SUBMIT ... AND RETURN (ver ese report y
*    ZFI_FM_BILLING_EXECUTE.abap): el SUBMIT le da al aborto una
*    pantalla a la que volver, y si este método nunca llega a
*    EXPORTAR su resultado, el llamador reconstruye el error real a
*    partir de SY-MSGID/MSGNO/MSGTY (que siguen vivos tras el aborto).
*----------------------------------------------------------------------*
    CLEAR ls_filter.
    ls_filter-abrdats = iv_abrdats.
    ls_filter-vertrag = iv_vertrag.

    CALL FUNCTION 'ISU_ALL_TRIGG_OF_INSTALL_BILL'
      EXPORTING
        x_anlage           = ls_ever-anlage
        x_simulation       = space
        x_billingrunno     = lv_billingrunno
        x_filter           = ls_filter
        x_write_no_kpi_end = gc_true
      TABLES
        yt_etrg_error      = lt_etrg_error
        yt_billdoc_number  = et_belnr
      EXCEPTIONS
        general_fault      = 1
        OTHERS             = 2.

    IF sy-subrc <> 0.
      ev_result            = 'NOK'.
      es_error-code        = |{ sy-subrc }|.
      IF sy-msgid IS NOT INITIAL.
        es_error-description = |Error SAP { sy-msgid } { sy-msgno } (tipo { sy-msgty })|.
      ELSE.
        es_error-description = |Error técnico en ISU_ALL_TRIGG_OF_INSTALL_BILL (sy-subrc { sy-subrc })|.
      ENDIF.
      RETURN.
    ENDIF.

    IF et_belnr[] IS INITIAL.
      ev_result            = 'NOK'.
      es_error-code        = '102'.
      IF lt_etrg_error IS NOT INITIAL.
        es_error-description = |Contrato { iv_vertrag }: triggers de facturación con error|.
      ELSE.
        es_error-description = |Contrato { iv_vertrag }: no se generó ningún documento de cálculo|.
      ENDIF.
      RETURN.
    ENDIF.

*----------------------------------------------------------------------*
* 5. Resultado OK. Decisión del usuario: en el caso OK no se rellena
*    ES_ERROR (igual que en zfi_fm_invoice_reprint). COMMIT WORK
*    necesario: esta llamada graba documentos de cálculo/facturación
*    reales en BD.
*----------------------------------------------------------------------*
    COMMIT WORK.

    ev_result = 'OK'.

  ENDMETHOD.

ENDCLASS.
