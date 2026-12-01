#!/usr/bin/env python3
"""Capturas reales de pgAdmin 4 (PostgreSQL 18) para el trabajo final de Torres de Milano.

Maneja la interfaz web de pgAdmin con Playwright (Chromium sin ventana) y guarda
las imágenes PNG en evidencias/postgres/. No dibuja nada: cada imagen es una
captura de pantalla de pgAdmin ejecutándose contra la base de datos real.

Requisitos: el entorno de postgres/ arriba (docker compose up -d), con el modelo
cargado (ETL) y las vistas de sql/05_vistas_mart.sql creadas.

    python3.12 -m venv /tmp/tm_pw_venv
    /tmp/tm_pw_venv/bin/pip install playwright
    PLAYWRIGHT_BROWSERS_PATH=/tmp/tm_pw_browsers /tmp/tm_pw_venv/bin/python -m playwright install chromium
    PLAYWRIGHT_BROWSERS_PATH=/tmp/tm_pw_browsers /tmp/tm_pw_venv/bin/python -I evidencias/capturar_pgadmin.py [sección ...]

Secciones (sin argumentos se ejecutan todas, en este orden):
    arbol      árbol de objetos: esquemas, tablas de dw, vistas de mart, tablas de stg
    ddl        crea la base desechable torres_milano_demo, ejecuta 01..05 en ella y la borra
    hechos     pestaña SQL de las 6 tablas de hechos y de dos vistas drill-across
    erd        diagrama entidad-relación del esquema dw (constelación completa)
    consultas  las consultas Q01..Q22 de sql/06_consultas_analiticas.sql
    pruebas    sql/99_pruebas.sql en la herramienta de consultas (resumen y detalle)
    psql       herramienta PSQL de pgAdmin: \\dn, \\dt dw.*, \\dv mart.*, \\d+ dw.fact_baja

Para repetir solo algunas consultas: «consultas Q05 Q20». Ejemplo con límite de tiempo
(macOS no trae `timeout`): perl -e 'alarm 1500; exec @ARGV' -- <python> -I evidencias/capturar_pgadmin.py

Cada captura va en su propio try/except: si una falla se registra y se sigue.
La base torres_milano NO se modifica: el DDL solo se ejecuta en torres_milano_demo.
"""
import pathlib
import re
import sys
import time

from playwright.sync_api import sync_playwright

RAIZ = pathlib.Path(__file__).resolve().parent.parent
SALIDA = RAIZ / 'evidencias' / 'postgres'
URL = 'http://127.0.0.1:5050/'
SERVIDOR = 'Torres de Milano (PostgreSQL 18)'
BD = 'torres_milano'
BD_DEMO = 'torres_milano_demo'          # base desechable para mostrar el DDL
TIMEOUT_MS = 15_000
ANCHO, ALTO = 1600, 1000
HECHOS = ['fact_recepcion', 'fact_consumo_obra', 'fact_baja', 'fact_mal_estado',
          'fact_inventario_mensual', 'fact_residuo_rcd']
DDL = ['01_esquemas.sql', '02_dimensiones.sql', '03_hechos.sql', '04_staging_control.sql', '05_vistas_mart.sql']
PESTANAS_HERRAMIENTA = ('.dock-tab[data-node-key^="id-query-tool"], .dock-tab[data-node-key^="id-erd"], '
                        '.dock-tab[data-node-key^="id-psql"]')
resultados = []


def log(msg):
    print(time.strftime('%H:%M:%S'), msg, flush=True)


def captura(nombre):
    """Decorador: ejecuta una captura, registra el resultado y nunca detiene la sección."""
    def envoltura(fn):
        def correr(*a, **k):
            log(f'→ {nombre}')
            try:
                fn(*a, **k)
                resultados.append((nombre, 'ok', ''))
                log(f'  ok {nombre}')
            except Exception as e:  # noqa: BLE001 - se registra y se continúa
                msg = str(e).splitlines()[0][:200]
                resultados.append((nombre, 'FALLÓ', msg))
                log(f'  FALLÓ {nombre}: {msg}')
        return correr
    return envoltura


# ---------------------------------------------------------------- navegador
def nueva_pagina(pw, ancho=ANCHO, alto=ALTO):
    nav = pw.chromium.launch()
    pg = nav.new_page(viewport={'width': ancho, 'height': alto})
    pg.set_default_timeout(TIMEOUT_MS)
    pg.set_default_navigation_timeout(30_000)
    pg.goto(URL, wait_until='load')
    nodo(pg, 'Servers').wait_for()
    time.sleep(4)
    cerrar_herramientas(pg)
    return nav, pg


