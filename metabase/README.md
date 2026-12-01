# Tablero en Metabase · Torres de Milano

Versión ejecutable del tablero de Power BI (`TorresMilano_BI/`, que no se puede abrir sin Power BI Desktop).
Metabase OSS corre en Docker junto a PostgreSQL 18 y lee **directamente** la constelación (`dw`), los controles de la
carga (`stg`) y las vistas de consumo (`mart`). Todas las preguntas son consultas SQL nativas guardadas en la
colección **«Torres de Milano»**; los tableros tienen filtros conectados a esas consultas y clics de detalle.
Las capturas de `capturas/` son pantallazos reales de Metabase consultando la base en vivo.

## Cómo ejecutarlo

Requisitos: PostgreSQL cargado según `postgres/README.md` (modelo, ETL y `sql/99_pruebas.sql` sin fallas).
Desde la raíz del repositorio:

```bash
cd postgres && docker compose up -d              # PostgreSQL, pgAdmin y Metabase (http://127.0.0.1:3000)
docker compose exec -T postgres psql -U torres -d torres_milano -f /proyecto/metabase/rol_lectura_metabase.sql
cd ..

python3 -I metabase/verificar_metabase.py          # antes: falla (Metabase sin configurar)
python3 -I metabase/configurar_metabase.py         # configuración idempotente por la API REST
python3 -I metabase/verificar_metabase.py          # después: 83 correctas, 0 fallidas
```

Si el puerto 3000 está ocupado: `TM_MB_PUERTO=3001 docker compose up -d` y `export TM_MB_PUERTO=3001` antes de los
scripts (ver «Puertos» en `postgres/README.md`).

- `rol_lectura_metabase.sql` (idempotente): crea el rol `torres_lectura` / `lectura2024` (demostración local, no
  secreto) con `SELECT` sobre `dw`, `stg` y `mart` y privilegios por defecto para las tablas y vistas que `torres`
  cree después, y revoca `TEMPORARY` de `PUBLIC` en la base (sin tablas temporales; `torres` no se ve afectado).
  Metabase se conecta con ese rol, nunca con `torres`: un INSERT, UPDATE, DELETE o CREATE enviado desde Metabase
  falla por permisos. Termina con error si al final algún permiso no es el esperado. Hay que volver a ejecutarlo
  después de cada reconstrucción de la base (`docker compose down -v` borra el rol) o si se borran y crean de nuevo
  los esquemas `dw`, `stg` o `mart`.
- `configurar_metabase.py` (solo biblioteca estándar): espera a que Metabase responda en `/api/health` (máximo
  180 s; si no, termina con un mensaje claro), crea el administrador de demostración (`admin@torresmilano.com` /
  `torres2024`, valores locales, no secretos), fija el formato regional (es; miles con punto y decimales con coma),
  registra PostgreSQL (host `postgres`, puerto interno `5432`, rol `torres_lectura`), sincroniza `dw`, `stg` y
  `mart`, crea o actualiza por nombre la colección, las 67 preguntas y los 9 tableros, y deja el tablero
  «Resumen ejecutivo» como página de inicio. Se puede repetir sin duplicar nada.
- **Página de inicio.** Al iniciar sesión en Metabase se abre el tablero «Resumen ejecutivo», no los ejemplos de
  fábrica (por ejemplo «E-commerce Insights»). Lo fijan los ajustes `custom-homepage` = `true` y
  `custom-homepage-dashboard` = id del tablero (`PUT /api/setting/:clave`). El resto de tableros están en la
  colección «Torres de Milano».
- `verificar_metabase.py` (prueba de aceptación): ejecuta las preguntas con `POST /api/card/:id/query` y comprueba
  las cifras del documento (D4) y del LEEME del PBIP; ejecuta cada tarjeta de cada tablero
  (`POST /api/dashboard/:id/dashcard/:dc/card/:c/query`) y confirma que ninguna da error; comprueba que cada filtro
  de cada tablero, en cada etiqueta a la que está conectado (también `v_etapa` y `v_torre` de la vista mart),
  cambia al menos una de sus tarjetas; compara las cifras filtradas de las leyendas (Figuras 11, 12 y 16:
  361.654.850; 49,4 %; 41,3 %; 35,2 %) con SQL independiente en PostgreSQL; revisa que los clics de detalle y el
  filtro cruzado estén definidos en sus tarjetas; y prueba que Metabase usa `torres_lectura` sin `TEMPORARY` y que
  un UPDATE enviado por Metabase (con `WHERE false`: no modificaría filas aunque el rol pudiera escribir) es
  rechazado por permisos —SQLSTATE 42501 o 25006, sin depender del idioma del mensaje; cualquier otro error SQL o
  HTTP cuenta como falla— y la fila no cambia (xmin y contenido iguales en PostgreSQL). También comprueba que la
  página de inicio es «Resumen ejecutivo». Los mapeos de filtros inesperados y los valores vacíos o no numéricos del SQL
  independiente se registran como fallas, no como errores de Python. Para el SQL independiente usa `TM_PSQL`, un `psql` local con
  `PGHOST`, o el `psql` del contenedor `torres_milano_postgres`. Termina con código 1 si algo falla.
