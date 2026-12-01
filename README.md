# Torres de Milano · Bodega de datos y BI del almacén (2021–2024)

Bodega de datos del almacén de obra del proyecto de vivienda Torres de Milano. Un ETL en Python limpia el Excel
de la fuente (20.000 movimientos, jul 2021 – oct 2024), lo modela como una constelación de 6 procesos (recepción,
consumo en obra, bajas, mal estado, inventario mensual y residuos RCD) y lo carga en PostgreSQL. Encima hay un
tablero en Metabase (ejecutable en cualquier equipo) y su equivalente en Power BI.

```text
Excel de la fuente ──► ETL (02_ETL_Torres_Milano.ipynb) ──► CSV (salida_etl/csv_postgresql/)
                                                                │
                                                                ▼
                                    PostgreSQL 18:  dw (constelación) · stg (control) · mart (vistas)
                                                                │
                                                  ┌─────────────┴─────────────┐
                                                  ▼                           ▼
                                            Metabase (Docker)       Power BI (TorresMilano_BI/)
```

## Inicio rápido

```bash
git clone https://github.com/CT-Zodiako/torres-milano-bi.git
cd torres-milano-bi
./levantar.sh
```

La primera vez tarda unos minutos (descarga de imágenes de Docker y primer arranque de Metabase). Al terminar
imprime las direcciones y las credenciales. Abra Metabase en <http://127.0.0.1:3000>: entra directo al tablero
«Resumen ejecutivo».

## Requisitos

| Requisito | Para qué | Notas |
|---|---|---|
| Docker Desktop (con Docker Compose v2) | PostgreSQL, pgAdmin y Metabase | Debe estar **abierto** (Engine running). Funciona en Intel y Apple Silicon. |
| Python 3 | Configurar y verificar Metabase | Solo biblioteca estándar: no hay que instalar paquetes. |
| Python 3.12 | Solo para `./levantar.sh --etl` | Crea su propio entorno en `~/.cache/torres_milano/venv` (o `$XDG_CACHE_HOME/torres_milano/venv`). |
| Bash | Ejecutar `levantar.sh` | macOS y Linux lo traen. **Windows:** use WSL2 (recomendado) o Git Bash. |

## Qué queda funcionando

| Servicio | Dirección | Credenciales |
|---|---|---|
| Metabase (tablero) | <http://127.0.0.1:3000> | `admin@torresmilano.com` / `torres2024` |
| pgAdmin 4 | <http://127.0.0.1:5050> | No pide inicio de sesión; el servidor ya está registrado |
| PostgreSQL 18 | `127.0.0.1:5433`, base `torres_milano` | `torres` / `torres` (dueño) · `torres_lectura` / `lectura2024` (solo lectura, lo usa Metabase) |

> **Son valores de demostración local, no secretos.** Los puertos solo escuchan en `127.0.0.1` (este equipo).
> No use estas credenciales en un servidor compartido.

Use siempre `127.0.0.1`, no `localhost` (ver «Solución de problemas»).

## Qué hace `levantar.sh`

Cada paso tiene su comando manual equivalente (desde la raíz del repositorio; `dc` abrevia
`docker compose -f postgres/docker-compose.yml`).

| # | Paso | Equivalente manual |
|---|---|---|
| 1 | Revisa requisitos: Docker instalado y corriendo, Compose v2 reciente (con `up --wait-timeout`), `python3`, puertos libres | `docker info`, `docker compose version`, `docker compose up --help` |
| 2 | Arranca los 3 servicios y espera a que estén sanos | `dc up -d --wait` |
| 3 | Si la base no tiene el modelo, lo crea (esquemas, dimensiones, hechos, staging, vistas `mart`); si está a medias, se detiene y explica cómo reconstruirlo | `dc exec -T postgres psql -U torres -d torres_milano -f /proyecto/DDL_modelo_dimensional_torres_milano.sql` |
| 4 | Si alguna de las 19 tablas está vacía, carga los 19 CSV en una transacción; **si todas tienen datos, no recarga** | `dc exec -T postgres psql -U torres -d torres_milano -f /proyecto/sql/07_carga_csv.sql` |
| 5 | Pruebas de aceptación de la bodega (termina con error si alguna falla) | `dc exec -T postgres psql -U torres -d torres_milano -f /proyecto/sql/99_pruebas.sql` |
| 6 | Rol de solo lectura `torres_lectura` para Metabase | `dc exec -T postgres psql -U torres -d torres_milano -f /proyecto/metabase/rol_lectura_metabase.sql` |
| 7 | Configura Metabase: administrador, conexión, preguntas, tableros y página de inicio | `python3 -I metabase/configurar_metabase.py` |
| 8 | Verifica Metabase (cifras, filtros, permisos, página de inicio) | `python3 -I metabase/verificar_metabase.py` |
| 9 | Imprime direcciones y credenciales | — |

