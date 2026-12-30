#!/bin/sh
# Run from any directory. CLAIR=/absolute/compiler CLAIR_STD=/absolute/std ./zlib_test.sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
compiler=${CLAIR:-clair}
std=${CLAIR_STD:?Specify the Clair standard library directory}
case $compiler in /*) ;; *) compiler=$(command -v "$compiler");; esac
cd "$root"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
python3 - <<'PY'
import zlib, random
from pathlib import Path
rnd = random.Random(9)
cases = [
    (b'', 6, zlib.Z_DEFAULT_STRATEGY),
    (bytes(range(256))*600, 0, zlib.Z_DEFAULT_STRATEGY),
    (b'abcdefgh'*2000, 6, zlib.Z_FIXED),
    (b'00000abcd'*5000+bytes(range(256))*100, 9, zlib.Z_DEFAULT_STRATEGY),
    (bytes(rnd.randrange(256) for _ in range(90000)), 6, zlib.Z_DEFAULT_STRATEGY),
    (b'\0'*350000, 9, zlib.Z_DEFAULT_STRATEGY),
]
for i, (data, level, strategy) in enumerate(cases):
    obj = zlib.compressobj(level, zlib.DEFLATED, 15, 8, strategy)
    encoded = obj.compress(data) + obj.flush()
    Path(f'd{i}').write_bytes(data)
    Path(f'z{i}').write_bytes(encoded)
    Path(f'o{i}').write_bytes(b'prefix'+encoded+b'trailing')
PY
git init -q repo
python3 - <<'PY'
from pathlib import Path
Path('repo/foo').write_bytes(b'foo bar baz some common text\n'*2000+b'old\n')
PY
git -C repo add foo
git -C repo -c user.name=test -c user.email=test@example.invalid commit -qm old
python3 - <<'PY'
from pathlib import Path
Path('repo/foo').write_bytes(b'foo bar baz some common text\n'*2000+b'new\n')
PY
git -C repo add foo
git -C repo -c user.name=test -c user.email=test@example.invalid commit -qm new
git -C repo rev-parse HEAD~1:foo > blob-id
git -C repo show HEAD~1:foo > blob
git -C repo repack -ad --window=20 --depth=20
git -C repo prune-packed
for test in pur compat image; do
    "$compiler" compiler "$root/zlib_test_$test.clr" --std "$std" -o "test-$test" --vérifier-mémoire
    "./test-$test"
done
python3 - <<'PY'
import zlib
from pathlib import Path
for i in range(6):
    assert zlib.decompress(Path(f'e{i}').read_bytes()) == Path(f'd{i}').read_bytes()
print("Python zlib oracle passed")
PY
