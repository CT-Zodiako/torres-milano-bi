-- =====================================================================
--  Torres de Milano · Consultas SQL equivalentes a las medidas DAX del tablero
--
--  Solo lectura. Reproducen en PostgreSQL los valores esperados del LEEME
--  (sección 5) con la misma lógica de cada medida de la tabla Medidas.
--  Ejecución (desde la carpeta postgres/):
--    docker compose exec -T postgres psql -U torres -d torres_milano \
--        -f /proyecto/TorresMilano_BI/extras/consultas_equivalentes_medidas.sql
-- =====================================================================

\echo '== Cifras D4 (deben conservarse) =='
WITH
rec AS (SELECT sum(valor_total) v FROM dw.fact_recepcion),
con AS (SELECT sum(valor_total) v FROM dw.fact_consumo_obra),
baj AS (SELECT sum(f.valor_total) v, sum(f.valor_total) FILTER (WHERE k.origen_causa = 'Almacén') v_alm
          FROM dw.fact_baja f JOIN dw.dim_causa k USING (sk_causa)),
mal AS (SELECT sum(valor_total) v FROM dw.fact_mal_estado),
rcd AS (SELECT sum(peso_kg) / 1000 t FROM dw.fact_residuo_rcd),
mov AS (SELECT sk_calidad FROM dw.fact_recepcion UNION ALL SELECT sk_calidad FROM dw.fact_consumo_obra
        UNION ALL SELECT sk_calidad FROM dw.fact_baja UNION ALL SELECT sk_calidad FROM dw.fact_mal_estado),
cal AS (SELECT count(*) n, count(*) FILTER (WHERE q.nivel_confianza = 'Alta') alta,
               count(*) FILTER (WHERE q.flag_cantidad_atipica) atip, count(*) FILTER (WHERE q.flag_factura_no_trazable) notr
          FROM mov JOIN dw.dim_calidad q USING (sk_calidad)),
pm AS (  -- Promedio Mensual Bajas 2021 y 2024 (Meses con Registro = meses con algún movimiento)
  SELECT d.anio, (SELECT sum(b.valor_total) FROM dw.fact_baja b JOIN dw.dim_fecha d2 USING (sk_fecha) WHERE d2.anio = d.anio)
                 / count(DISTINCT d.anio_mes) prom
    FROM (SELECT sk_fecha FROM dw.fact_recepcion UNION ALL SELECT sk_fecha FROM dw.fact_consumo_obra
          UNION ALL SELECT sk_fecha FROM dw.fact_baja UNION ALL SELECT sk_fecha FROM dw.fact_mal_estado) m
    JOIN dw.dim_fecha d USING (sk_fecha) GROUP BY d.anio),
r(medida, esperado, obtenido) AS (
  SELECT '[Costo Bajas]', 1099574450::numeric, (SELECT v FROM baj)
  UNION ALL SELECT '[% Mermas] (%)', 5.7, (SELECT round(100 * baj.v / con.v, 1) FROM baj, con)
  UNION ALL SELECT '[Valor Mal Estado]', 4930346924, (SELECT v FROM mal)
  UNION ALL SELECT '[Índice Mal Estado] (%)', 22.1, (SELECT round(100 * mal.v / rec.v, 1) FROM mal, rec)
  UNION ALL SELECT '[% Bajas Origen Almacén] (%)', 80.6, (SELECT round(100 * v_alm / v, 1) FROM baj)
  UNION ALL SELECT '[Toneladas RCD] (t)', 741.1, (SELECT round(t, 1) FROM rcd)
  UNION ALL SELECT '[Movimientos]', 20000, (SELECT n FROM cal)
  UNION ALL SELECT '[% Confianza Alta] (%)', 89.5, (SELECT round(100.0 * alta / n, 1) FROM cal)
  UNION ALL SELECT '[Reg. Cantidad Atípica]', 1343, (SELECT atip FROM cal)
  UNION ALL SELECT '[Reg. Factura No Trazable]', 698, (SELECT notr FROM cal)
  UNION ALL SELECT '[Promedio Mensual Bajas] 2024 ($ M, 1 dec.) — S1', 67.4, (SELECT round(prom / 1e6, 1) FROM pm WHERE anio = 2024)
  UNION ALL SELECT '[Veces vs Primer Año] 2024 — S1 ≈ 4,2', 4.2, (SELECT round(a.prom / b.prom, 1) FROM pm a, pm b WHERE a.anio = 2024 AND b.anio = 2021))