def cerrar_herramientas(pg):
    """Cierra las pestañas de Query Tool / ERD / PSQL que pgAdmin restaura de sesiones anteriores."""
    for _ in range(25):
        pestanas = pg.locator(PESTANAS_HERRAMIENTA)
        if not pestanas.count():
            return
        p = pestanas.last
        try:
            p.click(timeout=5000)
            time.sleep(0.6)
            p.locator('button[aria-label="Close"]').click(timeout=5000)
            time.sleep(1.2)
            for f in list(pg.frames):          # el aviso «Save changes?» vive dentro del iframe
                try:
                    botones = [b for b in f.locator('button:visible').all()
                               if b.inner_text().strip() in ("Don't save", 'Yes')]
                except Exception:  # noqa: BLE001 - el iframe pudo cerrarse mientras se recorría
                    continue
                if botones:
                    botones[0].click(timeout=5000)
                    time.sleep(1.2)
                    break
        except Exception as e:  # noqa: BLE001
            log(f'  aviso: no se pudo cerrar una pestaña ({str(e).splitlines()[0][:80]})')


def nodo(pg, nombre, n=0):
    return pg.locator('.file-entry').filter(has=pg.locator(f'.file-name:text-is("{nombre}")')).nth(n)


def expandir(pg, nombre, hijo):
    """Expande el nodo `nombre` del árbol hasta que aparece `hijo`.

    El árbol de pgAdmin es virtual (reutiliza elementos del DOM): se vuelve a
    buscar el nodo en cada intento y solo se hace clic si no está abierto."""
    nodo(pg, nombre).wait_for()
    for _ in range(4):
        if nodo(pg, hijo).count():
            return
        time.sleep(1)
        n = nodo(pg, nombre)
        if 'open' not in (n.locator('.directory-toggle').get_attribute('class') or ''):
            n.locator('.directory-toggle').click()
        for _ in range(30):
            time.sleep(0.5)
            if nodo(pg, hijo).count():
                return
        n = nodo(pg, nombre)
        if 'open' in (n.locator('.directory-toggle').get_attribute('class') or '') and not nodo(pg, hijo).count():
            n.locator('.directory-toggle').click()      # abierto pero vacío: se cierra y se reintenta
            time.sleep(1)
    raise RuntimeError(f'no se expandió «{nombre}»')


def contraer(pg, nombre, hijo):
    if nodo(pg, hijo).count():
        nodo(pg, nombre).locator('.directory-toggle').click()
        time.sleep(1)


def ruta(pg, *nombres):
    for padre, hijo in zip(nombres, nombres[1:]):
        expandir(pg, padre, hijo)
        if padre == 'Databases':
            # pgAdmin vuelve a abrir la última base usada: se cierran las demás para que
            # «Schemas», «Tables», etc. no se confundan con los de otra base.
            for otra in ('postgres', BD, BD_DEMO):
                n = nodo(pg, otra)
                if otra != hijo and n.count() and 'open' in (n.locator('.directory-toggle').get_attribute('class') or ''):
                    n.locator('.directory-toggle').click()
                    time.sleep(1)


def seleccionar(pg, nombre, boton='left'):
    nodo(pg, nombre).locator('.file-name').click(button=boton)
    time.sleep(1)


def apartar_raton(pg):
    pg.mouse.move(700, 12)
    time.sleep(0.4)


def menu_contextual(pg, nombre, opcion):
    seleccionar(pg, nombre, 'right')
    pg.get_by_role('menuitem', name=opcion, exact=True).click()


def nuevo_frame(pg, antes, selector, segundos=60):
    for _ in range(segundos * 2):
        time.sleep(0.5)
        for f in pg.frames:
            if f not in antes and f != pg.main_frame and f.locator(selector).count():
                time.sleep(1.5)
                return f
    raise RuntimeError(f'no apareció la herramienta ({selector})')


def caja_frame(pg, fr):
    for h in pg.query_selector_all('iframe'):
        if h.content_frame() == fr:
            return h.bounding_box()
    raise RuntimeError('no se encontró el iframe de la herramienta')


