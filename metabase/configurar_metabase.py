#!/usr/bin/env python3
"""Configura el tablero de Torres de Milano en Metabase (idempotente).

Por la API REST de Metabase:
  1. Configuración inicial con el administrador de demostración (si aún no existe).
  2. Formato de números en estilo español (miles con punto, decimales con coma).
  3. Conexión a PostgreSQL (host `postgres`, puerto interno 5432) con el rol de solo
     lectura `torres_lectura` (metabase/rol_lectura_metabase.sql) y sincronización de
     los esquemas dw, stg y mart.
  4. Colección «Torres de Milano» con preguntas SQL nativas (sobre dw, stg y mart)
     y los tableros equivalentes a las páginas del tablero de Power BI, con filtros
     de tablero conectados a las preguntas (filtros de campo) y clics de detalle.
  5. Página de inicio de Metabase = tablero «Resumen ejecutivo» (en lugar de los
     ejemplos de fábrica).

Se puede ejecutar cuantas veces se quiera: las preguntas y los tableros se buscan
por nombre dentro de la colección y se actualizan en lugar de duplicarse.

    python3 -I metabase/configurar_metabase.py

Antes de empezar espera a que Metabase responda en /api/health (como máximo
180 s); si no responde, termina con un mensaje claro y código 1.

Solo usa la biblioteca estándar. Variables opcionales: TM_MB_URL (por defecto
http://127.0.0.1:${TM_MB_PUERTO:-3000}), TM_MB_EMAIL, TM_MB_PASSWORD. Las credenciales
son valores de demostración local (ver postgres/README.md), no secretos.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.request
import uuid

URL = os.environ.get('TM_MB_URL', f"http://127.0.0.1:{os.environ.get('TM_MB_PUERTO', '3000')}").rstrip('/')
EMAIL = os.environ.get('TM_MB_EMAIL', 'admin@torresmilano.com')
CLAVE = os.environ.get('TM_MB_PASSWORD', 'torres2024')
NOMBRE_BD = 'Torres de Milano (PostgreSQL 18)'
ROL_LECTURA, CLAVE_LECTURA = 'torres_lectura', 'lectura2024'   # demostración local (rol_lectura_metabase.sql)
COLECCION = 'Torres de Milano'
TIEMPO = 60
ESPERA_ARRANQUE = 180   # segundos máximos esperando a que Metabase esté listo

SESION = None


class ErrorApi(Exception):
    def __init__(self, mensaje, codigo=None, cuerpo=''):
        super().__init__(mensaje)
        self.codigo, self.cuerpo = codigo, cuerpo


def api(metodo, ruta, cuerpo=None, sesion=True, tiempo=TIEMPO):
    datos = None if cuerpo is None else json.dumps(cuerpo).encode()
    req = urllib.request.Request(URL + ruta, data=datos, method=metodo)
    req.add_header('Content-Type', 'application/json')
    if sesion and SESION:
        req.add_header('X-Metabase-Session', SESION)
    try:
        with urllib.request.urlopen(req, timeout=tiempo) as r:
            texto = r.read().decode()
    except urllib.error.HTTPError as e:
        cuerpo_error = e.read().decode()
        raise ErrorApi(f'{metodo} {ruta} → HTTP {e.code}: {cuerpo_error[:600]}', e.code, cuerpo_error) from None
    except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
        motivo = getattr(e, 'reason', e)
        raise ErrorApi(f'{metodo} {ruta} → Metabase no responde en {URL} ({motivo}). '
                       '¿Está arriba? (cd postgres && docker compose up -d metabase; '
                       'si usa otro puerto, defina TM_MB_PUERTO o TM_MB_URL)') from None
    return json.loads(texto) if texto else None


def esperar_metabase():
    """GET /api/health hasta {"status": "ok"}. Tiempo total ≤ ESPERA_ARRANQUE segundos: cada sondeo
    y cada pausa se recortan al tiempo que queda."""
    limite, ultimo = time.monotonic() + ESPERA_ARRANQUE, None
    while (restante := limite - time.monotonic()) > 0.5:
        try:
            if (api('GET', '/api/health', sesion=False, tiempo=min(TIEMPO, restante)) or {}).get('status') == 'ok':
                paso(f'Metabase listo en {URL}')
                return
            ultimo = 'arrancando'
        except ErrorApi as e:
            ultimo = str(e)
        time.sleep(max(0.0, min(3.0, limite - time.monotonic())))
    raise ErrorApi(f'Metabase no estuvo listo en {ESPERA_ARRANQUE} s. Último estado: {ultimo}')


def paso(texto):
    print(f'· {texto}', flush=True)


# ---------------------------------------------------------------------------
# 1. Configuración inicial y sesión
# ---------------------------------------------------------------------------
def iniciar_sesion():
    global SESION
    props = api('GET', '/api/session/properties', sesion=False)
    if not props.get('has-user-setup'):
        paso('configuración inicial: administrador de demostración')
        r = api('POST', '/api/setup', {
            'token': props['setup-token'],
            'user': {'email': EMAIL, 'password': CLAVE, 'password_confirm': CLAVE,
                     'first_name': 'Admin', 'last_name': 'Torres de Milano',
                     'site_name': 'Torres de Milano'},
            'prefs': {'site_name': 'Torres de Milano', 'site_locale': 'es', 'allow_tracking': False},
        }, sesion=False)
        SESION = r['id']
    else:
        SESION = api('POST', '/api/session', {'username': EMAIL, 'password': CLAVE}, sesion=False)['id']
    paso(f"sesión iniciada en Metabase {props['version']['tag']}")


def ajustes():
    paso('formato regional: es, miles «.», decimales «,»')
    for clave, valor in [
        ('site-locale', 'es'),
        ('custom-formatting', {'type/Number': {'number_separators': ',.'}}),
    ]:
        try:
            api('PUT', f'/api/setting/{clave}', {'value': valor})
        except ErrorApi as e:
            print(f'  (aviso) no se pudo fijar {clave}: {e}')


# ---------------------------------------------------------------------------
# 2. Base de datos y sincronización
# ---------------------------------------------------------------------------
def base_datos():
    existentes = api('GET', '/api/database')
    existentes = existentes.get('data', existentes)
    bd = [d for d in existentes if d['name'] == NOMBRE_BD]
    detalles = {'host': 'postgres', 'port': 5432, 'dbname': 'torres_milano', 'user': ROL_LECTURA,
                'password': CLAVE_LECTURA, 'ssl': False, 'tunnel-enabled': False,
                'schema-filters-type': 'inclusion', 'schema-filters-patterns': 'dw,stg,mart'}
    try:
        if bd:
            did = bd[0]['id']
            paso(f'base de datos ya registrada (id {did}); conexión con el rol {ROL_LECTURA} y nueva sincronización')
            api('PUT', f'/api/database/{did}', {'details': detalles})
        else:
            paso(f'registrando PostgreSQL (postgres:5432, base torres_milano, rol {ROL_LECTURA})')
            did = api('POST', '/api/database', {'engine': 'postgres', 'name': NOMBRE_BD, 'details': detalles,
                                                 'is_full_sync': True, 'is_on_demand': False})['id']
    except ErrorApi as e:
        if not falla_de_conexion(e):
            raise
        raise ErrorApi(f'{e}\nMetabase no pudo conectarse a PostgreSQL con {ROL_LECTURA}. ¿Se creó el rol? (desde postgres/: '
                       'docker compose exec -T postgres psql -U torres -d torres_milano '
                       '-f /proyecto/metabase/rol_lectura_metabase.sql)', e.codigo, e.cuerpo) from None
    api('POST', f'/api/database/{did}/sync_schema')
    necesarios = {('dw', 'dim_fecha'), ('dw', 'fact_baja'), ('stg', 'control_etl'),
                  ('mart', 'v_conciliacion_resumen'), ('mart', 'v_pn02_mermas_ubicacion')}
    limite = time.time() + 180
    while True:
        meta = api('GET', f'/api/database/{did}/metadata')
        tablas = {(t['schema'], t['name']): t for t in meta['tables']}
        if necesarios <= set(tablas) and all(tablas[k]['fields'] for k in necesarios):
            break
        if time.time() > limite:
            raise ErrorApi('la sincronización no terminó en 180 s')
        time.sleep(3)
    paso(f'sincronizadas {len(tablas)} tablas y vistas (dw, stg, mart)')
    return did, tablas


def falla_de_conexion(e):
    """True si Metabase rechazó los datos de conexión (validación: HTTP 400 con "message" y, si trae
    "errors", solo sobre campos de la conexión). Otros errores (404, 500, red, parámetros) no."""
    if e.codigo != 400:
        return False
    try:
        cuerpo = json.loads(e.cuerpo)
    except ValueError:
        return False
    if not isinstance(cuerpo, dict) or 'message' not in cuerpo or 'specific-errors' in cuerpo:
        return False
    errores = cuerpo.get('errors') or {}
    return isinstance(errores, dict) and set(errores) <= {'host', 'port', 'dbname', 'user', 'password', 'ssl'}


def campos_filtro(tablas):
    """Id de los campos que usan los filtros de tablero y valores para las listas."""
    ubic = {
        'etapa': ('dw', 'dim_ubicacion', 'etapa_constructiva'),
        'torre': ('dw', 'dim_ubicacion', 'torre_zona'),
        'categoria': ('dw', 'dim_material', 'categoria'),
        'material': ('dw', 'dim_material', 'nombre_material'),
        'proveedor': ('dw', 'dim_proveedor', 'nombre_proveedor'),
        'v_etapa': ('mart', 'v_pn02_mermas_ubicacion', 'etapa_constructiva'),
        'v_torre': ('mart', 'v_pn02_mermas_ubicacion', 'torre_zona'),
    }
    ids = {}
    for tag, (esq, tabla, col) in ubic.items():
        campo = [f for f in tablas[(esq, tabla)]['fields'] if f['name'] == col][0]
        ids[tag] = campo['id']
        if campo.get('has_field_values') != 'list':
            api('PUT', f"/api/field/{campo['id']}", {'has_field_values': 'list'})
        api('POST', f"/api/field/{campo['id']}/rescan_values")
    return ids


def consulta(db, sql):
    r = api('POST', '/api/dataset', {'database': db, 'type': 'native', 'native': {'query': sql}})
    if r.get('error'):
        raise ErrorApi(r['error'])
    return [f[0] for f in r['data']['rows']]


# ---------------------------------------------------------------------------
# 3. SQL de las preguntas
# ---------------------------------------------------------------------------
# Filtros de campo: Metabase reemplaza {{etapa}} por "dw"."dim_ubicacion"."etapa_constructiva" = …
# (o por 1 = 1 si el filtro está vacío). Por eso las dimensiones se unen SIN alias.
# El año es una variable de texto (la lista muestra «2024» y no «2.024»): cláusula opcional [[…]].
FILTRO_SQL = {'anio': 'TRUE [[AND dw.dim_fecha.anio = CAST({{anio}} AS integer)]]'}
TAG_DIM = {'anio': 'fecha', 'etapa': 'ubicacion', 'torre': 'ubicacion', 'categoria': 'material',
           'material': 'material', 'proveedor': 'proveedor'}
DIMS_HECHO = {
    'fact_recepcion': {'fecha', 'ubicacion', 'material', 'proveedor'},
    'fact_consumo_obra': {'fecha', 'ubicacion', 'material'},
    'fact_baja': {'fecha', 'ubicacion', 'material'},
    'fact_mal_estado': {'fecha', 'ubicacion', 'material', 'proveedor'},
    'fact_residuo_rcd': {'fecha', 'ubicacion', 'material', 'proveedor'},
    'fact_inventario_mensual': {'fecha', 'material'},
}
ETIQUETA = {'anio': 'Año', 'etapa': 'Etapa constructiva', 'torre': 'Torre o zona',
            'categoria': 'Categoría de material', 'material': 'Material', 'proveedor': 'Proveedor',
            'v_etapa': 'Etapa constructiva', 'v_torre': 'Torre o zona'}
T4 = ('anio', 'etapa', 'torre', 'categoria', 'material')            # hechos con fecha, ubicación y material
T5 = T4 + ('proveedor',)                                            # + proveedor


def desde(hecho, alias, tags, extra=()):
    """FROM dw.<hecho> <alias> con las dimensiones que piden los filtros y las columnas.

    Devuelve (from, where). `extra` son dimensiones que la consulta usa para agrupar."""
    dims = {TAG_DIM[t] for t in tags} | set(extra)
    falta = dims - DIMS_HECHO[hecho]
    assert not falta, f'{hecho} no tiene {falta}'
    sql = f'dw.{hecho} {alias}'
    for d in ('fecha', 'ubicacion', 'material', 'proveedor'):
        if d in dims:
            sql += f'\n      JOIN dw.dim_{d} ON dw.dim_{d}.sk_{d} = {alias}.sk_{d}'
    where = ' AND '.join(FILTRO_SQL.get(t, '{{%s}}' % t) for t in tags) or 'TRUE'
    return sql, where


def meses_cte(tags):
    """Meses con al menos un movimiento (4 procesos transaccionales) dentro de los filtros."""
    partes = []
    for h, a in [('fact_recepcion', 'r'), ('fact_consumo_obra', 'c'), ('fact_baja', 'b'), ('fact_mal_estado', 'm')]:
        f, w = desde(h, a, tags, extra=('fecha',))
        partes.append(f'SELECT dw.dim_fecha.anio, dw.dim_fecha.anio_mes FROM {f} WHERE {w}')
    return 'meses AS (SELECT anio, count(DISTINCT anio_mes) AS meses FROM (\n    ' + \
        '\n    UNION\n    '.join(partes) + ') x GROUP BY anio)'


# Formatos de columna (visualization_settings.column_settings)
def fmt_pesos():
    return {'number_style': 'decimal', 'prefix': '$ ', 'decimals': 0}


def fmt_pct():
    return {'number_style': 'decimal', 'suffix': ' %', 'decimals': 1}


def fmt_t():
    return {'number_style': 'decimal', 'suffix': ' t', 'decimals': 1}


def fmt_m():
    return {'number_style': 'decimal', 'prefix': '$ ', 'suffix': ' M', 'decimals': 1}


def fmt_n():
    return {'number_style': 'decimal', 'decimals': 0}


def fmt_x():
    return {'number_style': 'decimal', 'suffix': ' ×', 'decimals': 1}


FORMATOS = {'pesos': fmt_pesos, 'pct': fmt_pct, 't': fmt_t, 'm': fmt_m, 'n': fmt_n, 'x': fmt_x}


def preguntas():
    """Lista de preguntas: dict(nombre, sql, tags, display, viz, formatos, descripcion)."""
    P = []

    def q(nombre, sql, tags=(), display='table', viz=None, formatos=None, descripcion=None, titulos=None):
        viz = dict(viz or {})
        dims, mets = viz.get('graph.dimensions') or [], viz.get('graph.metrics') or []
        if display in ('bar', 'row', 'line', 'combo') and titulos:  # títulos de ejes en español
            if dims and dims[0] in titulos:
                viz.setdefault('graph.x_axis.title_text', titulos[dims[0]])
            if len(mets) == 1 and mets[0] in titulos:
                viz.setdefault('graph.y_axis.title_text', titulos[mets[0]])
            if len(mets) > 1:  # nombres de las series en la leyenda
                series = viz.setdefault('series_settings', {})
                for m in mets:
                    if m in titulos:
                        series.setdefault(m, {})['title'] = titulos[m]
        P.append({'nombre': nombre, 'sql': sql.strip(), 'tags': tuple(tags), 'display': display,
                  'viz': viz or {}, 'formatos': formatos or {}, 'descripcion': descripcion, 'titulos': titulos or {}})

    def kpi(nombre, sql, tags, col, formato, descripcion):
        q(nombre, sql, tags, 'scalar', {'scalar.field': col, 'scalar.compact_primary_number': False},
          {col: formato}, descripcion)

    # ---------------- KPI (tarjetas) ----------------
    f, w = desde('fact_baja', 'b', T4)
    kpi('KPI · Costo de bajas', f'SELECT sum(b.valor_total) AS costo_bajas\n  FROM {f}\n WHERE {w}', T4,
        'costo_bajas', 'pesos', 'PN-01 · Suma del valor de las bajas (fact_baja). D4: $ 1.099.574.450.')
    kpi('KPI · Registros de baja', f'SELECT count(*) AS registros_baja\n  FROM {f}\n WHERE {w}', T4,
        'registros_baja', 'n', 'Número de registros de baja (grano de fact_baja).')
    fb, wb = desde('fact_baja', 'b', T4)
    fc, wc = desde('fact_consumo_obra', 'c', T4)
    kpi('KPI · % mermas', f"""