SELECT medida, esperado, obtenido, CASE WHEN esperado = obtenido THEN '✔' ELSE '✘' END AS ok FROM r;

\pset footer off
\echo '== Abastecimiento / Consumo / Mermas / Calidad de proveedores =='
WITH r AS (SELECT sum(valor_total) v, count(*) n FROM dw.fact_recepcion),
     c AS (SELECT sum(valor_total) v, count(*) n FROM dw.fact_consumo_obra),
     b AS (SELECT sum(f.valor_total) v, count(*) n,
                  sum(f.valor_total) FILTER (WHERE k.origen_causa = 'Almacén') v_alm
             FROM dw.fact_baja f JOIN dw.dim_causa k USING (sk_causa)),
     m AS (SELECT sum(f.valor_total) v, count(*) n,
                  sum(f.valor_total) FILTER (WHERE a.recupera_costo) v_rec,
                  sum(f.valor_total) FILTER (WHERE a.es_desperdicio) v_norec,
                  sum(f.valor_total) FILTER (WHERE a.accion_tomada = 'Baja total del material') v_baja_total,
                  sum(f.valor_total) FILTER (WHERE a.accion_tomada = 'Uso parcial aceptado por obra') v_uso_parcial
             FROM dw.fact_mal_estado f JOIN dw.dim_accion_mal_estado a USING (sk_accion_mal_estado)),
     obs AS (SELECT count(*) n FROM dw.fact_recepcion f JOIN dw.dim_estado_recepcion e USING (sk_estado_recepcion)
              WHERE e.estado_recepcion = 'Con observaciones')
SELECT 'Valor Recibido' medida, r.v::text valor FROM r UNION ALL
SELECT 'Líneas de Recepción', r.n::text FROM r UNION ALL
SELECT 'Recepciones Con Observaciones', obs.n::text FROM obs UNION ALL
SELECT '% Recepciones Con Observaciones', round(100.0*obs.n/r.n,1)::text FROM r, obs UNION ALL
SELECT 'Valor Salidas', c.v::text FROM c UNION ALL
SELECT 'Líneas de Salida', c.n::text FROM c UNION ALL
SELECT 'Costo Bajas', b.v::text FROM b UNION ALL
SELECT 'Registros Bajas', b.n::text FROM b UNION ALL
SELECT '% Mermas', round(100*b.v/c.v,1)::text FROM b, c UNION ALL
SELECT '% Bajas Origen Almacén', round(100*b.v_alm/b.v,1)::text FROM b UNION ALL
SELECT 'Valor Mal Estado', m.v::text FROM m UNION ALL
SELECT 'Registros Mal Estado', m.n::text FROM m UNION ALL
SELECT 'Índice Mal Estado (valor)', round(100*m.v/r.v,1)::text FROM m, r UNION ALL
SELECT 'Índice Mal Estado (eventos)', round(100.0*m.n/r.n,1)::text FROM m, r UNION ALL
SELECT 'Valor Mal Estado Recuperado', m.v_rec::text FROM m UNION ALL
SELECT 'Devolución Efectiva', round(100*m.v_rec/m.v,1)::text FROM m UNION ALL
SELECT 'Valor Mal Estado No Recuperado', m.v_norec::text FROM m UNION ALL
SELECT 'Valor Mal Estado Baja Total', m.v_baja_total::text FROM m UNION ALL
SELECT 'Valor Mal Estado Uso Parcial', m.v_uso_parcial::text FROM m UNION ALL
SELECT 'Costo Desperdicio', (b.v + m.v_norec)::text FROM b, m UNION ALL
SELECT 'Costo Desperdicio (sin uso parcial)', (b.v + m.v_baja_total)::text FROM b, m;

