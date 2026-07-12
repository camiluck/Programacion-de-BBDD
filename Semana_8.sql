
-- 1. PACKAGE: PKG_LIQUIDACION

CREATE OR REPLACE PACKAGE PKG_LIQUIDACION IS

    -- Variable publica: promedio de ventas del anio anterior, calculado
    -- una sola vez por ejecucion y reutilizado por el resto del proceso.
    g_promedio_ventas_anio_ant NUMBER := 0;

    -- Registra un error de procesamiento en ERROR_CALC.
    -- p_rutina      : nombre del subprograma donde ocurrio el error.
    -- p_msg_oracle  : SQLERRM capturado en el bloque que llama.
    -- p_descripcion : explicacion del programador (para el usuario).
    PROCEDURE sp_registrar_error(
        p_rutina      IN VARCHAR2,
        p_msg_oracle  IN VARCHAR2,
        p_descripcion IN VARCHAR2
    );

    -- Retorna el promedio de VALOR_TOTAL de DETALLE_BOLETA de todas las
    -- boletas emitidas en el anio indicado. Si no hay boletas ese anio,
    -- retorna 0.
    FUNCTION fn_promedio_ventas_anio(p_anio IN NUMBER) RETURN NUMBER;

END PKG_LIQUIDACION;
/


CREATE OR REPLACE PACKAGE BODY PKG_LIQUIDACION IS

    PROCEDURE sp_registrar_error(
        p_rutina      IN VARCHAR2,
        p_msg_oracle  IN VARCHAR2,
        p_descripcion IN VARCHAR2
    ) IS
        PRAGMA AUTONOMOUS_TRANSACTION;  -- el registro de error queda grabado
                                         -- aunque el proceso llamador haga rollback
    BEGIN
        INSERT INTO ERROR_CALC (
            CORREL_ERROR,
            RUTINA_ERROR,
            DESCRIP_ERROR,
            DESCRIP_USER
        ) VALUES (
            SEQ_ERROR.NEXTVAL,
            p_rutina,
            p_msg_oracle,
            p_descripcion
        );
        COMMIT;  
    EXCEPTION
        WHEN OTHERS THEN
            ROLLBACK;
            DBMS_OUTPUT.PUT_LINE('No fue posible registrar el error: ' || SQLERRM);
    END sp_registrar_error;


    FUNCTION fn_promedio_ventas_anio(p_anio IN NUMBER) RETURN NUMBER IS
        v_promedio NUMBER;
    BEGIN
        SELECT NVL(AVG(db.VALOR_TOTAL), 0)
          INTO v_promedio
          FROM DETALLE_BOLETA db
          JOIN BOLETA b ON b.NRO_BOLETA = db.NRO_BOLETA
         WHERE EXTRACT(YEAR FROM b.FECHA) = p_anio;

        RETURN v_promedio;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RETURN 0;
        WHEN OTHERS THEN
            sp_registrar_error(
                'PKG_LIQUIDACION.fn_promedio_ventas_anio',
                SQLERRM,
                'Error al calcular el promedio de ventas del anio ' || p_anio
            );
            RETURN 0;
    END fn_promedio_ventas_anio;

END PKG_LIQUIDACION;
/


-- 2. FUNCIONES ALMACENADAS (fuera del package)

CREATE OR REPLACE FUNCTION FN_PCT_ANTIGUEDAD(
    p_fecha_contrato IN DATE,
    p_fecha_proceso  IN DATE
) RETURN NUMBER IS
    v_anios_antiguedad NUMBER;
    v_porcentaje        NUMBER;
BEGIN
    v_anios_antiguedad := TRUNC(MONTHS_BETWEEN(p_fecha_proceso, p_fecha_contrato) / 12);

    SELECT PORC_ANTIGUEDAD
      INTO v_porcentaje
      FROM PCT_ANTIGUEDAD
     WHERE v_anios_antiguedad BETWEEN ANNOS_ANTIGUEDAD_INF AND ANNOS_ANTIGUEDAD_SUP;

    RETURN v_porcentaje;
