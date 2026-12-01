-- =====================================================================
--  Torres de Milano · Pruebas de aceptación de la constelación
--
--  Se ejecuta DESPUÉS de crear el modelo (DDL) y de correr el ETL:
--      psql -f sql/99_pruebas.sql
--  Cada prueba compara un valor esperado con el obtenido en la base.
--  Si alguna falla, el script termina con error (código de salida 3).
--
--  Grupos de pruebas:
--   1. Conteos por tabla de hechos (grano).
--   2. Integridad referencial: 0 huérfanos en cada llave foránea.
--   3. Unicidad del grano de cada tabla de hechos.
--   4. Cifras del documento (decisión D4) recalculadas con SQL
--      sobre las nuevas tablas de hechos.
--   5. Inventario mensual (snapshot semiaditivo).
--   6. Conciliación contra las hojas resumen de la fuente
--      (Kardex_Resumen, Resumen_Etapas, Resumen_Torres): se recalcula
--      en SQL y se compara con lo que registró el ETL en stg.control_etl.
--   7. Vistas del esquema mart (sql/05_vistas_mart.sql): existen,
--      tienen comentario y devuelven las filas esperadas.
--   8. KPI de la vista mart.v_kpi_d4 = cifras del documento (D4).
--   9. Totales de las vistas por pregunta de negocio (PN-01 a PN-05,
--      objetivo 4, inventario y conciliación) = cifras del documento.
--
--  Prueba negativa (comprobar que la suite SÍ detecta un error): dentro
--  de una transacción que nunca se confirma, borrar una baja y correr
--  la suite; debe terminar con error y la base queda intacta:
--      BEGIN;
--      DELETE FROM dw.fact_baja WHERE id_baja = 'BAJ-00001';
--      \i sql/99_pruebas.sql   -- ERROR: 18 prueba(s) fallida(s)
--      ROLLBACK;               -- deshace el DELETE (si psql se cierra
--                              -- antes, la transacción también se deshace)
--  Resultado observado: fallan conteos, costo de bajas, KPI de la vista
--  y la conciliación contra las 3 hojas resumen; tras el ROLLBACK
--  fact_baja sigue con 1.000 filas. No ejecutar el DELETE fuera de una
--  transacción.
-- =====================================================================
\set ON_ERROR_STOP on
SET client_min_messages TO warning;

CREATE TEMP TABLE prueba (
    n         SERIAL,
    grupo     TEXT    NOT NULL,
    prueba    TEXT    NOT NULL,
    esperado  NUMERIC,
    obtenido  NUMERIC,
    conforme  BOOLEAN GENERATED ALWAYS AS (esperado IS NOT DISTINCT FROM obtenido) STORED
);

-- ---------------------------------------------------------------------
-- 1. CONTEOS (grano de cada proceso)
--    fact_inventario_mensual: 114 materiales × 40 meses (2021-07 a 2024-10).
--    fact_residuo_rcd: 1.000 bajas − 295 pérdidas/robos + 222 líneas de
--    mal estado no recuperado (baja total o uso parcial) = 927.
-- ---------------------------------------------------------------------
INSERT INTO prueba (grupo, prueba, esperado, obtenido) VALUES
 ('1. Conteo', 'fact_recepcion (líneas de entrada)',             3800,  (SELECT count(*) FROM dw.fact_recepcion)),
 ('1. Conteo', 'fact_consumo_obra (líneas de salida)',           14500, (SELECT count(*) FROM dw.fact_consumo_obra)),
 ('1. Conteo', 'fact_baja (líneas de baja)',                     1000,  (SELECT count(*) FROM dw.fact_baja)),
 ('1. Conteo', 'fact_mal_estado (líneas de mal estado)',         700,   (SELECT count(*) FROM dw.fact_mal_estado)),
 ('1. Conteo', 'fact_inventario_mensual (material × mes)',       4560,  (SELECT count(*) FROM dw.fact_inventario_mensual)),
 ('1. Conteo', 'fact_residuo_rcd (líneas que generan residuo)',  927,   (SELECT count(*) FROM dw.fact_residuo_rcd)),
 ('1. Conteo', 'fact_residuo_rcd = bajas con residuo físico + mal estado no recuperado',
     (SELECT count(*) FROM dw.fact_baja f JOIN dw.dim_causa c USING (sk_causa) WHERE c.genera_residuo_fisico)
   + (SELECT count(*) FROM dw.fact_mal_estado f JOIN dw.dim_accion_mal_estado a USING (sk_accion_mal_estado) WHERE a.es_desperdicio),
     (SELECT count(*) FROM dw.fact_residuo_rcd));

