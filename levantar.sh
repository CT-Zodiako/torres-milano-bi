#!/usr/bin/env bash
# =====================================================================
#  Torres de Milano · Levanta todo el proyecto con un solo comando
#
#  PostgreSQL 18 + pgAdmin 4 + Metabase en Docker, carga de la bodega
#  (modelo + datos), pruebas de aceptación, rol de solo lectura y tablero
#  de Metabase configurado y verificado. Se puede repetir: si la base ya
#  tiene datos no los vuelve a cargar.
#
#      ./levantar.sh            # desde cualquier carpeta
#      ./levantar.sh --ayuda    # opciones
#
#  Credenciales: valores de demostración local, no secretos (ver README.md).
# =====================================================================
set -euo pipefail

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE=(docker compose -f "$RAIZ/postgres/docker-compose.yml")
export TM_PG_PUERTO="${TM_PG_PUERTO:-5433}"
export TM_MB_PUERTO="${TM_MB_PUERTO:-3000}"
PUERTO_PGADMIN=5050
VENV_ETL=/tmp/torres_milano_venv

REINICIAR=0
CON_ETL=0
VERIFICAR=1

ayuda() {
    cat <<EOF
Uso: ./levantar.sh [opciones]

Levanta PostgreSQL, pgAdmin y Metabase (Docker), crea el modelo y carga los datos
si la base está vacía, corre las pruebas de aceptación, crea el rol de solo lectura
y configura y verifica el tablero de Metabase. Se puede ejecutar cuantas veces se
quiera: si la base ya tiene datos, no los vuelve a cargar.

Opciones:
  --ayuda          Muestra esta ayuda y termina.
  --reiniciar      DESTRUCTIVO: borra contenedores y volúmenes del proyecto (datos de
                   PostgreSQL, pgAdmin y Metabase) y reconstruye todo desde cero.
  --etl            Carga los datos ejecutando el cuaderno 02_ETL_Torres_Milano.ipynb
                   (necesita python3.12; crea un entorno en $VENV_ETL) en lugar de
                   los CSV de salida_etl/csv_postgresql/. Siempre recarga (el ETL vacía
                   y carga las tablas) y regenera salida_etl/ y csv_postgresql.zip.
  --sin-verificar  No ejecuta metabase/verificar_metabase.py al final.

Variables de entorno:
  TM_PG_PUERTO     Puerto de PostgreSQL en este equipo (por defecto 5433).
  TM_MB_PUERTO     Puerto de Metabase en este equipo (por defecto 3000).

Ejemplo con otros puertos:  TM_PG_PUERTO=5434 TM_MB_PUERTO=3001 ./levantar.sh
EOF
}

paso() { printf '\n==> %s\n' "$*"; }

error() {
    printf '\nERROR: %s\n' "$*" >&2
    exit 1
}

# psql del contenedor (ve la raíz del repositorio en /proyecto, solo lectura).
psql_bd() {
    "${COMPOSE[@]}" exec -T postgres psql -X -q -v ON_ERROR_STOP=1 -U torres -d torres_milano "$@"
}

# Ejecuta un script SQL del contenedor; si falla, muestra su salida y termina.
sql_archivo() {
    local ruta="$1" descripcion="$2" salida
    if ! salida="$(psql_bd -f "$ruta" 2>&1)"; then
        printf '%s\n' "$salida" | tail -n 40 >&2
        error "Falló: $descripcion ($ruta)."
    fi
    SALIDA_SQL="$salida"
}

# 0 si algo escucha en 127.0.0.1:<puerto>.
puerto_ocupado() {
    python3 -I -c 'import socket, sys
s = socket.socket(); s.settimeout(1)
sys.exit(0 if s.connect_ex(("127.0.0.1", int(sys.argv[1]))) == 0 else 1)' "$1"
}

# Falla si el puerto está ocupado por algo que no es el contenedor de este proyecto.
revisar_puerto() {
    local puerto="$1" contenedor="$2" interno="$3" servicio="$4" sugerencia="$5"
    if puerto_ocupado "$puerto" && ! docker port "$contenedor" "$interno" 2>/dev/null | grep -q ":$puerto\$"; then
        error "El puerto $puerto ($servicio) está ocupado por otro programa.
  Vea quién lo usa: lsof -nP -iTCP:$puerto -sTCP:LISTEN   (Windows: netstat -ano | findstr :$puerto)
  $sugerencia"
    fi
}

