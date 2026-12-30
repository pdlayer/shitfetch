#!/bin/sh
# Full smoke suite. All executable and fixture output is isolated in a
# private temporary directory and removed even when a check fails.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
compiler=${CLAIR:-clair}
case "$compiler" in
    /*) ;;
    */*) compiler="$root/$compiler" ;;
    *) compiler=$(command -v "$compiler") ;;
esac
std=${CLAIR_STD:-}
case "$std" in
    ""|/*) ;;
    *) std="$root/$std" ;;
esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/shitfetch-tests.XXXXXX")
cleanup() { rm -rf "$tmp"; }
trap cleanup 0
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
compile() (
    cd "$root"
    if [ -n "$std" ]; then
        "$compiler" compiler principal.clr --std "$std" "$@"
    else
        "$compiler" compiler principal.clr "$@"
    fi
)
compile --cible x86_64-linux -o "$tmp/shitfetch-linux"
compile --vérifier-mémoire -o "$tmp/shitfetch_mem"
export SHITFETCH_DISPLAY_CACHE_DIR="$tmp/display-cache"
cd "$tmp"
./shitfetch_mem --no-color --no-config > t_default.txt
grep -Fq "OS:" t_default.txt
grep -Fq "CPU:" t_default.txt
grep -Fq "GPU:" t_default.txt || echo "GPU unavailable on this host"
grep -Fq "Display:" t_default.txt || echo "Display unavailable on this host"
grep -Fq "Memory:" t_default.txt
./shitfetch_mem -t mini --no-color --no-config > t_mini.txt
grep -Fq "Kernel:" t_mini.txt
./shitfetch_mem --modules os,kernel,cpu,local-ip --no-color --no-config > t_mods.txt
grep -Fq "OS:" t_mods.txt
grep -Fq "CPU:" t_mods.txt
./shitfetch_mem -l clair --no-color --no-config > t_clair.txt
grep -Fq "/ /    / /" t_clair.txt
./shitfetch_mem -l void --no-color --no-config > t_void.txt
test -s t_void.txt
./shitfetch_mem -l none --no-color --no-config > t_none.txt
./shitfetch_mem --uwu --perf --no-color --no-config > t_uwu.txt
grep -Fq "ms)" t_uwu.txt
./shitfetch_mem --cpu --no-color --no-config > t_cpu.txt
grep -Fq "Vendor:" t_cpu.txt
grep -Fq "Model:" t_cpu.txt
grep -Fq "Arch:" t_cpu.txt
./shitfetch_mem --gpu --no-color --no-config > t_gpu.txt
grep -Fq "Vendor:" t_gpu.txt
printf '// test\n{"color": false, "uwu": true, "logo": "arch", "disk": {"all": true, "showFs": true}, "modules": [{"type": "custom", "text": "Hi {user} on {osid}"}, {"type": "module", "module": "cpu", "key": "Processor",},]}\n' > t_cfg.jsonc
./shitfetch_mem -c t_cfg.jsonc > t_cfg.txt
grep -Fq "Processor:" t_cfg.txt
grep -Fq "Hi " t_cfg.txt
./shitfetch_mem -g "$root" --no-color --no-config > t_git.txt
grep -Fq "Branch:" t_git.txt
grep -Fq "Created:" t_git.txt
grep -Fq "Activity:" t_git.txt
grep -Fq "License: BSD-3-Clause-Clear" t_git.txt
./shitfetch_mem --qr=CLAIR --no-color --no-config > t_qr.txt
grep -Fq "OS:" t_qr.txt
./shitfetch_mem --fire --frames 2 > t_fire.txt
grep -Fq "38;2;" t_fire.txt
./shitfetch_mem --spin=xy --spin-shade=braille --spin-frames 2 > t_spin_br.txt
test -s t_spin_br.txt
./shitfetch_mem --spin --spin-shade=blocks --spin-frames 2 > t_spin_bl.txt
test -s t_spin_bl.txt
printf 'newmtl sky\nKd 0.22 0.74 0.97\n' > t_tetra.mtl
printf 'mtllib t_tetra.mtl\nusemtl sky\nv 0 1 0\nv -1 -1 -1\nv 1 -1 -1\nv 0 -1 1\nf 1 2 3\nf 1 3 4\nf 1 4 2\nf 2 3 4\n' > t_tetra.obj
./shitfetch_mem --obj t_tetra.obj --color --no-config > t_obj_static.txt
grep -Fq "38;2;" t_obj_static.txt
./shitfetch_mem --spin --obj t_tetra.obj --spin-frames 2 > t_obj_spin.txt
test -s t_obj_spin.txt
./shitfetch_mem --color --no-config --save card.png
python3 -c 'import struct; d=open("card.png","rb").read(); assert d[:8]==b"\x89PNG\r\n\x1a\n" and d[12:16]==b"IHDR"; w,h=struct.unpack(">II",d[16:24]); assert w>200 and h>100, (w,h)'
./shitfetch_mem --image card.png --image-protocol halfblock --color --no-config > t_img_hb.txt
grep -Fq "38;2;" t_img_hb.txt
./shitfetch_mem --image card.png --image-protocol kitty --no-config > t_img_kitty.txt
grep -Fq "_Ga=T,f=100" t_img_kitty.txt
LC_ALL=C grep -aFq '/proc/cpuinfo' ./shitfetch-linux
LC_ALL=C grep -aFq 'libz.so.1' ./shitfetch-linux
! LC_ALL=C grep -aFq 'libm.so.6' ./shitfetch-linux
! LC_ALL=C grep -aFq 'sysctlbyname' ./shitfetch-linux
! LC_ALL=C grep -aFq 'IOKit.framework' ./shitfetch-linux
echo "All full shitfetch Clair tests passed."
