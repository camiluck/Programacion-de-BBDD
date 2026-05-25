-- *** DEFINICION DE VARIABLES BIND ***
VARIABLE b_nro_cliente       NUMBER
VARIABLE b_nro_solic_credito NUMBER
VARIABLE b_cant_cuotas       NUMBER

-- *** ASIGNACION DE VALORES A LAS VARIABLES BIND ***
-- | Cliente                         | nro_cliente | nro_solic | cuotas |
-- | LEONARDO ANDRES AREVALO DUARTE  |     119     |   3004    |   1    |
-- | JULIAN PAUL ARRIAGADA LUJAN     |      13     |   2004    |   3    |
-- | SEBASTIAN ABELLI MORENO         |      15     |   2005    |   2    |
-- | ANDREA LOPEZ GUAJARDO           |      14     |   3008    |   1    |
-- | KAREN SOFIA PRADENAS MANDIOLA   |      48     |   3001    |   1    |

BEGIN
    :b_nro_cliente       := 13;   -- cambias este numero
    :b_nro_solic_credito := 2004; -- y este
    :b_cant_cuotas       := 3;    -- y este
END;
/

-- ============================================================
-- BLOQUE PL/SQL ANONIMO PRINCIPAL
-- ============================================================
DECLARE
    -- Variables para datos del cliente
    v_nombre_cliente    VARCHAR2(150);

    -- Variables para datos del credito
    v_cod_credito       CREDITO_CLIENTE.cod_credito%TYPE;
    v_nombre_credito    CREDITO.nombre_credito%TYPE;

    -- Variables para la ultima cuota del credito
    v_ultimo_nro_cuota  CUOTA_CREDITO_CLIENTE.nro_cuota%TYPE;
    v_ultima_fecha_venc CUOTA_CREDITO_CLIENTE.fecha_venc_cuota%TYPE;
    v_ultimo_valor      CUOTA_CREDITO_CLIENTE.valor_cuota%TYPE;

    -- Variables para calcular las nuevas cuotas
    v_tasa_interes      NUMBER := 0;
    v_monto_nueva_cuota NUMBER := 0;
    v_nueva_fecha       DATE;
    v_nuevo_nro_cuota   NUMBER;

    -- Variable para verificar creditos del anio anterior
    v_creditos_anio_ant NUMBER := 0;

    -- Variable de control del loop
    v_i                 NUMBER := 1;

