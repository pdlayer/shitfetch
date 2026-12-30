#!/bin/sh
# Native DragonFly BSD, LP64, running with userland/VM stats available.
set -eu
: "${CLAIR:?point CLAIR to native Clair compiler}"
: "${CLAIR_STD:?point CLAIR_STD to Clair standard library}"
cd "$(dirname "$0")"
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
cc -std=gnu11 -Wall -Wextra -Werror abi_test.c -o "$d/abi"
"$d/abi"
"$CLAIR" compiler test.clr --std "$CLAIR_STD" --cible x86_64-dragonfly -o "$d/test" --vérifier-mémoire
"$d/test"
"$CLAIR" compiler test_parse.clr --std "$CLAIR_STD" --cible x86_64-dragonfly -o "$d/parse" --vérifier-mémoire
"$d/parse"
