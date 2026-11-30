-- =====================================================================
--  Torres de Milano · 02 · Dimensiones (esquema dw)
--
--  Reglas de diseño (Kimball):
--   * Cada dimensión tiene una llave sustituta (sk_*) entera y sin
--     significado de negocio, más su llave natural (NK) cuando existe.
--   * dim_fecha usa una llave "inteligente" AAAAMMDD.
--   * Dimensiones conformadas (las comparten varios procesos):
--     dim_fecha, dim_material, dim_ubicacion, dim_proveedor, dim_calidad
--     y dim_causa (bajas, mal estado y residuos).
--   * Dimensiones propias de un proceso: dim_estado_recepcion (recepción)
--     y dim_accion_mal_estado (mal estado y residuos).
--   * Miembro -1 «No aplica» / «No identificado» donde una llave puede
--     faltar (material, ubicación, proveedor, acción sobre mal estado),
--     de modo que ninguna FK de un hecho queda en NULL.
--   * No se cargan nombres de personas (Ley 1581 de 2012).
-- =====================================================================

SET search_path TO dw;

-- ---------------------------------------------------------------------
-- DIMENSIÓN FECHA (calendario continuo 2021-01-01 a 2024-12-31)
-- ---------------------------------------------------------------------
CREATE TABLE dim_fecha (
    sk_fecha            INTEGER      PRIMARY KEY,      -- AAAAMMDD
    fecha               DATE         NOT NULL UNIQUE,
    anio                SMALLINT     NOT NULL,
    semestre            SMALLINT     NOT NULL CHECK (semestre BETWEEN 1 AND 2),
    trimestre           SMALLINT     NOT NULL CHECK (trimestre BETWEEN 1 AND 4),
    mes_num             SMALLINT     NOT NULL CHECK (mes_num BETWEEN 1 AND 12),
    mes_nombre          VARCHAR(12)  NOT NULL,
    anio_mes            CHAR(7)      NOT NULL,         -- '2021-07'
    semana_iso          SMALLINT     NOT NULL,
    dia_mes             SMALLINT     NOT NULL,
    dia_semana_num      SMALLINT     NOT NULL CHECK (dia_semana_num BETWEEN 1 AND 7),  -- 1 = lunes
    dia_semana          VARCHAR(10)  NOT NULL,
    es_fin_de_semana    BOOLEAN      NOT NULL,
    es_fin_de_mes       BOOLEAN      NOT NULL          -- fecha de corte del inventario mensual
);
COMMENT ON TABLE  dim_fecha IS 'Dimensión conformada de fecha: un registro por día de 2021 a 2024. La usan los 6 procesos; el inventario mensual usa el último día de cada mes.';
COMMENT ON COLUMN dim_fecha.sk_fecha         IS 'Llave inteligente AAAAMMDD.';
COMMENT ON COLUMN dim_fecha.anio_mes         IS 'Año y mes en formato AAAA-MM.';
COMMENT ON COLUMN dim_fecha.dia_semana_num   IS 'Día de la semana ISO: 1 = lunes … 7 = domingo.';
COMMENT ON COLUMN dim_fecha.es_fin_de_mes    IS 'Verdadero en el último día del mes (fecha de corte del snapshot de inventario).';

-- ---------------------------------------------------------------------
-- DIMENSIÓN MATERIAL (hoja Materiales + atributos ambientales del ETL)
-- ---------------------------------------------------------------------
CREATE TABLE dim_material (
    sk_material           INTEGER       PRIMARY KEY,
    codigo_material       VARCHAR(10)   NOT NULL UNIQUE,  -- NK
    nombre_material       VARCHAR(80)   NOT NULL,
    categoria             VARCHAR(40)   NOT NULL,
    unidad_medida         VARCHAR(10)   NOT NULL,
    es_perecedero         BOOLEAN       NOT NULL,
    precio_referencia     NUMERIC(14,2) CHECK (precio_referencia > 0),
    proveedor_principal   VARCHAR(40),
    stock_minimo          INTEGER       CHECK (stock_minimo >= 0),
    stock_maximo          INTEGER       CHECK (stock_maximo >= stock_minimo),
    peso_kg_unidad        NUMERIC(10,3) NOT NULL CHECK (peso_kg_unidad >= 0),
    fuente_peso           VARCHAR(90)   NOT NULL,
    categoria_residuo_rcd VARCHAR(45)   NOT NULL
);
COMMENT ON TABLE  dim_material IS 'Dimensión conformada de material (hoja Materiales). Incluye el peso por unidad y la categoría de residuo RCD que usa el proceso de impacto ambiental. Miembro -1 = No identificado.';
COMMENT ON COLUMN dim_material.codigo_material       IS 'Llave natural (MAT-0001 … MAT-0114).';
COMMENT ON COLUMN dim_material.es_perecedero         IS 'Material que puede vencerse (cementantes, pegantes, pinturas, selladores, concreto); lo deriva el ETL.';
COMMENT ON COLUMN dim_material.precio_referencia     IS 'Precio unitario de la hoja Materiales (pesos colombianos).';
COMMENT ON COLUMN dim_material.peso_kg_unidad        IS 'Kilogramos por unidad de medida. Valor de referencia aproximado (ficha técnica típica): validar con el almacenista.';
COMMENT ON COLUMN dim_material.fuente_peso           IS 'Origen del peso por unidad.';
COMMENT ON COLUMN dim_material.categoria_residuo_rcd IS 'Clase de residuo de construcción y demolición según el Anexo I de la Resolución 0472 de 2017 (asignación de referencia por material).';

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
COMMENT ON TABLE  dim_ubicacion IS 'Dimensión conformada de ubicación con jerarquía etapa > torre/zona > piso. Recepción y mal estado ocurren en el «Almacén» de cada etapa. Miembro -1 = No aplica.';
COMMENT ON COLUMN dim_ubicacion.alcance_etapa IS 'Descripción del alcance de la etapa (hoja Etapas).';
COMMENT ON COLUMN dim_ubicacion.piso          IS '«Sin registro» cuando la fuente no captura el piso (bajas en torres); «No aplica» en zona común y almacén.';
COMMENT ON COLUMN dim_ubicacion.piso_orden    IS 'Número de piso para ordenar; 0 cuando no hay piso.';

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
COMMENT ON TABLE  dim_proveedor IS 'Dimensión conformada de proveedor (hoja Proveedores). La usan recepción, mal estado y residuos. Miembro -1 = No aplica (residuos que vienen de bajas).';
COMMENT ON COLUMN dim_proveedor.nombre_proveedor IS 'Llave natural (razón social).';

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
    nivel_confianza             VARCHAR(10) NOT NULL CHECK (nivel_confianza IN ('Alta', 'Media')),
    CONSTRAINT uq_calidad UNIQUE (flag_cantidad_atipica, flag_motivo_inconsistente,
                                  flag_factura_duplicada, flag_factura_no_trazable, etapa_derivada)
);
COMMENT ON TABLE  dim_calidad IS 'Dimensión conformada de auditoría de calidad: las 32 combinaciones de banderas que marca el ETL. Ningún registro se excluye: los problemas se marcan aquí.';
COMMENT ON COLUMN dim_calidad.flag_cantidad_atipica     IS 'R18: |z robusto| > 3,5 por material y proceso.';
COMMENT ON COLUMN dim_calidad.flag_motivo_inconsistente IS 'R17: vencimiento en material no perecedero.';
COMMENT ON COLUMN dim_calidad.flag_factura_duplicada    IS 'R14: misma factura y proveedor en fechas distintas.';
COMMENT ON COLUMN dim_calidad.flag_factura_no_trazable  IS 'R14: factura de mal estado que no aparece en Entradas para ese proveedor.';
COMMENT ON COLUMN dim_calidad.etapa_derivada            IS 'R15: etapa completada a partir de la fecha (Mal_Estado no trae etapa).';
COMMENT ON COLUMN dim_calidad.nivel_confianza           IS 'Media si hay alguna bandera de problema (la etapa derivada no baja la confianza); Alta en otro caso.';

