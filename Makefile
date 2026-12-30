PREFIX ?= /usr/local
BINDIR ?= $(PREFIX)/bin
DATADIR ?= $(PREFIX)/share
MANDIR ?= $(DATADIR)/man
DESTDIR ?=

CLAIR ?= clair
CLAIR_STD ?=
TARGET ?=
STD_FLAGS = $(if $(strip $(CLAIR_STD)),--std "$(CLAIR_STD)")
TARGET_FLAGS = $(if $(strip $(TARGET)),--cible $(TARGET))
CROSS_TARGETS := x86_64-linux aarch64-linux x86_64-macos aarch64-macos x86_64-freebsd aarch64-freebsd x86_64-netbsd x86_64-openbsd x86_64-dragonfly x86_64-android aarch64-android x86_64-windows aarch64-windows

TARGET_NAME := shitfetch
ifneq ($(findstring -windows,$(TARGET)),)
TARGET_NAME := shitfetch.exe
else ifeq ($(strip $(TARGET)),)
ifeq ($(OS),Windows_NT)
TARGET_NAME := shitfetch.exe
endif
endif
TARGET_PATH := build/$(TARGET_NAME)
LINUX_NAME := build/shitfetch-linux
MAN1 := shitfetch.1
MAN5 := shitfetch.5
MAN7 := shitfetch.7

.PHONY: all build linux cross check test install uninstall clean

all: build

build:
	mkdir -p build
	$(CLAIR) compiler principal.clr $(STD_FLAGS) $(TARGET_FLAGS) -o "$(TARGET_PATH)"

linux:
	mkdir -p build
	$(CLAIR) compiler principal.clr $(STD_FLAGS) -o "$(LINUX_NAME)" --cible x86_64-linux

cross:
	mkdir -p dist/cross
	@set -e; for target in $(CROSS_TARGETS); do \
		case "$$target" in *-windows) suffix=.exe ;; *) suffix= ;; esac; \
		$(CLAIR) compiler principal.clr $(STD_FLAGS) --cible "$$target" --vérifier-mémoire -o "dist/cross/shitfetch-$$target$$suffix"; \
	done

check:
	$(CLAIR) vérifier principal.clr $(STD_FLAGS) $(TARGET_FLAGS)

test:
	CLAIR="$(CLAIR)" CLAIR_STD="$(CLAIR_STD)" sh tests/run.sh

install: build
	install -d $(DESTDIR)$(BINDIR)
	install -d $(DESTDIR)$(MANDIR)/man1
	install -d $(DESTDIR)$(MANDIR)/man5
	install -d $(DESTDIR)$(MANDIR)/man7
	install -m 755 "$(TARGET_PATH)" "$(DESTDIR)$(BINDIR)/$(TARGET_NAME)"
	install -m 644 $(MAN1) $(DESTDIR)$(MANDIR)/man1/shitfetch.1
	install -m 644 $(MAN5) $(DESTDIR)$(MANDIR)/man5/shitfetch.5
	install -m 644 $(MAN7) $(DESTDIR)$(MANDIR)/man7/shitfetch.7

uninstall:
	rm -f $(DESTDIR)$(BINDIR)/$(TARGET_NAME)
	rm -f $(DESTDIR)$(MANDIR)/man1/shitfetch.1
	rm -f $(DESTDIR)$(MANDIR)/man5/shitfetch.5
	rm -f $(DESTDIR)$(MANDIR)/man7/shitfetch.7

clean:
	rm -rf build/ dist/cross/ widget/build/
