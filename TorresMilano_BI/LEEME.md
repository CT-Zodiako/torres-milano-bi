# Tablero Power BI · Torres de Milano (2021–2024)

Proyecto de Power BI (formato **PBIP**) construido sobre el modelo estrella y los CSV que genera el ETL
(`02_ETL_Torres_Milano.ipynb`). Incluye 8 tablas, 7 relaciones, 37 medidas DAX y 6 páginas de tablero
con el tema de colores de la Unimayor.

## 1. Cómo abrirlo (5 minutos)

1. Descomprima la carpeta **TorresMilano_BI** en `C:\TorresMilano_BI\` (así la ruta de datos queda lista).
   Si la pone en otro lugar, cambie el parámetro en el paso 4.
2. En Power BI Desktop (versión actualizada): **Archivo > Opciones > Características en versión preliminar**:
   active *Formato de proyecto de Power BI (.pbip)* si aparece (en versiones recientes ya viene activo).
3. Abra **TorresMilano_BI.pbip**.
4. Si la carpeta no es `C:\TorresMilano_BI\datos\`: **Transformar datos > Editar parámetros > RutaDatos**
   y escriba la ruta de la carpeta `datos` terminada en `\`.
5. Pulse **Actualizar**. Luego **Archivo > Guardar como** si quiere también un `.pbix`.

## 2. Verifique que las cifras cuadren (criterio de aceptación)

Con los filtros vacíos, el tablero debe mostrar:

| Medida | Valor esperado |
|---|---|
| Costo Bajas | $ 1.099.574.450 |
| % Mermas | 5,7 % |
| Valor Mal Estado | $ 4.930.346.924 |
| Tasa Devolución | 22,1 % |
| % Bajas Origen Almacén | 80,6 % |
| Toneladas RCD Estimadas | 741,1 t |
| Movimientos | 20.000 (3.800 entradas · 14.500 salidas · 1.000 bajas · 700 mal estado) |
| % Confianza Alta | 89,5 % |
| Reg. Cantidad Atípica / Factura No Trazable | 1.343 / 698 |

## 3. Qué responde cada página

| Página | Pregunta de negocio / objetivo |
|---|---|
| 1. Resumen | PN-01 impacto financiero · PN-05 evolución mensual y promedio mensual comparable |
| 2. Bajas y mermas | PN-03 Pareto de causas, categorías, motivos y materiales |
| 3. Torres y etapas | PN-02 etapa × torre, % de mermas por torre, consumo torre × piso |
| 4. Proveedores | PN-04 tasa de devolución, motivos, acción tomada y % recuperado |
| 5. Impacto ambiental | Objetivo 4: toneladas de RCD estimadas y prevenibles |
| 6. Calidad del dato | Control: banderas de la dimensión de calidad y conciliación |

## 4. Decisiones de diseño que conviene explicar en la sustentación

- **Variación interanual comparable.** 2021 (jul–dic), 2022 (ene–ago) y 2024 (ene, feb y jul–oct: 6 meses) son periodos parciales.
  Por eso, además de `Var. Interanual`, existe `Promedio Mensual Bajas` y `Var. Promedio Mensual`.
- **Toneladas de RCD.** `Toneladas RCD Estimadas` = (bajas por daño, deterioro, merma, rotura y vencimiento
  + material en mal estado que no se recuperó) × kg por unidad. **Se excluyen pérdidas y robos** (no generan residuo en obra).
  Los kg por unidad están en `datos\factor_peso_material.csv` y son **valores de referencia aproximados**:
  valídenlos con fichas técnicas o con el almacenista, edítenlos en el CSV y actualicen.
- **Mapa torre × piso.** Las 1.000 bajas no tienen piso registrado; el mapa usa las salidas a obra
  y la tarjeta `Bajas Sin Piso` documenta la limitación (recomendación: registrar el piso en cada baja).
- **Tabla `factor_peso_material`** se relaciona con la tabla de hechos por `sk_material`; no altera el modelo estrella del ETL.

## 5. Plan B: si el .pbip no abre

El formato PBIP se generó fuera de Power BI Desktop y no se pudo probar allí. Si muestra un error:

1. Nuevo informe en blanco > **Obtener datos > Texto/CSV**: cargue los 8 CSV de la carpeta `datos`.
2. **Vista de modelo**: cree las relaciones (muchos a uno, dirección única), todas desde `fact_movimiento_almacen`:
   `sk_fecha → dim_fecha`, `sk_material → dim_material`, `sk_ubicacion → dim_ubicacion`, `sk_proveedor → dim_proveedor`,
   `sk_tipo_movimiento → dim_tipo_movimiento`, `sk_calidad → dim_calidad`, `sk_material → factor_peso_material`.
3. Marque `dim_fecha` como tabla de fechas (columna `fecha`). Ordene `mes_nombre` por `mes_num` y `piso` por `piso_orden`.
4. **Vista TMDL**: pegue el contenido de `extras\medidas_vista_TMDL.tmdl` y pulse **Aplicar** (crea las 37 medidas).
   También puede copiar una por una desde `extras\medidas_DAX.txt`.
5. **Vista > Temas > Buscar temas**: cargue `extras\TemaUnimayor.json`.
6. Construya las páginas con la especificación de la sección 6 (lienzo 1280 × 720).

## 6. Especificación de las páginas

### 1. Resumen

- **Cuadro de texto**: Mermas del almacén · Torres de Milano 2021–2024 PN-01 Volumen e impacto financiero · PN-05 Evolución en el tiempo
- **Segmentación (lista desplegable)** «Año» → Campos: dim_fecha.anio
- **Segmentación (lista desplegable)** «Etapa» → Campos: dim_ubicacion.etapa_constructiva
- **Tarjeta** → Campos: [Costo Bajas]
- **Tarjeta** → Campos: [% Mermas]
- **Tarjeta** → Campos: [Valor Mal Estado]
- **Tarjeta** → Campos: [Tasa Devolución]
- **Tarjeta** → Campos: [% Bajas Origen Almacén]
- **Tarjeta** → Campos: [Toneladas RCD Estimadas]
- **Gráfico de columnas agrupadas** «PN-05 · Costo de bajas por mes» → Eje: dim_fecha.anio_mes · Valores/Eje Y: [Costo Bajas]
- **Gráfico de columnas agrupadas** «Promedio mensual de bajas por año (comparable)» → Eje: dim_fecha.anio · Valores/Eje Y: [Promedio Mensual Bajas]
- **Gráfico de barras agrupadas** «Costo de bajas por causa» → Eje: dim_tipo_movimiento.causa_agrupada · Valores/Eje Y: [Costo Bajas]
- **Gráfico de barras agrupadas** «Costo de bajas por torre o zona» → Eje: dim_ubicacion.torre_zona · Valores/Eje Y: [Costo Bajas]

### 2. Bajas y mermas

- **Cuadro de texto**: Bajas y mermas: ¿por qué se pierde el material? PN-03 Categorías y causas con mayor vencimiento o daño
- **Segmentación (lista desplegable)** «Año» → Campos: dim_fecha.anio
- **Segmentación (lista desplegable)** «Etapa» → Campos: dim_ubicacion.etapa_constructiva
- **Gráfico de líneas y columnas agrupadas** «Pareto de causas de baja (costo y % acumulado)» → Eje: dim_tipo_movimiento.causa_agrupada · Valores/Eje Y: [Costo Bajas] · Valores de línea: [Pareto Causas %]
- **Gráfico de barras agrupadas** «Costo de bajas por categoría de material» → Eje: dim_material.categoria · Valores/Eje Y: [Costo Bajas]
- **Gráfico de barras agrupadas** «Costo de bajas por motivo» → Eje: dim_tipo_movimiento.motivo_detalle · Valores/Eje Y: [Costo Bajas]
- **Tabla** «Materiales con mayor costo de bajas» → Campos: dim_material.nombre_material, dim_material.categoria, [Registros Bajas], [Costo Bajas], [% del Total Bajas]

### 3. Torres y etapas

- **Cuadro de texto**: Torres y etapas: ¿dónde se concentra el desperdicio? PN-02 Concentración por etapa constructiva, torre y piso
- **Segmentación (lista desplegable)** «Año» → Campos: dim_fecha.anio
- **Segmentación (lista desplegable)** «Etapa» → Campos: dim_ubicacion.etapa_constructiva
- **Matriz** «Costo de bajas: etapa × torre o zona» → Filas: dim_ubicacion.etapa_constructiva · Columnas: dim_ubicacion.torre_zona · Campos: [Costo Bajas]
- **Gráfico de barras agrupadas** «% de mermas por torre (bajas / salidas)» → Eje: dim_ubicacion.torre_zona · Valores/Eje Y: [% Mermas]
- **Matriz** «Consumo (salidas a obra) por torre × piso» → Filas: dim_ubicacion.piso · Columnas: dim_ubicacion.torre_zona · Campos: [Valor Salidas]
- **Tarjeta** → Campos: [Bajas Sin Piso]
- **Tarjeta** → Campos: [Registros Bajas]
- **Cuadro de texto**: Nota de calidad del dato Las bajas no tienen piso registrado (Sin registro / No aplica), por eso el mapa torre × piso se construye con las salidas a obra. Recom…

### 4. Proveedores

- **Cuadro de texto**: Proveedores: ¿quién entrega material en mal estado? PN-04 Tasa de devolución por defectos o empaques en mal estado
- **Segmentación (lista desplegable)** «Año» → Campos: dim_fecha.anio
- **Segmentación (lista desplegable)** «Etapa» → Campos: dim_ubicacion.etapa_constructiva
- **Gráfico de barras agrupadas** «Tasa de devolución por proveedor (mal estado / entradas)» → Eje: dim_proveedor.nombre_proveedor · Valores/Eje Y: [Tasa Devolución]
- **Gráfico de barras agrupadas** «Valor en mal estado por motivo» → Eje: dim_tipo_movimiento.motivo_detalle · Valores/Eje Y: [Valor Mal Estado]
- **Tabla** «Detalle por proveedor» → Campos: dim_proveedor.nombre_proveedor, dim_proveedor.ciudad, [Valor Entradas], [Valor Mal Estado], [Tasa Devolución], [Registros Mal Estado], [% Mal Estado Recuperado]
- **Gráfico de anillos** «Acción tomada con el material en mal estado» → Eje: dim_tipo_movimiento.accion_tomada · Valores/Eje Y: [Valor Mal Estado]

### 5. Impacto ambiental

- **Cuadro de texto**: Impacto ambiental: RCD estimados Objetivo 4 · Prevención en el origen (Resolución 0472 de 2017)
- **Segmentación (lista desplegable)** «Año» → Campos: dim_fecha.anio
- **Segmentación (lista desplegable)** «Etapa» → Campos: dim_ubicacion.etapa_constructiva
- **Tarjeta** → Campos: [Toneladas RCD Estimadas]
- **Tarjeta** → Campos: [Toneladas Prevenibles Almacén]
- **Tarjeta** → Campos: [Volquetas Equivalentes]
- **Tarjeta** → Campos: [Toneladas Bajas]
- **Gráfico de barras agrupadas** «Toneladas de RCD estimadas por categoría» → Eje: dim_material.categoria · Valores/Eje Y: [Toneladas RCD Estimadas]
- **Gráfico de columnas agrupadas** «Toneladas de RCD estimadas por año» → Eje: dim_fecha.anio · Valores/Eje Y: [Toneladas RCD Estimadas]
- **Cuadro de texto**: ¿Cómo se calcula? Toneladas RCD = (bajas por daño, deterioro, merma, rotura y vencimiento + material en mal estado no recuperado) × kg por unidad. Se excluyen p…

### 6. Calidad del dato

- **Cuadro de texto**: Calidad del dato y conciliación Control · Ningún registro se excluye: los problemas se marcan en dim_calidad
- **Segmentación (lista desplegable)** «Año» → Campos: dim_fecha.anio
- **Segmentación (lista desplegable)** «Etapa» → Campos: dim_ubicacion.etapa_constructiva
- **Tarjeta** → Campos: [Movimientos]
- **Tarjeta** → Campos: [% Confianza Alta]
- **Tarjeta** → Campos: [Reg. Cantidad Atípica]
- **Tarjeta** → Campos: [Reg. Factura No Trazable]
- **Tarjeta de varias filas** «Registros marcados por regla» → Campos: [Reg. Cantidad Atípica], [Reg. Factura No Trazable], [Reg. Factura Duplicada], [Reg. Motivo Inconsistente], [Reg. Etapa Derivada], [Bajas Sin Piso]
- **Gráfico de anillos** «Movimientos por nivel de confianza» → Eje: dim_calidad.nivel_confianza · Valores/Eje Y: [Movimientos]
- **Gráfico de columnas agrupadas** «Movimientos cargados por clase» → Eje: dim_tipo_movimiento.clase · Valores/Eje Y: [Movimientos]
- **Cuadro de texto**: Conciliación de la carga (cuaderno 02_ETL) ✔ Filas por tipo: 3 800 entradas · 14 500 salidas · 1 000 bajas · 700 mal estado     ✔ Resumen_Torres: diferencia 0 e…

