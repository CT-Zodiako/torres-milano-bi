# Tablero Power BI · Torres de Milano (jul 2021 – oct 2024)

Proyecto de Power BI en formato **PBIP** (modelo semántico **TMDL** + informe **PBIR**) que lee **directamente de
PostgreSQL** la constelación de seis data marts del almacén (esquema `dw`) y los controles de la carga (esquema `stg`).
Contiene 19 tablas, 31 relaciones, 84 medidas DAX en carpetas por data mart, un parámetro de campos, un parámetro
Top N, 8 páginas de tablero, 1 página de obtener detalles y 1 página de información sobre herramientas, con el tema de
colores de la Unimayor.

> **Transparencia.** Este PBIP se generó y validó **sin Power BI Desktop** (el equipo de trabajo es macOS).
> Se comprobó por construcción y con scripts: el modelo TMDL se deserializó sin errores con la biblioteca oficial de
> Microsoft (TOM, `Microsoft.AnalysisServices.NetCore.retail.amd64` 19.84.1); cada `page.json` y `visual.json` valida
> contra su `$schema` publicado; cada campo usado en el informe existe en el modelo; cada tabla y columna del modelo
> existe en PostgreSQL con un tipo compatible, y las cifras de las medidas se reprodujeron con SQL (sección 5).
> **No se abrió en Power BI Desktop**: la sección 8 lista lo que solo Desktop puede confirmar y la sección 7 da el
> plan B. El mismo tablero, probado y con capturas, está en Metabase (ver documento del proyecto).

## 1. Cómo abrirlo

1. **PostgreSQL en marcha y cargado.** Siga `postgres/README.md`: `docker compose up -d` en la carpeta `postgres`,
   modelo (DDL) creado y ETL ejecutado; `sql/99_pruebas.sql` debe terminar sin pruebas fallidas.
   La base queda en `127.0.0.1:5433`, base `torres_milano`, usuario `torres`, contraseña `torres`.
2. **Power BI Desktop actualizado** (Windows). En **Archivo > Opciones > Características en versión preliminar**
   active, si aparecen, *Formato de proyecto de Power BI (.pbip)*, *Almacenar el modelo semántico en formato TMDL* y
   *Almacenar informes en formato PBIR* (en versiones recientes ya vienen activas).
3. Abra **TorresMilano_BI.pbip**.
4. **Parámetros** (Transformar datos > Editar parámetros):

   | Parámetro | Valor por defecto | Cuándo cambiarlo |
   |---|---|---|
   | `Servidor` | `127.0.0.1` | Docker publica el puerto solo en IPv4; `localhost` puede resolver a `::1` y no conectar. Cámbielo solo si PostgreSQL está en otro equipo. |
   | `Puerto` | `5433` | `5432` si levantó Docker con `TM_PG_PUERTO=5432` (lista de valores: 5433, 5432). |
   | `BaseDatos` | `torres_milano` | No cambia. |

5. **Actualizar.** Credenciales: tipo **Base de datos**, usuario `torres`, contraseña `torres`.
   Si Desktop avisa que no puede conectarse con cifrado, acepte la conexión **sin cifrar** (el PostgreSQL de Docker
   es local y no tiene SSL).
6. Opcional: **Archivo > Guardar como** `.pbix`.

## 2. Modelo semántico

- **Origen.** Cada tabla es una consulta de importación
  `PostgreSQL.Database(Servidor & ":" & Text.From(Puerto), BaseDatos)` con navegación a `dw` o `stg`.
  No hay CSV ni rutas de un equipo en particular. Los pesos por unidad y la clase de residuo RCD vienen de
  `dim_material` (atributos del ETL), no de una tabla aparte.
- **Tablas.** 8 dimensiones (`dim_fecha`, `dim_material`, `dim_ubicacion`, `dim_proveedor`, `dim_calidad`,
  `dim_causa`, `dim_accion_mal_estado`, `dim_estado_recepcion`), 6 hechos (`fact_recepcion`, `fact_consumo_obra`,
  `fact_baja`, `fact_mal_estado`, `fact_inventario_mensual`, `fact_residuo_rcd`), 2 tablas de control
  (`control_etl`, `bitacora_calidad`, sin relaciones) y 3 tablas calculadas: `Medidas`, `Métrica principal`
  (parámetro de campos) y `Top N` (parámetro de hipótesis 5–30).
- **Relaciones.** 31, todas muchos a uno, dirección única, activas, de cada hecho a sus dimensiones conformadas
  (las mismas 31 llaves foráneas de PostgreSQL). No hay relaciones inactivas ni de rol múltiple: ningún hecho tiene
  dos fechas ni dos ubicaciones.

  | Hecho | Dimensiones |
  |---|---|
  | `fact_recepcion` | fecha, material, ubicación, proveedor, estado de recepción, calidad |
  | `fact_consumo_obra` | fecha, material, ubicación, calidad |
  | `fact_baja` | fecha, material, ubicación, causa, calidad |
  | `fact_mal_estado` | fecha, material, ubicación, proveedor, causa, acción, calidad |
  | `fact_inventario_mensual` | fecha (último día del mes), material |
  | `fact_residuo_rcd` | fecha, material, ubicación, proveedor, causa, acción, calidad |

- `dim_fecha` está marcada como **tabla de fechas** (columna `fecha`); `mes_nombre` se ordena por `mes_num` y `piso`
  por `piso_orden`. Las llaves `sk_*` y los importes de los hechos están ocultos; el modelo **no permite medidas
  implícitas**: todo valor del informe es una medida explícita, y los cocientes usan `DIVIDE`.
