-- =====================================================================
--  Torres de Milano · Bodega de datos del almacén (2021–2024)
--  Modelo dimensional corregido — esquema estrella (PostgreSQL)
--
--  Reglas de diseño (Kimball):
--   * Cada dimensión tiene una llave sustituta (sk_*) entera y sin
--     significado de negocio, más su llave natural (NK) cuando existe.
--   * dim_fecha usa una llave "inteligente" AAAAMMDD (práctica aceptada
--     por Kimball para la dimensión fecha).
--   * Material, ubicación y proveedor tienen el miembro -1 «No aplica»,
--     de modo que ninguna FK de la tabla de hechos queda en NULL.
--   * La tabla de hechos NO tiene llave primaria. Su grano (una línea
--     de movimiento del almacén) lo garantiza la dimensión degenerada
--     id_movimiento, controlada con un índice UNIQUE (control de carga,
--     no PK).
--   * No se cargan nombres de personas (Ley 1581 de 2012).
-- =====================================================================

CREATE SCHEMA IF NOT EXISTS dw;
SET search_path TO dw;

-- ---------------------------------------------------------------------
-- DIMENSIÓN FECHA (calendario continuo 2021-01-01 a 2024-12-31)
-- ---------------------------------------------------------------------
CREATE TABLE dim_fecha (
    sk_fecha            INTEGER      PRIMARY KEY,      -- AAAAMMDD
    fecha               DATE         NOT NULL UNIQUE,
    anio                SMALLINT     NOT NULL,
    semestre            SMALLINT     NOT NULL,
    trimestre           SMALLINT     NOT NULL,
    mes_num             SMALLINT     NOT NULL,
    mes_nombre          VARCHAR(12)  NOT NULL,
    anio_mes            CHAR(7)      NOT NULL,         -- '2021-07'
    semana_iso          SMALLINT     NOT NULL,
    dia_mes             SMALLINT     NOT NULL,
    dia_semana_num      SMALLINT     NOT NULL,         -- 1 = lunes
    dia_semana          VARCHAR(10)  NOT NULL,
    es_fin_de_semana    BOOLEAN      NOT NULL
);

-- ---------------------------------------------------------------------
-- DIMENSIÓN MATERIAL (hoja Materiales)
-- ---------------------------------------------------------------------
CREATE TABLE dim_material (
    sk_material         INTEGER      PRIMARY KEY,
    codigo_material     VARCHAR(10)  NOT NULL UNIQUE,  -- NK
    nombre_material     VARCHAR(80)  NOT NULL,
    categoria           VARCHAR(40)  NOT NULL,
    unidad_medida       VARCHAR(10)  NOT NULL,
    es_perecedero       BOOLEAN      NOT NULL,
    precio_referencia   NUMERIC(14,2),
    proveedor_principal VARCHAR(40),
    stock_minimo        INTEGER,
    stock_maximo        INTEGER
);

-- ---------------------------------------------------------------------
-- DIMENSIÓN UBICACIÓN  (jerarquía: etapa > torre/zona > piso)
-- ---------------------------------------------------------------------
CREATE TABLE dim_ubicacion (
    sk_ubicacion        INTEGER      PRIMARY KEY,
    etapa_constructiva  VARCHAR(12)  NOT NULL,         -- Etapa 1..3
    alcance_etapa       VARCHAR(150),
    tipo_ubicacion      VARCHAR(15)  NOT NULL,         -- Torre / Zona común / Almacén
    torre_zona          VARCHAR(20)  NOT NULL,         -- Torre A..E, Zona común, Almacén
    piso                VARCHAR(15)  NOT NULL,         -- Piso 01..10, No aplica, Sin registro
    piso_orden          SMALLINT     NOT NULL,         -- para ordenar (0 = sin piso)
    CONSTRAINT uq_ubicacion UNIQUE (etapa_constructiva, torre_zona, piso)
);

-- ---------------------------------------------------------------------
-- DIMENSIÓN PROVEEDOR (hoja Proveedores)
-- ---------------------------------------------------------------------
CREATE TABLE dim_proveedor (
    sk_proveedor        INTEGER      PRIMARY KEY,
    nombre_proveedor    VARCHAR(40)  NOT NULL UNIQUE,  -- NK
    categoria_principal VARCHAR(60),
    tipo_proveedor      VARCHAR(40),
    ciudad              VARCHAR(30)
);