EXCEPTION
    WHEN NO_DATA_FOUND THEN
        PKG_LIQUIDACION.sp_registrar_error(
            'FN_PCT_ANTIGUEDAD',
            SQLERRM,
            'No se encontro tramo de antiguedad para ' || v_anios_antiguedad || ' anios'
        );
        RETURN 0;
    WHEN TOO_MANY_ROWS THEN
        PKG_LIQUIDACION.sp_registrar_error(
            'FN_PCT_ANTIGUEDAD',
            SQLERRM,
            'Existe mas de un tramo de antiguedad aplicable para ' || v_anios_antiguedad || ' anios'
        );
        RETURN 0;
    WHEN OTHERS THEN
        PKG_LIQUIDACION.sp_registrar_error('FN_PCT_ANTIGUEDAD', SQLERRM, 'Error inesperado');
        RETURN 0;
END FN_PCT_ANTIGUEDAD;
/


-- 2.2 Retorna el % de asignacion por nivel de estudios.

CREATE OR REPLACE FUNCTION FN_PCT_NIVEL_ESTUDIOS(
    p_cod_escolaridad IN NUMBER
) RETURN NUMBER IS
    v_porcentaje NUMBER;
BEGIN
    SELECT PORC_ESCOLARIDAD
      INTO v_porcentaje
      FROM PCT_NIVEL_ESTUDIOS
     WHERE COD_ESCOLARIDAD = p_cod_escolaridad;

    RETURN v_porcentaje;
EXCEPTION
    WHEN NO_DATA_FOUND THEN
        PKG_LIQUIDACION.sp_registrar_error(
            'FN_PCT_NIVEL_ESTUDIOS',
            SQLERRM,
            'No existe porcentaje para el nivel de escolaridad ' || p_cod_escolaridad
        );
        RETURN 0;
    WHEN TOO_MANY_ROWS THEN
        PKG_LIQUIDACION.sp_registrar_error(
            'FN_PCT_NIVEL_ESTUDIOS',
            SQLERRM,
            'La recuperacion exacta devuelve un numero mayor de filas que el solicitado'
        );
        RETURN 0;
    WHEN OTHERS THEN
        PKG_LIQUIDACION.sp_registrar_error('FN_PCT_NIVEL_ESTUDIOS', SQLERRM, 'Error inesperado');
        RETURN 0;
END FN_PCT_NIVEL_ESTUDIOS;
/


-- 2.3 Determina si el vendedor cumple la condicion para la asignacion

CREATE OR REPLACE FUNCTION FN_CUMPLE_ASIGNACION_ESPECIAL(
    p_run_empleado IN VARCHAR2,
    p_anio_proceso IN NUMBER
) RETURN NUMBER IS
    v_total_ventas_vendedor NUMBER;
    v_7_pct_ventas          NUMBER;
BEGIN
    SELECT NVL(SUM(db.VALOR_TOTAL), 0)
      INTO v_total_ventas_vendedor
      FROM DETALLE_BOLETA db
      JOIN BOLETA b ON b.NRO_BOLETA = db.NRO_BOLETA
     WHERE b.RUN_EMPLEADO = p_run_empleado
       AND EXTRACT(YEAR FROM b.FECHA) = p_anio_proceso;

    v_7_pct_ventas := v_total_ventas_vendedor * 0.07;

    IF v_7_pct_ventas > PKG_LIQUIDACION.g_promedio_ventas_anio_ant THEN
        RETURN 1;
    ELSE
        RETURN 0;
    END IF;
EXCEPTION
    WHEN OTHERS THEN
        PKG_LIQUIDACION.sp_registrar_error(
            'FN_CUMPLE_ASIGNACION_ESPECIAL',
            SQLERRM,
            'Error al evaluar condicion de asignacion especial para ' || p_run_empleado
        );
        RETURN 0;
END FN_CUMPLE_ASIGNACION_ESPECIAL;
/



-- 3. PROCEDIMIENTO ALMACENADO PRINCIPAL