- **Medidas por carpeta** (tabla `Medidas`; la medida `Valor Top N` está en la tabla `Top N`):

  | Carpeta | Medidas |
  |---|---|
  | Abastecimiento (5) | Valor Recibido, Cantidad Recibida, Líneas de Recepción, Recepciones Con Observaciones, % Recepciones Con Observaciones |
  | Consumo (3) | Valor Salidas, Cantidad Salidas, Líneas de Salida |
  | Mermas (9) | Costo Bajas, Cantidad Bajas, Registros Bajas, % Mermas, % Bajas Origen Almacén, % del Total Bajas, Pareto Causas %, Costo Bajas Top N Materiales, % Top N Materiales |
  | Calidad proveedores (10) | Valor Mal Estado, Cantidad Mal Estado, Registros Mal Estado, Índice Mal Estado, Índice Mal Estado (eventos), Valor Mal Estado Recuperado, Devolución Efectiva, Valor Mal Estado No Recuperado, Valor Mal Estado Baja Total, Índice Mal Estado Top N Proveedores |
  | Inventario (7) | Saldo al Cierre (unidades), Valor Saldo al Cierre, Corte del Inventario, Materiales con Saldo Negativo al Cierre, Alertas Bajo Stock al Cierre, Material-Mes con Saldo Negativo, Materiales con Saldo Negativo (algún mes) |
  | Impacto ambiental (7) | Toneladas RCD, Toneladas RCD de Bajas, Toneladas RCD de Mal Estado, Toneladas Bajas (incl. pérdidas y robos), Toneladas Pérdidas y Robos (no RCD), Toneladas Prevenibles Almacén, Volquetas Equivalentes |
  | Calidad del dato (18) | Movimientos, % Confianza Alta, Reg. Cantidad Atípica, Reg. Factura No Trazable, Reg. Factura Duplicada, Reg. Motivo Inconsistente, Reg. Etapa Derivada, Bajas Sin Piso, Controles ETL, Controles Conformes, Llaves Comparadas, Llaves Conciliadas, Suma Diferencias Absolutas, Kardex Conciliado, Resumen Etapas Conciliado, Resumen Torres Conciliado, Diferencia Total Conciliación, Registros Afectados (bitácora) |
  | Comparativos (11) | Costo Desperdicio, Costo Desperdicio (sin uso parcial), Meses con Registro, Promedio Mensual Bajas, Promedio Mensual Bajas AA, Var. Promedio Mensual Bajas, Veces vs Primer Año (Promedio Mensual Bajas), Promedio Mensual Mal Estado, Promedio Mensual Mal Estado AA, Var. Promedio Mensual Mal Estado, Promedio Mensual Toneladas RCD |
  | Títulos dinámicos (13) | Texto Año, Texto Etapa, Texto Torre, Texto Categoría, Texto Proveedor, Subtítulo Filtros, Subtítulo Abastecimiento, Título Métrica Categoría, Título Métrica Torre, Título Pareto, Título Top N Materiales, Título Top N Proveedores, Título Detalle Material |

  Cada medida tiene su descripción en el modelo; `extras/medidas_DAX.txt` las lista con su fórmula.

## 3. Qué responde cada página

| Página | Pregunta de negocio / objetivo | Data marts |
|---|---|---|
| 1. Resumen ejecutivo | PN-01 impacto financiero · PN-04 · Objetivo 4 · PN-05 promedio mensual comparable | todos |
| 2. Abastecimiento y proveedores | PN-04 índice de mal estado por proveedor, acción tomada, motivo, recibido vs. mal estado por proveedor y por material (drill-across) | Abastecimiento + Calidad de proveedores |
| 3. Consumo y mermas | PN-02 etapa × torre, % de mermas por torre, consumo piso × torre, costo de desperdicio | Consumo + Mermas |
| 4. Causas y materiales | PN-03 Pareto de causas, categorías (métrica elegible), motivos, Top N de materiales | Mermas |
| 5. Evolución temporal | PN-05 promedio mensual por año y su variación comparable; costo por mes | Mermas + Calidad de proveedores |
| 6. Inventario | Saldo semiaditivo al cierre, alertas de stock mínimo, hallazgo de saldos negativos | Inventario |
| 7. Impacto ambiental | Objetivo 4: toneladas de RCD por clase, año, causa; RCD frente al peso total de las bajas | Impacto ambiental |
| 8. Calidad del dato y conciliación | Banderas de calidad, controles del ETL y conciliación contra Kardex_Resumen, Resumen_Etapas y Resumen_Torres (leídos de `stg.control_etl`) | Calidad + `stg` |
| Detalle de material (oculta) | Obtener detalles desde cualquier visual con el material: recibido, salidas, bajas, mal estado, RCD, saldo mensual y proveedores | todos |
| Tooltip bajas (oculta) | Información al pasar el cursor por causas, categorías y torres | Mermas + Impacto ambiental |

**Elementos dinámicos**

- **Parámetro de campos «Métrica»** (páginas 3 y 4): cambia la métrica de los gráficos de bajas entre *Costo ($)* y
  *Toneladas (peso de las bajas, incl. pérdidas y robos)*. Arranca en Costo. No ofrece cantidades: sumar unidades de
  materiales distintos (bultos, metros, kilos…) no tiene sentido; las cantidades de un solo material están en la
  página *Detalle de material*.
- **Parámetro Top N** (páginas 2 y 4): 5 a 30; controla el ranking de proveedores por índice de mal estado y la tabla
  de materiales con mayor costo de bajas. Sin selección vale 10.
- **Títulos dinámicos**: la línea «Selección» de cada página y los títulos de los gráficos de métrica, Pareto, Top N
  y detalle cambian con los filtros.
- **Segmentaciones sincronizadas**: Año, Etapa, Torre, Categoría, Métrica y Top N se sincronizan entre las páginas
  donde aparecen; Proveedor solo en la página 2 (es la única con hechos que tienen proveedor y que no mezclan
  bajas, que no tienen proveedor). Esa segmentación oculta el miembro -1 «No aplica» con un filtro de nivel de
  visual (`sk_proveedor` ≠ -1): solo lo usan los residuos que vienen de bajas.
