-- *** DEFINICION DE VARIABLES BIND ***
VARIABLE b_run_cliente  NUMBER
VARIABLE b_tramo1       NUMBER
VARIABLE b_tramo2       NUMBER
VARIABLE b_pesos_normal NUMBER
VARIABLE b_pesos_extra1 NUMBER
VARIABLE b_pesos_extra2 NUMBER
VARIABLE b_pesos_extra3 NUMBER

-- *** ASIGNACION DE VALORES A LAS VARIABLES BIND ***
-- Cambiar el valor de b_run_cliente para procesar cada cliente:
-- JULIAN PAUL ARRIAGADA LUJAN      -> 22503814
-- SEBASTIAN ABELLI MORENO          -> 20393065
-- VIVIANA PRADA ESCOBAR            -> buscar con: SELECT numrun FROM CLIENTE WHERE appaterno='PRADA'
-- ANDRES HUGO MORALES CONTRERAS    -> 20866869
-- ANDRES LUIS CONTRERAS MORALES    -> 20866870

BEGIN
    -- Run del cliente a procesar (cambiar por cada ejecucion)
    :b_run_cliente  := 22503814;

    -- Tramos de monto para pesos extras de trabajadores dependientes
    :b_tramo1       := 1500000;   -- Limite tramo 1: menos de $1.500.000
    :b_tramo2       := 3500000;   -- Limite tramo 2: hasta $3.500.000

    -- Valores de pesos por cada $100.000
    :b_pesos_normal := 1900;      -- Pesos normales para todos los clientes
    :b_pesos_extra1 := 250;       -- Pesos extras tramo 1 (dependientes)
    :b_pesos_extra2 := 400;       -- Pesos extras tramo 2 (dependientes)
    :b_pesos_extra3 := 750;       -- Pesos extras tramo 3 (dependientes)
END;
/

-- ============================================================
-- BLOQUE PL/SQL ANONIMO PRINCIPAL
-- ============================================================
DECLARE
    -- Variables para almacenar datos del cliente
    v_nro_cliente    CLIENTE.nro_cliente%TYPE;
    v_nombre         VARCHAR2(150);
    v_cod_tipo       CLIENTE.cod_tipo_cliente%TYPE;
    v_nombre_tipo    TIPO_CLIENTE.nombre_tipo_cliente%TYPE;

    -- Variables para los creditos del anio anterior
    v_total_monto    NUMBER := 0;
    v_cant_creditos  NUMBER := 0;

    -- Variables para calcular los pesos Bonifica+
    v_unidades       NUMBER := 0;
    v_pesos_base     NUMBER := 0;
    v_pesos_extra    NUMBER := 0;
    v_pesos_total    NUMBER := 0;