\echo '== Impacto ambiental =='
SELECT 'Toneladas RCD' medida, round(sum(peso_kg)/1000, 1) t FROM dw.fact_residuo_rcd
UNION ALL SELECT 'Toneladas RCD de Bajas', round(sum(f.peso_kg)/1000, 1) FROM dw.fact_residuo_rcd f JOIN dw.dim_causa k USING (sk_causa) WHERE k.clase_causa = 'Baja'
UNION ALL SELECT 'Toneladas RCD de Mal Estado', round(sum(f.peso_kg)/1000, 1) FROM dw.fact_residuo_rcd f JOIN dw.dim_causa k USING (sk_causa) WHERE k.clase_causa = 'Mal estado'
UNION ALL SELECT 'Toneladas Bajas (incl. pérdidas y robos)', round(sum(f.cantidad*m.peso_kg_unidad)/1000, 1) FROM dw.fact_baja f JOIN dw.dim_material m USING (sk_material)
UNION ALL SELECT 'Toneladas Prevenibles Almacén', round(sum(f.peso_kg)/1000, 1) FROM dw.fact_residuo_rcd f JOIN dw.dim_causa k USING (sk_causa) WHERE k.origen_causa IN ('Almacén','Proveedor')
UNION ALL SELECT 'Volquetas Equivalentes', round(sum(peso_kg)/1000/10, 0) FROM dw.fact_residuo_rcd;

\echo '== Calidad del dato =='
WITH mov AS (SELECT sk_calidad FROM dw.fact_recepcion UNION ALL SELECT sk_calidad FROM dw.fact_consumo_obra
             UNION ALL SELECT sk_calidad FROM dw.fact_baja UNION ALL SELECT sk_calidad FROM dw.fact_mal_estado)
SELECT count(*) movimientos,
       round(100.0*count(*) FILTER (WHERE q.nivel_confianza='Alta')/count(*),1) pct_confianza_alta,
       count(*) FILTER (WHERE q.flag_cantidad_atipica) atipica,
       count(*) FILTER (WHERE q.flag_factura_no_trazable) no_trazable,
       count(*) FILTER (WHERE q.flag_factura_duplicada) duplicada,
       count(*) FILTER (WHERE q.flag_motivo_inconsistente) motivo_inconsistente,
       count(*) FILTER (WHERE q.etapa_derivada) etapa_derivada
  FROM mov JOIN dw.dim_calidad q USING (sk_calidad);
SELECT 'Bajas Sin Piso' medida, count(*) FROM dw.fact_baja f JOIN dw.dim_ubicacion u USING (sk_ubicacion) WHERE u.piso IN ('Sin registro','No aplica');

\echo '== Conciliación (stg.control_etl) =='
SELECT grupo, count(*) controles, count(*) FILTER (WHERE conforme) conformes,
       count(DISTINCT llave) llaves,
       count(DISTINCT llave) - count(DISTINCT llave) FILTER (WHERE NOT conforme) llaves_conciliadas,
       sum(abs(diferencia)) suma_abs_diferencia
  FROM stg.control_etl GROUP BY grupo ORDER BY grupo;
SELECT count(*) reglas, sum(registros_afectados) registros_afectados FROM stg.bitacora_calidad;

\echo '== Comparativos: promedio mensual (meses con algún movimiento) =='
WITH mov AS (SELECT sk_fecha FROM dw.fact_recepcion UNION ALL SELECT sk_fecha FROM dw.fact_consumo_obra
             UNION ALL SELECT sk_fecha FROM dw.fact_baja UNION ALL SELECT sk_fecha FROM dw.fact_mal_estado),
