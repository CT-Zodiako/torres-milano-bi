-- =====================================================================
--  Torres de Milano · 06 · Consultas analíticas
--
--  Consultas numeradas que responden las preguntas de negocio PN-01 a
--  PN-05, el objetivo 4 (impacto ambiental), los KPI del documento (D4),
--  el hallazgo de inventario y la conciliación contra las hojas resumen
--  (Kardex_Resumen, Resumen_Etapas, Resumen_Torres). Cada una devuelve
--  una tabla pequeña. Los valores en pesos se muestran en millones
--  (M$) con 1 decimal; los porcentajes con 1 o 2 decimales.
--
--  Requiere el modelo (01–04), la carga del ETL y las vistas (05).
--  Cada consulta empieza con una línea «-- [Qnn] título»; se pueden
--  ejecutar una a una en la herramienta de consultas de pgAdmin
--  (seleccionar el bloque y F5) o todas con psql:
--      psql -f sql/06_consultas_analiticas.sql
-- =====================================================================

-- [Q01] Control del modelo · filas por tabla (6 hechos, dimensiones y stg)
SELECT s.nspname AS esquema, c.relname AS tabla,
       CASE WHEN c.relname LIKE 'fact\_%' THEN 'hecho'
            WHEN c.relname LIKE 'dim\_%'  THEN 'dimensión' ELSE 'control' END AS tipo,
       (xpath('/row/n/text()',
              query_to_xml(format('SELECT count(*) AS n FROM %I.%I', s.nspname, c.relname), false, true, '')))[1]::text::int AS filas
  FROM pg_class c JOIN pg_namespace s ON s.oid = c.relnamespace
 WHERE s.nspname IN ('dw', 'stg') AND c.relkind = 'r'
 ORDER BY s.nspname, tipo DESC, c.relname;

-- [Q02] Control del modelo · integridad referencial: filas huérfanas por llave foránea (todas deben ser 0)
SELECT t.relname AS hecho, a.attname AS llave_foranea, d.relname AS dimension,
       (xpath('/row/n/text()',
              query_to_xml(format('SELECT count(*) AS n FROM dw.%I f LEFT JOIN dw.%I d ON d.%I = f.%I WHERE d.%I IS NULL',
                                  t.relname, d.relname, ad.attname, a.attname, ad.attname), false, true, '')))[1]::text::int AS huerfanos
  FROM pg_constraint c
  JOIN pg_class t      ON t.oid = c.conrelid
  JOIN pg_namespace s  ON s.oid = t.relnamespace
  JOIN pg_class d      ON d.oid = c.confrelid
  JOIN pg_attribute a  ON a.attrelid = c.conrelid  AND a.attnum = c.conkey[1]
  JOIN pg_attribute ad ON ad.attrelid = c.confrelid AND ad.attnum = c.confkey[1]
 WHERE c.contype = 'f' AND s.nspname = 'dw' AND t.relname LIKE 'fact\_%'
 ORDER BY 1, 2;

-- [Q03] Control del modelo · unicidad del grano de cada hecho (filas repetidas = 0)
SELECT 'fact_recepcion' AS hecho, 'id_entrada' AS grano, count(*) AS filas, count(DISTINCT id_entrada) AS llaves_distintas,
       count(*) - count(DISTINCT id_entrada) AS repetidas FROM dw.fact_recepcion
UNION ALL SELECT 'fact_consumo_obra', 'id_salida', count(*), count(DISTINCT id_salida),
       count(*) - count(DISTINCT id_salida) FROM dw.fact_consumo_obra
UNION ALL SELECT 'fact_baja', 'id_baja', count(*), count(DISTINCT id_baja),
       count(*) - count(DISTINCT id_baja) FROM dw.fact_baja
UNION ALL SELECT 'fact_mal_estado', 'id_mal_estado', count(*), count(DISTINCT id_mal_estado),
       count(*) - count(DISTINCT id_mal_estado) FROM dw.fact_mal_estado
UNION ALL SELECT 'fact_inventario_mensual', '(material, mes)', count(*), count(DISTINCT (sk_material, sk_fecha)),
       count(*) - count(DISTINCT (sk_material, sk_fecha)) FROM dw.fact_inventario_mensual
