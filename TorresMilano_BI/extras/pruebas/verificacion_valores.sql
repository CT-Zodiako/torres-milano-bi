-- =====================================================================
--  Torres de Milano · Prueba de regresión de los valores del tablero
--
--  Recalcula en PostgreSQL, de forma independiente a las medidas DAX,
--  las cifras que el LEEME declara como esperadas y termina con error
--  (código de salida 3) si alguna no coincide. Solo consulta: no
--  modifica tablas (crea una vista temporal de la sesión).
--
--  Ejecución (desde la carpeta postgres/):
--    docker compose exec -T postgres psql -U torres -d torres_milano \
--        -f /proyecto/TorresMilano_BI/extras/pruebas/verificacion_valores.sql
-- =====================================================================
\set ON_ERROR_STOP on
SET client_min_messages TO warning;

CREATE TEMP VIEW verificacion AS
WITH
mov_fecha AS (            -- meses con algún movimiento (recepción, consumo, baja o mal estado)
    SELECT DISTINCT sk_fecha / 100 AS ym FROM (
        SELECT sk_fecha FROM dw.fact_recepcion UNION SELECT sk_fecha FROM dw.fact_consumo_obra
        UNION SELECT sk_fecha FROM dw.fact_baja UNION SELECT sk_fecha FROM dw.fact_mal_estado) x),
meses AS (SELECT ym / 100 AS anio, count(*) AS k FROM mov_fecha GROUP BY 1),
bajas_anio AS (SELECT sk_fecha / 10000 AS anio, sum(valor_total) AS c FROM dw.fact_baja GROUP BY 1),
prom AS (SELECT b.anio, b.c / m.k AS p FROM bajas_anio b JOIN meses m USING (anio)),
peso_bajas AS (
    SELECT sum(b.cantidad * m.peso_kg_unidad) / 1000 AS t_todas,
           sum(b.cantidad * m.peso_kg_unidad) FILTER (WHERE c.motivo_detalle IN ('Pérdida en almacén', 'Robo')) / 1000 AS t_perdida_robo
      FROM dw.fact_baja b
      JOIN dw.dim_material m ON m.sk_material = b.sk_material
      JOIN dw.dim_causa c ON c.sk_causa = b.sk_causa),
rcd AS (
    SELECT sum(r.peso_kg) / 1000 AS t,
           sum(r.peso_kg) FILTER (WHERE c.clase_causa = 'Baja') / 1000 AS t_bajas,
           sum(r.peso_kg) FILTER (WHERE c.clase_causa = 'Mal estado') / 1000 AS t_mal
      FROM dw.fact_residuo_rcd r JOIN dw.dim_causa c ON c.sk_causa = r.sk_causa),
mov AS (SELECT sk_calidad FROM dw.fact_recepcion UNION ALL SELECT sk_calidad FROM dw.fact_consumo_obra
        UNION ALL SELECT sk_calidad FROM dw.fact_baja UNION ALL SELECT sk_calidad FROM dw.fact_mal_estado),
v(n, prueba, esperado, obtenido) AS (VALUES
 -- D4: cifras que deben conservarse
 (1,  'Costo Bajas ($)', 1099574450::numeric, (SELECT sum(valor_total) FROM dw.fact_baja)),
 (2,  '% Mermas (1 decimal)', 5.7,
      round(100 * (SELECT sum(valor_total) FROM dw.fact_baja) / (SELECT sum(valor_total) FROM dw.fact_consumo_obra), 1)),
 (3,  'Valor Mal Estado ($)', 4930346924, (SELECT sum(valor_total) FROM dw.fact_mal_estado)),
 (4,  'Índice Mal Estado (%, 1 decimal)', 22.1,
      round(100 * (SELECT sum(valor_total) FROM dw.fact_mal_estado) / (SELECT sum(valor_total) FROM dw.fact_recepcion), 1)),
 (5,  '% Bajas Origen Almacén (%, 1 decimal)', 80.6,
      (SELECT round(100 * sum(b.valor_total) FILTER (WHERE c.origen_causa = 'Almacén') / sum(b.valor_total), 1)
         FROM dw.fact_baja b JOIN dw.dim_causa c ON c.sk_causa = b.sk_causa)),
 (6,  'Movimientos', 20000, (SELECT count(*) FROM mov)),
 (7,  '% Confianza Alta (1 decimal)', 89.5,
      (SELECT round(100.0 * count(*) FILTER (WHERE q.nivel_confianza = 'Alta') / count(*), 1)
         FROM mov JOIN dw.dim_calidad q USING (sk_calidad))),
 -- Toneladas: RCD frente al peso total de las bajas
 (10, 'Toneladas RCD (t, 1 decimal)', 741.1, (SELECT round(t, 1) FROM rcd)),
 (11, 'Toneladas RCD de Bajas (t)', 466.9, (SELECT round(t_bajas, 1) FROM rcd)),
 (12, 'Toneladas RCD de Mal Estado (t)', 274.2, (SELECT round(t_mal, 1) FROM rcd)),
 (13, 'Toneladas Bajas incl. pérdidas y robos (t)', 601.5, (SELECT round(t_todas, 1) FROM peso_bajas)),
 (14, 'Toneladas de pérdidas y robos, calculadas por motivo (t)', 134.6, (SELECT round(t_perdida_robo, 1) FROM peso_bajas)),
 (15, 'Peso de bajas = RCD de bajas + pérdidas y robos (diferencia en kg)', 0,
      (SELECT round((p.t_todas - r.t_bajas - p.t_perdida_robo) * 1000, 3) FROM peso_bajas p, rcd r)),
 -- Tiempo comparable
 (20, 'Meses con registro 2021', 6,  (SELECT k FROM meses WHERE anio = 2021)),
 (21, 'Meses con registro 2022', 8,  (SELECT k FROM meses WHERE anio = 2022)),
 (22, 'Meses con registro 2023', 12, (SELECT k FROM meses WHERE anio = 2023)),
 (23, 'Meses con registro 2024', 6,  (SELECT k FROM meses WHERE anio = 2024)),
 (24, 'Promedio mensual de bajas 2024 ($ M, 1 decimal)', 67.4, (SELECT round(p / 1e6, 1) FROM prom WHERE anio = 2024)),
 (25, 'Veces vs primer año (2024 / 2021, 1 decimal)', 4.2,
      (SELECT round(a.p / b.p, 1) FROM prom a, prom b WHERE a.anio = 2024 AND b.anio = (SELECT min(anio) FROM bajas_anio))),
 -- Conciliación registrada por el ETL
 (30, 'stg.control_etl: controles', 1271, (SELECT count(*) FROM stg.control_etl)),
 (31, 'stg.control_etl: controles conformes', 1271, (SELECT count(*) FILTER (WHERE conforme) FROM stg.control_etl)),
 (32, 'stg.control_etl: suma de |diferencia|', 0, (SELECT sum(abs(diferencia)) FROM stg.control_etl)))
SELECT n, prueba, esperado, obtenido, esperado IS NOT DISTINCT FROM obtenido AS conforme FROM v;

SELECT n, prueba, esperado, obtenido, CASE WHEN conforme THEN '✔' ELSE '✘ FALLA' END AS resultado
  FROM verificacion ORDER BY n;

DO $$
DECLARE fallidas INT;
BEGIN
    SELECT count(*) INTO fallidas FROM verificacion WHERE NOT conforme;
    IF fallidas > 0 THEN
        RAISE EXCEPTION '% verificación(es) fallida(s): revisar la tabla de resultados', fallidas;
    END IF;
END $$;