CREATE OR REPLACE PROCEDURE SP_CALCULAR_LIQUIDACION(
    p_anio IN NUMBER,
    p_mes  IN NUMBER
) IS
    v_fecha_proceso DATE;
    v_anio_anterior NUMBER;

    v_asig_especial NUMBER;
    v_asig_estudios NUMBER;
    v_total_haberes NUMBER;
    v_pct           NUMBER;
    v_nombre_emp    VARCHAR2(80);

    CURSOR c_empleados IS
        SELECT RUN_EMPLEADO, NOMBRE, paterno, materno, TIPO_EMPLEADO,
               SUELDO_BASE, FECHA_CONTRATO, COD_SALUD, COD_ESCOLARIDAD
          FROM EMPLEADO;

BEGIN
    v_fecha_proceso := TO_DATE('01/' || p_mes || '/' || p_anio, 'DD/MM/YYYY');
    v_anio_anterior  := p_anio - 1;

    -- Permite re-ejecutar el proceso todas las veces que sea necesario.
    EXECUTE IMMEDIATE 'TRUNCATE TABLE LIQUIDACION_EMPLEADO';
    EXECUTE IMMEDIATE 'TRUNCATE TABLE ERROR_CALC';

    -- Promedio de ventas del anio anterior (regla a), calculado UNA vez
    -- y reutilizado por todo el proceso mediante la variable del package.
    PKG_LIQUIDACION.g_promedio_ventas_anio_ant :=
        PKG_LIQUIDACION.fn_promedio_ventas_anio(v_anio_anterior);

    FOR emp IN c_empleados LOOP
        BEGIN
            v_asig_especial := 0;
            v_asig_estudios := 0;
            v_nombre_emp := emp.NOMBRE || ' ' || emp.paterno || ' ' || emp.materno;

            -- Regla (b): asignacion especial por antiguedad, solo VENDEDOR (5)
            -- y solo si el 7% de sus ventas del anio supera el promedio.
            IF emp.TIPO_EMPLEADO = 5 THEN
                IF FN_CUMPLE_ASIGNACION_ESPECIAL(emp.RUN_EMPLEADO, p_anio) = 1 THEN
                    v_pct := FN_PCT_ANTIGUEDAD(emp.FECHA_CONTRATO, v_fecha_proceso);
                    v_asig_especial := emp.SUELDO_BASE * (v_pct / 100);
                END IF;
            END IF;

            -- Regla (c): asignacion por nivel de estudios, solo FONASA (1).
            IF emp.COD_SALUD = 1 THEN
                v_pct := FN_PCT_NIVEL_ESTUDIOS(emp.COD_ESCOLARIDAD);
                v_asig_estudios := emp.SUELDO_BASE * (v_pct / 100);
            END IF;

            -- Regla (d): total de haberes.
            v_total_haberes := emp.SUELDO_BASE + v_asig_especial + v_asig_estudios;

            INSERT INTO LIQUIDACION_EMPLEADO (
                MES, ANNO, RUN_EMPLEADO, NOMBRE_EMPLEADO, SUELDO_BASE,
                ASIG_ESPECIAL, ASIG_ESTUDIOS, TOTAL_HABERES
            ) VALUES (
                p_mes, p_anio, emp.RUN_EMPLEADO, v_nombre_emp, emp.SUELDO_BASE,
                v_asig_especial, v_asig_estudios, v_total_haberes
            );

        EXCEPTION
            WHEN OTHERS THEN
                PKG_LIQUIDACION.sp_registrar_error(
                    'SP_CALCULAR_LIQUIDACION',
                    SQLERRM,
                    'Error procesando liquidacion del empleado ' || emp.RUN_EMPLEADO
                );
        END;
    END LOOP;

    COMMIT;

EXCEPTION
    WHEN OTHERS THEN
        ROLLBACK;
        PKG_LIQUIDACION.sp_registrar_error(
            'SP_CALCULAR_LIQUIDACION',
            SQLERRM,
            'Error general del proceso de liquidacion'
        );
END SP_CALCULAR_LIQUIDACION;
/



-- 3.1 PRUEBA DEL PROCESO PRINCIPAL - remuneraciones de JUNIO DE 2024

BEGIN
    SP_CALCULAR_LIQUIDACION(p_anio => 2024, p_mes => 6);