-- ---------------------------------------------------------------------
-- DIMENSIÓN CAUSA (motivos de baja y de mal estado)
-- ---------------------------------------------------------------------
CREATE TABLE dim_causa (
    sk_causa              INTEGER      PRIMARY KEY,
    clase_causa           VARCHAR(12)  NOT NULL CHECK (clase_causa IN ('Baja', 'Mal estado')),
    motivo_detalle        VARCHAR(70)  NOT NULL,
    causa_agrupada        VARCHAR(40)  NOT NULL,
    origen_causa          VARCHAR(20)  NOT NULL,       -- Obra / Almacén / Proveedor
    genera_residuo_fisico BOOLEAN      NOT NULL,
    CONSTRAINT uq_causa UNIQUE (clase_causa, motivo_detalle)
);
COMMENT ON TABLE  dim_causa IS 'Dimensión conformada de causa: motivos de baja (hoja Bajas) y de mal estado (hoja Mal_Estado) con su agrupación y origen. La comparten bajas, mal estado y residuos.';
COMMENT ON COLUMN dim_causa.clase_causa           IS 'Proceso del que proviene el motivo: Baja o Mal estado.';
COMMENT ON COLUMN dim_causa.motivo_detalle        IS 'Motivo tal como lo registra la fuente.';
COMMENT ON COLUMN dim_causa.causa_agrupada        IS 'Agrupación de motivos para el análisis de Pareto.';
COMMENT ON COLUMN dim_causa.origen_causa          IS 'Dónde se origina la causa: Obra, Almacén o Proveedor.';
COMMENT ON COLUMN dim_causa.genera_residuo_fisico IS 'Falso en pérdidas y robos (causa «Control y seguridad»): el material no queda como residuo en obra.';

-- ---------------------------------------------------------------------
-- DIMENSIÓN ACCIÓN SOBRE MATERIAL EN MAL ESTADO
-- ---------------------------------------------------------------------
CREATE TABLE dim_accion_mal_estado (
    sk_accion_mal_estado INTEGER      PRIMARY KEY,
    accion_tomada        VARCHAR(40)  NOT NULL UNIQUE,
    recupera_costo       BOOLEAN      NOT NULL,
    es_desperdicio       BOOLEAN      NOT NULL
);
COMMENT ON TABLE  dim_accion_mal_estado IS 'Acción tomada con el material recibido en mal estado. La usan mal estado y residuos. Miembro -1 = No aplica (residuos que vienen de bajas).';
COMMENT ON COLUMN dim_accion_mal_estado.recupera_costo IS 'Devolución, reposición o descuento del proveedor.';
COMMENT ON COLUMN dim_accion_mal_estado.es_desperdicio IS 'Baja total o uso parcial aceptado por obra: el material no se recupera y se vuelve residuo.';

-- ---------------------------------------------------------------------
-- DIMENSIÓN ESTADO DE RECEPCIÓN
-- ---------------------------------------------------------------------
CREATE TABLE dim_estado_recepcion (
    sk_estado_recepcion INTEGER      PRIMARY KEY,
    estado_recepcion    VARCHAR(20)  NOT NULL UNIQUE
);
COMMENT ON TABLE  dim_estado_recepcion IS 'Estado con el que el almacén recibe una entrada (Bueno / Con observaciones). Propia del proceso de recepción.';
