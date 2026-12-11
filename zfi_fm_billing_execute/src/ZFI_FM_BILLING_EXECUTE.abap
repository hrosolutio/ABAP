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
* LIMITACIÓN CONOCIDA - LEER ANTES DE TOCAR ESTO (11/12/2026): para
* contratos cuyo periodo pendiente de facturar supera los 31 días en
* ciertas variantes de tarifa (p.ej. Tarifa Plana/PSVA, variante Z
* ISU_ZV_00017), el motor estándar lanza un MESSAGE TYPE A ("Periodo
* superior a 31 días...") muy adentro de la cadena, vía la macro
* estándar MAC_MSG_PUTX del framework de variantes de IS-U. Un
* MESSAGE TYPE A necesita una pantalla a la que volver al abortar - en
* una llamada RFC pura (sin pantalla) esto NO se puede capturar aquí
* como una excepción normal (ni con EXCEPTIONS general_fault/OTHERS a
* ningún nivel): se escapa de ESTA función entera como una excepción
* SYSTEM_FAILURE del propio protocolo RFC, con el mensaje real dentro
* (confirmado con CALL FUNCTION 'ZFI_FM_BILLING_EXECUTE' DESTINATION
* 'NONE' + EXCEPTIONS SYSTEM_FAILURE/COMMUNICATION_FAILURE con
* MESSAGE declaradas: devuelve sy-subrc=1 y el texto real del error,
* de forma limpia y no interactiva).
*
* SE INTENTÓ (11/12/2026) envolver la llamada en SUBMIT ... AND RETURN
* (a un report que a su vez llamaba a una clase con la lógica) para
* darle al aborto una pantalla a la que volver sin perder el control
* en nuestro propio NOK. Probado con DESTINATION 'NONE' (la forma
* correcta de simular cómo llamará MuleSoft de verdad, no probarlo
* solo por SE37 en modo diálogo): el SUBMIT seguía necesitando
* intervención manual (aceptar un popup, volver atrás de una pantalla)
* - inviable para una llamada RFC real sin nadie delante, y además se
* perdía hasta el mensaje real. Revertido.
*
* DECISIÓN: se acepta esta limitación. Quien llame a este RFC (en la
* práctica, MuleSoft vía su conector JCo) debe declarar y capturar las
* excepciones estándar SYSTEM_FAILURE y COMMUNICATION_FAILURE (con su
* MESSAGE), además de leer E_RESULT/ES_ERROR normalmente - para este
* escenario concreto, el error de negocio real les llegará por esa vía
* en vez de por ES_ERROR, pero el texto es igual de útil y se puede
* tratar en su código igual que un NOK.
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

  DATA: ls_ever         TYPE ever,
        lv_billingrunno TYPE erch-billingrunno,
        ls_filter       TYPE isuse_filter,
        lt_etrg_error   TYPE STANDARD TABLE OF etrg.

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
* 4. Ejecución del cálculo (equivalente a CONTRACTBILLCONTRACTSIM,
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
    e_result             = 'NOK'.
    es_error-code        = |{ sy-subrc }|.
    IF sy-msgid IS NOT INITIAL.
      es_error-description = |Error SAP { sy-msgid } { sy-msgno } (tipo { sy-msgty })|.
    ELSE.
      es_error-description = |Error técnico en ISU_ALL_TRIGG_OF_INSTALL_BILL (sy-subrc { sy-subrc })|.
    ENDIF.
    RETURN.
  ENDIF.

  IF et_belnr[] IS INITIAL.
    e_result             = 'NOK'.
    es_error-code        = '102'.
    IF lt_etrg_error IS NOT INITIAL.
      es_error-description = |Contrato { i_vertrag }: triggers de facturación con error|.
    ELSE.
      es_error-description = |Contrato { i_vertrag }: no se generó ningún documento de cálculo|.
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

  e_result = 'OK'.

ENDFUNCTION.