-- ---------------------------------------------------------------------
-- 2. INTEGRIDAD REFERENCIAL
--    Se recorren las llaves foráneas declaradas en las tablas de hechos
--    y se cuentan las filas sin pareja en su dimensión.
-- ---------------------------------------------------------------------
INSERT INTO prueba (grupo, prueba, esperado, obtenido) VALUES
 ('2. Integridad', 'Llaves foráneas declaradas en las 6 tablas de hechos', 31,
  (SELECT count(*) FROM pg_constraint c JOIN pg_class t ON t.oid = c.conrelid
     JOIN pg_namespace s ON s.oid = t.relnamespace
    WHERE c.contype = 'f' AND s.nspname = 'dw' AND t.relname LIKE 'fact\_%'));

DO $$
DECLARE
    r RECORD;
    huerfanos BIGINT;
BEGIN
    FOR r IN
        SELECT t.relname AS hecho, a.attname AS fk, d.relname AS dimension, ad.attname AS pk
          FROM pg_constraint c
          JOIN pg_class t      ON t.oid = c.conrelid
          JOIN pg_namespace s  ON s.oid = t.relnamespace
          JOIN pg_class d      ON d.oid = c.confrelid
          JOIN pg_attribute a  ON a.attrelid = c.conrelid  AND a.attnum = c.conkey[1]
          JOIN pg_attribute ad ON ad.attrelid = c.confrelid AND ad.attnum = c.confkey[1]
         WHERE c.contype = 'f' AND s.nspname = 'dw' AND t.relname LIKE 'fact\_%'
         ORDER BY 1, 2
    LOOP
        EXECUTE format('SELECT count(*) FROM dw.%I f LEFT JOIN dw.%I d ON d.%I = f.%I WHERE d.%I IS NULL',
                       r.hecho, r.dimension, r.pk, r.fk, r.pk)
           INTO huerfanos;
        INSERT INTO prueba (grupo, prueba, esperado, obtenido)
        VALUES ('2. Integridad', format('%s.%s sin pareja en %s', r.hecho, r.fk, r.dimension), 0, huerfanos);
    END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- 3. UNICIDAD DEL GRANO (filas repetidas = filas − llaves distintas)
-- ---------------------------------------------------------------------
INSERT INTO prueba (grupo, prueba, esperado, obtenido) VALUES
 ('3. Grano', 'fact_recepcion: id_entrada único',      0, (SELECT count(*) - count(DISTINCT id_entrada)    FROM dw.fact_recepcion)),
 ('3. Grano', 'fact_consumo_obra: id_salida único',    0, (SELECT count(*) - count(DISTINCT id_salida)     FROM dw.fact_consumo_obra)),
 ('3. Grano', 'fact_baja: id_baja único',              0, (SELECT count(*) - count(DISTINCT id_baja)       FROM dw.fact_baja)),
 ('3. Grano', 'fact_mal_estado: id_mal_estado único',  0, (SELECT count(*) - count(DISTINCT id_mal_estado) FROM dw.fact_mal_estado)),
 ('3. Grano', 'fact_inventario_mensual: (material, mes) único', 0,
     (SELECT count(*) - count(DISTINCT (sk_material, sk_fecha)) FROM dw.fact_inventario_mensual)),
 ('3. Grano', 'fact_residuo_rcd: id_movimiento_origen único', 0,
     (SELECT count(*) - count(DISTINCT id_movimiento_origen) FROM dw.fact_residuo_rcd));

