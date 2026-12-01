-- =====================================================================
--  Torres de Milano · 05 · Vistas de consumo (esquema mart)
--
--  Capa de consumo para el tablero y para las consultas analíticas
--  (sql/06_consultas_analiticas.sql). Las vistas no guardan datos: leen
--  la constelación (dw) y las hojas resumen (stg). Se pueden volver a
--  crear en cualquier momento sin tocar los datos.
--
--  Regla de análisis cruzado (drill-across, Kimball): cada hecho se
--  agrega primero por las dimensiones conformadas que comparten (fecha,
--  material, ubicación, proveedor) y después se unen los resultados.
--  Nunca se unen dos tablas de hechos fila a fila (duplicaría valores).
--
--  Vista                              Data mart / pregunta     Hechos
--  v_kpi_d4                           KPI del documento (D4)   los 6
--  v_calidad_proceso                  Calidad del dato         4 transaccionales
--  v_pn01_desperdicio_anual    (DA)   PN-01                    recepción, consumo, baja, mal estado
--  v_pn02_mermas_ubicacion     (DA)   PN-02 · Mermas/Consumo   consumo, baja
--  v_pn03_pareto_causas               PN-03 · Mermas           baja
--  v_pn03_bajas_material              PN-03 · Mermas           baja
--  v_pn04_calidad_proveedor    (DA)   PN-04 · Abastecimiento   recepción, mal estado
--  v_drill_recepcion_mal_estado (DA)  PN-04 · Calidad prov.    recepción, mal estado
--  v_pn05_bajas_mensual               PN-05 · Mermas           baja
--  v_obj4_residuos_rcd                Objetivo 4 · Imp. amb.   residuo_rcd
--  v_inventario_mensual               Inventario               inventario_mensual
--  v_inventario_cierre_material       Inventario               inventario_mensual
--  v_conciliacion_detalle             Conciliación             recepción, consumo, baja, mal estado, inventario + stg
--  v_conciliacion_resumen             Conciliación             (sobre v_conciliacion_detalle y stg.control_etl)
--  (DA) = drill-across entre dos o más procesos.
--
--  Ejecutar después de 01–04 (en pgAdmin: abrir y ejecutar; no usa
--  comandos de psql). Las pruebas están en sql/99_pruebas.sql (grupos 7–9).
-- =====================================================================

-- ---------------------------------------------------------------------
-- KPI DEL DOCUMENTO (D4): una fila con las cifras que se reportan
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW mart.v_kpi_d4 AS
WITH movimiento AS (                 -- los 20.000 movimientos del almacén
    SELECT sk_calidad FROM dw.fact_recepcion
    UNION ALL SELECT sk_calidad FROM dw.fact_consumo_obra
    UNION ALL SELECT sk_calidad FROM dw.fact_baja
    UNION ALL SELECT sk_calidad FROM dw.fact_mal_estado),
calidad AS (
    SELECT count(*)                                               AS movimientos,
           count(*) FILTER (WHERE q.nivel_confianza = 'Alta')     AS confianza_alta,
           count(*) FILTER (WHERE q.flag_cantidad_atipica)        AS cantidad_atipica,
           count(*) FILTER (WHERE q.flag_factura_no_trazable)     AS factura_no_trazable
      FROM movimiento m JOIN dw.dim_calidad q USING (sk_calidad)),
rec AS (SELECT count(*) AS n, sum(valor_total) AS v FROM dw.fact_recepcion),
con AS (SELECT count(*) AS n, sum(valor_total) AS v FROM dw.fact_consumo_obra),
baj AS (SELECT count(*) AS n, sum(f.valor_total) AS v,
               sum(f.valor_total) FILTER (WHERE c.origen_causa = 'Almacén') AS v_almacen
          FROM dw.fact_baja f JOIN dw.dim_causa c USING (sk_causa)),