- **Obtener detalles**: clic derecho sobre un material (páginas 2, 4 y 6) > *Obtener detalles* > *Detalle de material*;
  el botón «Atrás» vuelve a la página de origen. La página **solo recibe el filtro del material**
  (`acceptsFilterContext = None`, equivalente a desactivar *Mantener todos los filtros*): si se llevara, por ejemplo,
  la segmentación de proveedor, filtraría recepción y mal estado pero no salidas ni bajas, y las tarjetas del
  detalle quedarían incoherentes entre sí.
- **Información sobre herramientas**: los gráficos de causas, categorías, motivos y torres muestran la página
  «Tooltip bajas» (costo, registros, promedio mensual y RCD de bajas del elemento).
- No se incluyeron **marcadores**: su formato PBIR no se pudo validar sin Desktop.

## 4. Decisiones de diseño que conviene explicar en la sustentación

- **Constelación.** Seis procesos con dimensiones conformadas; las medidas que cruzan procesos (drill-across) se
  calculan por separado en cada hecho y se combinan sobre las dimensiones comunes: % Mermas (bajas ÷ salidas),
  Índice Mal Estado (mal estado ÷ recepción), Costo Desperdicio (bajas + mal estado no recuperado).
- **Índice de mal estado.** Reemplaza a la antigua «tasa de devolución»: mide el valor que **llega** en mal estado
  frente al valor recibido (22,1 %), no lo que se devuelve. Su versión por número de eventos es 18,4 % (700 de
  3.800 líneas). Lo que de verdad se recupera (devolución, reposición o descuento) es la **Devolución Efectiva**:
  69,6 % del valor en mal estado.
- **Costo de desperdicio** = costo de bajas + mal estado no recuperado (baja total + uso parcial aceptado por obra)
  = $ 2.596.186.336. La variante **sin uso parcial** (solo baja total) = $ 2.051.449.636, porque en el uso parcial
  la obra aprovecha una parte del material.
- **Toneladas, sin confusiones.** *Toneladas RCD* = 741,1 t de residuo físico = 466,9 t de **RCD de bajas**
  (sin pérdidas ni robos) + 274,2 t de **mal estado no recuperado**. *Toneladas Bajas (incl. pérdidas y robos)* =
  601,5 t es el **peso de todas las bajas** y **no es RCD**: 601,5 = 466,9 + 134,6 t de pérdidas y robos, que salen
  de la obra y no quedan como residuo. La página 7 lo muestra en una tarjeta aparte con ese desglose.
  Los kg por unidad (`dim_material.peso_kg_unidad`) son valores de referencia aproximados: valídenlos con fichas
  técnicas o con el almacenista.
- **Tiempo comparable.** 2021 (jul–dic, 6 meses), 2022 (ene–ago, 8), 2023 (12) y 2024 (ene, feb y jul–oct, 6)
  tienen distinto número de meses, así que **no hay variación interanual sobre totales**: se compara el
  **promedio mensual** (costo ÷ meses con al menos un movimiento) y su variación frente al año anterior.
- **Inventario semiaditivo.** El saldo se suma entre materiales pero no entre meses: las medidas toman el último mes
  con snapshot del periodo (`LASTNONBLANK`). La fuente no trae saldo inicial: el saldo es el acumulado desde jul 2021
  y por eso aparecen **1.319 combinaciones material-mes con saldo negativo en 100 de los 114 materiales**; se marcan,
  no se inventa un saldo inicial. Al corte (oct 2024) ningún material queda en negativo y 31 están bajo el stock mínimo.
- **Conciliación con datos, no con texto.** La página 8 lee `stg.control_etl`: Kardex_Resumen 114 / 114 materiales,
  Resumen_Etapas 4 / 4 filas, Resumen_Torres 7 / 7 filas (incluida la fila TOTAL), diferencia total 0.
- **Piso.** Las 1.000 bajas no registran piso: el mapa piso × torre usa las salidas a obra.

## 5. Valores esperados (criterio de aceptación)

Con los filtros vacíos. Reproducidos con SQL sobre PostgreSQL (`extras/consultas_equivalentes_medidas.sql`).

| Medida | Valor esperado |
|---|---|
| Costo Bajas | $ 1.099.574.450 |
| % Mermas | 5,7 % |
| Valor Mal Estado | $ 4.930.346.924 |
| Índice Mal Estado | 22,1 % |
| Índice Mal Estado (eventos) | 18,4 % |
| % Bajas Origen Almacén | 80,6 % |
| Toneladas RCD | 741,1 t |
| Movimientos | 20.000 (3.800 recepción · 14.500 consumo · 1.000 bajas · 700 mal estado) |
| % Confianza Alta | 89,5 % |
| Reg. Cantidad Atípica / Reg. Factura No Trazable | 1.343 / 698 |
| Reg. Factura Duplicada / Motivo Inconsistente / Etapa Derivada | 12 / 201 / 700 |
| Valor Recibido / Valor Salidas | $ 22.260.943.735 / $ 19.235.416.493 |
| Recepciones Con Observaciones | 257 (6,8 %) |
| Devolución Efectiva | 69,6 % ($ 3.433.735.038 recuperados) |
| Valor Mal Estado No Recuperado | $ 1.496.611.886 (baja total $ 951.875.186 + uso parcial $ 544.736.700) |
| Costo Desperdicio | $ 2.596.186.336 |
| Costo Desperdicio (sin uso parcial) | $ 2.051.449.636 |
| Toneladas RCD de Bajas / de Mal Estado | 466,9 t / 274,2 t |
| Toneladas Bajas (incl. pérdidas y robos) / Pérdidas y Robos (no RCD) | 601,5 t / 134,6 t |
| Toneladas Prevenibles Almacén / Volquetas Equivalentes | 531,7 t / 74 |
| Meses con Registro | 32 |
| Promedio Mensual Bajas 2021 · 2022 · 2023 · 2024 | $ 16,0 M · $ 28,0 M · $ 31,3 M · $ 67,4 M |
| Var. Promedio Mensual Bajas 2022 · 2023 · 2024 | +75,5 % · +11,6 % · +115,5 % |
| Veces vs Primer Año (2024; el primer año con bajas es 2021) | 4,2 × |
| Promedio Mensual Mal Estado 2021 · 2022 · 2023 · 2024 | $ 91,5 M · $ 103,2 M · $ 94,2 M · $ 404,3 M |
| Promedio Mensual Toneladas RCD | 23,2 t |
| Valor Saldo al Cierre (corte oct 2024) | $ 1.994.058.150 |
| Alertas Bajo Stock al Cierre / Materiales con Saldo Negativo al Cierre | 31 / 0 (en dic 2021, 2022 y 2023: 35, 37 y 33 negativos) |
| Material-Mes con Saldo Negativo / Materiales con Saldo Negativo (algún mes) | 1.319 / 100 |
| Kardex Conciliado · Resumen Etapas · Resumen Torres | 114 / 114 · 4 / 4 · 7 / 7 |
| Diferencia Total Conciliación | 0 |
| Controles ETL / Controles Conformes | 1.271 / 1.271 |

