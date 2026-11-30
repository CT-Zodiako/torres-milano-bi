-- =====================================================================
--  Torres de Milano · 03 · Tablas de hechos (esquema dw)
--
--  Constelación de 6 procesos de negocio (decisión D1):
--   1. Abastecimiento ........ fact_recepcion          (transaccional)
--   2. Consumo en obra ....... fact_consumo_obra       (transaccional)
--   3. Mermas ................ fact_baja               (transaccional)
--   4. Calidad de proveedores  fact_mal_estado         (transaccional)
--   5. Inventario ............ fact_inventario_mensual (snapshot periódico)
--   6. Impacto ambiental ..... fact_residuo_rcd        (hechos consolidados)
--
--  Convenciones del proyecto:
--   * Las tablas de hechos NO tienen llave primaria: el grano se controla
--     con un índice UNIQUE sobre la dimensión degenerada (o sobre las
--     llaves del snapshot). Es un control de carga, no una PK.
--   * Todas las FK son NOT NULL (se usa el miembro -1 cuando no aplica).
--   * Se indexa cada FK para las consultas del tablero.
-- =====================================================================

SET search_path TO dw;

-- ---------------------------------------------------------------------
-- 1. ABASTECIMIENTO · fact_recepcion
--    Grano: una línea de entrada al almacén (hoja Entradas, ENT-#####).
-- ---------------------------------------------------------------------
CREATE TABLE fact_recepcion (
    sk_fecha            INTEGER       NOT NULL REFERENCES dim_fecha (sk_fecha),
    sk_material         INTEGER       NOT NULL REFERENCES dim_material (sk_material),
    sk_ubicacion        INTEGER       NOT NULL REFERENCES dim_ubicacion (sk_ubicacion),
    sk_proveedor        INTEGER       NOT NULL REFERENCES dim_proveedor (sk_proveedor),
    sk_estado_recepcion INTEGER       NOT NULL REFERENCES dim_estado_recepcion (sk_estado_recepcion),
    sk_calidad          INTEGER       NOT NULL REFERENCES dim_calidad (sk_calidad),
    id_entrada          VARCHAR(12)   NOT NULL,        -- DD
    no_factura          VARCHAR(20)   NOT NULL,        -- DD
    cantidad            NUMERIC(12,2) NOT NULL CHECK (cantidad > 0),
    precio_unitario     NUMERIC(14,2) NOT NULL CHECK (precio_unitario > 0),
    valor_total         NUMERIC(16,2) NOT NULL CHECK (valor_total > 0)
);
CREATE UNIQUE INDEX ux_fact_recepcion_grano ON fact_recepcion (id_entrada);
CREATE INDEX ix_fact_recepcion_fecha     ON fact_recepcion (sk_fecha);
CREATE INDEX ix_fact_recepcion_material  ON fact_recepcion (sk_material);
CREATE INDEX ix_fact_recepcion_ubicacion ON fact_recepcion (sk_ubicacion);
CREATE INDEX ix_fact_recepcion_proveedor ON fact_recepcion (sk_proveedor);
CREATE INDEX ix_fact_recepcion_estado    ON fact_recepcion (sk_estado_recepcion);
CREATE INDEX ix_fact_recepcion_calidad   ON fact_recepcion (sk_calidad);
COMMENT ON TABLE  fact_recepcion IS 'Proceso Abastecimiento. Grano: una línea de entrada al almacén (hoja Entradas). 3.800 filas.';
COMMENT ON COLUMN fact_recepcion.sk_ubicacion    IS 'Almacén de la etapa que recibe el material.';
COMMENT ON COLUMN fact_recepcion.id_entrada      IS 'Dimensión degenerada: identificador ENT-##### de la fuente; garantiza el grano.';
COMMENT ON COLUMN fact_recepcion.no_factura      IS 'Dimensión degenerada: factura del proveedor.';
COMMENT ON COLUMN fact_recepcion.cantidad        IS 'Cantidad recibida en la unidad de medida del material (aditiva solo por material).';
COMMENT ON COLUMN fact_recepcion.precio_unitario IS 'Precio de compra por unidad (no aditivo).';
COMMENT ON COLUMN fact_recepcion.valor_total     IS 'Valor de la línea = cantidad × precio unitario (aditivo).';

-- ---------------------------------------------------------------------
-- 2. CONSUMO EN OBRA · fact_consumo_obra
--    Grano: una línea de salida del almacén hacia la obra (hoja Salidas,
--    SAL-######), con su etapa, torre/zona y piso de destino.
-- ---------------------------------------------------------------------
CREATE TABLE fact_consumo_obra (
    sk_fecha            INTEGER       NOT NULL REFERENCES dim_fecha (sk_fecha),
    sk_material         INTEGER       NOT NULL REFERENCES dim_material (sk_material),
    sk_ubicacion        INTEGER       NOT NULL REFERENCES dim_ubicacion (sk_ubicacion),
    sk_calidad          INTEGER       NOT NULL REFERENCES dim_calidad (sk_calidad),
    id_salida           VARCHAR(12)   NOT NULL,        -- DD
    cantidad            NUMERIC(12,2) NOT NULL CHECK (cantidad > 0),
    precio_unitario     NUMERIC(14,2) NOT NULL CHECK (precio_unitario > 0),
    valor_total         NUMERIC(16,2) NOT NULL CHECK (valor_total > 0)
);
CREATE UNIQUE INDEX ux_fact_consumo_obra_grano ON fact_consumo_obra (id_salida);
CREATE INDEX ix_fact_consumo_obra_fecha     ON fact_consumo_obra (sk_fecha);
CREATE INDEX ix_fact_consumo_obra_material  ON fact_consumo_obra (sk_material);
CREATE INDEX ix_fact_consumo_obra_ubicacion ON fact_consumo_obra (sk_ubicacion);
CREATE INDEX ix_fact_consumo_obra_calidad   ON fact_consumo_obra (sk_calidad);
COMMENT ON TABLE  fact_consumo_obra IS 'Proceso Consumo en obra. Grano: una línea de salida del almacén hacia la obra (hoja Salidas). 14.500 filas. Denominador del % de mermas.';
COMMENT ON COLUMN fact_consumo_obra.sk_ubicacion    IS 'Etapa, torre/zona y piso de destino del material.';
COMMENT ON COLUMN fact_consumo_obra.id_salida       IS 'Dimensión degenerada: identificador SAL-###### de la fuente; garantiza el grano.';
COMMENT ON COLUMN fact_consumo_obra.cantidad        IS 'Cantidad despachada (aditiva solo por material).';
COMMENT ON COLUMN fact_consumo_obra.precio_unitario IS 'Precio por unidad (no aditivo).';
COMMENT ON COLUMN fact_consumo_obra.valor_total     IS 'Valor de la línea = cantidad × precio unitario (aditivo).';

-- ---------------------------------------------------------------------
-- 3. MERMAS · fact_baja
--    Grano: una línea de baja de material (hoja Bajas, BAJ-#####).
-- ---------------------------------------------------------------------
CREATE TABLE fact_baja (
    sk_fecha            INTEGER       NOT NULL REFERENCES dim_fecha (sk_fecha),
    sk_material         INTEGER       NOT NULL REFERENCES dim_material (sk_material),
    sk_ubicacion        INTEGER       NOT NULL REFERENCES dim_ubicacion (sk_ubicacion),
    sk_causa            INTEGER       NOT NULL REFERENCES dim_causa (sk_causa),
    sk_calidad          INTEGER       NOT NULL REFERENCES dim_calidad (sk_calidad),
    id_baja             VARCHAR(12)   NOT NULL,        -- DD
    cantidad            NUMERIC(12,2) NOT NULL CHECK (cantidad > 0),
    precio_unitario     NUMERIC(14,2) NOT NULL CHECK (precio_unitario > 0),
    valor_total         NUMERIC(16,2) NOT NULL CHECK (valor_total > 0)
);
CREATE UNIQUE INDEX ux_fact_baja_grano ON fact_baja (id_baja);
CREATE INDEX ix_fact_baja_fecha     ON fact_baja (sk_fecha);
CREATE INDEX ix_fact_baja_material  ON fact_baja (sk_material);
CREATE INDEX ix_fact_baja_ubicacion ON fact_baja (sk_ubicacion);
CREATE INDEX ix_fact_baja_causa     ON fact_baja (sk_causa);
CREATE INDEX ix_fact_baja_calidad   ON fact_baja (sk_calidad);
COMMENT ON TABLE  fact_baja IS 'Proceso Mermas. Grano: una línea de baja de material (hoja Bajas). 1.000 filas. Incluye pérdidas y robos (costo), que no generan residuo físico.';
COMMENT ON COLUMN fact_baja.sk_ubicacion    IS 'Etapa y torre/zona de la baja; la fuente no registra el piso («Sin registro»).';
COMMENT ON COLUMN fact_baja.id_baja         IS 'Dimensión degenerada: identificador BAJ-##### de la fuente; garantiza el grano.';
COMMENT ON COLUMN fact_baja.cantidad        IS 'Cantidad dada de baja (aditiva solo por material).';
COMMENT ON COLUMN fact_baja.precio_unitario IS 'Precio por unidad (no aditivo).';
COMMENT ON COLUMN fact_baja.valor_total     IS 'Costo de la baja = cantidad × precio unitario (aditivo).';

-- ---------------------------------------------------------------------
-- 4. CALIDAD DE PROVEEDORES · fact_mal_estado
--    Grano: una línea de material recibido en mal estado (hoja Mal_Estado,
--    MAL-#####).
-- ---------------------------------------------------------------------
CREATE TABLE fact_mal_estado (
    sk_fecha             INTEGER       NOT NULL REFERENCES dim_fecha (sk_fecha),
    sk_material          INTEGER       NOT NULL REFERENCES dim_material (sk_material),
    sk_ubicacion         INTEGER       NOT NULL REFERENCES dim_ubicacion (sk_ubicacion),
    sk_proveedor         INTEGER       NOT NULL REFERENCES dim_proveedor (sk_proveedor),
    sk_causa             INTEGER       NOT NULL REFERENCES dim_causa (sk_causa),
    sk_accion_mal_estado INTEGER       NOT NULL REFERENCES dim_accion_mal_estado (sk_accion_mal_estado),
    sk_calidad           INTEGER       NOT NULL REFERENCES dim_calidad (sk_calidad),
    id_mal_estado        VARCHAR(12)   NOT NULL,       -- DD
    no_factura           VARCHAR(20)   NOT NULL,       -- DD
    cantidad             NUMERIC(12,2) NOT NULL CHECK (cantidad > 0),
    precio_unitario      NUMERIC(14,2) NOT NULL CHECK (precio_unitario > 0),
    valor_total          NUMERIC(16,2) NOT NULL CHECK (valor_total > 0)
);
CREATE UNIQUE INDEX ux_fact_mal_estado_grano ON fact_mal_estado (id_mal_estado);
CREATE INDEX ix_fact_mal_estado_fecha     ON fact_mal_estado (sk_fecha);
CREATE INDEX ix_fact_mal_estado_material  ON fact_mal_estado (sk_material);
CREATE INDEX ix_fact_mal_estado_ubicacion ON fact_mal_estado (sk_ubicacion);
CREATE INDEX ix_fact_mal_estado_proveedor ON fact_mal_estado (sk_proveedor);
CREATE INDEX ix_fact_mal_estado_causa     ON fact_mal_estado (sk_causa);
CREATE INDEX ix_fact_mal_estado_accion    ON fact_mal_estado (sk_accion_mal_estado);
CREATE INDEX ix_fact_mal_estado_calidad   ON fact_mal_estado (sk_calidad);
COMMENT ON TABLE  fact_mal_estado IS 'Proceso Calidad de proveedores. Grano: una línea de material recibido en mal estado (hoja Mal_Estado). 700 filas. Índice de mal estado = valor mal estado / valor de recepción (drill-across con fact_recepcion).';
COMMENT ON COLUMN fact_mal_estado.sk_ubicacion    IS 'Almacén de la etapa; la etapa se deriva de la fecha (ver dim_calidad.etapa_derivada).';
COMMENT ON COLUMN fact_mal_estado.id_mal_estado   IS 'Dimensión degenerada: identificador MAL-##### de la fuente; garantiza el grano.';
COMMENT ON COLUMN fact_mal_estado.no_factura      IS 'Dimensión degenerada: factura del proveedor (puede no existir en Entradas: flag_factura_no_trazable).';
COMMENT ON COLUMN fact_mal_estado.cantidad        IS 'Cantidad recibida en mal estado (aditiva solo por material).';
COMMENT ON COLUMN fact_mal_estado.precio_unitario IS 'Precio por unidad (no aditivo).';
COMMENT ON COLUMN fact_mal_estado.valor_total     IS 'Valor del material en mal estado (aditivo).';

-- ---------------------------------------------------------------------
-- 5. INVENTARIO · fact_inventario_mensual
--    Grano: un material × un mes (snapshot periódico al último día del
--    mes), desde el primer hasta el último mes con movimientos
--    (2021-07 a 2024-10), incluidos los meses sin movimientos.
--    Medidas de flujo (entradas, salidas, bajas) aditivas; saldos
--    SEMIADITIVOS: se suman entre materiales pero no entre meses
--    (para un periodo se toma el saldo del último mes).
--    La fuente no trae inventario inicial: el saldo es el acumulado de
--    los movimientos registrados desde 2021-07 (mismo criterio que
--    Kardex_Resumen.Saldo_Actual) y se marca saldo_inicial_no_registrado.
-- ---------------------------------------------------------------------
CREATE TABLE fact_inventario_mensual (
    sk_fecha                    INTEGER       NOT NULL REFERENCES dim_fecha (sk_fecha),
    sk_material                 INTEGER       NOT NULL REFERENCES dim_material (sk_material),
    saldo_inicial_cantidad      NUMERIC(14,2) NOT NULL,
    cantidad_entradas           NUMERIC(14,2) NOT NULL CHECK (cantidad_entradas >= 0),
    cantidad_salidas            NUMERIC(14,2) NOT NULL CHECK (cantidad_salidas >= 0),
    cantidad_bajas              NUMERIC(14,2) NOT NULL CHECK (cantidad_bajas >= 0),
    cantidad_mal_estado         NUMERIC(14,2) NOT NULL CHECK (cantidad_mal_estado >= 0),
    saldo_final_cantidad        NUMERIC(14,2) NOT NULL,
    valor_entradas              NUMERIC(18,2) NOT NULL CHECK (valor_entradas >= 0),
    valor_salidas               NUMERIC(18,2) NOT NULL CHECK (valor_salidas >= 0),
    valor_bajas                 NUMERIC(18,2) NOT NULL CHECK (valor_bajas >= 0),
    valor_saldo_final           NUMERIC(18,2) NOT NULL,
    mes_con_movimientos         BOOLEAN       NOT NULL,
    saldo_inicial_no_registrado BOOLEAN       NOT NULL,
    saldo_negativo              BOOLEAN       NOT NULL,
    bajo_stock_minimo           BOOLEAN       NOT NULL,
    CONSTRAINT ck_inventario_saldo CHECK (
        saldo_final_cantidad = saldo_inicial_cantidad + cantidad_entradas - cantidad_salidas - cantidad_bajas)
);
CREATE UNIQUE INDEX ux_fact_inventario_mensual_grano ON fact_inventario_mensual (sk_material, sk_fecha);
CREATE INDEX ix_fact_inventario_mensual_fecha ON fact_inventario_mensual (sk_fecha);
COMMENT ON TABLE  fact_inventario_mensual IS 'Proceso Inventario. Snapshot periódico: un material × un mes (corte al último día del mes, 2021-07 a 2024-10). 4.560 filas. Saldos semiaditivos. Conciliado contra Kardex_Resumen.';
COMMENT ON COLUMN fact_inventario_mensual.sk_fecha                    IS 'Último día del mes del snapshot.';
COMMENT ON COLUMN fact_inventario_mensual.saldo_inicial_cantidad      IS 'Saldo al inicio del mes (= saldo final del mes anterior; 0 en 2021-07 porque la fuente no trae saldo inicial). Semiaditivo.';
COMMENT ON COLUMN fact_inventario_mensual.cantidad_entradas           IS 'Cantidad recibida en el mes (aditiva).';
COMMENT ON COLUMN fact_inventario_mensual.cantidad_salidas            IS 'Cantidad despachada a obra en el mes (aditiva).';
COMMENT ON COLUMN fact_inventario_mensual.cantidad_bajas              IS 'Cantidad dada de baja en el mes (aditiva).';
COMMENT ON COLUMN fact_inventario_mensual.cantidad_mal_estado         IS 'Cantidad recibida en mal estado en el mes. Informativa: no modifica el saldo (mismo criterio que Kardex_Resumen).';
COMMENT ON COLUMN fact_inventario_mensual.saldo_final_cantidad        IS 'Saldo al cierre del mes = saldo inicial + entradas − salidas − bajas. Semiaditivo.';
COMMENT ON COLUMN fact_inventario_mensual.valor_entradas              IS 'Valor recibido en el mes (aditivo).';
COMMENT ON COLUMN fact_inventario_mensual.valor_salidas               IS 'Valor despachado en el mes (aditivo).';
COMMENT ON COLUMN fact_inventario_mensual.valor_bajas                 IS 'Costo de las bajas del mes (aditivo).';
COMMENT ON COLUMN fact_inventario_mensual.valor_saldo_final           IS 'Saldo final × precio de referencia del material. Semiaditivo.';
COMMENT ON COLUMN fact_inventario_mensual.mes_con_movimientos         IS 'Verdadero si el almacén registró algún movimiento del material en el mes.';
COMMENT ON COLUMN fact_inventario_mensual.saldo_inicial_no_registrado IS 'Verdadero: la fuente no trae inventario inicial; el saldo es el acumulado de movimientos desde 2021-07, no un conteo físico. No se inventa un saldo inicial.';
COMMENT ON COLUMN fact_inventario_mensual.saldo_negativo              IS 'Saldo final < 0: hubo más salidas y bajas que entradas registradas hasta ese mes (evidencia del saldo inicial faltante o de registros tardíos).';
COMMENT ON COLUMN fact_inventario_mensual.bajo_stock_minimo           IS 'Saldo final menor que el stock mínimo del material (equivale a Alerta_Stock = BAJO STOCK del Kardex).';

-- ---------------------------------------------------------------------
-- 6. IMPACTO AMBIENTAL · fact_residuo_rcd
--    Hechos consolidados. Grano: una línea de movimiento que genera
--    residuo físico: (a) cada baja, excepto pérdidas y robos, y (b) cada
--    línea de mal estado no recuperada (baja total o uso parcial
--    aceptado por obra). Peso = cantidad × dim_material.peso_kg_unidad.
-- ---------------------------------------------------------------------
CREATE TABLE fact_residuo_rcd (
    sk_fecha             INTEGER       NOT NULL REFERENCES dim_fecha (sk_fecha),
    sk_material          INTEGER       NOT NULL REFERENCES dim_material (sk_material),
    sk_ubicacion         INTEGER       NOT NULL REFERENCES dim_ubicacion (sk_ubicacion),
    sk_proveedor         INTEGER       NOT NULL REFERENCES dim_proveedor (sk_proveedor),
    sk_causa             INTEGER       NOT NULL REFERENCES dim_causa (sk_causa),
    sk_accion_mal_estado INTEGER       NOT NULL REFERENCES dim_accion_mal_estado (sk_accion_mal_estado),
    sk_calidad           INTEGER       NOT NULL REFERENCES dim_calidad (sk_calidad),
    id_movimiento_origen VARCHAR(12)   NOT NULL,       -- DD: BAJ-##### o MAL-#####
    cantidad             NUMERIC(12,2) NOT NULL CHECK (cantidad > 0),
    peso_kg              NUMERIC(14,3) NOT NULL CHECK (peso_kg >= 0),
    valor_total          NUMERIC(16,2) NOT NULL CHECK (valor_total > 0)
);
CREATE UNIQUE INDEX ux_fact_residuo_rcd_grano ON fact_residuo_rcd (id_movimiento_origen);
CREATE INDEX ix_fact_residuo_rcd_fecha     ON fact_residuo_rcd (sk_fecha);
CREATE INDEX ix_fact_residuo_rcd_material  ON fact_residuo_rcd (sk_material);
CREATE INDEX ix_fact_residuo_rcd_ubicacion ON fact_residuo_rcd (sk_ubicacion);
CREATE INDEX ix_fact_residuo_rcd_proveedor ON fact_residuo_rcd (sk_proveedor);
CREATE INDEX ix_fact_residuo_rcd_causa     ON fact_residuo_rcd (sk_causa);
CREATE INDEX ix_fact_residuo_rcd_accion    ON fact_residuo_rcd (sk_accion_mal_estado);
CREATE INDEX ix_fact_residuo_rcd_calidad   ON fact_residuo_rcd (sk_calidad);
COMMENT ON TABLE  fact_residuo_rcd IS 'Proceso Impacto ambiental (hechos consolidados de bajas y mal estado). Grano: una línea que genera residuo físico: bajas sin pérdidas ni robos + mal estado no recuperado. 927 filas. Toneladas RCD = suma(peso_kg) / 1000.';
COMMENT ON COLUMN fact_residuo_rcd.sk_proveedor         IS 'Proveedor del material en mal estado; -1 (No aplica) en residuos que vienen de bajas.';
COMMENT ON COLUMN fact_residuo_rcd.sk_causa             IS 'Motivo de la baja o del mal estado; dim_causa.clase_causa indica el proceso de origen.';
COMMENT ON COLUMN fact_residuo_rcd.sk_accion_mal_estado IS 'Acción tomada con el material en mal estado; -1 (No aplica) en residuos que vienen de bajas.';
COMMENT ON COLUMN fact_residuo_rcd.id_movimiento_origen IS 'Dimensión degenerada: identificador de la línea de origen (BAJ-##### o MAL-#####); garantiza el grano.';
COMMENT ON COLUMN fact_residuo_rcd.cantidad             IS 'Cantidad de material que se vuelve residuo (aditiva solo por material).';
COMMENT ON COLUMN fact_residuo_rcd.peso_kg              IS 'Peso estimado del residuo = cantidad × peso_kg_unidad (valor de referencia aproximado). Aditivo.';
COMMENT ON COLUMN fact_residuo_rcd.valor_total          IS 'Valor del material que se vuelve residuo (aditivo).';
