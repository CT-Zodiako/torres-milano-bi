"""Prueba de regresión del PBIP sin Power BI Desktop (solo biblioteca estándar de Python 3).

Uso (desde la carpeta del proyecto):
    python3 -I TorresMilano_BI/extras/pruebas/verificar_referencias.py [carpeta TorresMilano_BI]

Comprueba:
  1. Referencias: cada tabla, columna y medida que usa el informe (PBIR) existe en el modelo (TMDL),
     resolviendo los alias de 'From'; y cada queryRef es «Tabla.Campo».
  2. DAX: paréntesis y llaves balanceados y solo funciones conocidas en medidas y tablas calculadas.
  3. Roles de los visuales: cada rol de consulta es un nombre que Power BI Desktop usa para ese tipo de visual.
  4. Reglas de la revisión:
     R1 la página de obtener detalles solo recibe el filtro del material (acceptsFilterContext = None);
     R2 el parámetro de campos no ofrece cantidades que suman unidades de materiales distintos;
     R3 una etiqueta con un año fijo («vs 2021») solo se usa si la medida fija ese año;
     R4 existe la segmentación de proveedor y un filtro de visual Not(In(dim_proveedor[sk_proveedor], {-1L}))
        excluye el miembro -1 «No aplica»;
     R5 el parámetro Servidor apunta a 127.0.0.1 (Docker publica solo en IPv4).
Termina con código 1 si alguna comprobación falla.
"""
import glob
import json
import os
import re
import sys

ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.abspath(
    os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
DEF = os.path.join(ROOT, 'TorresMilano_BI.SemanticModel', 'definition')
PAGES = os.path.join(ROOT, 'TorresMilano_BI.Report', 'definition', 'pages')

FUNCIONES = set('''SUM COUNTROWS CALCULATE KEEPFILTERS DIVIDE REMOVEFILTERS ALLSELECTED ADDCOLUMNS SUMX FILTER IF
ISBLANK BLANK TOPN NOT TRUE FALSE LASTNONBLANK FORMAT MAXX COALESCE DISTINCTCOUNT RELATED DISTINCTCOUNTNOBLANK
VALUES ISEMPTY CALCULATETABLE ABS LEFT SAMEPERIODLASTYEAR INT MIN ISFILTERED CONCATENATEX SELECTEDVALUE NAMEOF
GENERATESERIES ROW IN DESC ASC'''.split())

ROLES = {  # roles de consulta que guarda Power BI Desktop por tipo de visual
    'card': {'Values'}, 'multiRowCard': {'Values'}, 'slicer': {'Values'}, 'tableEx': {'Values'},
    'pivotTable': {'Rows', 'Columns', 'Values'},
    'clusteredBarChart': {'Category', 'Y', 'Series', 'Tooltips'},
    'clusteredColumnChart': {'Category', 'Y', 'Series', 'Tooltips'},
    'columnChart': {'Category', 'Y', 'Series', 'Tooltips'},
    'barChart': {'Category', 'Y', 'Series', 'Tooltips'},
    'lineChart': {'Category', 'Y', 'Series', 'Tooltips'},
    'lineClusteredColumnComboChart': {'Category', 'Y', 'Y2', 'Series', 'Tooltips'},
    'donutChart': {'Category', 'Y', 'Tooltips'}, 'pieChart': {'Category', 'Y', 'Tooltips'},
    'textbox': set(), 'actionButton': set(),
}

errores = []


def error(grupo, msg):
    errores.append(f'[{grupo}] {msg}')


def nombre(s):
    s = s.strip()
    if s.startswith("'"):
        return s[1:s.rindex("'")].replace("''", "'")
    return re.split(r'[\s=]', s)[0]


# ------------------------------------------------------------------ modelo TMDL
modelo, cuerpos, calculadas = {}, {}, {}
for f in sorted(glob.glob(os.path.join(DEF, 'tables', '*.tmdl'))):
    txt = open(f, encoding='utf-8').read()
    tabla = nombre(re.search(r'^table (.+)$', txt, re.M).group(1))
    cols = {nombre(c) for c in re.findall(r'^\tcolumn (.+)$', txt, re.M)}
    meds = {}
    for m in re.finditer(r"^\tmeasure ((?:'(?:[^']|'')*')|[^\s=]+) =[ \t]*(.*)\n((?:\t\t\t.*\n|[ \t]*\n)*)", txt, re.M):
        meds[nombre(m.group(1))] = (m.group(2) + '\n' + m.group(3)).strip()
    modelo[tabla] = (cols, set(meds))
    cuerpos.update({(tabla, k): v for k, v in meds.items()})
    for m in re.finditer(r'^\tpartition .+ = calculated\n(?:\t\t.*\n)*?\t\tsource =[ \t]*(.*)\n((?:\t\t\t\t.*\n)*)', txt, re.M):
        calculadas[tabla] = (m.group(1) + '\n' + m.group(2)).strip()
medidas = {m: t for (t, m) in cuerpos}

# ------------------------------------------------------------------ 1. referencias del informe
n_refs = 0


def recorrer(nodo, ruta, alias):
    global n_refs
    if isinstance(nodo, dict):
        if isinstance(nodo.get('From'), list):
            alias = dict(alias)
            alias.update({x['Name']: x['Entity'] for x in nodo['From']})
        for k in ('Column', 'Measure', 'Hierarchy', 'HierarchyLevel'):
            v = nodo.get(k)
            if isinstance(v, dict) and isinstance(v.get('Expression'), dict) and 'SourceRef' in v['Expression']:
                sr = v['Expression']['SourceRef']
                ent, prop = sr.get('Entity') or alias.get(sr.get('Source')), v.get('Property')
                n_refs += 1
                if ent not in modelo:
                    error('REF', f'{ruta}: tabla {ent!r} no existe ({k} {prop})')
                elif k == 'Measure' and prop not in modelo[ent][1]:
                    error('REF', f'{ruta}: medida {ent}[{prop}] no existe')
                elif k == 'Column' and prop not in modelo[ent][0]:
                    error('REF', f'{ruta}: columna {ent}[{prop}] no existe')
        for v in nodo.values():
            recorrer(v, ruta, alias)
    elif isinstance(nodo, list):
        for v in nodo:
            recorrer(v, ruta, alias)


paginas, visuales = {}, []
for f in sorted(glob.glob(os.path.join(ROOT, 'TorresMilano_BI.Report', 'definition', '**', '*.json'), recursive=True)):
    rel = os.path.relpath(f, ROOT)
    doc = json.load(open(f, encoding='utf-8'))
    recorrer(doc, rel, {})
    if f.endswith('page.json'):
        paginas[rel] = doc
    if f.endswith('visual.json'):
        visuales.append((rel, doc))
        v = doc.get('visual', {})
        estado = v.get('query', {}).get('queryState', {})
        # 3. roles por tipo de visual
        tipo = v.get('visualType')
        if tipo not in ROLES:
            error('ROL', f'{rel}: tipo de visual desconocido {tipo!r}')
        else:
            for rol in estado:
                if rol not in ROLES[tipo]:
                    error('ROL', f'{rel}: rol {rol!r} no válido para {tipo} (válidos: {sorted(ROLES[tipo])})')
        for rol, st in estado.items():
            for p in st.get('projections', []):
                campo = p['field']
                k = next(iter(campo))
                sr = campo[k].get('Expression', {}).get('SourceRef') if isinstance(campo[k], dict) else None
                if sr is None:
                    error('REF', f'{rel}: proyección {k} sin SourceRef directo (queryRef {p.get("queryRef")!r}); '
                                 'esta prueba solo admite columnas y medidas')
                    continue
                ent = sr.get('Entity')
                if p.get('queryRef') != f'{ent}.{campo[k].get("Property")}':
                    error('REF', f'{rel}: queryRef {p.get("queryRef")!r} ≠ {ent}.{campo[k].get("Property")}')

# ------------------------------------------------------------------ 2. DAX
for (tabla, med), cuerpo in sorted(cuerpos.items()):
    limpio = re.sub(r'"(?:[^"]|"")*"', '""', cuerpo)
    limpio = re.sub(r"'(?:[^']|'')*'", 'T', limpio)
    limpio = re.sub(r'\[[^\]]*\]', '[x]', limpio)
    if limpio.count('(') != limpio.count(')') or limpio.count('{') != limpio.count('}'):
        error('DAX', f'{tabla}[{med}]: paréntesis o llaves sin balancear')
    for fn in re.findall(r'\b([A-Z][A-Z0-9_.]*)\s*\(', limpio):
        if fn not in FUNCIONES:
            error('DAX', f'{tabla}[{med}]: función desconocida {fn}')
for tabla, fuente in sorted(calculadas.items()):
    limpio = re.sub(r'"(?:[^"]|"")*"', '""', fuente)
    if limpio.count('(') != limpio.count(')') or limpio.count('{') != limpio.count('}'):
        error('DAX', f'tabla calculada {tabla}: paréntesis o llaves sin balancear')
    for t, m in re.findall(r"NAMEOF\(\s*'((?:[^']|'')+)'\[([^\]]+)\]\)", fuente):
        if m not in modelo.get(t.replace("''", "'"), (set(), set()))[1]:
            error('DAX', f'tabla calculada {tabla}: NAMEOF a medida inexistente {t}[{m}]')

# ------------------------------------------------------------------ 4. reglas de la revisión
# R1: obtener detalles solo con el filtro del material
dt = [(r, p) for r, p in paginas.items() if p.get('pageBinding', {}).get('type') == 'Drillthrough']
if not dt:
    error('R1', 'no hay página de obtener detalles')
for r, p in dt:
    if p['pageBinding'].get('acceptsFilterContext') != 'None':
        error('R1', f'{r}: la página de obtener detalles recibe todos los filtros de la página de origen '
                    f'(acceptsFilterContext = {p["pageBinding"].get("acceptsFilterContext", "Default")!r}); se espera "None"')
# R2: opciones del parámetro de campos
fp = calculadas.get('Métrica principal', '')
opciones = re.findall(r"\(\s*\"((?:[^\"]|\"\")*)\"\s*,\s*NAMEOF\(\s*'(?:[^']|'')+'\[([^\]]+)\]\)", fp)
if not opciones:
    error('R2', "no se encontraron opciones en la tabla 'Métrica principal'")
for etiqueta, med in opciones:
    if med.startswith('Cantidad'):
        error('R2', f'el parámetro de campos ofrece «{etiqueta}» ([{med}]): suma unidades de materiales distintos')
# R3: años fijos en etiquetas
for rel, doc in visuales:
    for st in doc.get('visual', {}).get('query', {}).get('queryState', {}).values():
        for p in st.get('projections', []):
            anios = re.findall(r'\b(20\d\d)\b', p.get('displayName', ''))
            if anios and 'Measure' in p['field']:
                med = p['field']['Measure']['Property']
                cuerpo = cuerpos.get((medidas.get(med), med), '')
                for a in anios:
                    if a not in cuerpo:
                        error('R3', f'{rel}: la etiqueta «{p["displayName"]}» dice {a} pero [{med}] no fija ese año')
# R4: segmentación de proveedor sin «No aplica»
seg_prov = [(rel, doc) for rel, doc in visuales if doc['visual'].get('visualType') == 'slicer' and any(
    p['field'].get('Column', {}).get('Property') == 'nombre_proveedor'
    for st in doc['visual'].get('query', {}).get('queryState', {}).values() for p in st.get('projections', []))]
if not seg_prov:
    error('R4', 'no se encontró la segmentación de dim_proveedor[nombre_proveedor]')


def excluye_no_aplica(flt):
    """Filtro de visual Not(In(dim_proveedor[sk_proveedor], {-1L}))."""
    campo = flt.get('field', {}).get('Column', {})
    if campo.get('Property') != 'sk_proveedor' or campo.get('Expression', {}).get('SourceRef', {}).get('Entity') != 'dim_proveedor':
        return False
    definicion = flt.get('filter', {})
    alias = {x.get('Name'): x.get('Entity') for x in definicion.get('From', [])}
    for w in definicion.get('Where', []):
        cin = w.get('Condition', {}).get('Not', {}).get('Expression', {}).get('In', {})
        exprs, valores = cin.get('Expressions', []), cin.get('Values', [])
        if len(exprs) != 1 or valores != [[{'Literal': {'Value': '-1L'}}]]:
            continue
        col = exprs[0].get('Column', {})
        sr = col.get('Expression', {}).get('SourceRef', {})
        if col.get('Property') == 'sk_proveedor' and (sr.get('Entity') or alias.get(sr.get('Source'))) == 'dim_proveedor':
            return True
    return False


for rel, doc in seg_prov:
    ok = any(excluye_no_aplica(flt) for flt in doc.get('filterConfig', {}).get('filters', []))
    if not ok:
        error('R4', f'{rel}: la segmentación de proveedor no excluye sk_proveedor = -1 («No aplica»)')
# R5: servidor por defecto
expr = open(os.path.join(DEF, 'expressions.tmdl'), encoding='utf-8').read()
m = re.search(r'^expression Servidor = "([^"]*)"', expr, re.M)
if not m or m.group(1) != '127.0.0.1':
    error('R5', f'parámetro Servidor = {m.group(1) if m else None!r}; se espera "127.0.0.1"')

# ------------------------------------------------------------------ resultado
print(f'modelo: {len(modelo)} tablas · {sum(len(c) for c, _ in modelo.values())} columnas · {len(cuerpos)} medidas')
print(f'informe: {len(paginas)} páginas · {len(visuales)} visuales · {n_refs} referencias revisadas')
for e in errores:
    print('FALLA', e)
print('RESULTADO:', 'OK' if not errores else f'{len(errores)} falla(s)')
sys.exit(1 if errores else 0)