def guardar(pg, archivo, clip=None):
    SALIDA.mkdir(parents=True, exist_ok=True)
    apartar_raton(pg)
    pg.screenshot(path=str(SALIDA / archivo), clip=clip)


def recorte_frame(pg, fr, alto_max=None):
    c = caja_frame(pg, fr)
    y = max(c['y'] - 32, 0)                    # incluye la pestaña con el nombre de la conexión
    alto = c['height'] + (c['y'] - y)
    if alto_max:
        alto = min(alto, alto_max)
    return {'x': c['x'], 'y': y, 'width': c['width'], 'height': alto}


# ------------------------------------------------------------ herramienta de consultas
def abrir_query_tool(pg, bd):
    seleccionar(pg, bd)
    antes = list(pg.frames)
    pg.get_by_text('Tools', exact=True).click()
    pg.get_by_role('menuitem', name='Query Tool').first.click()
    fr = nuevo_frame(pg, antes, '.cm-content')
    cerrar = fr.locator('.dock-tab[data-node-key="id-scratch"] button[aria-label="Close"]')
    if cerrar.count():
        cerrar.click()
        time.sleep(0.8)
    return fr


def estado(fr):
    texto = fr.locator('body').inner_text()
    # «ERROR:» solo cuenta al inicio de una línea (panel de mensajes), no dentro del texto del editor
    m = re.findall(r'(?m)(Total rows: \d+|Query complete \d\d:\d\d:\d\d\.\d+|Query returned successfully[^\n]*|^ERROR:[^\n]*)', texto)
    return ' | '.join(m)


def ejecutar(fr, sql, segundos=90):
    """Escribe el SQL en el editor, lo ejecuta (F5) y espera a que termine."""
    previo = estado(fr)
    fr.locator('.cm-content').first.click()
    teclado = fr.page.keyboard
    teclado.press('ControlOrMeta+a')
    teclado.press('Delete')
    teclado.insert_text(sql)
    teclado.press('ControlOrMeta+Home')
    teclado.press('F5')
    for _ in range(segundos * 2):
        time.sleep(0.5)
        e = estado(fr)
        if e != previo and ('Query complete' in e or 'successfully' in e or 'ERROR:' in e):
            time.sleep(1.2)
            if 'ERROR:' in e:
                raise RuntimeError(f'la consulta terminó con error: {e}')
            return e
    raise RuntimeError('la consulta no terminó a tiempo')


def filas(fr):
    m = re.search(r'Total rows: (\d+)', estado(fr))
    return int(m.group(1)) if m else 0


def mover_divisor(pg, fr, destino):
    """Arrastra el divisor entre el editor y el panel de resultados hasta la altura `destino`."""
    divisor = fr.locator('.dock-divider').last.bounding_box()
    x = divisor['x'] + divisor['width'] / 2
    pg.mouse.move(x, divisor['y'] + 4)
    pg.mouse.down()
    pg.mouse.move(x, destino, steps=12)
    pg.mouse.up()
    time.sleep(0.8)


def acomodar(pg, fr, sql, n_filas, ancho=ANCHO):
    """Ajusta la ventana para que se vean el texto de la consulta y todas las filas del resultado."""
    lineas = sql.count('\n') + 1
    alto_editor = min(max(lineas * 19.6 + 24, 110), 560)
    alto_salida = 130 + max(n_filas, 1) * 24.5
    alto = int(min(max(230 + alto_editor + alto_salida, 640), 1900))
    pg.set_viewport_size({'width': ancho, 'height': alto})
    time.sleep(1.2)
    editor = fr.locator('.cm-editor').first.bounding_box()
    mover_divisor(pg, fr, editor['y'] + alto_editor)
    asas = fr.locator('.rdg-resize-handle')
    for i in range(asas.count()):          # autoajusta el ancho de cada columna del resultado
        try:
            asas.nth(i).dblclick(timeout=3000)
        except Exception:  # noqa: BLE001
            pass
    time.sleep(0.6)


def consulta_a_png(pg, bd, sql, archivo, pestana=None):
    fr = abrir_query_tool(pg, bd)
    try:
        ejecutar(fr, sql)
        acomodar(pg, fr, sql, filas(fr))
        if pestana:
            fr.locator(f'.dock-tab[data-node-key="{pestana}"]').click()
            time.sleep(1)
        guardar(pg, archivo, recorte_frame(pg, fr))
    finally:
        cerrar_herramientas(pg)
        pg.set_viewport_size({'width': ANCHO, 'height': ALTO})
        time.sleep(0.8)


