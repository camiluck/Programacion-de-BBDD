/* =====================================================================
   Caso 1: Determinación de asignaciones mensuales de los profesionales
   ===================================================================== */

VARIABLE g_mes_anno     VARCHAR2(6)
VARIABLE g_monto_limite NUMBER

EXEC :g_mes_anno     := '062021';
EXEC :g_monto_limite := 250000;

SET SERVEROUTPUT ON

DECLARE


  -- VARRAY con los porcentajes de asignación de movilización extra según comuna:
  -- posición 1 = Santiago (2%), 2 = Ñuñoa (4%), 3 = La Reina (5%),
  -- posición 4 = La Florida (7%), 5 = Macul (9%)
  TYPE t_porc_movil IS VARRAY(5) OF NUMBER(2);
  v_porc_movil t_porc_movil := t_porc_movil(2,4,5,7,9);


  v_mes_proceso  NUMBER(2)  := TO_NUMBER(SUBSTR(:g_mes_anno,1,2));
  v_anno_proceso NUMBER(4)  := TO_NUMBER(SUBSTR(:g_mes_anno,3,4));
  v_fecha_inicio DATE       := TO_DATE('01'||:g_mes_anno,'DDMMYYYY');
  v_fecha_fin    DATE       := LAST_DAY(v_fecha_inicio);


  -- REGISTRO para almacenar los datos básicos de cada profesional obtenidos
  -- desde el cursor sin parámetro c_profesionales
  TYPE t_reg_profesional IS RECORD (
    numrun_prof      profesional.numrun_prof%TYPE,
    dvrun_prof       profesional.dvrun_prof%TYPE,
    appaterno        profesional.appaterno%TYPE,
    apmaterno        profesional.apmaterno%TYPE,
    nombre           profesional.nombre%TYPE,
    sueldo           profesional.sueldo%TYPE,
    cod_profesion    profesional.cod_profesion%TYPE,
    nombre_profesion profesion.nombre_profesion%TYPE,
    nom_comuna       comuna.nom_comuna%TYPE,
    cod_tpcontrato   profesional.cod_tpcontrato%TYPE
  );


  -- Cursor SIN PARAMETRO: obtiene solo los datos básicos de cada profesional
  -- necesarios para insertar en el detalle y para realizar los cálculos
  -- (sueldo, profesión y comuna). No realiza funciones de grupo.
  CURSOR c_profesionales IS
    SELECT p.numrun_prof, p.dvrun_prof, p.appaterno, p.apmaterno, p.nombre,
           p.sueldo, p.cod_profesion, pf.nombre_profesion, c.nom_comuna,
           p.cod_tpcontrato
    FROM   profesional p
    JOIN   profesion   pf ON pf.cod_profesion = p.cod_profesion
    JOIN   comuna      c  ON c.cod_comuna    = p.cod_comuna
    ORDER BY pf.nombre_profesion, p.appaterno, p.nombre;


  -- Cursor SIN PARAMETRO: obtiene las profesiones distintas ya procesadas
  -- en el detalle del mes, para recorrerlas y generar el resumen por profesión
  CURSOR c_profesion_distinct IS
    SELECT DISTINCT profesion
    FROM   detalle_asignacion_mes
    WHERE  mes_proceso = v_mes_proceso AND anno_proceso = v_anno_proceso
    ORDER BY profesion;


  -- Cursor CON PARAMETRO (p_profesion): calcula los totales (cantidad de
  -- profesionales, asesorías y montos) para una profesión específica,
  -- usando funciones de grupo SUM y COUNT en una sentencia SELECT separada
  CURSOR c_resumen_profesion(p_profesion IN VARCHAR2) IS
    SELECT COUNT(*)                       cant_prof,
           SUM(nro_asesorias)             tot_asesorias,
           SUM(monto_honorarios)          tot_honorarios,
           SUM(monto_movil_extra)         tot_movil,
           SUM(monto_asig_tipocont)       tot_tipocont,
           SUM(monto_asig_profesion)      tot_profesion,
           SUM(monto_total_asignaciones)  tot_general
    FROM   detalle_asignacion_mes
    WHERE  mes_proceso = v_mes_proceso AND anno_proceso = v_anno_proceso
    AND    profesion = p_profesion;

  r_prof t_reg_profesional;

  -- variables de trabajo
  v_nro_asesorias      NUMBER(3);
  v_monto_honorarios   NUMBER(8);
  v_incentivo_tipocont NUMBER(2);
  v_asig_porc_prof     NUMBER(5,2);
  v_monto_movil        NUMBER(8);
  v_monto_tipocont     NUMBER(8);
  v_monto_profesion    NUMBER(8);
  v_monto_total        NUMBER(8);
  v_mensaje_oracle     VARCHAR2(300);

 
  e_excede_limite EXCEPTION;