-- ---------------------------------------------------------------------
-- 4. CIFRAS DEL DOCUMENTO (D4) recalculadas sobre la constelación
-- ---------------------------------------------------------------------
CREATE TEMP VIEW movimiento AS            -- los 20.000 movimientos (drill-across)
    SELECT sk_calidad FROM dw.fact_recepcion
    UNION ALL SELECT sk_calidad FROM dw.fact_consumo_obra
    UNION ALL SELECT sk_calidad FROM dw.fact_baja
    UNION ALL SELECT sk_calidad FROM dw.fact_mal_estado;

INSERT INTO prueba (grupo, prueba, esperado, obtenido) VALUES
 ('4. KPI D4', 'Movimientos totales', 20000, (SELECT count(*) FROM movimiento)),
 ('4. KPI D4', 'Costo Bajas ($)', 1099574450, (SELECT sum(valor_total) FROM dw.fact_baja)),
 ('4. KPI D4', '% Mermas = costo bajas / valor salidas (%, 1 decimal)', 5.7,
     (SELECT round(100 * (SELECT sum(valor_total) FROM dw.fact_baja) / sum(valor_total), 1) FROM dw.fact_consumo_obra)),
 ('4. KPI D4', 'Valor Mal Estado ($)', 4930346924, (SELECT sum(valor_total) FROM dw.fact_mal_estado)),
 ('4. KPI D4', 'Índice de mal estado = valor mal estado / valor entradas (%, 1 decimal)', 22.1,
     (SELECT round(100 * (SELECT sum(valor_total) FROM dw.fact_mal_estado) / sum(valor_total), 1) FROM dw.fact_recepcion)),
 ('4. KPI D4', '% Bajas Origen Almacén (%, 1 decimal)', 80.6,
     (SELECT round(100 * sum(f.valor_total) FILTER (WHERE c.origen_causa = 'Almacén') / sum(f.valor_total), 1)
        FROM dw.fact_baja f JOIN dw.dim_causa c USING (sk_causa))),
 ('4. KPI D4', 'Toneladas RCD (t, 1 decimal)', 741.1, (SELECT round(sum(peso_kg) / 1000, 1) FROM dw.fact_residuo_rcd)),
 ('4. KPI D4', 'peso_kg = cantidad × dim_material.peso_kg_unidad (filas distintas)', 0,
     (SELECT count(*) FROM dw.fact_residuo_rcd f JOIN dw.dim_material m USING (sk_material)
       WHERE f.peso_kg <> round(f.cantidad * m.peso_kg_unidad, 3))),
 ('4. KPI D4', '% Confianza Alta sobre todos los movimientos (%, 1 decimal)', 89.5,
     (SELECT round(100.0 * count(*) FILTER (WHERE q.nivel_confianza = 'Alta') / nullif(count(*), 0), 1)
        FROM movimiento m JOIN dw.dim_calidad q USING (sk_calidad))),
 ('4. KPI D4', 'Registros con cantidad atípica', 1343,
     (SELECT count(*) FROM movimiento m JOIN dw.dim_calidad q USING (sk_calidad) WHERE q.flag_cantidad_atipica)),
 ('4. KPI D4', 'Registros con factura no trazable', 698,
     (SELECT count(*) FROM movimiento m JOIN dw.dim_calidad q USING (sk_calidad) WHERE q.flag_factura_no_trazable));