El contenedor de PostgreSQL ve el repositorio en `/proyecto` (solo lectura); por eso los scripts SQL se ejecutan
con el `psql` del contenedor y no hace falta instalar PostgreSQL. Se puede ejecutar `./levantar.sh` cuantas veces
se quiera, desde cualquier carpeta.

## Opciones

| Opción | Qué hace |
|---|---|
| `--ayuda` | Muestra la ayuda y termina. |
| `--reiniciar` | **Destructivo.** Borra contenedores y volúmenes del proyecto (base de datos, pgAdmin y Metabase) y reconstruye todo. |
| `--etl` | Carga ejecutando el ETL real (cuaderno) en lugar de los CSV. Necesita Python 3.12. Siempre recarga y regenera `salida_etl/` y `csv_postgresql.zip`. No modifica el cuaderno: la copia ejecutada queda en `~/.cache/torres_milano/`. |
| `--sin-verificar` | Omite el paso 8. |

| Variable | Por defecto | Para qué |
|---|---|---|
| `TM_PG_PUERTO` | `5433` | Puerto de PostgreSQL en este equipo |
| `TM_MB_PUERTO` | `3000` | Puerto de Metabase en este equipo |

## Estructura del repositorio

| Ruta | Contenido |
|---|---|
| `levantar.sh` | Arranque con un solo comando (este README) |
| `Almacen_Torres_de_Milano_2021-2024.xlsx` | Fuente de datos original |
| `Diccionario_de_datos_fuente.xlsx` | Diccionario de datos de la fuente |
| `01_EDA_Torres_Milano.ipynb` | Análisis exploratorio |
| `02_ETL_Torres_Milano.ipynb` | ETL: limpieza, modelado, conciliación y carga |
| `requirements.txt` | Dependencias del ETL (Python 3.12) |
| `salida_etl/` | Salidas del ETL: 19 CSV para PostgreSQL y Excel de datos limpios |
| `csv_postgresql.zip`, `Torres_Milano_datos_limpios.xlsx` | Las mismas salidas empaquetadas |
| `DDL_modelo_dimensional_torres_milano.sql` | Crea el modelo completo (incluye `sql/01`–`05`) |
| `sql/` | DDL por partes, carga desde CSV (`07`), consultas analíticas (`06`) y pruebas (`99`) |
| `postgres/` | `docker-compose.yml` y configuración de pgAdmin |
| `metabase/` | Rol de solo lectura, configuración, verificación y capturas del tablero |
| `TorresMilano_BI/`, `TorresMilano_BI.pdf` | Tablero de Power BI (PBIP) y su versión estática en PDF |
| `evidencias/` | Capturas y registros de pgAdmin y de las pruebas |
| `Torres_Milano_Trabajo_Final_corregido.docx`, `Sustentacion_Torres_de_Milano.pptx` | Documento y diapositivas del proyecto |

## Herramientas

| Capa | Herramienta |
|---|---|
| ETL | Python 3.12, pandas, SQLAlchemy, psycopg (Jupyter) |
| Base de datos | PostgreSQL 18 (Docker) |
| Administración | pgAdmin 4 |
| Tablero ejecutable | Metabase OSS (Docker) |
| Tablero Power BI | Power BI Desktop (formato PBIP) |

## Power BI

Power BI Desktop **solo funciona en Windows**; en macOS no se puede abrir. Para abrir el tablero en Windows con la
base levantada, siga [`TorresMilano_BI/LEEME.md`](TorresMilano_BI/LEEME.md). Sin Windows, vea
`TorresMilano_BI.pdf` (vista estática) o use el tablero equivalente en Metabase.

## Comandos útiles