mal AS (SELECT count(*) AS n, sum(valor_total) AS v FROM dw.fact_mal_estado),
rcd AS (SELECT sum(peso_kg) AS kg FROM dw.fact_residuo_rcd)
SELECT calidad.movimientos                                     AS movimientos_totales,
       rec.n                                                   AS lineas_recepcion,
       con.n                                                   AS lineas_consumo_obra,
       baj.n                                                   AS lineas_baja,
       mal.n                                                   AS lineas_mal_estado,
       baj.v                                                   AS costo_bajas,
       round(100 * baj.v / con.v, 1)                           AS pct_mermas,
       mal.v                                                   AS valor_mal_estado,
       round(100 * mal.v / rec.v, 1)                           AS indice_mal_estado,
       round(100 * baj.v_almacen / baj.v, 1)                   AS pct_bajas_origen_almacen,
       round(rcd.kg / 1000, 1)                                 AS toneladas_rcd,
       round(100.0 * calidad.confianza_alta / calidad.movimientos, 1) AS pct_confianza_alta,
       calidad.cantidad_atipica                                AS registros_cantidad_atipica,
       calidad.factura_no_trazable                             AS registros_factura_no_trazable
  FROM calidad, rec, con, baj, mal, rcd;
COMMENT ON VIEW mart.v_kpi_d4 IS 'KPI del documento (decisión D4) en una fila: movimientos por proceso, costo de bajas, % mermas, valor e índice de mal estado, % bajas de origen almacén, toneladas RCD y calidad del dato. Porcentajes y toneladas con 1 decimal.';

-- ---------------------------------------------------------------------
-- CALIDAD DEL DATO: banderas de la dimensión de auditoría por proceso
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW mart.v_calidad_proceso AS
WITH movimiento AS (
    SELECT 'Recepción'::text AS proceso, sk_calidad FROM dw.fact_recepcion
    UNION ALL SELECT 'Consumo en obra', sk_calidad FROM dw.fact_consumo_obra
    UNION ALL SELECT 'Baja',            sk_calidad FROM dw.fact_baja
    UNION ALL SELECT 'Mal estado',      sk_calidad FROM dw.fact_mal_estado)
SELECT coalesce(m.proceso, 'Total')                                  AS proceso,
       count(*)                                                      AS registros,
       count(*) FILTER (WHERE q.nivel_confianza = 'Alta')            AS confianza_alta,
       round(100.0 * count(*) FILTER (WHERE q.nivel_confianza = 'Alta') / count(*), 1) AS pct_confianza_alta,
       count(*) FILTER (WHERE q.flag_cantidad_atipica)               AS cantidad_atipica,
       count(*) FILTER (WHERE q.flag_motivo_inconsistente)           AS motivo_inconsistente,
       count(*) FILTER (WHERE q.flag_factura_duplicada)              AS factura_duplicada,
       count(*) FILTER (WHERE q.flag_factura_no_trazable)            AS factura_no_trazable,
       count(*) FILTER (WHERE q.etapa_derivada)                      AS etapa_derivada
  FROM movimiento m JOIN dw.dim_calidad q USING (sk_calidad)
 GROUP BY ROLLUP (m.proceso);
COMMENT ON VIEW mart.v_calidad_proceso IS 'Calidad del dato por proceso transaccional (y fila Total): registros, nivel de confianza Alta y banderas de la dimensión de auditoría dim_calidad. Ningún registro se excluye; los problemas se marcan.';

-- ---------------------------------------------------------------------
-- PN-01 · Volumen e impacto financiero del desperdicio por año
--   Drill-across por dim_fecha.anio: recepción, consumo, bajas y mal
--   estado se agregan por año y luego se unen.
--   Desperdicio = bajas + mal estado no recuperado (baja total o uso
--   parcial aceptado por obra: dim_accion_mal_estado.es_desperdicio).
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW mart.v_pn01_desperdicio_anual AS
WITH
meses AS (                                   -- meses con algún movimiento
    SELECT d.anio, count(DISTINCT d.anio_mes) AS meses_con_movimientos
      FROM (SELECT sk_fecha FROM dw.fact_recepcion
            UNION SELECT sk_fecha FROM dw.fact_consumo_obra
            UNION SELECT sk_fecha FROM dw.fact_baja
            UNION SELECT sk_fecha FROM dw.fact_mal_estado) f
      JOIN dw.dim_fecha d USING (sk_fecha)
     GROUP BY d.anio),
rec AS (SELECT d.anio, sum(f.valor_total) AS valor_entradas
          FROM dw.fact_recepcion f JOIN dw.dim_fecha d USING (sk_fecha) GROUP BY d.anio),