# ---------------------------------------------------------------------
# Opciones
# ---------------------------------------------------------------------
for opcion in "$@"; do
    case "$opcion" in
        --ayuda | -h | --help) ayuda; exit 0 ;;
        --reiniciar) REINICIAR=1 ;;
        --etl) CON_ETL=1 ;;
        --sin-verificar) VERIFICAR=0 ;;
        *) error "Opción desconocida: $opcion (vea ./levantar.sh --ayuda)" ;;
    esac
done

# ---------------------------------------------------------------------
# 1. Requisitos
# ---------------------------------------------------------------------
paso "Revisando requisitos"
command -v docker >/dev/null 2>&1 \
    || error "Docker no está instalado. Instale Docker Desktop (https://www.docker.com/products/docker-desktop/) y vuelva a ejecutar ./levantar.sh. En Windows, ejecútelo desde WSL2 o Git Bash."
docker info >/dev/null 2>&1 \
    || error "Docker está instalado pero no está corriendo. Abra Docker Desktop, espere a que diga «Engine running» y vuelva a ejecutar ./levantar.sh."
docker compose version >/dev/null 2>&1 \
    || error "Falta Docker Compose v2 (el comando «docker compose»). Actualice Docker Desktop."
command -v python3 >/dev/null 2>&1 \
    || error "Falta python3 (solo biblioteca estándar). Instálelo desde https://www.python.org/downloads/ y vuelva a intentar."
if [ "$CON_ETL" -eq 1 ]; then
    command -v python3.12 >/dev/null 2>&1 \
        || error "--etl necesita python3.12 (las versiones de requirements.txt son para 3.12). Instálelo o quite --etl para cargar desde los CSV."
fi
echo "Docker, Docker Compose v2 y python3: correctos."

if [ "$REINICIAR" -eq 1 ]; then
    paso "--reiniciar: borrando el entorno anterior"
    echo "Se borran los contenedores torres_milano_postgres, torres_milano_pgadmin y torres_milano_metabase"
    echo "y los volúmenes torres_milano_pg_datos (base de datos), torres_milano_pgadmin_datos (pgAdmin)"
    echo "y torres_milano_metabase_datos (preguntas, tableros y usuarios de Metabase)."
    "${COMPOSE[@]}" down -v || error "No se pudo borrar el entorno anterior (docker compose down -v)."
fi

revisar_puerto "$TM_PG_PUERTO" torres_milano_postgres 5432 "PostgreSQL" \
    "Use otro puerto, por ejemplo: TM_PG_PUERTO=5434 ./levantar.sh"
revisar_puerto "$TM_MB_PUERTO" torres_milano_metabase 3000 "Metabase" \
    "Use otro puerto, por ejemplo: TM_MB_PUERTO=3001 ./levantar.sh"
revisar_puerto "$PUERTO_PGADMIN" torres_milano_pgadmin 80 "pgAdmin" \
    "pgAdmin usa siempre el 5050: cierre el programa que lo ocupa."
echo "Puertos disponibles: PostgreSQL $TM_PG_PUERTO, Metabase $TM_MB_PUERTO, pgAdmin $PUERTO_PGADMIN."

# ---------------------------------------------------------------------
# 2. Servicios
# ---------------------------------------------------------------------
paso "Arrancando PostgreSQL, pgAdmin y Metabase (la primera vez descarga imágenes y Metabase tarda 1–2 min)"
"${COMPOSE[@]}" up -d --wait --wait-timeout 420 \
    || error "Los servicios no quedaron listos. Revise el registro: docker compose -f \"$RAIZ/postgres/docker-compose.yml\" logs"

# ---------------------------------------------------------------------
# 3. Modelo y datos
# ---------------------------------------------------------------------
paso "Revisando el modelo y los datos"
modelo="$(psql_bd -At -c "SELECT to_regclass('dw.fact_recepcion') IS NOT NULL")"
filas=0
if [ "$modelo" = "t" ]; then
    filas="$(psql_bd -At -c "SELECT count(*) FROM dw.fact_recepcion")"