BEGIN
    -- *** PASO 1: Obtener nombre completo del cliente ***
    SELECT c.pnombre || ' ' || NVL(c.snombre || ' ', '') || c.appaterno || ' ' || c.apmaterno
    INTO   v_nombre_cliente
    FROM   CLIENTE c
    WHERE  c.nro_cliente = :b_nro_cliente;

    -- *** PASO 2: Obtener tipo y nombre del credito a procesar ***
    SELECT cc.cod_credito,
           cr.nombre_credito
    INTO   v_cod_credito,
           v_nombre_credito
    FROM   CREDITO_CLIENTE cc
    JOIN   CREDITO cr ON cr.cod_credito = cc.cod_credito
    WHERE  cc.nro_solic_credito = :b_nro_solic_credito
    AND    cc.nro_cliente       = :b_nro_cliente;

    -- *** PASO 3: Obtener datos de la ULTIMA cuota del credito ***
    SELECT MAX(ccc.nro_cuota),
           MAX(ccc.fecha_venc_cuota) KEEP (DENSE_RANK LAST ORDER BY ccc.nro_cuota),
           MAX(ccc.valor_cuota)      KEEP (DENSE_RANK LAST ORDER BY ccc.nro_cuota)
    INTO   v_ultimo_nro_cuota,
           v_ultima_fecha_venc,
           v_ultimo_valor
    FROM   CUOTA_CREDITO_CLIENTE ccc
    WHERE  ccc.nro_solic_credito = :b_nro_solic_credito;

    -- *** PASO 4: Determinar tasa de interes segun tipo de credito y cuotas a postergar ***

    IF v_cod_credito = 1 THEN
        -- *** CREDITO HIPOTECARIO ***
        IF :b_cant_cuotas = 1 THEN
            v_tasa_interes := 0;       -- 1 cuota sin interes
        ELSIF :b_cant_cuotas = 2 THEN
            v_tasa_interes := 0.02;    -- hasta 2 cuotas con 2% de interes
        END IF;

    ELSIF v_cod_credito = 2 THEN
        -- *** CREDITO DE CONSUMO ***
        IF :b_cant_cuotas = 1 THEN
            v_tasa_interes := 0.03;    -- 1 cuota con 3% de interes
        ELSIF :b_cant_cuotas = 2 THEN
            v_tasa_interes := 0.045;   -- 2 cuotas con 4.5% de interes
        ELSIF :b_cant_cuotas = 3 THEN
            v_tasa_interes := 0.06;    -- hasta 3 cuotas con 6% de interes
        END IF;

    ELSIF v_cod_credito = 3 THEN
        -- *** CREDITO AUTOMOTRIZ ***
        IF :b_cant_cuotas = 1 THEN
            v_tasa_interes := 0.038;   -- 1 cuota con 3.8% de interes
        END IF;

    END IF;

    -- *** PASO 5: Calcular monto de la nueva cuota con interes ***
    -- Monto = valor ultima cuota + (valor ultima cuota * tasa de interes)
    v_monto_nueva_cuota := ROUND(v_ultimo_valor + (v_ultimo_valor * v_tasa_interes));

    -- *** PASO 6: Verificar si el cliente tuvo mas de un credito el anio anterior ***
    -- Si es asi, la ultima cuota original queda marcada como pagada (condonada)
    SELECT COUNT(cc.nro_solic_credito)
    INTO   v_creditos_anio_ant
    FROM   CREDITO_CLIENTE cc
    WHERE  cc.nro_cliente = :b_nro_cliente
    AND    EXTRACT(YEAR FROM cc.fecha_otorga_cred) = EXTRACT(YEAR FROM SYSDATE) - 1;

    -- Si tuvo mas de un credito el anio anterior, marcar ultima cuota como pagada
    IF v_creditos_anio_ant > 1 THEN
        -- Actualizar: fecha_pago = fecha_vencimiento, monto_pagado = valor_cuota
        UPDATE CUOTA_CREDITO_CLIENTE
        SET    fecha_pago_cuota = v_ultima_fecha_venc,
               monto_pagado     = v_ultimo_valor,
               saldo_por_pagar  = 0
        WHERE  nro_solic_credito = :b_nro_solic_credito
        AND    nro_cuota         = v_ultimo_nro_cuota;
    END IF;

    -- *** PASO 7: Insertar las nuevas cuotas postergadas con un loop ***
    v_i := 1;
    WHILE v_i <= :b_cant_cuotas LOOP

        -- Numero correlativo a partir de la ultima cuota existente
        v_nuevo_nro_cuota := v_ultimo_nro_cuota + v_i;

        -- Fecha de vencimiento: mes siguiente usando ADD_MONTHS (sin fechas fijas)
        v_nueva_fecha := ADD_MONTHS(v_ultima_fecha_venc, v_i);

        -- Insertar nueva cuota con monto pagado, fecha pago, saldo y forma de pago en NULL
        INSERT INTO CUOTA_CREDITO_CLIENTE
            (nro_solic_credito, nro_cuota, fecha_venc_cuota, valor_cuota,
             fecha_pago_cuota,  monto_pagado, saldo_por_pagar, cod_forma_pago)
        VALUES
            (:b_nro_solic_credito, v_nuevo_nro_cuota, v_nueva_fecha, v_monto_nueva_cuota,
             NULL, NULL, NULL, NULL);

        v_i := v_i + 1;
    END LOOP;

    -- Confirmar los cambios
    COMMIT;

    -- *** PASO 8: Mostrar resultado en pantalla ***
    DBMS_OUTPUT.PUT_LINE('========================================');
    DBMS_OUTPUT.PUT_LINE('POSTERGACION DE CUOTAS - CORDILLERA CAPITAL');
    DBMS_OUTPUT.PUT_LINE('========================================');
    DBMS_OUTPUT.PUT_LINE('Cliente           : ' || v_nombre_cliente);
    DBMS_OUTPUT.PUT_LINE('Tipo de credito   : ' || v_nombre_credito);
    DBMS_OUTPUT.PUT_LINE('Nro solicitud     : ' || :b_nro_solic_credito);
    DBMS_OUTPUT.PUT_LINE('Cuotas postergadas: ' || :b_cant_cuotas);
    DBMS_OUTPUT.PUT_LINE('Tasa de interes   : ' || TO_CHAR(v_tasa_interes * 100, '990.99') || '%');
    DBMS_OUTPUT.PUT_LINE('----------------------------------------');

    -- Mostrar detalle de cada nueva cuota insertada
    v_i := 1;
    WHILE v_i <= :b_cant_cuotas LOOP
        v_nuevo_nro_cuota := v_ultimo_nro_cuota + v_i;
        v_nueva_fecha     := ADD_MONTHS(v_ultima_fecha_venc, v_i);
        DBMS_OUTPUT.PUT_LINE('Nueva cuota N ' || v_nuevo_nro_cuota ||
                             ' | Venc: ' || TO_CHAR(v_nueva_fecha, 'DD/MM/YYYY') ||
                             ' | Monto: $' || TO_CHAR(v_monto_nueva_cuota, '999,999,999'));
        v_i := v_i + 1;
    END LOOP;

    -- Informar si la ultima cuota fue condonada
    IF v_creditos_anio_ant > 1 THEN
        DBMS_OUTPUT.PUT_LINE('----------------------------------------');
        DBMS_OUTPUT.PUT_LINE('* Cuota ' || v_ultimo_nro_cuota || ' marcada como pagada');
        DBMS_OUTPUT.PUT_LINE('  (cliente con mas de un credito el anio anterior).');
    END IF;

    DBMS_OUTPUT.PUT_LINE('========================================');

EXCEPTION
    WHEN NO_DATA_FOUND THEN
        DBMS_OUTPUT.PUT_LINE('ERROR: No se encontro el cliente o el credito indicado.');
        ROLLBACK;
    WHEN OTHERS THEN
        DBMS_OUTPUT.PUT_LINE('ERROR inesperado: ' || SQLERRM);
        ROLLBACK;
END;
/