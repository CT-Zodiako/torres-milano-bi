-- =====================================================================
--  Torres de Milano · 07 · Carga de la bodega desde los CSV del ETL
--
--  Carga los 19 CSV de salida_etl/csv_postgresql/ (los genera el cuaderno
--  02_ETL_Torres_Milano.ipynb) en dw y stg. Deja la base igual que la
--  carga del cuaderno: vacía las 19 tablas con un solo TRUNCATE y las
--  carga de nuevo, todo en UNA transacción (si algo falla, no cambia nada).
--  Se puede ejecutar cuantas veces se quiera.
--
--  El modelo no usa columnas de identidad ni secuencias: las llaves
--  sustitutas y los miembros -1 «No aplica» vienen en los CSV.
--
--  Requiere el modelo creado (DDL_modelo_dimensional_torres_milano.sql).
--  Las rutas son las del contenedor (docker-compose monta la raíz del
--  repositorio en /proyecto), así que se ejecuta con el psql del
--  contenedor, desde la carpeta postgres/:
--      docker compose exec -T postgres psql -U torres -d torres_milano \
--          -f /proyecto/sql/07_carga_csv.sql
--  Después: sql/99_pruebas.sql (0 fallidas) y metabase/rol_lectura_metabase.sql.
-- =====================================================================
\set ON_ERROR_STOP on

BEGIN;

-- Mismo TRUNCATE que el cuaderno: las 19 tablas a la vez (las FK quedan dentro del conjunto).
TRUNCATE TABLE
    dw.dim_fecha, dw.dim_material, dw.dim_ubicacion, dw.dim_proveedor, dw.dim_calidad, dw.dim_causa,
    dw.dim_accion_mal_estado, dw.dim_estado_recepcion,
    dw.fact_recepcion, dw.fact_consumo_obra, dw.fact_baja, dw.fact_mal_estado, dw.fact_inventario_mensual,
    dw.fact_residuo_rcd,
    stg.kardex_resumen, stg.resumen_etapas, stg.resumen_torres, stg.bitacora_calidad, stg.control_etl;

-- Dimensiones primero (incluyen los miembros -1), después los hechos que las referencian.
\copy dw.dim_fecha               FROM '/proyecto/salida_etl/csv_postgresql/dim_fecha.csv'               WITH (FORMAT csv, HEADER true)
\copy dw.dim_material            FROM '/proyecto/salida_etl/csv_postgresql/dim_material.csv'            WITH (FORMAT csv, HEADER true)
\copy dw.dim_ubicacion           FROM '/proyecto/salida_etl/csv_postgresql/dim_ubicacion.csv'           WITH (FORMAT csv, HEADER true)
\copy dw.dim_proveedor           FROM '/proyecto/salida_etl/csv_postgresql/dim_proveedor.csv'           WITH (FORMAT csv, HEADER true)
\copy dw.dim_calidad             FROM '/proyecto/salida_etl/csv_postgresql/dim_calidad.csv'             WITH (FORMAT csv, HEADER true)
\copy dw.dim_causa               FROM '/proyecto/salida_etl/csv_postgresql/dim_causa.csv'               WITH (FORMAT csv, HEADER true)
\copy dw.dim_accion_mal_estado   FROM '/proyecto/salida_etl/csv_postgresql/dim_accion_mal_estado.csv'   WITH (FORMAT csv, HEADER true)
\copy dw.dim_estado_recepcion    FROM '/proyecto/salida_etl/csv_postgresql/dim_estado_recepcion.csv'    WITH (FORMAT csv, HEADER true)

\copy dw.fact_recepcion          FROM '/proyecto/salida_etl/csv_postgresql/fact_recepcion.csv'          WITH (FORMAT csv, HEADER true)
\copy dw.fact_consumo_obra       FROM '/proyecto/salida_etl/csv_postgresql/fact_consumo_obra.csv'       WITH (FORMAT csv, HEADER true)
\copy dw.fact_baja               FROM '/proyecto/salida_etl/csv_postgresql/fact_baja.csv'               WITH (FORMAT csv, HEADER true)
\copy dw.fact_mal_estado         FROM '/proyecto/salida_etl/csv_postgresql/fact_mal_estado.csv'         WITH (FORMAT csv, HEADER true)
\copy dw.fact_inventario_mensual FROM '/proyecto/salida_etl/csv_postgresql/fact_inventario_mensual.csv' WITH (FORMAT csv, HEADER true)
\copy dw.fact_residuo_rcd        FROM '/proyecto/salida_etl/csv_postgresql/fact_residuo_rcd.csv'        WITH (FORMAT csv, HEADER true)

-- Hojas resumen de la fuente, bitácora de calidad y controles del ETL.
\copy stg.kardex_resumen         FROM '/proyecto/salida_etl/csv_postgresql/stg_kardex_resumen.csv'      WITH (FORMAT csv, HEADER true)
\copy stg.resumen_etapas         FROM '/proyecto/salida_etl/csv_postgresql/stg_resumen_etapas.csv'      WITH (FORMAT csv, HEADER true)
\copy stg.resumen_torres         FROM '/proyecto/salida_etl/csv_postgresql/stg_resumen_torres.csv'      WITH (FORMAT csv, HEADER true)
\copy stg.bitacora_calidad       FROM '/proyecto/salida_etl/csv_postgresql/stg_bitacora_calidad.csv'    WITH (FORMAT csv, HEADER true)
\copy stg.control_etl            FROM '/proyecto/salida_etl/csv_postgresql/stg_control_etl.csv'         WITH (FORMAT csv, HEADER true)

COMMIT;

\echo 'Carga desde CSV confirmada (COMMIT): 19 tablas de dw y stg.'
