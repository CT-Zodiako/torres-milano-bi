# PostgreSQL 18 + pgAdmin 4 · Torres de Milano

Entorno local (Docker) donde se carga la bodega de datos del almacén: la constelación de 6 procesos
(`dw`), las hojas resumen y los controles de la carga (`stg`) y, más adelante, las vistas de consumo (`mart`).

| Servicio | Imagen | Dirección en este equipo | Dentro de la red de Docker |
|---|---|---|---|
| Base de datos | `postgres:18` | `127.0.0.1:5433` | `postgres:5432` |
| pgAdmin 4 | `dpage/pgadmin4:9.19` | <http://127.0.0.1:5050> | `pgadmin:80` |

## Credenciales (demostración local, no son secretos)

| Dato | Valor |
|---|---|
| Base de datos | `torres_milano` |
| Usuario / contraseña de PostgreSQL | `torres` / `torres` |
| Usuario / contraseña de pgAdmin | `admin@torresmilano.com` / `torres` (pgAdmin corre en modo escritorio y no pide inicio de sesión) |

Son valores fijos para una demostración en un solo equipo: los puertos solo escuchan en `127.0.0.1`.
**No use estas credenciales en un servidor compartido.** El servidor «Torres de Milano (PostgreSQL 18)»
ya aparece registrado en pgAdmin (`servers.json`) y se conecta sin pedir contraseña (archivo `pgpass`).

## Puertos

PostgreSQL se publica por defecto en el puerto **5433** del equipo (no en 5432) porque en el equipo donde se
construyó el proyecto el 5432 ya lo usaba otra base de datos. Dentro de Docker sigue siendo el 5432.
Para usar otro puerto (por ejemplo 5432 en un equipo donde esté libre):

```bash
TM_PG_PUERTO=5432 docker compose up -d     # PowerShell: $env:TM_PG_PUERTO=5432; docker compose up -d
export PGPORT=5432                          # para el ETL y para psql
```

## Reconstruir todo desde cero

Desde la carpeta del proyecto (`Trabajo final/`). El paso 1 **borra** los datos de la base y de pgAdmin.

```bash
# 1. Servidor vacío (borra los volúmenes anteriores) y arranque
cd postgres
docker compose down -v
docker compose up -d

# 2. Modelo: esquemas, dimensiones, hechos y tablas de control
docker compose exec -T postgres psql -U torres -d torres_milano -f /proyecto/DDL_modelo_dimensional_torres_milano.sql

# 3. ETL: limpia, modela, concilia y carga en una transacción (además genera CSV, ZIP y Excel)
cd ..
python3.12 -m venv /tmp/torres_milano_venv
/tmp/torres_milano_venv/bin/pip install -r requirements.txt
/tmp/torres_milano_venv/bin/jupyter nbconvert --to notebook --execute --inplace 02_ETL_Torres_Milano.ipynb

# 4. Pruebas de aceptación (conteos, integridad, grano, cifras del documento y conciliación)
cd postgres
docker compose exec -T postgres psql -U torres -d torres_milano -f /proyecto/sql/99_pruebas.sql
```

El contenedor de PostgreSQL ve la carpeta del proyecto en `/proyecto` (solo lectura), por eso los scripts se
ejecutan con el `psql` del contenedor. Con un `psql` instalado en el equipo funciona igual:

```bash
export PGHOST=localhost PGPORT=5433 PGUSER=torres PGPASSWORD=torres PGDATABASE=torres_milano
psql -f DDL_modelo_dimensional_torres_milano.sql
psql -f sql/99_pruebas.sql
```

El ETL lee la conexión de esas mismas variables (`PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER`, `PGPASSWORD`);
si no existen usa los valores de esta tabla. Se puede volver a ejecutar cuantas veces se quiera: vacía las
tablas y las carga de nuevo dentro de la misma transacción.

## Scripts SQL

| Archivo | Contenido |
|---|---|
| `sql/01_esquemas.sql` | Esquemas `stg`, `dw`, `mart` |
| `sql/02_dimensiones.sql` | Dimensiones conformadas y propias, con miembros −1 «No aplica» |
| `sql/03_hechos.sql` | Las 6 tablas de hechos con su grano, FK, CHECK e índices |
| `sql/04_staging_control.sql` | Hojas resumen de la fuente, bitácora de calidad y controles del ETL |
| `sql/99_pruebas.sql` | Pruebas de aceptación; termina con error si alguna falla |
| `DDL_modelo_dimensional_torres_milano.sql` | Lista de inclusión (`\ir`) de los scripts 01–04, en orden |

En pgAdmin (que no ejecuta `\ir`) se abren y ejecutan los scripts 01 a 04 en ese orden con la herramienta de consultas.

## Carga alternativa con los CSV

El ETL deja un CSV por tabla en `salida_etl/csv_postgresql/` (y en `csv_postgresql.zip`), con las columnas en el
orden del DDL. Con el modelo creado y las tablas vacías, se cargan dimensiones primero y hechos al final:

```text
\copy dw.dim_fecha FROM 'salida_etl/csv_postgresql/dim_fecha.csv' CSV HEADER
… (dim_material, dim_ubicacion, dim_proveedor, dim_calidad, dim_causa, dim_accion_mal_estado, dim_estado_recepcion)
\copy dw.fact_recepcion FROM 'salida_etl/csv_postgresql/fact_recepcion.csv' CSV HEADER
… (fact_consumo_obra, fact_baja, fact_mal_estado, fact_inventario_mensual, fact_residuo_rcd)
\copy stg.kardex_resumen FROM 'salida_etl/csv_postgresql/stg_kardex_resumen.csv' CSV HEADER
… (stg_resumen_etapas, stg_resumen_torres, stg_bitacora_calidad, stg_control_etl)
```

## Agregar otro servicio (por ejemplo Metabase)

Se declara en `docker-compose.yml` bajo `services:`, en la red `torres_milano`, y se conecta a la base con
host `postgres`, puerto `5432`, base `torres_milano`. Los volúmenes nuevos se agregan bajo `volumes:`.

## Comandos útiles

```bash
docker compose ps                 # estado de los servicios
docker compose logs -f postgres   # registro de la base de datos
docker compose stop               # detener sin borrar datos
docker compose start              # volver a arrancar
```