-- ---------------------------------------------------------------------
-- DIMENSIÓN TIPO DE MOVIMIENTO (dimensión "junk": clase + motivo + acción)
-- ---------------------------------------------------------------------
CREATE TABLE dim_tipo_movimiento (
    sk_tipo_movimiento  INTEGER      PRIMARY KEY,
    clase               VARCHAR(12)  NOT NULL,         -- Entrada / Salida / Baja / Mal estado
    motivo_detalle      VARCHAR(70)  NOT NULL,
    causa_agrupada      VARCHAR(40)  NOT NULL,
    origen_causa        VARCHAR(20)  NOT NULL,         -- Obra / Almacén / Proveedor / No aplica
    accion_tomada       VARCHAR(40)  NOT NULL,
    estado_recepcion    VARCHAR(20)  NOT NULL,
    efecto_inventario   SMALLINT     NOT NULL,         -- +1 entra, -1 sale, 0 sin efecto en saldo
    es_desperdicio      BOOLEAN      NOT NULL,
    recupera_costo      BOOLEAN      NOT NULL,
    CONSTRAINT uq_tipo_mov UNIQUE (clase, motivo_detalle, accion_tomada, estado_recepcion)
);

-- ---------------------------------------------------------------------
-- DIMENSIÓN DE CALIDAD / AUDITORÍA (Kimball, "audit dimension")
-- ---------------------------------------------------------------------
CREATE TABLE dim_calidad (
    sk_calidad                  INTEGER     PRIMARY KEY,
    flag_cantidad_atipica       BOOLEAN     NOT NULL,
    flag_motivo_inconsistente   BOOLEAN     NOT NULL,
    flag_factura_duplicada      BOOLEAN     NOT NULL,
    flag_factura_no_trazable    BOOLEAN     NOT NULL,
    etapa_derivada              BOOLEAN     NOT NULL,
    nivel_confianza             VARCHAR(10) NOT NULL,  -- Alta / Media
    CONSTRAINT uq_calidad UNIQUE (flag_cantidad_atipica, flag_motivo_inconsistente,
                                  flag_factura_duplicada, flag_factura_no_trazable, etapa_derivada)
);

-- ---------------------------------------------------------------------
-- TABLA DE HECHOS (grano: una línea de movimiento del almacén)
--   * SIN llave primaria.
--   * Todas las FK son NOT NULL (se usa el miembro -1 cuando no aplica).
-- ---------------------------------------------------------------------
CREATE TABLE fact_movimiento_almacen (
    sk_fecha            INTEGER       NOT NULL REFERENCES dim_fecha (sk_fecha),
    sk_material         INTEGER       NOT NULL REFERENCES dim_material (sk_material),
    sk_ubicacion        INTEGER       NOT NULL REFERENCES dim_ubicacion (sk_ubicacion),
    sk_proveedor        INTEGER       NOT NULL REFERENCES dim_proveedor (sk_proveedor),
    sk_tipo_movimiento  INTEGER       NOT NULL REFERENCES dim_tipo_movimiento (sk_tipo_movimiento),
    sk_calidad          INTEGER       NOT NULL REFERENCES dim_calidad (sk_calidad),
    id_movimiento       VARCHAR(12)   NOT NULL,        -- DD: ENT-/SAL-/BAJ-/MAL-
    no_factura          VARCHAR(20)   NOT NULL,        -- DD: 'No aplica' en salidas y bajas
    cantidad            NUMERIC(12,2) NOT NULL CHECK (cantidad > 0),
    precio_unitario     NUMERIC(14,2) NOT NULL CHECK (precio_unitario > 0),  -- no aditiva
    valor_total         NUMERIC(16,2) NOT NULL CHECK (valor_total > 0)
);

-- Control del grano (no es PK): impide cargar dos veces la misma línea.
CREATE UNIQUE INDEX ux_fact_id_movimiento ON fact_movimiento_almacen (id_movimiento);

-- Índices para las consultas del tablero
CREATE INDEX ix_fact_fecha     ON fact_movimiento_almacen (sk_fecha);
CREATE INDEX ix_fact_material  ON fact_movimiento_almacen (sk_material);
CREATE INDEX ix_fact_ubicacion ON fact_movimiento_almacen (sk_ubicacion);
CREATE INDEX ix_fact_proveedor ON fact_movimiento_almacen (sk_proveedor);
CREATE INDEX ix_fact_tipo      ON fact_movimiento_almacen (sk_tipo_movimiento);

-- ---------------------------------------------------------------------
-- Carga: los CSV que genera el notebook ETL se cargan en este orden
-- (dimensiones primero, hechos al final). Ejemplo con psql:
--   \copy dw.dim_fecha               FROM 'dim_fecha.csv'               CSV HEADER
--   \copy dw.dim_material            FROM 'dim_material.csv'            CSV HEADER
--   \copy dw.dim_ubicacion           FROM 'dim_ubicacion.csv'           CSV HEADER
--   \copy dw.dim_proveedor           FROM 'dim_proveedor.csv'           CSV HEADER
--   \copy dw.dim_tipo_movimiento     FROM 'dim_tipo_movimiento.csv'     CSV HEADER
--   \copy dw.dim_calidad             FROM 'dim_calidad.csv'             CSV HEADER
--   \copy dw.fact_movimiento_almacen FROM 'fact_movimiento_almacen.csv' CSV HEADER
-- ---------------------------------------------------------------------