-- ---------------------------------------------------------------------
-- 5. INVENTARIO MENSUAL (snapshot periódico, saldo semiaditivo)
-- ---------------------------------------------------------------------
INSERT INTO prueba (grupo, prueba, esperado, obtenido) VALUES
 ('5. Inventario', 'Meses del snapshot (2021-07 a 2024-10)', 40,
     (SELECT count(DISTINCT sk_fecha) FROM dw.fact_inventario_mensual)),
 ('5. Inventario', 'Meses con movimientos', 32,
     (SELECT count(DISTINCT sk_fecha) FROM dw.fact_inventario_mensual WHERE mes_con_movimientos)),
 ('5. Inventario', 'saldo_final ≠ saldo_inicial + entradas − salidas − bajas', 0,
     (SELECT count(*) FROM dw.fact_inventario_mensual
       WHERE saldo_final_cantidad <> saldo_inicial_cantidad + cantidad_entradas - cantidad_salidas - cantidad_bajas)),
 ('5. Inventario', 'saldo_inicial ≠ saldo_final del mes anterior', 0,
     (SELECT count(*) FROM (
         SELECT saldo_inicial_cantidad,
                lag(saldo_final_cantidad, 1, 0::numeric) OVER (PARTITION BY sk_material ORDER BY sk_fecha) AS anterior
           FROM dw.fact_inventario_mensual) x
       WHERE saldo_inicial_cantidad <> anterior)),
 ('5. Inventario', 'Filas marcadas saldo_inicial_no_registrado (la fuente no trae saldo inicial)', 4560,
     (SELECT count(*) FROM dw.fact_inventario_mensual WHERE saldo_inicial_no_registrado)),
 ('5. Inventario', 'saldo_negativo coincide con saldo_final < 0 (filas distintas)', 0,
     (SELECT count(*) FROM dw.fact_inventario_mensual WHERE saldo_negativo <> (saldo_final_cantidad < 0)));

-- ---------------------------------------------------------------------
-- 6. CONCILIACIÓN contra las hojas resumen de la fuente
--    La vista mart.v_conciliacion_detalle la recalcula en SQL (formato
--    largo: fuente, llave, medida) y aquí se compara con la conciliación
--    que registró el ETL en stg.control_etl.
-- ---------------------------------------------------------------------
CREATE TEMP TABLE conciliacion_sql AS
SELECT fuente, llave, medida, esperado, obtenido FROM mart.v_conciliacion_detalle;

INSERT INTO prueba (grupo, prueba, esperado, obtenido)
SELECT '6. Conciliación', format('%s: pares (llave, medida) comparados', f.fuente), f.pares,
       (SELECT count(*) FROM conciliacion_sql c WHERE c.fuente = f.fuente)
  FROM (VALUES ('Kardex_Resumen', 1140), ('Resumen_Etapas', 28), ('Resumen_Torres', 35)) f(fuente, pares)
UNION ALL
SELECT '6. Conciliación', format('%s: pares registrados por el ETL en stg.control_etl', f.fuente), f.pares,
       (SELECT count(*) FROM stg.control_etl e WHERE e.grupo = 'Conciliación ' || f.fuente)
  FROM (VALUES ('Kardex_Resumen', 1140), ('Resumen_Etapas', 28), ('Resumen_Torres', 35)) f(fuente, pares)
UNION ALL
SELECT '6. Conciliación', format('%s: pares con diferencia (SQL = ETL)', f.fuente),
       (SELECT count(*) FROM stg.control_etl e WHERE e.grupo = 'Conciliación ' || f.fuente AND NOT e.conforme),
       (SELECT count(*) FROM conciliacion_sql c WHERE c.fuente = f.fuente AND c.esperado IS DISTINCT FROM c.obtenido)
  FROM (VALUES ('Kardex_Resumen'), ('Resumen_Etapas'), ('Resumen_Torres')) f(fuente)
UNION ALL
SELECT '6. Conciliación', format('%s: suma de |diferencias|', f.fuente), 0,
       (SELECT sum(abs(coalesce(c.obtenido, 0) - coalesce(c.esperado, 0))) FROM conciliacion_sql c WHERE c.fuente = f.fuente)
  FROM (VALUES ('Kardex_Resumen'), ('Resumen_Etapas'), ('Resumen_Torres')) f(fuente);