UNION ALL SELECT 'fact_residuo_rcd', 'id_movimiento_origen', count(*), count(DISTINCT id_movimiento_origen),
       count(*) - count(DISTINCT id_movimiento_origen) FROM dw.fact_residuo_rcd;

-- [Q04] KPI del documento (D4): valor calculado en la vista mart.v_kpi_d4 frente al valor del documento
SELECT x.kpi, x.valor AS calculado, x.documento,
       CASE WHEN x.valor = x.documento THEN 'coincide' ELSE 'DIFIERE' END AS estado
  FROM mart.v_kpi_d4 k
 CROSS JOIN LATERAL (VALUES
       ('Movimientos (recepción + consumo + bajas + mal estado)', k.movimientos_totales::numeric, 20000),
       ('Costo de bajas ($)',                       k.costo_bajas,                    1099574450),
       ('% de mermas (bajas / salidas)',            k.pct_mermas,                     5.7),
       ('Valor en mal estado ($)',                  k.valor_mal_estado,               4930346924),
       ('Índice de mal estado por valor (%)',       k.indice_mal_estado,              22.1),
       ('% del costo de bajas con origen almacén',  k.pct_bajas_origen_almacen,       80.6),
       ('Toneladas de RCD estimadas (t)',           k.toneladas_rcd,                  741.1),
       ('% de registros con confianza Alta',        k.pct_confianza_alta,             89.5),
       ('Registros con cantidad atípica',           k.registros_cantidad_atipica,     1343),
       ('Registros con factura no trazable',        k.registros_factura_no_trazable,  698)
     ) x(kpi, valor, documento);

-- [Q05] PN-01 · Volumen e impacto financiero del desperdicio por año (drill-across consumo × bajas × mal estado)
SELECT coalesce(anio::text, 'Total')                                          AS anio,
       sum(meses_con_movimientos)                                             AS meses_activos,
       round(sum(costo_bajas) / 1e6, 1)                                       AS bajas_m,
       round(100 * sum(costo_bajas) / sum(valor_salidas), 2)                  AS pct_mermas,
       round(sum(valor_mal_estado_no_recuperado) / 1e6, 1)                    AS mal_estado_no_recuperado_m,
       round(sum(costo_total_desperdicio) / 1e6, 1)                           AS desperdicio_total_m,
       round(sum(costo_bajas) / sum(meses_con_movimientos) / 1e6, 1)          AS promedio_mensual_bajas_m,
       round(100 * sum(valor_mal_estado) / sum(valor_entradas), 2)            AS indice_mal_estado_pct
  FROM mart.v_pn01_desperdicio_anual
 GROUP BY ROLLUP (anio)
 ORDER BY anio NULLS LAST;

-- [Q06] PN-02 · Consumo vs bajas por torre o zona → % de mermas (drill-across por la ubicación conformada)
SELECT torre_zona,
       round(sum(valor_salidas) / 1e6, 1)                         AS salidas_m,
       round(sum(costo_bajas) / 1e6, 1)                           AS bajas_m,
       round(100 * sum(costo_bajas) / sum(valor_salidas), 1)      AS pct_mermas,
       round(100 * sum(costo_bajas) / sum(sum(costo_bajas)) OVER (), 1) AS pct_del_costo_bajas
  FROM mart.v_pn02_mermas_ubicacion
 GROUP BY torre_zona
 ORDER BY bajas_m DESC;

-- [Q07] PN-02 · Costo de bajas por etapa y torre o zona (M$; Tabla 19 del documento)
SELECT coalesce(etapa_constructiva, 'Total') AS etapa,
       round(sum(costo_bajas) FILTER (WHERE torre_zona = 'Torre A') / 1e6, 1)    AS torre_a,
       round(sum(costo_bajas) FILTER (WHERE torre_zona = 'Torre B') / 1e6, 1)    AS torre_b,
       round(sum(costo_bajas) FILTER (WHERE torre_zona = 'Torre C') / 1e6, 1)    AS torre_c,
       round(sum(costo_bajas) FILTER (WHERE torre_zona = 'Torre D') / 1e6, 1)    AS torre_d,
       round(sum(costo_bajas) FILTER (WHERE torre_zona = 'Torre E') / 1e6, 1)    AS torre_e,
       round(sum(costo_bajas) FILTER (WHERE torre_zona = 'Zona común') / 1e6, 1) AS zona_comun,
       round(sum(costo_bajas) / 1e6, 1)                                         AS total
  FROM mart.v_pn02_mermas_ubicacion
 GROUP BY ROLLUP (etapa_constructiva)
 ORDER BY etapa_constructiva NULLS LAST;

