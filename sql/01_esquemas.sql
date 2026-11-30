-- =====================================================================
--  Torres de Milano · 01 · Esquemas de la bodega de datos
--
--   stg  : hojas resumen de la fuente y controles de la carga
--          (insumo de la conciliación; no son hechos).
--   dw   : constelación de hechos con dimensiones conformadas.
--   mart : vistas de consumo para KPI y tablero (se crean aparte).
-- =====================================================================

CREATE SCHEMA IF NOT EXISTS stg;
CREATE SCHEMA IF NOT EXISTS dw;
CREATE SCHEMA IF NOT EXISTS mart;

COMMENT ON SCHEMA stg  IS 'Área de preparación: hojas resumen de la fuente (Kardex_Resumen, Resumen_Etapas, Resumen_Torres), bitácora de calidad y controles de la carga del ETL.';
COMMENT ON SCHEMA dw   IS 'Bodega de datos: constelación de 6 procesos (recepción, consumo en obra, bajas, mal estado, inventario mensual y residuos RCD) con dimensiones conformadas.';
COMMENT ON SCHEMA mart IS 'Capa de consumo: vistas de KPI y de análisis cruzado (drill-across) para el tablero.';
