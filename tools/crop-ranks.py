"""Recorta la planilla de 18 rangos (3 columnas x 6 filas) en public/img/ranks/1.png ... 18.png.

Uso:  python tools/crop-ranks.py ruta/a/la/planilla.jpg
Requiere: pip install opencv-python numpy

Orden de la planilla (columna por columna, de arriba hacia abajo):
  col 1: Silver I, II, III, IV, Silver Elite, Silver Elite Master        -> 1..6
  col 2: Gold Nova I, II, III, Gold Nova Master, Master Guardian I, II   -> 7..12
  col 3: MG Elite, DMG, Legendary Eagle, LEM, Supreme, The Global Elite  -> 13..18

Cada placa tiene un marco claro: se buscan esos rectángulos en toda la imagen,
así no depende de coordenadas exactas ni del tamaño de la imagen.
"""
import sys
from pathlib import Path

import cv2
import numpy as np

OUT = Path(__file__).resolve().parent.parent / 'public' / 'img' / 'ranks'


def find_plates(img):
    H, W = img.shape[:2]
    gray = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    mask = (gray > 165).astype(np.uint8) * 255
    mask = cv2.morphologyEx(mask, cv2.MORPH_CLOSE, np.ones((3, 3), np.uint8))
    contours, _ = cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    boxes = []
    for c in contours:
        x, y, w, h = cv2.boundingRect(c)
        # placa: más ancha que alta (~2.5:1) y de un tamaño razonable respecto de la planilla
        if w > W * 0.12 and h > H * 0.06 and 1.8 < w / h < 3.6:
            boxes.append((x, y, w, h))
    return boxes


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(1)
    img = cv2.imread(sys.argv[1], cv2.IMREAD_COLOR)
    if img is None:
        sys.exit(f'No se pudo abrir {sys.argv[1]}')
    boxes = find_plates(img)
    if len(boxes) != 18:
        sys.exit(f'Se encontraron {len(boxes)} placas en lugar de 18: revisá que sea la planilla completa.')
    # agrupar en 3 columnas por x y ordenar cada columna de arriba a abajo
    boxes.sort(key=lambda b: b[0])
    cols = [sorted(boxes[i * 6:(i + 1) * 6], key=lambda b: b[1]) for i in range(3)]
    OUT.mkdir(parents=True, exist_ok=True)
    n = 0
    for col in cols:
        for (x, y, w, h) in col:
            n += 1
            cv2.imwrite(str(OUT / f'{n}.png'), img[y:y + h, x:x + w])
            print(f'{n:2d}: {w}x{h} -> {OUT / f"{n}.png"}')


if __name__ == '__main__':
    main()
