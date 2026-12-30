# shitfetch (Clair 3.0)

**Clair** port of `shitfetch`, compiling directly to native ELF64, Mach-O and PE32+ executables with zero external assembler, linker, or C headers.

## Features

- **Native system detection** (platform backends in `os/{os}/detect.clr`):
  - **macOS**: sysctl, Mach `host_statistics64`, `vm.swapusage`, `getmntinfo$INODE64` multi-disk, **IOKit/CoreFoundation** GPU & battery via `dlopen`, **CoreGraphics** display resolution/refresh rate, Homebrew / MacPorts / Nix / Cargo packages.
  - **Linux**: `/etc/os-release`, `/proc/meminfo`, `/proc/cpuinfo`, `/proc/1/comm`, `/proc/mounts` multi-disk, DRM `/sys/class/drm` + **`pci.ids` GPU lookup**, display modes, `BAT0`, pacman / dpkg / apk / xbps / flatpak / snap / nix / cargo packages.
  - **FreeBSD**: sysctl/kenv, VM and swap counters, versioned getmntinfo, read-only PCI and DRM, ACPI battery, local pkg database. See [FreeBSD ABI and limitations](os/freebsd/ABI.md).
  - **OpenBSD**: sysctl and UVM, getmntinfo, boot-log GPU/CPU data, wsdisplay framebuffer, APM battery, installed package directories. See [OpenBSD ABI and limitations](os/openbsd/ABI.md).
  - **NetBSD**: platform sysctl/VM counters, mount information, kernel-log GPU detection, pkgsrc and local device interfaces (see [NetBSD ABI and limitations](os/netbsd/ABI.md)).

  - **DragonFly BSD**: sysctl memory/swap and CPU topology, native getmntinfo disks, ACPI battery, read-only PCI/DRM detection. See [DragonFly ABI and limits](os/dragonfly/ABI.md).
  - **Android / Termux**: Bionic properties, SoC identification, logical CPU count, RAM/swap, user storage, Termux packages, GPU/display/battery when the OS grants access. See [Android limits](os/android/README.md).
  - **Windows**: Unicode Win32 detection (OS, CPU/topology, memory/pagefile, GPU/display, battery, disks, local package databases). See [Windows ABI and limits](os/windows/ABI.md).
  - **Shared**: local IPv4 and monotonic per-module timings via POSIX APIs or Windows GetAdaptersAddresses / QueryPerformanceCounter.
- **Complete Logo & Palette Library**: **603 full ASCII logos** (`ascii_1..4.clr`, including `amd`/`intel`/`nvidia`/`clair`), **126 mini logos** (`mini_ascii.clr`), **78 language logos + `chip_rgb`** (`lang_ascii.clr`), and **712 palettes** (`palettes_1..2.clr`, `#RRGGBB`, named ANSI colors).
- **Pure-Clair Git Packfile Engine** (`git_store.clr`, `git.clr`): loose objects + **packfile v2** (`.idx` binary search, streaming `libz` inflate on POSIX, pure-Clair DEFLATE on Windows, recursive `OFS_DELTA` & `REF_DELTA`), full commit walk, Created/Updated dates, unique contributors, **53-week green activity heatmap**, `.gitignore`, dependencies, latest tag, repo size, code/comment/blank LOC breakdown, and truecolor language bar chart — zero `git` subprocess.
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
make                         # build native ./build/shitfetch
make TARGET=x86_64-freebsd   # build for a specific Clair target
make linux                   # cross-compile ./build/shitfetch-linux (ELF64 x86_64)
make cross                   # build all thirteen supported targets in dist/cross/
make check                   # type & borrow check without linking
make test                    # native smoke tests; temporary fixtures are cleaned up
make install                 # install binary and man pages to $(PREFIX)
```

Use Clair main at [ceb2178](https://github.com/pdlayer/clair/commit/ceb217877ce686d54c5af6b6bc086c3b70dd9a18) or later. If the compiler and std aren't installed
together, override `CLAIR=/absolute/path/to/clair` and
`CLAIR_STD=/absolute/path/to/std`. No machine-specific build paths are required.

Build targets: Linux x86_64/aarch64, Darwin (macOS) x86_64/aarch64, FreeBSD
x86_64/aarch64, NetBSD x86_64, OpenBSD x86_64, DragonFly BSD x86_64, Android x86_64/aarch64
and Windows x86_64/aarch64. The compiler's target names `*-macos` are unchanged.
DragonFly BSD requires Clair and std from [dot/dragonfly-bsd](https://git.pdlayer.com/clair/?h=dot%2Fdragonfly-bsd) (or a later revision containing the target).

For Android/Termux, use `make PREFIX="$PREFIX" install` with a native Clair
compiler, or cross-build with `make TARGET=aarch64-android` and transfer
`build/shitfetch` to Termux's home directory. Bionic getifaddrs requires API 24+;
SELinux may restrict access to some hardware information.

On Windows, use `clair compiler principal.clr --vérifier-mémoire -o shitfetch.exe --cible x86_64-windows`
(or `aarch64-windows`). No zlib DLL is required: PNG and Git compression use
a pure-Clair fallback; PNG export uses valid stored DEFLATE blocks and
may produce larger files than the POSIX encoder.

Native Linux tests and cross-compilation are separate from actual
BSD, Android and Windows execution. Metrics unavailable or denied by the OS
are omitted rather than invented. On any native target with Python 3, run
`python3 tests/smoke-platform.py PATH_TO_SHITFETCH` for a portable smoke test.
On a POSIX development host, `./zlib_test.sh` checks both codecs against
fixture data and Python zlib, with Git delta and PNG round-trip tests.

### macOS display latency

The first display lookup uses CoreGraphics to obtain the actual pixel mode
and refresh rate. On a single identifiable IOFramebuffer, subsequent runs
reuse that value for at most **30 seconds**, provided the registry ID, current
pixel clock/count, rotation and UI scale still match. Cache hits are marked
`[Cached]`; a change to a mode detail not exposed by IOKit may remain cached
until the deadline. Multiple/unknown framebuffers, malformed cache records,
clock rollback and unavailable IOKit fields use the live query instead.
Writes are private and atomic; a failed cache operation never prevents fetch.

Run `SHITFETCH_DISPLAY_CACHE=0 shitfetch` to always query CoreGraphics.
`SHITFETCH_DISPLAY_CACHE_DIR` overrides the cache directory (normally
`~/Library/Caches/shitfetch`) for testing. No background process is installed.

## License

BSD 3-Clause Clear License. See [LICENSE](LICENSE).
