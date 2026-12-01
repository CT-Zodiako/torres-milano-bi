#!/usr/bin/env python3
"""Capturas reales del tablero de Torres de Milano en Metabase.

Maneja la interfaz web de Metabase con Playwright (Chromium sin ventana), inicia
sesión con el administrador de demostración y guarda imágenes PNG en
metabase/capturas/. No dibuja nada: cada imagen es una captura de pantalla de
Metabase consultando en vivo la base PostgreSQL 18.

Requisitos: postgres/ arriba (docker compose up -d, con Metabase) y el tablero
configurado (python3 -I metabase/configurar_metabase.py).

    python3.12 -m venv /tmp/tm_pw_venv
    /tmp/tm_pw_venv/bin/pip install playwright
    PLAYWRIGHT_BROWSERS_PATH=/tmp/tm_pw_browsers /tmp/tm_pw_venv/bin/python -m playwright install chromium
    PLAYWRIGHT_BROWSERS_PATH=/tmp/tm_pw_browsers perl -e 'alarm 900; exec @ARGV' -- \\
        /tmp/tm_pw_venv/bin/python -I metabase/capturar_metabase.py [sección ...]

Secciones (sin argumentos se ejecutan todas, en este orden):
    coleccion  la colección «Torres de Milano» con sus tableros y preguntas
    tableros   cada tablero sin filtros (9 capturas, página completa)
    filtros    cuatro tableros con filtros aplicados (valores visibles en la barra de filtros)
    drill      clic en un material (abre «Detalle de material») y clic en un proveedor (filtro cruzado)
    sql        editor SQL de dos preguntas (consulta nativa con filtros de campo y su resultado)

Cada paso tiene un límite de 30 s y cada captura va en su propio try/except: si una
falla se registra y se sigue. Antes de capturar se espera a que todas las tarjetas
terminen de cargar (sin indicadores de carga). Al terminar se dejan los filtros
vacíos (Metabase recuerda el último valor usado por el usuario).
"""
import json
import os
import pathlib
import sys
import time
import urllib.parse
import urllib.request

from playwright.sync_api import sync_playwright

RAIZ = pathlib.Path(__file__).resolve().parent
SALIDA = RAIZ / 'capturas'
URL = os.environ.get('TM_MB_URL', f"http://127.0.0.1:{os.environ.get('TM_MB_PUERTO', '3000')}").rstrip('/')
EMAIL = os.environ.get('TM_MB_EMAIL', 'admin@torresmilano.com')
CLAVE = os.environ.get('TM_MB_PASSWORD', 'torres2024')
ANCHO, ALTO = 1600, 1000
PASO_MS = 30_000          # límite por paso
ALTO_MAX = 4200           # alto máximo de una captura de página completa

TABLEROS = [  # (archivo, tablero)
    ('01_resumen_ejecutivo', 'Resumen ejecutivo'),
    ('02_abastecimiento_proveedores', 'Abastecimiento y proveedores'),
    ('03_consumo_mermas', 'Consumo y mermas por etapa y torre'),
    ('04_causas_materiales', 'Causas y materiales'),
    ('05_evolucion_temporal', 'Evolución temporal'),
    ('06_inventario', 'Inventario'),
    ('07_impacto_ambiental', 'Impacto ambiental'),
    ('08_calidad_conciliacion', 'Calidad del dato y conciliación'),
    ('09_detalle_material', 'Detalle de material'),
]
FILTROS = [  # (archivo, tablero, filtros)
    ('10_resumen_filtro_2024_etapa3', 'Resumen ejecutivo', {'anio': '2024', 'etapa': 'Etapa 3'}),
    ('11_abastecimiento_filtro_2023_construnorte', 'Abastecimiento y proveedores', {'anio': '2023', 'proveedor': 'Construnorte'}),
    ('12_consumo_filtro_torreA_acero', 'Consumo y mermas por etapa y torre', {'torre': 'Torre A', 'categoria': 'Acero y Refuerzo'}),
    ('13_impacto_filtro_concretos', 'Impacto ambiental', {'categoria': 'Concretos y Agregados'}),
]
PREGUNTAS_SQL = [  # (archivo, pregunta)
    ('16_sql_kpi_pct_mermas', 'KPI · % mermas'),
    ('17_sql_pn05_variacion_comparable', 'PN-05 · Variación comparable del promedio mensual'),
]

