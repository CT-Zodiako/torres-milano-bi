-- =====================================================================
--  Torres de Milano · 04 · Preparación y control de la carga (esquema stg)
--
--  Las hojas Kardex_Resumen, Resumen_Etapas y Resumen_Torres son
--  resúmenes calculados en la fuente: NO son hechos. Se cargan tal como
--  vienen (incluida la fila TOTAL) para conciliar contra ellas la
--  constelación, tanto en el ETL como en SQL (sql/99_pruebas.sql).
-- =====================================================================

SET search_path TO stg;

CREATE TABLE kardex_resumen (
    codigo                    VARCHAR(10)   PRIMARY KEY,
    material                  VARCHAR(80)   NOT NULL,
    categoria                 VARCHAR(40)   NOT NULL,
    unidad                    VARCHAR(10)   NOT NULL,
    precio_unitario           NUMERIC(14,2) NOT NULL,
    total_entradas            NUMERIC(14,2) NOT NULL,
    total_salidas             NUMERIC(14,2) NOT NULL,
    total_bajas               NUMERIC(14,2) NOT NULL,
    total_mal_estado          NUMERIC(14,2) NOT NULL,
    saldo_actual              NUMERIC(14,2) NOT NULL,
    stock_minimo              INTEGER       NOT NULL,
    alerta_stock              VARCHAR(15)   NOT NULL,
    valor_entradas            NUMERIC(18,2) NOT NULL,
    valor_salidas             NUMERIC(18,2) NOT NULL,
    valor_bajas               NUMERIC(18,2) NOT NULL,
    valor_inventario_estimado NUMERIC(18,2) NOT NULL
);
COMMENT ON TABLE kardex_resumen IS 'Copia de la hoja Kardex_Resumen de la fuente (un registro por material). Insumo de la conciliación de fact_recepcion, fact_consumo_obra, fact_baja, fact_mal_estado y fact_inventario_mensual.';
COMMENT ON COLUMN kardex_resumen.saldo_actual IS 'Saldo según la fuente = total entradas − total salidas − total bajas (no resta el mal estado).';

CREATE TABLE resumen_etapas (
    etapa                VARCHAR(12)   PRIMARY KEY,     -- Etapa 1..3 y TOTAL
    torres_zona          VARCHAR(40),
    no_movs_entradas     INTEGER       NOT NULL,
    valor_entradas       NUMERIC(18,2) NOT NULL,
    no_movs_salidas      INTEGER       NOT NULL,
    valor_salidas        NUMERIC(18,2) NOT NULL,
    no_movs_bajas        INTEGER       NOT NULL,
    valor_bajas          NUMERIC(18,2) NOT NULL,
    valor_neto_consumido NUMERIC(18,2) NOT NULL
);
COMMENT ON TABLE resumen_etapas IS 'Copia de la hoja Resumen_Etapas de la fuente (por etapa y fila TOTAL). Insumo de la conciliación de recepción, consumo y bajas por etapa.';
COMMENT ON COLUMN resumen_etapas.valor_neto_consumido IS 'Columna «Valor_Neto_Consumido (Salidas+Bajas)» de la fuente.';

CREATE TABLE resumen_torres (
    torre_zona          VARCHAR(20)   PRIMARY KEY,      -- A..E, Zona Común y TOTAL (rótulos de la fuente)
    no_salidas          INTEGER       NOT NULL,
    valor_salidas       NUMERIC(18,2) NOT NULL,
    no_bajas            INTEGER       NOT NULL,
    valor_bajas         NUMERIC(18,2) NOT NULL,
    valor_total_consumo NUMERIC(18,2) NOT NULL
);
COMMENT ON TABLE resumen_torres IS 'Copia de la hoja Resumen_Torres de la fuente (por torre o zona y fila TOTAL). Insumo de la conciliación de consumo y bajas por torre.';

CREATE TABLE bitacora_calidad (
    orden               INTEGER      PRIMARY KEY,
    codigo              VARCHAR(5)   NOT NULL,          -- R01..R18
    regla               VARCHAR(120) NOT NULL,
    dimension_calidad   VARCHAR(20)  NOT NULL,
    hoja                VARCHAR(15)  NOT NULL,
    tratamiento         VARCHAR(80)  NOT NULL,
    tipo                VARCHAR(15)  NOT NULL CHECK (tipo IN ('corrección', 'exclusión', 'marca', 'informativo')),
    registros_afectados INTEGER      NOT NULL CHECK (registros_afectados >= 0)
);
COMMENT ON TABLE bitacora_calidad IS 'Bitácora del ETL: una fila por regla de calidad aplicada (R01–R18) con los registros afectados (Tabla 10 del documento).';

CREATE TABLE control_etl (
    orden     INTEGER       PRIMARY KEY,
    grupo     VARCHAR(40)   NOT NULL,                   -- Carga / Conciliación <hoja>
    control   VARCHAR(120)  NOT NULL,
    llave     VARCHAR(20),                              -- material, etapa o torre (conciliación)
    esperado  NUMERIC(20,2),
    obtenido  NUMERIC(20,2),
    diferencia NUMERIC(20,2),
    conforme  BOOLEAN       NOT NULL
);
CREATE INDEX ix_control_etl_grupo ON control_etl (grupo);
COMMENT ON TABLE  control_etl IS 'Resultados de los controles del ETL: grupo «Carga» (filas, valores, llaves, grano) y grupos «Conciliación Kardex_Resumen / Resumen_Etapas / Resumen_Torres» (un registro por llave y medida). Las diferencias se registran tal como resultan.';
COMMENT ON COLUMN control_etl.esperado   IS 'Valor de la fuente (línea base u hoja resumen).';
COMMENT ON COLUMN control_etl.obtenido   IS 'Valor calculado sobre la constelación cargada.';
COMMENT ON COLUMN control_etl.diferencia IS 'obtenido − esperado.';
