#!/usr/bin/env python3
"""Asset importer: unpacks asset packs (.zip, .rar, .7z) into the client's asset library.

Run it from anywhere:  python3 tools/import_assets.py
Everything it reports goes to import_report.txt in the repo root.

Packs are read from two folders, each filling its own library (.rar and .7z are
unpacked with what the computer has: libarchive, Windows' own tar, unrar, 7-Zip):
  asset-zips/           -> client/assets/           bundled: shipped with the GM release.
                                                    Only packs whose licence file says CC0.
  asset-zips-external/  -> client/assets-external/  external: never shipped, any licence.
A library is laid out as <usage>/<source>/..., usage = textures, clutter,
characters, animations or sounds; source = the zip's name, cleaned up.

Usage of a model comes from its contents: a glTF/GLB with animations whose
path says "animation" -> animations; one with a skin (rig) -> characters;
anything else -> clutter. Floor/wall textures are colour images that no
character uses.

An .obj whose .mtl names no picture for a material would show white or grey. Its
look then comes from the .blend of the same name in the pack (blend_materials.py)
and from the pack's own pictures (pick_picture), written to <model>.look.mtl
beside it, which the game reads instead of the .mtl. What can't be told for sure
stays as it is and is listed in the report.

Each library gets:
  index.json  one entry per texture, model, animation or sound. "category"
              and "hidden" can be edited by hand; the next run keeps them.
  CREDITS.md  from each pack's own licence file (rewritten every run).
  .gdignore   so the Godot editor doesn't import the library.
The external library, its lists included, stays out of Git and of every build.

Running again syncs to the zips present now: files from removed zips are
deleted (only files an earlier run listed in index.json).
"""

import ctypes
import ctypes.util
import hashlib
import json
import os
import posixpath
import re
import shutil
import struct
import subprocess
import tempfile
import traceback
import zipfile
from pathlib import Path
from urllib.parse import unquote

import blend_materials

REPO = Path(__file__).resolve().parent.parent
LIBRARIES = [
    # zips folder, library folder, bundled (CC0 only)
    (REPO / "asset-zips", REPO / "client" / "assets", True),
    (REPO / "asset-zips-external", REPO / "client" / "assets-external", False),
]
REPORT = REPO / "import_report.txt"
UPLOAD_LIMIT = 10 * 1024 * 1024        # rules-bot/bot.js MAX_ASSET_BYTES
PACK_EXT = (".zip", ".rar", ".7z")
# Makers whose licence file has no "@name" or web address: source -> (author, link).
KNOWN_MAKERS = {
    "sbs-horror-texture-pack-512x512": ("Screaming Brain Studios", "https://screamingbrainstudios.itch.io/horror-texture-pack"),
    "skies": ("Poly Haven (the makers of each picture are named in the licence file)", "https://polyhaven.com/hdris/skies"),
    "backdrops": ("PWL", "https://opengameart.org/content/seamless-hd-landscape-in-parts"),
}
# Packs whose pictures aren't for painting: source -> category. World > Sky lists every picture
# of the category "sky"; client/scene_sky.gd uses the others.
NOT_FOR_PAINTING = {"skies": "sky", "backdrops": "backdrop"}
USAGES = ["textures", "clutter", "characters", "animations", "sounds"]

IMAGE_EXT = (".png", ".jpg", ".jpeg", ".webp")
SOUND_EXT = (".ogg", ".mp3", ".wav")
MODEL_EXT = (".glb", ".gltf", ".obj")  # best first
SKIPPED_MODEL_EXT = (".fbx", ".blend")

# Images that are never offered as floor/wall textures.
MAP_WORDS = {"normal", "normals", "orm", "roughness", "rough", "metallic", "metalness", "emissive",
             "height", "ao", "displacement", "disp", "opacity", "alpha", "mask", "specular"}
NOT_SURFACE = re.compile(r"trim|atlas|noise|gradient|wear|preview|importing|setup|guide", re.I)
PATH_SKIP = re.compile(r"(^|/)icons/", re.I)

