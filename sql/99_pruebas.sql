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
--    Se recalcula en SQL (formato largo: fuente, llave, medida) y se
--    compara con la conciliación que registró el ETL.
-- ---------------------------------------------------------------------
CREATE TEMP TABLE conciliacion_sql AS
WITH
rec AS (SELECT sk_material, sum(cantidad) c, sum(valor_total) v FROM dw.fact_recepcion    GROUP BY 1),
con AS (SELECT sk_material, sum(cantidad) c, sum(valor_total) v FROM dw.fact_consumo_obra GROUP BY 1),
baj AS (SELECT sk_material, sum(cantidad) c, sum(valor_total) v FROM dw.fact_baja         GROUP BY 1),
mal AS (SELECT sk_material, sum(cantidad) c                     FROM dw.fact_mal_estado   GROUP BY 1),
inv AS (SELECT DISTINCT ON (sk_material) sk_material, saldo_final_cantidad s, valor_saldo_final v, bajo_stock_minimo b
          FROM dw.fact_inventario_mensual ORDER BY sk_material, sk_fecha DESC),
dw_kardex AS (
    SELECT m.codigo_material AS llave, x.medida, x.valor
      FROM dw.dim_material m
      LEFT JOIN rec ON rec.sk_material = m.sk_material
      LEFT JOIN con ON con.sk_material = m.sk_material
      LEFT JOIN baj ON baj.sk_material = m.sk_material
      LEFT JOIN mal ON mal.sk_material = m.sk_material
      LEFT JOIN inv ON inv.sk_material = m.sk_material
     CROSS JOIN LATERAL (VALUES
           ('Total_Entradas', coalesce(rec.c, 0)), ('Total_Salidas', coalesce(con.c, 0)),
           ('Total_Bajas', coalesce(baj.c, 0)),    ('Total_MalEstado', coalesce(mal.c, 0)),
           ('Saldo_Actual', inv.s),                 ('Valor_Entradas', coalesce(rec.v, 0)),
           ('Valor_Salidas', coalesce(con.v, 0)),   ('Valor_Bajas', coalesce(baj.v, 0)),
           ('Valor_Inventario_Estimado', inv.v),    ('Alerta_Stock', inv.b::int::numeric)) x(medida, valor)
     WHERE m.sk_material > 0),
src_kardex AS (
    SELECT k.codigo AS llave, x.medida, x.valor
      FROM stg.kardex_resumen k
     CROSS JOIN LATERAL (VALUES
           ('Total_Entradas', k.total_entradas::numeric), ('Total_Salidas', k.total_salidas::numeric),
           ('Total_Bajas', k.total_bajas::numeric),       ('Total_MalEstado', k.total_mal_estado::numeric),
           ('Saldo_Actual', k.saldo_actual::numeric),     ('Valor_Entradas', k.valor_entradas::numeric),
           ('Valor_Salidas', k.valor_salidas::numeric),   ('Valor_Bajas', k.valor_bajas::numeric),
           ('Valor_Inventario_Estimado', k.valor_inventario_estimado::numeric),
           ('Alerta_Stock', (k.alerta_stock <> 'OK')::int::numeric)) x(medida, valor)),
mov_ubicacion AS (            -- salidas, bajas y entradas con su etapa y torre
    SELECT 'entrada' AS clase, u.etapa_constructiva, u.torre_zona, f.valor_total
      FROM dw.fact_recepcion f JOIN dw.dim_ubicacion u USING (sk_ubicacion)
    UNION ALL
    SELECT 'salida', u.etapa_constructiva, u.torre_zona, f.valor_total
      FROM dw.fact_consumo_obra f JOIN dw.dim_ubicacion u USING (sk_ubicacion)
    UNION ALL
    SELECT 'baja', u.etapa_constructiva, u.torre_zona, f.valor_total
      FROM dw.fact_baja f JOIN dw.dim_ubicacion u USING (sk_ubicacion)),
