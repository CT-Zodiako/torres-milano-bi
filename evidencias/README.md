# Evidencias de PostgreSQL · Torres de Milano

Capturas **reales** de pgAdmin 4 (9.19) conectado al PostgreSQL 18 del entorno de `postgres/`, tomadas con
`evidencias/capturar_pgadmin.py` (Playwright + Chromium que maneja la interfaz web de pgAdmin). Ninguna imagen
está dibujada ni simulada: cada PNG es una captura de pantalla de pgAdmin ejecutando el SQL del proyecto sobre la
base `torres_milano` cargada por el ETL. Las capturas no muestran contraseñas (pgAdmin se conecta con el archivo
`pgpass` del entorno de demostración).

El DDL (scripts 01 a 05) se ejecutó en una base **desechable** `torres_milano_demo` (capturas 11 a 16), creada y
borrada desde pgAdmin conectado a la base `postgres` (capturas 10 y 17), para no borrar los datos de `torres_milano`.

## Cómo regenerarlas

```bash
cd postgres && docker compose up -d && cd ..          # PostgreSQL + pgAdmin con el modelo ya cargado
python3.12 -m venv /tmp/tm_pw_venv
/tmp/tm_pw_venv/bin/pip install playwright
PLAYWRIGHT_BROWSERS_PATH=/tmp/tm_pw_browsers /tmp/tm_pw_venv/bin/python -m playwright install chromium
PLAYWRIGHT_BROWSERS_PATH=/tmp/tm_pw_browsers /tmp/tm_pw_venv/bin/python -I evidencias/capturar_pgadmin.py
# o por secciones: arbol | ddl | hechos | erd | consultas [Q05 …] | pruebas | psql
```

## Registros (texto) en `evidencias/registros/`

| Archivo | Qué contiene |
|---|---|
| `captura_pgadmin.log` | Ejecución completa del script de capturas: 47 de 47 capturas correctas. |
| `99_pruebas_verde.log` | `psql -f sql/99_pruebas.sql`: 126 pruebas, 126 conformes, 0 fallidas (código de salida 0). |
| `99_pruebas_negativa_rollback.log` | Prueba negativa: `BEGIN; DELETE … 'BAJ-00001'; \i 99_pruebas.sql; ROLLBACK;` → 18 pruebas fallan y el `ROLLBACK` deja `fact_baja` con 1.000 filas. |
| `06_consultas_analiticas.log` | Salida de psql de las 22 consultas de `sql/06_consultas_analiticas.sql`. |

## Índice de capturas (`evidencias/postgres/`)

Objetivos específicos: **O1** depurar y evaluar la calidad de los datos · **O2** modelo dimensional en PostgreSQL con
ETL · **O3** tablero · **O4** toneladas de RCD · **O5** recomendaciones. PN = pregunta de negocio (Tabla 6).

