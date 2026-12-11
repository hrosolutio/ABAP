*&---------------------------------------------------------------------*
*& Report ZFI_R_BILLING_EXEC_RUN                                       *
*&---------------------------------------------------------------------*
*& Envoltorio de pantalla para ZCL_FI_BILLING_EXECUTE=>EJECUTAR.
*&
*& ZFI_FM_BILLING_EXECUTE (RFC) lo invoca con SUBMIT ... AND RETURN en
*& vez de llamar a la clase directamente, porque el motor estándar de
*& facturación puede lanzar un MESSAGE TYPE A (aborto) para ciertas
*& validaciones de negocio (ver ZCL_FI_BILLING_EXECUTE, paso 4) que,
*& sin ninguna pantalla a la que volver (como pasa en una llamada RFC
*& pura), no se puede capturar como una excepción normal. Este report,
*& al tener su propia pantalla (aunque no se vea, por SUBMIT ... AND
*& RETURN), le da a ese aborto un sitio al que volver sin tirar abajo
*& la llamada RFC entera.
*&
*& Si este report llega a ejecutarse hasta el final, exporta el
*& resultado a memoria para que ZFI_FM_BILLING_EXECUTE lo recoja. Si
*& aborta antes (por el MESSAGE TYPE A), no llega a exportar nada -
*& ZFI_FM_BILLING_EXECUTE lo detecta y reconstruye el error real a
*& partir de SY-MSGID/MSGNO/MSGTY, que siguen vivos tras el aborto.
*&---------------------------------------------------------------------*
REPORT zfi_r_billing_exec_run.

PARAMETERS: p_vertr  TYPE ever-vertrag,
            p_abrdat TYPE etrg-abrdats.

START-OF-SELECTION.

  DATA: lv_result TYPE char3,
        ls_error  TYPE zfi_de_xx_ws_error,
        lt_belnr  TYPE t_bc_belnr_sim,
        lo_exec   TYPE REF TO zcl_fi_billing_execute.

  CREATE OBJECT lo_exec.

  lo_exec->ejecutar(
    EXPORTING
      iv_vertrag = p_vertr
      iv_abrdats = p_abrdat
    IMPORTING
      ev_result  = lv_result
      es_error   = ls_error
      et_belnr   = lt_belnr ).

  EXPORT e_result = lv_result
         es_error = ls_error
         et_belnr = lt_belnr
    TO MEMORY ID 'ZFI_BILLING_EXEC_RESULT'.