## 6. Archivos

| Ruta | Contenido |
|---|---|
| `TorresMilano_BI.pbip` | Abre el proyecto |
| `TorresMilano_BI.SemanticModel/definition/` | Modelo TMDL: `expressions.tmdl` (parámetros), `relationships.tmdl`, `tables/*.tmdl` |
| `TorresMilano_BI.Report/definition/pages/` | Páginas y visuales PBIR |
| `extras/medidas_DAX.txt` | Las 84 medidas con carpeta, descripción y fórmula (para copiar una a una) |
| `extras/medidas_vista_TMDL.tmdl` | Script para la vista TMDL: crea `Medidas`, `Top N` y `Métrica principal` |
| `extras/consultas_equivalentes_medidas.sql` | SQL que reproduce los valores de la sección 5 |
| `extras/pruebas/` | Pruebas de regresión (ver abajo) |
| `extras/TemaUnimayor.json` | Tema de colores |

**Pruebas de regresión.** Desde la carpeta del proyecto (`Trabajo final/`); cada una termina con código distinto de 0
si algo falla.

```bash
# 1. Informe ↔ modelo: referencias, queryRef, DAX (paréntesis y funciones), roles de los visuales y reglas de la
#    revisión (obtener detalles solo con el material, parámetro de campos sin cantidades, etiquetas con año fijo,
#    proveedor sin «No aplica», Servidor = 127.0.0.1). Solo Python 3, sin base de datos.
python3 -I TorresMilano_BI/extras/pruebas/verificar_referencias.py

# 2. Modelo ↔ PostgreSQL: las 31 relaciones son las llaves foráneas de dw y cada columna existe con un tipo
#    compatible. Usa el psql del contenedor torres_milano_postgres, o TM_PSQL="psql -h 127.0.0.1 -p 5433 -U torres
#    -d torres_milano", o un psql local con las variables PGHOST, PGPORT, PGUSER, PGPASSWORD y PGDATABASE.
python3 -I TorresMilano_BI/extras/pruebas/verificar_fk_columnas.py

# 3. Valores: toneladas (601,5 / 134,6 / 466,9 / 274,2 t), meses por año (6 / 8 / 12 / 6), promedio mensual 2024
#    ($ 67,4 M, 4,2 ×), cifras D4 y conciliación (1.271 / 1.271 controles conformes, suma de diferencias 0).
cd postgres
docker compose exec -T postgres psql -U torres -d torres_milano \
    -f /proyecto/TorresMilano_BI/extras/pruebas/verificacion_valores.sql
# o, sin depender de la carpeta /proyecto montada en el contenedor, por la entrada estándar
# (desde postgres/, con la ruta relativa al archivo):
docker compose exec -T postgres psql -U torres -d torres_milano \
    -f - < ../TorresMilano_BI/extras/pruebas/verificacion_valores.sql
```

## 7. Plan B: si el .pbip no abre

1. Informe en blanco > **Obtener datos > Base de datos PostgreSQL**: servidor `127.0.0.1:5433`,
   base `torres_milano`, modo **Importar**; credenciales de base de datos `torres` / `torres`.
2. Seleccione las 14 tablas de `dw` y `stg.control_etl` y `stg.bitacora_calidad`. En Transformar datos, renombre
   cada consulta quitando el prefijo del esquema (por ejemplo `dw fact_baja` → `fact_baja`) y cargue.
3. **Vista de modelo**: verifique o cree las 31 relaciones de la sección 2 (muchos a uno, dirección única, de
   `fact_*[sk_*]` a la dimensión con la misma llave). Marque `dim_fecha` como tabla de fechas (columna `fecha`);
   ordene `mes_nombre` por `mes_num` y `piso` por `piso_orden`.
4. **Vista TMDL**: pegue el contenido de `extras/medidas_vista_TMDL.tmdl` y pulse **Aplicar** (crea la tabla
   `Medidas` con 83 medidas, el parámetro `Top N` con su medida y el parámetro de campos `Métrica principal`).
   También puede crear las medidas una por una desde `extras/medidas_DAX.txt`.
5. **Vista > Temas > Buscar temas**: cargue `extras/TemaUnimayor.json`.
6. Construya las páginas con la especificación de la sección 9 (lienzo 1280 × 720).

## 8. Lo que no se pudo verificar sin Power BI Desktop

- **DAX**: las fórmulas no se ejecutaron en el motor de Power BI; se revisaron las referencias (tablas, columnas y
  medidas existen) y la lógica se reprodujo en SQL con los mismos resultados (sección 5).