meses AS (SELECT d.anio, count(DISTINCT d.anio_mes) meses FROM mov JOIN dw.dim_fecha d USING (sk_fecha) GROUP BY d.anio),
bajas AS (SELECT d.anio, sum(f.valor_total) costo FROM dw.fact_baja f JOIN dw.dim_fecha d USING (sk_fecha) GROUP BY d.anio),
mal AS (SELECT d.anio, sum(f.valor_total) valor FROM dw.fact_mal_estado f JOIN dw.dim_fecha d USING (sk_fecha) GROUP BY d.anio),
rcd AS (SELECT d.anio, sum(f.peso_kg)/1000 t FROM dw.fact_residuo_rcd f JOIN dw.dim_fecha d USING (sk_fecha) GROUP BY d.anio),
x AS (SELECT anio, meses, costo, round(costo/meses) prom_bajas, round(valor/meses) prom_mal, round(t/meses,1) prom_t
        FROM meses JOIN bajas USING (anio) JOIN mal USING (anio) JOIN rcd USING (anio))
SELECT anio, meses, costo, prom_bajas,
       round(100.0*(prom_bajas - lag(prom_bajas) OVER (ORDER BY anio))/lag(prom_bajas) OVER (ORDER BY anio), 1) var_prom_bajas_pct,
       round(prom_bajas / first_value(prom_bajas) OVER (ORDER BY anio), 1) veces_vs_primer_anio,
       prom_mal,
       round(100.0*(prom_mal - lag(prom_mal) OVER (ORDER BY anio))/lag(prom_mal) OVER (ORDER BY anio), 1) var_prom_mal_pct,
       prom_t
  FROM x ORDER BY anio;
WITH mov AS (SELECT sk_fecha FROM dw.fact_recepcion UNION ALL SELECT sk_fecha FROM dw.fact_consumo_obra
             UNION ALL SELECT sk_fecha FROM dw.fact_baja UNION ALL SELECT sk_fecha FROM dw.fact_mal_estado)
SELECT count(DISTINCT d.anio_mes) meses_con_registro_total, string_agg(DISTINCT d.anio_mes, ',' ORDER BY d.anio_mes) FILTER (WHERE d.anio=2024) meses_2024
  FROM mov JOIN dw.dim_fecha d USING (sk_fecha);

\echo '== Inventario (snapshot semiaditivo, corte = último mes con snapshot) =='
WITH corte AS (SELECT max(sk_fecha) sk FROM dw.fact_inventario_mensual)
SELECT (SELECT sk FROM corte) corte,
       sum(valor_saldo_final) valor_saldo_cierre,
       sum(saldo_final_cantidad) saldo_cierre_unidades,
       count(*) FILTER (WHERE saldo_negativo) materiales_saldo_negativo_cierre,
       count(*) FILTER (WHERE bajo_stock_minimo) alertas_bajo_stock_cierre
  FROM dw.fact_inventario_mensual WHERE sk_fecha = (SELECT sk FROM corte);
SELECT count(*) FILTER (WHERE saldo_negativo) material_mes_negativos,
       count(DISTINCT sk_material) FILTER (WHERE saldo_negativo) materiales_negativos_algun_mes,
       count(DISTINCT sk_fecha) meses_snapshot
  FROM dw.fact_inventario_mensual;
\echo '== Inventario por año (corte = último mes del año con snapshot) =='
SELECT d.anio, max(f.sk_fecha) corte,
       sum(f.valor_saldo_final) FILTER (WHERE f.sk_fecha = mx.sk) valor_saldo_cierre,
       count(*) FILTER (WHERE f.sk_fecha = mx.sk AND f.saldo_negativo) neg_cierre,
       count(*) FILTER (WHERE f.sk_fecha = mx.sk AND f.bajo_stock_minimo) bajo_stock_cierre
  FROM dw.fact_inventario_mensual f JOIN dw.dim_fecha d USING (sk_fecha)
  JOIN (SELECT d2.anio, max(f2.sk_fecha) sk FROM dw.fact_inventario_mensual f2 JOIN dw.dim_fecha d2 USING (sk_fecha) GROUP BY d2.anio) mx USING (anio)
 GROUP BY d.anio ORDER BY 1;