-- ---------------------------------------------------------------------
-- 7. VISTAS DEL ESQUEMA mart (existen, comentario y filas)
-- ---------------------------------------------------------------------
INSERT INTO prueba (grupo, prueba, esperado, obtenido) VALUES
 ('7. Vistas', 'Vistas en el esquema mart', 14,
     (SELECT count(*) FROM pg_views WHERE schemaname = 'mart')),
 ('7. Vistas', 'Vistas de mart sin COMMENT', 0,
     (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
       WHERE n.nspname = 'mart' AND c.relkind = 'v' AND obj_description(c.oid, 'pg_class') IS NULL)),
 ('7. Vistas', 'v_kpi_d4: 1 fila', 1, (SELECT count(*) FROM mart.v_kpi_d4)),
 ('7. Vistas', 'v_calidad_proceso: 4 procesos + total', 5, (SELECT count(*) FROM mart.v_calidad_proceso)),
 ('7. Vistas', 'v_pn01_desperdicio_anual: 4 años', 4, (SELECT count(*) FROM mart.v_pn01_desperdicio_anual)),
 ('7. Vistas', 'v_pn02_mermas_ubicacion: etapa × torre/zona', 8, (SELECT count(*) FROM mart.v_pn02_mermas_ubicacion)),
 ('7. Vistas', 'v_pn03_pareto_causas: 7 motivos de baja', 7, (SELECT count(*) FROM mart.v_pn03_pareto_causas)),
 ('7. Vistas', 'v_pn03_bajas_material: materiales con bajas',
     (SELECT count(DISTINCT sk_material) FROM dw.fact_baja), (SELECT count(*) FROM mart.v_pn03_bajas_material)),
 ('7. Vistas', 'v_pn04_calidad_proveedor: 7 proveedores', 7, (SELECT count(*) FROM mart.v_pn04_calidad_proveedor)),
 ('7. Vistas', 'v_drill_recepcion_mal_estado: pares proveedor × material de entradas o mal estado',
     (SELECT count(*) FROM (SELECT sk_proveedor, sk_material FROM dw.fact_recepcion
                            UNION SELECT sk_proveedor, sk_material FROM dw.fact_mal_estado) x),
     (SELECT count(*) FROM mart.v_drill_recepcion_mal_estado)),
 ('7. Vistas', 'v_pn05_bajas_mensual: meses 2021-07 a 2024-10', 40, (SELECT count(*) FROM mart.v_pn05_bajas_mensual)),
 ('7. Vistas', 'v_obj4_residuos_rcd: líneas de residuo agregadas', 927, (SELECT sum(registros) FROM mart.v_obj4_residuos_rcd)),
 ('7. Vistas', 'v_inventario_mensual: 40 meses', 40, (SELECT count(*) FROM mart.v_inventario_mensual)),
 ('7. Vistas', 'v_inventario_cierre_material: 114 materiales', 114, (SELECT count(*) FROM mart.v_inventario_cierre_material)),
 ('7. Vistas', 'v_conciliacion_detalle: 1.140 + 28 + 35 pares', 1203, (SELECT count(*) FROM mart.v_conciliacion_detalle)),
 ('7. Vistas', 'v_conciliacion_resumen: 3 hojas resumen', 3, (SELECT count(*) FROM mart.v_conciliacion_resumen));