END;
/

-- Forma con variable bind 
VARIABLE v_anio NUMBER
VARIABLE v_mes  NUMBER

EXEC :v_anio := 2024;
EXEC :v_mes  := 6;

BEGIN
    SP_CALCULAR_LIQUIDACION(p_anio => :v_anio, p_mes => :v_mes);
END;
/

-- Verificacion:
SELECT * FROM LIQUIDACION_EMPLEADO ORDER BY RUN_EMPLEADO;
SELECT * FROM ERROR_CALC ORDER BY CORREL_ERROR;



-- 4. TRIGGER: control de productos + recalculo de detalle de boletas
CREATE OR REPLACE TRIGGER TRG_CONTROL_PRODUCTO
BEFORE INSERT OR DELETE OR UPDATE OF VALOR_UNITARIO ON PRODUCTO
FOR EACH ROW
DECLARE
    v_es_dia_habil      BOOLEAN;
    v_dia_semana        NUMBER;
    v_promedio_anio_ant NUMBER;
    v_anio_anterior     NUMBER;
BEGIN
    -- Lunes a viernes = dia habil.

    v_dia_semana := MOD(TRUNC(SYSDATE) - TO_DATE('01-01-2001','DD-MM-YYYY'), 7);
    v_es_dia_habil := v_dia_semana BETWEEN 0 AND 4;

    IF INSERTING THEN
        IF v_es_dia_habil THEN
            RAISE_APPLICATION_ERROR(-20501, 'TABLA DE PRODUCTO PROTEGIDA');
        END IF;

    ELSIF DELETING THEN
        IF v_es_dia_habil THEN
            RAISE_APPLICATION_ERROR(-20500, 'TABLA DE PRODUCTO PROTEGIDA');
        END IF;

    ELSIF UPDATING('VALOR_UNITARIO') THEN
        -- La actualizacion del valor unitario SIEMPRE esta permitida,
        -- sea dia habil o no.
        v_anio_anterior := EXTRACT(YEAR FROM SYSDATE) - 1;
        v_promedio_anio_ant := PKG_LIQUIDACION.fn_promedio_ventas_anio(v_anio_anterior);

        -- Si el nuevo valor unitario supera en mas de un 10% el promedio
        -- de ventas del anio anterior, se recalculan los VALOR_TOTAL de
        -- los detalles de boleta del producto afectado.
        IF v_promedio_anio_ant > 0 AND
           :NEW.VALOR_UNITARIO > (v_promedio_anio_ant * 1.10) THEN

            UPDATE DETALLE_BOLETA
               SET VALOR_TOTAL = CANTIDAD * :NEW.VALOR_UNITARIO
             WHERE COD_PRODUCTO = :NEW.COD_PRODUCTO;
        END IF;
    END IF;

EXCEPTION
    WHEN OTHERS THEN
        IF SQLCODE NOT IN (-20501, -20500) THEN
            PKG_LIQUIDACION.sp_registrar_error(
                'TRG_CONTROL_PRODUCTO',
                SQLERRM,
                'Error en trigger de control de producto'
            );
        END IF;
        RAISE;  
END TRG_CONTROL_PRODUCTO;
/



-- 5. PRUEBAS DEL TRIGGER

-- Test 1a: simular insercion un dia habil (debe fallar con ORA-20501)
INSERT INTO PRODUCTO VALUES (33,'GOLDEN NOSE','UN',9999,100,5,'N');

-- Test 1b: simular eliminacion un dia habil 
DELETE FROM PRODUCTO WHERE COD_PRODUCTO = 32;

-- Test 2: actualizar valor unitario del producto 19 a 1000
UPDATE PRODUCTO SET VALOR_UNITARIO = 1000 WHERE COD_PRODUCTO = 19;

-- Test 3: actualizar valor unitario del producto 19 a 10000
UPDATE PRODUCTO SET VALOR_UNITARIO = 10000 WHERE COD_PRODUCTO = 19;

-- Verificacion:
SELECT * FROM DETALLE_BOLETA WHERE COD_PRODUCTO = 19;
