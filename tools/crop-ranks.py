"""Recorta la planilla de 18 rangos (3 columnas x 6 filas) en public/img/ranks/1.webp ... 18.webp.

Uso:  python tools/crop-ranks.py ruta/a/la/planilla.jpg
Requiere: pip install opencv-python numpy pillow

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
from PIL import Image, ImageDraw

OUT = Path(__file__).resolve().parent.parent / 'public' / 'img' / 'ranks'


def find_plates(img):
    """Prueba umbrales de brillo de mayor a menor hasta encontrar las 18 placas.
    Las placas plateadas se separan bien con umbral alto; las azules (Gold Nova) necesitan uno más bajo."""
    H, W = img.shape[:2]
    gray = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    best = []
    for t in (165, 150, 135, 120, 100, 85):
        mask = (gray > t).astype(np.uint8) * 255
        mask = cv2.morphologyEx(mask, cv2.MORPH_CLOSE, np.ones((3, 3), np.uint8))
        contours, _ = cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
        boxes = []
        for c in contours:
            x, y, w, h = cv2.boundingRect(c)
            # placa completa: ~20% del ancho de la planilla, proporción ~2.5:1
            if W * 0.16 < w < W * 0.25 and 2.1 < w / h < 3.0:
                boxes.append((x, y, w, h))
        if len(boxes) == 18:
            return boxes
        if len(boxes) > len(best) and len(boxes) < 18:
            best = boxes
    return best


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
            # esquinas redondeadas transparentes y WebP (más liviano que PNG)
            plate = Image.fromarray(cv2.cvtColor(img[y:y + h, x:x + w], cv2.COLOR_BGR2RGB)).convert('RGBA')
            mask = Image.new('L', plate.size, 0)
            ImageDraw.Draw(mask).rounded_rectangle((0, 0, w - 1, h - 1), 7, fill=255)
            plate.putalpha(mask)
            for old in OUT.glob(f'{n}.*'):
                old.unlink()  # evita que quede un PNG viejo compitiendo con el WebP
            plate.save(OUT / f'{n}.webp', 'WEBP', quality=88, method=6)
            print(f'{n:2d}: {w}x{h} -> {OUT / f"{n}.webp"}')


if __name__ == '__main__':
    main()