-- [Q08] PN-03 · Pareto de causas de baja (causa agrupada y origen)
SELECT causa_agrupada, origen_causa,
       sum(registros_baja)                                        AS registros,
       round(sum(costo_bajas) / 1e6, 1)                           AS costo_m,
       round(100 * sum(costo_bajas) / sum(sum(costo_bajas)) OVER (), 1) AS pct_costo,
       round(100 * sum(sum(costo_bajas)) OVER (ORDER BY sum(costo_bajas) DESC)
                 / sum(sum(costo_bajas)) OVER (), 1)              AS pct_acumulado
  FROM mart.v_pn03_pareto_causas
 GROUP BY causa_agrupada, origen_causa
 ORDER BY costo_m DESC;

-- [Q09] PN-03 · Cinco materiales con mayor costo de bajas (Tabla 20 del documento)
SELECT ranking, nombre_material, categoria, registros_baja,
       round(costo_bajas / 1e6, 1) AS costo_m, round(pct_costo, 1) AS pct_costo
  FROM mart.v_pn03_bajas_material
 WHERE ranking <= 5
UNION ALL
SELECT NULL, 'Top 5', NULL, sum(registros_baja), round(sum(costo_bajas) / 1e6, 1), round(sum(pct_costo), 1)
  FROM mart.v_pn03_bajas_material
 WHERE ranking <= 5
 ORDER BY ranking NULLS LAST;

-- [Q10] PN-04 · Índice de mal estado y devolución por proveedor (drill-across recepción × mal estado; Tabla 21)
SELECT * FROM (
    SELECT proveedor,
           round(valor_entradas / 1e6, 1)      AS entradas_m,
           round(valor_mal_estado / 1e6, 1)    AS mal_estado_m,
           round(indice_mal_estado_valor, 1)   AS indice_valor_pct,
           registros_mal_estado,
           round(indice_mal_estado_eventos, 1) AS indice_eventos_pct,
           round(pct_devuelto_repuesto_sobre_recibido, 1) AS devuelto_repuesto_sobre_recibido_pct,
           round(pct_devolucion_efectiva, 1)   AS devolucion_efectiva_pct
      FROM mart.v_pn04_calidad_proveedor
    UNION ALL
    SELECT 'Total', round(sum(valor_entradas) / 1e6, 1), round(sum(valor_mal_estado) / 1e6, 1),
           round(100 * sum(valor_mal_estado) / sum(valor_entradas), 1), sum(registros_mal_estado),
           round(100.0 * sum(registros_mal_estado) / sum(registros_entrada), 1),
           round(100 * sum(valor_devuelto_repuesto) / sum(valor_entradas), 1),
           round(100 * sum(valor_recuperado) / sum(valor_mal_estado), 1)
      FROM mart.v_pn04_calidad_proveedor
) p
 ORDER BY proveedor = 'Total', indice_valor_pct DESC;

-- [Q11] PN-04 · Recibido vs mal estado por proveedor y material: 10 pares con mayor valor en mal estado (drill-across)
SELECT proveedor, codigo_material, nombre_material,
       registros_entrada, round(valor_recibido / 1e6, 1) AS recibido_m,
       registros_mal_estado, round(valor_mal_estado / 1e6, 1) AS mal_estado_m,
       round(indice_mal_estado_valor, 1) AS indice_valor_pct
  FROM mart.v_drill_recepcion_mal_estado
 ORDER BY valor_mal_estado DESC
 LIMIT 10;

-- [Q12] PN-05 · Meses con mayor costo de bajas (picos)
SELECT ranking_costo AS puesto, anio_mes, etapas, registros_baja, round(costo_bajas / 1e6, 1) AS costo_m
  FROM mart.v_pn05_bajas_mensual
 WHERE ranking_costo <= 5
 ORDER BY ranking_costo;