- `capturar_metabase.py` (Playwright, Chromium sin ventana, 1600 px de ancho): inicia sesión y guarda las capturas.
  Cada paso tiene un límite de 30 s, cada captura va en su propio `try/except` y antes de capturar espera a que todas
  las tarjetas terminen de cargar. Las secciones se pueden ejecutar solas:

  ```bash
  python3.12 -m venv /tmp/tm_pw_venv && /tmp/tm_pw_venv/bin/pip install playwright
  PLAYWRIGHT_BROWSERS_PATH=/tmp/tm_pw_browsers /tmp/tm_pw_venv/bin/python -m playwright install chromium
  PLAYWRIGHT_BROWSERS_PATH=/tmp/tm_pw_browsers perl -e 'alarm 900; exec @ARGV' -- \
      /tmp/tm_pw_venv/bin/python -I metabase/capturar_metabase.py [coleccion] [tableros] [filtros] [drill] [sql]
  ```

  (macOS no trae `timeout`; `perl -e 'alarm N; exec @ARGV' --` limita el tiempo total.) Metabase recuerda el último
  valor de filtro usado por cada usuario: el script abre los tableros con todos los filtros explícitos en la URL y al
  final los deja vacíos.

## Qué responde cada tablero

| Tablero | Pregunta de negocio / objetivo | Filtros | Interacción |
|---|---|---|---|
| Resumen ejecutivo | PN-01 impacto financiero (costo de bajas, desperdicio), PN-04 (índice de mal estado), Objetivo 4 (t RCD), PN-05 (promedio mensual comparable) | Año, Etapa, Torre o zona, Categoría | — |
| Abastecimiento y proveedores | PN-04: recibido vs. mal estado por proveedor y por material (drill-across recepción × mal estado), acción tomada, motivo, devolución efectiva | Año, Etapa, Categoría, Proveedor (sin «No aplica») | Clic en un proveedor del gráfico → filtra el tablero (filtro cruzado). Clic en un material → *Detalle de material* |
| Consumo y mermas por etapa y torre | PN-02: % de mermas (bajas ÷ salidas) por torre, matriz etapa × torre, consumo piso × torre, vista `mart.v_pn02_mermas_ubicacion` | Año, Etapa, Torre o zona, Categoría (la vista mart solo recibe Etapa y Torre) | — |
| Causas y materiales | PN-03: Pareto de causas (costo y % acumulado), categorías, motivos, Top 10 de materiales, vista `mart.v_pn03_pareto_causas` | Año, Etapa, Categoría | Clic en un material del Top 10 → *Detalle de material* |
| Evolución temporal | PN-05: promedio mensual (costo ÷ meses con registro) por año y su variación comparable; costo por mes | Etapa, Torre o zona, Categoría | — |
| Inventario | Saldo semiaditivo al cierre, bajo stock mínimo, **hallazgo**: 1.319 material-mes con saldo negativo en 100 materiales (sin saldo inicial; se marca, no se inventa) | Año, Categoría, Material | Clic en un material → *Detalle de material* |
| Impacto ambiental | Objetivo 4: t de RCD por clase (Res. 0472), año y causa; tabla rotulada 741,1 = 466,9 + 274,2 t de RCD y 601,5 = 466,9 + 134,6 t (peso de bajas, no RCD) | Año, Etapa, Categoría | — |
| Calidad del dato y conciliación | Banderas de `dim_calidad` (20.000 movimientos, 89,5 % confianza alta, 1.343 / 698) y conciliación leída de `stg.control_etl` (114/114, 4/4, 7/7, diferencia 0) y recalculada en `mart.v_conciliacion_resumen` | Año, Etapa (las tablas de conciliación y bitácora son del periodo completo) | — |
| Detalle de material | Página de detalle: recibido, salidas, bajas, mal estado, índice, RCD, saldo mensual y proveedores del material | Material | Destino de los clics en un material |

**Cómo funcionan los filtros.** Etapa, Torre o zona, Categoría, Proveedor y Material son *filtros de campo* de
Metabase sobre las dimensiones conformadas (`dw.dim_ubicacion`, `dw.dim_material`, `dw.dim_proveedor`): en cada
consulta el filtro se aplica dentro de cada hecho antes de combinarlos, así las medidas drill-across (% mermas,
índice de mal estado, costo de desperdicio) siguen siendo correctas con filtros. Año es una variable de texto con la
lista de años con movimientos (2021–2024) para que se lea «2024» y no «2.024». Cada pregunta recibe solo los filtros
de las dimensiones que tienen sus hechos (por ejemplo, Proveedor no se conecta a las bajas, que no tienen proveedor).

**Equivalencias con el PBIP.** Las páginas y tarjetas siguen la sección 9 de `TorresMilano_BI/LEEME.md`. No se
replicaron el parámetro de campos «Métrica» ni el parámetro Top N (Metabase no tiene un equivalente directo en
consultas nativas): las páginas usan costo en pesos y un Top 10 fijo; el peso de las bajas está en *Impacto ambiental*.

