#!/usr/bin/env python3
"""Extract the Free Fire weapon table (id -> hud icon -> display name).

Source: the `FreeFire.app` bundle published in
https://github.com/gireevbatyr2-a11y/files-archive (release v1, FreeFire.zip).

    python3 tools/weapondata/extract.py /path/to/FreeFire.app/Data -o tools/weapondata/weapons.tsv

Output is a TSV with the columns

    id <TAB> hud_icon <TAB> name <TAB> type <TAB> subtype

`name` is resolved from the game's own localization: the hud icon name is
looked up in WorkshopIconLibrary (IconImg -> IconKey), and IconKey is resolved
through loc_id (ordered key list) + loc_<lang> (ordered values). When a key is
missing the name column stays empty and gen_headers.py derives a fallback.
"""
import argparse
import csv
import io
import os
import struct
import sys

# TextAsset names inside resources.assets
T_WEAPONS = "WeaponTable"
T_ICONS = "WorkshopIconLibrary"
T_LOC_KEYS = "loc_id"  # key list; its values are the "text" placeholder

# Column type codes (u16). High byte 1 means "CSV export uses a separator
# byte that follows the type"; the low byte is the value encoding.
_INT32 = 1
_INT32_ALT = 2
_F32 = 3
_BOOL = 4
_STRING = 5
_INT_LIST = 8
_FLOAT_LIST = 10
_STRING_LIST = 12


class Reader:
    def __init__(self, data):
        self.data = data
        self.pos = 0

    def u8(self):
        v = self.data[self.pos]
        self.pos += 1
        return v

    def u16(self):
        v = struct.unpack_from("<H", self.data, self.pos)[0]
        self.pos += 2
        return v

    def u64(self):
        v = struct.unpack_from("<Q", self.data, self.pos)[0]
        self.pos += 8
        return v

    def i32(self):
        v = struct.unpack_from("<i", self.data, self.pos)[0]
        self.pos += 4
        return v

    def f32(self):
        v = struct.unpack_from("<f", self.data, self.pos)[0]
        self.pos += 4
        return v

    def text(self):
        n = self.u8()
        raw = self.data[self.pos:self.pos + n]
        self.pos += n
        return raw.decode("latin-1")


def read_schema(r):
    """[u64 unknown][u8 column_count][(u8 len, name, u16 type, [u8 sep])...]

    The leading u64 is not a row count (it is 2574 while the file holds 732
    rows); rows are read until the buffer ends.
    """
    r.u64()
    count = r.u8()
    cols = []
    for _ in range(count):
        name = r.text()
        ctype = r.u16()
        if ctype & 0xFF00:
            r.u8()  # CSV separator, unused here
        cols.append((name, ctype & 0xFF))
    return cols


def read_value(r, base):
    if base in (_INT32, _INT32_ALT):
        return r.i32()
    if base == _F32:
        return r.f32()
    if base == _BOOL:
        return r.u8()
    if base == _STRING:
        return r.text()
    if base == _INT_LIST:
        return [r.i32() for _ in range(r.u8())]
    if base == _FLOAT_LIST:
        return [r.f32() for _ in range(r.u8())]
    if base == _STRING_LIST:
        return [r.text() for _ in range(r.u8())]
    raise ValueError("unknown column type 0x%02x" % base)


def parse_weapon_table(blob):
    r = Reader(blob)
    cols = read_schema(r)
    names = [name for name, _ in cols]
    id_col = names.index("id")
    hud_col = names.index("hud_icon")
    type_col = names.index("type")
    subtype_col = names.index("subtype")
    out = []
    while r.pos < len(blob):
        values = [read_value(r, base) for _, base in cols]
        out.append({
            "id": values[id_col],
            "hud": values[hud_col],
            "type": values[type_col],
            "subtype": values[subtype_col],
        })
    return out


def parse_icon_library(text):
    """IconImg (Icon_HUD_*) -> localization key (TXT_ITEM_*)."""
    mapping = {}
    for row in csv.DictReader(io.StringIO(text)):
        img = (row.get("IconImg") or "").strip()
        key = (row.get("IconKey") or "").strip()
        if img and key:
            mapping.setdefault(img, key)
    return mapping


def parse_localization(keys_text, values_text):
    keys = [line.split(",")[0] for line in keys_text.split("\n")]
    values = values_text.split("\n")
    table = {}
    for i, key in enumerate(keys):
        if not key or i >= len(values):
            continue
        value = values[i]
        if value and value != "text":
            table[key] = value
    return table


def load_text_assets(assets_path, wanted):
    import UnityPy
    env = UnityPy.load(assets_path)
    found = {}
    for obj in env.objects:
        if obj.type.name != "TextAsset":
            continue
        asset = obj.read()
        name = getattr(asset, "m_Name", "")
        if name not in wanted:
            continue
        data = asset.m_Script
        if isinstance(data, str):
            data = data.encode("utf-8", "surrogateescape")
        found[name] = data
    return found


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("data_dir", help="FreeFire.app/Data directory")
    ap.add_argument("-o", "--out", default="tools/weapondata/weapons.tsv")
    ap.add_argument("--lang", default="en", help="localization file suffix (en, ru, pt-br, ...)")
    args = ap.parse_args()

    assets = os.path.join(args.data_dir, "resources.assets")
    lang_asset = "loc_" + args.lang
    blobs = load_text_assets(assets, {T_WEAPONS, T_ICONS, T_LOC_KEYS, lang_asset})
    missing = {T_WEAPONS, T_ICONS, T_LOC_KEYS, lang_asset} - set(blobs)
    if missing:
        sys.exit("missing TextAssets: %s" % ", ".join(sorted(missing)))

    weapons = parse_weapon_table(blobs[T_WEAPONS])
    icon_keys = parse_icon_library(blobs[T_ICONS].decode("utf-8", "replace"))
    loc = parse_localization(blobs[T_LOC_KEYS].decode("utf-8", "replace"),
                             blobs[lang_asset].decode("utf-8", "replace"))

    named = 0
    with open(args.out, "w", encoding="utf-8") as fh:
        fh.write("id\thud_icon\tname\ttype\tsubtype\n")
        for w in sorted(weapons, key=lambda x: x["id"]):
            key = icon_keys.get(w["hud"], "")
            name = loc.get(key, "")
            if name:
                named += 1
            fh.write("%d\t%s\t%s\t%d\t%d\n" % (w["id"], w["hud"], name, w["type"], w["subtype"]))

    print("weapons: %d rows, %d names resolved, wrote %s" % (len(weapons), named, args.out))


if __name__ == "__main__":
    main()