CARGANDO = ('[data-testid="loading-indicator"], [data-testid="loading-spinner"], '
            '[data-testid="loading-dots"], [class*="LoadingSpinner"]')
SIN_CARGA_JS = """(sel) => ![...document.querySelectorAll(sel)].some(e => e.offsetParent !== null)"""

registro = []


def log(texto):
    print(texto, flush=True)


def api(metodo, ruta, cuerpo=None, sesion=None):
    req = urllib.request.Request(URL + ruta, method=metodo,
                                 data=None if cuerpo is None else json.dumps(cuerpo).encode())
    req.add_header('Content-Type', 'application/json')
    if sesion:
        req.add_header('X-Metabase-Session', sesion)
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read().decode() or 'null')


def indice():
    """Ids de la colección, tableros (con sus filtros) y preguntas, leídos de la API."""
    s = api('POST', '/api/session', {'username': EMAIL, 'password': CLAVE})['id']
    col = [c for c in api('GET', '/api/collection', sesion=s) if c.get('name') == 'Torres de Milano'
           and not c.get('archived') and c.get('personal_owner_id') is None][0]['id']
    items = api('GET', f'/api/collection/{col}/items', sesion=s)
    items = items.get('data', items)
    tableros = {}
    for i in items:
        if i['model'] == 'dashboard':
            d = api('GET', f"/api/dashboard/{i['id']}", sesion=s)
            tableros[i['name']] = (i['id'], [p['slug'] for p in d.get('parameters') or []])
    cards = {i['name']: i['id'] for i in items if i['model'] == 'card'}
    return col, tableros, cards


def url_tablero(tableros, nombre, filtros=None):
    """URL con TODOS los filtros explícitos (vacíos si no se piden) para no heredar el último valor usado."""
    did, slugs = tableros[nombre]
    filtros = filtros or {}
    return f'{URL}/dashboard/{did}?' + urllib.parse.urlencode({s: filtros.get(s, '') for s in slugs})


def esperar_tablero(pg):
    pg.wait_for_selector('[data-testid="dashcard"]', timeout=PASO_MS)
    pg.wait_for_function(SIN_CARGA_JS, arg=CARGANDO, timeout=PASO_MS)
    pg.wait_for_timeout(1500)                       # animaciones de los gráficos
    pg.wait_for_function(SIN_CARGA_JS, arg=CARGANDO, timeout=PASO_MS)


def pagina_completa(pg):
    """Agranda la ventana al alto del contenido (Metabase desplaza dentro de <main>)."""
    alto = pg.evaluate("""() => { const m = document.querySelector('main');
        return m ? m.scrollHeight + (window.innerHeight - m.clientHeight) : document.body.scrollHeight; }""")
    pg.set_viewport_size({'width': ANCHO, 'height': max(ALTO, min(int(alto) + 10, ALTO_MAX))})
    pg.wait_for_timeout(1200)
    pg.wait_for_function(SIN_CARGA_JS, arg=CARGANDO, timeout=PASO_MS)
    pg.wait_for_timeout(800)


def guardar(pg, archivo, completa=True):
    if completa:
        pagina_completa(pg)
    ruta = SALIDA / f'{archivo}.png'
    pg.screenshot(path=str(ruta))
    pg.set_viewport_size({'width': ANCHO, 'height': ALTO})
    log(f'  ✔ {ruta.relative_to(RAIZ.parent)}')
    registro.append((True, archivo))


