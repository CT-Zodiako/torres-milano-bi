-- =====================================================================
--  Torres de Milano · Bodega de datos del almacén (2021–2024)
--  Modelo dimensional — constelación de hechos (PostgreSQL 18)
--
--  Script consolidado. Para no mantener dos copias del mismo DDL, este
--  archivo es una LISTA DE INCLUSIÓN (\ir) de los scripts numerados de
--  sql/, en el orden en que deben ejecutarse. Requiere psql:
--      psql -f DDL_modelo_dimensional_torres_milano.sql
--  (\ir resuelve las rutas respecto de este archivo, desde cualquier
--  carpeta). En pgAdmin, abrir y ejecutar los scripts de sql/ en orden.
--
--  Matriz bus (proceso × dimensión conformada o propia):
--
--  Proceso / hecho                 fecha material ubicación proveedor calidad causa acción estado
--  1 Abastecimiento  recepcion       X      X        X(alm.)     X       X      ·     ·      X
--  2 Consumo         consumo_obra    X      X        X           ·       X      ·     ·      ·
--  3 Mermas          baja            X      X        X           ·       X      X     ·      ·
--  4 Calidad prov.   mal_estado      X      X        X(alm.)     X       X      X     X      ·
--  5 Inventario      inv._mensual    X(mes) X        ·           ·       ·      ·     ·      ·
--  6 Impacto amb.    residuo_rcd     X      X        X           X(-1)   X      X     X(-1)  ·
--
--  (alm.) = almacén de la etapa; (mes) = último día del mes;
--  (-1) = miembro «No aplica» en las líneas que vienen de bajas;
--  acción = dim_accion_mal_estado; estado = dim_estado_recepcion.
--  La carga la hace el cuaderno 02_ETL_Torres_Milano.ipynb; las pruebas
--  de aceptación están en sql/99_pruebas.sql. Las vistas de consumo
--  (esquema mart, 05) no guardan datos: se pueden crear antes o después
--  de la carga. Las consultas que responden PN-01 a PN-05 están en
--  sql/06_consultas_analiticas.sql (no forman parte del DDL).
-- =====================================================================
\set ON_ERROR_STOP on

\ir sql/01_esquemas.sql
\ir sql/02_dimensiones.sql
\ir sql/03_hechos.sql
\ir sql/04_staging_control.sql
\ir sql/05_vistas_mart.sql