Desde la raíz del repositorio:

```bash
docker compose -f postgres/docker-compose.yml ps      # estado de los servicios
docker compose -f postgres/docker-compose.yml stop    # detener sin borrar nada
docker compose -f postgres/docker-compose.yml start   # volver a arrancar (o ./levantar.sh)
docker compose -f postgres/docker-compose.yml logs -f metabase   # registro de Metabase
./levantar.sh --reiniciar                             # BORRA todo y reconstruye desde cero
```

## Solución de problemas

| Síntoma | Causa y solución |
|---|---|
| «Docker está instalado pero no está corriendo» | Abra Docker Desktop, espere a «Engine running» y repita `./levantar.sh`. |
| «El puerto 5433 / 3000 está ocupado» | Otro programa lo usa. Elija otro: `TM_PG_PUERTO=5434 TM_MB_PUERTO=3001 ./levantar.sh`. Use el mismo valor al volver a ejecutarlo. |
| «El puerto 5050 está ocupado» | pgAdmin usa siempre el 5050: cierre el programa que lo ocupa (`lsof -nP -iTCP:5050 -sTCP:LISTEN`). |
| El navegador o Power BI no conectan con `localhost` | `localhost` puede resolver a IPv6 (`::1`) y Docker publica solo en IPv4. Use `127.0.0.1`. |
| La primera vez parece detenido en «Arrancando…» | Metabase tarda 1–2 minutos en su primer arranque. El script espera hasta 7 minutos. |
| Mac con Apple Silicon (M1/M2/M3…) | Funciona: todas las imágenes son multiarquitectura. |
| `./levantar.sh: Permission denied` | `chmod +x levantar.sh` o ejecute `bash levantar.sh`. |
| Una prueba falla después de cambiar datos a mano | Reconstruya: `./levantar.sh --reiniciar` (borra todo). |
| «Su Docker Compose (…) es antiguo» | Su Compose no admite `up --wait-timeout`. Actualice Docker Desktop (o el plugin Docker Compose) y repita `./levantar.sh`. |
| «El modelo de la base está incompleto: faltan …» | Faltan tablas o vistas y el modelo no se puede completar encima. Reconstruya con `./levantar.sh --reiniciar` (borra todo). |

## Para agentes de IA

Comandos deterministas, desde la raíz del repositorio:

```bash
./levantar.sh                     # levanta, carga si hace falta, prueba, configura y verifica
echo $?                           # debe ser 0
docker compose -f postgres/docker-compose.yml exec -T postgres \
  psql -U torres -d torres_milano -At -c \
  "SELECT (SELECT count(*) FROM dw.fact_recepcion), (SELECT count(*) FROM dw.fact_consumo_obra)"
# debe imprimir: 3800|14500
```

Criterios de éxito:

- [ ] `./levantar.sh` termina con código de salida `0`.
- [ ] Las pruebas de la bodega muestran `fallidas` = `0` y la verificación de Metabase termina en «0 fallidas».
- [ ] La consulta de arriba devuelve `3800|14500` (filas de `dw.fact_recepcion` y `dw.fact_consumo_obra`).
- [ ] <http://127.0.0.1:3000> responde y abre el tablero «Resumen ejecutivo».

Reglas:

- **Nunca** use `--reiniciar` ni `docker compose down -v` salvo que el usuario lo pida: borran la base y la
  configuración de Metabase.
- Las credenciales de este README son de demostración local; no las trate como secretos ni las cambie.
- Si un paso falla, el script imprime la causa y termina con código distinto de `0`; corrija la causa y repita
  `./levantar.sh` (es repetible).
- Consultas a la base: solo lectura, con el usuario `torres` o `torres_lectura`.

## Más documentación

| Documento | Tema |
|---|---|
| [`postgres/README.md`](postgres/README.md) | Entorno Docker, puertos, reconstrucción manual paso a paso, scripts SQL |
| [`metabase/README.md`](metabase/README.md) | Tableros de Metabase, qué responde cada uno y capturas |
| [`TorresMilano_BI/LEEME.md`](TorresMilano_BI/LEEME.md) | Tablero de Power BI: cómo abrirlo, modelo y medidas |
| [`evidencias/README.md`](evidencias/README.md) | Capturas de pgAdmin y registros de las pruebas |