- **Parámetro de campos**: la definición TMDL sigue el formato que genera Desktop (`NAMEOF`, `ParameterMetadata`
  versión 3) y los visuales lo referencian como columna; falta confirmar que Desktop expanda los campos al abrir y
  que la segmentación arranque en *Costo ($)*.
- **Formato de visuales**: el esquema PBIR no valida el contenido de `objects` (unidades de las tarjetas, etiquetas,
  título dinámico, información sobre herramientas, botón «Atrás», selección por defecto de la segmentación).
- **Página de obtener detalles y de información sobre herramientas**: `pageBinding` y filtros validan contra el
  esquema; falta confirmar su comportamiento en Desktop. En particular, que *Detalle de material* abra con
  *Mantener todos los filtros* desactivado (`acceptsFilterContext = None`) y por tanto solo con el filtro del
  material; si no fuera así, desactívelo en el panel *Obtener detalles* de esa página.
- **Segmentación de proveedor**: el filtro de nivel de visual que oculta «No aplica» valida contra el esquema de
  filtros; falta verlo en Desktop.
- **Conexión**: el conector PostgreSQL de Desktop y su aviso de cifrado (paso 5 de la sección 1). El servidor por
  defecto es `127.0.0.1` y no `localhost` porque Docker publica el puerto solo en IPv4; se comprobó que el puerto
  `127.0.0.1:5433` acepta conexiones y que `::1:5433` las rechaza, pero no desde Power BI Desktop.

## 9. Especificación de las páginas

### 1. Resumen ejecutivo

- **Cuadro de texto**: Resumen ejecutivo · Almacén Torres de Milano / PN-01 impacto financiero · PN-04 calidad de proveedores · Objetivo 4 RCD · PN-05 evolución comparable
- **Tarjeta** → Campos: [Subtítulo Filtros] «Selección»
- **Segmentación (lista desplegable)** «Año» → Campos: dim_fecha[anio] «Año» (sincronizada «Año»)
- **Segmentación (lista desplegable)** «Etapa constructiva» → Campos: dim_ubicacion[etapa_constructiva] «Etapa constructiva» (sincronizada «Etapa»)
- **Tarjeta** → Campos: [Costo Bajas] «Costo de bajas»
- **Tarjeta** → Campos: [% Mermas] «% mermas (bajas / salidas)»
- **Tarjeta** → Campos: [Valor Mal Estado] «Valor en mal estado»
- **Tarjeta** → Campos: [Índice Mal Estado] «Índice mal estado (valor)»
- **Tarjeta** → Campos: [Costo Desperdicio] «Costo de desperdicio»
- **Tarjeta** → Campos: [% Bajas Origen Almacén] «% bajas origen almacén»
- **Tarjeta** → Campos: [Toneladas RCD] «RCD estimados (t)»
- **Columnas agrupadas** «Promedio mensual de bajas por año (comparable: costo ÷ meses con registro)» → Eje: dim_fecha[anio] «Año» · Valores: [Promedio Mensual Bajas] «Promedio mensual de bajas»
- **Barras agrupadas** «Costo de bajas por causa agrupada» → Eje: dim_causa[causa_agrupada] «Causa agrupada» · Valores: [Costo Bajas] «Costo de bajas» (tooltip: página «Tooltip bajas»)
- **Columnas apiladas** «Costo de desperdicio por año: bajas + mal estado no recuperado» → Eje: dim_fecha[anio] «Año» · Valores: [Costo Bajas] «Costo de bajas», [Valor Mal Estado No Recuperado] «Mal estado no recuperado»
- **Barras agrupadas** «Costo de bajas por torre o zona» → Eje: dim_ubicacion[torre_zona] «Torre o zona» · Valores: [Costo Bajas] «Costo de bajas» (tooltip: página «Tooltip bajas»)

### 2. Abastecimiento y proveedores

- **Cuadro de texto**: Abastecimiento y proveedores / PN-04 · Recibido vs. mal estado por proveedor y material (drill-across)
- **Tarjeta** → Campos: [Subtítulo Abastecimiento] «Selección»
- **Segmentación (lista desplegable)** «Año» → Campos: dim_fecha[anio] «Año» (sincronizada «Año»)
- **Segmentación (lista desplegable)** «Etapa constructiva» → Campos: dim_ubicacion[etapa_constructiva] «Etapa constructiva» (sincronizada «Etapa»)
- **Segmentación (lista desplegable)** «Proveedor» → Campos: dim_proveedor[nombre_proveedor] «Proveedor» (sincronizada «Proveedor»; filtro del visual: sin el miembro -1 «No aplica»)
- **Segmentación (lista desplegable)** «Categoría de material» → Campos: dim_material[categoria] «Categoría de material» (sincronizada «Categoría»)
- **Segmentación (lista desplegable)** «Top N» → Campos: Top N[Top N] (sincronizada «TopN»)
- **Tarjeta** → Campos: [Valor Recibido] «Valor recibido»
- **Tarjeta** → Campos: [Valor Mal Estado] «Valor en mal estado»
- **Tarjeta** → Campos: [Índice Mal Estado] «Índice mal estado (valor)»
- **Tarjeta** → Campos: [Índice Mal Estado (eventos)] «Índice mal estado (eventos)»
- **Tarjeta** → Campos: [Devolución Efectiva] «Devolución efectiva»
- **Tarjeta** → Campos: [% Recepciones Con Observaciones] «Recepciones con observaciones»
- **Barras agrupadas** título dinámico = [Título Top N Proveedores] → Eje: dim_proveedor[nombre_proveedor] «Proveedor» · Valores: [Índice Mal Estado Top N Proveedores] «Índice de mal estado»
- **Tabla** «Recibido vs. mal estado por proveedor» → Campos: dim_proveedor[nombre_proveedor] «Proveedor», [Valor Recibido] «Recibido», [Valor Mal Estado] «Mal estado», [Índice Mal Estado] «Índice», [Registros Mal Estado] «Eventos», [Devolución Efectiva] «Devolución efectiva»
- **Anillo** «Acción tomada con el material en mal estado» → Eje: dim_accion_mal_estado[accion_tomada] «Acción tomada» · Valores: [Valor Mal Estado] «Valor en mal estado»
- **Barras agrupadas** «Valor en mal estado por motivo» → Eje: dim_causa[motivo_detalle] «Motivo» · Valores: [Valor Mal Estado] «Valor en mal estado»
- **Tabla** «Recibido vs. mal estado por material» → Campos: dim_material[nombre_material] «Material», [Valor Recibido] «Recibido», [Valor Mal Estado] «Mal estado», [Índice Mal Estado] «Índice»

