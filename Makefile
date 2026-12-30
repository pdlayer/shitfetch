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
LINUX_NAME := shitfetch-linux
MAN1 := shitfetch.1
MAN5 := shitfetch.5
MAN7 := shitfetch.7

.PHONY: all build linux cross check test install uninstall clean

all: build

build:
	rm -f $(TARGET_NAME)
	$(CLAIR) compiler principal.clr $(STD_FLAGS) $(TARGET_FLAGS) -o $(TARGET_NAME)

linux:
	$(CLAIR) compiler principal.clr $(STD_FLAGS) -o $(LINUX_NAME) --cible x86_64-linux

cross:
	mkdir -p build/cross
	@set -e; for target in $(CROSS_TARGETS); do \
		case "$$target" in *-windows) suffix=.exe ;; *) suffix= ;; esac; \
		$(CLAIR) compiler principal.clr $(STD_FLAGS) --cible "$$target" --vérifier-mémoire -o "build/cross/shitfetch-$$target$$suffix"; \
	done

check:
	$(CLAIR) vérifier principal.clr $(STD_FLAGS) $(TARGET_FLAGS)

test: linux
	rm -f build/shitfetch_mem
	mkdir -p build
	$(CLAIR) compiler principal.clr $(STD_FLAGS) -o build/shitfetch_mem --vérifier-mémoire
	./build/shitfetch_mem --no-color --no-config > build/t_default.txt
	grep -Fq "OS:" build/t_default.txt
	grep -Fq "CPU:" build/t_default.txt
	@grep -Fq "GPU:" build/t_default.txt || echo "GPU unavailable on this host"
	@grep -Fq "Display:" build/t_default.txt || echo "Display unavailable on this host"
	grep -Fq "Memory:" build/t_default.txt
	./build/shitfetch_mem -t mini --no-color --no-config > build/t_mini.txt
	grep -Fq "Kernel:" build/t_mini.txt
	./build/shitfetch_mem --modules os,kernel,cpu,local-ip --no-color --no-config > build/t_mods.txt
	grep -Fq "OS:" build/t_mods.txt
	grep -Fq "CPU:" build/t_mods.txt
	./build/shitfetch_mem -l clair --no-color --no-config > build/t_clair.txt
	grep -Fq "/ /    / /" build/t_clair.txt
	./build/shitfetch_mem -l void --no-color --no-config > build/t_void.txt
	test -s build/t_void.txt
	./build/shitfetch_mem -l none --no-color --no-config > build/t_none.txt
	./build/shitfetch_mem --uwu --perf --no-color --no-config > build/t_uwu.txt
	grep -Fq "ms)" build/t_uwu.txt
	./build/shitfetch_mem --cpu --no-color --no-config > build/t_cpu.txt
	grep -Fq "Vendor:" build/t_cpu.txt
	grep -Fq "Model:" build/t_cpu.txt
	grep -Fq "Arch:" build/t_cpu.txt
	./build/shitfetch_mem --gpu --no-color --no-config > build/t_gpu.txt
	grep -Fq "Vendor:" build/t_gpu.txt
	printf '// test\n{"color": false, "uwu": true, "logo": "arch", "disk": {"all": true, "showFs": true}, "modules": [{"type": "custom", "text": "Hi {user} on {osid}"}, {"type": "module", "module": "cpu", "key": "Processor",},]}\n' > build/t_cfg.jsonc
	./build/shitfetch_mem -c build/t_cfg.jsonc > build/t_cfg.txt
	grep -Fq "Processor:" build/t_cfg.txt
	grep -Fq "Hi " build/t_cfg.txt
	./build/shitfetch_mem -g . --no-color --no-config > build/t_git.txt
	grep -Fq "Branch:" build/t_git.txt
	grep -Fq "Created:" build/t_git.txt
	grep -Fq "Activity:" build/t_git.txt
	grep -Fq "License: BSD-3-Clause-Clear" build/t_git.txt
	./build/shitfetch_mem --qr=CLAIR --no-color --no-config > build/t_qr.txt
	grep -Fq "OS:" build/t_qr.txt
	./build/shitfetch_mem --fire --frames 2 > build/t_fire.txt
	grep -Fq "38;2;" build/t_fire.txt
	./build/shitfetch_mem --spin=xy --spin-shade=braille --spin-frames 2 > build/t_spin_br.txt
	test -s build/t_spin_br.txt
	./build/shitfetch_mem --spin --spin-shade=blocks --spin-frames 2 > build/t_spin_bl.txt
	test -s build/t_spin_bl.txt
	printf 'newmtl sky\nKd 0.22 0.74 0.97\n' > build/t_tetra.mtl
	printf 'mtllib t_tetra.mtl\nusemtl sky\nv 0 1 0\nv -1 -1 -1\nv 1 -1 -1\nv 0 -1 1\nf 1 2 3\nf 1 3 4\nf 1 4 2\nf 2 3 4\n' > build/t_tetra.obj
	./build/shitfetch_mem --obj build/t_tetra.obj --color --no-config > build/t_obj_static.txt
	grep -Fq "38;2;" build/t_obj_static.txt
	./build/shitfetch_mem --spin --obj build/t_tetra.obj --spin-frames 2 > build/t_obj_spin.txt
	test -s build/t_obj_spin.txt
	./build/shitfetch_mem --color --no-config --save build/card.png
	python3 -c 'import struct; d=open("build/card.png","rb").read(); assert d[:8]==b"\x89PNG\r\n\x1a\n" and d[12:16]==b"IHDR"; w,h=struct.unpack(">II",d[16:24]); assert w>200 and h>100, (w,h)'
	./build/shitfetch_mem --image build/card.png --image-protocol halfblock --color --no-config > build/t_img_hb.txt
	grep -Fq "38;2;" build/t_img_hb.txt
	./build/shitfetch_mem --image build/card.png --image-protocol kitty --no-config > build/t_img_kitty.txt
	grep -Fq "_Ga=T,f=100" build/t_img_kitty.txt
	LC_ALL=C grep -aFq '/proc/cpuinfo' $(LINUX_NAME)
	LC_ALL=C grep -aFq 'libz.so.1' $(LINUX_NAME)
	! LC_ALL=C grep -aFq 'libm.so.6' $(LINUX_NAME)
	! LC_ALL=C grep -aFq 'sysctlbyname' $(LINUX_NAME)
	! LC_ALL=C grep -aFq 'IOKit.framework' $(LINUX_NAME)
	@echo "All full shitfetch Clair tests passed."

install: build
	install -d $(DESTDIR)$(BINDIR)
	install -d $(DESTDIR)$(MANDIR)/man1
	install -d $(DESTDIR)$(MANDIR)/man5
	install -d $(DESTDIR)$(MANDIR)/man7
	install -m 755 $(TARGET_NAME) $(DESTDIR)$(BINDIR)/$(TARGET_NAME)
	install -m 644 $(MAN1) $(DESTDIR)$(MANDIR)/man1/shitfetch.1
	install -m 644 $(MAN5) $(DESTDIR)$(MANDIR)/man5/shitfetch.5
	install -m 644 $(MAN7) $(DESTDIR)$(MANDIR)/man7/shitfetch.7

uninstall:
	rm -f $(DESTDIR)$(BINDIR)/$(TARGET_NAME)
	rm -f $(DESTDIR)$(MANDIR)/man1/shitfetch.1
	rm -f $(DESTDIR)$(MANDIR)/man5/shitfetch.5
	rm -f $(DESTDIR)$(MANDIR)/man7/shitfetch.7

clean:
	rm -rf shitfetch shitfetch.exe $(LINUX_NAME) build/ widget/build/
