"""
Convierte texturas Valve .vtf (DXT1 / DXT5 / BGRA8888 / RGBA8888 ...) a .png para mostrarlas en la web.
Uso:  python tools/vtf2png.py <carpeta_vtf> <carpeta_salida> [tamaño_max]
Requiere: pip install pillow
Toma el mipmap mas grande del frame 0.
"""
import os
import struct
import sys

from PIL import Image

# formato VTF -> (bytes por bloque/pixel, es_bloque, decoder)
FORMATS = {
    0: ("RGBA", 4),   # RGBA8888
    1: ("ABGR", 4),   # ABGR8888
    2: ("RGB", 3),    # RGB888
    3: ("BGR", 3),    # BGR888
    12: ("BGRA", 4),  # BGRA8888
    13: ("DXT1", 8),
    14: ("DXT3", 16),
    15: ("DXT5", 16),
    16: ("BGRX", 4),  # BGRX8888
}


def level_size(fmt, w, h):
    name, bpp = FORMATS[fmt]
    if name.startswith("DXT"):
        return max(1, (w + 3) // 4) * max(1, (h + 3) // 4) * bpp
    return w * h * bpp


def lowres_size(fmt, w, h):
    if fmt == -1 or w == 0 or h == 0:
        return 0
    return level_size(fmt, w, h)


def convert(path, out_path, max_size=256):
    with open(path, "rb") as f:
        data = f.read()
    if data[:4] != b"VTF\0":
        raise ValueError("no es VTF")
    major, minor = struct.unpack_from("<2I", data, 4)
    header_size = struct.unpack_from("<I", data, 12)[0]
    width, height = struct.unpack_from("<2H", data, 16)
    frames = struct.unpack_from("<H", data, 24)[0] or 1
    fmt = struct.unpack_from("<i", data, 52)[0]
    mips = data[56]
    lr_fmt = struct.unpack_from("<i", data, 57)[0]
    lr_w, lr_h = data[61], data[62]
    depth = 1
    if (major, minor) >= (7, 2):
        depth = struct.unpack_from("<H", data, 63)[0] or 1
    if fmt not in FORMATS:
        raise ValueError(f"formato {fmt} no soportado")

    if (major, minor) >= (7, 3):
        # v7.3+: tabla de recursos; buscar recurso de imagen (tag 0x30)
        num_res = struct.unpack_from("<I", data, 68)[0]
        image_offset = None
        for i in range(num_res):
            tag, _flags, off = struct.unpack_from("<3sBI", data, 80 + i * 8)
            if tag == b"\x30\x00\x00":
                image_offset = off
        if image_offset is None:
            raise ValueError("sin recurso de imagen")
        faces = 1
        total = sum(level_size(fmt, max(1, width >> m), max(1, height >> m)) * frames * faces * depth
                    for m in range(mips))
        end = image_offset + total
    else:
        end = len(data)

    big = level_size(fmt, width, height)
    # el mip mas grande esta al final: frames * caras * big
    faces = 1
    start_largest = end - big * frames * faces * depth
    raw = data[start_largest:start_largest + big]

    name, _ = FORMATS[fmt]
    if name == "DXT1":
        img = Image.frombytes("RGBA", (width, height), raw, "bcn", 1)
    elif name == "DXT3":
        img = Image.frombytes("RGBA", (width, height), raw, "bcn", 2)
    elif name == "DXT5":
        img = Image.frombytes("RGBA", (width, height), raw, "bcn", 3)
    elif name in ("BGRA", "BGRX"):
        img = Image.frombytes("RGBA", (width, height), raw, "raw", "BGRA")
    elif name == "ABGR":
        img = Image.frombytes("RGBA", (width, height), raw, "raw", "ABGR")
    elif name == "BGR":
        img = Image.frombytes("RGB", (width, height), raw, "raw", "BGR")
    else:
        img = Image.frombytes(name if name != "RGB" else "RGB", (width, height), raw)

    img.thumbnail((max_size, max_size))
    img.save(out_path, optimize=True)


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(1)
    src, dst = sys.argv[1], sys.argv[2]
    max_size = int(sys.argv[3]) if len(sys.argv) > 3 else 256
    os.makedirs(dst, exist_ok=True)
    ok = fail = 0
    for fn in sorted(os.listdir(src)):
        if not fn.lower().endswith(".vtf"):
            continue
        try:
            convert(os.path.join(src, fn), os.path.join(dst, fn[:-4] + ".png"), max_size)
            ok += 1
        except Exception as e:  # noqa: BLE001
            fail += 1
            print(f"[x] {fn}: {e}")
    print(f"Convertidas: {ok}  Fallidas: {fail}")


if __name__ == "__main__":
    main()