# Category from a name: first match wins; "other" if none.
CATEGORIES = [
    ("planks", ("plank",)),
    ("bricks", ("brick",)),
    ("tile", ("tile",)),
    ("stone", ("rock", "stone", "cobble", "flagstone", "marble")),
    ("wood", ("wood", "bark", "trunk", "log")),
    ("grass", ("grass", "moss", "leaf", "leaves", "flower")),
    ("dirt", ("dirt", "mud", "sand", "soil", "ground")),
    ("metal", ("metal", "iron", "steel")),
]


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def auto_category(name: str) -> str:
    low = name.lower()
    for cat, words in CATEGORIES:
        if any(w in low for w in words):
            return cat
    return "other"


def source_name(zip_path: Path) -> str:
    s = zip_path.stem
    s = re.sub(r"-\d{8}T\d{6}Z-\d+-\d+$", "", s)   # timestamp suffix in the download name
    s = re.sub(r"\[[^\]]*\]", "", s)                 # bracketed tags
    s = re.sub(r"\bby @\w+", "", s, flags=re.I)
    s = re.sub(r"[^A-Za-z0-9]+", "-", s).strip("-").lower()
    return s[:60] or "pack"


def clean_name(name: str) -> str:
    """A file name Foundry accepts: letters, digits, spaces and . ( ) - _ only."""
    stem, ext = posixpath.splitext(name)
    stem = re.sub(r"[^A-Za-z0-9_ .()-]", "_", stem).strip()[:60] or "file"
    return stem + ext.lower()


def safe_member(n: str) -> bool:
    return not n.endswith("/") and not n.startswith("/") and ".." not in n.split("/") \
        and "__MACOSX" not in n and posixpath.basename(n).lower() != "desktop.ini"


def safe_rel(p) -> bool:
    return isinstance(p, str) and p != "" and not p.startswith("/") and ".." not in p.split("/")


def image_size(data: bytes):
    if data[:8] == b"\x89PNG\r\n\x1a\n" and len(data) >= 24:
        return struct.unpack(">II", data[16:24])
    if data[:2] == b"\xff\xd8":
        i = 2
        while i < len(data) - 9:
            if data[i] != 0xFF:
                i += 1
                continue
            m = data[i + 1]
            if m == 0xFF:
                i += 1
                continue
            if m in (0xD8, 0x01) or 0xD0 <= m <= 0xD7:
                i += 2
                continue
            length = struct.unpack(">H", data[i + 2:i + 4])[0]
            if 0xC0 <= m <= 0xCF and m not in (0xC4, 0xC8, 0xCC):
                h, w = struct.unpack(">HH", data[i + 5:i + 9])
                return (w, h)
            i += 2 + length
    return None


def licence_of(zf: zipfile.ZipFile, names: list):
    """(licence, author, link, licence file) from the pack's own licence file."""
    for n in names:
        base = posixpath.basename(n).lower()
        if "licen" not in base or not base.endswith(".txt"):
            continue
        t = zf.read(n).decode("utf-8", errors="replace")
        if re.search(r"Asset License|All rights reserved", t, re.I):
            lic = "restricted: see " + n
        elif re.search(r"\bCC0\b", t):
            lic = "CC0-1.0"
        else:
            lic = "unknown"
        m = re.search(r"@([A-Za-z0-9_]+)", t)
        links = [u for u in re.findall(r"https?://\S+", t)
                 if "creativecommons" not in u and "discord" not in u]
        return lic, (m.group(1) if m else ""), (links[0] if links else ""), n
    return "unknown", "", "", ""


def gltf_json(data: bytes, ext: str):
    """The JSON part of a .gltf or .glb file, or None."""
    try:
        if ext == ".gltf":
            return json.loads(data.decode("utf-8"))
        if ext == ".glb" and data[:4] == b"glTF" and len(data) >= 20:
            length, kind = struct.unpack("<II", data[12:20])
            if kind == 0x4E4F534A:   # "JSON"
                return json.loads(data[20:20 + length].decode("utf-8"))
    except (ValueError, struct.error):
        pass
    return None


def model_usage(doc, member: str) -> str:
    if not isinstance(doc, dict):
        return "clutter"
    if doc.get("animations") and (not doc.get("meshes") or "animation" in member.lower()):
        return "animations"
    if doc.get("skins"):
        return "characters"
    return "clutter"