WITH baj AS (SELECT sum(b.valor_total) AS v FROM {fb} WHERE {wb}),
     con AS (SELECT sum(c.valor_total) AS v FROM {fc} WHERE {wc})
SELECT round(100 * baj.v / nullif(con.v, 0), 1) AS pct_mermas FROM baj, con""", T4, 'pct_mermas', 'pct',
        'PN-02 · Drill-across: costo de bajas ÷ valor de salidas a obra, cada hecho agregado por separado. D4: 5,7 %.')
    kpi('KPI · Valor de salidas a obra', f'SELECT sum(c.valor_total) AS valor_salidas\n  FROM {fc}\n WHERE {wc}', T4,
        'valor_salidas', 'pesos', 'Valor despachado del almacén a la obra (fact_consumo_obra).')
    fm, wm = desde('fact_mal_estado', 'm', T5)
    fr, wr = desde('fact_recepcion', 'r', T5)
    kpi('KPI · Valor en mal estado', f'SELECT sum(m.valor_total) AS valor_mal_estado\n  FROM {fm}\n WHERE {wm}', T5,
        'valor_mal_estado', 'pesos', 'PN-04 · Valor recibido en mal estado (fact_mal_estado). D4: $ 4.930.346.924.')
    kpi('KPI · Valor recibido', f'SELECT sum(r.valor_total) AS valor_recibido\n  FROM {fr}\n WHERE {wr}', T5,
        'valor_recibido', 'pesos', 'Valor de las entradas al almacén (fact_recepcion).')
    kpi('KPI · Índice de mal estado (valor)', f"""
WITH mal AS (SELECT sum(m.valor_total) AS v FROM {fm} WHERE {wm}),
     rec AS (SELECT sum(r.valor_total) AS v FROM {fr} WHERE {wr})
SELECT round(100 * mal.v / nullif(rec.v, 0), 1) AS indice_mal_estado FROM mal, rec""", T5, 'indice_mal_estado', 'pct',
        'PN-04 · Drill-across: valor en mal estado ÷ valor recibido. D4: 22,1 %.')
    kpi('KPI · Índice de mal estado (eventos)', f"""
WITH mal AS (SELECT count(*) AS n FROM {fm} WHERE {wm}),
     rec AS (SELECT count(*) AS n FROM {fr} WHERE {wr})
SELECT round(100.0 * mal.n / nullif(rec.n, 0), 1) AS indice_mal_estado_eventos FROM mal, rec""", T5,
        'indice_mal_estado_eventos', 'pct', 'PN-04 · Registros de mal estado ÷ líneas de recepción (18,4 %).')
    kpi('KPI · Devolución efectiva', f"""
SELECT round(100 * sum(m.valor_total) FILTER (WHERE a.recupera_costo) / nullif(sum(m.valor_total), 0), 1) AS devolucion_efectiva
  FROM {fm}
  JOIN dw.dim_accion_mal_estado a ON a.sk_accion_mal_estado = m.sk_accion_mal_estado
 WHERE {wm}""", T5, 'devolucion_efectiva', 'pct',
        'PN-04 · Parte del valor en mal estado que se recuperó (devolución, reposición o descuento): 69,6 %.')
    fro, wro = desde('fact_recepcion', 'r', T5)
    kpi('KPI · % recepciones con observaciones', f"""
SELECT round(100.0 * count(*) FILTER (WHERE e.estado_recepcion = 'Con observaciones') / nullif(count(*), 0), 1) AS pct_observaciones
  FROM {fro}
  JOIN dw.dim_estado_recepcion e ON e.sk_estado_recepcion = r.sk_estado_recepcion
 WHERE {wro}""", T5, 'pct_observaciones', 'pct', 'Líneas recibidas con observaciones ÷ líneas de recepción (6,8 %).')
    kpi('KPI · % bajas origen almacén', f"""
SELECT round(100 * sum(b.valor_total) FILTER (WHERE k.origen_causa = 'Almacén') / nullif(sum(b.valor_total), 0), 1) AS pct_bajas_origen_almacen
  FROM {fb}
  JOIN dw.dim_causa k ON k.sk_causa = b.sk_causa
 WHERE {wb}""", T4, 'pct_bajas_origen_almacen', 'pct', 'PN-03 · Costo de bajas con causa de origen Almacén ÷ costo de bajas. D4: 80,6 %.')
    fma, wma = desde('fact_mal_estado', 'm', T4)
    for nombre, filtro, desc in [
        ('KPI · Costo de desperdicio', 'a.es_desperdicio', 'Bajas + mal estado no recuperado (baja total + uso parcial): $ 2.596.186.336.'),
        ('KPI · Desperdicio sin uso parcial', "a.accion_tomada = 'Baja total del material'", 'Bajas + mal estado con baja total: $ 2.051.449.636.'),
    ]:
        kpi(nombre, f"""
WITH baj AS (SELECT coalesce(sum(b.valor_total), 0) AS v FROM {fb} WHERE {wb}),
     mal AS (SELECT coalesce(sum(m.valor_total), 0) AS v
               FROM {fma}
               JOIN dw.dim_accion_mal_estado a ON a.sk_accion_mal_estado = m.sk_accion_mal_estado
              WHERE {wma} AND {filtro})
