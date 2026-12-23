"""Reads what the materials of a Blender file (.blend) look like: their colour
picture and colour. Used by import_assets.py for .obj files that say neither.

materials(data) -> {material name: {"image": file name or "", "color": (r, g, b) or None}}
colours are 0-1 as Blender stores them (linear). Raises ValueError when the file
can't be read. Needs nothing installed; docs/reuse-audit.md says what else there is.
"""

import gzip
import re
import struct


def _unpack(data: bytes) -> bytes:
    if data[:2] == b"\x1f\x8b":
        return gzip.decompress(data)
    if data[:4] == b"\x28\xb5\x2f\xfd":   # Blender 3.0 and later
        try:
            from compression import zstd   # Python 3.14
            return zstd.decompress(data)
        except ImportError:
            raise ValueError("compressed with zstd, which this Python can't read") from None
    return data


class _Blend:
    """The file's data blocks, read with the field lists (DNA) stored in the file."""

    def __init__(self, data: bytes):
        d = self.d = _unpack(data)
        if d[:7] != b"BLENDER" or d[7:8] not in b"-_" or d[8:9] not in b"vV":
            raise ValueError("not a Blender file this reader knows")
        self.ptr = 8 if d[7:8] == b"-" else 4
        self.end = "<" if d[8:9] == b"v" else ">"
        self.ptr_fmt = self.end + ("Q" if self.ptr == 8 else "I")
        self.blocks = {}      # address -> (offset in the file, struct index)
        self.codes = []       # (block code, address)
        dna = None
        p = 12
        while p + 16 + self.ptr <= len(d):
            code = d[p:p + 4].rstrip(b"\0")
            size, = struct.unpack_from(self.end + "i", d, p + 4)
            addr, = struct.unpack_from(self.ptr_fmt, d, p + 8)
            kind, _n = struct.unpack_from(self.end + "ii", d, p + 8 + self.ptr)
            start = p + 16 + self.ptr
            if code == b"ENDB":
                break
            if code == b"DNA1":
                dna = start
            if size < 0:
                raise ValueError("damaged file")
            self.blocks[addr] = (start, kind)
            self.codes.append((code, addr))
            p = start + size
        if dna is None:
            raise ValueError("damaged file")
        self._read_dna(dna)

    def _read_dna(self, dna: int) -> None:
        d, end = self.d, self.end

        def aligned(q):
            return dna + ((q - dna + 3) & ~3) + 4   # past the next section's 4-letter name

        def strings(q):
            n, = struct.unpack_from(end + "i", d, q)
            q += 4
            out = []
            for _ in range(n):
                e = d.index(b"\0", q)
                out.append(d[q:e].decode("latin1"))
                q = e + 1
            return out, q

        names, q = strings(dna + 8)
        types, q = strings(aligned(q))
        q = aligned(q)
        sizes = struct.unpack_from(f"{end}{len(types)}H", d, q)
        q = aligned(q + 2 * len(types))
        count, = struct.unpack_from(end + "i", d, q)
        q += 4
        self.structs = []     # [{field: (offset, type, is pointer, bytes)}]
        self.by_name = {}
        for i in range(count):
            t, nf = struct.unpack_from(end + "HH", d, q)
            q += 4
            off, fields = 0, {}
            for _ in range(nf):
                ft, fn = struct.unpack_from(end + "HH", d, q)
                q += 4
                name = names[fn]
                size = self.ptr if name[0] in "*(" else sizes[ft]
                for k in re.findall(r"\[(\d+)\]", name):
                    size *= int(k)
                fields[re.sub(r"[*()]|\[.*", "", name)] = (off, types[ft], name[0] in "*(", size)
                off += size
            self.structs.append(fields)
            self.by_name[types[t]] = i

    def get(self, addr: int, path: str, struct_name: str = ""):
        """A field of the block at this address; None if there is no such field."""
        if addr not in self.blocks:
            return None
        at, kind = self.blocks[addr]
        if struct_name:
            kind = self.by_name.get(struct_name)
        for key in path.split("."):
            field = self.structs[kind].get(key) if kind is not None else None
            if field is None:
                return None
            off, type_name, pointer, size = field
            at += off
            kind = self.by_name.get(type_name)
        if pointer:
            return struct.unpack_from(self.ptr_fmt, self.d, at)[0]
        if type_name == "char":
            return self.d[at:at + size].split(b"\0")[0].decode("utf-8", "replace") if size > 1 else self.d[at]
        code = {"int": "i", "float": "f", "short": "h"}.get(type_name)
        if code is None:
            return None
        v = struct.unpack_from(f"{self.end}{size // struct.calcsize(code)}{code}", self.d, at)
        return v[0] if len(v) == 1 else v

    def items(self, addr: int, path: str) -> list:
        """The addresses in a linked list."""
        out = []
        p = self.get(addr, path + ".first")
        while p in self.blocks and len(out) < 100000:
            out.append(p)
            p = self.get(p, "next")
        return out