class Library:
    def __init__(self, root: Path, bundled: bool, log):
        self.root = root
        self.bundled = bundled
        self.log = log
        self.plan = {}          # library-relative path -> sha256
        self.entries = []
        self.credits = []
        self.sources = set()
        self.written = 0
        self.unread = 0         # packs that couldn't be opened this time
        self.unchanged = 0
        self.old_category = {}
        self.old_hidden = {}
        self.old_files = set()
        index = root / "index.json"
        old = {}
        if index.is_file():
            try:
                old = json.loads(index.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                log(f"WARNING {index} could not be read; hand edits in it are lost.")
        for e in (old.get("entries", []) if isinstance(old, dict) else []):
            if isinstance(e, dict) and safe_rel(e.get("path")):
                self.old_category[e["path"]] = e.get("category")
                self.old_hidden[e["path"]] = e.get("hidden")
                self.old_files.add(e["path"])
                self.old_files.update(f for f in e.get("files", []) if safe_rel(f))

    def fits(self, rel: str, sha: str) -> bool:
        """True if rel is still free or already holds exactly this content."""
        return self.plan.get(rel, sha) == sha

    def put(self, rel: str, data: bytes, sha: str) -> None:
        if rel in self.plan:
            return
        self.plan[rel] = sha
        target = self.root / rel
        if target.is_file() and target.stat().st_size == len(data) and sha256(target.read_bytes()) == sha:
            self.unchanged += 1
            return
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        self.written += 1

    def entry(self, rel: str, name: str, fields: dict) -> dict:
        cat = self.old_category.get(rel)
        fields["category"] = cat if isinstance(cat, str) and cat else auto_category(name)
        fields["hidden"] = self.old_hidden.get(rel) is True
        self.entries.append(fields)
        return fields


def free_name(lib: Library, folder: str, name: str, sha: str) -> str:
    stem, ext = posixpath.splitext(name)
    n = 1
    while True:
        rel = f"{folder}/{name}" if n == 1 else f"{folder}/{stem}_{n}{ext}"
        if lib.fits(rel, sha):
            return rel
        n += 1


def find(lookup: dict, path: str):
    return lookup.get(posixpath.normpath(path).lower())


def model_deps(zf, lookup, member: str, data: bytes, doc):
    """Files a model points to: [(path relative to the model, zip member or None)]."""
    base = posixpath.dirname(member)
    refs = []
    if isinstance(doc, dict):
        for key in ("buffers", "images"):
            for item in doc.get(key, []) or []:
                uri = item.get("uri") if isinstance(item, dict) else None
                if isinstance(uri, str) and uri and not uri.startswith("data:"):
                    refs.append(unquote(uri))
    elif member.lower().endswith(".obj"):
        for line in data.decode("utf-8", "replace").splitlines():
            if not line.startswith("mtllib "):
                continue
            mtl = line[7:].strip().replace("\\", "/")
            refs.append(mtl)
            m = find(lookup, posixpath.join(base, mtl))
            if m is None:
                continue
            mtl_dir = posixpath.dirname(mtl)
            for ml in zf.read(m).decode("utf-8", "replace").splitlines():
                ml = ml.strip()
                if not ml.lower().startswith(("map_", "bump ", "disp ", "norm ")):
                    continue
                parts = ml.split(None, 1)
                if len(parts) < 2:
                    continue
                arg = parts[1].split()[-1] if parts[1].startswith("-") else parts[1]
                refs.append(posixpath.join(mtl_dir, arg.replace("\\", "/")))
    out = []
    for rel in dict.fromkeys(refs):
        rel = posixpath.normpath(rel.replace("\\", "/"))
        if rel.startswith("../") or rel == ".." or rel.startswith("/") or ":" in rel:
            out.append((rel, None))  # points outside the model's folder: left out
        else:
            out.append((rel, find(lookup, posixpath.join(base, rel))))
    return out


def words(name: str) -> list:
    """The words of a name, in order: "DeadTree_1" -> dead, tree."""
    parts = re.findall(r"[A-Z]?[a-z]+|[A-Z]+(?![a-z])", posixpath.splitext(name)[0])
    return [w.lower().rstrip("s") or w.lower() for w in parts]


def pick_picture(material: str, model: str, hint: str, pictures: list) -> str:
    """The pack's picture for a material, or "" when that isn't sure.

    hint = the picture the model's .blend names ("" = no .blend to ask); the pack
    may hold it under another name or as another file type."""
    want = set(words(material))
    named = {}                 # name without ending -> zip member (the first of that name)
    for n in reversed(pictures):
        named[posixpath.splitext(posixpath.basename(n))[0].lower()] = n
    exact = named.get(material.lower())
    told = named.get(posixpath.splitext(hint)[0].lower()) if hint else None
    if told and not (exact and set(words(posixpath.basename(told))) > want):
        return told            # (a mere colour variant of the material's own picture: that one)
    if exact:
        return exact
    if not want:
        return ""
    near = [n for n in named.values() if set(words(posixpath.basename(n))) >= want]
    extra = {n: set(words(posixpath.basename(n))) - want for n in near}
    # "Bark" of a DeadTree: Bark_Dead before Tree_Bark, as the first word says what kind it is.
    for w in words(model):
        hit = [n for n in near if extra[n] == {w}]
        if len(hit) == 1:
            return hit[0]
    if not hint:
        return ""
    for hit in ([n for n in near if extra[n] and all(w in hint.lower() for w in extra[n])],
                [n for n in near if n.lower().endswith(posixpath.splitext(hint)[1].lower())]):
        if len(hit) == 1:
            return hit[0]
    return ""


def plain_grey(rgb) -> bool:
    """The colour Blender gives a material nobody coloured (0.8, or 0.64 in an .mtl)."""
    return rgb is None or (max(rgb) - min(rgb) < 0.002 and min(abs(rgb[0] - 0.8), abs(rgb[0] - 0.64)) < 0.002)


def look_of(zf, lookup, member: str, data: bytes, pictures: list, blends: dict):
    """What an .obj's .mtl leaves out: (new .mtl text or "", {picture name: zip member},
    [materials that stay plain grey])."""
    text = data.decode("utf-8", "replace")
    lib = re.search(r"^mtllib (.*)$", text, re.M)
    mtl = find(lookup, posixpath.join(posixpath.dirname(member), lib.group(1).strip().replace("\\", "/"))) if lib else None
    if mtl is None:
        return "", {}, []
    used = {m.strip() for m in re.findall(r"^usemtl (.*)$", text, re.M)}
    model = posixpath.splitext(posixpath.basename(member))[0]
    blocks = re.split(r"(?m)^(?=newmtl )", zf.read(mtl).decode("utf-8", "replace").replace("\r", ""))
    told = None
    out, files, plain, changed = [], {}, [], False
    for block in blocks:
        name = block[7:].split("\n", 1)[0].strip() if block.startswith("newmtl ") else ""
        if name not in used or re.search(r"(?mi)^\s*map_Kd\s", block):
            out.append(block)
            continue
        if told is None:
            told = {}
            if model.lower() in blends:
                try:
                    told = blend_materials.materials(zf.read(blends[model.lower()]))
                except ValueError:
                    pass
        kd = re.search(r"(?m)^\s*Kd\s+(\S+)\s+(\S+)\s+(\S+)", block)
        try:
            grey = plain_grey(tuple(float(v) for v in kd.groups()) if kd else None)
        except ValueError:
            grey = False
        look = told.get(name)
        picture = ""
        if (look and look["image"]) or (look is None and grey):
            picture = pick_picture(name, model, look["image"] if look else "", pictures)
        color = look["color"] if look and grey and not picture else None
        if picture:
            file = clean_name(posixpath.basename(picture))
            files[file] = picture
            lines = ["Kd 1 1 1", f"map_Kd {file}"]
        elif color and not plain_grey(color):
            # Blender's numbers are linear, the game reads Kd as screen colours.
            screen = [12.92 * c if c <= 0.0031308 else 1.055 * min(c, 1.0) ** (1 / 2.4) - 0.055 for c in color]
            lines = ["Kd " + " ".join(f"{c:.4f}" for c in screen)]
        else:
            if grey and not (look and look["color"]):   # (a .blend that says light grey means it)
                plain.append(name)
            out.append(block)
            continue
        changed = True
        kept = [ln for ln in block.rstrip("\n").split("\n") if not re.match(r"\s*Kd\s", ln)]
        out.append("\n".join(kept + lines) + "\n\n")
    return ("".join(out) if changed else ""), files, plain


def unpack_with_libarchive(pack: Path, out: Path) -> str:
    """Unpacks with the system's libarchive (part of nearly every Linux desktop). "" when it worked."""
    name = ctypes.util.find_library("archive")
    if not name:
        return "no libarchive here"
    la = ctypes.CDLL(name)
    for f in ("archive_read_new", "archive_error_string", "archive_entry_pathname_utf8", "archive_entry_pathname"):
        getattr(la, f).restype = ctypes.c_char_p if f != "archive_read_new" else ctypes.c_void_p
    la.archive_read_data.restype = ctypes.c_ssize_t
    a = ctypes.c_void_p(la.archive_read_new())
    try:
        la.archive_read_support_filter_all(a)
        la.archive_read_support_format_all(a)
        if la.archive_read_open_filename(a, os.fsencode(pack), ctypes.c_size_t(1 << 16)) != 0:
            return (la.archive_error_string(a) or b"can't open it").decode("utf-8", "replace")
        entry = ctypes.c_void_p()
        buf = ctypes.create_string_buffer(1 << 20)
        while True:
            r = la.archive_read_next_header(a, ctypes.byref(entry))
            if r == 1:      # the end
                return ""
            if r < -20:     # worse than a warning
                return (la.archive_error_string(a) or b"read error").decode("utf-8", "replace")
            raw = la.archive_entry_pathname_utf8(entry) or la.archive_entry_pathname(entry) or b""
            rel = raw.decode("utf-8", "replace").replace("\\", "/")
            if not safe_rel(rel) or rel.endswith("/") or (la.archive_entry_filetype(entry) & 0o170000) != 0o100000:
                continue    # folders, links, paths that lead outside
            target = out / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            with open(target, "wb") as f:
                while True:
                    n = la.archive_read_data(a, buf, ctypes.c_size_t(len(buf)))
                    if n < 0:
                        return (la.archive_error_string(a) or b"read error").decode("utf-8", "replace")
                    if n == 0:
                        break
                    f.write(buf.raw[:n])
    finally:
        la.archive_read_free(a)


def unpack_commands() -> list:
    """Programs that may unpack a .rar or .7z here, best first."""
    out = []
    if os.name == "nt":
        out.append(["tar", "-xf", "{pack}", "-C", "{out}"])   # Windows 10 and later: libarchive
    out.append(["bsdtar", "-xf", "{pack}", "-C", "{out}"])
    out.append(["unrar", "x", "-y", "-idq", "{pack}", "{out}/"])
    for name in ("7z", "7zz", *(os.path.join(os.environ.get(v, ""), "7-Zip", "7z.exe")
                                for v in ("ProgramFiles", "ProgramFiles(x86)"))):
        out.append([name, "x", "-y", "-bd", "-o{out}", "{pack}"])
    return [c for c in out if shutil.which(c[0])]


def as_zip(pack: Path, tmp: Path, log):
    """A .rar or .7z repacked as a zip in tmp (None if that failed); a .zip as it is."""
    if pack.suffix.lower() == ".zip":
        return pack
    why = "nothing here can unpack it"
    for k, cmd in enumerate([None, *unpack_commands()]):
        out = tmp / f"files{k}"
        out.mkdir()
        if cmd is None:
            why = unpack_with_libarchive(pack, out)
        else:
            r = subprocess.run([a.replace("{pack}", str(pack)).replace("{out}", str(out)) for a in cmd],
                               capture_output=True, text=True, errors="replace")
            why = "" if r.returncode == 0 else ((r.stderr or r.stdout).strip()[-300:] or f"{cmd[0]} failed")
        if why == "":
            break
    else:
        log(f"SKIPPED {pack.name}: unpacking failed ({why}). Install 7-Zip or unrar, or repack it as a .zip.")
        return None
    zp = tmp / "pack.zip"
    with zipfile.ZipFile(zp, "w", zipfile.ZIP_STORED) as zf:
        for f in sorted(out.rglob("*")):
            if f.is_file() and not f.is_symlink():
                zf.writestr(f.relative_to(out).as_posix(), f.read_bytes())
    return zp


def import_pack(lib: Library, pack: Path) -> None:
    with tempfile.TemporaryDirectory() as tmp:
        zp = as_zip(pack, Path(tmp), lib.log)
        if zp is not None:
            import_zip(lib, zp, pack)
        else:
            lib.unread += 1


def import_zip(lib: Library, file: Path, zp: Path) -> None:
    """file: the zip to read; zp: the pack as the user has it (its name counts)."""
    log = lib.log
    try:
        zf = zipfile.ZipFile(file)
    except (zipfile.BadZipFile, OSError) as e:
        log(f"SKIPPED {zp.name}: can't open it ({e}).")
        lib.unread += 1
        return
    with zf:
        names = [n for n in zf.namelist() if safe_member(n)]
        lookup = {posixpath.normpath(n).lower(): n for n in names}
        lic, author, link, lic_file = licence_of(zf, names)
        pack = zp.name
        if lib.bundled and lic != "CC0-1.0":
            log(f"SKIPPED {pack}: licence is {lic} ({lic_file or 'no licence file'}). "
                "Bundled packs must be CC0; put it in asset-zips-external/ instead.")
            return
        source = source_name(zp)
        k = 2
        while source in lib.sources:
            source = f"{source_name(zp)}-{k}"
            k += 1
        lib.sources.add(source)
        maker, page = KNOWN_MAKERS.get(source, (None, None))
        author = f"@{author}" if author else maker
        link = page or link
        lib.credits.append({"source": source, "pack": pack, "author": author, "link": link,
                            "licence": lic, "licence_file": lic_file})
        counts = {"textures": 0, "clutter": 0, "characters": 0, "animations": 0, "sounds": 0}
        missing_models = []

        # Models first: one format per model, with the files it points to beside it.
        groups = {}
        skipped_only = set()
        for n in names:
            stem, ext = posixpath.splitext(posixpath.basename(n))
            if ext.lower() in MODEL_EXT:
                groups.setdefault(stem.lower(), {}).setdefault(ext.lower(), []).append(n)
            elif ext.lower() in SKIPPED_MODEL_EXT:
                skipped_only.add(stem.lower())
        skipped_only -= set(groups)
        rigged_stems = set()       # names of character models (their images aren't floor textures)
        rigged_images = set()      # zip members character models use
        pictures = [n for n in names if n.lower().endswith(IMAGE_EXT) and not PATH_SKIP.search(n)
                    and not set(re.split(r"[_\-\s.]+", posixpath.splitext(posixpath.basename(n))[0].lower()))
                    & (MAP_WORDS | {"preview"})]
        blends = {posixpath.splitext(posixpath.basename(n))[0].lower(): n
                  for n in names if n.lower().endswith(".blend")}
        # Of pictures with one name, the one beside the glTF models first: the maker's
        # version for games (the others can be 20 MB each), else the one nearest the top.
        game_dirs = {posixpath.dirname(n) for n in names if n.lower().endswith((".gltf", ".glb"))}
        pictures.sort(key=lambda n: (posixpath.dirname(n) not in game_dirs, n.count("/"), n))
        looks, plain_models = 0, []
        done = set()
        for key in sorted(groups):
            best = next(e for e in MODEL_EXT if e in groups[key])
            for member in sorted(groups[key][best]):
                data = zf.read(member)
                sha = sha256(data)
                if sha in done:
                    continue
                done.add(sha)
                doc = gltf_json(data, best)
                if best == ".gltf" and doc is None:
                    log(f"  {pack}: {member} isn't readable glTF; left out.")
                    continue
                usage = model_usage(doc, member)
                deps = model_deps(zf, lookup, member, data, doc)
                stem = posixpath.splitext(posixpath.basename(member))[0]
                if usage == "characters":
                    rigged_stems.add(stem.lower())
                    rigged_images.update(m.lower() for _, m in deps if m)
                files = [(posixpath.basename(member), data, sha)]
                missing = []
                for rel, m in deps:
                    if m is None:
                        missing.append(rel)
                        continue
                    d = zf.read(m)
                    files.append((rel, d, sha256(d)))
                folder = f"{usage}/{source}"
                sub, n = "", 1
                while not all(lib.fits(f"{folder}{sub}/{rel}", s) for rel, _, s in files):
                    n += 1
                    sub = f"/{stem}" if n == 2 else f"/{stem}_{n - 1}"
                for rel, d, s in files:
                    lib.put(f"{folder}{sub}/{rel}", d, s)
                main = f"{folder}{sub}/{files[0][0]}"
                added = []
                if best == ".obj":
                    text, wanted, plain = look_of(zf, lookup, member, data, pictures, blends)
                    for name, m in wanted.items():
                        d = zf.read(m)
                        rel = free_name(lib, f"{folder}{sub}", name, sha256(d))
                        lib.put(rel, d, sha256(d))
                        added.append((rel, d))
                        if posixpath.basename(rel) != name:
                            text = text.replace(f"map_Kd {name}\n", f"map_Kd {posixpath.basename(rel)}\n")
                    if text:
                        d = text.encode("utf-8")
                        rel = posixpath.splitext(main)[0] + ".look.mtl"
                        lib.put(rel, d, sha256(d))
                        added.append((rel, d))
                        looks += 1
                    if plain:
                        plain_models.append(f"{stem} ({', '.join(plain)})")
                fields = {"id": f"{source}/{posixpath.basename(main)}",
                          "kind": "animation" if usage == "animations" else "model",
                          "path": main, "source": source, "pack": pack, "licence": lic,
                          "usage": usage, "bytes": sum(len(d) for _, d, _ in files) + sum(len(d) for _, d in added), "sha256": sha,
                          "files": list(dict.fromkeys([f"{folder}{sub}/{rel}" for rel, _, _ in files[1:]] + [rel for rel, _ in added])),
                          "over_upload_limit": any(len(d) > UPLOAD_LIMIT for d in [f[1] for f in files] + [a[1] for a in added])}
                if missing:
                    fields["missing"] = missing
                    missing_models.append(f"{member} (missing: {', '.join(missing)})")
                lib.entry(main, stem, fields)
                counts[usage] += 1

        # Floor/wall textures: colour images no character model uses.
        folder = f"textures/{source}"
        seen = {}
        picks = []
        for n in names:
            if not n.lower().endswith(IMAGE_EXT) or PATH_SKIP.search(n) or n.lower() in rigged_images:
                continue
            stem = posixpath.splitext(posixpath.basename(n))[0]
            low = re.sub(r"^t_", "", stem.lower())
            if NOT_SURFACE.search(stem) or set(re.split(r"[_\-\s.]+", stem.lower())) & MAP_WORDS:
                continue
            if any(low.startswith(r) for r in rigged_stems):
                continue
            picks.append(n)
        picks.sort(key=lambda n: (0 if "/textures/" in "/" + n.lower() else 1, len(n), n))
        for n in picks:
            data = zf.read(n)
            sha = sha256(data)
            if sha in seen:
                continue
            rel = free_name(lib, folder, clean_name(posixpath.basename(n)), sha)
            seen[sha] = rel
            if rel in lib.plan:
                continue
            lib.put(rel, data, sha)
            size = image_size(data)
            name = posixpath.basename(rel)
            lib.entry(rel, name, {"id": f"{source}/{name}", "kind": "texture", "path": rel,
                                  "source": source, "pack": pack, "licence": lic, "usage": "textures",
                                  "bytes": len(data), "sha256": sha,
                                  "width": size[0] if size else None, "height": size[1] if size else None,
                                  "over_upload_limit": len(data) > UPLOAD_LIMIT})
            if groups and not isinstance(lib.old_hidden.get(rel), bool):
                lib.entries[-1]["hidden"] = True   # images in model packs: off until switched on by hand
            if source in NOT_FOR_PAINTING:
                lib.entries[-1].update(category=NOT_FOR_PAINTING[source], hidden=True)
            counts["textures"] += 1

        # Sounds.
        for n in names:
            if not n.lower().endswith(SOUND_EXT):
                continue
            data = zf.read(n)
            sha = sha256(data)
            rel = free_name(lib, f"sounds/{source}", clean_name(posixpath.basename(n)), sha)
            if rel in lib.plan:
                continue
            lib.put(rel, data, sha)
            name = posixpath.basename(rel)
            lib.entry(rel, name, {"id": f"{source}/{name}", "kind": "sound", "path": rel,
                                  "source": source, "pack": pack, "licence": lic, "usage": "sounds",
                                  "bytes": len(data), "sha256": sha,
                                  "over_upload_limit": len(data) > UPLOAD_LIMIT})
            counts["sounds"] += 1

        log(f"{pack} -> {source} ({lic}): " + ", ".join(f"{v} {k}" for k, v in counts.items()))
        if skipped_only:
            log(f"  {len(skipped_only)} models only as .fbx/.blend, left out.")
        if looks:
            log(f"  {looks} models got the look their .mtl leaves out.")
        if plain_models:
            log(f"  {len(plain_models)} models have a plain grey material, no picture or colour found for it: "
                + ", ".join(plain_models))
        if missing_models:
            log(f"  {len(missing_models)} models point to files not in the zip, e.g.:")
            for line in missing_models[:5]:
                log(f"    {line}")


def write_credits(lib: Library) -> None:
    lines = ["# Asset credits", "",
             "Made by tools/import_assets.py from each pack's own licence file; rewritten on every run.", ""]
    for c in sorted(lib.credits, key=lambda c: c["source"]):
        lines += [f"## {c['source']}", "",
                  f"- Pack: {c['pack']}",
                  f"- Author: {c['author'] or 'not stated'}",
                  f"- Link: {c['link'] or 'not stated'}",
                  f"- Licence: {c['licence']}" + (f" ({c['licence_file']})" if c["licence_file"] else ""),
                  ""]
    (lib.root / "CREDITS.md").write_text("\n".join(lines), encoding="utf-8")


def sync_library(zips_dir: Path, root: Path, bundled: bool, log) -> None:
    name = root.relative_to(REPO).as_posix()
    if not zips_dir.is_dir():
        log(f"{zips_dir.relative_to(REPO).as_posix()}/ not found: {name}/ left as it is.")
        return
    log(f"===== {name}/ from {zips_dir.relative_to(REPO).as_posix()}/ =====")
    root.mkdir(parents=True, exist_ok=True)
    lib = Library(root, bundled, log)
    for f in sorted(p for p in zips_dir.iterdir() if p.is_file() and not p.name.startswith(".")):
        if f.suffix.lower() in PACK_EXT:
            import_pack(lib, f)
        else:
            log(f"SKIPPED {f.name}: not a .zip, .rar or .7z.")
    if lib.unread:
        log(f"{name}/ left as it was: {lib.unread} pack(s) couldn't be read, and syncing would delete their files.")
        return
    deleted = 0
    for rel in sorted(lib.old_files - set(lib.plan)):
        target = root / rel
        if target.is_file():
            target.unlink()
            deleted += 1
    for usage in USAGES:
        base = root / usage
        if base.is_dir():
            for dirpath, _dirs, _files in os.walk(base, topdown=False):
                if not os.listdir(dirpath):
                    os.rmdir(dirpath)
    index = {"version": 1, "library": "bundled" if bundled else "external",
             "entries": sorted(lib.entries, key=lambda e: e["path"])}
    (root / "index.json").write_text(json.dumps(index, indent=1) + "\n", encoding="utf-8")
    write_credits(lib)
    (root / ".gdignore").touch()
    big = sum(1 for e in lib.entries if e.get("over_upload_limit"))
    log(f"Files: {lib.written} written, {lib.unchanged} unchanged, {deleted} deleted. "
        f"Entries: {len(lib.entries)} ({big} over the 10 MB upload limit).")


def main() -> None:
    lines = []
    try:
        for zips_dir, root, bundled in LIBRARIES:
            sync_library(zips_dir, root, bundled, lines.append)
    except Exception:
        lines.append("STOPPED by an error:")
        lines.append(traceback.format_exc())
    REPORT.write_text("\n".join(lines) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
