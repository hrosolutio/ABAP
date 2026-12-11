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
* Ver ZCL_FI_BILLING_EXECUTE (método EJECUTAR) para el detalle completo
* de la cadena real replicada y las decisiones de diseño tomadas al
* llamar a ISU_ALL_TRIGG_OF_INSTALL_BILL.
*
* CAMBIO DE DISEÑO (11/12/2026): la lógica de negocio vivía antes aquí
* mismo, llamando directamente a ISU_ALL_TRIGG_OF_INSTALL_BILL. Movida
* a la clase ZCL_FI_BILLING_EXECUTE (mismo patrón que
* ZCL_FA_CALCULO_FRAUDES en otro desarrollo del repositorio), invocada
* desde aquí vía SUBMIT ... AND RETURN sobre el report
* ZFI_R_BILLING_EXEC_RUN, en vez de llamarla directamente.
*
* Motivo: probado en QA que, para ciertos contratos (periodo pendiente
* de facturar superior a 31 días en variantes de tarifa tipo Tarifa
* Plana/PSVA), el motor estándar de facturación lanza un MESSAGE TYPE A
* (aborto) muy adentro de la cadena (dentro de una variante Z,
* ISU_ZV_00017, usando la macro estándar MAC_MSG_PUTX del framework de
* variantes de IS-U). Un MESSAGE TYPE A necesita una pantalla a la que
* volver al abortar - en una llamada RFC pura (sin pantalla) esto no se
* puede capturar con EXCEPTIONS a ningún nivel, y se escapa de
* ZFI_FM_BILLING_EXECUTE entero como una excepción SYSTEM_FAILURE del
* propio protocolo RFC (confirmado probando con
* CALL FUNCTION 'ZFI_FM_BILLING_EXECUTE' DESTINATION 'NONE' con
* EXCEPTIONS SYSTEM_FAILURE/COMMUNICATION_FAILURE declaradas - devolvía
* el mensaje real pero como fallo de comunicación, no como NOK).
*
* El SUBMIT le da a ese aborto una pantalla a la que volver (el propio
* report), sin tirar abajo la llamada RFC. Si el report nunca llega a
* exportar su resultado (porque abortó antes), lo detectamos aquí
* (E_RESULT queda vacío tras el IMPORT) y reconstruimos el error real a
* partir de SY-MSGID/MSGNO/MSGTY, que siguen vivos tras el aborto.
* PENDIENTE DE PROBAR en QA que este mecanismo funciona de verdad
* contra el caso real de los 31 días.
*----------------------------------------------------------------------*

  CLEAR: e_result, es_error, et_belnr.

*----------------------------------------------------------------------*
* 1. Validación de parámetros obligatorios (antes de gastar un SUBMIT)
*----------------------------------------------------------------------*
  IF i_vertrag IS INITIAL OR i_abrdats IS INITIAL.
    e_result             = 'NOK'.
    es_error-code        = '102'.
    es_error-description = 'I_VERTRAG e I_ABRDATS son obligatorios'.
    RETURN.
  ENDIF.

*----------------------------------------------------------------------*
* 2. Ejecución real vía SUBMIT ... AND RETURN (ver nota de cabecera).
*----------------------------------------------------------------------*
  FREE MEMORY ID 'ZFI_BILLING_EXEC_RESULT'.

  SUBMIT zfi_r_billing_exec_run
    WITH p_vertr  = i_vertrag
    WITH p_abrdat = i_abrdats
    AND RETURN.

  IMPORT e_result = e_result
         es_error = es_error
         et_belnr = et_belnr
    FROM MEMORY ID 'ZFI_BILLING_EXEC_RESULT'.

  FREE MEMORY ID 'ZFI_BILLING_EXEC_RESULT'.

*----------------------------------------------------------------------*
* 3. Red de seguridad: el report abortó antes de exportar resultado
*    (MESSAGE TYPE A no capturable, ver cabecera). SY-MSGID/MSGNO/
*    MSGTY siguen vivos aunque el report haya abortado - reconstruimos
*    el mensaje real a partir de ahí, igual que en el resto de puntos
*    de error de este RFC.
*----------------------------------------------------------------------*
  IF e_result IS INITIAL.
    e_result      = 'NOK'.
    es_error-code = '102'.
    IF sy-msgid IS NOT INITIAL.
      es_error-description = |Error SAP { sy-msgid } { sy-msgno } (tipo { sy-msgty })|.
    ELSE.
      es_error-description = 'La operación se canceló internamente en SAP (ver log de aplicación)'.
    ENDIF.
  ENDIF.

ENDFUNCTION.