# Shaders whose colour is the look, best first; others (glossy) are only a sheen on top.
_SHADERS = ["ShaderNodeBsdfPrincipled", "ShaderNodeBsdfDiffuse", "ShaderNodeEmission",
            "ShaderNodeBsdfGlass", "ShaderNodeBsdfRefraction", "ShaderNodeBsdfGlossy"]


def _node_look(b: _Blend, tree: int) -> dict:
    """Follows the links back from the material's output to its colour."""
    kinds = {n: b.get(n, "idname") or "" for n in b.items(tree, "nodes")}
    into = {}                 # node -> [(its input's name, node it comes from, that one's output)]
    for link in b.items(tree, "links"):
        into.setdefault(b.get(link, "tonode"), []).append(
            (b.get(b.get(link, "tosock"), "name"), b.get(link, "fromnode"), b.get(b.get(link, "fromsock"), "name")))

    def before(starts, wanted=lambda sock, out: True):
        seen, todo = [], list(starts)
        while todo:
            n = todo.pop(0)
            if n in seen or n not in kinds:
                continue
            seen.append(n)
            todo += [src for sock, src, out in into.get(n, []) if wanted(sock, out)]
        return seen

    outputs = [n for n in kinds if kinds[n] == "ShaderNodeOutputMaterial"]
    used = before([src for n in outputs for sock, src, _ in into.get(n, []) if sock == "Surface"])
    for kind in _SHADERS:
        for n in (n for n in used if kinds[n] == kind):
            sources = [src for sock, src, _ in into.get(n, []) if sock in ("Color", "Base Color")]
            pictures = [t for t in before(sources, lambda _sock, out: out != "Alpha") if kinds[t] == "ShaderNodeTexImage"]
            if pictures:
                path = b.get(b.get(pictures[0], "id"), "name") or ""
                return {"image": re.split(r"[\\/]", path)[-1], "color": None}
            if sources:
                return {"image": "", "color": None}   # colours made by Blender itself: can't be copied
            for sock in b.items(n, "inputs"):
                if b.get(sock, "name") in ("Color", "Base Color"):
                    v = b.get(b.get(sock, "default_value"), "value", "bNodeSocketValueRGBA")
                    return {"image": "", "color": tuple(v[:3]) if v else None}
    return {"image": "", "color": None}


def materials(data: bytes) -> dict:
    out = {}
    try:
        b = _Blend(data)
        for code, addr in b.codes:
            if code != b"MA":
                continue
            name = (b.get(addr, "id.name") or "")[2:]
            tree = b.get(addr, "nodetree")
            if b.get(addr, "use_nodes") and tree in b.blocks:
                out[name] = _node_look(b, tree)
            else:
                rgb = tuple(b.get(addr, k) for k in "rgb")
                out[name] = {"image": "", "color": rgb if None not in rgb else None}
    except (struct.error, IndexError, KeyError, TypeError, EOFError, OSError) as e:
        raise ValueError(f"can't be read ({e})") from None
    return out
