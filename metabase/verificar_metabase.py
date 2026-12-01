#!/usr/bin/env python3
"""Prueba de aceptación del tablero de Metabase (Torres de Milano).

Consulta la API REST de Metabase (endpoint de ejecución de preguntas
POST /api/card/:id/query y el de tarjetas de tablero) y comprueba:

  1. Que las preguntas KPI de la colección «Torres de Milano» devuelven las cifras
     del documento (decisión D4) y los valores esperados del LEEME del PBIP.
  2. Que cada tarjeta de cada tablero de la colección se ejecuta sin error.
  3. Que los filtros de tablero están conectados: con Año = 2024 el costo de bajas
     del Resumen ejecutivo cambia y coincide con el costo 2024 de la tabla PN-05.
  4. Que cada filtro de cada tablero, en cada etiqueta a la que está conectado (incluidas
     las etiquetas propias de la vista mart, v_etapa y v_torre), cambia el resultado de al
     menos una de sus tarjetas.
  5. Que las cifras filtradas que citan las leyendas de metabase/README.md (361.654.850;
     49,4 %; 41,3 %; 35,2 %) coinciden con SQL independiente ejecutado en PostgreSQL.
  6. Que los clics de detalle (material → «Detalle de material») y el filtro cruzado
     (proveedor) están definidos en las tarjetas esperadas.
  7. Que Metabase se conecta con el rol de solo lectura torres_lectura, sin permiso para
     tablas temporales, y que un UPDATE enviado por Metabase es rechazado POR PERMISOS
     (SQLSTATE 42501 o 25006; cualquier otro error es falla) y la fila no cambia (se compara
     xmin y el contenido de la fila antes y después, en PostgreSQL). El UPDATE lleva WHERE false:
     aunque el rol pudiera escribir, no modificaría ninguna fila.
  8. Que la página de inicio de Metabase es el tablero «Resumen ejecutivo» (ajustes
     custom-homepage y custom-homepage-dashboard), no los ejemplos de fábrica.

Solo usa la biblioteca estándar. Termina con código 1 si alguna comprobación falla.

    python3 -I metabase/verificar_metabase.py

Variables opcionales: TM_MB_URL (por defecto http://127.0.0.1:${TM_MB_PUERTO:-3000}),
TM_MB_EMAIL, TM_MB_PASSWORD. El SQL independiente usa, en este orden: TM_PSQL (comando psql
completo), un psql local si existe PGHOST, o el psql del contenedor torres_milano_postgres.
"""
import json
import os
import shlex
import shutil
import subprocess
import sys
import urllib.error
import urllib.request
from decimal import Decimal

URL = os.environ.get('TM_MB_URL', f"http://127.0.0.1:{os.environ.get('TM_MB_PUERTO', '3000')}").rstrip('/')
EMAIL = os.environ.get('TM_MB_EMAIL', 'admin@torresmilano.com')
CLAVE = os.environ.get('TM_MB_PASSWORD', 'torres2024')
COLECCION = 'Torres de Milano'
TIEMPO = 60  # segundos por petición