con AS (SELECT d.anio, sum(f.valor_total) AS valor_salidas
          FROM dw.fact_consumo_obra f JOIN dw.dim_fecha d USING (sk_fecha) GROUP BY d.anio),
baj AS (SELECT d.anio, count(*) AS registros_baja, sum(f.valor_total) AS costo_bajas
          FROM dw.fact_baja f JOIN dw.dim_fecha d USING (sk_fecha) GROUP BY d.anio),
mal AS (SELECT d.anio, sum(f.valor_total) AS valor_mal_estado,
               sum(f.valor_total) FILTER (WHERE a.es_desperdicio) AS valor_mal_estado_no_recuperado
          FROM dw.fact_mal_estado f
          JOIN dw.dim_fecha d USING (sk_fecha)
          JOIN dw.dim_accion_mal_estado a USING (sk_accion_mal_estado)
         GROUP BY d.anio)
SELECT meses.anio,
       meses.meses_con_movimientos,
       coalesce(rec.valor_entradas, 0)                                     AS valor_entradas,
       coalesce(con.valor_salidas, 0)                                      AS valor_salidas,
       coalesce(baj.registros_baja, 0)                                     AS registros_baja,
       coalesce(baj.costo_bajas, 0)                                        AS costo_bajas,
       round(100 * baj.costo_bajas / nullif(con.valor_salidas, 0), 2)      AS pct_mermas,
       coalesce(mal.valor_mal_estado, 0)                                   AS valor_mal_estado,
       round(100 * mal.valor_mal_estado / nullif(rec.valor_entradas, 0), 2) AS indice_mal_estado_valor,
       coalesce(mal.valor_mal_estado_no_recuperado, 0)                     AS valor_mal_estado_no_recuperado,
       coalesce(baj.costo_bajas, 0) + coalesce(mal.valor_mal_estado_no_recuperado, 0) AS costo_total_desperdicio,
       round(coalesce(baj.costo_bajas, 0) / meses.meses_con_movimientos, 0) AS promedio_mensual_bajas
  FROM meses
  LEFT JOIN rec USING (anio)
  LEFT JOIN con USING (anio)
  LEFT JOIN baj USING (anio)
  LEFT JOIN mal USING (anio);
COMMENT ON VIEW mart.v_pn01_desperdicio_anual IS 'PN-01 (drill-across por año): valor de entradas y salidas, costo de bajas, % mermas, valor e índice de mal estado, mal estado no recuperado, costo total del desperdicio (bajas + mal estado no recuperado) y promedio mensual de bajas (costo / meses con movimientos). Valores en pesos.';

-- ---------------------------------------------------------------------
-- PN-02 · Consumo vs bajas por ubicación → % de mermas
--   Drill-across por la dimensión conformada de ubicación al nivel que
--   comparten ambos procesos (etapa y torre/zona): el consumo trae piso,
--   las bajas no («Sin registro»), por eso no se baja a piso.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW mart.v_pn02_mermas_ubicacion AS
WITH
con AS (SELECT u.etapa_constructiva, u.torre_zona, count(*) AS registros_salida, sum(f.valor_total) AS valor_salidas
          FROM dw.fact_consumo_obra f JOIN dw.dim_ubicacion u USING (sk_ubicacion)
         GROUP BY u.etapa_constructiva, u.torre_zona),
baj AS (SELECT u.etapa_constructiva, u.torre_zona, count(*) AS registros_baja, sum(f.valor_total) AS costo_bajas
          FROM dw.fact_baja f JOIN dw.dim_ubicacion u USING (sk_ubicacion)
         GROUP BY u.etapa_constructiva, u.torre_zona)
SELECT etapa_constructiva,
       torre_zona,
       coalesce(con.registros_salida, 0)                                AS registros_salida,
       coalesce(con.valor_salidas, 0)                                   AS valor_salidas,
       coalesce(baj.registros_baja, 0)                                  AS registros_baja,
       coalesce(baj.costo_bajas, 0)                                     AS costo_bajas,
       round(100 * baj.costo_bajas / nullif(con.valor_salidas, 0), 2)   AS pct_mermas,
       round(100 * coalesce(baj.costo_bajas, 0) / sum(baj.costo_bajas) OVER (), 2) AS pct_costo_bajas
  FROM con FULL JOIN baj USING (etapa_constructiva, torre_zona);