# ------------------------------------------------------------------- secciones
def seccion_arbol(pw):
    nav, pg = nueva_pagina(pw, alto=1250)
    try:
        @captura('01_arbol_esquemas.png')
        def esquemas():
            ruta(pg, 'Servers', SERVIDOR, 'Databases', BD, 'Schemas', 'dw')
            seleccionar(pg, 'Schemas')
            pg.locator('.dock-tab[data-node-key="id-properties"]').click()
            time.sleep(2)
            guardar(pg, '01_arbol_esquemas.png', {'x': 0, 'y': 0, 'width': ANCHO, 'height': 600})
        esquemas()

        @captura('02_arbol_dw_tablas.png')
        def dw_tablas():
            ruta(pg, 'dw', 'Tables', 'fact_baja')
            seleccionar(pg, 'Tables')
            pg.locator('.dock-tab[data-node-key="id-properties"]').click()
            time.sleep(2)
            guardar(pg, '02_arbol_dw_tablas.png')
        dw_tablas()

        @captura('03_arbol_mart_vistas.png')
        def mart_vistas():
            contraer(pg, 'dw', 'Tables')
            ruta(pg, 'mart', 'Views', 'v_kpi_d4')
            seleccionar(pg, 'Views')
            pg.locator('.dock-tab[data-node-key="id-properties"]').click()
            time.sleep(2)
            guardar(pg, '03_arbol_mart_vistas.png')
        mart_vistas()

        @captura('04_arbol_stg_tablas.png')
        def stg_tablas():
            contraer(pg, 'mart', 'Views')
            ruta(pg, 'stg', 'Tables', 'kardex_resumen')
            seleccionar(pg, 'Tables')
            pg.locator('.dock-tab[data-node-key="id-properties"]').click()
            time.sleep(2)
            guardar(pg, '04_arbol_stg_tablas.png', {'x': 0, 'y': 0, 'width': ANCHO, 'height': 760})
        stg_tablas()
    finally:
        nav.close()


def seccion_ddl(pw):
    nav, pg = nueva_pagina(pw)
    try:
        ruta(pg, 'Servers', SERVIDOR, 'Databases', 'postgres')

        @captura('10_ddl_crear_bd_demo.png')
        def crear():
            sql = (f'-- Base desechable para mostrar la ejecución del DDL sin tocar {BD}\n'
                   f'CREATE DATABASE {BD_DEMO};')
            consulta_a_png(pg, 'postgres', sql, '10_ddl_crear_bd_demo.png', pestana='id-messages')
        crear()

        nav.close()                              # página nueva: el árbol vuelve a leer las bases
        nav, pg = nueva_pagina(pw)
        ruta(pg, 'Servers', SERVIDOR, 'Databases', BD_DEMO)

        for i, archivo in enumerate(DDL, start=11):
            png = f'{i}_ddl_{archivo.replace(".sql", ".png")}'

            @captura(png)
            def correr_ddl(archivo=archivo, png=png):
                texto = (RAIZ / 'sql' / archivo).read_text(encoding='utf-8')
                fr = abrir_query_tool(pg, BD_DEMO)
                try:
                    ejecutar(fr, texto)
                    pg.set_viewport_size({'width': ANCHO, 'height': 1000})
                    time.sleep(1)
                    mover_divisor(pg, fr, 760)    # más texto del script, mensaje abajo
                    fr.locator('.dock-tab[data-node-key="id-messages"]').click()
                    time.sleep(1)
                    guardar(pg, png, recorte_frame(pg, fr))
                finally:
                    cerrar_herramientas(pg)
            correr_ddl()

        @captura('16_ddl_verificacion_bd_demo.png')
        def verificar():
            sql = ('-- Objetos creados por 01..05 en la base desechable (sin datos)\n'
                   'SELECT table_schema AS esquema, table_type AS tipo, count(*) AS objetos\n'
                   '  FROM information_schema.tables\n'
                   " WHERE table_schema IN ('stg', 'dw', 'mart')\n"
                   ' GROUP BY 1, 2 ORDER BY 1, 2;')
            consulta_a_png(pg, BD_DEMO, sql, '16_ddl_verificacion_bd_demo.png')
        verificar()

        @captura('17_ddl_borrar_bd_demo.png')
        def borrar():
            assert BD_DEMO == 'torres_milano_demo'
            sql = f'-- Se borra la base desechable; {BD} queda intacta\nDROP DATABASE {BD_DEMO} WITH (FORCE);'
            consulta_a_png(pg, 'postgres', sql, '17_ddl_borrar_bd_demo.png', pestana='id-messages')
        borrar()
    finally:
        nav.close()


