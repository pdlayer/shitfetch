PREFIX ?= /usr/local

ifeq ($(origin CC),default)
CC = clang
endif
CSTD ?= c11

CPPFLAGS ?=
CFLAGS ?= -O2 -pipe
ifeq ($(OS),Windows_NT)
LDLIBS += -lm -luser32 -liphlpapi -ladvapi32 -lws2_32
else
# libdrm is a hard dependency for DRM display probing.
DRM_CFLAGS := $(shell pkg-config --cflags libdrm 2>/dev/null)
DRM_LIBS := $(shell pkg-config --libs libdrm 2>/dev/null)
CPPFLAGS += -DHAVE_LIBDRM
CFLAGS += $(DRM_CFLAGS)
LDLIBS += -lm $(DRM_LIBS)

# libpng is optional; enables map_Kd PNG textures for --spin-obj meshes.
PNG_CFLAGS := $(shell pkg-config --cflags libpng 2>/dev/null)
PNG_LIBS := $(shell pkg-config --libs libpng 2>/dev/null)
ifneq ($(PNG_LIBS),)
CPPFLAGS += -DHAVE_LIBPNG
CFLAGS += $(PNG_CFLAGS)
LDLIBS += $(PNG_LIBS)
endif

# Termux's lld silently drops the output with -s (strip); probe it safely with mktemp.
ifeq ($(filter clean uninstall,$(MAKECMDGOALS)),)
STRIP_OK := $(shell f=$$(mktemp) && printf 'int main(void){return 0;}' | $(CC) -s -x c - -o "$$f" 2>/dev/null && test -s "$$f" && echo 1; rm -f "$$f")
ifeq ($(STRIP_OK),1)
LDFLAGS ?= -s
endif
endif
endif