-- ---------------------------------------------------------------------
-- 8. KPI DE LA VISTA mart.v_kpi_d4 = CIFRAS DEL DOCUMENTO (D4)
-- ---------------------------------------------------------------------
INSERT INTO prueba (grupo, prueba, esperado, obtenido)
SELECT '8. KPI vista', x.kpi, x.esperado, x.obtenido
  FROM mart.v_kpi_d4 k
 CROSS JOIN LATERAL (VALUES
       ('Movimientos totales',             20000,      k.movimientos_totales),
       ('Líneas de recepción',             3800,       k.lineas_recepcion),
       ('Líneas de consumo en obra',       14500,      k.lineas_consumo_obra),
       ('Líneas de baja',                  1000,       k.lineas_baja),
       ('Líneas de mal estado',            700,        k.lineas_mal_estado),
       ('Costo Bajas ($)',                 1099574450, k.costo_bajas),
       ('% Mermas',                        5.7,        k.pct_mermas),
       ('Valor Mal Estado ($)',            4930346924, k.valor_mal_estado),
       ('Índice de mal estado (%)',        22.1,       k.indice_mal_estado),
       ('% Bajas Origen Almacén',          80.6,       k.pct_bajas_origen_almacen),
       ('Toneladas RCD (t)',               741.1,      k.toneladas_rcd),
       ('% Confianza Alta',                89.5,       k.pct_confianza_alta),
       ('Registros con cantidad atípica',  1343,       k.registros_cantidad_atipica),
       ('Registros con factura no trazable', 698,      k.registros_factura_no_trazable)
     ) x(kpi, esperado, obtenido);

-- ---------------------------------------------------------------------
-- 9. TOTALES DE LAS VISTAS POR PREGUNTA DE NEGOCIO (cifras del documento;
--    los valores en millones se comparan con 1 decimal)
-- ---------------------------------------------------------------------
INSERT INTO prueba (grupo, prueba, esperado, obtenido) VALUES
 ('9. Vistas PN', 'PN-01: costo de bajas de los 4 años ($)', 1099574450,
     (SELECT sum(costo_bajas) FROM mart.v_pn01_desperdicio_anual)),
 ('9. Vistas PN', 'PN-01: costo total del desperdicio (M$)', 2596.2,
     (SELECT round(sum(costo_total_desperdicio) / 1e6, 1) FROM mart.v_pn01_desperdicio_anual)),
 ('9. Vistas PN', 'PN-01: meses con movimientos (6 + 8 + 12 + 6)', 32,
     (SELECT sum(meses_con_movimientos) FROM mart.v_pn01_desperdicio_anual)),
 ('9. Vistas PN', 'PN-01: promedio mensual de bajas 2024 (M$)', 67.4,
     (SELECT round(promedio_mensual_bajas / 1e6, 1) FROM mart.v_pn01_desperdicio_anual WHERE anio = 2024)),
 ('9. Vistas PN', 'PN-02: costo de bajas por ubicación = costo total ($)', 1099574450,
     (SELECT sum(costo_bajas) FROM mart.v_pn02_mermas_ubicacion)),
 ('9. Vistas PN', 'PN-02: valor de salidas por ubicación = valor total ($)',
     (SELECT sum(valor_total) FROM dw.fact_consumo_obra), (SELECT sum(valor_salidas) FROM mart.v_pn02_mermas_ubicacion)),
 ('9. Vistas PN', 'PN-02: % mermas de la Zona común (3 etapas)', 38.4,
     (SELECT round(100 * sum(costo_bajas) / sum(valor_salidas), 1) FROM mart.v_pn02_mermas_ubicacion
       WHERE torre_zona = 'Zona común')),
 ('9. Vistas PN', 'PN-03: % acumulado del último motivo del Pareto', 100,
     (SELECT round(max(pct_acumulado), 1) FROM mart.v_pn03_pareto_causas)),
 ('9. Vistas PN', 'PN-03: top 5 materiales por costo de bajas (M$; exacto 721,32)', 721.3,
     (SELECT round(sum(costo_bajas) / 1e6, 1) FROM mart.v_pn03_bajas_material WHERE ranking <= 5)),
 ('9. Vistas PN', 'PN-04: valor mal estado de los 7 proveedores ($)', 4930346924,
     (SELECT sum(valor_mal_estado) FROM mart.v_pn04_calidad_proveedor)),
 ('9. Vistas PN', 'PN-04: índice de mal estado por valor de Construnorte (%)', 35.2,
     (SELECT round(indice_mal_estado_valor, 1) FROM mart.v_pn04_calidad_proveedor WHERE proveedor = 'Construnorte')),
 ('9. Vistas PN', 'PN-04: devolución efectiva del total (%)', 12.4,
     (SELECT round(100 * sum(valor_devuelto_repuesto) / sum(valor_entradas), 1) FROM mart.v_pn04_calidad_proveedor)),
 ('9. Vistas PN', 'Drill-across recepción × mal estado: valor recibido ($)',
     (SELECT sum(valor_total) FROM dw.fact_recepcion), (SELECT sum(valor_recibido) FROM mart.v_drill_recepcion_mal_estado)),
 ('9. Vistas PN', 'Drill-across recepción × mal estado: valor mal estado ($)', 4930346924,
     (SELECT sum(valor_mal_estado) FROM mart.v_drill_recepcion_mal_estado)),
 ('9. Vistas PN', 'PN-05: costo mensual de bajas = costo total ($)', 1099574450,
     (SELECT sum(costo_bajas) FROM mart.v_pn05_bajas_mensual)),
 ('9. Vistas PN', 'PN-05: mes pico 2024-09 (M$)', 121.1,
     (SELECT round(costo_bajas / 1e6, 1) FROM mart.v_pn05_bajas_mensual WHERE ranking_costo = 1 AND anio_mes = '2024-09')),
 ('9. Vistas PN', 'Objetivo 4: toneladas RCD de bajas (t)', 466.9,
     (SELECT round(sum(toneladas), 1) FROM mart.v_obj4_residuos_rcd WHERE proceso_origen = 'Baja')),
 ('9. Vistas PN', 'Objetivo 4: toneladas RCD de mal estado no recuperado (t)', 274.2,
     (SELECT round(sum(toneladas), 1) FROM mart.v_obj4_residuos_rcd WHERE proceso_origen = 'Mal estado')),
 ('9. Vistas PN', 'Inventario: material-mes con saldo negativo', 1319,
     (SELECT sum(materiales_saldo_negativo) FROM mart.v_inventario_mensual)),
 ('9. Vistas PN', 'Inventario: materiales con algún mes en saldo negativo', 100,
     (SELECT count(*) FROM mart.v_inventario_cierre_material WHERE meses_saldo_negativo > 0)),
 ('9. Vistas PN', 'Conciliación: pares con diferencia en las 3 hojas', 0,
     (SELECT sum(pares_con_diferencia) FROM mart.v_conciliacion_resumen)),
 ('9. Vistas PN', 'Conciliación: suma de |diferencias| en las 3 hojas', 0,
     (SELECT sum(suma_abs_diferencia) FROM mart.v_conciliacion_resumen));

