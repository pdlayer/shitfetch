# shitfetch (Clair 3.0)

Full **Clair** port of `shitfetch` compiling directly to native `x86_64-macos` (Mach-O) and `x86_64-linux` (ELF64) with zero external assembler, linker, or C headers.

## Features

- **Native macOS & Linux detection** (`os/macos/detect.clr`, `os/linux/detect.clr`, `detect.clr`):
  - **macOS**: sysctl, Mach `host_statistics64`, `vm.swapusage`, `getmntinfo$INODE64` multi-disk, **IOKit/CoreFoundation** GPU & battery via `dlopen`, **CoreGraphics** display resolution/refresh rate, Homebrew / MacPorts / Nix / Cargo packages.
  - **Linux**: `/etc/os-release`, `/proc/meminfo`, `/proc/cpuinfo`, `/proc/1/comm`, `/proc/mounts` multi-disk, DRM `/sys/class/drm` + **`pci.ids` GPU lookup**, display modes, `BAT0`, pacman / dpkg / apk / xbps / flatpak / snap / nix / cargo packages.
  - **Shared**: POSIX `getifaddrs` Local IPv4, `clock_gettime` `--perf` per-module timings.
- **Complete Logo & Palette Library**: **603 full ASCII logos** (`ascii_1..4.clr`, including `amd`/`intel`/`nvidia`/`clair`), **126 mini logos** (`mini_ascii.clr`), **78 language logos + `chip_rgb`** (`lang_ascii.clr`), and **712 palettes** (`palettes_1..2.clr`, `#RRGGBB`, named ANSI colors).
- **Pure-Clair Git Packfile Engine** (`git_store.clr`, `git.clr`): loose objects + **packfile v2** (`.idx` binary search, streaming `libz` inflate, recursive `OFS_DELTA` & `REF_DELTA`), full commit walk, Created/Updated dates, unique contributors, **53-week green activity heatmap**, `.gitignore`, dependencies, latest tag, repo size, code/comment/blank LOC breakdown, and truecolor language bar chart — zero `git` subprocess.
- **Deep Hardware Modes** (`hw.clr`): `--cpu` (microarchitecture Zen/Zen 3/Skylake..Lunar Lake/Apple M1–M6, ISA flags, caches, clock, vendor logo) and `--gpu` (IOKit/PCI GPUs, specs lookup, vendor logo).
- **3D & Animations**:
  - `--fire`: truecolor RGB PSX DOOM fire burning the logo's edges side-by-side with system/git info.
  - `--spin[=AXIS]`: colored 2.5D extruded logo voxel relief with `--spin-shade=auto|ascii|braille|blocks` and 9 `--spin-light` presets.
  - `--obj PATH`: Wavefront `.obj` + `.mtl` shaded triangle rasterizer (z-buffer, truecolor half-blocks) both static and animated (`--obj model.obj --spin`).
- **QR, Image Logos & PNG Card Export**:
  - `--qr[=TEXT]`: pure-Clair QR Code (V1–V4, Byte mode, ECC L, GF(256) RS, BCH `0x77c4`) rendered as a logo side-by-side with fetch info (and compatible with `-g` and `--spin`).
  - `--image PATH` + `--image-protocol auto|kitty|iterm2|halfblock`: pure-Clair PNG decoder + Base64 Kitty/iTerm2 inline images + truecolor half-blocks.
  - `--save PATH.png`: pure-Clair PNG encoder rendering an ANSI-colored dark terminal card with embedded 5×7 bitmap font.
- **JSONC Configuration** (`config.clr`): string modules & structured module objects (`type`, `key`, `keyColor`, `format`, `text` with `{user}`/`{os}`/`{ip}` tokens), `disk.all`, `disk.showFs`, `git`, `spin`, `image`, `imageProtocol`, `uwu`, `fire`, `perf`.
- **Clair 3.0 « Ombres & Cristaux »**: 205 functions annotated `@sans_évasion` for zero-allocation local shadows, with automatic crystal sharing of immutable `Chaîne` values and `--vérifier-mémoire` audit.

## Build & Test

```sh
make          # build native ./shitfetch
make linux    # cross-compile ./shitfetch-linux (ELF64 x86_64)
make check    # type & borrow check without linking
make test     # full smoke test suite with --vérifier-mémoire + ELF64 checks
make install  # install binary and man pages to $(PREFIX)
```

## License

BSD 3-Clause Clear License. See [LICENSE](LICENSE).
