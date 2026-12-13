#!/usr/bin/env python3
"""Regenerate Cofi/ESP/WeaponNames.h and Cofi/ESP/WeaponGlyphs.h.

Inputs (all under tools/weapondata/):

  weapons.tsv   weapon id -> hud icon / name / type / subtype (extract.py)
  families.tsv  hud icon  -> glyph codepoint (one glyph per weapon family)
  grenades.tsv  throwable id -> glyph / display name

Icons are assigned per family, never per id: every weapon that shares a hud
icon (M4A1 / M4A1-I / M4A1-II, the -9th evolutions, ...) shows the same
silhouette, and two different weapons never share one. A family with no
entry falls back to esp_category_glyph() in esp.mm.

    python3 tools/weapondata/gen_headers.py
"""
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA = os.path.join(ROOT, "tools/weapondata")
TSV = os.path.join(DATA, "weapons.tsv")
FAMILIES = os.path.join(DATA, "families.tsv")
GRENADES = os.path.join(DATA, "grenades.tsv")
GLYPHS_H = os.path.join(ROOT, "Cofi/ESP/WeaponGlyphs.h")
NAMES_H = os.path.join(ROOT, "Cofi/ESP/WeaponNames.h")

HUD_PREFIXES = (
    "IIV_GP_Icon_HUD_",
    "FF_UI_Ninth_SYS_Icon_PrivilegeIcon_",
    "2NBGP_HUD_",
    "Icon_HUD_",
    "icon_HUD_",
    "HUD_Gulag_Icon_",
    "HUD_",
)

# Display names for hud icons the localization does not cover.
NAME_OVERRIDES = {
    "Icon_HUD_HealingSub": "Healing SMG",
    "Icon_HUD_HealingRifle": "Healing Rifle",
    "Icon_HUD_HealingSniper": "Healing Sniper",
    "Icon_HUD_doggun": "Dog Gun",
    "Icon_HUD_BulletProofUmbrella": "Bulletproof Umbrella",
    "Icon_HUD_FlameGrenade": "Flame Grenade",
    "Icon_HUD_Metropolis_FrozenKnife": "Frozen Knife",
    "Icon_HUD_Metropolis_KnockDownKnife": "Knockdown Knife",
    "Icon_HUD_TecGun": "Tec Gun",
    "Icon_HUD_Watergun": "Water Gun",
    "Icon_HUD_SplashGun": "Splash Gun",
    "Icon_HUD_CoinGun": "Coin Gun",
    "Icon_HUD_FootballGun": "Football Gun",
    "Icon_HUD_Seagull": "Seagull",
    "Icon_HUD_Shieldgun": "Shield Gun",
    "Icon_HUD_NB_GP_SRK": "SRK",
    "Icon_HUD_NB_GP_SRK_HEAVY": "SRK Heavy",
    "Icon_HUD_NB_GP_SRK_LIGHT": "SRK Light",
    "Icon_HUD_2NBGP_SRK": "SRK",
    "2NBGP_HUD_Easteregg_Telescope": "Telescope",
    "FF_UI_Ninth_SYS_Icon_PrivilegeIcon_01": "Coin Gun",
    "FF_UI_Ninth_SYS_Icon_PrivilegeIcon_02": "Coin Gun",
    "IIV_GP_Icon_HUD_Hammer_01": "Hammer",
    "IIV_GP_Icon_HUD_Hammer_02": "Hammer",
    "IIV_GP_Icon_HUD_Hammer_03": "Hammer",
    "HUD_Gulag_Icon_SoccerGun2": "Football Gun",
}

# A shipped name that only adds a variant suffix keeps it; these ids need a
# curated name because their icon key is shared with a different weapon.
KEEP_NAMES = {
    69: "Double-Vector",
}

# Two families on one codepoint is only correct for the same weapon.
SHARED_GLYPHS = {
    0xE04A: {"Icon_HUD_Hammer", "IIV_GP_Icon_HUD_Hammer_01",
             "IIV_GP_Icon_HUD_Hammer_02", "IIV_GP_Icon_HUD_Hammer_03"},
    0xE05E: {"Icon_HUD_M1216", "Icon_HUD_FO12"},
    0xE060: {"Icon_HUD_MUSP", "Icon_HUD_doggun"},
    0xE080: {"Icon_HUD_M79", "Icon_HUD_MGL140", "Icon_HUD_RGS50",
             "Icon_HUD_Hand_Cannon", "Icon_HUD_FootballGun",
             "HUD_Gulag_Icon_SoccerGun2"},
}


def load_tsv():
    rows = []
    with open(TSV, encoding="utf-8") as fh:
        header = fh.readline().rstrip("\n").split("\t")
        assert header == ["id", "hud_icon", "name", "type", "subtype"], header
        for line in fh:
            if not line.strip():
                continue
            wid, hud, name, wtype, subtype = line.rstrip("\n").split("\t")
            rows.append({"id": int(wid), "hud": hud, "name": name,
                         "type": int(wtype), "subtype": int(subtype)})
    return rows