SELECT baj.v + mal.v AS costo_desperdicio FROM baj, mal""", T4, 'costo_desperdicio', 'pesos', 'PN-01 · ' + desc)

    # Impacto ambiental
    fx, wx = desde('fact_residuo_rcd', 'x', T5)
    kpi('KPI · Toneladas RCD', f'SELECT round(sum(x.peso_kg) / 1000, 1) AS toneladas_rcd\n  FROM {fx}\n WHERE {wx}', T5,
        'toneladas_rcd', 't', 'Objetivo 4 · RCD estimados = RCD de bajas + mal estado no recuperado. D4: 741,1 t.')
    for nombre, filtro, desc in [
        ('KPI · RCD de bajas (t)', "k.clase_causa = 'Baja'", 'RCD de bajas (sin pérdidas ni robos): 466,9 t.'),
        ('KPI · RCD de mal estado no recuperado (t)', "k.clase_causa = 'Mal estado'", 'RCD del material en mal estado no recuperado: 274,2 t.'),
        ('KPI · RCD prevenibles (t)', "k.origen_causa IN ('Almacén', 'Proveedor')", 'RCD con causa en el almacén o el proveedor: 531,7 t.'),
    ]:
        kpi(nombre, f"""
SELECT round(coalesce(sum(x.peso_kg), 0) / 1000, 1) AS toneladas
  FROM {fx}
  JOIN dw.dim_causa k ON k.sk_causa = x.sk_causa
 WHERE {wx} AND {filtro}""", T5, 'toneladas', 't', 'Objetivo 4 · ' + desc)
    kpi('KPI · Volquetas equivalentes', f'SELECT round(sum(x.peso_kg) / 1000 / 10, 0) AS volquetas\n  FROM {fx}\n WHERE {wx}', T5,
        'volquetas', 'n', 'Objetivo 4 · Toneladas RCD ÷ 10 t por volqueta (aproximación): 74.')
    fx4, wx4 = desde('fact_residuo_rcd', 'x', T4)
    kpi('KPI · RCD promedio mensual (t)', f"""
WITH {meses_cte(T4)},
     rcd AS (SELECT sum(x.peso_kg) / 1000 AS t FROM {fx4} WHERE {wx4})
SELECT round(rcd.t / nullif((SELECT sum(meses) FROM meses), 0), 1) AS toneladas FROM rcd""", T4, 'toneladas', 't',
        'Objetivo 4 · Toneladas RCD ÷ meses con registro (23,2 t).')

    # Calidad del dato (4 procesos transaccionales)
    mov = []
    for h, a in [('fact_recepcion', 'r'), ('fact_consumo_obra', 'c'), ('fact_baja', 'b'), ('fact_mal_estado', 'm')]:
        fh, wh = desde(h, a, T4)
        mov.append(f"SELECT '{h}'::text AS hecho, {a}.sk_calidad FROM {fh} WHERE {wh}")
    mov_cte = 'mov AS (\n    ' + '\n    UNION ALL\n    '.join(mov) + ')'
    kpi('KPI · Movimientos', f'WITH {mov_cte}\nSELECT count(*) AS movimientos FROM mov', T4, 'movimientos', 'n',
        'Líneas de los 4 procesos transaccionales: 20.000 (3.800 · 14.500 · 1.000 · 700).')
    kpi('KPI · % confianza alta', f"""
WITH {mov_cte}
SELECT round(100.0 * count(*) FILTER (WHERE q.nivel_confianza = 'Alta') / nullif(count(*), 0), 1) AS pct_confianza_alta
  FROM mov JOIN dw.dim_calidad q ON q.sk_calidad = mov.sk_calidad""", T4, 'pct_confianza_alta', 'pct',
        'Movimientos con nivel de confianza Alta (dimensión de auditoría): 89,5 %.')
    for nombre, flag, desc in [('KPI · Cantidad atípica', 'flag_cantidad_atipica', '1.343'),
                               ('KPI · Factura no trazable', 'flag_factura_no_trazable', '698')]:
        kpi(nombre, f"""
WITH {mov_cte}
SELECT count(*) FILTER (WHERE q.{flag}) AS registros
  FROM mov JOIN dw.dim_calidad q ON q.sk_calidad = mov.sk_calidad""", T4, 'registros', 'n',
            f'Registros marcados con {flag} (se marcan, no se excluyen): {desc}.')
    q('Calidad · Movimientos por proceso y nivel de confianza', f"""
WITH {mov_cte}
SELECT CASE mov.hecho WHEN 'fact_recepcion' THEN 'Recepción' WHEN 'fact_consumo_obra' THEN 'Consumo en obra'
                      WHEN 'fact_baja' THEN 'Bajas' ELSE 'Mal estado' END AS proceso,
       q.nivel_confianza, count(*) AS movimientos
  FROM mov JOIN dw.dim_calidad q ON q.sk_calidad = mov.sk_calidad
 GROUP BY 1, 2 ORDER BY 1, 2""", T4, 'bar',
      {'graph.dimensions': ['proceso', 'nivel_confianza'], 'graph.metrics': ['movimientos'], 'stackable.stack_type': 'stacked',
       'graph.x_axis.title_text': 'Proceso', 'graph.y_axis.title_text': 'Movimientos', 'graph.show_values': True},
      {'movimientos': 'n'}, 'Movimientos por proceso con su nivel de confianza (dim_calidad).')
    q('Calidad · Registros marcados por regla y proceso', 'SELECT * FROM mart.v_calidad_proceso ORDER BY proceso = \'Total\', proceso', (),
      'table', {}, {c: 'n' for c in ['registros', 'confianza_alta', 'cantidad_atipica', 'motivo_inconsistente',
                                     'factura_duplicada', 'factura_no_trazable', 'etapa_derivada']} | {'pct_confianza_alta': 'pct'},
      'Vista mart.v_calidad_proceso: banderas de calidad por proceso (total del periodo).',
      {'proceso': 'Proceso', 'registros': 'Registros', 'confianza_alta': 'Confianza alta', 'pct_confianza_alta': '% confianza alta',
       'cantidad_atipica': 'Cantidad atípica', 'motivo_inconsistente': 'Motivo inconsistente', 'factura_duplicada': 'Factura duplicada',
       'factura_no_trazable': 'Factura no trazable', 'etapa_derivada': 'Etapa derivada'})
    q('Calidad · Conciliación contra las hojas resumen', """
SELECT substr(grupo, length('Conciliación ') + 1)                                       AS fuente,
       count(DISTINCT llave) - count(DISTINCT llave) FILTER (WHERE NOT conforme)         AS llaves_conciliadas,
       count(DISTINCT llave)                                                             AS llaves_comparadas,
       (count(DISTINCT llave) - count(DISTINCT llave) FILTER (WHERE NOT conforme)) || ' / ' || count(DISTINCT llave) AS conciliadas,
       count(*)                                                                          AS controles,
       count(*) FILTER (WHERE conforme)                                                  AS controles_conformes,
       sum(abs(diferencia))                                                              AS suma_abs_diferencia
  FROM stg.control_etl
 WHERE grupo LIKE 'Conciliación %'
 GROUP BY grupo ORDER BY grupo""", (), 'table', {},
      {'llaves_conciliadas': 'n', 'llaves_comparadas': 'n', 'controles': 'n', 'controles_conformes': 'n', 'suma_abs_diferencia': 'n'},
      'Leída de stg.control_etl (controles del ETL): Kardex 114 / 114, Resumen_Etapas 4 / 4, Resumen_Torres 7 / 7.',
      {'fuente': 'Hoja resumen de la fuente', 'llaves_conciliadas': 'Llaves conciliadas', 'llaves_comparadas': 'Llaves comparadas',
       'conciliadas': 'Conciliadas', 'controles': 'Controles', 'controles_conformes': 'Conformes', 'suma_abs_diferencia': 'Suma |diferencia|'})
    kpi('KPI · Diferencia total de conciliación', """
SELECT coalesce(sum(abs(diferencia)), 0) AS diferencia FROM stg.control_etl WHERE grupo LIKE 'Conciliación %'""", (),
        'diferencia', 'n', 'Suma de |diferencias| de la conciliación (stg.control_etl): 0.')
    kpi('KPI · Controles conformes', """
SELECT replace(to_char(count(*) FILTER (WHERE conforme), 'FM999,999') || ' / ' || to_char(count(*), 'FM999,999'), ',', '.') AS controles
  FROM stg.control_etl""", (),
        'controles', 'n', 'Controles del ETL conformes / totales (1.271 / 1.271).')
    q('Calidad · Conciliación recalculada en SQL (vista mart)', 'SELECT * FROM mart.v_conciliacion_resumen ORDER BY fuente', (),
      'table', {}, {c: 'n' for c in ['llaves', 'pares', 'pares_con_diferencia', 'suma_abs_diferencia', 'pares_etl', 'pares_etl_con_diferencia']},
      'Vista mart.v_conciliacion_resumen: la conciliación recalculada en SQL frente a lo registrado por el ETL.',
      {'fuente': 'Fuente', 'llaves': 'Llaves', 'pares': 'Pares (llave × medida)', 'pares_con_diferencia': 'Pares con diferencia',
       'suma_abs_diferencia': 'Suma |diferencia|', 'pares_etl': 'Pares en el ETL', 'pares_etl_con_diferencia': 'Pares ETL con diferencia'})
    q('Calidad · Bitácora de reglas de calidad del ETL', """
SELECT codigo AS regla, regla AS descripcion, hoja, tipo AS tratamiento, registros_afectados
  FROM stg.bitacora_calidad ORDER BY orden""", (), 'table', {}, {'registros_afectados': 'n'},
      'stg.bitacora_calidad: reglas aplicadas por el ETL y registros afectados.',
      {'regla': 'Regla', 'descripcion': 'Descripción', 'hoja': 'Hoja', 'tratamiento': 'Tratamiento', 'registros_afectados': 'Registros'})

    # ---------------- Resumen / PN-01 ----------------
    q('PN-05 · Promedio mensual de bajas por año', f"""
WITH {meses_cte(T4)},
     baj AS (SELECT dw.dim_fecha.anio, sum(b.valor_total) AS costo
               FROM {desde('fact_baja', 'b', T4, extra=('fecha',))[0]}
              WHERE {wb} GROUP BY dw.dim_fecha.anio)
SELECT meses.anio::text AS anio, round(baj.costo / meses.meses / 1e6, 1) AS promedio_mensual_m
  FROM meses JOIN baj USING (anio) ORDER BY 1""", T4, 'bar',
      {'graph.dimensions': ['anio'], 'graph.metrics': ['promedio_mensual_m'], 'graph.show_values': True,
       'graph.x_axis.title_text': 'Año', 'graph.y_axis.title_text': 'Millones de pesos por mes'},
      {'promedio_mensual_m': 'm'}, 'PN-05 · Comparable: costo de bajas ÷ meses con registro (años con meses parciales).',
      {'promedio_mensual_m': 'Promedio mensual de bajas'})
    fbc, _ = desde('fact_baja', 'b', T4)
    q('PN-03 · Costo de bajas por causa agrupada', f"""