-- [Q13] PN-05 · Serie mensual de bajas por año (M$; «·» = mes sin bajas; vacío = fuera de 2021-07 a 2024-10)
SELECT anio,
       max(CASE mes_num WHEN 1  THEN CASE WHEN costo_bajas = 0 THEN '·' ELSE round(costo_bajas / 1e6, 1)::text END END) AS ene,
       max(CASE mes_num WHEN 2  THEN CASE WHEN costo_bajas = 0 THEN '·' ELSE round(costo_bajas / 1e6, 1)::text END END) AS feb,
       max(CASE mes_num WHEN 3  THEN CASE WHEN costo_bajas = 0 THEN '·' ELSE round(costo_bajas / 1e6, 1)::text END END) AS mar,
       max(CASE mes_num WHEN 4  THEN CASE WHEN costo_bajas = 0 THEN '·' ELSE round(costo_bajas / 1e6, 1)::text END END) AS abr,
       max(CASE mes_num WHEN 5  THEN CASE WHEN costo_bajas = 0 THEN '·' ELSE round(costo_bajas / 1e6, 1)::text END END) AS may,
       max(CASE mes_num WHEN 6  THEN CASE WHEN costo_bajas = 0 THEN '·' ELSE round(costo_bajas / 1e6, 1)::text END END) AS jun,
       max(CASE mes_num WHEN 7  THEN CASE WHEN costo_bajas = 0 THEN '·' ELSE round(costo_bajas / 1e6, 1)::text END END) AS jul,
       max(CASE mes_num WHEN 8  THEN CASE WHEN costo_bajas = 0 THEN '·' ELSE round(costo_bajas / 1e6, 1)::text END END) AS ago,
       max(CASE mes_num WHEN 9  THEN CASE WHEN costo_bajas = 0 THEN '·' ELSE round(costo_bajas / 1e6, 1)::text END END) AS sep,
       max(CASE mes_num WHEN 10 THEN CASE WHEN costo_bajas = 0 THEN '·' ELSE round(costo_bajas / 1e6, 1)::text END END) AS oct,
       max(CASE mes_num WHEN 11 THEN CASE WHEN costo_bajas = 0 THEN '·' ELSE round(costo_bajas / 1e6, 1)::text END END) AS nov,
       max(CASE mes_num WHEN 12 THEN CASE WHEN costo_bajas = 0 THEN '·' ELSE round(costo_bajas / 1e6, 1)::text END END) AS dic,
       round(sum(costo_bajas) / 1e6, 1) AS total_m
  FROM mart.v_pn05_bajas_mensual
 GROUP BY anio
 ORDER BY anio;

-- [Q14] Objetivo 4 · Toneladas de RCD por proceso de origen y año
SELECT coalesce(proceso_origen, 'Total') AS proceso_origen,
       round(sum(toneladas) FILTER (WHERE anio = 2021), 1) AS t_2021,
       round(sum(toneladas) FILTER (WHERE anio = 2022), 1) AS t_2022,
       round(sum(toneladas) FILTER (WHERE anio = 2023), 1) AS t_2023,
       round(sum(toneladas) FILTER (WHERE anio = 2024), 1) AS t_2024,
       round(sum(toneladas), 1)                            AS t_total,
       sum(registros)                                      AS registros
  FROM mart.v_obj4_residuos_rcd
 GROUP BY ROLLUP (proceso_origen)
 ORDER BY proceso_origen NULLS LAST;

-- [Q15] Objetivo 4 · Toneladas de RCD por origen de la causa (prevenibles = almacén + proveedor) y por clase de residuo
SELECT 'Origen de la causa' AS corte, origen_causa AS valor,
       round(sum(toneladas), 1) AS toneladas, round(100 * sum(toneladas) / sum(sum(toneladas)) OVER (), 1) AS pct
  FROM mart.v_obj4_residuos_rcd GROUP BY origen_causa
UNION ALL
SELECT 'Origen de la causa', 'Prevenibles (Almacén + Proveedor)',
       round(sum(peso_kg) FILTER (WHERE origen_causa IN ('Almacén', 'Proveedor')) / 1000, 1),
       round(100 * sum(peso_kg) FILTER (WHERE origen_causa IN ('Almacén', 'Proveedor')) / sum(peso_kg), 1)
  FROM mart.v_obj4_residuos_rcd
