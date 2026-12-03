*----------------------------------------------------------------------*
* Facturación automática de averías y fraudes.
*
* Flujo (ver README para el detalle y los TODO pendientes):
*   1. Validaciones de entrada               -> KO 1xxx
*   2. Indicador de forzado                  -> factura a 0 (EREPOS/GREPOS)
*   3. Validaciones de integridad            -> OK 01xx (descarte)
*   4. Cálculos originales del periodo       -> OK 0108 si no hay ninguno
*   5. Importes según luz / gas              -> KO 2002 si falta algo
*   6. Cálculo manual + factura              -> KO 2003/2004
*
* Los métodos de cálculo (prorratear, calcular_iee, aplicar_descuentos,
* potencia_mayor) no acceden a BD y tienen ABAP Unit en el include de
* test.
*----------------------------------------------------------------------*
CLASS zcl_fa_calculo_fraudes DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.

    TYPES:
      BEGIN OF ty_entrada,
        cups             TYPE ext_ui,
        fecha_desde      TYPE dats,
        fecha_hasta      TYPE dats,
        consumo_p1       TYPE menge_d,
        consumo_p2       TYPE menge_d,
        consumo_p3       TYPE menge_d,
        consumo_p4       TYPE menge_d,
        consumo_p5       TYPE menge_d,
        consumo_p6       TYPE menge_d,
        consumo_total    TYPE menge_d,
        num_factura_atr  TYPE zle_de_factur,
        tipo_factura_atr TYPE char2,
        contrato         TYPE vertrag,
        forzado          TYPE xfeld,
        solo_calculo     TYPE xfeld,
        id_expediente    TYPE zle_de_numeroexpediente,
      END OF ty_entrada,

      BEGIN OF ty_resultado,
        resultado   TYPE char2,
        codigo      TYPE char4,
        descripcion TYPE string,
        modo        TYPE char30,
        facturas    TYPE zfa_t_fraudes_factura,
        lineas      TYPE zfa_tt_fraudes_linea,
      END OF ty_resultado.

    METHODS ejecutar
      IMPORTING is_entrada          TYPE ty_entrada
      RETURNING VALUE(rs_resultado) TYPE ty_resultado.

  PRIVATE SECTION.

    TYPES:
      " 6 decimales en cantidades y precios (Aleix 18/11); importes a 2
      ty_cantidad TYPE p LENGTH 15 DECIMALS 6,
      ty_precio   TYPE p LENGTH 16 DECIMALS 8,
      ty_importe  TYPE p LENGTH 15 DECIMALS 2,

      " Línea de cálculo: tanto las leídas del cálculo original como las
      " que se generan para el cálculo manual
      BEGIN OF ty_linea,
        " Cálculo original de la línea: el periodo puede abarcar varios
        belnr    TYPE erch-belnr,
        belzeile TYPE dberchz1-belzeile,
        belzart  TYPE dberchz1-belzart,
        tipo     TYPE char2,
        periodo  TYPE char2,
        ab       TYPE dats,
        bis      TYPE dats,
        cantidad TYPE ty_cantidad,
        precio   TYPE ty_precio,
        importe  TYPE ty_importe,
      END OF ty_linea,
      ty_t_linea TYPE STANDARD TABLE OF ty_linea WITH DEFAULT KEY,

      BEGIN OF ty_calculo,
        belnr    TYPE erch-belnr,
        begabrpe TYPE erch-begabrpe,
        endabrpe TYPE erch-endabrpe,
      END OF ty_calculo,
      ty_t_calculos TYPE STANDARD TABLE OF ty_calculo WITH DEFAULT KEY,
      ty_t_belnr    TYPE STANDARD TABLE OF erch-belnr WITH DEFAULT KEY,

      BEGIN OF ty_ever,
        anlage      TYPE ever-anlage,
        vkonto      TYPE ever-vkonto,
        sparte      TYPE ever-sparte,
        bukrs       TYPE ever-bukrs,
        kofiz       TYPE ever-kofiz,
        einzdat     TYPE ever-einzdat,
        auszdat     TYPE ever-auszdat,
        xvera       TYPE ever-xvera,
        einzdat_alt TYPE ever-einzdat_alt,
        abrsperr    TYPE ever-abrsperr,
      END OF ty_ever,

      BEGIN OF ty_factura,
        exbel       TYPE erdk-exbel,
        tobreleasd  TYPE erdk-tobreleasd,
        total_amnt  TYPE erdk-total_amnt,
        total_waer  TYPE erdk-total_waer,
      END OF ty_factura,

      BEGIN OF ty_concepto_atr,
        concepto TYPE char4,
        importe  TYPE ty_importe,
      END OF ty_concepto_atr,
      ty_t_concepto_atr TYPE STANDARD TABLE OF ty_concepto_atr WITH DEFAULT KEY,

      ty_t_conceptos TYPE STANDARD TABLE OF zfa_fraud_conc WITH DEFAULT KEY,

      ty_t_erchz     TYPE STANDARD TABLE OF erchz WITH DEFAULT KEY,
      ty_t_mwskz     TYPE STANDARD TABLE OF mwskz WITH DEFAULT KEY.

    CONSTANTS:
      gc_ok                 TYPE char2 VALUE 'OK',
      gc_ko                 TYPE char2 VALUE 'KO',

      " TODO verificar los valores de división del sistema
      gc_sparte_luz         TYPE sparte VALUE '01',
      gc_sparte_gas         TYPE sparte VALUE '02',

      " Tipos de concepto (ZFA_FRAUD_CONC-TIPO)
      gc_tipo_energia       TYPE char2 VALUE 'EN',
      gc_tipo_potencia      TYPE char2 VALUE 'PO',
      gc_tipo_iee           TYPE char2 VALUE 'IE',
      gc_tipo_iee_min       TYPE char2 VALUE 'IM',
      gc_tipo_descuento     TYPE char2 VALUE 'DE',
      gc_tipo_term_variable TYPE char2 VALUE 'TV',
      gc_tipo_hidrocarb     TYPE char2 VALUE 'IH',
      " Conceptos que, además de energía y potencia, forman la base del IEE
      " en el cálculo original (p. ej. EBONSO, financiación bono social)
      gc_tipo_base_iee      TYPE char2 VALUE 'BI',
      " Líneas informativas que se copian tal cual del cálculo original
      " (p. ej. EPROD/GPROD: la derivación CO-PA de ZFI_FM_ISU_SAMPLE_TE760
      " saca de ahí el producto y sin ella no se puede grabar)
      gc_tipo_informativa   TYPE char2 VALUE 'IN',
      " Línea de IVA en la salida del modo solo cálculo
      gc_tipo_iva           TYPE char2 VALUE 'IV',

      " Conceptos fijos indicados en el DF
      gc_belzart_erepos     TYPE dberchz1-belzart VALUE 'EREPOS',
      gc_belzart_grepos     TYPE dberchz1-belzart VALUE 'GREPOS',
      gc_belzart_pgintr     TYPE dberchz1-belzart VALUE 'PGINTR',
      gc_belzart_pgirap     TYPE dberchz1-belzart VALUE 'PGIRAP',
      gc_concepto_atr_1923  TYPE char4 VALUE '1923',
      gc_concepto_atr_1924  TYPE char4 VALUE '1924',

      " IEE mínimo según DF: consumo / 1000 * 1 EUR, es decir 0,001 EUR/kWh
      " (mismo precio que la línea EMIC de los cálculos reales)
      gc_iee_minimo_kwh     TYPE ty_precio VALUE '0.001',

      " Operandos de reposición (Aleix 09/11)
      gc_operando_repos_luz TYPE ettifn-operand VALUE 'E_REPOSICI',
      gc_operando_repos_gas TYPE ettifn-operand VALUE 'G_REPOSICI',

      " Tipos de tarifa de Tarifa Plana (vistos en ERCHZ-TARIFTYP de
      " cálculos reales). TODO confirmar con Aleix que no hay más
      gc_tariftyp_plana_luz  TYPE eanlh-tariftyp VALUE 'E_PLANA',
      gc_tariftyp_plana_gas  TYPE eanlh-tariftyp VALUE 'G_PLANA',
      gc_tariftyp_emple_luz  TYPE eanlh-tariftyp VALUE 'E_EMPLE',
      gc_tariftyp_emple_gas  TYPE eanlh-tariftyp VALUE 'G_EMPLE',

      " Cabecera de los cálculos manuales (vistos en los ERCH con
      " MANBILLREL = X de calidad): tipo de cálculo 06, operación principal
      " 0300, clase de documento MN, motivo 01
      " TODO confirmar con Aleix el motivo (BERGRUND: 01 / 02)
      gc_abrvorg_manual     TYPE erch-abrvorg  VALUE '06',
      gc_hvorg_manual       TYPE erch-hvorg    VALUE '0300',
      " Área de aplicación FI-CA de IS-U (co_applk_isu del R413)
      gc_applk_isu          TYPE applk_kk      VALUE 'R',
      gc_belegart_manual    TYPE erch-belegart VALUE 'MN',
      gc_bergrund_manual    TYPE erch-bergrund VALUE '01',
      " Campos Z de la cabecera. La exit ZXBI1U01 (EXIT_SAPLEA01_001) los
      " pisa siempre con X_OBJ-CUST, que en un cálculo manual va vacío, y
      " solo los rellena con el popup de EA16/EA17. Sin diálogo se los
      " pasamos por memoria (gc_memoria_erch) y la exit los recoge.
      " ORIGDOC 40 fraude / 41 avería -> serie F + letra del KOFIZ
      gc_memoria_erch       TYPE char30 VALUE 'ZFA_FRAUDES_ERCH',
      gc_origdoc_fraude     TYPE erch-origdoc VALUE '40',
      gc_origdoc_averia     TYPE erch-origdoc VALUE '41',
      " Tipo de factura ATR (correo de Eliza, 27/10): luz 06 anomalía y 11
      " fraude; gas va siempre con tipo 99 y la IA envía en su lugar el
      " tipo de complementaria, AN anomalía y FR fraude
      gc_tipo_atr_anomalia_luz TYPE char2 VALUE '06',
      gc_tipo_atr_fraude_luz   TYPE char2 VALUE '11',
      gc_tipo_atr_anomalia_gas TYPE char2 VALUE 'AN',
      gc_tipo_atr_fraude_gas   TYPE char2 VALUE 'FR',
      " Única validación de facturación cuyo apartado libera la RFC: los
      " fraudes casi siempre son de periodos de hace más de un año
      gc_validacion_ciclo   TYPE erdo-validat_in VALUE 'ZCICLO',

      " Modos de facturación que espera la IA (correo de Eliza, 30/10)
      gc_modo_total         TYPE char30 VALUE 'FACTURACION TOTAL',
      gc_modo_parcial       TYPE char30 VALUE 'FACTURACION PARCIAL',
      " Solo cálculo: SAP calcula pero no factura (Aleix 03/12)
      gc_modo_sim_total     TYPE char30 VALUE 'SIMULACION TOTAL',
      gc_modo_sim_parcial   TYPE char30 VALUE 'SIMULACION PARCIAL',
      " Unidad de los consumos en ZFA_FRAUD_LOG (código interno de T006)
      gc_unidad_kwh         TYPE meins VALUE 'KWH',
      gc_modo_olvido        TYPE char30 VALUE 'DESCARTE - DERECHO AL OLVIDO',
      gc_modo_vulnerable    TYPE char30 VALUE 'DESCARTE - VULNERABILIDAD',
      gc_modo_reposicion    TYPE char30 VALUE 'DESCARTE - REPOSICION',
      gc_modo_tarifa_plana  TYPE char30 VALUE 'DESCARTE - ANOMALIA TP',
      gc_modo_empleado      TYPE char30 VALUE 'DESCARTE - EMPLEADO',
      gc_modo_caducado      TYPE char30 VALUE 'DESCARTE - CADUCADO',
      " Dirección de la instalación en ISU_ADDRESS_PROVIDE
      gc_direccion_instalacion TYPE eadr_type VALUE 'I',
      " Meses de periodicidad sin límite en ZFA_T_CADUCIDAD
      gc_sin_limite         TYPE i VALUE 9999,
      " Status del PDoc (EIDESWTDOC): las facturas ATR de fraude se quedan
      " en 02 hasta que se facturan
      gc_pdoc_error         TYPE eideswtstat VALUE '02',
      gc_pdoc_ok            TYPE eideswtstat VALUE '01'.

    DATA: ms_entrada   TYPE ty_entrada,
          mv_anlage    TYPE anlage,
          mv_vkonto    TYPE vkont_kk,
          mv_sparte    TYPE sparte,
          mv_bukrs     TYPE bukrs,
          mv_kofiz     TYPE ever-kofiz,
          mv_gpartner  TYPE erch-gpartner,
          " Marca de vulnerable en la cuenta contrato (FKKVKP-ZZVULNERABLE_CC)
          mv_vulnerable_cc TYPE fkkvkp-zzvulnerable_cc,
          mv_asmeth    TYPE fkkvkp-asmeth,
          mv_portion   TYPE erch-portion,
          mv_ableinh   TYPE erch-ableinh,
          " Datos del contrato para las validaciones de integridad
          ms_ever      TYPE ty_ever,
          " Factura ATR (paso de proceso de /IDXGC/PRST_INHD)
          mv_proc_ref      TYPE /idxgc/prst_inhd-proc_ref,
          mv_proc_step_ref TYPE /idxgc/prst_inhd-proc_step_ref,
          mt_conceptos TYPE ty_t_conceptos,
          " Líneas del cálculo original tal cual (ERCHZ), para heredar
          " operación, tarifa, unidad, etc. en el cálculo manual
          mt_erchz_original TYPE ty_t_erchz,
          " Cálculo y factura creados: se devuelven aunque luego falle algo,
          " porque el cálculo ya está grabado
          ms_factura   TYPE zfa_s_fraudes_factura,
          " Motivos por los que la factura queda apartada sin liberar
          mv_motivos_apartado TYPE string,
          " Los cálculos originales no cubren todo el periodo: modo PARCIAL
          mv_parcial   TYPE abap_bool,
          " IV_SOLO_CALCULO tal como llega (SAP puede forzar la simulación)
          mv_solo_calculo_ia TYPE xfeld.

    METHODS procesar
      RETURNING VALUE(rs_resultado) TYPE ty_resultado
      RAISING   zcx_fa_fraudes.

    METHODS validar_entrada
      RAISING zcx_fa_fraudes.

    METHODS validar_obligatorios
      RAISING zcx_fa_fraudes.

    METHODS validar_factura_atr
      RAISING zcx_fa_fraudes.

    METHODS validar_integridad
      RAISING zcx_fa_fraudes.

    METHODS validar_caducidad
      RAISING zcx_fa_fraudes.

    METHODS provincia_suministro
      RETURNING VALUE(rv_provincia) TYPE regio
      RAISING   zcx_fa_fraudes.

    METHODS lineas_importe_cero
      RETURNING VALUE(rt_lineas) TYPE ty_t_linea
      RAISING   zcx_fa_fraudes.

    METHODS buscar_calculos_originales
      RETURNING VALUE(rt_calculos) TYPE ty_t_calculos
      RAISING   zcx_fa_fraudes.

    METHODS leer_lineas_calculo
      IMPORTING iv_belnr         TYPE erch-belnr
      RETURNING VALUE(rt_lineas) TYPE ty_t_linea
      RAISING   zcx_fa_fraudes.

    METHODS leer_erchz
      IMPORTING iv_belnr        TYPE erch-belnr
      RETURNING VALUE(rt_erchz) TYPE ty_t_erchz.

    METHODS plantilla_linea
      IMPORTING iv_belzart      TYPE erchz-belzart
      RETURNING VALUE(rs_erchz) TYPE erchz.

    METHODS facturacion_activa
      RETURNING VALUE(rv_activa) TYPE abap_bool.

    METHODS actualizar_pdoc
      RETURNING VALUE(rv_aviso) TYPE string.

    METHODS mensaje_sistema
      RETURNING VALUE(rv_mensaje) TYPE string.

    METHODS indicadores_iva
      IMPORTING it_lineas       TYPE ty_t_linea
      RETURNING VALUE(rt_mwskz) TYPE ty_t_mwskz
      RAISING   zcx_fa_fraudes.

    METHODS lineas_simulacion
      IMPORTING it_lineas        TYPE ty_t_linea
                iv_waers         TYPE waers
      RETURNING VALUE(rt_salida) TYPE zfa_tt_fraudes_linea
      RAISING   zcx_fa_fraudes.

    METHODS calcular_luz
      IMPORTING it_original      TYPE ty_t_linea
      RETURNING VALUE(rt_lineas) TYPE ty_t_linea
      RAISING   zcx_fa_fraudes.

    METHODS calcular_gas
      IMPORTING it_original      TYPE ty_t_linea
      RETURNING VALUE(rt_lineas) TYPE ty_t_linea
      RAISING   zcx_fa_fraudes.

    METHODS leer_conceptos_atr
      RETURNING VALUE(rt_conceptos) TYPE ty_t_concepto_atr
      RAISING   zcx_fa_fraudes.

    METHODS prorratear
      IMPORTING iv_consumo       TYPE ty_cantidad
                it_fracciones    TYPE ty_t_linea
      RETURNING VALUE(rt_lineas) TYPE ty_t_linea
      RAISING   zcx_fa_fraudes.

    METHODS recortar_fechas
      CHANGING ct_lineas TYPE ty_t_linea.

    METHODS fechas_tramo
      IMPORTING it_lineas TYPE ty_t_linea
      EXPORTING ev_ab     TYPE dats
                ev_bis    TYPE dats.

    METHODS dias_solape
      IMPORTING iv_ab          TYPE dats
                iv_bis         TYPE dats
      RETURNING VALUE(rv_dias) TYPE i.

    METHODS aplicar_descuentos
      IMPORTING it_descuentos    TYPE ty_t_linea
                iv_base_original TYPE ty_importe
                iv_base_nueva    TYPE ty_importe
      RETURNING VALUE(rt_lineas) TYPE ty_t_linea.

    METHODS calcular_iee
      IMPORTING it_original     TYPE ty_t_linea
                iv_base         TYPE ty_importe
                iv_consumo      TYPE ty_cantidad
      RETURNING VALUE(rs_linea) TYPE ty_linea
      RAISING   zcx_fa_fraudes.

    METHODS concepto_relacionado
      IMPORTING iv_belzart        TYPE dberchz1-belzart
      RETURNING VALUE(rv_belzart) TYPE dberchz1-belzart
      RAISING   zcx_fa_fraudes.

    METHODS potencia_mayor
      IMPORTING it_original      TYPE ty_t_linea
      RETURNING VALUE(rt_lineas) TYPE ty_t_linea.

    METHODS crear_calculo_manual
      IMPORTING it_lineas TYPE ty_t_linea
      RAISING   zcx_fa_fraudes.

    METHODS facturar
      RETURNING VALUE(rv_apartado) TYPE abap_bool
      RAISING   zcx_fa_fraudes.

    METHODS anular_calculo
      IMPORTING iv_motivo TYPE string
      RAISING   zcx_fa_fraudes.

    METHODS leer_factura
      IMPORTING iv_opbel          TYPE erdk-opbel
      RETURNING VALUE(rs_factura) TYPE ty_factura.

    METHODS registrar_log
      IMPORTING is_resultado TYPE ty_resultado.

    CLASS-METHODS calculos_de
      IMPORTING it_lineas        TYPE ty_t_linea
      RETURNING VALUE(rt_belnrs) TYPE ty_t_belnr.

    CLASS-METHODS informativas
      IMPORTING it_original      TYPE ty_t_linea
      RETURNING VALUE(rt_lineas) TYPE ty_t_linea.

    CLASS-METHODS lineas_tipo
      IMPORTING it_lineas        TYPE ty_t_linea
                iv_tipo          TYPE char2
      RETURNING VALUE(rt_lineas) TYPE ty_t_linea.

    CLASS-METHODS sumar_meses
      IMPORTING iv_fecha        TYPE dats
                iv_meses        TYPE i
      RETURNING VALUE(rv_fecha) TYPE dats.

    CLASS-METHODS sumar_importes
      IMPORTING it_lineas         TYPE ty_t_linea
      RETURNING VALUE(rv_importe) TYPE ty_importe.