def capturar(archivo, funcion):
    t0 = time.time()
    log(f'→ {archivo}')
    try:
        funcion()
    except Exception as e:  # cada captura en su propio try/except
        log(f'  ✘ {archivo}: {type(e).__name__}: {str(e).splitlines()[0][:200]}')
        registro.append((False, archivo))
    log(f'  ({time.time() - t0:.1f} s)')


def iniciar_sesion(pg):
    pg.goto(f'{URL}/auth/login', timeout=PASO_MS)
    pg.fill('input[name="username"]', EMAIL)
    pg.fill('input[name="password"]', CLAVE)
    pg.click('button[type="submit"]')
    pg.wait_for_url(lambda u: '/auth/login' not in u, timeout=PASO_MS)
    log('sesión iniciada en Metabase')


def seccion_coleccion(pg, col, tableros, cards):
    def f():
        pg.goto(f'{URL}/collection/{col}', timeout=PASO_MS)
        pg.wait_for_selector('text=Abastecimiento y proveedores', timeout=PASO_MS)  # la lista es virtual
        pg.wait_for_function(SIN_CARGA_JS, arg=CARGANDO, timeout=PASO_MS)
        pg.wait_for_timeout(1000)
        guardar(pg, '00_coleccion_torres_milano', completa=False)
    capturar('00_coleccion_torres_milano', f)


def seccion_tableros(pg, col, tableros, cards):
    for archivo, nombre in TABLEROS:
        def f(nombre=nombre, archivo=archivo):
            pg.goto(url_tablero(tableros, nombre), timeout=PASO_MS)
            esperar_tablero(pg)
            guardar(pg, archivo)
        capturar(archivo, f)


def barra_filtros(pg):
    """Texto de la barra de filtros, incluidos los valores escritos en campos de texto."""
    return pg.evaluate("""() => { const b = document.querySelector('[data-testid="dashboard-parameters-widget-container"]');
        return b ? b.innerText + ' ' + [...b.querySelectorAll('input')].map(i => i.value).join(' ') : ''; }""")


def seccion_filtros(pg, col, tableros, cards):
    for archivo, nombre, filtros in FILTROS:
        def f(nombre=nombre, archivo=archivo, filtros=filtros):
            pg.goto(url_tablero(tableros, nombre, filtros), timeout=PASO_MS)
            esperar_tablero(pg)
            barra = barra_filtros(pg)
            faltan = [v for v in filtros.values() if v not in barra]
            if faltan:
                raise RuntimeError(f'la barra de filtros no muestra {faltan}')
            guardar(pg, archivo)
        capturar(archivo, f)


def seccion_drill(pg, col, tableros, cards):
    def material():
        pg.goto(url_tablero(tableros, 'Causas y materiales'), timeout=PASO_MS)
        esperar_tablero(pg)
        tarjeta = pg.locator('[data-testid="dashcard"]', has_text='PN-03 · Top 10 materiales por costo de bajas')
        celda = tarjeta.locator('[data-testid="cell-data"]').nth(4)  # primera fila, columna Material
        nombre_material = celda.inner_text(timeout=PASO_MS).strip()
        log(f'  clic en el material «{nombre_material}»')
        celda.click(timeout=PASO_MS)
        did = tableros['Detalle de material'][0]
        pg.wait_for_url(lambda u: f'/dashboard/{did}' in u, timeout=PASO_MS)
        esperar_tablero(pg)
        barra = barra_filtros(pg)
        if nombre_material[:20] not in barra:
            raise RuntimeError(f'el detalle no recibió el material ({barra!r})')
        guardar(pg, '14_drill_material_a_detalle')
    capturar('14_drill_material_a_detalle', material)

    def proveedor():
        pg.goto(url_tablero(tableros, 'Abastecimiento y proveedores'), timeout=PASO_MS)
        esperar_tablero(pg)
        # El gráfico de barras horizontales se dibuja en <svg> (rect.visx-bar): clic en la primera barra.
        objetivo = pg.evaluate("""(sel) => {
            const card = [...document.querySelectorAll('[data-testid="dashcard"]')].find(c => c.innerText.includes(sel));
            const barras = card ? [...card.querySelectorAll('svg rect.visx-bar')] : [];
            if (!barras.length) return null;
            const r = barras[0].getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2];
        }""", 'PN-04 · Índice de mal estado por proveedor')
        if not objetivo:
            raise RuntimeError('no se encontró la barra del gráfico')
        pg.mouse.click(objetivo[0], objetivo[1])
        pg.wait_for_url(lambda u: 'proveedor=' in u and 'proveedor=&' not in u and not u.endswith('proveedor='), timeout=PASO_MS)
        esperar_tablero(pg)
        log(f'  filtro cruzado: {pg.url}')
        guardar(pg, '15_drill_proveedor_filtro_cruzado')
    capturar('15_drill_proveedor_filtro_cruzado', proveedor)