SELECT k.causa_agrupada, sum(b.valor_total) AS costo_bajas
  FROM {fbc}
  JOIN dw.dim_causa k ON k.sk_causa = b.sk_causa
 WHERE {wb}
 GROUP BY 1 ORDER BY 2 DESC""", T4, 'row',
      {'graph.dimensions': ['causa_agrupada'], 'graph.metrics': ['costo_bajas'], 'graph.show_values': True},
      {'costo_bajas': 'pesos'}, 'PN-03 · Costo de las bajas por causa agrupada.',
      {'causa_agrupada': 'Causa agrupada', 'costo_bajas': 'Costo de bajas'})
    fby, _ = desde('fact_baja', 'b', T4, extra=('fecha',))
    fmy, _ = desde('fact_mal_estado', 'm', T4, extra=('fecha',))
    q('PN-01 · Costo de desperdicio por año', f"""
WITH baj AS (SELECT dw.dim_fecha.anio, sum(b.valor_total) AS v FROM {fby} WHERE {wb} GROUP BY 1),
     mal AS (SELECT dw.dim_fecha.anio, sum(m.valor_total) AS v
               FROM {fmy}
               JOIN dw.dim_accion_mal_estado a ON a.sk_accion_mal_estado = m.sk_accion_mal_estado
              WHERE {wma} AND a.es_desperdicio GROUP BY 1)
SELECT anio::text AS anio, coalesce(baj.v, 0) AS costo_bajas, coalesce(mal.v, 0) AS mal_estado_no_recuperado
  FROM baj FULL JOIN mal USING (anio) ORDER BY 1""", T4, 'bar',
      {'graph.dimensions': ['anio'], 'graph.metrics': ['costo_bajas', 'mal_estado_no_recuperado'],
       'stackable.stack_type': 'stacked', 'graph.x_axis.title_text': 'Año', 'graph.y_axis.title_text': 'Pesos'},
      {'costo_bajas': 'pesos', 'mal_estado_no_recuperado': 'pesos'},
      'PN-01 · Drill-across por año: bajas + mal estado no recuperado.',
      {'costo_bajas': 'Costo de bajas', 'mal_estado_no_recuperado': 'Mal estado no recuperado'})
    fbu, _ = desde('fact_baja', 'b', T4, extra=('ubicacion',))
    q('PN-02 · Costo de bajas por torre o zona', f"""
SELECT dw.dim_ubicacion.torre_zona, sum(b.valor_total) AS costo_bajas
  FROM {fbu}
 WHERE {wb}
 GROUP BY 1 ORDER BY 2 DESC""", T4, 'row',
      {'graph.dimensions': ['torre_zona'], 'graph.metrics': ['costo_bajas'], 'graph.show_values': True},
      {'costo_bajas': 'pesos'}, 'PN-02 · Costo de las bajas por torre o zona.',
      {'torre_zona': 'Torre o zona', 'costo_bajas': 'Costo de bajas'})

    # ---------------- PN-04 Abastecimiento y proveedores ----------------
    frp, _ = desde('fact_recepcion', 'r', T5, extra=('proveedor',))
    fmp, _ = desde('fact_mal_estado', 'm', T5, extra=('proveedor',))
    q('PN-04 · Índice de mal estado por proveedor', f"""
WITH rec AS (SELECT dw.dim_proveedor.nombre_proveedor AS proveedor, sum(r.valor_total) AS v FROM {frp} WHERE {wr} GROUP BY 1),
     mal AS (SELECT dw.dim_proveedor.nombre_proveedor AS proveedor, sum(m.valor_total) AS v FROM {fmp} WHERE {wm} GROUP BY 1)
SELECT proveedor, round(100 * mal.v / nullif(rec.v, 0), 1) AS indice_mal_estado
  FROM rec JOIN mal USING (proveedor)
 WHERE proveedor <> 'No aplica'
 ORDER BY 2 DESC""", T5, 'row',
      {'graph.dimensions': ['proveedor'], 'graph.metrics': ['indice_mal_estado'], 'graph.show_values': True},
      {'indice_mal_estado': 'pct'}, 'PN-04 · Drill-across por proveedor: valor en mal estado ÷ valor recibido. Clic: filtra el tablero por ese proveedor.',
      {'proveedor': 'Proveedor', 'indice_mal_estado': 'Índice de mal estado'})
    q('PN-04 · Recibido vs. mal estado por proveedor', f"""
WITH rec AS (SELECT dw.dim_proveedor.nombre_proveedor AS proveedor, sum(r.valor_total) AS v FROM {frp} WHERE {wr} GROUP BY 1),
     mal AS (SELECT dw.dim_proveedor.nombre_proveedor AS proveedor, count(*) AS n, sum(m.valor_total) AS v,
                    sum(m.valor_total) FILTER (WHERE a.recupera_costo) AS v_rec
               FROM {fmp}
               JOIN dw.dim_accion_mal_estado a ON a.sk_accion_mal_estado = m.sk_accion_mal_estado
              WHERE {wm} GROUP BY 1)
SELECT proveedor, coalesce(rec.v, 0) AS valor_recibido, coalesce(mal.v, 0) AS valor_mal_estado,
       round(100 * mal.v / nullif(rec.v, 0), 1) AS indice_mal_estado, coalesce(mal.n, 0) AS eventos,
       round(100 * mal.v_rec / nullif(mal.v, 0), 1) AS devolucion_efectiva
  FROM rec FULL JOIN mal USING (proveedor)
 WHERE proveedor <> 'No aplica'
 ORDER BY indice_mal_estado DESC NULLS LAST""", T5, 'table', {},
      {'valor_recibido': 'pesos', 'valor_mal_estado': 'pesos', 'indice_mal_estado': 'pct', 'eventos': 'n', 'devolucion_efectiva': 'pct'},
      'PN-04 · Drill-across recepción × mal estado por proveedor (equivale a mart.v_pn04_calidad_proveedor, con filtros).',
      {'proveedor': 'Proveedor', 'valor_recibido': 'Recibido', 'valor_mal_estado': 'Mal estado', 'indice_mal_estado': 'Índice',
       'eventos': 'Eventos', 'devolucion_efectiva': 'Devolución efectiva'})
    q('PN-04 · Acción tomada con el material en mal estado', f"""
SELECT a.accion_tomada, sum(m.valor_total) AS valor_mal_estado
  FROM {fm}
  JOIN dw.dim_accion_mal_estado a ON a.sk_accion_mal_estado = m.sk_accion_mal_estado
 WHERE {wm}
 GROUP BY 1 ORDER BY 2 DESC""", T5, 'pie', {'pie.dimension': 'accion_tomada', 'pie.metric': 'valor_mal_estado', 'pie.show_legend': True,
                                              'pie.percent_visibility': 'inside'},
      {'valor_mal_estado': 'pesos'}, 'PN-04 · Valor en mal estado según la acción tomada.',
      {'accion_tomada': 'Acción tomada', 'valor_mal_estado': 'Valor en mal estado'})
    q('PN-04 · Valor en mal estado por motivo', f"""
SELECT k.motivo_detalle, sum(m.valor_total) AS valor_mal_estado
  FROM {fm}
  JOIN dw.dim_causa k ON k.sk_causa = m.sk_causa
 WHERE {wm}
 GROUP BY 1 ORDER BY 2 DESC""", T5, 'row',
      {'graph.dimensions': ['motivo_detalle'], 'graph.metrics': ['valor_mal_estado'], 'graph.show_values': True},
      {'valor_mal_estado': 'pesos'}, 'PN-04 · Valor en mal estado por motivo.',
      {'motivo_detalle': 'Motivo', 'valor_mal_estado': 'Valor en mal estado'})
    frm, _ = desde('fact_recepcion', 'r', T5, extra=('material',))
    fmm, _ = desde('fact_mal_estado', 'm', T5, extra=('material',))
    q('PN-04 · Recibido vs. mal estado por material', f"""
WITH rec AS (SELECT dw.dim_material.nombre_material, sum(r.valor_total) AS v FROM {frm} WHERE {wr} GROUP BY 1),
     mal AS (SELECT dw.dim_material.nombre_material, sum(m.valor_total) AS v FROM {fmm} WHERE {wm} GROUP BY 1)
SELECT nombre_material, coalesce(rec.v, 0) AS valor_recibido, coalesce(mal.v, 0) AS valor_mal_estado,
       round(100 * mal.v / nullif(rec.v, 0), 1) AS indice_mal_estado
  FROM rec FULL JOIN mal USING (nombre_material)
 ORDER BY valor_mal_estado DESC""", T5, 'table', {},
      {'valor_recibido': 'pesos', 'valor_mal_estado': 'pesos', 'indice_mal_estado': 'pct'},
      'PN-04 · Drill-across por material (equivale a mart.v_drill_recepcion_mal_estado). Clic en el material: abre su detalle.',
      {'nombre_material': 'Material', 'valor_recibido': 'Recibido', 'valor_mal_estado': 'Mal estado', 'indice_mal_estado': 'Índice'})

    # ---------------- PN-02 Consumo y mermas ----------------
    q('PN-02 · Costo de bajas: etapa × torre o zona', f"""
SELECT dw.dim_ubicacion.etapa_constructiva, dw.dim_ubicacion.torre_zona, sum(b.valor_total) AS costo_bajas
  FROM {fbu}
 WHERE {wb}
 GROUP BY 1, 2 ORDER BY 1, 2""", T4, 'table',
      {'table.pivot': True, 'table.pivot_column': 'torre_zona', 'table.cell_column': 'costo_bajas'},
      {'costo_bajas': 'pesos'}, 'PN-02 · Matriz etapa × torre o zona del costo de las bajas.',
      {'etapa_constructiva': 'Etapa', 'torre_zona': 'Torre o zona', 'costo_bajas': 'Costo de bajas'})
    fcu, _ = desde('fact_consumo_obra', 'c', T4, extra=('ubicacion',))
    q('PN-02 · % de mermas por torre o zona', f"""
WITH con AS (SELECT dw.dim_ubicacion.torre_zona, sum(c.valor_total) AS v FROM {fcu} WHERE {wc} GROUP BY 1),
     baj AS (SELECT dw.dim_ubicacion.torre_zona, sum(b.valor_total) AS v FROM {fbu} WHERE {wb} GROUP BY 1)
SELECT torre_zona, round(100 * baj.v / nullif(con.v, 0), 1) AS pct_mermas
  FROM con JOIN baj USING (torre_zona)
 ORDER BY 2 DESC""", T4, 'row',
      {'graph.dimensions': ['torre_zona'], 'graph.metrics': ['pct_mermas'], 'graph.show_values': True},
      {'pct_mermas': 'pct'}, 'PN-02 · Drill-across por torre: costo de bajas ÷ valor de salidas.',
      {'torre_zona': 'Torre o zona', 'pct_mermas': '% de mermas'})
    q('PN-02 · Salidas a obra: piso × torre o zona', f"""
