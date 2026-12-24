"""Usage: python3 scripts/vendor-argon2.py [destination]

Downloads the Argon2 reference implementation at tag 20190702 and verifies every file
against the git blob hashes published by the GitHub API for that tag."""
import hashlib, json, os, sys, urllib.request

TAG = "20190702"
REPO = "P-H-C/phc-winner-argon2"
DEST = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "..", "Sources", "CArgon2")
FILES = {
    "LICENSE": "LICENSE",
    "include/argon2.h": "include/argon2.h",
    "src/argon2.c": "argon2.c",
    "src/core.c": "core.c",
    "src/core.h": "core.h",
    "src/ref.c": "ref.c",
    "src/thread.c": "thread.c",
    "src/thread.h": "thread.h",
    "src/encoding.c": "encoding.c",
    "src/encoding.h": "encoding.h",
    "src/blake2/blake2.h": "blake2/blake2.h",
    "src/blake2/blake2b.c": "blake2/blake2b.c",
    "src/blake2/blake2-impl.h": "blake2/blake2-impl.h",
    "src/blake2/blamka-round-ref.h": "blake2/blamka-round-ref.h",
}


def get(url):
    request = urllib.request.Request(url, headers={"User-Agent": "quantum-notes-vendor"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return response.read()


tree = json.loads(get(f"https://api.github.com/repos/{REPO}/git/trees/{TAG}?recursive=1"))
blobs = {entry["path"]: entry["sha"] for entry in tree["tree"] if entry["type"] == "blob"}
manifest = []
for source, target in FILES.items():
    data = get(f"https://raw.githubusercontent.com/{REPO}/{TAG}/{source}")
    git_sha = hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()
    if git_sha != blobs.get(source):
        sys.exit(f"MISMATCH {source}: {git_sha} != {blobs.get(source)}")
    path = os.path.join(DEST, target)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "wb").write(data)
    manifest.append(f"{hashlib.sha256(data).hexdigest()}  {target}  (upstream {source}, git {git_sha})")
    print("verified", source)
open(os.path.join(DEST, "VENDORED.txt"), "w").write(
    f"Argon2 reference implementation, https://github.com/{REPO} tag {TAG}.\n"
    "Files are unmodified; each was checked against the upstream git blob hash.\n"
    "License: CC0 1.0 or Apache 2.0 (see LICENSE). Refresh with scripts/vendor-argon2.py.\n\n"
    "SHA-256  file  (origin)\n" + "\n".join(manifest) + "\n"
)