-- ---------------------------------------------------------------------
-- RESULTADOS
-- ---------------------------------------------------------------------
\echo
\echo '== Conciliación recalculada en SQL (por fuente y medida) =='
SELECT fuente, medida, count(*) AS llaves,
       count(*) FILTER (WHERE esperado IS DISTINCT FROM obtenido) AS llaves_con_diferencia,
       sum(abs(coalesce(obtenido, 0) - coalesce(esperado, 0))) AS suma_abs_diferencia
  FROM conciliacion_sql
 GROUP BY fuente, medida
 ORDER BY fuente, medida;

\echo '== Pruebas =='
SELECT n, grupo, prueba, esperado, obtenido, CASE WHEN conforme THEN '✔' ELSE '✘ FALLA' END AS resultado
  FROM prueba ORDER BY n;

SELECT count(*) AS pruebas, count(*) FILTER (WHERE conforme) AS conformes,
       count(*) FILTER (WHERE NOT conforme) AS fallidas
  FROM prueba;

DO $$
DECLARE fallidas INT;
BEGIN
    SELECT count(*) INTO fallidas FROM prueba WHERE NOT conforme;
    IF fallidas > 0 THEN
        RAISE EXCEPTION '% prueba(s) fallida(s): revisar la tabla de resultados', fallidas;
    END IF;
END $$;