# (pregunta, columna, valor esperado). Porcentajes y toneladas con 1 decimal.
KPI = [
    ('KPI · Costo de bajas', 'costo_bajas', Decimal('1099574450')),
    ('KPI · % mermas', 'pct_mermas', Decimal('5.7')),
    ('KPI · Valor en mal estado', 'valor_mal_estado', Decimal('4930346924')),
    ('KPI · Índice de mal estado (valor)', 'indice_mal_estado', Decimal('22.1')),
    ('KPI · Índice de mal estado (eventos)', 'indice_mal_estado_eventos', Decimal('18.4')),
    ('KPI · Devolución efectiva', 'devolucion_efectiva', Decimal('69.6')),
    ('KPI · % bajas origen almacén', 'pct_bajas_origen_almacen', Decimal('80.6')),
    ('KPI · Toneladas RCD', 'toneladas_rcd', Decimal('741.1')),
    ('KPI · Costo de desperdicio', 'costo_desperdicio', Decimal('2596186336')),
    ('KPI · Valor recibido', 'valor_recibido', Decimal('22260943735')),
    ('KPI · Valor de salidas a obra', 'valor_salidas', Decimal('19235416493')),
    ('KPI · Movimientos', 'movimientos', Decimal('20000')),
    ('KPI · % confianza alta', 'pct_confianza_alta', Decimal('89.5')),
    ('KPI · Cantidad atípica', 'registros', Decimal('1343')),
    ('KPI · Factura no trazable', 'registros', Decimal('698')),
    ('KPI · RCD de bajas (t)', 'toneladas', Decimal('466.9')),
    ('KPI · RCD de mal estado no recuperado (t)', 'toneladas', Decimal('274.2')),
    ('KPI · Material-mes con saldo negativo', 'material_mes', Decimal('1319')),
    ('KPI · Materiales con saldo negativo (algún mes)', 'materiales', Decimal('100')),
    ('KPI · Valor del saldo al cierre', 'valor_saldo_cierre', Decimal('1994058150')),
    ('KPI · Diferencia total de conciliación', 'diferencia', Decimal('0')),
]

# (pregunta, columna llave, valor llave, columna, esperado)
FILAS = [
    ('PN-05 · Variación comparable del promedio mensual', 'anio', '2024', 'promedio_mensual_m', Decimal('67.4')),
    ('PN-05 · Variación comparable del promedio mensual', 'anio', '2024', 'veces_vs_primer_anio', Decimal('4.2')),
    ('PN-05 · Variación comparable del promedio mensual', 'anio', '2021', 'promedio_mensual_m', Decimal('16.0')),
    ('Objetivo 4 · Bajas: RCD frente al peso total', 'clave', 'rcd_bajas', 'toneladas', Decimal('466.9')),
    ('Objetivo 4 · Bajas: RCD frente al peso total', 'clave', 'rcd_mal_estado', 'toneladas', Decimal('274.2')),
    ('Objetivo 4 · Bajas: RCD frente al peso total', 'clave', 'perdidas_robos', 'toneladas', Decimal('134.6')),
    ('Objetivo 4 · Bajas: RCD frente al peso total', 'clave', 'peso_bajas', 'toneladas', Decimal('601.5')),
    ('Objetivo 4 · Bajas: RCD frente al peso total', 'clave', 'rcd_total', 'toneladas', Decimal('741.1')),
    ('Calidad · Conciliación contra las hojas resumen', 'fuente', 'Kardex_Resumen', 'conciliadas', '114 / 114'),
    ('Calidad · Conciliación contra las hojas resumen', 'fuente', 'Resumen_Etapas', 'conciliadas', '4 / 4'),
    ('Calidad · Conciliación contra las hojas resumen', 'fuente', 'Resumen_Torres', 'conciliadas', '7 / 7'),
]

NOMBRE_BD = 'Torres de Milano (PostgreSQL 18)'
ROL_LECTURA = 'torres_lectura'
# UPDATE sin efectos aunque el rol pudiera escribir (WHERE false: ninguna fila). PostgreSQL revisa
# los permisos y el modo de solo lectura antes de ejecutar, así que el rol de solo lectura lo rechaza
# con SQLSTATE 42501 (insufficient_privilege) o 25006 (read_only_sql_transaction).
FILA_PRUEBA = 'orden = (SELECT min(orden) FROM stg.control_etl)'
DML_PRUEBA = ('WITH x AS (UPDATE stg.control_etl SET conforme = conforme WHERE false RETURNING 1) '
              'SELECT count(*) AS filas FROM x')
SQLSTATE_RECHAZO = {'42501', '25006'}
MARCAS_RECHAZO = ('permission denied', 'read-only transaction')  # solo si la respuesta no trae SQLSTATE
HUELLA_FILA = f"SELECT t.xmin::text || ' ' || md5(t::text) FROM stg.control_etl t WHERE {FILA_PRUEBA}"

