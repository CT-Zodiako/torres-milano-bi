#!/usr/bin/env python3
"""Prueba de regresión de los entregables (documento Word y diapositivas).

Comprueba, solo con la biblioteca estándar, que no vuelvan las inconsistencias halladas en la
verificación final:

  1. La diapositiva 15 dice «6 conformadas» y no «5 conformadas».
  2. Cada «N comprobaciones» del documento y de las diapositivas (incluidas las notas) es igual
     a «N correctas» de metabase/README.md (resultado de metabase/verificar_metabase.py).
  3. Cada imagen de los anexos A y B del documento es, byte a byte (SHA-1), una de las capturas
     PNG de evidencias/postgres o metabase/capturas.
  4. Cada «Tabla N» citada en evidencias/README.md existe como título de tabla en el documento y
     trata del mismo tema que la línea que la cita (comparten al menos dos palabras clave).
  5. El documento no tiene texto resaltado.
  6. «1,1 %» no aparece en el contexto «sin la planta» / «sin ella» (documento, columna
     «Sin la planta» de la tabla de sensibilidad y diapositivas).
  7. El texto de PN-01 a PN-05 de la diapositiva 13 es igual a la pregunta de negocio de la
     Tabla 6 del documento.

    python3 -I evidencias/verificar_entregables.py [documento.docx] [diapositivas.pptx]

Sin argumentos usa Torres_Milano_Trabajo_Final_corregido.docx y Sustentacion_Torres_de_Milano.pptx
de la carpeta del proyecto. Termina con código 1 si alguna comprobación falla.
"""
import glob
import hashlib
import os
import posixpath
import re
import sys
import unicodedata
import xml.etree.ElementTree as ET
import zipfile

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
W = '{http://schemas.openxmlformats.org/wordprocessingml/2006/main}'
A = '{http://schemas.openxmlformats.org/drawingml/2006/main}'
P = '{http://schemas.openxmlformats.org/presentationml/2006/main}'
R = '{http://schemas.openxmlformats.org/officeDocument/2006/relationships}'
PR = '{http://schemas.openxmlformats.org/package/2006/relationships}'

SIN_PLANTA = re.compile(r'sin (la planta|ella)', re.I)
UNO_UNO = re.compile(r'(?<![\d,])1,1\s*%')


# ---------------------------------------------------------------- lectura de los archivos
def rels(z, parte):
    carpeta, nombre = posixpath.split(parte)
    raiz = ET.fromstring(z.read(posixpath.join(carpeta, '_rels', nombre + '.rels')))
    return {r.get('Id'): (r.get('Type'), posixpath.normpath(posixpath.join(carpeta, r.get('Target'))))
            for r in raiz.iter(PR + 'Relationship') if r.get('TargetMode') != 'External'}


def texto_w(el):
    return ''.join(t.text or '' for t in el.iter(W + 't'))


def estilo(p):
    s = p.find(W + 'pPr/' + W + 'pStyle')
    return s.get(W + 'val') if s is not None else ''


class Documento:
    def __init__(self, ruta):
        self.z = zipfile.ZipFile(ruta)
        self.xml = ET.fromstring(self.z.read('word/document.xml'))
        self.cuerpo = self.xml.find(W + 'body')
        self.rels = rels(self.z, 'word/document.xml')
        self.parrafos = list(self.cuerpo.iter(W + 'p'))

    def titulos(self, prefijo):
        """Títulos de tabla o figura (estilo Caption) → {número: texto}."""
        salida = {}
        for p in self.parrafos:
            m = re.match(prefijo + r' (\d+)\.\s*(.*)', texto_w(p))
            if m and estilo(p) == 'Caption':
                salida[int(m.group(1))] = m.group(2)
        return salida

    def tabla_tras_titulo(self, numero):
        hijos = list(self.cuerpo)
        for i, el in enumerate(hijos):
            if el.tag == W + 'p' and estilo(el) == 'Caption' and texto_w(el).startswith(f'Tabla {numero}.'):
                return next((h for h in hijos[i + 1:] if h.tag == W + 'tbl'), None)
        return None


def filas(tabla):
    return [[texto_w(c) for c in f.iter(W + 'tc')] for f in tabla.iter(W + 'tr')]