### 3. Consumo y mermas

- **Cuadro de texto**: Consumo y mermas por etapa, torre y piso / PN-02 · ¿Dónde se concentra el desperdicio?
- **Tarjeta** → Campos: [Subtítulo Filtros] «Selección»
- **Segmentación (lista desplegable)** «Año» → Campos: dim_fecha[anio] «Año» (sincronizada «Año»)
- **Segmentación (lista desplegable)** «Etapa constructiva» → Campos: dim_ubicacion[etapa_constructiva] «Etapa constructiva» (sincronizada «Etapa»)
- **Segmentación (lista desplegable)** «Torre o zona» → Campos: dim_ubicacion[torre_zona] «Torre o zona» (sincronizada «Torre»)
- **Segmentación (lista desplegable)** «Categoría de material» → Campos: dim_material[categoria] «Categoría de material» (sincronizada «Categoría»)
- **Segmentación (lista desplegable)** «Métrica» → Campos: Métrica principal[Métrica principal] «Métrica» (sincronizada «Métrica»)
- **Tarjeta** → Campos: [Valor Salidas] «Valor de las salidas a obra»
- **Tarjeta** → Campos: [Costo Bajas] «Costo de bajas»
- **Tarjeta** → Campos: [% Mermas] «% mermas (bajas / salidas)»
- **Tarjeta** → Campos: [Registros Bajas] «Registros de baja»
- **Tarjeta** → Campos: [Costo Desperdicio] «Costo de desperdicio»
- **Tarjeta** → Campos: [Costo Desperdicio (sin uso parcial)] «Desperdicio sin uso parcial»
- **Matriz** «Costo de bajas: etapa × torre o zona» → Filas: dim_ubicacion[etapa_constructiva] «Etapa» · Campos: [Costo Bajas] «Costo de bajas» · Columnas: dim_ubicacion[torre_zona] «Torre o zona»
- **Barras agrupadas** «% de mermas por torre o zona (costo de bajas ÷ valor de salidas)» → Eje: dim_ubicacion[torre_zona] «Torre o zona» · Valores: [% Mermas] «% de mermas»
- **Matriz** «Consumo (salidas a obra) por piso × torre · las bajas no registran piso» → Filas: dim_ubicacion[piso] «Piso» · Campos: [Valor Salidas] «Valor de salidas» · Columnas: dim_ubicacion[torre_zona] «Torre o zona»
- **Barras agrupadas** título dinámico = [Título Métrica Torre] → Eje: dim_ubicacion[torre_zona] «Torre o zona» · Valores: Métrica principal[Métrica principal] «Métrica» (tooltip: página «Tooltip bajas»)

### 4. Causas y materiales

- **Cuadro de texto**: Causas y materiales de las bajas / PN-03 · Pareto de causas, categorías y materiales con mayor costo
- **Tarjeta** → Campos: [Subtítulo Filtros] «Selección»
- **Segmentación (lista desplegable)** «Año» → Campos: dim_fecha[anio] «Año» (sincronizada «Año»)
- **Segmentación (lista desplegable)** «Etapa constructiva» → Campos: dim_ubicacion[etapa_constructiva] «Etapa constructiva» (sincronizada «Etapa»)
- **Segmentación (lista desplegable)** «Categoría de material» → Campos: dim_material[categoria] «Categoría de material» (sincronizada «Categoría»)
- **Segmentación (lista desplegable)** «Métrica» → Campos: Métrica principal[Métrica principal] «Métrica» (sincronizada «Métrica»)
- **Segmentación (lista desplegable)** «Top N» → Campos: Top N[Top N] (sincronizada «TopN»)
- **Líneas y columnas agrupadas** título dinámico = [Título Pareto] → Eje: dim_causa[causa_agrupada] «Causa agrupada» · Valores: [Costo Bajas] «Costo de bajas» · Línea: [Pareto Causas %] «% acumulado» (tooltip: página «Tooltip bajas»)
- **Barras agrupadas** título dinámico = [Título Métrica Categoría] → Eje: dim_material[categoria] «Categoría» · Valores: Métrica principal[Métrica principal] «Métrica» (tooltip: página «Tooltip bajas»)
- **Barras agrupadas** «Costo de bajas por motivo» → Eje: dim_causa[motivo_detalle] «Motivo» · Valores: [Costo Bajas] «Costo de bajas» (tooltip: página «Tooltip bajas»)
- **Tabla** título dinámico = [Título Top N Materiales] → Campos: dim_material[nombre_material] «Material», dim_material[categoria] «Categoría», [Costo Bajas Top N Materiales] «Costo de bajas», [% Top N Materiales] «% del total»

### 5. Evolución temporal