# Valor de prueba de cada filtro de tablero (por slug).
VALOR_FILTRO = {'anio': '2024', 'etapa': 'Etapa 3', 'torre': 'Torre A', 'categoria': 'Acero y Refuerzo',
                'proveedor': 'Construnorte', 'material': 'Planta eléctrica de emergencia 60kW'}


def _sql_filtrado(hecho, where, expr='sum(f.valor_total)'):
    return (f'SELECT {expr} FROM dw.{hecho} f JOIN dw.dim_fecha d USING (sk_fecha) '
            f'JOIN dw.dim_ubicacion u USING (sk_ubicacion) JOIN dw.dim_proveedor p USING (sk_proveedor) WHERE {where}'
            if hecho != 'fact_baja' else
            f'SELECT {expr} FROM dw.{hecho} f JOIN dw.dim_fecha d USING (sk_fecha) '
            f'JOIN dw.dim_ubicacion u USING (sk_ubicacion) WHERE {where}')


def _sql_indice(where):
    return (f"SELECT round(100 * ({_sql_filtrado('fact_mal_estado', where)})::numeric / "
            f"nullif(({_sql_filtrado('fact_recepcion', where)})::numeric, 0), 1)")


# Cifras filtradas citadas en las leyendas de metabase/README.md:
# (leyenda, tablero, pregunta, columna, filtros, cifra de la leyenda, SQL independiente)
LEYENDAS = [
    ('Figura 11 · costo de bajas (2024, Etapa 3)', 'Resumen ejecutivo', 'KPI · Costo de bajas', 'costo_bajas',
     {'anio': '2024', 'etapa': 'Etapa 3'}, Decimal('361654850'),
     _sql_filtrado('fact_baja', "d.anio = 2024 AND u.etapa_constructiva = 'Etapa 3'")),
    ('Figura 11 · índice de mal estado (2024, Etapa 3)', 'Resumen ejecutivo', 'KPI · Índice de mal estado (valor)',
     'indice_mal_estado', {'anio': '2024', 'etapa': 'Etapa 3'}, Decimal('49.4'),
     _sql_indice("d.anio = 2024 AND u.etapa_constructiva = 'Etapa 3'")),
    ('Figura 12 · índice de mal estado (2023, Construnorte)', 'Abastecimiento y proveedores',
     'KPI · Índice de mal estado (valor)', 'indice_mal_estado', {'anio': '2023', 'proveedor': 'Construnorte'},
     Decimal('41.3'), _sql_indice("d.anio = 2023 AND p.nombre_proveedor = 'Construnorte'")),
    ('Figura 16 · índice de mal estado (filtro cruzado Construnorte)', 'Abastecimiento y proveedores',
     'KPI · Índice de mal estado (valor)', 'indice_mal_estado', {'proveedor': 'Construnorte'},
     Decimal('35.2'), _sql_indice("p.nombre_proveedor = 'Construnorte'")),
]

# Clics definidos: (tablero, pregunta, tipo, filtro destino)
CLICS = [
    ('Abastecimiento y proveedores', 'PN-04 · Índice de mal estado por proveedor', 'crossfilter', 'proveedor'),
    ('Abastecimiento y proveedores', 'PN-04 · Recibido vs. mal estado por material', 'link', 'material'),
    ('Causas y materiales', 'PN-03 · Top 10 materiales por costo de bajas', 'link', 'material'),
    ('Inventario', 'Inventario · Saldo al cierre por material', 'link', 'material'),
]

TABLEROS = [
    'Resumen ejecutivo',
    'Abastecimiento y proveedores',
    'Consumo y mermas por etapa y torre',
    'Causas y materiales',
    'Evolución temporal',
    'Inventario',
    'Impacto ambiental',
    'Calidad del dato y conciliación',
    'Detalle de material',
]


class Fallo(Exception):
    def __init__(self, mensaje, cuerpo=None):
        super().__init__(mensaje)
        self.cuerpo = cuerpo  # cuerpo de la respuesta HTTP de error, si lo hubo