SELECT dw.dim_ubicacion.piso, dw.dim_ubicacion.torre_zona, sum(c.valor_total) AS valor_salidas
  FROM {fcu}
 WHERE {wc}
 GROUP BY dw.dim_ubicacion.piso_orden, 1, 2 ORDER BY dw.dim_ubicacion.piso_orden, 2""", T4, 'table',
      {'table.pivot': True, 'table.pivot_column': 'torre_zona', 'table.cell_column': 'valor_salidas'},
      {'valor_salidas': 'pesos'}, 'PN-02 · Consumo por piso × torre (las bajas no registran piso).',
      {'piso': 'Piso', 'torre_zona': 'Torre o zona', 'valor_salidas': 'Valor de salidas'})
    q('PN-02 · Mermas por etapa y torre (vista mart)', """
SELECT etapa_constructiva, torre_zona, valor_salidas, costo_bajas, pct_mermas, pct_costo_bajas
  FROM mart.v_pn02_mermas_ubicacion
 WHERE {{v_etapa}} AND {{v_torre}}
 ORDER BY costo_bajas DESC""", ('v_etapa', 'v_torre'), 'table', {},
      {'valor_salidas': 'pesos', 'costo_bajas': 'pesos', 'pct_mermas': 'pct', 'pct_costo_bajas': 'pct'},
      'Vista mart.v_pn02_mermas_ubicacion (drill-across consumo × bajas por etapa y torre; total del periodo).',
      {'etapa_constructiva': 'Etapa', 'torre_zona': 'Torre o zona', 'valor_salidas': 'Salidas', 'costo_bajas': 'Bajas',
       'pct_mermas': '% mermas', 'pct_costo_bajas': '% del costo de bajas'})

    # ---------------- PN-03 Causas y materiales ----------------
    q('PN-03 · Pareto de causas agrupadas', f"""
WITH c AS (SELECT k.causa_agrupada, sum(b.valor_total) AS costo_bajas
             FROM {fbc}
             JOIN dw.dim_causa k ON k.sk_causa = b.sk_causa
            WHERE {wb} GROUP BY 1)
SELECT causa_agrupada, costo_bajas,
       round(100 * sum(costo_bajas) OVER (ORDER BY costo_bajas DESC ROWS UNBOUNDED PRECEDING) / sum(costo_bajas) OVER (), 1) AS pct_acumulado
  FROM c ORDER BY costo_bajas DESC""", T4, 'combo',
      {'graph.dimensions': ['causa_agrupada'], 'graph.metrics': ['costo_bajas', 'pct_acumulado'], 'graph.show_values': True,
       'series_settings': {'costo_bajas': {'display': 'bar'}, 'pct_acumulado': {'display': 'line', 'axis': 'right'}},
       'graph.x_axis.title_text': 'Causa agrupada'},
      {'costo_bajas': 'pesos', 'pct_acumulado': 'pct'}, 'PN-03 · Pareto: costo de bajas por causa y % acumulado.',
      {'causa_agrupada': 'Causa agrupada', 'costo_bajas': 'Costo de bajas', 'pct_acumulado': '% acumulado'})
    fbm, _ = desde('fact_baja', 'b', T4, extra=('material',))
    q('PN-03 · Costo de bajas por categoría de material', f"""
SELECT dw.dim_material.categoria, sum(b.valor_total) AS costo_bajas
  FROM {fbm}
 WHERE {wb}
 GROUP BY 1 ORDER BY 2 DESC""", T4, 'row',
      {'graph.dimensions': ['categoria'], 'graph.metrics': ['costo_bajas'], 'graph.show_values': True},
      {'costo_bajas': 'pesos'}, 'PN-03 · Costo de las bajas por categoría de material.',
      {'categoria': 'Categoría', 'costo_bajas': 'Costo de bajas'})
    q('PN-03 · Costo de bajas por motivo', f"""
SELECT k.motivo_detalle, sum(b.valor_total) AS costo_bajas
  FROM {fbc}
  JOIN dw.dim_causa k ON k.sk_causa = b.sk_causa
 WHERE {wb}
 GROUP BY 1 ORDER BY 2 DESC""", T4, 'row',
      {'graph.dimensions': ['motivo_detalle'], 'graph.metrics': ['costo_bajas'], 'graph.show_values': True},
      {'costo_bajas': 'pesos'}, 'PN-03 · Costo de las bajas por motivo.',
      {'motivo_detalle': 'Motivo', 'costo_bajas': 'Costo de bajas'})
    q('PN-03 · Top 10 materiales por costo de bajas', f"""
WITH x AS (SELECT dw.dim_material.nombre_material, dw.dim_material.categoria, sum(b.valor_total) AS costo_bajas
             FROM {fbm}
            WHERE {wb} GROUP BY 1, 2)
SELECT nombre_material, categoria, costo_bajas, round(100 * costo_bajas / sum(costo_bajas) OVER (), 1) AS pct_del_total
  FROM x ORDER BY costo_bajas DESC LIMIT 10""", T4, 'table', {},
      {'costo_bajas': 'pesos', 'pct_del_total': 'pct'},
      'PN-03 · Los 10 materiales con mayor costo de bajas y su % del total filtrado. Clic en el material: abre su detalle.',
      {'nombre_material': 'Material', 'categoria': 'Categoría', 'costo_bajas': 'Costo de bajas', 'pct_del_total': '% del total'})
    q('PN-03 · Pareto de motivos de baja (vista mart)', """
SELECT ranking, motivo_detalle, causa_agrupada, origen_causa, registros_baja, costo_bajas, pct_costo, pct_acumulado
  FROM mart.v_pn03_pareto_causas ORDER BY ranking""", (), 'table', {},
      {'ranking': 'n', 'registros_baja': 'n', 'costo_bajas': 'pesos', 'pct_costo': 'pct', 'pct_acumulado': 'pct'},
      'Vista mart.v_pn03_pareto_causas: Pareto de motivos (total del periodo).',
      {'ranking': '#', 'motivo_detalle': 'Motivo', 'causa_agrupada': 'Causa agrupada', 'origen_causa': 'Origen',
       'registros_baja': 'Registros', 'costo_bajas': 'Costo', 'pct_costo': '% costo', 'pct_acumulado': '% acumulado'})

    # ---------------- PN-05 Evolución temporal ----------------
    q('PN-05 · Promedio mensual en mal estado por año', f"""
WITH {meses_cte(T4)},
     mal AS (SELECT dw.dim_fecha.anio, sum(m.valor_total) AS v FROM {fmy} WHERE {wma} GROUP BY 1)
SELECT meses.anio::text AS anio, round(mal.v / meses.meses / 1e6, 1) AS promedio_mensual_m
  FROM meses JOIN mal USING (anio) ORDER BY 1""", T4, 'bar',
      {'graph.dimensions': ['anio'], 'graph.metrics': ['promedio_mensual_m'], 'graph.show_values': True,
       'graph.x_axis.title_text': 'Año', 'graph.y_axis.title_text': 'Millones de pesos por mes'},
      {'promedio_mensual_m': 'm'}, 'PN-05 · Valor recibido en mal estado ÷ meses con registro.',
      {'promedio_mensual_m': 'Promedio mensual en mal estado'})
    q('PN-05 · Costo de bajas por mes', f"""
SELECT dw.dim_fecha.anio_mes AS mes, sum(b.valor_total) AS costo_bajas
  FROM {fby}
 WHERE {wb}
 GROUP BY 1 ORDER BY 1""", T4, 'line',
      {'graph.dimensions': ['mes'], 'graph.metrics': ['costo_bajas'], 'graph.x_axis.title_text': 'Mes (solo meses con registro)',
       'graph.y_axis.title_text': 'Pesos'},
      {'costo_bajas': 'pesos'}, 'PN-05 · Costo de bajas por mes (solo meses con registro).', {'mes': 'Mes', 'costo_bajas': 'Costo de bajas'})
    q('PN-05 · Variación comparable del promedio mensual', f"""
WITH {meses_cte(T4)},
     baj AS (SELECT dw.dim_fecha.anio, sum(b.valor_total) AS v FROM {fby} WHERE {wb} GROUP BY 1),
     mal AS (SELECT dw.dim_fecha.anio, sum(m.valor_total) AS v FROM {fmy} WHERE {wma} GROUP BY 1),
     x AS (SELECT meses.anio, meses.meses, coalesce(baj.v, 0) AS costo_bajas,
                  baj.v / meses.meses AS prom_bajas, mal.v / meses.meses AS prom_mal
             FROM meses LEFT JOIN baj USING (anio) LEFT JOIN mal USING (anio))
SELECT anio::text AS anio, meses, costo_bajas,
       round(prom_bajas / 1e6, 1) AS promedio_mensual_m,
       round(100 * (prom_bajas / lag(prom_bajas) OVER w - 1), 1) AS var_promedio_pct,
       round(prom_bajas / first_value(prom_bajas) OVER w, 1) AS veces_vs_primer_anio,
       round(prom_mal / 1e6, 1) AS promedio_mal_estado_m,
       round(100 * (prom_mal / lag(prom_mal) OVER w - 1), 1) AS var_mal_estado_pct
  FROM x WINDOW w AS (ORDER BY anio) ORDER BY anio""", T4, 'table', {},
      {'meses': 'n', 'costo_bajas': 'pesos', 'promedio_mensual_m': 'm', 'var_promedio_pct': 'pct',
       'veces_vs_primer_anio': 'x', 'promedio_mal_estado_m': 'm', 'var_mal_estado_pct': 'pct'},
      'PN-05 · Promedio mensual (costo ÷ meses con registro) y su variación frente al año anterior; 2024: $ 67,4 M, 4,2 × 2021.',
      {'anio': 'Año', 'meses': 'Meses con registro', 'costo_bajas': 'Costo de bajas', 'promedio_mensual_m': 'Promedio mensual',
       'var_promedio_pct': 'Var. vs año anterior', 'veces_vs_primer_anio': 'Veces vs primer año',
       'promedio_mal_estado_m': 'Prom. mensual mal estado', 'var_mal_estado_pct': 'Var. mal estado'})

    # ---------------- Inventario ----------------
    TI = ('anio', 'categoria', 'material')
    fi, wi = desde('fact_inventario_mensual', 'i', TI, extra=('fecha', 'material'))
    inv = f"inv AS (SELECT i.*, dw.dim_fecha.anio_mes, dw.dim_material.nombre_material FROM {fi} WHERE {wi})"
    kpi('KPI · Mes de corte del inventario', f"WITH {inv}\nSELECT max(anio_mes) AS mes_corte FROM inv", TI, 'mes_corte', 'n',
        'Último mes con snapshot dentro de los filtros (semiaditivo).')
    kpi('KPI · Valor del saldo al cierre', f"""