def seccion_hechos(pw):
    nav, pg = nueva_pagina(pw, alto=1250)
    try:
        ruta(pg, 'Servers', SERVIDOR, 'Databases', BD, 'Schemas', 'dw', 'Tables', 'fact_baja')
        pg.locator('.dock-tab[data-node-key="id-sql"]').click()
        for i, hecho in enumerate(HECHOS, start=20):
            png = f'{i}_hecho_{hecho}_sql.png'

            @captura(png)
            def sql_tab(hecho=hecho, png=png):
                seleccionar(pg, hecho)
                pg.locator('.dock-tab[data-node-key="id-sql"]').click()
                time.sleep(2.5)
                guardar(pg, png)
            sql_tab()

        contraer(pg, 'dw', 'Tables')
        ruta(pg, 'mart', 'Views', 'v_kpi_d4')
        for i, vista in enumerate(['v_pn02_mermas_ubicacion', 'v_drill_recepcion_mal_estado'], start=26):
            png = f'{i}_vista_{vista}_sql.png'

            @captura(png)
            def sql_vista(vista=vista, png=png):
                seleccionar(pg, vista)
                pg.locator('.dock-tab[data-node-key="id-sql"]').click()
                time.sleep(2.5)
                guardar(pg, png)
            sql_vista()
    finally:
        nav.close()


def seccion_erd(pw):
    nav, pg = nueva_pagina(pw, ancho=2400, alto=1500)
    try:
        @captura('30_erd_constelacion_dw.png')
        def erd():
            ruta(pg, 'Servers', SERVIDOR, 'Databases', BD, 'Schemas', 'dw')
            antes = list(pg.frames)
            menu_contextual(pg, 'dw', 'ERD For Schema')
            fr = nuevo_frame(pg, antes, '[data-label="Auto Align"]', segundos=90)
            time.sleep(3)
            fr.locator('[data-label="Zoom to Fit"]').first.click()
            time.sleep(3)
            guardar(pg, '30_erd_constelacion_dw.png', recorte_frame(pg, fr))
        erd()
    finally:
        try:
            cerrar_herramientas(pg)
        finally:
            nav.close()


def consultas_06():
    texto = (RAIZ / 'sql' / '06_consultas_analiticas.sql').read_text(encoding='utf-8')
    bloques = re.split(r'\n(?=-- \[Q\d\d\])', texto)
    for b in bloques:
        m = re.match(r'-- \[(Q\d\d)\] (.*)', b)
        if m:
            yield m.group(1), m.group(2), b.strip() + '\n'


def slug(t):
    t = t.lower()
    for a, b in zip('áéíóúñü', 'aeiounu'):
        t = t.replace(a, b)
    t = re.sub(r'\(.*?\)', '', t)
    t = re.sub(r'[^a-z0-9]+', '_', t).strip('_')
    return '_'.join(t.split('_')[:7])


def seccion_consultas(pw, solo=None):
    nav, pg = nueva_pagina(pw)
    try:
        ruta(pg, 'Servers', SERVIDOR, 'Databases', BD)
        for q, titulo, sql in consultas_06():
            if solo and q not in solo:
                continue
            n = 40 + int(q[1:]) - 1
            png = f'{n}_{q.lower()}_{slug(titulo.split("·", 1)[-1])}.png'

            @captura(png)
            def correr(sql=sql, png=png):
                consulta_a_png(pg, BD, sql, png)
            correr()
    finally:
        nav.close()