- **Cuadro de texto**: Evolución temporal comparable / PN-05 · Años con meses parciales: se compara el promedio mensual (costo ÷ meses con registro), no el total anual
- **Tarjeta** → Campos: [Subtítulo Filtros] «Selección»
- **Segmentación (lista desplegable)** «Etapa constructiva» → Campos: dim_ubicacion[etapa_constructiva] «Etapa constructiva» (sincronizada «Etapa»)
- **Segmentación (lista desplegable)** «Torre o zona» → Campos: dim_ubicacion[torre_zona] «Torre o zona» (sincronizada «Torre»)
- **Segmentación (lista desplegable)** «Categoría de material» → Campos: dim_material[categoria] «Categoría de material» (sincronizada «Categoría»)
- **Columnas agrupadas** «Promedio mensual de bajas por año» → Eje: dim_fecha[anio] «Año» · Valores: [Promedio Mensual Bajas] «Promedio mensual de bajas»
- **Columnas agrupadas** «Promedio mensual del valor recibido en mal estado por año» → Eje: dim_fecha[anio] «Año» · Valores: [Promedio Mensual Mal Estado] «Promedio mensual en mal estado»
- **Líneas** «Costo de bajas por mes (solo meses con registro)» → Eje: dim_fecha[anio_mes] «Mes» · Valores: [Costo Bajas] «Costo de bajas»
- **Tabla** «Promedio mensual de bajas: variación comparable» → Campos: dim_fecha[anio] «Año», [Meses con Registro] «Meses», [Promedio Mensual Bajas] «Promedio mensual», [Var. Promedio Mensual Bajas] «Var. vs año anterior», [Veces vs Primer Año (Promedio Mensual Bajas)] «Veces vs primer año», [Var. Promedio Mensual Mal Estado] «Var. mal estado»

### 6. Inventario

- **Cuadro de texto**: Inventario mensual (snapshot) / Saldo semiaditivo al cierre · La fuente no trae saldo inicial: los saldos negativos lo evidencian (se marcan, no se inventan)
- **Tarjeta** → Campos: [Subtítulo Filtros] «Selección»
- **Segmentación (lista desplegable)** «Año» → Campos: dim_fecha[anio] «Año» (sincronizada «Año»)
- **Segmentación (lista desplegable)** «Categoría de material» → Campos: dim_material[categoria] «Categoría de material» (sincronizada «Categoría»)
- **Segmentación (lista desplegable)** «Material» → Campos: dim_material[nombre_material] «Material» (sincronizada «Material»)
- **Tarjeta** → Campos: [Corte del Inventario] «Mes de corte»
- **Tarjeta** → Campos: [Valor Saldo al Cierre] «Valor del saldo al cierre»
- **Tarjeta** → Campos: [Alertas Bajo Stock al Cierre] «Bajo stock mínimo al cierre»
- **Tarjeta** → Campos: [Materiales con Saldo Negativo al Cierre] «Materiales negativos al cierre»
- **Tarjeta** → Campos: [Materiales con Saldo Negativo (algún mes)] «Materiales negativos alguna vez»
- **Tarjeta** → Campos: [Material-Mes con Saldo Negativo] «Meses-material negativos»
- **Líneas** «Valor del saldo al cierre de cada mes» → Eje: dim_fecha[anio_mes] «Mes» · Valores: [Valor Saldo al Cierre] «Valor del saldo al cierre»
- **Columnas agrupadas** «Materiales con saldo negativo por mes» → Eje: dim_fecha[anio_mes] «Mes» · Valores: [Material-Mes con Saldo Negativo] «Materiales con saldo negativo»
- **Tabla** «Saldo al cierre por material» → Campos: dim_material[codigo_material] «Código», dim_material[nombre_material] «Material», dim_material[unidad_medida] «Unidad», dim_material[stock_minimo] «Stock mínimo», [Saldo al Cierre (unidades)] «Saldo al cierre», [Valor Saldo al Cierre] «Valor al cierre», [Material-Mes con Saldo Negativo] «Meses con saldo negativo»

### 7. Impacto ambiental

- **Cuadro de texto**: Impacto ambiental: RCD estimados / Objetivo 4 · Prevención en el origen (Resolución 0472 de 2017)
- **Tarjeta** → Campos: [Subtítulo Filtros] «Selección»
- **Segmentación (lista desplegable)** «Año» → Campos: dim_fecha[anio] «Año» (sincronizada «Año»)
- **Segmentación (lista desplegable)** «Etapa constructiva» → Campos: dim_ubicacion[etapa_constructiva] «Etapa constructiva» (sincronizada «Etapa»)
- **Segmentación (lista desplegable)** «Categoría de material» → Campos: dim_material[categoria] «Categoría de material» (sincronizada «Categoría»)
- **Tarjeta** → Campos: [Toneladas RCD] «RCD totales (t)»
- **Tarjeta** → Campos: [Toneladas RCD de Bajas] «RCD de bajas (t)»
- **Tarjeta** → Campos: [Toneladas RCD de Mal Estado] «RCD mal estado no recuperado (t)»
- **Tarjeta** → Campos: [Toneladas Prevenibles Almacén] «RCD prevenibles (t)»
- **Tarjeta** → Campos: [Volquetas Equivalentes] «Volquetas equivalentes (≈10 t)»
- **Tarjeta** → Campos: [Promedio Mensual Toneladas RCD] «RCD promedio mensual (t)»
- **Barras agrupadas** «Toneladas de RCD por clase de residuo» → Eje: dim_material[categoria_residuo_rcd] «Clase de residuo (Res. 0472)» · Valores: [Toneladas RCD]
- **Columnas apiladas** «Toneladas de RCD por año y origen» → Eje: dim_fecha[anio] «Año» · Valores: [Toneladas RCD de Bajas] «RCD de bajas», [Toneladas RCD de Mal Estado] «RCD de mal estado»
- **Barras agrupadas** «Toneladas de RCD por causa agrupada» → Eje: dim_causa[causa_agrupada] «Causa agrupada» · Valores: [Toneladas RCD]
- **Tarjeta de varias filas** «Bajas: RCD frente al peso total (no confundir)» → Campos: [Toneladas RCD de Bajas] «RCD de bajas (t): sin pérdidas ni robos», [Toneladas Pérdidas y Robos (no RCD)] «Pérdidas y robos (t): no son RCD», [Toneladas Bajas (incl. pérdidas y robos)] «Peso de todas las bajas (t), incl. pérdidas y robos»
- **Cuadro de texto**: ¿Cómo se calcula? / RCD = residuo físico que queda en obra: bajas por daño, deterioro, merma, rotura y vencimiento + material en mal estado no recuperado (baja total o uso parcial), multiplicados por el peso por unidad de cada material. / Las pérdidas y los robos no generan residuo en obra: por eso el peso de todas las bajas es mayor que el RCD de bajas. / Los pesos por unidad son valores de referencia aproximados (fichas técnicas típicas).