COMMENT ON VIEW mart.v_pn02_mermas_ubicacion IS 'PN-02 (drill-across consumo en obra × bajas por etapa y torre/zona): valor de salidas, costo de bajas, % mermas (bajas / salidas) y participación en el costo de las bajas. Valores en pesos.';

-- ---------------------------------------------------------------------
-- PN-03 · Pareto de motivos de baja y bajas por material
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW mart.v_pn03_pareto_causas AS
WITH por_motivo AS (
    SELECT c.motivo_detalle, c.causa_agrupada, c.origen_causa, c.genera_residuo_fisico,
           count(*) AS registros_baja, sum(f.valor_total) AS costo_bajas
      FROM dw.fact_baja f JOIN dw.dim_causa c USING (sk_causa)
     GROUP BY c.motivo_detalle, c.causa_agrupada, c.origen_causa, c.genera_residuo_fisico)
SELECT row_number() OVER (ORDER BY costo_bajas DESC)                     AS ranking,
       motivo_detalle, causa_agrupada, origen_causa, genera_residuo_fisico,
       registros_baja, costo_bajas,
       round(100 * costo_bajas / sum(costo_bajas) OVER (), 2)            AS pct_costo,
       round(100 * sum(costo_bajas) OVER (ORDER BY costo_bajas DESC ROWS UNBOUNDED PRECEDING)
                 / sum(costo_bajas) OVER (), 2)                          AS pct_acumulado
  FROM por_motivo;
COMMENT ON VIEW mart.v_pn03_pareto_causas IS 'PN-03: Pareto de los motivos de baja por costo, con su causa agrupada y origen (Obra / Almacén); % del costo y % acumulado.';

CREATE OR REPLACE VIEW mart.v_pn03_bajas_material AS
SELECT row_number() OVER (ORDER BY sum(f.valor_total) DESC, m.codigo_material) AS ranking,
       m.codigo_material, m.nombre_material, m.categoria, m.unidad_medida,
       count(*)                                                          AS registros_baja,
       sum(f.cantidad)                                                   AS cantidad_baja,
       sum(f.valor_total)                                                AS costo_bajas,
       round(100 * sum(f.valor_total) / sum(sum(f.valor_total)) OVER (), 2) AS pct_costo
  FROM dw.fact_baja f JOIN dw.dim_material m USING (sk_material)
 GROUP BY m.codigo_material, m.nombre_material, m.categoria, m.unidad_medida;
COMMENT ON VIEW mart.v_pn03_bajas_material IS 'PN-03: costo de las bajas por material (con su categoría), ordenado de mayor a menor (ranking) y % del costo total. La cantidad solo se suma por material (unidades distintas).';

-- ---------------------------------------------------------------------
-- PN-04 · Calidad de proveedores (drill-across recepción × mal estado)
--   Índice por valor   = valor mal estado / valor entradas.
--   Índice por eventos = registros de mal estado / registros de entrada.
--   % devuelto o repuesto sobre lo recibido = valor devuelto o repuesto
--   por el proveedor (devolución parcial, devolución total, reposición)
--   / valor entradas (12,4 % en total). No es la devolución efectiva.
--   Devolución efectiva = valor en mal estado recuperado o devuelto (acción
--   que recupera el costo: devolución, reposición o descuento en factura)
--   / valor mal estado (69,6 % en total), como en Power BI y Metabase.
--   Se borra antes de crearla porque CREATE OR REPLACE no puede renombrar
--   columnas de una vista existente (ninguna otra vista depende de ella).
-- ---------------------------------------------------------------------
DROP VIEW IF EXISTS mart.v_pn04_calidad_proveedor;
CREATE OR REPLACE VIEW mart.v_pn04_calidad_proveedor AS
WITH
rec AS (SELECT sk_proveedor, count(*) AS registros_entrada, sum(valor_total) AS valor_entradas
          FROM dw.fact_recepcion GROUP BY sk_proveedor),