UNION ALL
SELECT 'Clase de residuo (Res. 0472/2017)', categoria_residuo_rcd,
       round(sum(toneladas), 1), round(100 * sum(toneladas) / sum(sum(toneladas)) OVER (), 1)
  FROM mart.v_obj4_residuos_rcd GROUP BY categoria_residuo_rcd
 ORDER BY corte DESC, toneladas DESC;

-- [Q16] Inventario · hallazgo: saldos negativos por falta de inventario inicial en la fuente
SELECT 'Material-mes del snapshot (114 materiales × 40 meses)' AS indicador, sum(materiales)::text AS valor
  FROM mart.v_inventario_mensual
UNION ALL
SELECT 'Material-mes con saldo negativo', sum(materiales_saldo_negativo)::text FROM mart.v_inventario_mensual
UNION ALL
SELECT 'Materiales con al menos un mes en saldo negativo', count(*)::text
  FROM mart.v_inventario_cierre_material WHERE meses_saldo_negativo > 0
UNION ALL
SELECT 'Materiales con saldo negativo al cierre (2024-10)', count(*)::text
  FROM mart.v_inventario_cierre_material WHERE saldo_negativo
UNION ALL
SELECT 'Filas marcadas saldo_inicial_no_registrado', count(*)::text
  FROM dw.fact_inventario_mensual WHERE saldo_inicial_no_registrado;

-- [Q17] Inventario · cinco materiales con más meses en saldo negativo (de 40) y su saldo al cierre (2024-10)
SELECT codigo_material, nombre_material, unidad_medida, meses_saldo_negativo,
       saldo_final_cantidad AS saldo_cierre, stock_minimo, bajo_stock_minimo
  FROM mart.v_inventario_cierre_material
 ORDER BY meses_saldo_negativo DESC, codigo_material
 LIMIT 5;

-- [Q18] Calidad del dato · banderas de auditoría por proceso (dim_calidad)
SELECT proceso, registros, pct_confianza_alta, cantidad_atipica, motivo_inconsistente,
       factura_duplicada, factura_no_trazable, etapa_derivada
  FROM mart.v_calidad_proceso
 ORDER BY proceso = 'Total', registros DESC;

-- [Q19] Conciliación · resumen por hoja de la fuente (recalculado en SQL y registrado por el ETL)
SELECT fuente, llaves, pares AS pares_comparados, pares_con_diferencia, suma_abs_diferencia,
       pares_etl, pares_etl_con_diferencia
  FROM mart.v_conciliacion_resumen
 ORDER BY fuente;

-- [Q20] Conciliación · Kardex_Resumen: totales de cada medida (fuente vs constelación, 114 materiales)
SELECT medida, count(*) AS materiales, sum(esperado) AS kardex_resumen, sum(obtenido) AS constelacion,
       sum(abs(coalesce(diferencia, 0))) AS suma_abs_diferencia, bool_and(conforme) AS conforme
  FROM mart.v_conciliacion_detalle
 WHERE fuente = 'Kardex_Resumen'
 GROUP BY medida
 ORDER BY medida;

-- [Q21] Conciliación · Resumen_Torres: valor total de consumo (salidas + bajas) por torre o zona
SELECT llave AS torre_zona, esperado AS resumen_torres, obtenido AS constelacion, diferencia, conforme
  FROM mart.v_conciliacion_detalle
 WHERE fuente = 'Resumen_Torres' AND medida = 'Valor_Total_Consumo'
 ORDER BY llave = 'TOTAL', llave;

-- [Q22] Conciliación · Resumen_Etapas: movimientos y valores por etapa
SELECT llave AS etapa,
       max(obtenido) FILTER (WHERE medida = 'No_Movs_Entradas') AS movs_entradas,
       max(obtenido) FILTER (WHERE medida = 'No_Movs_Salidas')  AS movs_salidas,
       max(obtenido) FILTER (WHERE medida = 'No_Movs_Bajas')    AS movs_bajas,
       round(max(obtenido) FILTER (WHERE medida = 'Valor_Neto_Consumido') / 1e6, 1) AS neto_consumido_m,
       sum(abs(diferencia))                                      AS suma_abs_diferencia,
       bool_and(conforme)                                        AS conforme
  FROM mart.v_conciliacion_detalle
 WHERE fuente = 'Resumen_Etapas'
 GROUP BY llave
 ORDER BY llave = 'TOTAL', llave;