def seccion_pruebas(pw):
    nav, pg = nueva_pagina(pw)
    try:
        ruta(pg, 'Servers', SERVIDOR, 'Databases', BD)
        texto = (RAIZ / 'sql' / '99_pruebas.sql').read_text(encoding='utf-8')
        # pgAdmin no ejecuta comandos de psql (\set, \echo): se quitan esas líneas y se
        # agrega al final un resumen por grupo de la tabla temporal «prueba».
        sql = '\n'.join(l for l in texto.splitlines() if not l.startswith('\\'))
        sql += ('\n\n-- (agregado para pgAdmin) Resumen de sql/99_pruebas.sql por grupo\n'
                "SELECT coalesce(grupo, 'TOTAL') AS grupo, count(*) AS pruebas,\n"
                '       count(*) FILTER (WHERE conforme) AS conformes,\n'
                '       count(*) FILTER (WHERE NOT conforme) AS fallidas\n'
                '  FROM prueba GROUP BY ROLLUP (grupo) ORDER BY grupo NULLS LAST;\n')
        fr = abrir_query_tool(pg, BD)
        try:
            @captura('70_pruebas_99_resumen.png')
            def resumen():
                ejecutar(fr, sql, segundos=120)
                n = filas(fr)
                acomodar(pg, fr, 'x\n' * 20, n)   # el editor muestra el final del script
                fr.locator('.cm-content').first.click()
                fr.page.keyboard.press('ControlOrMeta+End')
                time.sleep(1)
                guardar(pg, '70_pruebas_99_resumen.png', recorte_frame(pg, fr))
            resumen()

            @captura('71_pruebas_99_detalle_vistas.png')
            def detalle():
                det = ("-- Detalle de las pruebas de las vistas (grupos 7, 8 y 9) en la misma sesión\n"
                       "SELECT n, grupo, prueba, esperado, obtenido,\n"
                       "       CASE WHEN conforme THEN '✔' ELSE '✘ FALLA' END AS resultado\n"
                       "  FROM prueba WHERE grupo >= '7' ORDER BY n;")
                ejecutar(fr, det)
                acomodar(pg, fr, det, filas(fr))
                guardar(pg, '71_pruebas_99_detalle_vistas.png', recorte_frame(pg, fr))
            detalle()
        finally:
            cerrar_herramientas(pg)
    finally:
        nav.close()


def seccion_psql(pw):
    nav, pg = nueva_pagina(pw, ancho=1900, alto=1000)
    try:
        ruta(pg, 'Servers', SERVIDOR, 'Databases', BD)
        antes = list(pg.frames)
        menu_contextual(pg, BD, 'PSQL Tool')
        fr = nuevo_frame(pg, antes, '.xterm', segundos=45)
        time.sleep(3)

        def escribir(cmd, espera=2.5):
            fr.locator('.xterm').first.click()
            pg.keyboard.type(cmd + '\n', delay=15)
            time.sleep(espera)

        @captura('80_psql_esquemas_tablas_vistas.png')
        def listas():
            escribir('\\pset pager off')
            escribir('\\dn')
            escribir('\\dt dw.*')
            escribir('\\dv mart.*')
            guardar(pg, '80_psql_esquemas_tablas_vistas.png', recorte_frame(pg, fr))
        listas()

        @captura('81_psql_d_fact_baja.png')
        def describir():
            pg.set_viewport_size({'width': 1900, 'height': 1250})
            time.sleep(1)
            escribir('\\! clear', 1.5)
            pg.keyboard.press('Control+l')
            time.sleep(1)
            escribir('\\pset format wrapped')
            escribir('\\d+ dw.fact_baja', 3)
            guardar(pg, '81_psql_d_fact_baja.png', recorte_frame(pg, fr))
        describir()
    finally:
        try:
            cerrar_herramientas(pg)
        finally:
            nav.close()


SECCIONES = {'arbol': seccion_arbol, 'ddl': seccion_ddl, 'hechos': seccion_hechos, 'erd': seccion_erd,
             'consultas': seccion_consultas, 'pruebas': seccion_pruebas, 'psql': seccion_psql}


def main(args):
    pedidas = [a for a in args if a in SECCIONES] or list(SECCIONES)
    solo = {a.upper() for a in args if re.fullmatch(r'[qQ]\d\d', a)} or None
    with sync_playwright() as pw:
        for s in pedidas:
            log(f'=== sección {s}')
            try:
                if s == 'consultas':
                    seccion_consultas(pw, solo)
                else:
                    SECCIONES[s](pw)
            except Exception as e:  # noqa: BLE001
                resultados.append((f'sección {s}', 'FALLÓ', str(e).splitlines()[0][:200]))
                log(f'  FALLÓ sección {s}: {str(e).splitlines()[0][:200]}')
    log('=== resumen')
    for nombre, res, msg in resultados:
        log(f'{res:6} {nombre} {msg}')
    return 1 if any(r != 'ok' for _, r, _ in resultados) else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