mal AS (SELECT f.sk_proveedor, count(*) AS registros_mal_estado, sum(f.valor_total) AS valor_mal_estado,
               sum(f.valor_total) FILTER (WHERE a.accion_tomada LIKE 'Devolución%'
                                             OR a.accion_tomada LIKE 'Reposición%')  AS valor_devuelto_repuesto,
               sum(f.valor_total) FILTER (WHERE a.recupera_costo)                 AS valor_recuperado,
               sum(f.valor_total) FILTER (WHERE a.es_desperdicio)                 AS valor_no_recuperado
          FROM dw.fact_mal_estado f JOIN dw.dim_accion_mal_estado a USING (sk_accion_mal_estado)
         GROUP BY f.sk_proveedor)
SELECT p.nombre_proveedor                                                     AS proveedor,
       coalesce(rec.registros_entrada, 0)                                     AS registros_entrada,
       coalesce(rec.valor_entradas, 0)                                        AS valor_entradas,
       coalesce(mal.registros_mal_estado, 0)                                  AS registros_mal_estado,
       coalesce(mal.valor_mal_estado, 0)                                      AS valor_mal_estado,
       round(100 * mal.valor_mal_estado / nullif(rec.valor_entradas, 0), 2)   AS indice_mal_estado_valor,
       round(100.0 * mal.registros_mal_estado / nullif(rec.registros_entrada, 0), 2) AS indice_mal_estado_eventos,
       coalesce(mal.valor_devuelto_repuesto, 0)                               AS valor_devuelto_repuesto,
       round(100 * coalesce(mal.valor_devuelto_repuesto, 0) / nullif(rec.valor_entradas, 0), 2) AS pct_devuelto_repuesto_sobre_recibido,
       coalesce(mal.valor_recuperado, 0)                                      AS valor_recuperado,
       round(100 * coalesce(mal.valor_recuperado, 0) / nullif(mal.valor_mal_estado, 0), 2)    AS pct_devolucion_efectiva,
       coalesce(mal.valor_no_recuperado, 0)                                   AS valor_no_recuperado
  FROM rec FULL JOIN mal USING (sk_proveedor)
  JOIN dw.dim_proveedor p USING (sk_proveedor);
COMMENT ON VIEW mart.v_pn04_calidad_proveedor IS 'PN-04 (drill-across recepción × mal estado por proveedor): entradas, mal estado, índice de mal estado por valor y por eventos, % devuelto o repuesto sobre lo recibido (devuelto o repuesto / entradas), devolución efectiva (recuperado o devuelto / valor en mal estado) y valor no recuperado. Valores en pesos.';

CREATE OR REPLACE VIEW mart.v_drill_recepcion_mal_estado AS
WITH
rec AS (SELECT sk_proveedor, sk_material, count(*) AS registros_entrada,
               sum(cantidad) AS cantidad_recibida, sum(valor_total) AS valor_recibido
          FROM dw.fact_recepcion GROUP BY sk_proveedor, sk_material),
mal AS (SELECT sk_proveedor, sk_material, count(*) AS registros_mal_estado,
               sum(cantidad) AS cantidad_mal_estado, sum(valor_total) AS valor_mal_estado
          FROM dw.fact_mal_estado GROUP BY sk_proveedor, sk_material)
SELECT p.nombre_proveedor                                              AS proveedor,
       m.codigo_material, m.nombre_material, m.categoria, m.unidad_medida,
       coalesce(rec.registros_entrada, 0)                              AS registros_entrada,
       coalesce(rec.cantidad_recibida, 0)                              AS cantidad_recibida,
       coalesce(rec.valor_recibido, 0)                                 AS valor_recibido,
       coalesce(mal.registros_mal_estado, 0)                           AS registros_mal_estado,
       coalesce(mal.cantidad_mal_estado, 0)                            AS cantidad_mal_estado,
       coalesce(mal.valor_mal_estado, 0)                               AS valor_mal_estado,
       round(100 * mal.valor_mal_estado / nullif(rec.valor_recibido, 0), 2) AS indice_mal_estado_valor
  FROM rec FULL JOIN mal USING (sk_proveedor, sk_material)
  JOIN dw.dim_proveedor p USING (sk_proveedor)
  JOIN dw.dim_material  m USING (sk_material);
COMMENT ON VIEW mart.v_drill_recepcion_mal_estado IS 'Drill-across recibido vs mal estado por proveedor y material (dimensiones conformadas dim_proveedor y dim_material). Incluye pares que solo aparecen en un proceso; el índice queda vacío si el proveedor no entregó ese material según Entradas (factura no trazable).';

