PREFIX ?= /usr/local
BINDIR ?= $(PREFIX)/bin
DATADIR ?= $(PREFIX)/share
MANDIR ?= $(DATADIR)/man
DESTDIR ?=

ZIG ?= zig
OPTIMIZE ?= ReleaseSafe
ZIG_FLAGS ?=
ZIG_ENV ?=

# Fall back to Zig's bundled musl when native libc detection fails (e.g. without GCC's crtbeginS.o).
ifeq ($(filter clean uninstall,$(MAKECMDGOALS)),)
ifeq ($(shell uname -s),Linux)
ifneq ($(shell $(ZIG) libc >/dev/null 2>&1 && echo ok),ok)
ZIG_FLAGS += -Dtarget=$(shell uname -m)-linux-musl
endif
endif
endif

TARGET_NAME := shitfetch
ZIG_OUT := zig-out/bin/$(TARGET_NAME)
SHITFETCH_VERSION := 2.0.0
DEB_RELEASE ?= 1
DEB_VERSION ?= $(SHITFETCH_VERSION)-$(DEB_RELEASE)
DEB_ARCH ?= $(shell dpkg --print-architecture 2>/dev/null || uname -m)
DEB_ROOT := build/deb/$(TARGET_NAME)
DEB := $(TARGET_NAME)_$(DEB_VERSION)_$(DEB_ARCH).deb
MAN1 := shitfetch.1
MAN5 := shitfetch.5
MAN7 := shitfetch.7

.PHONY: all build test check clean deb install uninstall

all: build

build:
	$(ZIG_ENV) $(ZIG) build -Doptimize=$(OPTIMIZE) -Dascii-dir="$(PREFIX)/share/shitfetch/ascii" $(ZIG_FLAGS)

test:
	$(ZIG_ENV) $(ZIG) build test -Doptimize=$(OPTIMIZE) $(ZIG_FLAGS)

check:
	$(ZIG_ENV) $(ZIG) build check $(ZIG_FLAGS)

clean:
	rm -rf zig-out .zig-cache build

deb: build
	rm -rf $(DEB_ROOT)
	install -d $(DEB_ROOT)/DEBIAN
	install -d $(DEB_ROOT)/usr/bin
	install -d $(DEB_ROOT)/usr/share/man/man1
	install -d $(DEB_ROOT)/usr/share/man/man5
	install -d $(DEB_ROOT)/usr/share/man/man7
	install -d $(DEB_ROOT)/usr/share/bash-completion/completions
	install -d $(DEB_ROOT)/usr/share/fish/vendor_completions.d
	install -d $(DEB_ROOT)/usr/share/zsh/site-functions
	install -d $(DEB_ROOT)/usr/share/licenses/$(TARGET_NAME)
	install -m 755 $(ZIG_OUT) $(DEB_ROOT)/usr/bin/$(TARGET_NAME)
	gzip -cn $(MAN1) > $(DEB_ROOT)/usr/share/man/man1/$(MAN1).gz
	gzip -cn $(MAN5) > $(DEB_ROOT)/usr/share/man/man5/$(MAN5).gz
	gzip -cn $(MAN7) > $(DEB_ROOT)/usr/share/man/man7/$(MAN7).gz
	install -m 644 shitfetch.bash $(DEB_ROOT)/usr/share/bash-completion/completions/$(TARGET_NAME)
	install -m 644 shitfetch.fish $(DEB_ROOT)/usr/share/fish/vendor_completions.d/$(TARGET_NAME).fish
	install -m 644 shitfetch.zsh $(DEB_ROOT)/usr/share/zsh/site-functions/_$(TARGET_NAME)
	install -m 644 LICENSE $(DEB_ROOT)/usr/share/licenses/$(TARGET_NAME)/LICENSE
	printf '%s\n' \
		'Package: $(TARGET_NAME)' \
		'Version: $(DEB_VERSION)' \
		'Section: utils' \
		'Priority: optional' \
		'Architecture: $(DEB_ARCH)' \
		'Maintainer: pdlayer' \
		'Depends: libc6' \
		'Description: minimal linux fetch' \
		> $(DEB_ROOT)/DEBIAN/control
	dpkg-deb --build --root-owner-group $(DEB_ROOT) $(DEB)

install: build
	install -d $(DESTDIR)$(BINDIR)
	install -d $(DESTDIR)$(MANDIR)/man1
	install -d $(DESTDIR)$(MANDIR)/man5
	install -d $(DESTDIR)$(MANDIR)/man7
	install -m 755 $(ZIG_OUT) $(DESTDIR)$(BINDIR)/$(TARGET_NAME)
	install -m 644 $(MAN1) $(DESTDIR)$(MANDIR)/man1/shitfetch.1
	install -m 644 $(MAN5) $(DESTDIR)$(MANDIR)/man5/shitfetch.5
	install -m 644 $(MAN7) $(DESTDIR)$(MANDIR)/man7/shitfetch.7

uninstall:
	rm -f $(DESTDIR)$(BINDIR)/$(TARGET_NAME)
	rm -f $(DESTDIR)$(MANDIR)/man1/shitfetch.1
	rm -f $(DESTDIR)$(MANDIR)/man5/shitfetch.5
	rm -f $(DESTDIR)$(MANDIR)/man7/shitfetch.7
