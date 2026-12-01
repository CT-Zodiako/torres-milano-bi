-- =====================================================================
--  Torres de Milano · Rol de solo lectura para Metabase
--
--  Metabase se conecta a PostgreSQL con este rol y no con `torres` (dueño
--  del modelo): solo puede leer dw, stg y mart. Cualquier INSERT, UPDATE,
--  DELETE o CREATE enviado desde Metabase falla por permisos.
--
--  Credenciales de demostración local (no son secretos; los puertos solo
--  escuchan en 127.0.0.1):   torres_lectura / lectura2024
--
--  Idempotente: se puede ejecutar cuantas veces se quiera. Ejecutar con el
--  usuario `torres` después del modelo (DDL 01–05), desde la carpeta postgres/:
--    docker compose exec -T postgres psql -U torres -d torres_milano \
--        -f /proyecto/metabase/rol_lectura_metabase.sql
--  Los privilegios por defecto cubren tablas y vistas que `torres` cree
--  después en esos esquemas (por ejemplo, al volver a crear las vistas mart).
-- =====================================================================
\set ON_ERROR_STOP on

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'torres_lectura') THEN
        CREATE ROLE torres_lectura LOGIN PASSWORD 'lectura2024';
    END IF;
END
$$;

-- Si el rol ya existía: se fija la contraseña de demostración y se quita cualquier atributo de más.
ALTER ROLE torres_lectura WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS
    PASSWORD 'lectura2024';

GRANT CONNECT ON DATABASE torres_milano TO torres_lectura;
GRANT USAGE ON SCHEMA dw, stg, mart TO torres_lectura;
GRANT SELECT ON ALL TABLES IN SCHEMA dw, stg, mart TO torres_lectura;   -- incluye las vistas

-- Objetos que `torres` cree en el futuro en esos esquemas.
ALTER DEFAULT PRIVILEGES FOR ROLE torres IN SCHEMA dw, stg, mart GRANT SELECT ON TABLES TO torres_lectura;

-- Comprobación: lectura sí, escritura no.
SELECT r.rolname,
       has_schema_privilege(r.rolname, 'dw', 'CREATE')                  AS crea_en_dw,
       has_table_privilege(r.rolname, 'dw.fact_baja', 'SELECT')          AS lee_fact_baja,
       has_table_privilege(r.rolname, 'mart.v_kpi_d4', 'SELECT')         AS lee_v_kpi_d4,
       has_table_privilege(r.rolname, 'stg.control_etl', 'SELECT')       AS lee_control_etl,
       has_table_privilege(r.rolname, 'dw.fact_baja', 'INSERT,UPDATE,DELETE,TRUNCATE') AS escribe_fact_baja
  FROM pg_roles r WHERE r.rolname = 'torres_lectura';