-- ---------------------------------------------------------------------
-- PN-05 · Evolución mensual de las bajas
--   Un registro por mes del periodo con movimientos (2021-07 a 2024-10),
--   incluidos los meses sin bajas (costo 0), para ver los vacíos entre
--   etapas.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW mart.v_pn05_bajas_mensual AS
WITH
periodo AS (
    SELECT DISTINCT d.anio, d.mes_num, d.mes_nombre, d.anio_mes
      FROM dw.dim_fecha d,
           (SELECT min(x.anio_mes) AS desde, max(x.anio_mes) AS hasta
              FROM dw.fact_baja f JOIN dw.dim_fecha x USING (sk_fecha)) r
     WHERE d.anio_mes BETWEEN r.desde AND r.hasta),
baj AS (
    SELECT d.anio_mes, count(*) AS registros_baja, sum(f.valor_total) AS costo_bajas,
           string_agg(DISTINCT u.etapa_constructiva, ', ') AS etapas
      FROM dw.fact_baja f
      JOIN dw.dim_fecha d USING (sk_fecha)
      JOIN dw.dim_ubicacion u USING (sk_ubicacion)
     GROUP BY d.anio_mes)
SELECT p.anio, p.mes_num, p.mes_nombre, p.anio_mes,
       coalesce(b.etapas, '—')                                  AS etapas,
       coalesce(b.registros_baja, 0)                            AS registros_baja,
       coalesce(b.costo_bajas, 0)                               AS costo_bajas,
       rank() OVER (ORDER BY coalesce(b.costo_bajas, 0) DESC)   AS ranking_costo
  FROM periodo p LEFT JOIN baj b USING (anio_mes);
COMMENT ON VIEW mart.v_pn05_bajas_mensual IS 'PN-05: serie mensual de las bajas (registros y costo) de 2021-07 a 2024-10, incluidos los meses sin movimientos, con las etapas que reportaron bajas y el ranking de meses por costo (picos).';

-- ---------------------------------------------------------------------
-- OBJETIVO 4 · Impacto ambiental: toneladas de RCD estimadas
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW mart.v_obj4_residuos_rcd AS
SELECT d.anio,
       c.clase_causa                     AS proceso_origen,      -- Baja / Mal estado
       c.origen_causa,                                           -- Obra / Almacén / Proveedor
       c.causa_agrupada,
       m.categoria                       AS categoria_material,
       m.categoria_residuo_rcd,
       count(*)                          AS registros,
       sum(f.peso_kg)                    AS peso_kg,
       round(sum(f.peso_kg) / 1000, 3)   AS toneladas,
       sum(f.valor_total)                AS valor_residuo
  FROM dw.fact_residuo_rcd f
  JOIN dw.dim_fecha    d USING (sk_fecha)
  JOIN dw.dim_causa    c USING (sk_causa)
  JOIN dw.dim_material m USING (sk_material)
 GROUP BY d.anio, c.clase_causa, c.origen_causa, c.causa_agrupada, m.categoria, m.categoria_residuo_rcd;
COMMENT ON VIEW mart.v_obj4_residuos_rcd IS 'Objetivo 4: residuos de construcción (RCD) estimados por año, proceso de origen (Baja / Mal estado), origen y agrupación de la causa, categoría de material y clase de residuo (Res. 0472 de 2017). Peso = cantidad × peso de referencia por unidad.';

-- ---------------------------------------------------------------------
-- INVENTARIO (snapshot periódico; los saldos son semiaditivos: se
-- suman entre materiales de un mismo mes, nunca entre meses)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW mart.v_inventario_mensual AS
SELECT d.anio_mes,
       count(*)                                                AS materiales,
       count(*) FILTER (WHERE i.mes_con_movimientos)           AS materiales_con_movimientos,
       count(*) FILTER (WHERE i.saldo_negativo)                AS materiales_saldo_negativo,
       count(*) FILTER (WHERE i.bajo_stock_minimo)             AS materiales_bajo_stock_minimo,
       sum(i.valor_entradas)                                   AS valor_entradas,
       sum(i.valor_salidas)                                    AS valor_salidas,
       sum(i.valor_bajas)                                      AS valor_bajas,
       sum(i.valor_saldo_final)                                AS valor_saldo_final
  FROM dw.fact_inventario_mensual i JOIN dw.dim_fecha d USING (sk_fecha)
 GROUP BY d.anio_mes;