ENDCLASS.



CLASS zcl_fa_calculo_fraudes IMPLEMENTATION.

  METHOD ejecutar.

    ms_entrada         = is_entrada.
    mv_solo_calculo_ia = is_entrada-solo_calculo.

    " Hasta que se apruebe la facturación definitiva (reunión 03/12), SAP
    " solo simula, venga como venga IV_SOLO_CALCULO. Se factura solo con
    " ZFA_FRAUDES_FACTURAR = X en STVARV; sin el parámetro, se simula
    IF facturacion_activa( ) = abap_false.
      ms_entrada-solo_calculo = abap_true.
    ENDIF.

    TRY.
        rs_resultado = procesar( ).
      CATCH zcx_fa_fraudes INTO DATA(lx_fraudes).
        ROLLBACK WORK.
        CLEAR rs_resultado.
        rs_resultado-codigo      = lx_fraudes->codigo.
        rs_resultado-descripcion = lx_fraudes->texto.
        IF ms_factura-calculo IS NOT INITIAL.
          APPEND ms_factura TO rs_resultado-facturas.
        ENDIF.
    ENDTRY.

    " 0xxx (factura creada o descarte) es OK; 1xxx y 2xxx son KO
    rs_resultado-resultado = COND #( WHEN rs_resultado-codigo(1) = '0' THEN gc_ok
                                     ELSE gc_ko ).

    " Modo de facturación según el resultado
    " NO TITULAR lo detecta la IA (Aleix 12/11). Los descartes que no
    " están en la lista de la IA (0101, 0102, 0105, 0108, 0112) van
    " sin modo
    rs_resultado-modo = SWITCH #( rs_resultado-codigo
                          WHEN '0000' OR '0001' OR '0003' OR '0004'
                            THEN COND #( WHEN mv_parcial = abap_true THEN gc_modo_parcial
                                         ELSE gc_modo_total )
                          WHEN '0010'
                            THEN COND #( WHEN mv_parcial = abap_true THEN gc_modo_sim_parcial
                                         ELSE gc_modo_sim_total )
                          WHEN '0103' THEN gc_modo_olvido
                          WHEN '0104' THEN gc_modo_vulnerable
                          WHEN '0106' THEN gc_modo_reposicion
                          WHEN '0107' THEN gc_modo_tarifa_plana
                          WHEN '0110' THEN gc_modo_empleado
                          WHEN '0111' THEN gc_modo_caducado ).

    " Graba el log y hace el COMMIT de todo lo anterior
    registrar_log( rs_resultado ).

  ENDMETHOD.


  METHOD procesar.

    DATA: lt_original TYPE ty_t_linea,
          lt_calculo  TYPE ty_t_linea,
          lt_lineas   TYPE ty_t_linea,
          lv_waers    TYPE waers.

    validar_entrada( ).

    " Con el indicador de forzado (sustituye a los antiguos descarte y
    " titular erróneo) se factura a 0 sin pasar por las validaciones de
    " integridad: la IA ya ha decidido que el caso va a 0
    IF ms_entrada-forzado = abap_true.
      lt_lineas = lineas_importe_cero( ).
      rs_resultado-codigo      = '0001'.
      rs_resultado-descripcion = 'Factura a importe 0 (forzada) creada correctamente'.
    ELSE.
      validar_integridad( ).

      " Todos los cálculos que solapan con el periodo: cada tramo se
      " factura con los precios de su cálculo
      DATA(lt_calculos) = buscar_calculos_originales( ).
      LOOP AT lt_calculos INTO DATA(ls_calculo).
        lt_calculo = leer_lineas_calculo( ls_calculo-belnr ).
        APPEND LINES OF lt_calculo TO lt_original.
      ENDLOOP.

      CASE mv_sparte.
        WHEN gc_sparte_luz.
          lt_lineas = calcular_luz( lt_original ).
        WHEN gc_sparte_gas.
          lt_lineas = calcular_gas( lt_original ).
        WHEN OTHERS.
          RAISE EXCEPTION TYPE zcx_fa_fraudes
            EXPORTING codigo = '2002'
                      texto  = |División { mv_sparte } no contemplada|.
      ENDCASE.

      rs_resultado-codigo      = '0000'.
      rs_resultado-descripcion = 'Factura creada correctamente'.
    ENDIF.

    " ERCHZ-TWAERS va vacío en BD: moneda de la sociedad
    SELECT SINGLE waers
      FROM t001
      WHERE bukrs = @mv_bukrs
      INTO @lv_waers.

    " Solo cálculo: se devuelve el detalle, con el IVA, sin grabar nada en
    " SAP (ni cálculo manual ni factura). El total es con IVA, igual que
    " cuando se factura
    IF ms_entrada-solo_calculo = abap_true.
      rs_resultado-codigo      = '0010'.
      rs_resultado-descripcion = 'Cálculo realizado sin facturar'.
      rs_resultado-lineas      = lineas_simulacion( it_lineas = lt_lineas
                                                    iv_waers  = lv_waers ).
      rs_resultado-facturas    = VALUE #( ( consumo     = ms_entrada-consumo_total
                                            importe     = REDUCE #( INIT lv_total TYPE betrw_kk
                                                                    FOR ls_salida IN rs_resultado-lineas
                                                                    NEXT lv_total = lv_total + ls_salida-importe )
                                            waers       = lv_waers
                                            fecha_desde = ms_entrada-fecha_desde
                                            fecha_hasta = ms_entrada-fecha_hasta ) ).
      RETURN.
    ENDIF.

    crear_calculo_manual( lt_lineas ).

    " Apartada y sin poder liberarla (EA05): el documento de impresión es
    " provisional y cambia al liberar, así que no se devuelve
    IF facturar( ) = abap_true.
      rs_resultado-codigo      = '0003'.
      rs_resultado-descripcion = |Factura creada pero apartada por{ mv_motivos_apartado }: revisar y liberar en EA05 (cálculo { ms_factura-calculo })|.
    ENDIF.
    rs_resultado-facturas = VALUE #( ( ms_factura ) ).

    " Factura emitida: el PDoc de la factura ATR pasa a OK. Si no se puede,
    " la factura se queda (ya está contabilizada) y se avisa con 0004
    DATA(lv_aviso) = actualizar_pdoc( ).
    IF lv_aviso IS NOT INITIAL.
      IF rs_resultado-codigo <> '0003'.
        rs_resultado-codigo = '0004'.
      ENDIF.
      rs_resultado-descripcion = |{ rs_resultado-descripcion }. { lv_aviso }|.
    ENDIF.

  ENDMETHOD.


  METHOD validar_entrada.

    DATA: lv_int_ui  TYPE int_ui,
          lv_anlage  TYPE anlage,
          lv_tipo_ok TYPE abap_bool.

    validar_obligatorios( ).

    IF ms_entrada-fecha_desde > ms_entrada-fecha_hasta.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '1007'
                  texto  = 'La fecha desde es posterior a la fecha hasta'.
    ENDIF.

    " Un mismo expediente puede tener varias facturas (Aleix 03/12): no se
    " controla el expediente repetido. Lo que no se repite es el periodo
    " (1009, en buscar_calculos_originales)

    " 1.1 El CUPS existe
    SELECT SINGLE int_ui
      FROM euitrans
      WHERE ext_ui    = @ms_entrada-cups
        AND datefrom <= @ms_entrada-fecha_hasta
        AND dateto   >= @ms_entrada-fecha_desde
      INTO @lv_int_ui.
    IF sy-subrc <> 0.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '1001'
                  texto  = |El CUPS { ms_entrada-cups } no existe en el sistema|.
    ENDIF.

    " 1.2 El contrato existe y su instalación es la del CUPS
    SELECT SINGLE anlage, vkonto, sparte, bukrs, kofiz, einzdat, auszdat,
                  xvera, einzdat_alt, abrsperr
      FROM ever
      WHERE vertrag = @ms_entrada-contrato
      INTO @ms_ever.
    IF sy-subrc <> 0.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '1002'
                  texto  = |El contrato { ms_entrada-contrato } no existe|.
    ENDIF.

    SELECT SINGLE anlage
      FROM euiinstln
      WHERE int_ui    = @lv_int_ui
        AND anlage    = @ms_ever-anlage
        AND datefrom <= @ms_entrada-fecha_hasta
        AND dateto   >= @ms_entrada-fecha_desde
      INTO @lv_anlage.
    IF sy-subrc <> 0.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '1002'
                  texto  = |El CUPS { ms_entrada-cups } no corresponde al contrato { ms_entrada-contrato }|.
    ENDIF.

    " 1.3 Contrato activo en todo el periodo
    IF ms_ever-einzdat > ms_entrada-fecha_desde OR ms_ever-auszdat < ms_entrada-fecha_hasta.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '1003'
                  texto  = |El contrato { ms_entrada-contrato } no está activo en el periodo|.
    ENDIF.

    mv_anlage = ms_ever-anlage.
    mv_vkonto = ms_ever-vkonto.
    mv_sparte = ms_ever-sparte.
    mv_bukrs  = ms_ever-bukrs.
    mv_kofiz  = ms_ever-kofiz.

    " Interlocutor de la cuenta contrato (para la cabecera del cálculo)
    SELECT SINGLE gpart, zzvulnerable_cc, asmeth
      FROM fkkvkp
      WHERE vkont = @mv_vkonto
      INTO (@mv_gpartner, @mv_vulnerable_cc, @mv_asmeth).

    " 1.4 Factura ATR de anomalía o fraude (según la división) y existente
    lv_tipo_ok = SWITCH #( mv_sparte
                   WHEN gc_sparte_luz THEN xsdbool( ms_entrada-tipo_factura_atr = gc_tipo_atr_anomalia_luz OR
                                                    ms_entrada-tipo_factura_atr = gc_tipo_atr_fraude_luz )
                   WHEN gc_sparte_gas THEN xsdbool( ms_entrada-tipo_factura_atr = gc_tipo_atr_anomalia_gas OR
                                                    ms_entrada-tipo_factura_atr = gc_tipo_atr_fraude_gas ) ).
    IF lv_tipo_ok = abap_false.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '1004'
                  texto  = |Tipo de factura ATR { ms_entrada-tipo_factura_atr } no válido (luz 06/11, gas AN/FR)|.
    ENDIF.

    validar_factura_atr( ).

    " 1.5 Consumo ATR vs consumo total: lo controla la IA, que envía ya el
    " consumo a facturar (correo de Eliza del 26/10, confirmado por Aleix)

    " Conceptos de facturación relevantes para la división del contrato
    SELECT *
      FROM zfa_fraud_conc
      WHERE sparte = @mv_sparte
      INTO TABLE @mt_conceptos.

  ENDMETHOD.


  METHOD validar_obligatorios.

    DATA lv_campo TYPE string.

    IF ms_entrada-cups IS INITIAL.
      lv_campo = 'IV_CUPS'.
    ELSEIF ms_entrada-fecha_desde IS INITIAL.
      lv_campo = 'IV_FECHA_DESDE'.
    ELSEIF ms_entrada-fecha_hasta IS INITIAL.
      lv_campo = 'IV_FECHA_HASTA'.
    ELSEIF ms_entrada-consumo_total IS INITIAL.
      lv_campo = 'IV_CONSUMO_TOTAL'.
    ELSEIF ms_entrada-num_factura_atr IS INITIAL.
      lv_campo = 'IV_NUM_FACTURA_ATR'.
    ELSEIF ms_entrada-tipo_factura_atr IS INITIAL.
      lv_campo = 'IV_TIPO_FACTURA_ATR'.
    ELSEIF ms_entrada-contrato IS INITIAL.
      lv_campo = 'IV_CONTRATO_SAP'.
    ELSEIF ms_entrada-id_expediente IS INITIAL.
      lv_campo = 'IV_ID_EXPEDIENTE'.
    ENDIF.

    IF lv_campo IS NOT INITIAL.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '1000'
                  texto  = |El parámetro { lv_campo } es obligatorio|.
    ENDIF.

  ENDMETHOD.


  METHOD validar_factura_atr.

    " Cabecera de la factura ATR recibida, por el índice ZCF
    " (CODIGOFISCALFACTURA). Tiene que ser del CUPS del expediente (Aleix
    " 09/11): en la cabecera va la instalación, que es la del CUPS y el
    " contrato ya validados (EXT_UI de /IDXGC/PRST_CHRG va vacío)
    SELECT proc_ref, proc_step_ref, anlage
      FROM /idxgc/prst_inhd
      WHERE codigofiscalfactura = @ms_entrada-num_factura_atr
      INTO TABLE @DATA(lt_factura).
    IF lt_factura IS INITIAL.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '1004'
                  texto  = |La factura ATR { ms_entrada-num_factura_atr } no existe|.
    ENDIF.

    DELETE lt_factura WHERE anlage <> mv_anlage.
    IF lt_factura IS INITIAL.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '1004'
                  texto  = |La factura ATR { ms_entrada-num_factura_atr } no es del CUPS { ms_entrada-cups }|.
    ENDIF.

    SORT lt_factura BY proc_ref DESCENDING.
    mv_proc_ref      = lt_factura[ 1 ]-proc_ref.
    mv_proc_step_ref = lt_factura[ 1 ]-proc_step_ref.

  ENDMETHOD.


  METHOD validar_integridad.

    DATA: lv_anlage   TYPE anlage,
          lv_operando TYPE ettifn-operand.

    " Solo se comprueba si existe la fila
    DATA: lv_loobj1   TYPE dfkklocks-loobj1,
          lv_contrato TYPE vertrag ##NEEDED,
          lv_partner  TYPE bu_partner ##NEEDED,
          lv_bloqueo  TYPE dfkklocks-loobj1 ##NEEDED.

    " Orígenes de los datos: correos de Aleix del 29/10 y 09/11

    " 2.1 Periodo migrado: contrato traído de otro sistema y periodo
    " anterior a su alta en el sistema antiguo
    IF ms_ever-xvera = abap_true AND ms_entrada-fecha_hasta < ms_ever-einzdat_alt.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '0101'
                  texto  = 'Descarte: periodo migrado (facturado en el sistema antiguo)'.
    ENDIF.

    " 2.2 Exención de impuestos: CIE del contrato vigente en el periodo
    SELECT SINGLE contrato
      FROM zfa_t_cie
      WHERE contrato = @ms_entrada-contrato
        AND ab      <= @ms_entrada-fecha_hasta
        AND bis     >= @ms_entrada-fecha_desde
      INTO @lv_contrato.
    IF sy-subrc = 0.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '0102'
                  texto  = 'Descarte: contrato con exención de impuestos (CIE) en el periodo'.
    ENDIF.

    " 2.3 Derecho al olvido: cliente con solicitud de ofuscación, esté o
    " no procesada (Aleix 09/11)
    SELECT SINGLE partner
      FROM zco_t_ofusc_clie
      WHERE partner = @mv_gpartner
      INTO @lv_partner.
    IF sy-subrc = 0.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '0103'
                  texto  = 'Descarte: cliente con derecho al olvido'.
    ENDIF.

    " 2.4 Vulnerable (marca en la cuenta contrato) o esencial (ZZVITAL de
    " la instalación distinto de 00, vigente en el periodo) (Aleix 09/11)
    SELECT SINGLE zzvital, zzinicio_vital, zzfin_vital
      FROM eanl
      WHERE anlage = @mv_anlage
      INTO @DATA(ls_eanl).
    IF mv_vulnerable_cc IS NOT INITIAL
    OR ( ls_eanl-zzvital IS NOT INITIAL AND ls_eanl-zzvital <> '00'
         AND ls_eanl-zzinicio_vital <= ms_entrada-fecha_hasta
         AND ( ls_eanl-zzfin_vital >= ms_entrada-fecha_desde OR ls_eanl-zzfin_vital IS INITIAL ) ).
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '0104'
                  texto  = 'Descarte: cliente vulnerable o esencial en el periodo'.
    ENDIF.

    " 2.5 Bloqueos: cualquier bloqueo de la cuenta contrato vigente en el
    " periodo, o bloqueo de cálculo en el contrato
    IF ms_ever-abrsperr IS NOT INITIAL.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '0105'
                  texto  = |Descarte: contrato con bloqueo de cálculo ({ ms_ever-abrsperr })|.
    ENDIF.

    lv_loobj1 = |{ mv_vkonto }{ mv_gpartner }|.
    SELECT SINGLE loobj1
      FROM dfkklocks
      WHERE lotyp  = '06'
        AND loobj1 = @lv_loobj1
        AND fdate <= @ms_entrada-fecha_hasta
        AND tdate >= @ms_entrada-fecha_desde
      INTO @lv_bloqueo.
    IF sy-subrc = 0.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '0105'
                  texto  = 'Descarte: cuenta contrato bloqueada en el periodo'.
    ENDIF.


    " 2.6 Operando de reposición activo en el periodo
    " TODO confirmar con Aleix si basta con que exista el operando en el
    " periodo o hay que mirar su valor
    lv_operando = SWITCH #( mv_sparte
                    WHEN gc_sparte_luz THEN gc_operando_repos_luz
                    WHEN gc_sparte_gas THEN gc_operando_repos_gas ).
    SELECT SINGLE anlage
      FROM ettifn
      WHERE anlage  = @mv_anlage
        AND operand = @lv_operando
        AND ab     <= @ms_entrada-fecha_hasta
        AND bis    >= @ms_entrada-fecha_desde
      INTO @lv_anlage.
    IF sy-subrc = 0.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '0106'
                  texto  = 'Descarte: operando de reposición activo en el periodo'.
    ENDIF.

    " 2.7 Tarifa Plana en el periodo: tipo de tarifa de la instalación
    SELECT SINGLE anlage
      FROM eanlh
      WHERE anlage   = @mv_anlage
        AND tariftyp IN ( @gc_tariftyp_plana_luz, @gc_tariftyp_plana_gas )
        AND ab      <= @ms_entrada-fecha_hasta
        AND bis     >= @ms_entrada-fecha_desde
      INTO @lv_anlage.
    IF sy-subrc = 0.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '0107'
                  texto  = 'Descarte: cliente con Tarifa Plana en el periodo'.
    ENDIF.

    " 2.8 Empleado en el periodo: tipo de tarifa de la instalación
    SELECT SINGLE anlage
      FROM eanlh
      WHERE anlage   = @mv_anlage
        AND tariftyp IN ( @gc_tariftyp_emple_luz, @gc_tariftyp_emple_gas )
        AND ab      <= @ms_entrada-fecha_hasta
        AND bis     >= @ms_entrada-fecha_desde
      INTO @lv_anlage.
    IF sy-subrc = 0.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '0110'
                  texto  = 'Descarte: contrato de empleado en el periodo'.
    ENDIF.

    " 2.9 Caducidad por provincia, sector y tipo (David 16/11)
    validar_caducidad( ).

  ENDMETHOD.


  METHOD validar_caducidad.

    " Criterios supuestos por nosotros a falta de respuesta (16/11):
    " - Antigüedad: meses hacia atrás desde hoy. Fuera todo el periodo:
    "   caducado (0111). Fuera solo una parte: parcial (0112).
    " - Periodicidad: máximo de meses refacturables hasta fecha_hasta. Si
    "   el periodo es más largo: parcial (0112).
    " Los parciales (prorrateo y parte a 0) van en la fase 2.
    DATA: lv_antiguedad  TYPE i,
          lv_periodicidad TYPE i.

    DATA(lv_provincia) = provincia_suministro( ).

    SELECT SINGLE *
      FROM zfa_t_caducidad
      WHERE provincia = @lv_provincia
      INTO @DATA(ls_caducidad).
    IF sy-subrc <> 0.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '2010'
                  texto  = |Provincia { lv_provincia } sin parametrizar en ZFA_T_CADUCIDAD|.
    ENDIF.

    DATA(lv_fraude) = xsdbool( ms_entrada-tipo_factura_atr = gc_tipo_atr_fraude_luz OR
                               ms_entrada-tipo_factura_atr = gc_tipo_atr_fraude_gas ).
    IF mv_sparte = gc_sparte_luz.
      lv_antiguedad   = COND #( WHEN lv_fraude = abap_true THEN ls_caducidad-ant_fr_elec
                                ELSE ls_caducidad-ant_an_elec ).
      lv_periodicidad = COND #( WHEN lv_fraude = abap_true THEN ls_caducidad-per_fr_elec
                                ELSE ls_caducidad-per_an_elec ).
    ELSE.
      lv_antiguedad   = COND #( WHEN lv_fraude = abap_true THEN ls_caducidad-ant_fr_gas
                                ELSE ls_caducidad-ant_an_gas ).
      lv_periodicidad = COND #( WHEN lv_fraude = abap_true THEN ls_caducidad-per_fr_gas
                                ELSE ls_caducidad-per_an_gas ).
    ENDIF.

    IF lv_antiguedad < gc_sin_limite.
      DATA(lv_limite) = sumar_meses( iv_fecha = sy-datum
                                     iv_meses = 0 - lv_antiguedad ).
      IF ms_entrada-fecha_hasta < lv_limite.
        RAISE EXCEPTION TYPE zcx_fa_fraudes
          EXPORTING codigo = '0111'
                    texto  = |Descarte: periodo caducado (más de { lv_antiguedad } meses, provincia { lv_provincia })|.
      ENDIF.
      IF ms_entrada-fecha_desde < lv_limite.
        RAISE EXCEPTION TYPE zcx_fa_fraudes
          EXPORTING codigo = '0112'
                    texto  = |Descarte: periodo caducado antes del { lv_limite DATE = USER } (parcial, provincia { lv_provincia })|.
      ENDIF.
    ENDIF.

    IF lv_periodicidad < gc_sin_limite.
      " Primer día que se puede facturar: N meses hasta fecha_hasta
      lv_limite = sumar_meses( iv_fecha = ms_entrada-fecha_hasta
                               iv_meses = 0 - lv_periodicidad ) + 1.
      IF ms_entrada-fecha_desde < lv_limite.
        RAISE EXCEPTION TYPE zcx_fa_fraudes
          EXPORTING codigo = '0112'
                    texto  = |Descarte: el periodo supera { lv_periodicidad } meses (se podría facturar desde el { lv_limite DATE = USER })|.
      ENDIF.
    ENDIF.

  ENDMETHOD.


  METHOD provincia_suministro.

    DATA ls_direccion TYPE eadrdat.

    CALL FUNCTION 'ISU_ADDRESS_PROVIDE'
      EXPORTING
        x_address_type             = gc_direccion_instalacion
        x_anlage                   = mv_anlage
      IMPORTING
        y_eadrdat                  = ls_direccion
      EXCEPTIONS
        not_found                  = 1
        parameter_error            = 2
        object_not_given           = 3
        address_inconsistency      = 4
        installation_inconsistency = 5
        OTHERS                     = 6.
    IF sy-subrc <> 0.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '2010'
                  texto  = |Sin dirección para la instalación { mv_anlage }: { mensaje_sistema( ) }|.
    ENDIF.

    " EADRDAT no trae la región: en España los dos primeros dígitos del
    " código postal son el código oficial de la provincia
    rv_provincia = ls_direccion-post_code1(2).
    IF rv_provincia IS INITIAL.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '2010'
                  texto  = |Sin provincia en la dirección de la instalación { mv_anlage }|.
    ENDIF.

  ENDMETHOD.


  METHOD sumar_meses.

    " Mismo día N meses después (o antes); si ese mes es más corto, su
    " último día
    DATA: lv_meses TYPE i,
          lv_dia   TYPE i,
          lv_ultimo TYPE dats.

    lv_meses = iv_fecha(4) * 12 + iv_fecha+4(2) - 1 + iv_meses.
    lv_dia   = iv_fecha+6(2).

    " Último día del mes destino: día 1 del siguiente menos uno
    lv_ultimo = |{ ( lv_meses + 1 ) DIV 12 WIDTH = 4 ALIGN = RIGHT PAD = '0' }| &&
                |{ ( lv_meses + 1 ) MOD 12 + 1 WIDTH = 2 ALIGN = RIGHT PAD = '0' }01|.
    lv_ultimo = lv_ultimo - 1.

    rv_fecha = |{ lv_meses DIV 12 WIDTH = 4 ALIGN = RIGHT PAD = '0' }| &&
               |{ lv_meses MOD 12 + 1 WIDTH = 2 ALIGN = RIGHT PAD = '0' }01|.
    IF lv_dia > lv_ultimo+6(2).
      rv_fecha = lv_ultimo.
    ELSE.
      rv_fecha+6(2) = iv_fecha+6(2).
    ENDIF.

  ENDMETHOD.


  METHOD lineas_importe_cero.

    DATA: ls_linea    TYPE ty_linea,
          lt_original TYPE ty_t_linea,
          lv_belnr    TYPE erch-belnr.

    " Mismo tratamiento que las reposiciones: se contabiliza el consumo
    " con EREPOS/GREPOS e importe 0
    CASE mv_sparte.
      WHEN gc_sparte_luz.
        ls_linea-belzart = gc_belzart_erepos.
      WHEN gc_sparte_gas.
        ls_linea-belzart = gc_belzart_grepos.
      WHEN OTHERS.
        RAISE EXCEPTION TYPE zcx_fa_fraudes
          EXPORTING codigo = '2002'
                    texto  = |División { mv_sparte } no contemplada|.
    ENDCASE.

    ls_linea-ab       = ms_entrada-fecha_desde.
    ls_linea-bis      = ms_entrada-fecha_hasta.
    ls_linea-cantidad = ms_entrada-consumo_total.
    APPEND ls_linea TO rt_lineas.

    " Las líneas informativas (producto, etc.) se toman del último cálculo
    " del contrato
    SELECT belnr
      FROM erch
      WHERE vertrag    = @ms_entrada-contrato
        AND stornodat  = '00000000'
        AND simulation = @space
      ORDER BY endabrpe DESCENDING
      INTO TABLE @DATA(lt_ultimo)
      UP TO 1 ROWS.
    IF lt_ultimo IS NOT INITIAL.
      lv_belnr = lt_ultimo[ 1 ]-belnr.
      lt_original = leer_lineas_calculo( lv_belnr ).
      lt_original = lineas_tipo( it_lineas = lt_original iv_tipo = gc_tipo_informativa ).
      APPEND LINES OF lt_original TO rt_lineas.
    ENDIF.

  ENDMETHOD.


  METHOD buscar_calculos_originales.

    " Si el CUPS ya tiene un cálculo manual sin anular que solapa con el
    " periodo, aunque sea en parte y de cualquier contrato de la
    " instalación, es periodo ya facturado: gestión manual (Aleix 03/12)
    SELECT SINGLE e~belnr
      FROM erch AS e
      INNER JOIN ever AS v ON v~vertrag = e~vertrag
      WHERE v~anlage     = @mv_anlage
        AND e~begabrpe  <= @ms_entrada-fecha_hasta
        AND e~endabrpe  >= @ms_entrada-fecha_desde
        AND e~stornodat  = '00000000'
        AND e~simulation = @space
        AND e~abrvorg    = @gc_abrvorg_manual
      INTO @DATA(lv_ya_facturado).
    IF sy-subrc = 0.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '1009'
                  texto  = |Periodo ya facturado: factura manual en el periodo (cálculo { lv_ya_facturado })|.
    ENDIF.

    " Cálculos de facturación (ni manuales, ni simulados, ni anulados) que
    " solapan con el periodo. Si son varios, se usan todos (Aleix 01/12:
    " no es descarte)
    SELECT belnr, begabrpe, endabrpe
      FROM erch
      WHERE vertrag     = @ms_entrada-contrato
        AND begabrpe   <= @ms_entrada-fecha_hasta
        AND endabrpe   >= @ms_entrada-fecha_desde
        AND stornodat   = '00000000'
        AND simulation  = @space
        AND abrvorg    <> @gc_abrvorg_manual
      ORDER BY begabrpe
      INTO TABLE @rt_calculos.

    IF rt_calculos IS INITIAL.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '0108'
                  texto  = 'Descarte: no hay cálculo para el periodo'.
    ENDIF.

    " Facturación parcial: los cálculos no cubren todo el periodo del
    " expediente (Aleix 03/12). Los cálculos de un contrato no se solapan
    " entre sí, así que basta con sumar los días de cada uno
    DATA(lv_dias_cubiertos) = REDUCE i( INIT lv_d = 0
                                        FOR ls_calculo IN rt_calculos
                                        NEXT lv_d = lv_d + dias_solape( iv_ab  = ls_calculo-begabrpe
                                                                        iv_bis = ls_calculo-endabrpe ) ).
    mv_parcial = xsdbool( lv_dias_cubiertos < ms_entrada-fecha_hasta - ms_entrada-fecha_desde + 1 ).

  ENDMETHOD.


  METHOD leer_erchz.

    DATA: lr_tabla TYPE REF TO data,
          lv_tabla TYPE tabname.

    FIELD-SYMBOLS: <lt_tabla>     TYPE STANDARD TABLE,
                   <ls_fila>      TYPE any,
                   <lv_belzeile>  TYPE any,
                   <lv_entero>    TYPE any,
                   <lv_decimales> TYPE any,
                   <ls_erchz>     TYPE erchz.

    " Las líneas de cálculo (ERCHZ) se guardan repartidas en DBERCHZ1..8,
    " todas con clave BELNR + BELZEILE. Se juntan en una ERCHZ por línea.
    " TODO si aparece el FM estándar que lee el documento entero en
    " ISU2A_BILL_DOC, usarlo en lugar de esto.
    DO 8 TIMES.
      lv_tabla = |DBERCHZ{ sy-index }|.
      TRY.
          CREATE DATA lr_tabla TYPE STANDARD TABLE OF (lv_tabla).
        CATCH cx_sy_create_data_error.
          " Esa DBERCHZn no existe en este release
          CONTINUE.
      ENDTRY.
      ASSIGN lr_tabla->* TO <lt_tabla>.

      SELECT *
        FROM (lv_tabla)
        WHERE belnr = @iv_belnr
        INTO TABLE @<lt_tabla>.

      LOOP AT <lt_tabla> ASSIGNING <ls_fila>.
        ASSIGN COMPONENT 'BELZEILE' OF STRUCTURE <ls_fila> TO <lv_belzeile>.
        READ TABLE rt_erchz ASSIGNING <ls_erchz>
          WITH KEY belzeile = <lv_belzeile>.
        IF sy-subrc <> 0.
          APPEND INITIAL LINE TO rt_erchz ASSIGNING <ls_erchz>.
        ENDIF.
        MOVE-CORRESPONDING <ls_fila> TO <ls_erchz>.

        " En BD la cantidad va partida en enteros (V_ABRMENGE) y decimales
        " (N_ABRMENGE); en ERCHZ va junta en I_ABRMENGE
        ASSIGN COMPONENT 'V_ABRMENGE' OF STRUCTURE <ls_fila> TO <lv_entero>.
        IF sy-subrc = 0.
          ASSIGN COMPONENT 'N_ABRMENGE' OF STRUCTURE <ls_fila> TO <lv_decimales>.
          <ls_erchz>-i_abrmenge = <lv_entero> + <lv_decimales>.
        ENDIF.
      ENDLOOP.
    ENDDO.

  ENDMETHOD.


  METHOD plantilla_linea.

    DATA: lv_belnr     TYPE erch-belnr,
          lv_parametro TYPE tvarvc-name.

    " Para las líneas que no están en el cálculo original (EREPOS/GREPOS,
    " mínimo del IEE...) se copia una línea real del concepto: operación,
    " tarifa, esquema, unidad, impuesto... El cálculo que sirve de
    " plantilla se configura en STVARV (ZFA_FRAUDES_PLANTILLA_<concepto>)
    " porque DBERCHZ1 no tiene índice por BELZART.
    lv_parametro = |ZFA_FRAUDES_PLANTILLA_{ iv_belzart }|.
    SELECT SINGLE low
      FROM tvarvc
      WHERE name = @lv_parametro
        AND type = 'P'
      INTO @lv_belnr.
    IF sy-subrc <> 0 OR lv_belnr IS INITIAL.
      RETURN.
    ENDIF.

    DATA(lt_erchz) = leer_erchz( lv_belnr ).
    READ TABLE lt_erchz INTO rs_erchz WITH KEY belzart = iv_belzart.

  ENDMETHOD.


  METHOD leer_lineas_calculo.

    DATA ls_linea TYPE ty_linea.

    FIELD-SYMBOLS <ls_erchz> TYPE erchz.

    " Se acumulan las de todos los cálculos leídos (clave BELNR + BELZEILE)
    DATA(lt_erchz) = leer_erchz( iv_belnr ).
    APPEND LINES OF lt_erchz TO mt_erchz_original.

    " Solo interesan las líneas cuyo concepto está en ZFA_FRAUD_CONC.
    " Cantidad en I_ABRMENGE, precio unitario en PREISBTR e importe en
    " NETTOBTR (DBERCHZ3), comprobado con cálculos reales.
    LOOP AT lt_erchz ASSIGNING <ls_erchz>.
      READ TABLE mt_conceptos INTO DATA(ls_concepto)
        WITH KEY belzart = <ls_erchz>-belzart.
      CHECK sy-subrc = 0.

      " Las líneas de abono de una refacturación vienen con cantidad
      " negativa (operación 21xx): no son el cálculo que vale
      CHECK <ls_erchz>-i_abrmenge >= 0 OR ls_concepto-tipo = gc_tipo_descuento.

      ls_linea = VALUE #( belnr    = iv_belnr
                          belzeile = <ls_erchz>-belzeile
                          belzart  = <ls_erchz>-belzart
                          tipo     = ls_concepto-tipo
                          periodo  = ls_concepto-periodo
                          ab       = <ls_erchz>-ab
                          bis      = <ls_erchz>-bis
                          cantidad = <ls_erchz>-i_abrmenge
                          precio   = <ls_erchz>-preisbtr
                          importe  = <ls_erchz>-nettobtr ).
      APPEND ls_linea TO rt_lineas.
    ENDLOOP.

    IF rt_lineas IS INITIAL.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '2001'
                  texto  = |El cálculo { iv_belnr } no tiene conceptos configurados en ZFA_FRAUD_CONC|.
    ENDIF.

  ENDMETHOD.


  METHOD calcular_luz.

    TYPES: BEGIN OF ty_consumo_periodo,
             periodo TYPE char2,
             consumo TYPE ty_cantidad,
           END OF ty_consumo_periodo.

    DATA: lt_energia   TYPE ty_t_linea,
          lt_fraccion  TYPE ty_t_linea,
          lt_consumos  TYPE STANDARD TABLE OF ty_consumo_periodo WITH DEFAULT KEY,
          lt_aux       TYPE ty_t_linea,
          ls_iee       TYPE ty_linea,
          lt_nueva     TYPE ty_t_linea,
          lt_belnrs    TYPE ty_t_belnr,
          lt_orig_calc TYPE ty_t_linea,
          lt_nueva_calc TYPE ty_t_linea,
          lv_consumo   TYPE ty_cantidad,
          lv_consumo_calc TYPE ty_cantidad,
          lv_base      TYPE ty_importe,
          lv_ab        TYPE dats,
          lv_bis       TYPE dats,
          lt_inf       TYPE ty_t_linea,
          lv_hay_datos TYPE abap_bool.

    lt_energia = lineas_tipo( it_lineas = it_original iv_tipo = gc_tipo_energia ).
    IF lt_energia IS INITIAL.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '2002'
                  texto  = 'El cálculo original no tiene conceptos de energía activa'.
    ENDIF.

    lv_consumo = ms_entrada-consumo_total.

    " Energía activa: un único concepto (consumo agrupado) o uno por periodo
    READ TABLE lt_energia TRANSPORTING NO FIELDS WITH KEY periodo = space.
    IF sy-subrc = 0.
      rt_lineas = prorratear( iv_consumo    = lv_consumo
                              it_fracciones = lt_energia ).
    ELSE.
      lt_consumos = VALUE #( ( periodo = 'P1' consumo = ms_entrada-consumo_p1 )
                             ( periodo = 'P2' consumo = ms_entrada-consumo_p2 )
                             ( periodo = 'P3' consumo = ms_entrada-consumo_p3 )
                             ( periodo = 'P4' consumo = ms_entrada-consumo_p4 )
                             ( periodo = 'P5' consumo = ms_entrada-consumo_p5 )
                             ( periodo = 'P6' consumo = ms_entrada-consumo_p6 ) ).

      LOOP AT lt_consumos INTO DATA(ls_consumo) WHERE consumo > 0.
        lv_hay_datos = abap_true.
        lt_fraccion = VALUE #( FOR ls_energia IN lt_energia
                               WHERE ( periodo = ls_consumo-periodo ) ( ls_energia ) ).
        IF lt_fraccion IS INITIAL.
          RAISE EXCEPTION TYPE zcx_fa_fraudes
            EXPORTING codigo = '2002'
                      texto  = |El cálculo original no tiene energía para el periodo { ls_consumo-periodo }|.
        ENDIF.
        lt_aux = prorratear( iv_consumo    = ls_consumo-consumo
                             it_fracciones = lt_fraccion ).
        APPEND LINES OF lt_aux TO rt_lineas.
      ENDLOOP.

      IF lv_hay_datos = abap_false.
        RAISE EXCEPTION TYPE zcx_fa_fraudes
          EXPORTING codigo = '1008'
                    texto  = 'El contrato factura por periodos y no se han informado consumos P1-P6'.
      ENDIF.
    ENDIF.

    " Descuentos e IEE, por cálculo: cada uno sobre su tramo de energía y
    " con su % (el IEE cambió varias veces en 2024)
    " TODO confirmar con Aleix si la base del IEE va antes o después de
    " descuentos
    recortar_fechas( CHANGING ct_lineas = rt_lineas ).
    lt_nueva   = rt_lineas.
    lt_belnrs  = calculos_de( it_original ).
    LOOP AT lt_belnrs INTO DATA(lv_belnr).
      lt_orig_calc  = VALUE #( FOR ls_o IN it_original WHERE ( belnr = lv_belnr ) ( ls_o ) ).
      lt_nueva_calc = VALUE #( FOR ls_n IN lt_nueva WHERE ( belnr = lv_belnr ) ( ls_n ) ).
      CHECK lt_nueva_calc IS NOT INITIAL.

      lt_aux = aplicar_descuentos(
                 it_descuentos    = lineas_tipo( it_lineas = lt_orig_calc iv_tipo = gc_tipo_descuento )
                 iv_base_original = sumar_importes( lineas_tipo( it_lineas = lt_orig_calc
                                                                 iv_tipo   = gc_tipo_energia ) )
                 iv_base_nueva    = sumar_importes( lt_nueva_calc ) ).

      " Descuentos e IEE con las fechas del tramo de su cálculo
      fechas_tramo( EXPORTING it_lineas = lt_nueva_calc
                    IMPORTING ev_ab     = lv_ab
                              ev_bis    = lv_bis ).
      LOOP AT lt_aux ASSIGNING FIELD-SYMBOL(<ls_desc>).
        <ls_desc>-ab  = lv_ab.
        <ls_desc>-bis = lv_bis.
      ENDLOOP.
      APPEND LINES OF lt_aux TO rt_lineas.

      lv_base = sumar_importes( lt_nueva_calc ) + sumar_importes( lt_aux ).
      lv_consumo_calc = REDUCE #( INIT lv_c TYPE ty_cantidad
                                  FOR ls_c IN lt_nueva_calc NEXT lv_c = lv_c + ls_c-cantidad ).
      ls_iee  = calcular_iee( it_original = lt_orig_calc
                              iv_base     = lv_base
                              iv_consumo  = lv_consumo_calc ).
      ls_iee-ab  = lv_ab.
      ls_iee-bis = lv_bis.
      APPEND ls_iee TO rt_lineas.
    ENDLOOP.

    " Líneas informativas (producto, etc.), una vez y del último cálculo, y
    " potencia mayor a importe 0 para que pinte bien la factura. Las dos
    " valen para todo el periodo del expediente
    lt_aux = informativas( it_original ).
    lt_inf = potencia_mayor( it_original ).
    APPEND LINES OF lt_inf TO lt_aux.
    LOOP AT lt_aux ASSIGNING FIELD-SYMBOL(<ls_inf>).
      <ls_inf>-ab  = ms_entrada-fecha_desde.
      <ls_inf>-bis = ms_entrada-fecha_hasta.
    ENDLOOP.
    APPEND LINES OF lt_aux TO rt_lineas.

    recortar_fechas( CHANGING ct_lineas = rt_lineas ).

  ENDMETHOD.


  METHOD calcular_gas.

    DATA: lt_term_variable TYPE ty_t_linea,
          lt_aux           TYPE ty_t_linea,
          lt_atr           TYPE ty_t_concepto_atr,
          lt_nueva         TYPE ty_t_linea,
          lt_belnrs        TYPE ty_t_belnr,
          lt_orig_calc     TYPE ty_t_linea,
          lt_nueva_calc    TYPE ty_t_linea,
          lv_consumo       TYPE ty_cantidad,
          lv_consumo_calc  TYPE ty_cantidad,
          lv_ab            TYPE dats,
          lv_bis           TYPE dats,
          ls_linea         TYPE ty_linea.

    lt_term_variable = lineas_tipo( it_lineas = it_original iv_tipo = gc_tipo_term_variable ).
    IF lt_term_variable IS INITIAL.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '2002'
                  texto  = 'El cálculo original no tiene término variable'.
    ENDIF.

    lv_consumo = ms_entrada-consumo_total.

    " Término variable, prorrateado si hay cambio de precio
    rt_lineas = prorratear( iv_consumo    = lv_consumo
                            it_fracciones = lt_term_variable ).

    " Descuentos e impuesto de hidrocarburos, por cálculo: cada uno sobre
    " su tramo de término variable y con su precio
    recortar_fechas( CHANGING ct_lineas = rt_lineas ).
    lt_nueva  = rt_lineas.
    lt_belnrs = calculos_de( it_original ).
    LOOP AT lt_belnrs INTO DATA(lv_belnr).
      lt_orig_calc  = VALUE #( FOR ls_o IN it_original WHERE ( belnr = lv_belnr ) ( ls_o ) ).
      lt_nueva_calc = VALUE #( FOR ls_n IN lt_nueva WHERE ( belnr = lv_belnr ) ( ls_n ) ).
      CHECK lt_nueva_calc IS NOT INITIAL.

      lt_aux = aplicar_descuentos(
                 it_descuentos    = lineas_tipo( it_lineas = lt_orig_calc iv_tipo = gc_tipo_descuento )
                 iv_base_original = sumar_importes( lineas_tipo( it_lineas = lt_orig_calc
                                                                 iv_tipo   = gc_tipo_term_variable ) )
                 iv_base_nueva    = sumar_importes( lt_nueva_calc ) ).
      " Descuentos e IEH con las fechas del tramo de su cálculo
      fechas_tramo( EXPORTING it_lineas = lt_nueva_calc
                    IMPORTING ev_ab     = lv_ab
                              ev_bis    = lv_bis ).
      LOOP AT lt_aux ASSIGNING FIELD-SYMBOL(<ls_desc>).
        <ls_desc>-ab  = lv_ab.
        <ls_desc>-bis = lv_bis.
      ENDLOOP.
      APPEND LINES OF lt_aux TO rt_lineas.

      " Precio del propio cálculo original, el vigente a su fecha
      " TODO si el original no lo lleva, buscar el precio por fecha
      READ TABLE lt_orig_calc INTO DATA(ls_hidrocarb) WITH KEY tipo = gc_tipo_hidrocarb.
      IF sy-subrc <> 0.
        RAISE EXCEPTION TYPE zcx_fa_fraudes
          EXPORTING codigo = '2002'
                    texto  = |El cálculo { lv_belnr } no tiene impuesto de hidrocarburos|.
      ENDIF.

      lv_consumo_calc = REDUCE #( INIT lv_c TYPE ty_cantidad
                                  FOR ls_c IN lt_nueva_calc NEXT lv_c = lv_c + ls_c-cantidad ).
      CLEAR ls_linea.
      ls_linea-belnr    = ls_hidrocarb-belnr.
      ls_linea-belzeile = ls_hidrocarb-belzeile.
      ls_linea-belzart  = ls_hidrocarb-belzart.
      ls_linea-tipo     = gc_tipo_hidrocarb.
      ls_linea-ab       = lv_ab.
      ls_linea-bis      = lv_bis.
      ls_linea-cantidad = lv_consumo_calc.
      ls_linea-precio   = ls_hidrocarb-precio.
      ls_linea-importe  = lv_consumo_calc * ls_hidrocarb-precio.
      APPEND ls_linea TO rt_lineas.
    ENDLOOP.

    " Líneas informativas (producto, etc.), una vez y del último cálculo,
    " para todo el periodo del expediente
    lt_aux = informativas( it_original ).
    LOOP AT lt_aux ASSIGNING FIELD-SYMBOL(<ls_inf>).
      <ls_inf>-ab  = ms_entrada-fecha_desde.
      <ls_inf>-bis = ms_entrada-fecha_hasta.
    ENDLOOP.
    APPEND LINES OF lt_aux TO rt_lineas.
    recortar_fechas( CHANGING ct_lineas = rt_lineas ).

    " Conceptos 1923 / 1924 de la factura ATR -> PGINTR / PGIRAP
    lt_atr = leer_conceptos_atr( ).
    LOOP AT lt_atr INTO DATA(ls_atr).
      CLEAR ls_linea.
      ls_linea-belzart  = SWITCH #( ls_atr-concepto
                                    WHEN gc_concepto_atr_1923 THEN gc_belzart_pgintr
                                    WHEN gc_concepto_atr_1924 THEN gc_belzart_pgirap ).
      ls_linea-cantidad = 1.
      ls_linea-precio   = ls_atr-importe.
      ls_linea-importe  = ls_atr-importe.
      APPEND ls_linea TO rt_lineas.
    ENDLOOP.

  ENDMETHOD.


  METHOD leer_conceptos_atr.

    DATA: lv_texto   TYPE string,
          ls_importe TYPE ty_concepto_atr.

    " Conceptos repercutibles 1923 / 1924 de la factura ATR (Aleix 29/10).
    " El importe viene en texto (formato del fichero ATR)
    SELECT conceptorepercutible, importetotalconceptorepercutib
      FROM /idxgc/prst_chrg
      WHERE proc_ref             = @mv_proc_ref
        AND proc_step_ref        = @mv_proc_step_ref
        AND conceptorepercutible IN ( @gc_concepto_atr_1923, @gc_concepto_atr_1924 )
      INTO TABLE @DATA(lt_cargos).

    LOOP AT lt_cargos INTO DATA(ls_cargo).
      lv_texto = ls_cargo-importetotalconceptorepercutib.
      REPLACE ALL OCCURRENCES OF ',' IN lv_texto WITH '.'.
      CONDENSE lv_texto NO-GAPS.
      CLEAR ls_importe.
      ls_importe-concepto = ls_cargo-conceptorepercutible.
      TRY.
          ls_importe-importe = lv_texto.
        CATCH cx_sy_conversion_no_number.
          RAISE EXCEPTION TYPE zcx_fa_fraudes
            EXPORTING codigo = '2002'
                      texto  = |Importe no numérico en el concepto ATR { ls_cargo-conceptorepercutible }: { ls_cargo-importetotalconceptorepercutib }|.
      ENDTRY.
      APPEND ls_importe TO rt_conceptos.
    ENDLOOP.

  ENDMETHOD.


  METHOD prorratear.

    DATA: lt_fracciones TYPE ty_t_linea,
          lv_dias       TYPE i,
          lv_dias_total TYPE i,
          lv_asignado   TYPE ty_cantidad.

    FIELD-SYMBOLS <ls_linea> TYPE ty_linea.

    " El cálculo puede repetir la misma fracción (concepto + fechas) en
    " varias líneas; para prorratear cuenta una sola vez
    lt_fracciones = it_fracciones.
    SORT lt_fracciones BY belzart ab bis.
    DELETE ADJACENT DUPLICATES FROM lt_fracciones COMPARING belzart ab bis.

    " El consumo se reparte por los días de cada fracción que caen dentro
    " del periodo del expediente
    LOOP AT lt_fracciones INTO DATA(ls_fraccion).
      lv_dias_total = lv_dias_total + dias_solape( iv_ab  = ls_fraccion-ab
                                                   iv_bis = ls_fraccion-bis ).
    ENDLOOP.

    IF lv_dias_total <= 0.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '2002'
                  texto  = 'Los precios del cálculo original no cubren el periodo del expediente'.
    ENDIF.

    LOOP AT lt_fracciones INTO ls_fraccion.
      lv_dias = dias_solape( iv_ab  = ls_fraccion-ab
                             iv_bis = ls_fraccion-bis ).
      CHECK lv_dias > 0.
      ls_fraccion-cantidad = iv_consumo * lv_dias / lv_dias_total.
      lv_asignado = lv_asignado + ls_fraccion-cantidad.
      APPEND ls_fraccion TO rt_lineas.
    ENDLOOP.

    " Lo que se pierda por redondeo va a la última fracción, para que la
    " suma cuadre exactamente con el consumo
    ASSIGN rt_lineas[ lines( rt_lineas ) ] TO <ls_linea>.
    <ls_linea>-cantidad = <ls_linea>-cantidad + iv_consumo - lv_asignado.

    LOOP AT rt_lineas ASSIGNING <ls_linea>.
      <ls_linea>-importe = <ls_linea>-cantidad * <ls_linea>-precio.
    ENDLOOP.

  ENDMETHOD.


  METHOD recortar_fechas.

    " Las líneas llevan las fechas de la fracción del cálculo original,
    " que puede empezar antes o acabar después del expediente: se dejan
    " dentro del periodo del expediente
    LOOP AT ct_lineas ASSIGNING FIELD-SYMBOL(<ls_linea>).
      IF <ls_linea>-ab IS NOT INITIAL AND <ls_linea>-ab < ms_entrada-fecha_desde.
        <ls_linea>-ab = ms_entrada-fecha_desde.
      ENDIF.
      IF <ls_linea>-bis IS NOT INITIAL AND <ls_linea>-bis > ms_entrada-fecha_hasta.
        <ls_linea>-bis = ms_entrada-fecha_hasta.
      ENDIF.
    ENDLOOP.

  ENDMETHOD.


  METHOD fechas_tramo.

    " Primer y último día de un grupo de líneas (el tramo de un cálculo)
    CLEAR: ev_ab, ev_bis.
    LOOP AT it_lineas INTO DATA(ls_linea).
      IF ev_ab IS INITIAL OR ls_linea-ab < ev_ab.
        ev_ab = ls_linea-ab.
      ENDIF.
      IF ls_linea-bis > ev_bis.
        ev_bis = ls_linea-bis.
      ENDIF.
    ENDLOOP.

  ENDMETHOD.


  METHOD dias_solape.

    DATA: lv_desde TYPE dats,
          lv_hasta TYPE dats.

    lv_desde = COND #( WHEN iv_ab > ms_entrada-fecha_desde THEN iv_ab
                       ELSE ms_entrada-fecha_desde ).
    lv_hasta = COND #( WHEN iv_bis < ms_entrada-fecha_hasta THEN iv_bis
                       ELSE ms_entrada-fecha_hasta ).

    IF lv_hasta >= lv_desde.
      rv_dias = lv_hasta - lv_desde + 1.
    ENDIF.

  ENDMETHOD.


  METHOD aplicar_descuentos.

    DATA ls_linea TYPE ty_linea.

    " Se mantiene la misma proporción descuento / base que en el cálculo
    " original (vale para descuentos en %).
    " TODO revisar con un caso real si algún descuento es en EUR/kWh
    CHECK iv_base_original <> 0.

    LOOP AT it_descuentos INTO DATA(ls_descuento).
      ls_linea          = ls_descuento.
      ls_linea-importe  = iv_base_nueva * ls_descuento-importe / iv_base_original.
      ls_linea-cantidad = 1.
      ls_linea-precio   = ls_linea-importe.
      APPEND ls_linea TO rt_lineas.
    ENDLOOP.

  ENDMETHOD.


  METHOD calcular_iee.

    DATA: lv_factor      TYPE ty_precio,
          lv_base_orig   TYPE ty_importe,
          lv_importe_pct TYPE ty_importe,
          lv_importe_min TYPE ty_importe.

    READ TABLE it_original INTO DATA(ls_iee) WITH KEY tipo = gc_tipo_iee.
    DATA(lv_hay_iee) = xsdbool( sy-subrc = 0 ).
    READ TABLE it_original INTO DATA(ls_iee_min) WITH KEY tipo = gc_tipo_iee_min.
    DATA(lv_hay_min) = xsdbool( sy-subrc = 0 ).

    IF lv_hay_iee = abap_false AND lv_hay_min = abap_false.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '2002'
                  texto  = 'El cálculo original no tiene impuesto eléctrico'.
    ENDIF.

    IF lv_hay_iee = abap_false.
      " TODO el original se facturó con el mínimo y no lleva el %: hay que
      " buscar el factor del IEE vigente a la fecha de creación del cálculo
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '2002'
                  texto  = 'Factor IEE no disponible (original facturado con mínimo)'.
    ENDIF.

    " Factor del IEE en %. La línea de IEE de los cálculos reales no trae
    " precio, solo importe: se saca del original como importe IEE / base,
    " con base = energía + potencia + conceptos BI (bono social).
    " TODO confirmar con Aleix de dónde sale el factor "a fecha de
    " creación del cálculo" (operando o precio) y leerlo de ahí: derivado
    " del importe redondeado puede variar en el último céntimo
    IF ls_iee-precio <> 0.
      lv_factor = ls_iee-precio.
    ELSE.
      " Solo las líneas del cálculo de la línea de IEE
      DATA(lt_mismo_calculo) = VALUE ty_t_linea( FOR ls_orig IN it_original
                                                 WHERE ( belnr = ls_iee-belnr ) ( ls_orig ) ).
      lv_base_orig = sumar_importes( lineas_tipo( it_lineas = lt_mismo_calculo iv_tipo = gc_tipo_energia ) )
                   + sumar_importes( lineas_tipo( it_lineas = lt_mismo_calculo iv_tipo = gc_tipo_potencia ) )
                   + sumar_importes( lineas_tipo( it_lineas = lt_mismo_calculo iv_tipo = gc_tipo_base_iee ) ).
      IF lv_base_orig = 0.
        RAISE EXCEPTION TYPE zcx_fa_fraudes
          EXPORTING codigo = '2002'
                    texto  = 'No se puede calcular el factor IEE: base del cálculo original a 0'.
      ENDIF.
      lv_factor = ls_iee-importe * 100 / lv_base_orig.
    ENDIF.

    lv_importe_pct = iv_base * lv_factor / 100.
    lv_importe_min = iv_consumo * gc_iee_minimo_kwh.

    " Se factura el mayor, reutilizando el concepto del original (la región
    " va en el concepto) o su equivalente de mínimo comunitario. Igual que
    " en los cálculos reales: la línea de IEE solo lleva importe y la de
    " mínimo lleva kWh x 0,001 EUR.
    IF lv_importe_pct >= lv_importe_min.
      rs_linea-belnr    = ls_iee-belnr.
      rs_linea-belzeile = ls_iee-belzeile.
      rs_linea-belzart  = ls_iee-belzart.
      rs_linea-tipo     = gc_tipo_iee.
      rs_linea-importe  = lv_importe_pct.
    ELSE.
      IF lv_hay_min = abap_true.
        rs_linea-belnr    = ls_iee_min-belnr.
        rs_linea-belzeile = ls_iee_min-belzeile.
        rs_linea-belzart  = ls_iee_min-belzart.
      ELSE.
        rs_linea-belzart  = concepto_relacionado( ls_iee-belzart ).
      ENDIF.
      rs_linea-tipo     = gc_tipo_iee_min.
      rs_linea-cantidad = iv_consumo.
      rs_linea-precio   = gc_iee_minimo_kwh.
      rs_linea-importe  = lv_importe_min.
    ENDIF.

  ENDMETHOD.


  METHOD concepto_relacionado.

    READ TABLE mt_conceptos INTO DATA(ls_concepto) WITH KEY belzart = iv_belzart.
    IF sy-subrc = 0.
      rv_belzart = ls_concepto-belzart_rel.
    ENDIF.

    IF rv_belzart IS INITIAL.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '2002'
                  texto  = |Falta en ZFA_FRAUD_CONC el concepto de mínimo de { iv_belzart }|.
    ENDIF.

  ENDMETHOD.


  METHOD potencia_mayor.

    DATA ls_mayor TYPE ty_linea.

    LOOP AT it_original INTO DATA(ls_potencia) WHERE tipo = gc_tipo_potencia.
      IF ls_mayor IS INITIAL OR ls_potencia-cantidad > ls_mayor-cantidad.
        ls_mayor = ls_potencia.
      ENDIF.
    ENDLOOP.

    CHECK ls_mayor IS NOT INITIAL.

    " Se mantiene la potencia (kW) para que se imprima; importe a 0
    ls_mayor-precio  = 0.
    ls_mayor-importe = 0.
    APPEND ls_mayor TO rt_lineas.

  ENDMETHOD.


  METHOD crear_calculo_manual.

    DATA: ls_auto      TYPE isu20_manubill_auto,
          ls_erchz     TYPE erchz,
          ls_new_doc   TYPE isu2a_bill_doc,
          lv_db_update TYPE regen-db_update,
          lv_belzeile  TYPE erchz-belzeile,
          lv_codigo    TYPE char4,
          lv_mensaje   TYPE string,
          lt_lineas    TYPE ty_t_linea,
          lv_origdoc    TYPE erch-origdoc,
          lv_serie_nod  TYPE erch-zserie_nod,
          lv_fecha_oper TYPE erch-zfecha_oper_calc,
          lv_subrc      TYPE sy-subrc.

    FIELD-SYMBOLS <lv_campo> TYPE any.

    " Creación sin diálogo de ISU_S_MANUBILL_CREATE (grupo EA16): sin
    " BILL_DOC_USE no hace nada. Las líneas van en BILL_DOC-IERCHZ y cada
    " una se combina con la cabecera REA16 y se valida como si se
    " tecleara en pantalla (ISU_O_MANUBILL_INPUT).
    ls_auto-bill_doc_use = abap_true.

    " Cabecera. FILL_OBJ_REA16_DATA monta REA16 por cada línea así:
    " X_AUTO-REA16 -> línea ERCHZ -> BILL_DOC-ERCH, con MOVE-CORRESPONDING
    " y en ese orden. Los campos de cabecera (los de ERCH) tienen que ir en
    " BILL_DOC-ERCH: lo que se ponga en REA16 con nombre de ERCH se pisa,
    " aunque ERCH venga vacío. En REA16 solo lo que es propio de pantalla.
    " TODO comparar con un cálculo manual hecho a mano en EA20 (SE16 ERCH)
    " por si hace falta algún campo más de cabecera
    ls_auto-bill_doc-erch-vertrag  = ms_entrada-contrato.
    ls_auto-bill_doc-erch-bukrs    = mv_bukrs.
    ls_auto-bill_doc-erch-sparte   = mv_sparte.
    ls_auto-bill_doc-erch-vkont    = mv_vkonto.
    ls_auto-bill_doc-erch-kofiz    = mv_kofiz.
    ls_auto-bill_doc-erch-gpartner = mv_gpartner.

    " Porción y unidad de lectura: las del último cálculo del contrato
    SELECT portion, ableinh
      FROM erch
      WHERE vertrag   = @ms_entrada-contrato
        AND stornodat = '00000000'
      ORDER BY endabrpe DESCENDING
      INTO TABLE @DATA(lt_ultimo)
      UP TO 1 ROWS.
    IF lt_ultimo IS NOT INITIAL.
      mv_portion = lt_ultimo[ 1 ]-portion.
      mv_ableinh = lt_ultimo[ 1 ]-ableinh.
    ENDIF.

    ls_auto-bill_doc-erch-portion  = mv_portion.
    ls_auto-bill_doc-erch-ableinh  = mv_ableinh.
    ls_auto-bill_doc-erch-abrvorg  = gc_abrvorg_manual.
    ls_auto-bill_doc-erch-hvorg    = gc_hvorg_manual.
    ls_auto-bill_doc-erch-belegart = gc_belegart_manual.
    ls_auto-bill_doc-erch-bergrund = gc_bergrund_manual.
    " Campos Z (ver gc_memoria_erch): misma lógica que el popup de la
    " exit para un ORIGDOC 40-43: serie F + letra del KOFIZ, sin forzar
    " y fecha de operación la de hoy
    lv_origdoc = COND #( WHEN ms_entrada-tipo_factura_atr = gc_tipo_atr_fraude_luz OR
                              ms_entrada-tipo_factura_atr = gc_tipo_atr_fraude_gas
                         THEN gc_origdoc_fraude
                         ELSE gc_origdoc_averia ).
    lv_serie_nod = SWITCH #( mv_kofiz
                             WHEN 'DP' THEN 'FE'     " Península
                             WHEN 'DC' THEN 'FC'     " Canarias
                             WHEN 'DE' THEN 'FI'     " Ceuta
                             WHEN 'DM' THEN 'FM' ).  " Melilla
    IF lv_serie_nod IS INITIAL.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '2006'
                  texto  = |KOFIZ { mv_kofiz } del contrato no válido para la serie del documento oficial|.
    ENDIF.
    lv_fecha_oper = sy-datum.
    ls_auto-bill_doc-erch-origdoc          = lv_origdoc.
    ls_auto-bill_doc-erch-zserie_nod       = lv_serie_nod.
    ls_auto-bill_doc-erch-zfecha_oper_calc = lv_fecha_oper.
    ls_auto-bill_doc-erch-abrdats  = sy-datum.
    ls_auto-bill_doc-erch-belegdat = sy-datum.
    ls_auto-bill_doc-erch-begabrpe = ms_entrada-fecha_desde.
    ls_auto-bill_doc-erch-endabrpe = ms_entrada-fecha_hasta.
    ls_auto-rea16-stichtag         = ms_entrada-fecha_hasta.

    " Las informativas (producto) primero, como las pone la EA20
    lt_lineas = VALUE #( FOR ls_inf IN it_lineas WHERE ( tipo = gc_tipo_informativa ) ( ls_inf ) ).
    lt_lineas = VALUE #( BASE lt_lineas
                         FOR ls_resto IN it_lineas WHERE ( tipo <> gc_tipo_informativa ) ( ls_resto ) ).

    LOOP AT lt_lineas INTO DATA(ls_linea).
      " Se parte de la línea original (misma operación, tarifa, unidad,
      " impuesto...) y solo se cambian fechas, cantidad, precio e importe.
      " La cantidad tiene que ir en I_ABRMENGE: FILL_OBJ_REA16_DATA la pasa
      " a MENGE/ABRMENGE y toma la unidad de MASSBILL.
      CLEAR ls_erchz.
      IF ls_linea-belzeile IS NOT INITIAL.
        READ TABLE mt_erchz_original INTO ls_erchz
          WITH KEY belnr    = ls_linea-belnr
                   belzeile = ls_linea-belzeile.
      ELSE.
        " Línea sin original (EREPOS/GREPOS, mínimo del IEE...): plantilla
        " de una línea real del concepto, con el tipo de tarifa del contrato
        " TODO PGINTR/PGIRAP cuando se sepa de dónde salen
        ls_erchz = plantilla_linea( ls_linea-belzart ).
        READ TABLE mt_erchz_original INTO DATA(ls_contrato) INDEX 1.
        IF sy-subrc = 0.
          ls_erchz-tariftyp = ls_contrato-tariftyp.
        ENDIF.
      ENDIF.
      CLEAR: ls_erchz-belnr.
      lv_belzeile = lv_belzeile + 1.
      ls_erchz-belzeile   = lv_belzeile.
      ls_erchz-belzart    = ls_linea-belzart.
      " Las líneas calculadas sin fechas propias (IEE, mínimo comunitario,
      " conceptos ATR) van con el periodo del expediente
      ls_erchz-ab         = COND #( WHEN ls_linea-ab IS NOT INITIAL THEN ls_linea-ab
                                    ELSE ms_entrada-fecha_desde ).
      ls_erchz-bis        = COND #( WHEN ls_linea-bis IS NOT INITIAL THEN ls_linea-bis
                                    ELSE ms_entrada-fecha_hasta ).
      ls_erchz-i_abrmenge = ls_linea-cantidad.
      ls_erchz-preisbtr   = ls_linea-precio.
      ls_erchz-nettobtr   = ls_linea-importe.
      " Si la línea copiada trae también la cantidad partida (enteros y
      " decimales, formato de BD), se deja coherente con la nueva
      ASSIGN COMPONENT 'V_ABRMENGE' OF STRUCTURE ls_erchz TO <lv_campo>.
      IF sy-subrc = 0.
        <lv_campo> = trunc( ls_linea-cantidad ).
      ENDIF.
      ASSIGN COMPONENT 'N_ABRMENGE' OF STRUCTURE ls_erchz TO <lv_campo>.
      IF sy-subrc = 0.
        <lv_campo> = frac( ls_linea-cantidad ).
      ENDIF.
      APPEND ls_erchz TO ls_auto-bill_doc-ierchz.
    ENDLOOP.

    " TODO confirmar la fecha clave (REA16-STICHTAG) que espera la
    " transacción para un cálculo manual
    EXPORT origdoc          = lv_origdoc
           zserie_nod       = lv_serie_nod
           zfecha_oper_calc = lv_fecha_oper
      TO MEMORY ID gc_memoria_erch.

    CALL FUNCTION 'ISU_S_MANUBILL_CREATE'
      EXPORTING
        x_vertrag      = ms_entrada-contrato
        x_stichtag     = ms_entrada-fecha_hasta
        x_no_dialog    = abap_true
        x_auto         = ls_auto
      IMPORTING
        y_db_update    = lv_db_update
        y_new_bill_doc = ls_new_doc
      EXCEPTIONS
        foreign_lock   = 1
        input_error    = 2
        general_fault  = 3
        bill_lock      = 4
        error_message  = 5
        OTHERS         = 6.
    lv_subrc = sy-subrc.
    FREE MEMORY ID gc_memoria_erch.

    IF lv_subrc <> 0 OR ls_new_doc-erch-belnr IS INITIAL.
      IF sy-msgid IS NOT INITIAL.
        MESSAGE ID sy-msgid TYPE 'E' NUMBER sy-msgno
          WITH sy-msgv1 sy-msgv2 sy-msgv3 sy-msgv4 INTO lv_mensaje.
      ENDIF.
      CASE lv_subrc.
        WHEN 1.
          lv_codigo  = '2005'.
          lv_mensaje = |Contrato bloqueado por otro proceso. { lv_mensaje }|.
        WHEN 4.
          " Bloqueo de facturación del contrato: es el descarte 2.5 del DF
          lv_codigo  = '0105'.
          lv_mensaje = |Descarte: contrato con bloqueo de facturación. { lv_mensaje }|.
        WHEN OTHERS.
          lv_codigo  = '2003'.
          lv_mensaje = |Error creando el cálculo manual. { lv_mensaje }|.
      ENDCASE.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = lv_codigo
                  texto  = lv_mensaje.
    ENDIF.

    " El cálculo va en update task y la facturación hace sus propios
    " COMMIT y lee EITR: se graba ya
    COMMIT WORK AND WAIT.

    " IMPORTE es el total de la factura con impuestos: lo pone facturar
    ms_factura-calculo     = ls_new_doc-erch-belnr.
    ms_factura-consumo     = ms_entrada-consumo_total.
    ms_factura-waers       = VALUE #( ls_auto-bill_doc-ierchz[ 1 ]-twaers OPTIONAL ).
    ms_factura-fecha_desde = ms_entrada-fecha_desde.
    ms_factura-fecha_hasta = ms_entrada-fecha_hasta.

  ENDMETHOD.


  METHOD facturar.

    DATA: lt_eitr   TYPE STANDARD TABLE OF eitr WITH DEFAULT KEY,
          lt_opbel  TYPE STANDARD TABLE OF inv_opbel WITH DEFAULT KEY,
          ls_param  TYPE isu21_invoice_param,
          lv_handle TYPE emsg_gen-handle,
          lv_fikey  TYPE fikey_kk,
          lv_opbel  TYPE erdk-opbel,
          lv_nuevo  TYPE erdk-opbel,
          lv_subrc   TYPE sy-subrc,
          lv_mensaje TYPE bapi_msg,
          ls_erdk   TYPE ty_factura.

    " Solo nuestro cálculo: con XT_EITR informado el FM no selecciona lo
    " pendiente de la cuenta (es lo que hace el popup de la EA19)
    SELECT *
      FROM eitr
      WHERE belnr = @ms_factura-calculo
      INTO TABLE @lt_eitr.
    IF lt_eitr IS INITIAL.
      anular_calculo( |Cálculo { ms_factura-calculo } no pendiente de facturar (EITR)| ).
    ENDIF.

    " Clave de reconciliación del día con el formato que propone la EA19
    " (AAMMDD-001); sin diálogo el FM la abre si no existe
    " TODO confirmar la clave con Aleix / FI-CA
    lv_fikey = |{ sy-datum+2(6) }-001|.

    " Sin diálogo ni resultados: los errores salen por excepción y los
    " mensajes quedan en el log de aplicación que abre el propio FM
    CALL FUNCTION 'ISU_INV_SINGLE_PROCESSING'
      EXPORTING
        x_vkonto       = mv_vkonto
        x_fikey        = lv_fikey
        x_dialog       = space
        x_show_results = space
      TABLES
        xt_eitr        = lt_eitr
        yt_opbel       = lt_opbel
      CHANGING
        xy_param       = ls_param
        xy_handle      = lv_handle
      EXCEPTIONS
        iu_error       = 1
        system_error   = 2
        error_message  = 3
        OTHERS         = 4.
    IF sy-subrc = 0.
      lv_opbel = VALUE #( lt_opbel[ 1 ]-opbel OPTIONAL ).
    ENDIF.
    IF lv_opbel IS INITIAL.
      anular_calculo( |Error al facturar el cálculo { ms_factura-calculo } (ver log SLG1)| ).
    ENDIF.

    ls_erdk = leer_factura( lv_opbel ).

    " El total no cambia al liberar un apartado: se devuelve siempre
    ms_factura-importe = ls_erdk-total_amnt.
    ms_factura-waers   = ls_erdk-total_waer.

    " Apartada por una validación (ZCICLO: ciclo > 1 año, casi siempre en
    " fraudes): se libera ya, la factura tiene que salir contabilizada.
    " Al liberar se borra el documento provisional y se crea otro con
    " número nuevo, que es el que se devuelve (como el botón de la EA05)
    IF ls_erdk-tobreleasd IS NOT INITIAL.
      " Solo si todos los apartados pendientes son de ZCICLO: cualquier
      " otra validación o un apartado manual se deja para revisar en EA05
      SELECT validat_in, manouts_in
        FROM erdo
        WHERE opbel   = @lv_opbel
          AND frei_am = '00000000'
        INTO TABLE @DATA(lt_apartados).
      LOOP AT lt_apartados INTO DATA(ls_apartado)
           WHERE validat_in <> gc_validacion_ciclo OR manouts_in IS NOT INITIAL.
        mv_motivos_apartado = |{ mv_motivos_apartado } { ls_apartado-validat_in }{ ls_apartado-manouts_in }|.
      ENDLOOP.
      IF lt_apartados IS INITIAL.
        mv_motivos_apartado = ' motivo desconocido (sin ERDO)'.
      ENDIF.
      IF mv_motivos_apartado IS NOT INITIAL.
        rv_apartado = abap_true.
        RETURN.
      ENDIF.

      " En una sesión nueva (DESTINATION 'NONE'): en la misma sesión que
      " la facturación el FM estándar da SYSTEM_ERROR; en una sesión limpia
      " (EA05, SE37) libera bien. Antes se sueltan los bloqueos de esta
      " sesión (todo está ya grabado) para que no choquen con los suyos.
      CALL FUNCTION 'DEQUEUE_ALL'.
      CALL FUNCTION 'ZFA_FM_FRAUDES_LIBERAR'
        DESTINATION 'NONE'
        EXPORTING
          iv_opbel              = lv_opbel
        IMPORTING
          ev_new_opbel          = lv_nuevo
          ev_subrc              = lv_subrc
          ev_mensaje            = lv_mensaje
        EXCEPTIONS
          system_failure        = 1 MESSAGE lv_mensaje
          communication_failure = 2 MESSAGE lv_mensaje
          OTHERS                = 3.
      IF sy-subrc <> 0.
        lv_subrc = sy-subrc.
        lv_mensaje = |RFC: { lv_mensaje }|.
      ENDIF.
      " Si falla o se libera en fondo (sin número nuevo) queda apartada
      " para liberarla a mano en la EA05
      IF lv_subrc <> 0 OR lv_nuevo IS INITIAL.
        IF lv_subrc = 0.
          lv_mensaje = 'liberación en fondo, sin documento nuevo'.
        ENDIF.
        mv_motivos_apartado = | { gc_validacion_ciclo } (error al liberar, subrc { lv_subrc }: { lv_mensaje })|.
        rv_apartado = abap_true.
        RETURN.
      ENDIF.
      lv_opbel = lv_nuevo.
      ls_erdk  = leer_factura( lv_opbel ).
    ENDIF.

    ms_factura-factura     = lv_opbel.
    ms_factura-doc_oficial = ls_erdk-exbel.

  ENDMETHOD.


  METHOD anular_calculo.

    DATA lv_calculo TYPE erch-belnr.

    " Si no se puede facturar se borra el cálculo manual (Aleix: devolver
    " error y anular el cálculo): así un reintento del expediente no se
    " encuentra con dos cálculos en el periodo. Hace COMMIT él mismo y no
    " deja borrar un cálculo ya facturado.
    lv_calculo = ms_factura-calculo.
    CALL FUNCTION 'ISU_S_MANUBILL_DELETE'
      EXPORTING
        x_belnr       = lv_calculo
        x_stichtag    = ms_entrada-fecha_hasta
        x_no_dialog   = abap_true
      EXCEPTIONS
        not_found     = 1
        foreign_lock  = 2
        cancelled     = 3
        general_fault = 4
        error_message = 5
        OTHERS        = 6.
    IF sy-subrc = 0.
      CLEAR ms_factura.
      RAISE EXCEPTION TYPE zcx_fa_fraudes
        EXPORTING codigo = '2007'
                  texto  = |{ iv_motivo }. Cálculo { lv_calculo } borrado|.
    ENDIF.

    RAISE EXCEPTION TYPE zcx_fa_fraudes
      EXPORTING codigo = '2008'
                texto  = |{ iv_motivo }. No se ha podido borrar el cálculo { lv_calculo }: borrarlo en EA16|.

  ENDMETHOD.


  METHOD facturacion_activa.

    " Interruptor de facturación definitiva. Sin el parámetro o vacío, se
    " simula siempre: así producción arranca simulando aunque no se cree
    SELECT SINGLE low
      FROM tvarvc
      WHERE name = 'ZFA_FRAUDES_FACTURAR'
        AND type = 'P'
      INTO @DATA(lv_valor).
    rv_activa = xsdbool( sy-subrc = 0 AND lv_valor = abap_true ).

  ENDMETHOD.


  METHOD actualizar_pdoc.

    DATA: lo_pdoc   TYPE REF TO cl_isu_ide_switchdoc,
          lv_status TYPE eideswtstat.

    " PROC_REF de /IDXGC/PRST_INHD = EIDESWTDOC-SWITCHNUM. En modo
    " modificar, que es el que exige SET_STATUS
    cl_isu_ide_switchdoc=>select(
      EXPORTING
        x_switchnum     = mv_proc_ref
        x_wmode         = cl_isu_wmode=>co_change
      RECEIVING
        y_switchdoc     = lo_pdoc
      EXCEPTIONS
        not_found       = 1
        parameter_error = 2
        not_unique      = 3
        general_fault   = 4
        foreign_lock    = 5
        not_authorized  = 6
        OTHERS          = 7 ).
    IF sy-subrc <> 0.
      rv_aviso = |PDoc { mv_proc_ref } no actualizado: { mensaje_sistema( ) }|.
      RETURN.
    ENDIF.

    lo_pdoc->get_status(
      IMPORTING
        y_status = lv_status
      EXCEPTIONS
        OTHERS   = 1 ).
    IF sy-subrc <> 0.
      rv_aviso = |PDoc { mv_proc_ref } no actualizado: { mensaje_sistema( ) }|.
    ELSEIF lv_status = gc_pdoc_ok.
      " Ya estaba bien: nada que hacer
    ELSEIF lv_status <> gc_pdoc_error.
      rv_aviso = |PDoc { mv_proc_ref } en status { lv_status }: no se cambia|.
    ELSE.
      lo_pdoc->set_status(
        EXPORTING
          x_status        = gc_pdoc_ok
        EXCEPTIONS
          OTHERS          = 1 ).
      IF sy-subrc = 0.
        " SAVE no hace COMMIT por defecto (X_NO_COMMIT = X)
        lo_pdoc->save(
          EXCEPTIONS
            OTHERS = 1 ).
      ENDIF.
      IF sy-subrc = 0.
        COMMIT WORK AND WAIT.
      ELSE.
        rv_aviso = |PDoc { mv_proc_ref } no actualizado: { mensaje_sistema( ) }|.
      ENDIF.
    ENDIF.

    lo_pdoc->close( ).

  ENDMETHOD.


  METHOD mensaje_sistema.

    IF sy-msgid IS INITIAL.
      rv_mensaje = |error { sy-subrc }|.
      RETURN.
    ENDIF.
    MESSAGE ID sy-msgid TYPE 'E' NUMBER sy-msgno
      WITH sy-msgv1 sy-msgv2 sy-msgv3 sy-msgv4 INTO rv_mensaje.
    rv_mensaje = |{ sy-msgid } { sy-msgno } { rv_mensaje }|.

  ENDMETHOD.


  METHOD indicadores_iva.

    " Réplica del evento R413 (ZFA_FM_ISU_SAMPLE_R413), que es quien fija
    " el IVA al facturar. El cálculo manual va sin ZRECT_FORZADO, así que
    " la fecha fiscal es la de contabilización: hoy.
    " Fuera la validación V3 del R413 (cambio de IEE/IEH entre la fecha
    " de operación y la fiscal): para nosotros son la misma.
    DATA: lt_te011    TYPE STANDARD TABLE OF te011 WITH DEFAULT KEY,
          lt_transt   TYPE STANDARD TABLE OF zfa_t_ek02transt WITH DEFAULT KEY,
          ls_erchz    TYPE erchz,
          ls_erchz_cnae TYPE erchz,
          lv_ermwskz  TYPE erchz-ermwskz,
          lv_mwskz    TYPE mwskz,
          lv_mes_ant  TYPE datum,
          lv_omie     TYPE epreih-preisbtr,
          lv_natpers  TYPE but000-natpers,
          lv_cnae     TYPE string,
          " S/N como en el R413: potencia <= 10, OMIE > 45, persona física
          lv_cond1    TYPE char1 VALUE 'S',
          lv_cond2    TYPE char1 VALUE 'N',
          lv_cond3    TYPE char1 VALUE 'S'.

    DATA(lv_taxdate) = sy-datum.

    SELECT *
      FROM te011
      WHERE ab  <= @lv_taxdate
        AND bis >= @lv_taxdate
      INTO TABLE @lt_te011.

    SELECT *
      FROM zfa_t_ek02transt
      WHERE ab  <= @lv_taxdate
        AND bis >= @lv_taxdate
      INTO TABLE @lt_transt.

    " Condiciones del transitorio (solo luz, igual que el R413)
    IF lt_transt IS NOT INITIAL AND mv_sparte = gc_sparte_luz.

      LOOP AT it_lineas INTO DATA(ls_linea) WHERE cantidad > 10.
        CHECK ls_linea-belzart(5) = 'EPOTP'.
        READ TABLE mt_erchz_original INTO ls_erchz
          WITH KEY belnr = ls_linea-belnr belzeile = ls_linea-belzeile.
        IF sy-subrc = 0 AND ls_erchz-buchrel = abap_true.
          lv_cond1 = 'N'.
          EXIT.
        ENDIF.
      ENDLOOP.

      " OMIE del mes anterior al fin del consumo
      lv_mes_ant = ms_entrada-fecha_hasta.
      lv_mes_ant+6(2) = '01'.
      lv_mes_ant = lv_mes_ant - 1.
      SELECT SINGLE preisbtr
        FROM epreih
        WHERE preis    = 'E_OMIEMES'
          AND abdatum  <= @lv_mes_ant
          AND bisdatum >= @lv_mes_ant
        INTO @lv_omie.
      IF sy-subrc <> 0.
        RAISE EXCEPTION TYPE zcx_fa_fraudes
          EXPORTING codigo = '2009'
                    texto  = |No hay precio E_OMIEMES a { lv_mes_ant DATE = USER }|.
      ENDIF.
      IF lv_omie > 45.
        lv_cond2 = 'S'.
      ENDIF.

      " Persona física: por el CNAE si el cálculo lo trae; si no, por BP
      SELECT SINGLE natpers
        FROM but000
        WHERE partner = @mv_gpartner
        INTO @lv_natpers.
      lv_cond3 = COND #( WHEN lv_natpers = abap_true THEN 'S' ELSE 'N' ).
      LOOP AT it_lineas INTO ls_linea WHERE belzart = 'ECNAE' OR belzart = 'GCNAE'.
        READ TABLE mt_erchz_original INTO ls_erchz_cnae
          WITH KEY belnr = ls_linea-belnr belzeile = ls_linea-belzeile.
        IF sy-subrc = 0 AND ls_erchz_cnae-ztext IS NOT INITIAL.
          lv_cnae = condense( CONV string( ls_erchz_cnae-ztext ) ).
          lv_cond3 = COND #( WHEN lv_cnae = '9810' OR lv_cnae = '9820' THEN 'S' ELSE 'N' ).
        ENDIF.
        EXIT.
      ENDLOOP.
    ENDIF.

    LOOP AT it_lineas INTO ls_linea.
      CLEAR: ls_erchz, lv_mwskz.
      IF ls_linea-belzeile IS NOT INITIAL.
        READ TABLE mt_erchz_original INTO ls_erchz
          WITH KEY belnr = ls_linea-belnr belzeile = ls_linea-belzeile.
      ELSE.
        ls_erchz = plantilla_linea( ls_linea-belzart ).
      ENDIF.

      " Las líneas que no se contabilizan no llevan IVA
      IF ls_erchz-buchrel = abap_true.
        CALL FUNCTION 'ISU_TAX_DETERMINE_CODE_SELECT'
          EXPORTING
            x_applk      = gc_applk_isu
            x_bukrs      = mv_bukrs
            x_sparte     = mv_sparte
            x_kofiz      = mv_kofiz
            x_hvorg      = gc_hvorg_manual
            x_tvorg      = ls_erchz-tvorg
            x_asmeth     = mv_asmeth
          IMPORTING
            y_ermwskz    = lv_ermwskz
          EXCEPTIONS
            not_found    = 1
            system_error = 2
            OTHERS       = 3.
        IF sy-subrc <> 0.
          RAISE EXCEPTION TYPE zcx_fa_fraudes
            EXPORTING codigo = '2009'
                      texto  = |Sin determinación de IVA para { ls_linea-belzart } (operación { ls_erchz-tvorg })|.
        ENDIF.

        READ TABLE lt_te011 INTO DATA(ls_te011) WITH KEY ermwskz = lv_ermwskz.
        IF sy-subrc <> 0.
          RAISE EXCEPTION TYPE zcx_fa_fraudes
            EXPORTING codigo = '2009'
                      texto  = |Sin entrada en TE011 para { lv_ermwskz } a { lv_taxdate DATE = USER }|.
        ENDIF.
        lv_mwskz = ls_te011-mwskz.

        " IVA reducido del transitorio si se cumplen sus condiciones
        LOOP AT lt_transt INTO DATA(ls_transt)
          WHERE tvorg   = ls_erchz-tvorg
            AND ermwskz = lv_ermwskz.
          IF NOT ( ( ls_transt-condicion1 = abap_true AND lv_cond1 = 'N' ) OR
                   ( ls_transt-condicion2 = abap_true AND lv_cond2 = 'N' ) OR
                   ( ls_transt-condicion3 = abap_true AND lv_cond3 = 'N' ) ).
            lv_mwskz = ls_transt-mwskz.
          ENDIF.
          EXIT.
        ENDLOOP.
      ENDIF.

      APPEND lv_mwskz TO rt_mwskz.
    ENDLOOP.

  ENDMETHOD.


  METHOD lineas_simulacion.

    TYPES: BEGIN OF ty_base_iva,
             mwskz TYPE erchz-mwskz,
             base  TYPE ty_importe,
           END OF ty_base_iva.

    DATA: lt_bases   TYPE STANDARD TABLE OF ty_base_iva WITH DEFAULT KEY,
          ls_salida  TYPE zfa_s_fraudes_linea,
          lv_mwskz   TYPE mwskz,
          lt_mwdat   TYPE STANDARD TABLE OF rtax1u15 WITH DEFAULT KEY,
          lv_base    TYPE wrbtr,
          lv_cuota   TYPE wrbtr.

    FIELD-SYMBOLS <ls_base> TYPE ty_base_iva.

    " Un indicador por línea, en el mismo orden
    DATA(lt_mwskz) = indicadores_iva( it_lineas ).

    LOOP AT it_lineas INTO DATA(ls_linea).
      lv_mwskz = lt_mwskz[ sy-tabix ].

      ls_salida = VALUE #( belzart  = ls_linea-belzart
                           tipo     = ls_linea-tipo
                           desde    = COND #( WHEN ls_linea-ab IS NOT INITIAL THEN ls_linea-ab
                                              ELSE ms_entrada-fecha_desde )
                           hasta    = COND #( WHEN ls_linea-bis IS NOT INITIAL THEN ls_linea-bis
                                              ELSE ms_entrada-fecha_hasta )
                           cantidad = ls_linea-cantidad
                           precio   = ls_linea-precio
                           importe  = ls_linea-importe
                           mwskz    = lv_mwskz
                           waers    = iv_waers ).
      APPEND ls_salida TO rt_salida.

      IF lv_mwskz IS NOT INITIAL.
        READ TABLE lt_bases ASSIGNING <ls_base> WITH KEY mwskz = lv_mwskz.
        IF sy-subrc <> 0.
          APPEND VALUE #( mwskz = lv_mwskz ) TO lt_bases ASSIGNING <ls_base>.
        ENDIF.
        <ls_base>-base = <ls_base>-base + ls_linea-importe.
      ENDIF.
    ENDLOOP.

    " IVA sobre la suma de cada indicador, como en la factura. Una línea
    " de tipo IV por indicador: base en CANTIDAD, % en PRECIO y cuota
    LOOP AT lt_bases ASSIGNING <ls_base> WHERE base <> 0.
      lv_base = <ls_base>-base.
      CLEAR: lv_cuota, lt_mwdat.
      CALL FUNCTION 'CALCULATE_TAX_FROM_NET_AMOUNT'
        EXPORTING
          i_bukrs           = mv_bukrs
          i_mwskz           = <ls_base>-mwskz
          i_waers           = iv_waers
          i_wrbtr           = lv_base
        IMPORTING
          e_fwste           = lv_cuota
        TABLES
          t_mwdat           = lt_mwdat
        EXCEPTIONS
          OTHERS            = 1.
      IF sy-subrc <> 0.
        RAISE EXCEPTION TYPE zcx_fa_fraudes
          EXPORTING codigo = '2009'
                    texto  = |No se ha podido calcular el IVA del indicador { <ls_base>-mwskz }|.
      ENDIF.

      APPEND VALUE #( tipo     = gc_tipo_iva
                      desde    = ms_entrada-fecha_desde
                      hasta    = ms_entrada-fecha_hasta
                      cantidad = <ls_base>-base
                      precio   = VALUE #( lt_mwdat[ 1 ]-msatz OPTIONAL )
                      importe  = lv_cuota
                      mwskz    = <ls_base>-mwskz
                      waers    = iv_waers ) TO rt_salida.
    ENDLOOP.

  ENDMETHOD.


  METHOD leer_factura.

    " La facturación y la liberación hacen COMMIT sin esperar a la
    " actualización: se reintenta unos segundos hasta que esté en BD
    DO 10 TIMES.
      SELECT SINGLE exbel, tobreleasd, total_amnt, total_waer
        FROM erdk
        WHERE opbel = @iv_opbel
        INTO CORRESPONDING FIELDS OF @rs_factura.
      IF sy-subrc = 0.
        RETURN.
      ENDIF.
      WAIT UP TO 1 SECONDS.
    ENDDO.

  ENDMETHOD.


  METHOD registrar_log.

    " Una fila por ejecución con todas las entradas y salidas (Aleix
    " 26/11). Los campos se llaman como los parámetros de la RFC (los de
    " ET_FACTURAS con EV_); las líneas de ET_LINEAS, en ZFA_FRAUD_LOG_L
    DATA: ls_log    TYPE zfa_fraud_log,
          lt_lineas TYPE STANDARD TABLE OF zfa_fraud_log_l WITH DEFAULT KEY,
          ls_linea  TYPE zfa_fraud_log_l,
          lv_grabado TYPE abap_bool.

    " Entrada
    ls_log-iv_id_expediente    = ms_entrada-id_expediente.
    ls_log-iv_cups             = ms_entrada-cups.
    ls_log-iv_fecha_desde      = ms_entrada-fecha_desde.
    ls_log-iv_fecha_hasta      = ms_entrada-fecha_hasta.
    ls_log-iv_consumo_p1       = ms_entrada-consumo_p1.
    ls_log-iv_consumo_p2       = ms_entrada-consumo_p2.
    ls_log-iv_consumo_p3       = ms_entrada-consumo_p3.
    ls_log-iv_consumo_p4       = ms_entrada-consumo_p4.
    ls_log-iv_consumo_p5       = ms_entrada-consumo_p5.
    ls_log-iv_consumo_p6       = ms_entrada-consumo_p6.
    ls_log-iv_consumo_total    = ms_entrada-consumo_total.
    ls_log-iv_num_factura_atr  = ms_entrada-num_factura_atr.
    ls_log-iv_tipo_factura_atr = ms_entrada-tipo_factura_atr.
    ls_log-iv_contrato_sap     = ms_entrada-contrato.
    ls_log-iv_forzado          = ms_entrada-forzado.
    " Lo que pidió la IA; si SAP ha forzado la simulación se ve en el modo
    ls_log-iv_solo_calculo     = mv_solo_calculo_ia.

    " Salida
    ls_log-ev_resultado        = is_resultado-resultado.
    ls_log-ev_codigo           = is_resultado-codigo.
    ls_log-ev_descripcion      = is_resultado-descripcion.
    ls_log-ev_modo_facturacion = is_resultado-modo.

    READ TABLE is_resultado-facturas INTO DATA(ls_factura) INDEX 1.
    IF sy-subrc = 0.
      ls_log-ev_factura          = ls_factura-factura.
      ls_log-ev_calculo          = ls_factura-calculo.
      ls_log-ev_doc_oficial      = ls_factura-doc_oficial.
      ls_log-ev_consumo          = ls_factura-consumo.
      ls_log-ev_importe          = ls_factura-importe.
      ls_log-ev_waers            = ls_factura-waers.
      ls_log-ev_fecha_desde      = ls_factura-fecha_desde.
      ls_log-ev_fecha_hasta      = ls_factura-fecha_hasta.
    ENDIF.

    " Otros datos de la ejecución
    ls_log-proc_ref            = mv_proc_ref.
    ls_log-uname               = sy-uname.
    " Unidad de los consumos (luz y gas llegan en kWh)
    ls_log-unidad              = gc_unidad_kwh.

    " Clave expediente + fecha + hora (al segundo). Si el mismo expediente
    " ya tiene una fila en ese segundo (p. ej. un reintento), se espera un
    " segundo y se graba con la hora nueva
    DO 3 TIMES.
      GET TIME.
      ls_log-fecha = sy-datum.
      ls_log-hora  = sy-uzeit.
      INSERT zfa_fraud_log FROM ls_log.
      IF sy-subrc = 0.
        lv_grabado = abap_true.
        EXIT.
      ENDIF.
      WAIT UP TO 1 SECONDS.
    ENDDO.

    IF lv_grabado = abap_true.
      LOOP AT is_resultado-lineas INTO DATA(ls_salida).
        CLEAR ls_linea.
        MOVE-CORRESPONDING ls_salida TO ls_linea.
        ls_linea-iv_id_expediente = ls_log-iv_id_expediente.
        ls_linea-fecha            = ls_log-fecha.
        ls_linea-hora             = ls_log-hora.
        ls_linea-posicion         = sy-tabix.
        APPEND ls_linea TO lt_lineas.
      ENDLOOP.
      IF lt_lineas IS NOT INITIAL.
        INSERT zfa_fraud_log_l FROM TABLE lt_lineas.
      ENDIF.
    ENDIF.
    COMMIT WORK AND WAIT.

  ENDMETHOD.


  METHOD calculos_de.
    " Cálculos originales distintos de las líneas, en el orden en que vienen
    LOOP AT it_lineas INTO DATA(ls_linea).
      READ TABLE rt_belnrs TRANSPORTING NO FIELDS WITH KEY table_line = ls_linea-belnr.
      IF sy-subrc <> 0.
        APPEND ls_linea-belnr TO rt_belnrs.
      ENDIF.
    ENDLOOP.
  ENDMETHOD.


  METHOD informativas.
    " Producto y demás líneas informativas: una por concepto, la del
    " cálculo más reciente
    rt_lineas = lineas_tipo( it_lineas = it_original iv_tipo = gc_tipo_informativa ).
    SORT rt_lineas BY belzart ASCENDING bis DESCENDING.
    DELETE ADJACENT DUPLICATES FROM rt_lineas COMPARING belzart.
  ENDMETHOD.


  METHOD lineas_tipo.
    rt_lineas = VALUE #( FOR ls_linea IN it_lineas WHERE ( tipo = iv_tipo ) ( ls_linea ) ).
  ENDMETHOD.


  METHOD sumar_importes.
    rv_importe = REDUCE #( INIT lv_suma TYPE ty_importe
                           FOR ls_linea IN it_lineas
                           NEXT lv_suma = lv_suma + ls_linea-importe ).
  ENDMETHOD.

ENDCLASS.