WITH {inv}
SELECT sum(valor_saldo_final) AS valor_saldo_cierre FROM inv WHERE sk_fecha = (SELECT max(sk_fecha) FROM inv)""", TI,
        'valor_saldo_cierre', 'pesos', 'Saldo del último mes del periodo (no se suma entre meses): $ 1.994.058.150 en oct 2024.')
    kpi('KPI · Bajo stock mínimo al cierre', f"""
WITH {inv}
SELECT count(*) FILTER (WHERE bajo_stock_minimo) AS materiales FROM inv WHERE sk_fecha = (SELECT max(sk_fecha) FROM inv)""", TI,
        'materiales', 'n', 'Materiales bajo el stock mínimo en el mes de corte (31 en oct 2024).')
    kpi('KPI · Materiales con saldo negativo al cierre', f"""
WITH {inv}
SELECT count(*) FILTER (WHERE saldo_negativo) AS materiales FROM inv WHERE sk_fecha = (SELECT max(sk_fecha) FROM inv)""", TI,
        'materiales', 'n', 'Materiales con saldo negativo en el mes de corte (0 en oct 2024).')
    kpi('KPI · Materiales con saldo negativo (algún mes)', f"""
WITH {inv}
SELECT count(DISTINCT sk_material) FILTER (WHERE saldo_negativo) AS materiales FROM inv""", TI, 'materiales', 'n',
        'Hallazgo: 100 de 114 materiales tienen algún mes con saldo negativo (la fuente no trae saldo inicial).')
    kpi('KPI · Material-mes con saldo negativo', f"""
WITH {inv}
SELECT count(*) FILTER (WHERE saldo_negativo) AS material_mes FROM inv""", TI, 'material_mes', 'n',
        'Hallazgo: 1.319 combinaciones material-mes con saldo negativo (se marcan, no se inventa un saldo inicial).')
    q('Inventario · Valor del saldo al cierre de cada mes', f"""
WITH {inv}
SELECT anio_mes AS mes, sum(valor_saldo_final) AS valor_saldo_final FROM inv GROUP BY 1 ORDER BY 1""", TI, 'line',
      {'graph.dimensions': ['mes'], 'graph.metrics': ['valor_saldo_final'], 'graph.x_axis.title_text': 'Mes', 'graph.y_axis.title_text': 'Pesos'},
      {'valor_saldo_final': 'pesos'}, 'Valor del saldo al cierre de cada mes (semiaditivo: suma entre materiales del mes).',
      {'mes': 'Mes', 'valor_saldo_final': 'Valor del saldo al cierre'})
    q('Inventario · Materiales con saldo negativo por mes', f"""
WITH {inv}
SELECT anio_mes AS mes, count(*) FILTER (WHERE saldo_negativo) AS materiales_saldo_negativo FROM inv GROUP BY 1 ORDER BY 1""", TI, 'bar',
      {'graph.dimensions': ['mes'], 'graph.metrics': ['materiales_saldo_negativo'], 'graph.x_axis.title_text': 'Mes',
       'graph.y_axis.title_text': 'Materiales'},
      {'materiales_saldo_negativo': 'n'}, 'Hallazgo: materiales con saldo negativo por mes (evidencia de que falta el saldo inicial).',
      {'mes': 'Mes', 'materiales_saldo_negativo': 'Materiales con saldo negativo'})
    q('Inventario · Saldo al cierre por material', f"""
WITH {inv},
     corte AS (SELECT DISTINCT ON (sk_material) * FROM inv ORDER BY sk_material, sk_fecha DESC)
SELECT m.codigo_material, corte.nombre_material, m.unidad_medida, m.stock_minimo,
       corte.anio_mes AS mes_corte, corte.saldo_final_cantidad AS saldo_cierre, corte.valor_saldo_final AS valor_cierre,
       (SELECT count(*) FROM inv x WHERE x.sk_material = corte.sk_material AND x.saldo_negativo) AS meses_saldo_negativo
  FROM corte JOIN dw.dim_material m ON m.sk_material = corte.sk_material
 ORDER BY meses_saldo_negativo DESC, corte.nombre_material""", TI, 'table', {},
      {'stock_minimo': 'n', 'saldo_cierre': 'n', 'valor_cierre': 'pesos', 'meses_saldo_negativo': 'n'},
      'Saldo al último mes del periodo por material y meses con saldo negativo. Clic en el material: abre su detalle.',
      {'codigo_material': 'Código', 'nombre_material': 'Material', 'unidad_medida': 'Unidad', 'stock_minimo': 'Stock mínimo',
       'mes_corte': 'Mes de corte', 'saldo_cierre': 'Saldo al cierre', 'valor_cierre': 'Valor al cierre',
       'meses_saldo_negativo': 'Meses con saldo negativo'})

    # ---------------- Objetivo 4 Impacto ambiental ----------------
    fxm, _ = desde('fact_residuo_rcd', 'x', T5, extra=('material',))
    q('Objetivo 4 · Toneladas de RCD por clase de residuo', f"""
SELECT dw.dim_material.categoria_residuo_rcd, round(sum(x.peso_kg) / 1000, 1) AS toneladas
  FROM {fxm}
 WHERE {wx}
 GROUP BY 1 ORDER BY 2 DESC""", T5, 'row',
      {'graph.dimensions': ['categoria_residuo_rcd'], 'graph.metrics': ['toneladas'], 'graph.show_values': True},
      {'toneladas': 't'}, 'Objetivo 4 · Toneladas de RCD por clase de residuo (Resolución 0472 de 2017).',
      {'categoria_residuo_rcd': 'Clase de residuo (Res. 0472)', 'toneladas': 'Toneladas RCD'})
    fxf, _ = desde('fact_residuo_rcd', 'x', T5, extra=('fecha',))
    q('Objetivo 4 · Toneladas de RCD por año y origen', f"""
SELECT dw.dim_fecha.anio::text AS anio,
       round(coalesce(sum(x.peso_kg) FILTER (WHERE k.clase_causa = 'Baja'), 0) / 1000, 1) AS rcd_bajas,
       round(coalesce(sum(x.peso_kg) FILTER (WHERE k.clase_causa = 'Mal estado'), 0) / 1000, 1) AS rcd_mal_estado
  FROM {fxf}
  JOIN dw.dim_causa k ON k.sk_causa = x.sk_causa
 WHERE {wx}
 GROUP BY 1 ORDER BY 1""", T5, 'bar',
      {'graph.dimensions': ['anio'], 'graph.metrics': ['rcd_bajas', 'rcd_mal_estado'], 'stackable.stack_type': 'stacked',
       'graph.show_values': True, 'graph.x_axis.title_text': 'Año', 'graph.y_axis.title_text': 'Toneladas'},
      {'rcd_bajas': 't', 'rcd_mal_estado': 't'}, 'Objetivo 4 · Toneladas de RCD por año: de bajas y de mal estado no recuperado.',
      {'rcd_bajas': 'RCD de bajas', 'rcd_mal_estado': 'RCD de mal estado'})
    q('Objetivo 4 · Toneladas de RCD por causa agrupada', f"""
SELECT k.causa_agrupada, round(sum(x.peso_kg) / 1000, 1) AS toneladas
  FROM {fx}
  JOIN dw.dim_causa k ON k.sk_causa = x.sk_causa
 WHERE {wx}
 GROUP BY 1 ORDER BY 2 DESC""", T5, 'row',
      {'graph.dimensions': ['causa_agrupada'], 'graph.metrics': ['toneladas'], 'graph.show_values': True},
      {'toneladas': 't'}, 'Objetivo 4 · Toneladas de RCD por causa agrupada.',
      {'causa_agrupada': 'Causa agrupada', 'toneladas': 'Toneladas RCD'})
    fbmat, _ = desde('fact_baja', 'b', T4, extra=('material',))
    fx4k, _ = desde('fact_residuo_rcd', 'x', T4)
    q('Objetivo 4 · Bajas: RCD frente al peso total', f"""
WITH rcd AS (SELECT coalesce(sum(x.peso_kg) FILTER (WHERE k.clase_causa = 'Baja'), 0) / 1000 AS bajas,
                    coalesce(sum(x.peso_kg) FILTER (WHERE k.clase_causa = 'Mal estado'), 0) / 1000 AS mal,
                    coalesce(sum(x.peso_kg), 0) / 1000 AS total
               FROM {fx4k}
               JOIN dw.dim_causa k ON k.sk_causa = x.sk_causa
              WHERE {wx4}),
     baj AS (SELECT coalesce(sum(b.cantidad * dw.dim_material.peso_kg_unidad), 0) / 1000 AS peso,
                    coalesce(sum(b.cantidad * dw.dim_material.peso_kg_unidad) FILTER (WHERE NOT k.genera_residuo_fisico), 0) / 1000 AS perdidas
               FROM {fbmat}
               JOIN dw.dim_causa k ON k.sk_causa = b.sk_causa
              WHERE {wb})
SELECT v.orden, v.clave, v.concepto, round(v.t, 1) AS toneladas, v.es_rcd
  FROM rcd, baj, LATERAL (VALUES
       (1, 'rcd_bajas',      'RCD de bajas (sin pérdidas ni robos)',                         rcd.bajas,  'Sí'),
       (2, 'rcd_mal_estado', 'RCD de mal estado no recuperado',                              rcd.mal,    'Sí'),
       (3, 'rcd_total',      'RCD totales = RCD de bajas + RCD de mal estado',               rcd.total,  'Sí'),
       (4, 'perdidas_robos', 'Pérdidas y robos (salen de la obra, no son RCD)',              baj.perdidas, 'No'),
       (5, 'peso_bajas',     'Peso de todas las bajas = RCD de bajas + pérdidas y robos',    baj.peso,   'No')) v(orden, clave, concepto, t, es_rcd)
 ORDER BY v.orden""", T4, 'table', {'table.columns': None},
      {'orden': 'n', 'toneladas': 't'},
      'Objetivo 4 · Desglose rotulado para que no se contradigan: 741,1 = 466,9 + 274,2 t de RCD; 601,5 = 466,9 + 134,6 t (peso de bajas, no RCD).',
      {'orden': '#', 'clave': 'Clave', 'concepto': 'Concepto', 'toneladas': 'Toneladas', 'es_rcd': '¿Es RCD?'})

    # ---------------- Detalle de material ----------------
    TM = ('material',)
    fid, wid = desde('fact_inventario_mensual', 'i', TM, extra=('fecha',))
    kpi('Detalle · Saldo al cierre (unidades)', f"""