| Archivo | Qué prueba | Pie de figura sugerido | Objetivo / PN |
|---|---|---|---|
| `01_arbol_esquemas.png` | La base `torres_milano` tiene los esquemas `stg`, `dw` y `mart`, con su comentario. | Figura X. Esquemas de la bodega de datos en pgAdmin 4: preparación (`stg`), constelación (`dw`) y consumo (`mart`). | O2 |
| `02_arbol_dw_tablas.png` | `dw` tiene 14 tablas: 8 dimensiones y 6 hechos, cada una con su comentario. | Figura X. Tablas de dimensiones y de hechos del esquema `dw` en pgAdmin 4. | O2 |
| `03_arbol_mart_vistas.png` | `mart` tiene las 14 vistas de consumo, cada una con su comentario. | Figura X. Vistas analíticas del esquema `mart` (KPI, PN-01 a PN-05, objetivo 4, inventario y conciliación). | O2, PN-01…PN-05 |
| `04_arbol_stg_tablas.png` | `stg` tiene las hojas resumen de la fuente y los controles del ETL. | Figura X. Tablas de preparación y control de la carga (`stg`). | O1, O2 |
| `10_ddl_crear_bd_demo.png` | Se crea la base desechable `torres_milano_demo` desde la herramienta de consultas. | Figura X. Creación de una base de prueba para ejecutar el DDL sin afectar los datos cargados. | O2 |
| `11_ddl_01_esquemas.png` | `sql/01_esquemas.sql` se ejecuta sin errores («Query returned successfully»). | Figura X. Ejecución del script 01 (esquemas) en pgAdmin 4. | O2 |
| `12_ddl_02_dimensiones.png` | `sql/02_dimensiones.sql` se ejecuta sin errores. | Figura X. Ejecución del script 02 (dimensiones conformadas y propias). | O2 |
| `13_ddl_03_hechos.png` | `sql/03_hechos.sql` se ejecuta sin errores. | Figura X. Ejecución del script 03 (las seis tablas de hechos de la constelación). | O2 |
| `14_ddl_04_staging_control.png` | `sql/04_staging_control.sql` se ejecuta sin errores. | Figura X. Ejecución del script 04 (hojas resumen y controles del ETL). | O1, O2 |
| `15_ddl_05_vistas_mart.png` | `sql/05_vistas_mart.sql` se ejecuta sin errores; el encabezado muestra la lista de vistas por data mart. | Figura X. Ejecución del script 05 (vistas de consumo y drill-across). | O2 |
| `16_ddl_verificacion_bd_demo.png` | En la base de prueba quedan 14 tablas en `dw`, 5 en `stg` y 14 vistas en `mart`. | Figura X. Objetos creados por los scripts 01 a 05 en la base de prueba. | O2 |
| `17_ddl_borrar_bd_demo.png` | La base de prueba se borra; `torres_milano` no se toca. | Figura X. Eliminación de la base de prueba. | O2 |
| `20_hecho_fact_recepcion_sql.png` | Columnas, FK, CHECK y comentarios de `fact_recepcion` (pestaña SQL). | Figura X. Definición de la tabla de hechos de abastecimiento (`fact_recepcion`). | O2 |
| `21_hecho_fact_consumo_obra_sql.png` | Ídem para `fact_consumo_obra`. | Figura X. Definición de la tabla de hechos de consumo en obra (`fact_consumo_obra`). | O2 |
| `22_hecho_fact_baja_sql.png` | Ídem para `fact_baja`. | Figura X. Definición de la tabla de hechos de mermas (`fact_baja`). | O2 |
| `23_hecho_fact_mal_estado_sql.png` | Ídem para `fact_mal_estado`. | Figura X. Definición de la tabla de hechos de calidad de proveedores (`fact_mal_estado`). | O2 |
| `24_hecho_fact_inventario_mensual_sql.png` | Ídem para el snapshot `fact_inventario_mensual` (incluye el CHECK del saldo). | Figura X. Definición del snapshot mensual de inventario (`fact_inventario_mensual`). | O2 |
| `25_hecho_fact_residuo_rcd_sql.png` | Ídem para `fact_residuo_rcd`. | Figura X. Definición de la tabla de hechos de impacto ambiental (`fact_residuo_rcd`). | O2, O4 |
| `26_vista_v_pn02_mermas_ubicacion_sql.png` | Definición de la vista drill-across consumo × bajas por ubicación. | Figura X. Vista drill-across de % de mermas por etapa y torre o zona. | O2, PN-02 |
| `27_vista_v_drill_recepcion_mal_estado_sql.png` | Definición de la vista drill-across recepción × mal estado por proveedor y material. | Figura X. Vista drill-across de material recibido frente a material en mal estado. | O2, PN-04 |
| `30_erd_constelacion_dw.png` | Diagrama ER generado por pgAdmin («ERD For Schema») del esquema `dw`: 8 dimensiones arriba y 6 hechos abajo, unidos por las FK. | Figura X. Diagrama entidad-relación de la constelación de hechos generado por pgAdmin 4. | O2 |
| `40_q01_filas_por_tabla.png` | Filas por tabla: 3.800 / 14.500 / 1.000 / 700 / 4.560 / 927 en los hechos. | Figura X. Filas cargadas por tabla (Q01). | O1, O2 |
| `41_q02_integridad_referencial_filas_huerfanas_por_llave_foranea.png` | Las 31 FK de los hechos tienen 0 filas huérfanas. | Figura X. Integridad referencial: filas huérfanas por llave foránea (Q02). | O1, O2 |
| `42_q03_unicidad_del_grano_de_cada_hecho.png` | 0 filas repetidas en el grano de cada hecho. | Figura X. Unicidad del grano de las seis tablas de hechos (Q03). | O2 |
| `43_q04_kpi_del_documento_valor_calculado_en_la.png` | Los 10 KPI de la vista `v_kpi_d4` coinciden con las cifras del documento (D4). | Figura X. KPI calculados en PostgreSQL frente a las cifras del documento (Q04). | O2, O3 |
| `44_q05_volumen_e_impacto_financiero_del_desperdicio_por.png` | PN-01 por año: bajas, % mermas, mal estado no recuperado, desperdicio total ($2.596,2 M), promedio mensual. | Figura X. Volumen e impacto financiero del desperdicio por año (PN-01, Q05). | PN-01 |
| `45_q06_consumo_vs_bajas_por_torre_o_zona.png` | PN-02 drill-across: Zona común 38,4 % de mermas y 39,1 % del costo. | Figura X. Consumo frente a bajas y % de mermas por torre o zona (PN-02, Q06). | PN-02 |
| `46_q07_costo_de_bajas_por_etapa_y_torre.png` | PN-02: costo de bajas por etapa × torre o zona (Tabla 22). | Figura X. Costo de bajas por etapa y torre o zona (PN-02, Q07). | PN-02 |
| `47_q08_pareto_de_causas_de_baja.png` | PN-03: Pareto de causas (almacenamiento 36,2 %, control y seguridad 33,7 %). | Figura X. Pareto de causas de baja por costo (PN-03, Q08). | PN-03 |
| `48_q09_cinco_materiales_con_mayor_costo_de_bajas.png` | PN-03: cinco materiales con mayor costo de bajas (suman $721,3 M, 65,6 %). | Figura X. Materiales con mayor costo de bajas (PN-03, Q09). | PN-03 |
| `49_q10_indice_de_mal_estado_y_devolucion_por.png` | PN-04: índice de mal estado por valor y eventos, % devuelto o repuesto sobre lo recibido (12,4 % en total) y devolución efectiva (recuperado o devuelto / valor en mal estado: 69,6 % en total) por proveedor. | Figura X. Indicadores de calidad por proveedor (PN-04, Q10). | PN-04 |
| `50_q11_recibido_vs_mal_estado_por_proveedor_y.png` | PN-04 drill-across: 10 pares proveedor × material con mayor valor en mal estado. | Figura X. Recibido frente a mal estado por proveedor y material (PN-04, Q11). | PN-04 |
| `51_q12_meses_con_mayor_costo_de_bajas.png` | PN-05: meses pico (2024-09 $121,1 M; 2023-05 $104,6 M; 2024-08 $100,8 M). | Figura X. Meses con mayor costo de bajas (PN-05, Q12). | PN-05 |
| `52_q13_serie_mensual_de_bajas_por_ano.png` | PN-05: serie mensual 2021-07 a 2024-10, con los meses sin bajas. | Figura X. Serie mensual del costo de las bajas (PN-05, Q13). | PN-05 |
| `53_q14_toneladas_de_rcd_por_proceso_de_origen.png` | Objetivo 4: 741,1 t (466,9 t de bajas y 274,2 t de mal estado) por año. | Figura X. Toneladas de RCD estimadas por proceso de origen y año (Q14). | O4 |
| `54_q15_toneladas_de_rcd_por_origen_de_la.png` | Objetivo 4: 531,7 t (71,7 %) prevenibles y toneladas por clase de residuo (Res. 0472/2017). | Figura X. Toneladas de RCD por origen de la causa y por clase de residuo (Q15). | O4, O5 |
| `55_q16_hallazgo_saldos_negativos_por_falta_de_inventario.png` | Hallazgo de inventario: 1.319 material-mes con saldo negativo en 100 materiales; 4.560 filas marcadas sin saldo inicial. | Figura X. Saldos negativos del snapshot de inventario por falta de inventario inicial (Q16). | O1, O2 |
| `56_q17_cinco_materiales_con_mas_meses_en_saldo.png` | Materiales con más meses en saldo negativo y su saldo al cierre. | Figura X. Materiales con más meses en saldo negativo (Q17). | O1 |
| `57_q18_banderas_de_auditoria_por_proceso.png` | Calidad del dato: 89,5 % confianza Alta, 1.343 atípicos, 698 facturas no trazables. | Figura X. Banderas de la dimensión de auditoría por proceso (Q18). | O1 |
| `58_q19_resumen_por_hoja_de_la_fuente.png` | Conciliación: 1.140 + 28 + 35 pares comparados, 0 con diferencia, en SQL y en el ETL. | Figura X. Conciliación contra Kardex_Resumen, Resumen_Etapas y Resumen_Torres (Q19). | O1, O2 |
| `59_q20_kardex_resumen_totales_de_cada_medida.png` | Conciliación Kardex_Resumen: 10 medidas × 114 materiales, diferencia 0. | Figura X. Conciliación de la constelación con Kardex_Resumen por medida (Q20). | O1, O2 |
| `60_q21_resumen_torres_valor_total_de_consumo_por.png` | Conciliación Resumen_Torres: valor total de consumo por torre, diferencia 0. | Figura X. Conciliación con Resumen_Torres (Q21). | O1, O2 |
| `61_q22_resumen_etapas_movimientos_y_valores_por_etapa.png` | Conciliación Resumen_Etapas: movimientos y valor por etapa, diferencia 0. | Figura X. Conciliación con Resumen_Etapas (Q22). | O1, O2 |
| `70_pruebas_99_resumen.png` | `sql/99_pruebas.sql` en pgAdmin: 126 pruebas en 9 grupos, 126 conformes, 0 fallidas. | Figura X. Resultado de las pruebas de aceptación de la bodega de datos. | O1, O2 |
| `71_pruebas_99_detalle_vistas.png` | Detalle de las 52 pruebas de las vistas (grupos 7 a 9): existencia, filas y cifras del documento. | Figura X. Pruebas de las vistas de consumo y de sus cifras. | O2, PN-01…PN-05, O4 |
| `80_psql_esquemas_tablas_vistas.png` | Herramienta PSQL de pgAdmin: `\dn`, `\dt dw.*`, `\dv mart.*`. | Figura X. Esquemas, tablas y vistas listados con psql. | O2 |
| `81_psql_d_fact_baja.png` | `\d+ dw.fact_baja`: columnas, comentarios, índices (incluido el UNIQUE del grano), CHECK y FK. | Figura X. Descripción de `dw.fact_baja` con psql. | O2 |

## Lo que no se capturó

- **Un diagrama ER por data mart.** En pgAdmin, «ERD For Table» incluye todas las tablas enlazadas por llaves
  foráneas; como las dimensiones son conformadas, desde cualquier hecho se llega a toda la constelación y el
  resultado es el mismo diagrama de `30_erd_constelacion_dw.png`. La relación de cada hecho con sus dimensiones
  se ve en las capturas 20 a 25 (FK de cada tabla) y en la matriz bus de `DDL_modelo_dimensional_torres_milano.sql`.
- Las pruebas negativas (borrar `BAJ-00001`) no se capturaron en pgAdmin para no tocar la base; están en
  `registros/99_pruebas_negativa_rollback.log` (dentro de una transacción que termina en `ROLLBACK`).