def seccion_sql(pg, col, tableros, cards):
    for archivo, nombre in PREGUNTAS_SQL:
        def f(archivo=archivo, nombre=nombre):
            pg.goto(f'{URL}/question/{cards[nombre]}', timeout=PASO_MS)
            pg.wait_for_selector('[data-testid="visibility-toggler"]', timeout=PASO_MS)
            pg.wait_for_timeout(1500)
            aviso = pg.locator('button', has_text='Empezar a explorar')  # aviso de bienvenida (solo la primera vez)
            if aviso.count() and aviso.first.is_visible():
                aviso.first.click(timeout=PASO_MS)
                pg.wait_for_timeout(800)
            pg.click('[data-testid="visibility-toggler"]', timeout=PASO_MS)
            pg.wait_for_selector('.ace_content, .cm-content, [data-testid="native-query-editor"]', timeout=PASO_MS)
            pg.wait_for_function(SIN_CARGA_JS, arg=CARGANDO, timeout=PASO_MS)
            pg.wait_for_timeout(1500)
            guardar(pg, archivo, completa=False)
        capturar(archivo, f)


def limpiar_filtros(pg, tableros):
    """Visita cada tablero con los filtros vacíos (Metabase guarda el último valor usado por usuario)."""
    for nombre in tableros:
        try:
            pg.goto(url_tablero(tableros, nombre), timeout=PASO_MS)
            pg.wait_for_selector('[data-testid="dashcard"]', timeout=PASO_MS)
            pg.wait_for_timeout(500)
        except Exception as e:
            log(f'  (aviso) no se pudieron vaciar los filtros de «{nombre}»: {e}')


SECCIONES = {'coleccion': seccion_coleccion, 'tableros': seccion_tableros, 'filtros': seccion_filtros,
             'drill': seccion_drill, 'sql': seccion_sql}


def main(argv):
    pedidas = argv or list(SECCIONES)
    desconocidas = [s for s in pedidas if s not in SECCIONES]
    if desconocidas:
        log(f'secciones desconocidas: {desconocidas}; válidas: {list(SECCIONES)}')
        return 2
    SALIDA.mkdir(exist_ok=True)
    col, tableros, cards = indice()
    log(f'colección {col}: {len(tableros)} tableros, {len(cards)} preguntas')
    with sync_playwright() as p:
        navegador = p.chromium.launch()
        pg = navegador.new_page(viewport={'width': ANCHO, 'height': ALTO}, locale='es-CO', device_scale_factor=1)
        pg.set_default_timeout(PASO_MS)
        iniciar_sesion(pg)
        for s in pedidas:
            log(f'== {s}')
            SECCIONES[s](pg, col, tableros, cards)
        limpiar_filtros(pg, tableros)
        navegador.close()
    ok = sum(1 for r in registro if r[0])
    log(f'\n{ok} capturas guardadas, {len(registro) - ok} fallidas')
    return 0 if ok == len(registro) else 1


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