SELECT sum(i.saldo_final_cantidad) AS saldo_cierre
  FROM {fid}
 WHERE {wid} AND i.sk_fecha = (SELECT max(sk_fecha) FROM dw.fact_inventario_mensual)""", TM, 'saldo_cierre', 'n',
        'Saldo del material en el último mes del snapshot (oct 2024).')
    unidades = []
    for etiqueta, h, a in [('Unidades recibidas', 'fact_recepcion', 'r'), ('Unidades despachadas a obra', 'fact_consumo_obra', 'c'),
                           ('Unidades dadas de baja', 'fact_baja', 'b'), ('Unidades en mal estado', 'fact_mal_estado', 'm')]:
        fh, wh = desde(h, a, TM)
        unidades.append(f"SELECT '{etiqueta}' AS movimiento, sum({a}.cantidad) AS cantidad, count(*) AS registros FROM {fh} WHERE {wh}")
    q('Detalle · Movimientos del material en sus unidades', '\nUNION ALL\n'.join(unidades), TM, 'table', {},
      {'cantidad': 'n', 'registros': 'n'}, 'Cantidades del material en su unidad de medida (no se suman entre materiales distintos).',
      {'movimiento': 'Movimiento', 'cantidad': 'Cantidad', 'registros': 'Registros'})
    q('Detalle · Saldo al cierre de cada mes (unidades)', f"""