class Diapositivas:
    def __init__(self, ruta):
        self.z = zipfile.ZipFile(ruta)
        r = rels(self.z, 'ppt/presentation.xml')
        pres = ET.fromstring(self.z.read('ppt/presentation.xml'))
        self.partes = [r[s.get(R + 'id')][1] for s in pres.iter(P + 'sldId')]

    def formas(self, n):
        """Textos de cada forma de la diapositiva n (desde 1), en el orden del archivo."""
        xml = ET.fromstring(self.z.read(self.partes[n - 1]))
        return ['\n'.join(''.join(t.text or '' for t in p.iter(A + 't')) for p in sp.iter(A + 'p'))
                for sp in xml.iter(P + 'sp')]

    def parrafos(self):
        """(lugar, párrafo) de todas las diapositivas y sus notas."""
        for n, parte in enumerate(self.partes, 1):
            lugares = [(f'diapositiva {n}', parte)]
            lugares += [(f'notas {n}', destino) for tipo, destino in rels(self.z, parte).values()
                        if tipo.endswith('/notesSlide')]
            for lugar, p in lugares:
                for par in ET.fromstring(self.z.read(p)).iter(A + 'p'):
                    yield lugar, ''.join(t.text or '' for t in par.iter(A + 't'))


# ---------------------------------------------------------------- comprobaciones
def raices(texto):
    """Palabras de 5 letras o más, sin tildes, recortadas a 5 letras (tolera plurales)."""
    plano = unicodedata.normalize('NFKD', texto.lower()).encode('ascii', 'ignore').decode()
    return {p[:5] for p in re.findall(r'[a-z]{5,}', plano)}