def pedir(metodo, ruta, cuerpo=None, sesion=None):
    datos = None if cuerpo is None else json.dumps(cuerpo).encode()
    req = urllib.request.Request(URL + ruta, data=datos, method=metodo)
    req.add_header('Content-Type', 'application/json')
    if sesion:
        req.add_header('X-Metabase-Session', sesion)
    try:
        with urllib.request.urlopen(req, timeout=TIEMPO) as r:
            texto = r.read().decode()
    except urllib.error.HTTPError as e:
        cuerpo = e.read().decode()
        raise Fallo(f'{metodo} {ruta} → HTTP {e.code}: {cuerpo[:300]}', cuerpo) from None
    except urllib.error.URLError as e:
        raise Fallo(f'{metodo} {ruta} → sin conexión con Metabase ({e.reason})') from None
    return json.loads(texto) if texto else None


def comando_psql():
    if os.environ.get('TM_PSQL'):
        return shlex.split(os.environ['TM_PSQL'])
    if shutil.which('psql') and os.environ.get('PGHOST'):
        return ['psql']
    return ['docker', 'exec', '-i', os.environ.get('TM_PG_CONTENEDOR', 'torres_milano_postgres'),
            'psql', '-U', 'torres', '-d', 'torres_milano']


def sql_independiente(consulta):
    """Un valor numérico calculado directamente en PostgreSQL (sin pasar por Metabase)."""
    texto = sql_texto(consulta)
    try:
        valor = Decimal(texto)
    except ArithmeticError:
        valor = None
    if valor is None or not valor.is_finite():
        raise Fallo(f'PostgreSQL devolvió {texto!r} (vacío, NULL o no numérico) para: {consulta[:120]}')
    return valor