SELECT dw.dim_fecha.anio_mes AS mes, sum(i.saldo_final_cantidad) AS saldo_cierre
  FROM {fid}
 WHERE {wid}
 GROUP BY 1 ORDER BY 1""", TM, 'line',
      {'graph.dimensions': ['mes'], 'graph.metrics': ['saldo_cierre'], 'graph.x_axis.title_text': 'Mes', 'graph.y_axis.title_text': 'Unidades'},
      {'saldo_cierre': 'n'}, 'Saldo al cierre de cada mes en las unidades del material (negativo = falta el saldo inicial).',
      {'mes': 'Mes', 'saldo_cierre': 'Saldo al cierre (unidades)'})
    return P


# ---------------------------------------------------------------------------
# 4. Tableros
# ---------------------------------------------------------------------------
PARAM = {
    'anio': {'name': 'Año', 'slug': 'anio', 'type': 'string/=', 'sectionId': 'string'},
    'etapa': {'name': 'Etapa constructiva', 'slug': 'etapa', 'type': 'string/=', 'sectionId': 'string'},
    'torre': {'name': 'Torre o zona', 'slug': 'torre', 'type': 'string/=', 'sectionId': 'string'},
    'categoria': {'name': 'Categoría de material', 'slug': 'categoria', 'type': 'string/=', 'sectionId': 'string'},
    'proveedor': {'name': 'Proveedor', 'slug': 'proveedor', 'type': 'string/=', 'sectionId': 'string'},
    'material': {'name': 'Material', 'slug': 'material', 'type': 'string/=', 'sectionId': 'string'},
}
# Un filtro de tablero puede alimentar etiquetas de distinto nombre (vista mart con columnas propias).
ALIAS_TAG = {'etapa': ('etapa', 'v_etapa'), 'torre': ('torre', 'v_torre')}


def texto(md, ancho=24, alto=2):
    return {'texto': md, 'w': ancho, 'h': alto}


def tarjeta(nombre, ancho=12, alto=7, clic=None):
    return {'card': nombre, 'w': ancho, 'h': alto, 'clic': clic}


def tableros():
    """Cada tablero: nombre, descripción, filtros y filas de tarjetas (se acomodan en una cuadrícula de 24)."""
    K = lambda n, w=8: tarjeta(n, w, 3)  # noqa: E731
    sin_filtros = '_Las tablas de conciliación y bitácora son del periodo completo (no dependen de los filtros)._'
    return [
        {'nombre': 'Detalle de material', 'filtros': ['material'],
         'descripcion': 'Detalle de un material (se abre con clic en un material de los tableros 2, 4 y 6). Solo recibe el filtro del material.',
         'filas': [
             [texto('## Detalle de material\nElija un material en el filtro o llegue aquí con clic sobre un material en *Abastecimiento*, '
                    '*Causas y materiales* o *Inventario*. Sin material elegido muestra el total del almacén.')],
             [K('KPI · Valor recibido', 6), K('KPI · Valor de salidas a obra', 6), K('KPI · Costo de bajas', 6), K('KPI · Valor en mal estado', 6)],
             [K('KPI · Índice de mal estado (valor)', 6), K('KPI · Toneladas RCD', 6), K('Detalle · Saldo al cierre (unidades)', 6),
              K('KPI · Registros de baja', 6)],
             [tarjeta('Detalle · Movimientos del material en sus unidades', 10, 6), tarjeta('Detalle · Saldo al cierre de cada mes (unidades)', 14, 6)],
             [tarjeta('PN-03 · Costo de bajas por causa agrupada', 12, 6), tarjeta('PN-04 · Recibido vs. mal estado por proveedor', 12, 6)],
         ]},
        {'nombre': 'Resumen ejecutivo', 'filtros': ['anio', 'etapa', 'torre', 'categoria'],
         'descripcion': 'PN-01 impacto financiero · PN-04 calidad de proveedores · Objetivo 4 RCD · PN-05 evolución comparable.',
         'filas': [
             [texto('## Resumen ejecutivo · Almacén Torres de Milano (jul 2021 – oct 2024)\n'
                    'PN-01 impacto financiero · PN-04 calidad de proveedores · Objetivo 4 RCD · PN-05 evolución comparable. '
                    'Fuente: PostgreSQL 18 (constelación `dw`), en vivo.')],
             [K('KPI · Costo de bajas', 6), K('KPI · % mermas', 6), K('KPI · Valor en mal estado', 6), K('KPI · Índice de mal estado (valor)', 6)],
             [K('KPI · Costo de desperdicio', 8), K('KPI · % bajas origen almacén', 8), K('KPI · Toneladas RCD', 8)],
             [tarjeta('PN-05 · Promedio mensual de bajas por año'), tarjeta('PN-03 · Costo de bajas por causa agrupada')],
             [tarjeta('PN-01 · Costo de desperdicio por año'), tarjeta('PN-02 · Costo de bajas por torre o zona')],
         ]},
        {'nombre': 'Abastecimiento y proveedores', 'filtros': ['anio', 'etapa', 'categoria', 'proveedor'],
         'descripcion': 'PN-04 · Recibido vs. mal estado por proveedor y por material (drill-across recepción × mal estado).',
         'filas': [
             [texto('## Abastecimiento y proveedores\nPN-04 · Recibido vs. mal estado por proveedor y material (drill-across). '
                    'Clic en un proveedor del gráfico: filtra el tablero. Clic en un material de la tabla: abre su detalle.')],
             [K('KPI · Valor recibido'), K('KPI · Valor en mal estado'), K('KPI · Índice de mal estado (valor)')],
             [K('KPI · Índice de mal estado (eventos)'), K('KPI · Devolución efectiva'), K('KPI · % recepciones con observaciones')],
             [tarjeta('PN-04 · Índice de mal estado por proveedor', 10, 7, 'proveedor'), tarjeta('PN-04 · Recibido vs. mal estado por proveedor', 14, 7)],
             [tarjeta('PN-04 · Acción tomada con el material en mal estado', 8, 7), tarjeta('PN-04 · Valor en mal estado por motivo', 8, 7),
              tarjeta('PN-04 · Recibido vs. mal estado por material', 8, 7, 'material')],
         ]},
        {'nombre': 'Consumo y mermas por etapa y torre', 'filtros': ['anio', 'etapa', 'torre', 'categoria'],
         'descripcion': 'PN-02 · ¿Dónde se concentra el desperdicio? Consumo × bajas por etapa, torre y piso.',
         'filas': [
             [texto('## Consumo y mermas por etapa, torre y piso\nPN-02 · ¿Dónde se concentra el desperdicio? '
                    '% de mermas = costo de bajas ÷ valor de salidas (drill-across por la ubicación conformada).')],
             [K('KPI · Valor de salidas a obra'), K('KPI · Costo de bajas'), K('KPI · % mermas')],
             [K('KPI · Registros de baja'), K('KPI · Costo de desperdicio'), K('KPI · Desperdicio sin uso parcial')],
             [tarjeta('PN-02 · Costo de bajas: etapa × torre o zona', 14, 6), tarjeta('PN-02 · % de mermas por torre o zona', 10, 6)],
             [tarjeta('PN-02 · Salidas a obra: piso × torre o zona', 14, 8), tarjeta('PN-02 · Mermas por etapa y torre (vista mart)', 10, 8)],
         ]},
        {'nombre': 'Causas y materiales', 'filtros': ['anio', 'etapa', 'categoria'],
         'descripcion': 'PN-03 · Pareto de causas, categorías, motivos y materiales con mayor costo de bajas.',
         'filas': [
             [texto('## Causas y materiales de las bajas\nPN-03 · Pareto de causas, categorías y materiales con mayor costo. '
                    'Clic en un material del Top 10: abre su detalle.')],
             [K('KPI · Costo de bajas', 6), K('KPI · % bajas origen almacén', 6), K('KPI · Registros de baja', 6), K('KPI · % mermas', 6)],
             [tarjeta('PN-03 · Pareto de causas agrupadas', 14, 7), tarjeta('PN-03 · Costo de bajas por categoría de material', 10, 7)],
             [tarjeta('PN-03 · Top 10 materiales por costo de bajas', 12, 7, 'material'), tarjeta('PN-03 · Costo de bajas por motivo', 12, 7)],
             [tarjeta('PN-03 · Pareto de motivos de baja (vista mart)', 24, 6)],
         ]},
        {'nombre': 'Evolución temporal', 'filtros': ['etapa', 'torre', 'categoria'],
         'descripcion': 'PN-05 · Años con meses parciales: se compara el promedio mensual (costo ÷ meses con registro), no el total anual.',
         'filas': [
             [texto('## Evolución temporal comparable\nPN-05 · 2021 (6 meses), 2022 (8), 2023 (12) y 2024 (6): se compara el **promedio mensual** '
                    '(costo ÷ meses con registro), no el total anual.')],
             [tarjeta('PN-05 · Promedio mensual de bajas por año', 12, 7), tarjeta('PN-05 · Promedio mensual en mal estado por año', 12, 7)],
             [tarjeta('PN-05 · Costo de bajas por mes', 24, 6)],
             [tarjeta('PN-05 · Variación comparable del promedio mensual', 24, 5)],
         ]},
        {'nombre': 'Inventario', 'filtros': ['anio', 'categoria', 'material'],
         'descripcion': 'Snapshot mensual semiaditivo; hallazgo de saldos negativos (la fuente no trae saldo inicial).',
         'filas': [
             [texto('## Inventario mensual (snapshot)\nSaldo semiaditivo al cierre (último mes del periodo). La fuente no trae saldo inicial: '
                    'los saldos negativos lo evidencian (**se marcan, no se inventan**). Clic en un material: abre su detalle.')],
             [K('KPI · Mes de corte del inventario'), K('KPI · Valor del saldo al cierre'), K('KPI · Bajo stock mínimo al cierre')],
             [K('KPI · Materiales con saldo negativo al cierre'), K('KPI · Materiales con saldo negativo (algún mes)'),
              K('KPI · Material-mes con saldo negativo')],
             [tarjeta('Inventario · Valor del saldo al cierre de cada mes'), tarjeta('Inventario · Materiales con saldo negativo por mes')],
             [tarjeta('Inventario · Saldo al cierre por material', 24, 8, 'material')],
         ]},
        {'nombre': 'Impacto ambiental', 'filtros': ['anio', 'etapa', 'categoria'],
         'descripcion': 'Objetivo 4 · RCD estimados (Resolución 0472 de 2017); RCD frente al peso total de las bajas.',
         'filas': [
             [texto('## Impacto ambiental: RCD estimados\nObjetivo 4 · Prevención en el origen (Resolución 0472 de 2017). '
                    'RCD = bajas por daño, deterioro, merma, rotura y vencimiento + mal estado no recuperado, × peso por unidad.')],
             [K('KPI · Toneladas RCD'), K('KPI · RCD de bajas (t)'), K('KPI · RCD de mal estado no recuperado (t)')],
             [K('KPI · RCD prevenibles (t)'), K('KPI · Volquetas equivalentes'), K('KPI · RCD promedio mensual (t)')],
             [tarjeta('Objetivo 4 · Bajas: RCD frente al peso total', 14, 5),
              texto('### No confundir (sin filtros)\n**741,1 t** de RCD = **466,9 t** RCD de bajas + **274,2 t** mal estado no recuperado.\n\n'
                    '**601,5 t** = peso de todas las bajas = **466,9 t** + **134,6 t** de pérdidas y robos, que **no son RCD** '
                    '(salen de la obra, no quedan como residuo).', 10, 5)],
             [tarjeta('Objetivo 4 · Toneladas de RCD por clase de residuo', 9, 7), tarjeta('Objetivo 4 · Toneladas de RCD por año y origen', 7, 7),
              tarjeta('Objetivo 4 · Toneladas de RCD por causa agrupada', 8, 7)],
         ]},
        {'nombre': 'Calidad del dato y conciliación', 'filtros': ['anio', 'etapa'],
         'descripcion': 'Banderas de calidad (dim_calidad) y conciliación contra Kardex_Resumen, Resumen_Etapas y Resumen_Torres (stg.control_etl).',
         'filas': [
             [texto('## Calidad del dato y conciliación\nNingún registro se excluye: los problemas se marcan. '
                    'Conciliación leída de `stg.control_etl` y recalculada en SQL (`mart.v_conciliacion_resumen`). ' + sin_filtros)],
             [K('KPI · Movimientos'), K('KPI · % confianza alta'), K('KPI · Cantidad atípica')],
             [K('KPI · Factura no trazable'), K('KPI · Controles conformes'), K('KPI · Diferencia total de conciliación')],
             [tarjeta('Calidad · Conciliación contra las hojas resumen', 14, 4), tarjeta('Calidad · Movimientos por proceso y nivel de confianza', 10, 8)],
             [tarjeta('Calidad · Conciliación recalculada en SQL (vista mart)', 14, 4)],
             [tarjeta('Calidad · Registros marcados por regla y proceso', 24, 5)],
             [tarjeta('Calidad · Bitácora de reglas de calidad del ETL', 24, 7)],
         ]},
    ]


# ---------------------------------------------------------------------------
# 5. Creación / actualización
# ---------------------------------------------------------------------------
def coleccion():
    for c in api('GET', '/api/collection'):
        if c.get('name') == COLECCION and not c.get('archived') and c.get('personal_owner_id') is None:
            return c['id']
    return api('POST', '/api/collection', {'name': COLECCION, 'color': '#509EE3',
                                           'description': 'Tablero del almacén Torres de Milano (equivalente al PBIP de Power BI).'})['id']


def contenido(col):
    r = api('GET', f'/api/collection/{col}/items')
    r = r.get('data', r)
    return ({i['name']: i['id'] for i in r if i['model'] == 'card'},
            {i['name']: i['id'] for i in r if i['model'] == 'dashboard'})


def tag_id(nombre):
    return str(uuid.uuid5(uuid.NAMESPACE_URL, 'torres-milano/' + nombre))


def guardar_preguntas(db, col, campos, lista, existentes):
    ids = {}
    for p in lista:
        tags = {}
        for t in p['tags']:
            if t == 'anio':
                tags[t] = {'id': tag_id(t), 'name': t, 'display-name': ETIQUETA[t], 'type': 'text', 'required': False}
            else:
                tags[t] = {'id': tag_id(t), 'name': t, 'display-name': ETIQUETA[t], 'type': 'dimension',
                           'dimension': ['field', campos[t], None], 'widget-type': 'string/=', 'required': False}
        viz = dict(p['viz'])
        cs = {}
        for col_name, f in p['formatos'].items():
            cs[json.dumps(['name', col_name], separators=(',', ':'))] = FORMATOS[f]()
        for col_name, titulo in p['titulos'].items():
            cs.setdefault(json.dumps(['name', col_name], separators=(',', ':')), {})['column_title'] = titulo
        if cs:
            viz['column_settings'] = cs
        viz = {k: v for k, v in viz.items() if v is not None}
        cuerpo = {'name': p['nombre'], 'description': p['descripcion'], 'display': p['display'], 'collection_id': col,
                  'type': 'question', 'visualization_settings': viz,
                  'dataset_query': {'type': 'native', 'database': db,
                                    'native': {'query': p['sql'], 'template-tags': tags}}}
        if p['nombre'] in existentes:
            cid = existentes[p['nombre']]
            api('PUT', f'/api/card/{cid}', cuerpo)
        else:
            cid = api('POST', '/api/card', cuerpo)['id']
        ids[p['nombre']] = cid
    paso(f'{len(ids)} preguntas SQL guardadas en la colección')
    return ids


def guardar_tableros(col, cards_ids, preguntas_def, existentes, proveedores_reales, anios):
    tags_de = {p['nombre']: p['tags'] for p in preguntas_def}
    ids = {}
    for t in tableros():
        if t['nombre'] in existentes:
            ids[t['nombre']] = existentes[t['nombre']]
        else:
            ids[t['nombre']] = api('POST', '/api/dashboard', {'name': t['nombre'], 'collection_id': col,
                                                               'description': t['descripcion']})['id']
    detalle = ids['Detalle de material']
    resumen = []
    for t in tableros():
        did = ids[t['nombre']]
        params = []
        for f in t['filtros']:
            p = dict(PARAM[f], id=f'p_{f}')
            if f == 'proveedor':  # solo proveedores reales (sin el miembro -1 «No aplica»)
                p.update(values_query_type='list', values_source_type='static-list',
                         values_source_config={'values': proveedores_reales})
            elif f == 'anio':  # años con movimientos, leídos de la base
                p.update(values_query_type='list', values_source_type='static-list',
                         values_source_config={'values': anios})
            params.append(p)
        dashcards, fila, n = [], 0, 0
        for grupo in t['filas']:
            colx, alto = 0, 0
            for item in grupo:
                n += 1
                base = {'id': -n, 'row': fila, 'col': colx, 'size_x': item['w'], 'size_y': item['h'], 'series': [],
                        'parameter_mappings': []}
                if 'texto' in item:
                    base.update(card_id=None, visualization_settings={
                        'virtual_card': {'name': None, 'display': 'text', 'visualization_settings': {}, 'dataset_query': {}, 'archived': False},
                        'text': item['texto']})
                else:
                    cid = cards_ids[item['card']]
                    vs = {}
                    for prefijo in ('KPI · ', 'Detalle · '):  # título corto en la tarjeta del tablero
                        if item['card'].startswith(prefijo):
                            vs['card.title'] = item['card'][len(prefijo):]
                    for f in t['filtros']:
                        for tag in ALIAS_TAG.get(f, (f,)):
                            if tag in tags_de[item['card']]:
                                clase = 'variable' if tag == 'anio' else 'dimension'
                                base['parameter_mappings'].append({'parameter_id': f'p_{f}', 'card_id': cid,
                                                                   'target': [clase, ['template-tag', tag]]})
                    if item['clic'] == 'material':
                        vs['column_settings'] = {json.dumps(['name', 'nombre_material'], separators=(',', ':')): {'click_behavior': {
                            'type': 'link', 'linkType': 'dashboard', 'targetId': detalle,
                            'parameterMapping': {'p_material': {'id': 'p_material',
                                                                'source': {'type': 'column', 'id': 'nombre_material', 'name': 'nombre_material'},
                                                                'target': {'type': 'parameter', 'id': 'p_material'}}}}}}
                    elif item['clic'] == 'proveedor':
                        vs['click_behavior'] = {'type': 'crossfilter', 'parameterMapping': {'p_proveedor': {
                            'id': 'p_proveedor', 'source': {'type': 'column', 'id': 'proveedor', 'name': 'proveedor'},
                            'target': {'type': 'parameter', 'id': 'p_proveedor'}}}}
                    base.update(card_id=cid, visualization_settings=vs)
                dashcards.append(base)
                colx += item['w']
                alto = max(alto, item['h'])
            assert colx <= 24, f"{t['nombre']}: fila de {colx} columnas"
            fila += alto
        api('PUT', f'/api/dashboard/{did}', {'name': t['nombre'], 'description': t['descripcion'], 'parameters': params,
                                              'dashcards': dashcards, 'width': 'full', 'auto_apply_filters': True})
        resumen.append(f"{t['nombre']} (id {did}): {sum(1 for d in dashcards if d['card_id'])} tarjetas, filtros {', '.join(t['filtros'])}")
    for r in resumen:
        paso('tablero ' + r)
    return ids


def pagina_inicio(dashboard_id):
    """Al entrar a Metabase se abre el tablero «Resumen ejecutivo» y no la página de ejemplos."""
    api('PUT', '/api/setting/custom-homepage-dashboard', {'value': dashboard_id})
    api('PUT', '/api/setting/custom-homepage', {'value': True})
    paso(f'página de inicio: tablero «Resumen ejecutivo» (id {dashboard_id})')


def main():
    esperar_metabase()
    iniciar_sesion()
    ajustes()
    db, tablas = base_datos()
    campos = campos_filtro(tablas)
    proveedores = consulta(db, 'SELECT nombre_proveedor FROM dw.dim_proveedor WHERE sk_proveedor > 0 ORDER BY 1')
    anios = consulta(db, 'SELECT DISTINCT d.anio::text FROM dw.dim_fecha d JOIN (SELECT sk_fecha FROM dw.fact_recepcion '
                         'UNION SELECT sk_fecha FROM dw.fact_consumo_obra UNION SELECT sk_fecha FROM dw.fact_baja '
                         'UNION SELECT sk_fecha FROM dw.fact_mal_estado) f USING (sk_fecha) ORDER BY 1')
    col = coleccion()
    paso(f'colección «{COLECCION}» (id {col})')
    cards_exist, dash_exist = contenido(col)
    lista = preguntas()
    cards_ids = guardar_preguntas(db, col, campos, lista, cards_exist)
    dash_ids = guardar_tableros(col, cards_ids, lista, dash_exist, proveedores, anios)
    pagina_inicio(dash_ids['Resumen ejecutivo'])
    print(f'Listo: {URL}/collection/{col}')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except ErrorApi as e:
        print(f'ERROR: {e}', file=sys.stderr)
        sys.exit(1)
