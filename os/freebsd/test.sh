#!/bin/sh
# Native FreeBSD, LP64, running with userland/VM stats available.
set -eu
: "${CLAIR:?point CLAIR to native Clair compiler}"
: "${CLAIR_STD:?point CLAIR_STD to Clair standard library}"
cd "$(dirname "$0")"
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
cc -std=gnu11 -Wall -Wextra -Werror abi_test.c -o "$d/abi"
"$d/abi"
"$CLAIR" compiler test.clr --std "$CLAIR_STD" -o "$d/test" --vérifier-mémoire
"$d/test"