def sql_texto(consulta):
    """Un valor escalar (texto) calculado directamente en PostgreSQL."""
    try:
        r = subprocess.run(comando_psql() + ['-X', '-q', '-At', '-v', 'ON_ERROR_STOP=1', '-c', consulta],
                           capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise Fallo(f'no se pudo ejecutar psql: {e}') from None
    if r.returncode != 0:
        raise Fallo(f'psql terminó con código {r.returncode}: {r.stderr.strip()[:300]}')
    return r.stdout.strip()


def huella(filas_resultado):
    """Resultado sin depender del orden de las filas (para comparar con y sin filtro)."""
    return sorted(json.dumps(f, sort_keys=True, default=str) for f in filas_resultado)


def mapeos(d):
    """Agrupa los mapeos del tablero por (slug, etiqueta). Los mapeos con forma inesperada,
    hacia filtros inexistentes o con un slug sin valor de prueba se devuelven como problemas."""
    por_id = {p.get('id'): p for p in d.get('parameters') or []}
    grupos, problemas, mapeados = {}, [], set()
    for dc in d.get('dashcards') or []:
        tarjeta = (dc.get('card') or {}).get('name', f"tarjeta {dc.get('id')}")
        for m in dc.get('parameter_mappings') or []:
            p = por_id.get(m.get('parameter_id'))
            destino = m.get('target')
            if p is not None:
                mapeados.add(p.get('slug'))
            if p is None:
                problemas.append(f"«{tarjeta}»: mapeo hacia el filtro inexistente {m.get('parameter_id')!r}")
            elif not (isinstance(destino, list) and len(destino) >= 2 and isinstance(destino[1], list)
                      and len(destino[1]) >= 2 and destino[1][0] == 'template-tag'):
                problemas.append(f'«{tarjeta}»: mapeo de «{p.get("slug")}» con destino inesperado {destino!r}')
            elif p.get('slug') not in VALOR_FILTRO:
                problemas.append(f'«{tarjeta}»: filtro «{p.get("slug")}» sin valor de prueba')
            else:
                grupos.setdefault((p['slug'], destino[1][1]), []).append(dc)
    return grupos, problemas, mapeados


def filas(resultado):
    if resultado.get('status') != 'completed' or resultado.get('error'):
        raise Fallo(f"la consulta falló: {resultado.get('error') or resultado.get('status')}")
    cols = [c['name'] for c in resultado['data']['cols']]
    return [dict(zip(cols, f)) for f in resultado['data']['rows']]


def igual(obtenido, esperado):
    if isinstance(esperado, Decimal):
        return obtenido is not None and Decimal(str(obtenido)) == esperado
    return str(obtenido) == esperado


def main():
    resultados = []

    def comprobar(nombre, funcion):
        try:
            detalle = funcion()
            resultados.append((True, nombre, detalle or ''))
        except Exception as e:  # cada comprobación se registra y se sigue
            resultados.append((False, nombre, str(e)))

    estado = {}

    def iniciar():
        estado['s'] = pedir('POST', '/api/session', {'username': EMAIL, 'password': CLAVE})['id']
        items = pedir('GET', '/api/collection', sesion=estado['s'])
        col = [c for c in items if c.get('name') == COLECCION and not c.get('archived')
               and c.get('personal_owner_id') is None]
        if not col:
            raise Fallo(f'no existe la colección «{COLECCION}»')
        estado['col'] = col[0]['id']
        contenido = pedir('GET', f"/api/collection/{estado['col']}/items", sesion=estado['s'])
        contenido = contenido.get('data', contenido)
        estado['cards'] = {i['name']: i['id'] for i in contenido if i['model'] == 'card'}
        estado['dash'] = {i['name']: i['id'] for i in contenido if i['model'] == 'dashboard'}
        return f"{len(estado['cards'])} preguntas, {len(estado['dash'])} tableros"

    comprobar('Sesión y colección «Torres de Milano»', iniciar)
    if 's' not in estado or 'cards' not in estado:
        return informe(resultados)

    cache = {}

    def correr(nombre):
        if nombre not in cache:
            if nombre not in estado['cards']:
                raise Fallo(f'no existe la pregunta «{nombre}»')
            cache[nombre] = filas(pedir('POST', f"/api/card/{estado['cards'][nombre]}/query", {}, estado['s']))
        return cache[nombre]

    for nombre, col, esperado in KPI:
        def f(nombre=nombre, col=col, esperado=esperado):
            obtenido = correr(nombre)[0].get(col)
            if not igual(obtenido, esperado):
                raise Fallo(f'{col} = {obtenido}, se esperaba {esperado}')
            return f'{col} = {obtenido}'
        comprobar(nombre, f)

    for nombre, kcol, kval, col, esperado in FILAS:
        def f(nombre=nombre, kcol=kcol, kval=kval, col=col, esperado=esperado):
            fila = [r for r in correr(nombre) if str(r.get(kcol)) == kval]
            if not fila:
                raise Fallo(f'no hay fila con {kcol} = {kval}')
            obtenido = fila[0].get(col)
            if not igual(obtenido, esperado):
                raise Fallo(f'{col} = {obtenido}, se esperaba {esperado}')
            return f'{kcol}={kval}: {col} = {obtenido}'
        comprobar(f'{nombre} [{kval} · {col}]', f)

    for tablero in TABLEROS:
        def f(tablero=tablero):
            if tablero not in estado['dash']:
                raise Fallo(f'no existe el tablero «{tablero}»')
            did = estado['dash'][tablero]
            d = pedir('GET', f'/api/dashboard/{did}', sesion=estado['s'])
            tarjetas = [dc for dc in d['dashcards'] if dc.get('card_id')]
            if not tarjetas:
                raise Fallo('el tablero no tiene tarjetas')
            errores = []
            for dc in tarjetas:
                r = pedir('POST', f"/api/dashboard/{did}/dashcard/{dc['id']}/card/{dc['card_id']}/query",
                          {'parameters': []}, estado['s'])
                if r.get('status') != 'completed' or r.get('error'):
                    errores.append(f"{dc['card']['name']}: {r.get('error')}")
            if errores:
                raise Fallo('; '.join(errores))
            return f"{len(tarjetas)} tarjetas sin error, {len(d.get('parameters') or [])} filtros"
        comprobar(f'Tablero «{tablero}»', f)

    def filtro_anio():
        did = estado['dash']['Resumen ejecutivo']
        d = pedir('GET', f'/api/dashboard/{did}', sesion=estado['s'])
        dc = [x for x in d['dashcards'] if x.get('card') and x['card'].get('name') == 'KPI · Costo de bajas'][0]
        pid = [p for p in d['parameters'] if p['slug'] == 'anio'][0]
        mapeo = [m for m in dc['parameter_mappings'] if m['parameter_id'] == pid['id']]
        if not mapeo:
            raise Fallo('el filtro Año no está conectado a «KPI · Costo de bajas»')
        ruta = f"/api/dashboard/{did}/dashcard/{dc['id']}/card/{dc['card_id']}/query"
        param = [{'id': pid['id'], 'type': pid['type'], 'value': ['2024'], 'target': mapeo[0]['target']}]
        r = pedir('POST', ruta, {'parameters': param}, estado['s'])
        # Metabase recuerda el último valor usado por el usuario: se deja el filtro vacío otra vez.
        pedir('POST', ruta, {'parameters': [dict(param[0], value=None)]}, estado['s'])
        filtrado = Decimal(str(filas(r)[0]['costo_bajas']))
        tabla = [x for x in correr('PN-05 · Variación comparable del promedio mensual') if str(x['anio']) == '2024'][0]
        esperado = Decimal(str(tabla['costo_bajas']))
        if filtrado != esperado or filtrado >= Decimal('1099574450'):
            raise Fallo(f'Año = 2024 → {filtrado}; se esperaba {esperado} (< total)')
        return f'Año = 2024 → costo de bajas {filtrado}'
    comprobar('Filtro Año conectado (Resumen ejecutivo)', filtro_anio)

    # ---- 4. Cada filtro conectado cambia al menos una de sus tarjetas ----
    tableros = {}

    def tablero(nombre):
        if nombre not in tableros:
            if nombre not in estado['dash']:
                raise Fallo(f'no existe el tablero «{nombre}»')
            tableros[nombre] = pedir('GET', f"/api/dashboard/{estado['dash'][nombre]}", sesion=estado['s'])
        return tableros[nombre]

    def correr_dc(d, dc, filtros):
        """Ejecuta una tarjeta del tablero con los filtros {slug: valor} y luego los deja vacíos."""
        por_id = {p.get('id'): p for p in d.get('parameters') or []}
        params = []
        for m in dc.get('parameter_mappings') or []:
            p = por_id.get(m.get('parameter_id'))
            if p is not None and p.get('slug') in filtros:
                params.append({'id': p['id'], 'type': p.get('type'), 'value': [filtros[p['slug']]],
                               'target': m.get('target')})
        if len({p['id'] for p in params}) != len(filtros):
            raise Fallo(f"«{dc['card']['name']}» no está conectada a todos los filtros {sorted(filtros)}")
        ruta = f"/api/dashboard/{d['id']}/dashcard/{dc['id']}/card/{dc['card_id']}/query"
        r = pedir('POST', ruta, {'parameters': params}, estado['s'])
        if params:  # Metabase recuerda el último valor usado: se vacía
            pedir('POST', ruta, {'parameters': [dict(p, value=None) for p in params]}, estado['s'])
        return filas(r)

    def falla(mensaje):
        raise Fallo(mensaje)

    for nombre in TABLEROS:
        try:
            d = tablero(nombre)
        except Fallo as e:
            comprobar(f'Filtros de «{nombre}»', lambda e=e: falla(str(e)))
            continue
        grupos, problemas, mapeados = mapeos(d)
        if problemas:
            comprobar(f'Mapeos de filtros · {nombre}', lambda problemas=problemas: falla('; '.join(problemas)))
        for slug in [p.get('slug') for p in d.get('parameters') or []]:
            if slug not in mapeados:
                comprobar(f'Filtro «{slug}» · {nombre}',
                          lambda slug=slug: falla(f'el filtro {slug} no está conectado a ninguna tarjeta'))
        for (slug, tag), candidatas in sorted(grupos.items()):
            def f(d=d, slug=slug, candidatas=candidatas):
                for dc in candidatas:
                    base = correr_dc(d, dc, {})
                    filtrado = correr_dc(d, dc, {slug: VALOR_FILTRO[slug]})
                    if huella(filtrado) != huella(base):
                        return f"{slug} = {VALOR_FILTRO[slug]} cambia «{dc['card']['name']}» ({len(candidatas)} tarjetas conectadas)"
                raise Fallo(f'{slug} = {VALOR_FILTRO[slug]} no cambia ninguna de sus {len(candidatas)} tarjetas')
            comprobar(f'Filtro «{slug}» → etiqueta {tag} · {nombre}', f)

    # ---- 5. Cifras filtradas de las leyendas frente a SQL independiente ----
    for leyenda, nombre, pregunta, col, filtros, cifra, consulta in LEYENDAS:
        def f(nombre=nombre, pregunta=pregunta, col=col, filtros=filtros, cifra=cifra, consulta=consulta):
            d = tablero(nombre)
            dc = [x for x in d['dashcards'] if x.get('card') and x['card'].get('name') == pregunta]
            if not dc:
                raise Fallo(f'«{pregunta}» no está en el tablero')
            metabase = Decimal(str(correr_dc(d, dc[0], filtros)[0][col]))
            postgres = sql_independiente(consulta)
            if not (metabase == postgres == cifra):
                raise Fallo(f'Metabase {metabase}, PostgreSQL {postgres}, leyenda {cifra}')
            return f'Metabase = PostgreSQL = leyenda = {cifra}'
        comprobar(f'Leyenda {leyenda}', f)

    # ---- 6. Clics de detalle y filtro cruzado ----
    for nombre, pregunta, tipo, destino in CLICS:
        def f(nombre=nombre, pregunta=pregunta, tipo=tipo, destino=destino):
            d = tablero(nombre)
            dc = [x for x in d['dashcards'] if x.get('card') and x['card'].get('name') == pregunta]
            if not dc:
                raise Fallo(f'«{pregunta}» no está en el tablero')
            vs = dc[0].get('visualization_settings') or {}
            if tipo == 'crossfilter':
                cb = vs.get('click_behavior') or {}
                pid = [p['id'] for p in d['parameters'] if p['slug'] == destino]
                if cb.get('type') != 'crossfilter' or not pid or pid[0] not in (cb.get('parameterMapping') or {}):
                    raise Fallo(f'sin filtro cruzado hacia {destino}: {cb}')
                return f'filtro cruzado → {destino}'
            detalle = tablero('Detalle de material')
            pid = [p['id'] for p in detalle['parameters'] if p['slug'] == destino]
            cbs = [v.get('click_behavior') for k, v in (vs.get('column_settings') or {}).items()
                   if 'nombre_material' in k and v.get('click_behavior')]
            ok = [cb for cb in cbs if cb.get('type') == 'link' and cb.get('linkType') == 'dashboard'
                  and cb.get('targetId') == detalle['id'] and pid and pid[0] in (cb.get('parameterMapping') or {})]
            if not ok:
                raise Fallo(f'sin clic hacia «Detalle de material» en nombre_material: {cbs}')
            return f"clic en el material → tablero {detalle['id']} (filtro {destino})"
        comprobar(f'Clic · {pregunta} ({nombre})', f)

    # ---- 7. Rol de solo lectura ----
    def bd_id():
        bds = pedir('GET', '/api/database', sesion=estado['s'])
        bds = bds.get('data', bds)
        bd = [b for b in bds if b['name'] == NOMBRE_BD]
        if not bd:
            raise Fallo(f'no está registrada la base «{NOMBRE_BD}»')
        return bd[0]

    def rol_conexion():
        usuario = (bd_id().get('details') or {}).get('user')
        if usuario != ROL_LECTURA:
            raise Fallo(f'Metabase se conecta como {usuario!r}, se esperaba {ROL_LECTURA!r}')
        r = pedir('POST', '/api/dataset', {'database': bd_id()['id'], 'type': 'native', 'native': {'query':
                  "SELECT current_user AS usuario, has_database_privilege(current_database(), 'TEMPORARY') AS temporales"}},
                  estado['s'])
        fila = filas(r)[0]
        if fila['usuario'] != ROL_LECTURA:
            raise Fallo(f"current_user = {fila['usuario']}")
        if fila['temporales'] is not False:
            raise Fallo(f"{ROL_LECTURA} puede crear tablas temporales ({fila['temporales']})")
        return f"usuario de conexión y current_user = {fila['usuario']}, sin TEMPORARY"
    comprobar('Metabase usa el rol de solo lectura', rol_conexion)

    def dml_rechazado():
        # Pasa solo si el rechazo es por permisos o solo lectura (SQLSTATE 42501 o 25006, que Metabase
        # devuelve en «state», con estado "failed" o HTTP 4xx) y la fila no cambió (xmin y contenido
        # iguales, leídos en PostgreSQL). Cualquier otro error (SQL o HTTP) es una falla.
        antes = sql_texto(HUELLA_FILA)
        if not antes:
            raise Fallo('stg.control_etl no tiene filas para la prueba')
        try:
            r = pedir('POST', '/api/dataset', {'database': bd_id()['id'], 'type': 'native',
                                               'native': {'query': DML_PRUEBA}}, estado['s'])
            via = 'respuesta'
        except Fallo as e:
            try:
                r = json.loads(e.cuerpo or '')
            except ValueError:
                r = None
            if not isinstance(r, dict):
                raise Fallo(f'error sin respuesta de Metabase legible: {e}') from None
            via = 'HTTP 4xx/5xx'
        despues = sql_texto(HUELLA_FILA)
        estado_q, sqlstate, error = r.get('status'), r.get('state'), str(r.get('error') or '')
        if estado_q == 'completed':
            raise Fallo(f'el UPDATE se ejecutó (fila antes {antes}, después {despues})')
        if despues != antes:
            raise Fallo(f'Metabase reportó error pero la fila cambió ({antes} → {despues})')
        if sqlstate in SQLSTATE_RECHAZO:
            motivo = f'SQLSTATE {sqlstate}'
        elif not sqlstate and any(m in error for m in MARCAS_RECHAZO):
            motivo = next(m for m in MARCAS_RECHAZO if m in error)
        else:
            raise Fallo(f'rechazo que no es por permisos (SQLSTATE {sqlstate!r}): {error[:200]}')
        return f'rechazado ({via}, {estado_q}; {motivo}); fila sin cambios (xmin {antes.split()[0]})'
    comprobar('UPDATE enviado por Metabase es rechazado y la fila no cambia', dml_rechazado)

    # ---- 8. Página de inicio = «Resumen ejecutivo» ----
    def pagina_inicio():
        if 'Resumen ejecutivo' not in estado['dash']:
            raise Fallo('no existe el tablero «Resumen ejecutivo»')
        activa = pedir('GET', '/api/setting/custom-homepage', sesion=estado['s'])
        tablero_id = pedir('GET', '/api/setting/custom-homepage-dashboard', sesion=estado['s'])
        esperado = estado['dash']['Resumen ejecutivo']
        if activa is not True or tablero_id != esperado:
            raise Fallo(f'custom-homepage = {activa!r}, custom-homepage-dashboard = {tablero_id!r}; '
                        f'se esperaba True y {esperado} («Resumen ejecutivo»)')
        return f'página de inicio → tablero {esperado} («Resumen ejecutivo»)'
    comprobar('Página de inicio de Metabase = «Resumen ejecutivo»', pagina_inicio)

    return informe(resultados)


def informe(resultados):
    for ok, nombre, detalle in resultados:
        print(f"{'✔' if ok else '✘'} {nombre}: {detalle}")
    fallos = sum(1 for r in resultados if not r[0])
    print(f'\n{len(resultados) - fallos} correctas, {fallos} fallidas de {len(resultados)}')
    return 1 if fallos else 0


if __name__ == '__main__':
    sys.exit(main())