BEGIN


  -- Se truncan las tablas de resultado para permitir ejecutar el proceso
  -- todas las veces que se requiera sin generar datos duplicados
  EXECUTE IMMEDIATE 'TRUNCATE TABLE detalle_asignacion_mes';
  EXECUTE IMMEDIATE 'TRUNCATE TABLE resumen_mes_profesion';
  EXECUTE IMMEDIATE 'TRUNCATE TABLE errores_proceso';

  
  -- Se elimina y se vuelve a crear la secuencia SQ_ERRORES usada como
  -- ID de la tabla de errores, controlando el caso en que aún no exista
  BEGIN
    EXECUTE IMMEDIATE 'DROP SEQUENCE sq_errores';
  EXCEPTION
    WHEN OTHERS THEN
      NULL; 
  END;
  EXECUTE IMMEDIATE 'CREATE SEQUENCE sq_errores START WITH 1 INCREMENT BY 1';


  FOR r_prof IN c_profesionales LOOP

 
    SELECT COUNT(*), SUM(a.honorario)
    INTO   v_nro_asesorias, v_monto_honorarios
    FROM   asesoria a
    WHERE  a.numrun_prof = r_prof.numrun_prof
    AND    a.inicio_asesoria BETWEEN v_fecha_inicio AND v_fecha_fin;

   
    IF v_monto_honorarios IS NULL THEN
      v_monto_honorarios := 0;
    END IF;

  
    BEGIN

  
      SELECT incentivo
      INTO   v_incentivo_tipocont
      FROM   tipo_contrato
      WHERE  cod_tpcontrato = r_prof.cod_tpcontrato;

  
      v_monto_profesion := 0;
      BEGIN
        SELECT asignacion
        INTO   v_asig_porc_prof
        FROM   PORCENTAJE_PROFESION
        WHERE  cod_profesion = r_prof.cod_profesion;

        v_monto_profesion := ROUND(r_prof.sueldo * v_asig_porc_prof / 100);

      EXCEPTION
        WHEN OTHERS THEN
          v_monto_profesion := 0;
     
          v_mensaje_oracle := SUBSTR(SQLERRM,1,300);
          INSERT INTO errores_proceso (error_id, mensaje_error_oracle, mensaje_error_usr)
          VALUES (sq_errores.NEXTVAL,
                  v_mensaje_oracle,
                  'No fue posible obtener el porcentaje de asignación para la '||
                  'profesión '||r_prof.nombre_profesion||' (profesional '||
                  r_prof.numrun_prof||'-'||r_prof.dvrun_prof||'). Se asignó 0.');
      END;

      IF    r_prof.nom_comuna = 'Santiago'   AND v_monto_honorarios < 350000 THEN
        v_monto_movil := ROUND(v_monto_honorarios * v_porc_movil(1) / 100);
      ELSIF r_prof.nom_comuna = 'Ñuñoa' THEN
        v_monto_movil := ROUND(v_monto_honorarios * v_porc_movil(2) / 100);
      ELSIF r_prof.nom_comuna = 'La Reina'   AND v_monto_honorarios < 400000 THEN
        v_monto_movil := ROUND(v_monto_honorarios * v_porc_movil(3) / 100);
      ELSIF r_prof.nom_comuna = 'La Florida' AND v_monto_honorarios < 800000 THEN
        v_monto_movil := ROUND(v_monto_honorarios * v_porc_movil(4) / 100);
      ELSIF r_prof.nom_comuna = 'Macul'      AND v_monto_honorarios < 680000 THEN
        v_monto_movil := ROUND(v_monto_honorarios * v_porc_movil(5) / 100);
      ELSE
        v_monto_movil := 0;
      END IF;

      -- Cálculo de la asignación por tipo de contrato (sobre los honorarios)
      v_monto_tipocont := ROUND(v_monto_honorarios * v_incentivo_tipocont / 100);

      -- Monto total de asignaciones = suma de todas las asignaciones calculadas
      v_monto_total := v_monto_movil + v_monto_tipocont + v_monto_profesion;

 
      BEGIN
        IF v_monto_total > :g_monto_limite THEN
          RAISE e_excede_limite;
        END IF;
      EXCEPTION
        WHEN e_excede_limite THEN
          INSERT INTO errores_proceso (error_id, mensaje_error_oracle, mensaje_error_usr)
          VALUES (sq_errores.NEXTVAL,
                  NULL,
                  'El total de asignaciones ('||v_monto_total||') del profesional '||
                  r_prof.numrun_prof||'-'||r_prof.dvrun_prof||
                  ' superó el límite permitido. Se reemplazó por '||:g_monto_limite||'.');
          v_monto_total := :g_monto_limite;
      END;

    
      -- Se inserta en DETALLE_ASIGNACION_MES la información calculada
      -- para el profesional, de acuerdo con las reglas de negocio definidas
      INSERT INTO detalle_asignacion_mes (
        mes_proceso, anno_proceso, run_profesional, nombre_profesional, profesion,
        nro_asesorias, monto_honorarios, monto_movil_extra, monto_asig_tipocont,
        monto_asig_profesion, monto_total_asignaciones)
      VALUES (
        v_mes_proceso, v_anno_proceso,
        r_prof.numrun_prof||'-'||r_prof.dvrun_prof,
        r_prof.nombre||' '||r_prof.appaterno||' '||r_prof.apmaterno,
        r_prof.nombre_profesion,
        v_nro_asesorias, v_monto_honorarios, v_monto_movil, v_monto_tipocont,
        v_monto_profesion, v_monto_total);

    END; 

  END LOOP; 

  -- ===================================================================
 
  FOR r_prof_dist IN c_profesion_distinct LOOP
    FOR r_res IN c_resumen_profesion(r_prof_dist.profesion) LOOP

      -- Se inserta en RESUMEN_MES_PROFESION el resumen de totales
      -- (asesorías, honorarios y asignaciones) calculado para la profesión
      INSERT INTO resumen_mes_profesion (
        anno_mes_proceso, profesion, total_asesorias, monto_total_honorarios,
        monto_total_movil_extra, monto_total_asig_tipocont, monto_total_asig_prof,
        monto_total_asignaciones)
      VALUES (
        TO_NUMBER(:g_mes_anno), r_prof_dist.profesion, r_res.tot_asesorias,
        r_res.tot_honorarios, r_res.tot_movil, r_res.tot_tipocont,
        r_res.tot_profesion, r_res.tot_general);

    END LOOP;
  END LOOP;

  
  COMMIT;

  DBMS_OUTPUT.PUT_LINE('Proceso finalizado correctamente para '||:g_mes_anno);

EXCEPTION
  WHEN OTHERS THEN

    ROLLBACK;
    DBMS_OUTPUT.PUT_LINE('Error inesperado: '||SQLERRM);
    RAISE;

END;
/

-- Verificación de resultados
SELECT * FROM detalle_asignacion_mes ORDER BY profesion, run_profesional;
SELECT * FROM resumen_mes_profesion ORDER BY profesion;
SELECT * FROM errores_proceso ORDER BY error_id;