BEGIN
    -- *** PASO 1: Obtener datos del cliente segun su RUN ***
    SELECT c.nro_cliente,
           c.pnombre || ' ' || NVL(c.snombre || ' ', '') || c.appaterno || ' ' || c.apmaterno,
           c.cod_tipo_cliente,
           tc.nombre_tipo_cliente
    INTO   v_nro_cliente,
           v_nombre,
           v_cod_tipo,
           v_nombre_tipo
    FROM   CLIENTE c
    JOIN   TIPO_CLIENTE tc ON tc.cod_tipo_cliente = c.cod_tipo_cliente
    WHERE  c.numrun = :b_run_cliente;

    -- *** PASO 2: Sumar montos de creditos otorgados el anio anterior ***
    -- Se usa EXTRACT(YEAR FROM SYSDATE)-1 para obtener el anio anterior dinamicamente
    SELECT NVL(SUM(cc.monto_solicitado), 0),
           COUNT(cc.nro_solic_credito)
    INTO   v_total_monto,
           v_cant_creditos
    FROM   CREDITO_CLIENTE cc
    WHERE  cc.nro_cliente = v_nro_cliente
    AND    EXTRACT(YEAR FROM cc.fecha_otorga_cred) = EXTRACT(YEAR FROM SYSDATE) - 1;

    -- *** PASO 3: Verificar si el cliente tiene creditos en el periodo ***
    IF v_cant_creditos = 0 THEN
        -- El cliente no tiene creditos el anio anterior
        DBMS_OUTPUT.PUT_LINE('========================================');
        DBMS_OUTPUT.PUT_LINE('PROGRAMA DE LEALTAD BONIFICA+');
        DBMS_OUTPUT.PUT_LINE('========================================');
        DBMS_OUTPUT.PUT_LINE('Cliente  : ' || v_nombre);
        DBMS_OUTPUT.PUT_LINE('Tipo     : ' || v_nombre_tipo);
        DBMS_OUTPUT.PUT_LINE('Periodo  : ' || TO_CHAR(EXTRACT(YEAR FROM SYSDATE) - 1));
        DBMS_OUTPUT.PUT_LINE('----------------------------------------');
        DBMS_OUTPUT.PUT_LINE('El cliente NO tiene creditos en el periodo de procesamiento.');
        DBMS_OUTPUT.PUT_LINE('========================================');

    ELSE
        -- *** PASO 4: Calcular unidades de $100.000 del total solicitado ***
        -- TRUNC descarta los decimales para quedarse con unidades completas
        v_unidades := TRUNC(v_total_monto / 100000);

        -- *** PASO 5: Calcular pesos base ($1.900 por unidad, aplica a todos) ***
        v_pesos_base := v_unidades * :b_pesos_normal;

        -- *** PASO 6: Calcular pesos extras (solo Trabajadores Dependientes, cod=1) ***
        -- Se usa IF/ELSIF/ELSE para determinar el tramo segun el monto total
        IF v_cod_tipo = 1 THEN

            IF v_total_monto < :b_tramo1 THEN
                -- Tramo 1: menos de $1.500.000 -> $250 extra por cada $100.000
                v_pesos_extra := v_unidades * :b_pesos_extra1;

            ELSIF v_total_monto <= :b_tramo2 THEN
                -- Tramo 2: entre $1.500.001 y $3.500.000 -> $400 extra por cada $100.000
                v_pesos_extra := v_unidades * :b_pesos_extra2;

            ELSE
                -- Tramo 3: mas de $3.500.000 -> $750 extra por cada $100.000
                v_pesos_extra := v_unidades * :b_pesos_extra3;

            END IF;

        END IF;
        -- Si no es dependiente, v_pesos_extra queda en 0

        -- *** PASO 7: Calcular total de pesos Bonifica+ ***
        v_pesos_total := v_pesos_base + v_pesos_extra;

        -- *** PASO 8: Mostrar resultado en pantalla ***
        DBMS_OUTPUT.PUT_LINE('========================================');
        DBMS_OUTPUT.PUT_LINE('PROGRAMA DE LEALTAD BONIFICA+');
        DBMS_OUTPUT.PUT_LINE('========================================');
        DBMS_OUTPUT.PUT_LINE('Cliente         : ' || v_nombre);
        DBMS_OUTPUT.PUT_LINE('Tipo de cliente : ' || v_nombre_tipo);
        DBMS_OUTPUT.PUT_LINE('Periodo         : ' || TO_CHAR(EXTRACT(YEAR FROM SYSDATE) - 1));
        DBMS_OUTPUT.PUT_LINE('----------------------------------------');
        DBMS_OUTPUT.PUT_LINE('Total creditos anio anterior : $' || TO_CHAR(v_total_monto,   '999,999,999'));
        DBMS_OUTPUT.PUT_LINE('Unidades de $100.000         : ' || v_unidades);
        DBMS_OUTPUT.PUT_LINE('Pesos base                   : $' || TO_CHAR(v_pesos_base,    '999,999,999'));
        IF v_cod_tipo = 1 THEN
            DBMS_OUTPUT.PUT_LINE('Pesos extras (dependiente)   : $' || TO_CHAR(v_pesos_extra, '999,999,999'));
        END IF;
        DBMS_OUTPUT.PUT_LINE('----------------------------------------');
        DBMS_OUTPUT.PUT_LINE('TOTAL PESOS BONIFICA+        : $' || TO_CHAR(v_pesos_total,   '999,999,999'));
        DBMS_OUTPUT.PUT_LINE('========================================');

    END IF;

EXCEPTION
    WHEN NO_DATA_FOUND THEN
        DBMS_OUTPUT.PUT_LINE('ERROR: No se encontro un cliente con el RUN ingresado.');
    WHEN OTHERS THEN
        DBMS_OUTPUT.PUT_LINE('ERROR inesperado: ' || SQLERRM);
END;
/
