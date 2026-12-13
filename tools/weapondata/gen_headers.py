#!/usr/bin/env python3
"""Regenerate Cofi/ESP/WeaponNames.h and Cofi/ESP/WeaponGlyphs.h.

Input is tools/weapondata/weapons.tsv (produced by extract.py from the game's
WeaponTable). The existing headers are read as the seed so that

  * glyphs already proven on device keep their codepoint,
  * ids that are not weapon configs (special drones, grenades) keep their names.

Icons are keyed by the game's own hud icon name, so every weapon that shares a
hud icon (M4A1 / M4A1-I / M4A1-II, the -9th evolutions, ...) gets the same
glyph instead of a per-id guess.

    python3 tools/weapondata/gen_headers.py
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TSV = os.path.join(ROOT, "tools/weapondata/weapons.tsv")
GLYPHS_H = os.path.join(ROOT, "Cofi/ESP/WeaponGlyphs.h")
NAMES_H = os.path.join(ROOT, "Cofi/ESP/WeaponNames.h")

# hud icon -> codepoint for icons the shipped font has no exact silhouette for.
# Each entry points at the closest existing glyph of the same class.
HUD_ALIASES = {
    "Icon_HUD_Katana": 0xE04B,                       # blade, same class as Machete
    "Icon_HUD_Metropolis_FrozenKnife": 0xE04B,       # blade
    "Icon_HUD_Metropolis_KnockDownKnife": 0xE04B,    # blade
    "IIV_GP_Icon_HUD_Hammer_01": 0xE04A,             # blunt melee, same class as Pan
    "IIV_GP_Icon_HUD_Hammer_02": 0xE04A,
    "IIV_GP_Icon_HUD_Hammer_03": 0xE04A,
    "Icon_HUD_Gatling": 0xE06F,                      # belt-fed, same class as M249
    "Icon_HUD_Kord": 0xE06F,
    "Icon_HUD_FlameGrenade": 0xE083,                 # incendiary, same class as fire grenade
    "Icon_HUD_ICE_GUN": 0xE04E,                      # hand-held launcher
    "Icon_HUD_Crossbow": 0xE04F,                     # single-shot precision
    "Icon_HUD_M7": 0xE074,                           # rifle family
    "Icon_HUD_NB_GP_SRK": 0xE074,
    "Icon_HUD_NB_GP_SRK_HEAVY": 0xE074,
    "Icon_HUD_NB_GP_SRK_LIGHT": 0xE074,
    "Icon_HUD_2NBGP_SRK": 0xE074,
    "Icon_HUD_Hand_Cannon": 0xE081,                  # launcher class
    "Icon_HUD_FootballGun": 0xE081,                  # launcher class
    "Icon_HUD_BulletProofUmbrella": 0xE04A,          # melee class
    "Icon_HUD_Watergun": 0xE04E,                     # hand-held launcher
    "Icon_HUD_SplashGun": 0xE04E,
    "Icon_HUD_CoinGun": 0xE04E,
    "Icon_HUD_Shieldgun": 0xE04E,
    "Icon_HUD_Seagull": 0xE04E,
    "2NBGP_HUD_Easteregg_Telescope": 0xE04F,         # scope
    "Icon_HUD_M79": 0xE081,
    "Icon_HUD_MGL140": 0xE081,
    "Icon_HUD_RGS50": 0xE081,
    "Icon_HUD_FN2000": 0xE074,                       # rifle
    "Icon_HUD_HealingRifle": 0xE074,
    "Icon_HUD_HealingSub": 0xE061,                   # SMG
    "Icon_HUD_HealingSniper": 0xE04F,
    "Icon_HUD_M200": 0xE04F,
    "Icon_HUD_doggun": 0xE059,                       # shotgun
    "Icon_HUD_TecGun": 0xE04E,                       # handgun
    "Icon_HUD_GrapplingHookGun": 0xE04E,             # hand-held launcher
    "Icon_HUD_Hammer": 0xE04A,                       # melee
    "Icon_HUD_FO12": 0xE059,                         # shotgun
    "HUD_Gulag_Icon_SoccerGun2": 0xE081,             # launcher
    "FF_UI_Ninth_SYS_Icon_PrivilegeIcon_01": 0xE04E,
    "FF_UI_Ninth_SYS_Icon_PrivilegeIcon_02": 0xE04E,
}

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

HUD_PREFIXES = (
    "IIV_GP_Icon_HUD_",
    "FF_UI_Ninth_SYS_Icon_PrivilegeIcon_",
    "2NBGP_HUD_",
    "Icon_HUD_",
    "icon_HUD_",
    "HUD_Gulag_Icon_",
    "HUD_",
)

# The localization names the icon, and some icons are shared between a base
# weapon and a distinct variant. These curated names are more precise than the
# shared icon key, so they win over the localization.
KEEP_NAMES = {
    69: "Double-Vector",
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


def build(rows, cur_glyph, cur_name):
    hud_glyph = {}
    for wid, code in sorted(cur_glyph.items()):
        row = next((r for r in rows if r["id"] == wid), None)
        if row and row["hud"]:
            hud_glyph.setdefault(row["hud"], code)

    names = {}
    glyphs = {}
    for row in rows:
        wid, hud = row["id"], row["hud"]
        # Device-proven glyphs keep their codepoint; new ids inherit the glyph
        # of their hud icon, then the closest-class alias, in that order.
        glyph = cur_glyph.get(wid) or HUD_ALIASES.get(hud) or hud_glyph.get(hud, 0)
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

    for wid, name in cur_name.items():
        names.setdefault(wid, name)
    for wid, code in cur_glyph.items():
        glyphs.setdefault(wid, code)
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
           "// Weapon id -> glyph codepoint in weapon_icons.ttf. Icons are keyed by the game's",
           "// hud icon name, so weapon variants share one silhouette.",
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
    cur_glyph = load_existing(GLYPHS_H, r"case (-?\d+): return 0x([0-9A-Fa-f]+);")
    cur_name = load_existing(NAMES_H, r'case (-?\d+): return "([^"]*)";')
    cur_glyph = {k: int(v, 16) for k, v in cur_glyph.items()}
    names, glyphs = build(rows, cur_glyph, cur_name)
    write_names(NAMES_H, names)
    write_glyphs(GLYPHS_H, glyphs)
    print("names: %d entries, glyphs: %d entries" % (len(names), len(glyphs)))


if __name__ == "__main__":
    main()
