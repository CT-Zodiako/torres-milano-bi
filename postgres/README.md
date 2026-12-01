# PostgreSQL 18 + pgAdmin 4 + Metabase · Torres de Milano

Entorno local (Docker) donde se carga la bodega de datos del almacén: la constelación de 6 procesos
(`dw`), las hojas resumen y los controles de la carga (`stg`) y las vistas de consumo (`mart`). Metabase
muestra el tablero equivalente al de Power BI leyendo directamente esta base.

| Servicio | Imagen | Dirección en este equipo | Dentro de la red de Docker |
|---|---|---|---|
| Base de datos | `postgres:18` | `127.0.0.1:5433` | `postgres:5432` |
| pgAdmin 4 | `dpage/pgadmin4:9.19` | <http://127.0.0.1:5050> | `pgadmin:80` |
| Metabase OSS | `metabase/metabase:v0.64.9.3` (amd64 y arm64) | <http://127.0.0.1:3000> | `metabase:3000` |

## Credenciales (demostración local, no son secretos)

| Dato | Valor |
|---|---|
| Base de datos | `torres_milano` |
| Usuario / contraseña de PostgreSQL | `torres` / `torres` |
| Usuario / contraseña de pgAdmin | `admin@torresmilano.com` / `torres` (pgAdmin corre en modo escritorio y no pide inicio de sesión) |
| Usuario / contraseña de Metabase | `admin@torresmilano.com` / `torres2024` (administrador de demostración que crea `metabase/configurar_metabase.py`) |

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

Desde la carpeta del proyecto (`Trabajo final/`). El paso 1 **borra** los datos de la base, de pgAdmin y de Metabase
(después se vuelve a configurar Metabase con la sección «Metabase»).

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
| `sql/05_vistas_mart.sql` | Las 14 vistas de consumo del esquema `mart` (KPI, preguntas de negocio, drill-across, inventario, conciliación) |
| `sql/06_consultas_analiticas.sql` | Consultas analíticas numeradas (Q01…) que responden PN-01 a PN-05, el objetivo 4 y la conciliación |
| `sql/99_pruebas.sql` | Pruebas de aceptación; termina con error si alguna falla |
| `DDL_modelo_dimensional_torres_milano.sql` | Lista de inclusión (`\ir`) de los scripts 01–05, en orden (modelo + vistas `mart`) |

La lista de inclusión crea el modelo y las vistas (01 a 05). `sql/06_consultas_analiticas.sql` no crea objetos:
se ejecuta aparte, después de la carga del ETL (`psql -f sql/06_consultas_analiticas.sql`, o consulta por consulta en
pgAdmin). En pgAdmin (que no ejecuta `\ir`) se abren y ejecutan los scripts 01 a 05 en ese orden con la herramienta de
consultas.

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

## Metabase (tablero equivalente al de Power BI)

Metabase OSS corre en <http://127.0.0.1:3000> (solo en este equipo). Guarda sus preguntas, tableros y usuarios en
una base H2 interna dentro del volumen `metabase_datos`, así que lo configurado se conserva al detener y volver a
arrancar. Se conecta a la base con host `postgres`, puerto `5432` (red interna de Docker), base `torres_milano`,
usuario `torres`, y sincroniza los esquemas `dw`, `stg` y `mart`.

Credenciales de demostración local (no son secretos): `admin@torresmilano.com` / `torres2024`. Se pueden cambiar con
las variables `TM_MB_EMAIL` y `TM_MB_PASSWORD` al ejecutar los scripts. **No las use en un servidor compartido.**

Reconstruir los tableros (con PostgreSQL cargado, pasos 1–4 de arriba). Desde la carpeta del proyecto:

```bash
cd postgres && docker compose up -d && cd ..      # arranca también Metabase (tarda ~1 min la primera vez)
python3 -I metabase/verificar_metabase.py           # antes de configurar: falla (Metabase vacío)
python3 -I metabase/configurar_metabase.py          # administrador, conexión, colección, 67 preguntas y 9 tableros
python3 -I metabase/verificar_metabase.py           # KPI del documento y tarjetas sin error: 0 fallidas
```

`configurar_metabase.py` es idempotente: si se vuelve a ejecutar actualiza las preguntas y los tableros por nombre,
sin duplicarlos. Para empezar Metabase desde cero (borra solo su configuración, no los datos de PostgreSQL):
`docker compose rm -sf metabase && docker volume rm torres_milano_metabase_datos && docker compose up -d metabase`.
Qué responde cada tablero, cómo tomar las capturas y su índice: `metabase/README.md`.

## Agregar otro servicio

Se declara en `docker-compose.yml` bajo `services:`, en la red `torres_milano`, y se conecta a la base con
host `postgres`, puerto `5432`, base `torres_milano`. Los volúmenes nuevos se agregan bajo `volumes:`.

## Comandos útiles

```bash
docker compose ps                 # estado de los servicios
docker compose logs -f postgres   # registro de la base de datos
docker compose logs -f metabase   # registro de Metabase
docker compose stop               # detener sin borrar datos
docker compose start              # volver a arrancar
```
