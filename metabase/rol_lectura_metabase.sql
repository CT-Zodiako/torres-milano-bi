-- =====================================================================
--  Torres de Milano · Rol de solo lectura para Metabase
--
--  Metabase se conecta a PostgreSQL con este rol y no con `torres` (dueño
--  del modelo): solo puede leer dw, stg y mart. No puede modificar datos
--  (INSERT, UPDATE, DELETE, TRUNCATE), crear objetos en esos esquemas ni
--  crear tablas temporales (se revoca TEMPORARY de PUBLIC en la base).
--
--  Credenciales de demostración local (no son secretos; los puertos solo
--  escuchan en 127.0.0.1):   torres_lectura / lectura2024
--
--  Idempotente: se puede ejecutar cuantas veces se quiera. Ejecutar con el
--  usuario `torres` DESPUÉS del modelo (DDL 01–05), desde la carpeta postgres/:
--    docker compose exec -T postgres psql -U torres -d torres_milano \
--        -f /proyecto/metabase/rol_lectura_metabase.sql
--  Volver a ejecutarlo siempre que se reconstruya la base (docker compose
--  down -v borra también este rol) o se borren y creen de nuevo los esquemas
--  dw, stg o mart (con el esquema se pierden sus permisos y privilegios por
--  defecto). Los privilegios por defecto cubren las tablas y vistas que
--  `torres` cree después en esos esquemas mientras existan.
--
--  `torres` es superusuario y dueño de la base: revocar TEMPORARY de PUBLIC no
--  le afecta (el ETL, sql/99_pruebas.sql y pgAdmin siguen creando temporales).
--
--  Termina con error (código distinto de 0) si al final algún permiso no es
--  el esperado.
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
REVOKE TEMPORARY ON DATABASE torres_milano FROM PUBLIC;                -- sin tablas temporales
GRANT USAGE ON SCHEMA dw, stg, mart TO torres_lectura;
GRANT SELECT ON ALL TABLES IN SCHEMA dw, stg, mart TO torres_lectura;   -- incluye las vistas

-- Objetos que `torres` cree en el futuro en esos esquemas.
ALTER DEFAULT PRIVILEGES FOR ROLE torres IN SCHEMA dw, stg, mart GRANT SELECT ON TABLES TO torres_lectura;

-- ---------------------------------------------------------------------
-- Comprobación: lectura sí, escritura no. Falla si algo no es lo esperado.
-- ---------------------------------------------------------------------
DO $$
DECLARE
    problemas text[] := '{}';
    r record;
    n_objetos int := 0;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'torres_lectura' AND rolcanlogin
                     AND NOT rolsuper AND NOT rolcreatedb AND NOT rolcreaterole AND NOT rolbypassrls) THEN
        problemas := array_append(problemas, 'atributos del rol (LOGIN sin SUPERUSER/CREATEDB/CREATEROLE/BYPASSRLS)');
    END IF;
    IF NOT has_database_privilege('torres_lectura', 'torres_milano', 'CONNECT') THEN
        problemas := array_append(problemas, 'sin CONNECT en torres_milano');
    END IF;
    IF has_database_privilege('torres_lectura', 'torres_milano', 'TEMPORARY') THEN
        problemas := array_append(problemas, 'puede crear tablas temporales (TEMPORARY)');
    END IF;
    IF has_database_privilege('torres_lectura', 'torres_milano', 'CREATE') THEN
        problemas := array_append(problemas, 'puede crear esquemas (CREATE en la base)');
    END IF;
    FOR r IN SELECT s AS esquema FROM unnest(ARRAY['dw', 'stg', 'mart']) s LOOP
        IF NOT has_schema_privilege('torres_lectura', r.esquema, 'USAGE') THEN
            problemas := array_append(problemas, format('sin USAGE en %s', r.esquema));
        END IF;
        IF has_schema_privilege('torres_lectura', r.esquema, 'CREATE') THEN
            problemas := array_append(problemas, format('CREATE en %s', r.esquema));
        END IF;
        IF NOT EXISTS (SELECT 1 FROM pg_default_acl a JOIN pg_namespace n ON n.oid = a.defaclnamespace
                        WHERE n.nspname = r.esquema AND a.defaclrole = 'torres'::regrole AND a.defaclobjtype = 'r'
                          AND a.defaclacl::text LIKE '%torres_lectura=r/%') THEN
            problemas := array_append(problemas, format('sin privilegio por defecto SELECT en %s', r.esquema));
        END IF;
    END LOOP;
    FOR r IN SELECT format('%I.%I', n.nspname, c.relname) AS objeto
               FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
              WHERE n.nspname IN ('dw', 'stg', 'mart') AND c.relkind IN ('r', 'v', 'm', 'p') LOOP
        n_objetos := n_objetos + 1;
        IF NOT has_table_privilege('torres_lectura', r.objeto, 'SELECT') THEN
            problemas := array_append(problemas, format('sin SELECT en %s', r.objeto));
        END IF;
        IF has_table_privilege('torres_lectura', r.objeto, 'INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN
            problemas := array_append(problemas, format('puede escribir en %s', r.objeto));
        END IF;
    END LOOP;
    IF n_objetos = 0 THEN
        problemas := array_append(problemas, 'no hay tablas ni vistas en dw, stg y mart (¿se ejecutó el DDL?)');
    END IF;
    IF cardinality(problemas) > 0 THEN
        RAISE EXCEPTION 'torres_lectura: permisos incorrectos: %', array_to_string(problemas, '; ');
    END IF;
    RAISE NOTICE 'torres_lectura correcto: SELECT en % tablas y vistas de dw, stg y mart; sin escritura, sin CREATE, sin TEMPORARY',
        n_objetos;
END
$$;
