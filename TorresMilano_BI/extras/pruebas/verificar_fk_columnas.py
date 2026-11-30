"""Prueba de regresión: el modelo TMDL coincide con la base PostgreSQL (solo lectura).

Uso (desde la carpeta del proyecto, con el Docker de postgres/ en marcha):
    python3 -I TorresMilano_BI/extras/pruebas/verificar_fk_columnas.py [carpeta TorresMilano_BI]

Conexión, en este orden:
  1. TM_PSQL: comando psql completo, por ejemplo  TM_PSQL="psql -h 127.0.0.1 -p 5433 -U torres -d torres_milano"
  2. psql instalado en el equipo y variables PGHOST/PGPORT/PGUSER/PGPASSWORD/PGDATABASE definidas;
  3. psql dentro del contenedor:  docker exec -i <TM_PG_CONTENEDOR, por defecto torres_milano_postgres> psql -U torres -d torres_milano

Comprueba:
  1. Las relaciones de relationships.tmdl son exactamente las llaves foráneas de las tablas de hechos de dw.
  2. Cada tabla importada (partición M con navegación {[Schema = "...", Item = "..."]}, con o sin espacios) trae
     todas las columnas de PostgreSQL, ninguna de más, y con un dataType compatible con el tipo de PostgreSQL.
  3. Se revisaron todas las tablas importadas: tantas como particiones M y exactamente TABLAS_IMPORTADAS (16).
     Así la prueba no puede pasar «en vacío» si cambia el formato de la navegación.
Termina con código 1 si hay alguna diferencia o si no puede consultar la base.
"""
import glob
import os
import re
import shlex
import shutil
import subprocess
import sys

ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.abspath(
    os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
DEF = os.path.join(ROOT, 'TorresMilano_BI.SemanticModel', 'definition')

CONSULTA = r"""
BEGIN TRANSACTION READ ONLY;
SELECT 'FK|' || c.conrelid::regclass || '.' || a.attname || '|' || c.confrelid::regclass || '.' || af.attname
  FROM pg_constraint c
  JOIN pg_attribute a  ON a.attrelid = c.conrelid  AND a.attnum = c.conkey[1]
  JOIN pg_attribute af ON af.attrelid = c.confrelid AND af.attnum = c.confkey[1]
 WHERE c.contype = 'f' AND c.connamespace = 'dw'::regnamespace
 ORDER BY 1;
SELECT 'COL|' || table_schema || '.' || table_name || '|' || column_name || '|' || data_type
  FROM information_schema.columns WHERE table_schema IN ('dw', 'stg') ORDER BY 1;
ROLLBACK;
"""
TABLAS_IMPORTADAS = 16  # 14 de dw + 2 de stg
NAVEGACION = re.compile(r'\{\s*\[\s*Schema\s*=\s*"(\w+)"\s*,\s*Item\s*=\s*"(\w+)"\s*\]\s*\}')
PARTICION_M = re.compile(r'^\tpartition .+ = m\s*$', re.M)
TIPOS = {'integer': 'int64', 'bigint': 'int64', 'smallint': 'int64', 'numeric': 'double', 'character varying': 'string',
         'character': 'string', 'text': 'string', 'boolean': 'boolean', 'date': 'dateTime'}


def comando_psql():
    if os.environ.get('TM_PSQL'):
        return shlex.split(os.environ['TM_PSQL'])
    if shutil.which('psql') and os.environ.get('PGHOST'):
        return ['psql']
    return ['docker', 'exec', '-i', os.environ.get('TM_PG_CONTENEDOR', 'torres_milano_postgres'),
            'psql', '-U', 'torres', '-d', 'torres_milano']


def main():
    cmd = comando_psql() + ['-X', '-q', '-At', '-v', 'ON_ERROR_STOP=1']
    try:
        r = subprocess.run(cmd, input=CONSULTA, capture_output=True, text=True, timeout=120)
    except (OSError, subprocess.TimeoutExpired) as e:
        print('FALLA no se pudo ejecutar psql:', e)
        return 1
    if r.returncode != 0:
        print('FALLA psql terminó con código', r.returncode, r.stderr.strip())
        return 1
    lineas = r.stdout.splitlines()
    fks = {(l.split('|')[1].replace('dw.', ''), l.split('|')[2].replace('dw.', ''))
           for l in lineas if l.startswith('FK|') and '.fact_' in l.split('|')[1]}
    cols = {}
    for l in lineas:
        if l.startswith('COL|'):
            _, t, c, ty = l.split('|')
            cols.setdefault(t, {})[c] = ty
    fallas = []
    if not fks or not cols:
        fallas.append('la consulta no devolvió llaves foráneas o columnas')

    rel = open(os.path.join(DEF, 'relationships.tmdl'), encoding='utf-8').read()
    rels = set(zip(re.findall(r'fromColumn: (\S+)', rel), re.findall(r'toColumn: (\S+)', rel)))
    for x in sorted(fks - rels):
        fallas.append(f'llave foránea sin relación en el modelo: {x[0]} -> {x[1]}')
    for x in sorted(rels - fks):
        fallas.append(f'relación del modelo sin llave foránea en PostgreSQL: {x[0]} -> {x[1]}')

    tablas, importadas = 0, 0
    for f in sorted(glob.glob(os.path.join(DEF, 'tables', '*.tmdl'))):
        txt = open(f, encoding='utf-8').read()
        es_m = bool(PARTICION_M.search(txt))
        importadas += es_m
        nav = NAVEGACION.search(txt)
        if not nav:
            if es_m:
                fallas.append(f'{os.path.basename(f)}: partición M sin navegación {{[Schema = ..., Item = ...]}} reconocible')
            continue
        tablas += 1
        t = f'{nav.group(1)}.{nav.group(2)}'
        if t not in cols:
            fallas.append(f'{os.path.basename(f)}: {t} no existe en PostgreSQL')
            continue
        tm = {}
        for blk in re.split(r'\n\tcolumn ', txt)[1:]:
            dt = re.search(r'dataType: (\w+)', blk)
            sc = re.search(r'sourceColumn: (.+)', blk)
            if dt and sc:
                tm[sc.group(1).strip()] = dt.group(1)
        for c, ty in cols[t].items():
            if c not in tm:
                fallas.append(f'{t}.{c}: columna de PostgreSQL no importada')
            elif TIPOS.get(ty) != tm[c]:
                fallas.append(f'{t}.{c}: tipo {ty} en PostgreSQL y dataType {tm[c]} en el modelo')
        for c in tm:
            if c not in cols[t]:
                fallas.append(f'{t}.{c}: columna del modelo que no existe en PostgreSQL')

    if tablas != importadas or importadas != TABLAS_IMPORTADAS:
        fallas.append(f'tablas revisadas {tablas} · particiones M {importadas} · se esperan {TABLAS_IMPORTADAS} y {TABLAS_IMPORTADAS}')
    print(f'llaves foráneas en dw: {len(fks)} · relaciones en el modelo: {len(rels)} · '
          f'tablas importadas revisadas: {tablas} de {importadas} particiones M')
    for x in fallas:
        print('FALLA', x)
    print('RESULTADO:', 'OK' if not fallas else f'{len(fallas)} falla(s)')
    return 1 if fallas else 0


sys.exit(main())
