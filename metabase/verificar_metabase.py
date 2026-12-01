#!/usr/bin/env python3
"""Prueba de aceptación del tablero de Metabase (Torres de Milano).

Consulta la API REST de Metabase (endpoint de ejecución de preguntas
POST /api/card/:id/query y el de tarjetas de tablero) y comprueba:

  1. Que las preguntas KPI de la colección «Torres de Milano» devuelven las cifras
     del documento (decisión D4) y los valores esperados del LEEME del PBIP.
  2. Que cada tarjeta de cada tablero de la colección se ejecuta sin error.
  3. Que los filtros de tablero están conectados: con Año = 2024 el costo de bajas
     del Resumen ejecutivo cambia y coincide con el costo 2024 de la tabla PN-05.

Solo usa la biblioteca estándar. Termina con código 1 si alguna comprobación falla.

    python3 -I metabase/verificar_metabase.py

Variables opcionales: TM_MB_URL (http://127.0.0.1:3000), TM_MB_EMAIL, TM_MB_PASSWORD.
"""
import json
import os
import sys
import urllib.error
import urllib.request
from decimal import Decimal

URL = os.environ.get('TM_MB_URL', 'http://127.0.0.1:3000').rstrip('/')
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
    pass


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
        raise Fallo(f'{metodo} {ruta} → HTTP {e.code}: {e.read().decode()[:300]}') from None
    except urllib.error.URLError as e:
        raise Fallo(f'{metodo} {ruta} → sin conexión con Metabase ({e.reason})') from None
    return json.loads(texto) if texto else None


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
        col = [c for c in items if c.get('name') == COLECCION and not c.get('archived')]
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

    return informe(resultados)


def informe(resultados):
    for ok, nombre, detalle in resultados:
        print(f"{'✔' if ok else '✘'} {nombre}: {detalle}")
    fallos = sum(1 for r in resultados if not r[0])
    print(f'\n{len(resultados) - fallos} correctas, {fallos} fallidas de {len(resultados)}')
    return 1 if fallos else 0


if __name__ == '__main__':
    sys.exit(main())
