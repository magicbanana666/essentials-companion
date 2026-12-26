"""Install the Dual Screen Companion into Pokemon Uranium (1.4.x).

usage: uranium_install.py <Uranium game folder> [--extracted DIR] [--plugin FILE] [--dry-run]

What it does:
  1. Unpacks Uranium.rgssad (RGSSAD v1, decrypted here; or copies an already
     extracted folder given with --extracted) into loose files (Data/...).
  2. Injects game/uranium/DualScreenCompanion.rb, the Battle and Field files next to
     it and the files in game/shared as one section "DualScreenCompanion"
     right before "Main" in Data/Scripts.rxdata (always starting from the
     pristine Scripts.rxdata of the archive when the archive is still there).
  3. Moves the archive out of the game root into _companion_backup/<time>/,
     because mkxp mounts <game>.rgssad *before* the game folder: as long as the
     archive is there, its Data/Scripts.rxdata shadows the patched loose one.
  4. Verifies: re-reads Scripts.rxdata, checks the section and its position,
     checks every archive file exists on disk with identical bytes.

Every file it overwrites is copied to _companion_backup/<time>/ first.
Running it again (archive already moved) just replaces the section.
"""
import sys, os, io, zlib, struct, shutil, hashlib, random, argparse, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rubymarshal.reader import load
from rubymarshal.writer import write
from rubymarshal.classes import RubyString
from inject_script import name_of, dump

SECTION = "DualScreenCompanion"
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_PLUGIN = os.path.join(REPO, "game", "uranium", "DualScreenCompanion.rb")
# order matters: they all need the plugin, and Items wraps what the others define
EXTRA = [os.path.join(REPO, "game", *f) for f in (
    ("uranium", "DualScreenBattle.rb"), ("uranium", "DualScreenField.rb"),
    ("shared", "DualScreenProgress.rb"), ("shared", "DualScreenTrack.rb"),
    ("shared", "DualScreenRebattle.rb"), ("shared", "DualScreenItems.rb"))]
ARCHIVE_EXT = (".rgssad", ".rgss2a", ".rgss3a")


