PREFIX ?= /usr/local

CC = clang
CSTD ?= c11

CPPFLAGS ?=
CFLAGS ?= -O2 -pipe
ifeq ($(OS),Windows_NT)
LDLIBS = -lm -luser32 -liphlpapi -ladvapi32 -lws2_32
else
# libdrm is a hard dependency for DRM display probing.
CPPFLAGS += -DHAVE_LIBDRM
LDLIBS = -lm $(shell pkg-config --libs libdrm)
CFLAGS += $(shell pkg-config --cflags libdrm)
endif

# Termux's lld silently drops the output with -s (strip); probe it first.
STRIP_OK := $(shell printf 'int main(void){return 0;}' | $(CC) -s -x c - -o /tmp/sf_strip_probe 2>/dev/null && test -s /tmp/sf_strip_probe && echo 1; rm -f /tmp/sf_strip_probe)
ifeq ($(STRIP_OK),1)
LDFLAGS ?= -s
endif