COMMENT ON VIEW mart.v_inventario_mensual IS 'Inventario por mes (2021-07 a 2024-10): materiales con movimientos, con saldo negativo y bajo stock mínimo, flujos del mes y valor del saldo final (semiaditivo: suma entre materiales del mes). Los saldos negativos evidencian que la fuente no trae inventario inicial.';

CREATE OR REPLACE VIEW mart.v_inventario_cierre_material AS
SELECT DISTINCT ON (m.sk_material)
       m.codigo_material, m.nombre_material, m.categoria, m.unidad_medida,
       d.anio_mes                                              AS mes_corte,
       i.saldo_final_cantidad,
       m.stock_minimo,
       i.valor_saldo_final,
       i.saldo_negativo,
       i.bajo_stock_minimo,
       count(*) FILTER (WHERE i.saldo_negativo) OVER (PARTITION BY m.sk_material) AS meses_saldo_negativo,
       i.saldo_inicial_no_registrado
  FROM dw.fact_inventario_mensual i
  JOIN dw.dim_material m USING (sk_material)
  JOIN dw.dim_fecha    d USING (sk_fecha)
 ORDER BY m.sk_material, i.sk_fecha DESC;
COMMENT ON VIEW mart.v_inventario_cierre_material IS 'Inventario al último mes del snapshot (2024-10) por material: saldo final (= Saldo_Actual de Kardex_Resumen), stock mínimo, alertas y número de meses con saldo negativo. Saldo acumulado desde 2021-07 sin saldo inicial (marcado, no inventado).';

-- ---------------------------------------------------------------------
-- CONCILIACIÓN contra las hojas resumen de la fuente
--   Recalcula en SQL, en formato largo (fuente, llave, medida), lo que
--   reportan Kardex_Resumen (por material), Resumen_Etapas (por etapa y
--   TOTAL) y Resumen_Torres (por torre/zona y TOTAL).
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW mart.v_conciliacion_detalle AS
SELECT fuente, llave, medida, esperado, obtenido,
       obtenido - esperado                          AS diferencia,
       esperado IS NOT DISTINCT FROM obtenido       AS conforme
  FROM (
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
      FROM src_torres s FULL JOIN dw_torres d USING (llave, medida)
  ) c;
COMMENT ON VIEW mart.v_conciliacion_detalle IS 'Conciliación recalculada en SQL: un registro por hoja resumen de la fuente, llave (material, etapa o torre/zona) y medida, con el valor de la fuente (esperado), el de la constelación (obtenido) y la diferencia.';

CREATE OR REPLACE VIEW mart.v_conciliacion_resumen AS
WITH
sql_rec AS (
    SELECT fuente,
           count(DISTINCT llave)                                         AS llaves,
           count(*)                                                      AS pares,
           count(*) FILTER (WHERE NOT conforme)                          AS pares_con_diferencia,
           sum(abs(coalesce(obtenido, 0) - coalesce(esperado, 0)))       AS suma_abs_diferencia
      FROM mart.v_conciliacion_detalle
     GROUP BY fuente),
etl AS (
    SELECT substr(grupo, length('Conciliación ') + 1)                    AS fuente,
           count(*)                                                      AS pares_etl,
           count(*) FILTER (WHERE NOT conforme)                          AS pares_etl_con_diferencia
      FROM stg.control_etl
     WHERE grupo LIKE 'Conciliación %'
     GROUP BY grupo)
SELECT fuente, llaves, pares, pares_con_diferencia, suma_abs_diferencia,
       coalesce(etl.pares_etl, 0)                                        AS pares_etl,
       coalesce(etl.pares_etl_con_diferencia, 0)                         AS pares_etl_con_diferencia
  FROM sql_rec LEFT JOIN etl USING (fuente);
COMMENT ON VIEW mart.v_conciliacion_resumen IS 'Resumen de la conciliación por hoja resumen (Kardex_Resumen, Resumen_Etapas, Resumen_Torres): llaves y pares comparados, pares con diferencia y suma de |diferencias| recalculados en SQL, junto con lo que registró el ETL en stg.control_etl.';