def rgssad_files(raw):
    """Yield (name, bytes) from an RGSSAD v1 (RPG Maker XP) archive."""
    if raw[:6] != b"RGSSAD":
        raise ValueError("not an RGSSAD archive")
    if raw[7] != 1:
        raise ValueError("only RGSSAD v1 (RMXP) is supported, got version %d" % raw[7])
    adv = lambda k: (k * 7 + 3) & 0xFFFFFFFF
    key, p, n = 0xDEADCAFE, 8, len(raw)
    while p < n:
        ln = struct.unpack_from("<I", raw, p)[0] ^ key; key = adv(key); p += 4
        if ln > 4096:
            raise ValueError("corrupt archive (name length %d at %d)" % (ln, p))
        name = bytearray(raw[p:p + ln])
        for i in range(ln):
            name[i] ^= key & 0xFF; key = adv(key)
        p += ln
        size = struct.unpack_from("<I", raw, p)[0] ^ key; key = adv(key); p += 4
        fk, words = key, []
        for _ in range((size + 3) // 4):
            words.append(fk); fk = adv(fk)
        ks = struct.pack("<%dI" % len(words), *words)[:size]
        data = (int.from_bytes(raw[p:p + size], "little") ^ int.from_bytes(ks, "little")).to_bytes(size, "little")
        p += size
        yield name.decode("latin-1").replace("\\", "/"), data


def folder_files(root):
    for d, _, files in os.walk(root):
        for f in files:
            full = os.path.join(d, f)
            yield os.path.relpath(full, root).replace("\\", "/"), open(full, "rb").read()


def inject(scripts_raw, code):
    data = load(io.BytesIO(scripts_raw))
    template_name = data[0][1]
    data = [e for e in data if name_of(e) != SECTION]
    main_idx = next(i for i, e in enumerate(data) if name_of(e) == "Main")
    name_obj = RubyString(SECTION, attributes=getattr(template_name, "attributes", {"E": True})) \
        if isinstance(template_name, RubyString) else SECTION.encode("utf-8")
    data.insert(main_idx, [random.randint(10_000_000, 99_999_999), name_obj, zlib.compress(code)])
    return dump(data), main_idx


def sha(b):
    return hashlib.sha1(b).hexdigest()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("game")
    ap.add_argument("--extracted", help="already extracted archive contents (folder containing Data/)")
    ap.add_argument("--plugin", default=DEFAULT_PLUGIN)
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()

    game = os.path.abspath(a.game)
    if not os.path.isdir(game):
        sys.exit("game folder not found: " + game)
    code = b"\n".join(open(f, "rb").read() for f in [a.plugin] + EXTRA)
    archives = [f for f in os.listdir(game) if f.lower().endswith(ARCHIVE_EXT) and os.path.isfile(os.path.join(game, f))]
    stamp = time.strftime("%Y%m%d-%H%M%S")
    backup = os.path.join(game, "_companion_backup", stamp)

    # unpack the archive
    files = {}
    if a.extracted:
        files = dict(folder_files(os.path.abspath(a.extracted)))
        print("using extracted folder:", len(files), "files")
    for arc in archives:
        if a.extracted:
            break
        print("decrypting", arc, "...")
        files.update(rgssad_files(open(os.path.join(game, arc), "rb").read()))
        print("  ", len(files), "files")

    loose_scripts = os.path.join(game, "Data", "Scripts.rxdata")
    if "Data/Scripts.rxdata" in files:
        pristine = files["Data/Scripts.rxdata"]
    elif os.path.isfile(loose_scripts):
        pristine = open(loose_scripts, "rb").read()
        print("no archive: patching the loose Data/Scripts.rxdata")
    else:
        sys.exit("no Data/Scripts.rxdata found (no archive and no loose file)")

    patched, idx = inject(pristine, code)
    print("section '%s' goes in at index %d (before Main)" % (SECTION, idx))
    if a.dry_run:
        print("dry run: nothing written")
        return

    def backup_file(rel):
        src = os.path.join(game, rel)
        if os.path.isfile(src):
            dst = os.path.join(backup, rel)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(src, dst)

    # loose files, with a backup of anything that changes
    written = 0
    for rel, data in files.items():
        dst = os.path.join(game, rel)
        if rel == "Data/Scripts.rxdata":
            continue
        if os.path.isfile(dst) and open(dst, "rb").read() == data:
            continue
        backup_file(rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        open(dst, "wb").write(data)
        written += 1
    print("wrote", written, "loose files")
    # also keep the original from the archive
    os.makedirs(os.path.join(backup, "Data"), exist_ok=True)
    open(os.path.join(backup, "Data", "Scripts.original.rxdata"), "wb").write(pristine)
    backup_file("Data/Scripts.rxdata")
    os.makedirs(os.path.dirname(loose_scripts), exist_ok=True)
    open(loose_scripts, "wb").write(patched)

    # move the archive away, otherwise it wins from the loose files
    for arc in archives:
        os.makedirs(backup, exist_ok=True)
        shutil.move(os.path.join(game, arc), os.path.join(backup, arc + ".bak"))
        print("moved", arc, "->", os.path.relpath(os.path.join(backup, arc + ".bak"), game))

    # read everything back to check
    check = load(open(loose_scripts, "rb"))
    names = [name_of(e) for e in check]
    i = names.index(SECTION)
    assert names[i + 1] == "Main", "section is not right before Main"
    body = check[i][2] if isinstance(check[i][2], bytes) else check[i][2].text
    assert zlib.decompress(body) == code, "section code differs"
    orig = load(io.BytesIO(pristine))
    assert len(check) == len(orig) + (0 if SECTION in [name_of(e) for e in orig] else 1), "section count mismatch"
    bad = [rel for rel, data in files.items() if rel != "Data/Scripts.rxdata"
           and sha(open(os.path.join(game, rel), "rb").read()) != sha(data)]
    assert not bad, "files differ on disk: %s" % bad[:5]
    left = [f for f in os.listdir(game) if f.lower().endswith(ARCHIVE_EXT)]
    assert not left, "archive still in the game root: %s" % left
    print("verified: %d scripts, '%s' before Main, %d archive files on disk, no archive in root"
          % (len(check), SECTION, len(files)))
    print("backup:", backup)


if __name__ == "__main__":
    main()