## Valores comprobados (sin filtros)

`verificar_metabase.py` comprueba, entre otros: costo de bajas $ 1.099.574.450 · % mermas 5,7 % · valor en mal estado
$ 4.930.346.924 · índice de mal estado 22,1 % (18,4 % por eventos) · devolución efectiva 69,6 % · % bajas origen
almacén 80,6 % · toneladas RCD 741,1 t (466,9 + 274,2; pérdidas y robos 134,6; peso de bajas 601,5) · costo de
desperdicio $ 2.596.186.336 · 20.000 movimientos · 89,5 % confianza alta · 1.343 / 698 · promedio mensual de bajas
2021 $ 16,0 M y 2024 $ 67,4 M (4,2 ×) · saldo al cierre $ 1.994.058.150 · 1.319 / 100 saldos negativos ·
conciliación 114 / 114, 4 / 4, 7 / 7 y diferencia 0.

## Índice de capturas (`capturas/`)

| Archivo | Leyenda sugerida |
|---|---|
| `00_coleccion_torres_milano.png` | Figura 1. Colección «Torres de Milano» en Metabase: tableros y preguntas SQL sobre PostgreSQL 18. |
| `01_resumen_ejecutivo.png` | Figura 2. Resumen ejecutivo en Metabase: KPI del documento (costo de bajas $ 1.099.574.450, % mermas 5,7 %, índice de mal estado 22,1 %, 741,1 t RCD) y promedio mensual comparable. |
| `02_abastecimiento_proveedores.png` | Figura 3. Abastecimiento y proveedores (PN-04): índice de mal estado por proveedor y recibido vs. mal estado por proveedor y material (drill-across). |
| `03_consumo_mermas.png` | Figura 4. Consumo y mermas por etapa y torre (PN-02): matriz etapa × torre, % de mermas por torre y consumo piso × torre. |
| `04_causas_materiales.png` | Figura 5. Causas y materiales (PN-03): Pareto de causas agrupadas, categorías, motivos y Top 10 de materiales. |
| `05_evolucion_temporal.png` | Figura 6. Evolución temporal (PN-05): promedio mensual de bajas y de mal estado por año ($ 67,4 M en 2024, 4,2 × 2021). |
| `06_inventario.png` | Figura 7. Inventario: saldo semiaditivo al cierre y hallazgo de 1.319 material-mes con saldo negativo en 100 materiales. |
| `07_impacto_ambiental.png` | Figura 8. Impacto ambiental (Objetivo 4): 741,1 t de RCD = 466,9 t de bajas + 274,2 t de mal estado; 601,5 t de peso de bajas incluye 134,6 t de pérdidas y robos que no son RCD. |
| `08_calidad_conciliacion.png` | Figura 9. Calidad del dato y conciliación: 20.000 movimientos, 89,5 % confianza alta y conciliación 114/114, 4/4, 7/7 con diferencia 0. |
| `09_detalle_material.png` | Figura 10. Tablero de detalle de material sin material elegido (total del almacén). |
| `10_resumen_filtro_2024_etapa3.png` | Figura 11. Resumen ejecutivo filtrado por Año 2024 y Etapa 3: el costo de bajas baja a $ 361.654.850 y el índice de mal estado sube a 49,4 %. |
| `11_abastecimiento_filtro_2023_construnorte.png` | Figura 12. Abastecimiento filtrado por Año 2023 y proveedor Construnorte: índice de mal estado 41,3 %. |
| `12_consumo_filtro_torreA_acero.png` | Figura 13. Consumo y mermas filtrado por Torre A y categoría Acero y Refuerzo. |
| `13_impacto_filtro_concretos.png` | Figura 14. Impacto ambiental filtrado por la categoría Concretos y Agregados. |
| `14_drill_material_a_detalle.png` | Figura 15. Clic de detalle: desde el Top 10 de *Causas y materiales*, el material «Planta eléctrica de emergencia 60kW» abre su tablero de detalle. |
| `15_drill_proveedor_filtro_cruzado.png` | Figura 16. Filtro cruzado: clic en el proveedor Construnorte del gráfico PN-04 filtra todo el tablero de abastecimiento (índice de mal estado 35,2 %). |
| `16_sql_kpi_pct_mermas.png` | Figura 17. Editor SQL de Metabase: % de mermas como drill-across (bajas y salidas agregadas por separado) con filtros de campo. |
| `17_sql_pn05_variacion_comparable.png` | Figura 18. Editor SQL de Metabase: variación comparable del promedio mensual de bajas (PN-05). |

## Archivos

| Archivo | Contenido |
|---|---|
| `rol_lectura_metabase.sql` | Rol de solo lectura `torres_lectura` para la conexión de Metabase |
| `configurar_metabase.py` | Configuración idempotente por la API REST (preguntas, tableros, filtros y clics) |
| `verificar_metabase.py` | Prueba de aceptación contra la API de Metabase |
| `capturar_metabase.py` | Capturas con Playwright |
| `capturas/` | Capturas PNG reales |