dw_etapas AS (
    SELECT coalesce(etapa_constructiva, 'TOTAL') AS llave, x.medida, sum(x.valor) AS valor
      FROM mov_ubicacion m
     CROSS JOIN LATERAL (VALUES
           ('No_Movs_Entradas', CASE WHEN clase = 'entrada' THEN 1 END::numeric),
           ('Valor_Entradas',   CASE WHEN clase = 'entrada' THEN valor_total END),
           ('No_Movs_Salidas',  CASE WHEN clase = 'salida'  THEN 1 END::numeric),
           ('Valor_Salidas',    CASE WHEN clase = 'salida'  THEN valor_total END),
           ('No_Movs_Bajas',    CASE WHEN clase = 'baja'    THEN 1 END::numeric),
           ('Valor_Bajas',      CASE WHEN clase = 'baja'    THEN valor_total END),
           ('Valor_Neto_Consumido', CASE WHEN clase IN ('salida', 'baja') THEN valor_total END)) x(medida, valor)
     GROUP BY GROUPING SETS ((etapa_constructiva, x.medida), (x.medida))),
src_etapas AS (
    SELECT r.etapa AS llave, x.medida, x.valor
      FROM stg.resumen_etapas r
     CROSS JOIN LATERAL (VALUES
           ('No_Movs_Entradas', r.no_movs_entradas::numeric), ('Valor_Entradas', r.valor_entradas::numeric),
           ('No_Movs_Salidas', r.no_movs_salidas::numeric),   ('Valor_Salidas', r.valor_salidas::numeric),
           ('No_Movs_Bajas', r.no_movs_bajas::numeric),       ('Valor_Bajas', r.valor_bajas::numeric),
           ('Valor_Neto_Consumido', r.valor_neto_consumido::numeric)) x(medida, valor)),
dw_torres AS (
    SELECT coalesce(torre, 'TOTAL') AS llave, x.medida, sum(x.valor) AS valor
      FROM (SELECT clase, valor_total,
                   CASE WHEN torre_zona LIKE 'Torre %' THEN right(torre_zona, 1)
                        WHEN torre_zona = 'Zona común' THEN 'Zona Común' END AS torre
              FROM mov_ubicacion WHERE clase IN ('salida', 'baja')) m
     CROSS JOIN LATERAL (VALUES
           ('No_Salidas',  CASE WHEN clase = 'salida' THEN 1 END::numeric),
           ('Valor_Salidas', CASE WHEN clase = 'salida' THEN valor_total END),
           ('No_Bajas',    CASE WHEN clase = 'baja' THEN 1 END::numeric),
           ('Valor_Bajas', CASE WHEN clase = 'baja' THEN valor_total END),
           ('Valor_Total_Consumo', valor_total)) x(medida, valor)
     GROUP BY GROUPING SETS ((torre, x.medida), (x.medida))),
src_torres AS (
    SELECT r.torre_zona AS llave, x.medida, x.valor
      FROM stg.resumen_torres r
     CROSS JOIN LATERAL (VALUES
           ('No_Salidas', r.no_salidas::numeric), ('Valor_Salidas', r.valor_salidas::numeric),
           ('No_Bajas', r.no_bajas::numeric),     ('Valor_Bajas', r.valor_bajas::numeric),
           ('Valor_Total_Consumo', r.valor_total_consumo::numeric)) x(medida, valor))
SELECT 'Kardex_Resumen' AS fuente, llave, medida, s.valor AS esperado, d.valor AS obtenido
  FROM src_kardex s FULL JOIN dw_kardex d USING (llave, medida)
UNION ALL
SELECT 'Resumen_Etapas', llave, medida, s.valor, coalesce(d.valor, 0)
  FROM src_etapas s FULL JOIN dw_etapas d USING (llave, medida)
UNION ALL
SELECT 'Resumen_Torres', llave, medida, s.valor, coalesce(d.valor, 0)
  FROM src_torres s FULL JOIN dw_torres d USING (llave, medida);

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