def load_families():
    fam = {}
    with open(FAMILIES, encoding="utf-8") as fh:
        for line in fh:
            if not line.strip() or line.startswith("#"):
                continue
            hud, glyph = line.rstrip("\n").split("\t")[:2]
            fam[hud] = int(glyph, 16)
    return fam


def load_grenades():
    out = {}
    with open(GRENADES, encoding="utf-8") as fh:
        for line in fh:
            if not line.strip() or line.startswith("#"):
                continue
            wid, glyph, name = line.rstrip("\n").split("\t")
            out[int(wid)] = (int(glyph, 16), name)
    return out


def load_existing(path, pattern):
    src = open(path, encoding="utf-8").read()
    return {int(a): b for a, b in re.findall(pattern, src)}


def prettify(hud):
    name = hud
    for prefix in HUD_PREFIXES:
        if name.startswith(prefix):
            name = name[len(prefix):]
            break
    name = name.replace("_", " ")
    name = re.sub(r"(?<=[a-z0-9])(?=[A-Z])", " ", name)
    name = re.sub(r"\s+", " ", name).strip()
    return name[:31]


def check_glyphs(families, grenades):
    users = {}
    for hud, glyph in families.items():
        users.setdefault(glyph, set()).add(hud)
    for glyph, huds in sorted(users.items()):
        if len(huds) > 1 and huds != SHARED_GLYPHS.get(glyph):
            raise SystemExit("glyph 0x%04X shared by %s" % (glyph, sorted(huds)))
    family_glyphs = set(families.values())
    throwable_glyphs = {g for h, g in families.items() if "renade" in h}
    for wid, (glyph, _) in grenades.items():
        if glyph in family_glyphs and glyph not in throwable_glyphs:
            raise SystemExit("grenade %d reuses family glyph 0x%04X" % (wid, glyph))


def build(rows, families, grenades, cur_name):
    names = {}
    glyphs = {}
    for row in rows:
        wid, hud = row["id"], row["hud"]
        glyph = families.get(hud, 0)
        if glyph:
            glyphs[wid] = glyph

        current = cur_name.get(wid)
        localized = row["name"]
        if localized:
            # A shipped name that only adds a variant suffix ("M4A1-I", "GROZA-X")
            # keeps the variant detail the shared icon key cannot express.
            suffix = current[len(localized):] if current and current.lower().startswith(localized.lower()) else ""
            if wid in KEEP_NAMES:
                names[wid] = KEEP_NAMES[wid]
            elif suffix and suffix[0] in " -_(":
                names[wid] = current
            else:
                names[wid] = localized
        elif current:
            names[wid] = current
        elif NAME_OVERRIDES.get(hud):
            names[wid] = NAME_OVERRIDES[hud]
        elif hud:
            names[wid] = prettify(hud)

    for wid, (glyph, name) in grenades.items():
        names[wid] = name
        glyphs[wid] = glyph

    # Ids the game no longer lists (special drones, old event items) keep the
    # name they shipped with, but only if nothing above claimed the id.
    for wid, name in cur_name.items():
        names.setdefault(wid, name)
    return names, glyphs


def write_names(path, names):
    out = ["// Auto-generated by tools/weapondata/gen_headers.py from the game's WeaponTable.",
           "// Weapon id -> display name. Do not edit by hand; rerun the generator.",
           "#ifndef WeaponNames_h",
           "#define WeaponNames_h",
           "",
           "#include <stdint.h>",
           "",
           "static inline const char *esp_weapon_name(int32_t id) {",
           "    switch (id) {"]
    for wid in sorted(names):
        out.append('        case %d: return "%s";' % (wid, names[wid].replace('"', '\\"')))
    out += ["        default: return 0;",
            "    }",
            "}",
            "",
            "#endif /* WeaponNames_h */",
            ""]
    open(path, "w", encoding="utf-8").write("\n".join(out))


def write_glyphs(path, glyphs):
    out = ["// Auto-generated by tools/weapondata/gen_headers.py from the game's WeaponTable.",
           "// Weapon id -> glyph codepoint in weapon_icons.ttf. One glyph per weapon",
           "// family (families.tsv); variants of one weapon share its silhouette.",
           "#ifndef WeaponGlyphs_h",
           "#define WeaponGlyphs_h",
           "",
           "#include <stdint.h>",
           "",
           "static inline int32_t esp_weapon_glyph(int32_t id) {",
           "    switch (id) {"]
    for wid in sorted(glyphs):
        out.append("        case %d: return 0x%04X;" % (wid, glyphs[wid]))
    out += ["        default: return 0;",
            "    }",
            "}",
            "",
            "#endif /* WeaponGlyphs_h */",
            ""]
    open(path, "w", encoding="utf-8").write("\n".join(out))


def main():
    rows = load_tsv()
    families = load_families()
    grenades = load_grenades()
    check_glyphs(families, grenades)
    cur_name = load_existing(NAMES_H, r'case (-?\d+): return "([^"]*)";')
    names, glyphs = build(rows, families, grenades, cur_name)
    write_names(NAMES_H, names)
    write_glyphs(GLYPHS_H, glyphs)
    print("families: %d, grenades: %d, names: %d, glyphs: %d"
          % (len(families), len(grenades), len(names), len(glyphs)))


if __name__ == "__main__":
    main()