### 8. Calidad del dato y conciliación

- **Cuadro de texto**: Calidad del dato y conciliación / Ningún registro se excluye: los problemas se marcan · Conciliación leída de stg.control_etl
- **Tarjeta** → Campos: [Subtítulo Filtros] «Selección»
- **Segmentación (lista desplegable)** «Año» → Campos: dim_fecha[anio] «Año» (sincronizada «Año»)
- **Segmentación (lista desplegable)** «Etapa constructiva» → Campos: dim_ubicacion[etapa_constructiva] «Etapa constructiva» (sincronizada «Etapa»)
- **Tarjeta** → Campos: [Movimientos] «Movimientos cargados»
- **Tarjeta** → Campos: [% Confianza Alta] «% confianza alta»
- **Tarjeta** → Campos: [Reg. Cantidad Atípica] «Cantidad atípica»
- **Tarjeta** → Campos: [Reg. Factura No Trazable] «Factura no trazable»
- **Tarjeta** → Campos: [Kardex Conciliado] «Kardex (materiales)»
- **Tarjeta** → Campos: [Resumen Etapas Conciliado] «Resumen_Etapas (filas)»
- **Tarjeta** → Campos: [Resumen Torres Conciliado] «Resumen_Torres (filas)»
- **Tarjeta** → Campos: [Diferencia Total Conciliación] «Diferencia conciliación»
- **Tabla** «Controles de la carga y conciliación contra las hojas resumen de la fuente» → Campos: control_etl[grupo] «Grupo de controles», [Controles ETL] «Controles», [Controles Conformes] «Conformes», [Llaves Comparadas] «Llaves comparadas», [Llaves Conciliadas] «Llaves conciliadas», [Suma Diferencias Absolutas] «Suma |diferencia|»
- **Tarjeta de varias filas** «Registros marcados por regla» → Campos: [Reg. Cantidad Atípica] «Cantidad atípica», [Reg. Factura No Trazable] «Factura no trazable», [Reg. Factura Duplicada] «Factura duplicada», [Reg. Motivo Inconsistente] «Motivo inconsistente», [Reg. Etapa Derivada] «Etapa derivada de la fecha», [Bajas Sin Piso] «Bajas sin piso registrado»
- **Anillo** «Movimientos por nivel de confianza» → Eje: dim_calidad[nivel_confianza] «Nivel de confianza» · Valores: [Movimientos]
- **Tarjeta de varias filas** «Movimientos por proceso» → Campos: [Líneas de Recepción] «Recepción (entradas)», [Líneas de Salida] «Consumo en obra (salidas)», [Registros Bajas] «Bajas», [Registros Mal Estado] «Mal estado»
- **Tabla** «Bitácora de reglas de calidad del ETL» → Campos: bitacora_calidad[codigo] «Regla», bitacora_calidad[hoja] «Hoja», bitacora_calidad[tipo] «Tratamiento», [Registros Afectados (bitácora)] «Registros»

### Detalle de material · página de obtener detalles (campo: dim_material[nombre_material]; solo recibe el filtro del material), oculta

- **Botón «Atrás»** → 
- **Tarjeta** → Campos: [Título Detalle Material] «Material»
- **Tarjeta** → Campos: [Valor Recibido] «Valor recibido»
- **Tarjeta** → Campos: [Valor Salidas] «Valor de salidas»
- **Tarjeta** → Campos: [Costo Bajas] «Costo de bajas»
- **Tarjeta** → Campos: [Valor Mal Estado] «Valor en mal estado»
- **Tarjeta** → Campos: [Índice Mal Estado] «Índice de mal estado»
- **Tarjeta** → Campos: [Toneladas RCD] «RCD (t)»
- **Tarjeta** → Campos: [Saldo al Cierre (unidades)] «Saldo al cierre (unidades)»
- **Tarjeta de varias filas** «Movimientos del material en sus unidades» → Campos: [Cantidad Recibida] «Unidades recibidas», [Cantidad Salidas] «Unidades despachadas a obra», [Cantidad Bajas] «Unidades dadas de baja», [Cantidad Mal Estado] «Unidades en mal estado»
- **Líneas** «Saldo al cierre de cada mes (unidades del material)» → Eje: dim_fecha[anio_mes] «Mes» · Valores: [Saldo al Cierre (unidades)] «Saldo al cierre (unidades)»
- **Barras agrupadas** «Costo de bajas por causa» → Eje: dim_causa[causa_agrupada] «Causa agrupada» · Valores: [Costo Bajas] «Costo de bajas»
- **Tabla** «Recibido vs. mal estado por proveedor» → Campos: dim_proveedor[nombre_proveedor] «Proveedor», [Valor Recibido] «Recibido», [Valor Mal Estado] «Mal estado», [Índice Mal Estado] «Índice»

### Tooltip bajas · página de información sobre herramientas 320×240, oculta

- **Tarjeta** → Campos: [Costo Bajas] «Costo de bajas»
- **Tarjeta** → Campos: [Registros Bajas] «Registros de baja»
- **Tarjeta** → Campos: [Promedio Mensual Bajas] «Promedio mensual»
- **Tarjeta** → Campos: [Toneladas RCD de Bajas] «RCD de bajas (t)»