else
    echo "La base está vacía: se crea el modelo (esquemas, dimensiones, hechos, staging y vistas mart)."
    sql_archivo /proyecto/DDL_modelo_dimensional_torres_milano.sql "creación del modelo (DDL)"
fi

if [ "$CON_ETL" -eq 1 ]; then
    paso "Cargando con el ETL (02_ETL_Torres_Milano.ipynb, entorno $VENV_ETL)"
    [ -x "$VENV_ETL/bin/python" ] || python3.12 -m venv "$VENV_ETL" \
        || error "No se pudo crear el entorno de Python en $VENV_ETL."
    "$VENV_ETL/bin/pip" install -q -r "$RAIZ/requirements.txt" \
        || error "No se pudieron instalar las dependencias del ETL (requirements.txt)."
    (cd "$RAIZ" && PGHOST=127.0.0.1 PGPORT="$TM_PG_PUERTO" \
        "$VENV_ETL/bin/jupyter" nbconvert --to notebook --execute --inplace 02_ETL_Torres_Milano.ipynb) \
        || error "Falló el ETL (02_ETL_Torres_Milano.ipynb)."
elif [ "$filas" -gt 0 ]; then
    echo "La base ya tiene datos (dw.fact_recepcion: $filas filas): no se vuelven a cargar."
else
    paso "Cargando los datos desde salida_etl/csv_postgresql/ (19 CSV, una transacción)"
    sql_archivo /proyecto/sql/07_carga_csv.sql "carga desde CSV"
    echo "Datos cargados."
fi

# ---------------------------------------------------------------------
# 4. Pruebas de aceptación y rol de solo lectura
# ---------------------------------------------------------------------
paso "Pruebas de aceptación de la bodega (sql/99_pruebas.sql)"
sql_archivo /proyecto/sql/99_pruebas.sql "pruebas de aceptación: alguna prueba falló"
printf '%s\n' "$SALIDA_SQL" | grep -A2 'pruebas | conformes | fallidas'

paso "Rol de solo lectura para Metabase (metabase/rol_lectura_metabase.sql)"
sql_archivo /proyecto/metabase/rol_lectura_metabase.sql "rol de solo lectura torres_lectura"
printf '%s\n' "$SALIDA_SQL" | grep -o 'torres_lectura correcto.*' || true

# ---------------------------------------------------------------------
# 5. Metabase
# ---------------------------------------------------------------------
paso "Configurando Metabase (preguntas y tableros)"
python3 -I "$RAIZ/metabase/configurar_metabase.py" \
    || error "Falló la configuración de Metabase (metabase/configurar_metabase.py)."

if [ "$VERIFICAR" -eq 1 ]; then
    paso "Verificando Metabase (metabase/verificar_metabase.py)"
    python3 -I "$RAIZ/metabase/verificar_metabase.py" \
        || error "La verificación de Metabase encontró fallas (ver arriba)."
else
    paso "Verificación de Metabase omitida (--sin-verificar)"
fi

# ---------------------------------------------------------------------
# 6. Resumen
# ---------------------------------------------------------------------
cat <<EOF

=====================================================================
 Torres de Milano listo
=====================================================================
 Metabase    http://127.0.0.1:$TM_MB_PUERTO   admin@torresmilano.com / torres2024
             (abre en el tablero «Resumen ejecutivo»)
 pgAdmin     http://127.0.0.1:$PUERTO_PGADMIN   sin inicio de sesión (servidor ya registrado)
 PostgreSQL  127.0.0.1:$TM_PG_PUERTO   base torres_milano, usuario torres / torres
             solo lectura: torres_lectura / lectura2024

 Credenciales de demostración local (no son secretos; los puertos solo
 escuchan en 127.0.0.1). Use 127.0.0.1, no localhost.

 Detener:  docker compose -f postgres/docker-compose.yml stop
 Ayuda:    ./levantar.sh --ayuda   ·   README.md
=====================================================================
EOF