def main():
    ruta_docx = sys.argv[1] if len(sys.argv) > 1 else os.path.join(RAIZ, 'Torres_Milano_Trabajo_Final_corregido.docx')
    ruta_pptx = sys.argv[2] if len(sys.argv) > 2 else os.path.join(RAIZ, 'Sustentacion_Torres_de_Milano.pptx')
    doc, dia = Documento(ruta_docx), Diapositivas(ruta_pptx)
    resultados = []

    def comprobar(nombre, errores, correcto):
        resultados.append((not errores, nombre, '; '.join(errores) if errores else correcto))

    # 1. Diapositiva 15
    t15 = '\n'.join(dia.formas(15))
    errores = (['no dice «6 conformadas»'] if '6 conformadas' not in t15 else []) + \
              (['dice «5 conformadas»'] if '5 conformadas' in t15 else [])
    comprobar('diapositiva 15: seis dimensiones conformadas', errores, 'dice «6 conformadas»')

    # 2. N comprobaciones = N correctas del verificador de Metabase
    leeme = open(os.path.join(RAIZ, 'metabase', 'README.md'), encoding='utf-8').read()
    correctas = re.findall(r'(\d+) correctas', leeme)
    errores = [] if len(set(correctas)) == 1 else [f'metabase/README.md «N correctas»: {correctas}']
    citas = [('documento', m) for p in doc.parrafos for m in re.findall(r'(\d+) comprobaciones', texto_w(p))]
    citas += [(lugar, m) for lugar, t in dia.parrafos() for m in re.findall(r'(\d+) comprobaciones', t)]
    if not any(l == 'documento' for l, _ in citas) or not any(l != 'documento' for l, _ in citas):
        errores.append(f'faltan citas «N comprobaciones» en el documento o en las diapositivas: {citas}')
    errores += [f'{lugar}: {n} comprobaciones (README: {correctas[0] if correctas else "?"})'
                for lugar, n in citas if correctas and n != correctas[0]]
    comprobar('«N comprobaciones» = «N correctas» de metabase/README.md', errores,
              f'{len(citas)} citas, todas {correctas[0] if correctas else ""}')

    # 3. Imágenes de los anexos A y B
    capturas = {hashlib.sha1(open(f, 'rb').read()).hexdigest(): os.path.relpath(f, RAIZ)
                for d in ('evidencias/postgres', 'metabase/capturas')
                for f in glob.glob(os.path.join(RAIZ, d, '*.png'))}
    en_anexo, imagenes, errores = False, [], []
    for p in doc.parrafos:
        t = texto_w(p)
        if estilo(p).startswith('Heading') or estilo(p).startswith('Ttulo'):
            en_anexo = t.upper().startswith(('ANEXO A', 'ANEXO B'))
        if en_anexo:
            imagenes += [doc.rels[b.get(R + 'embed')][1] for b in p.iter(A + 'blip')]
    for img in imagenes:
        if hashlib.sha1(doc.z.read(img)).hexdigest() not in capturas:
            errores.append(f'{img} no es ninguna captura PNG del proyecto')
    if not imagenes:
        errores.append('no se encontraron imágenes en los anexos A y B')
    comprobar('imágenes de los anexos = capturas reales (SHA-1)', errores, f'{len(imagenes)} imágenes')

    # 4. «Tabla N» de evidencias/README.md
    tablas = doc.titulos('Tabla')
    errores, n_citas = [], 0
    for linea in open(os.path.join(RAIZ, 'evidencias', 'README.md'), encoding='utf-8'):
        for m in re.finditer(r'Tabla (\d+)', linea):
            n_citas += 1
            n = int(m.group(1))
            if n not in tablas:
                errores.append(f'Tabla {n} no existe en el documento')
            elif len(raices(tablas[n]) & raices(linea.replace(m.group(0), ''))) < 2:
                errores.append(f'Tabla {n} («{tablas[n]}») no corresponde a: {linea.strip()[:90]}')
    comprobar('«Tabla N» de evidencias/README.md', errores, f'{n_citas} citas correctas')

    # 5. Sin resaltado
    resaltados = [texto_w(r) for r in doc.xml.iter(W + 'r')
                  if (h := r.find(W + 'rPr/' + W + 'highlight')) is not None and h.get(W + 'val') != 'none']
    comprobar('documento sin texto resaltado', [f'{len(resaltados)} fragmentos: {resaltados}'] if resaltados else [],
              '0 fragmentos resaltados')

    # 6. «1,1 %» en el contexto «sin la planta»
    errores = [f'documento: {texto_w(p)[:100]}' for p in doc.parrafos
               if UNO_UNO.search(texto_w(p)) and SIN_PLANTA.search(texto_w(p))]
    errores += [f'{lugar}: {t[:100]}' for lugar, t in dia.parrafos() if UNO_UNO.search(t) and SIN_PLANTA.search(t)]
    columnas = 0
    for tabla in doc.cuerpo.iter(W + 'tbl'):
        f = filas(tabla)
        if f and 'Sin la planta' in f[0]:
            columnas += 1
            j = f[0].index('Sin la planta')
            errores += [f'tabla «Sin la planta», fila «{fila[0]}»: {fila[j]}' for fila in f[1:]
                        if j < len(fila) and UNO_UNO.search(fila[j])]
    if not columnas:
        errores.append('no se encontró la tabla con la columna «Sin la planta»')
    comprobar('sin «1,1 %» en el contexto «sin la planta»', errores, 'no aparece')

    # 7. PN de la diapositiva 13 = Tabla 6
    tabla6 = doc.tabla_tras_titulo(6)
    pn_doc = {f[0].strip(): f[1].strip() for f in filas(tabla6) if re.fullmatch(r'PN-0\d', f[0].strip())} \
        if tabla6 is not None else {}
    formas = [t for t in dia.formas(13) if t.strip()]
    pn_dia = {t.strip(): formas[i + 1].strip() for i, t in enumerate(formas[:-1]) if re.fullmatch(r'PN-0\d', t.strip())}
    errores = [] if len(pn_doc) == 5 else [f'Tabla 6 con {len(pn_doc)} preguntas']
    errores += [f'{k}: diapositiva «{pn_dia.get(k)}» ≠ Tabla 6 «{v}»' for k, v in sorted(pn_doc.items())
                if pn_dia.get(k) != v]
    comprobar('diapositiva 13: PN-01 a PN-05 iguales a la Tabla 6', errores, '5 preguntas iguales')

    for ok, nombre, detalle in resultados:
        print(f"{'✔' if ok else '✘'} {nombre}: {detalle}")
    fallos = sum(1 for r in resultados if not r[0])
    print(f'\n{len(resultados) - fallos} correctas, {fallos} fallidas de {len(resultados)}')
    return 1 if fallos else 0


if __name__ == '__main__':
    sys.exit(main())
