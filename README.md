# shitfetch

Minimal Zig 0.17.1 system fetch tool for Linux, Android (Termux), macOS, FreeBSD, NetBSD, OpenBSD, DragonFly BSD, and Windows.

Reads OS, hardware, display, disk, battery, media, and package information
directly from local databases and system APIs with zero C-header build
dependencies. Supports built-in and custom ASCII logos, live 3D voxel DDA
raycasted spinning logos (`--spin`), Wavefront `.obj` 3D models (`--obj`) with
`.mtl` materials and optional PNG textures (loaded lazily via `dlopen` of
`libpng`), deep hardware fetch modes (`--cpu`, `--gpu`), image logos (`--image`
with Kitty Graphics Protocol, iTerm2 OSC 1337, and truecolor half-block fallback
via `--image-protocol`), PNG terminal card export (`--save PATH.png`), and a
pure-Zig git/repository fetch mode (`-g` / `--git`) that inspects `.git`,
packfiles, `.gitignore`, code/comment LOC, dependencies, licenses, and a
53-week `activity` contribution heatmap without spawning `git`.

## Build & Install

### Linux

Requires `zig` (`0.17.1`). `make` is optional (wraps `zig build` and install targets).

```sh
git clone https://github.com/pdlayer/shitfetch
cd shitfetch
zig build -Doptimize=ReleaseSafe
# or via Makefile:
make
sudo make install
```

Packages:
- Debian / Ubuntu: `make deb`
- Arch Linux: `makepkg -si` (uses the included `PKGBUILD`)
- Nix: `nix run github:pdlayer/shitfetch`

### Android (Termux)

```sh
pkg install zig make

git clone https://github.com/pdlayer/shitfetch
cd shitfetch
make
make PREFIX="$PREFIX" install
```

### macOS

Requires `zig` (`0.17.1`) on macOS. Detection uses native sysctl, Mach,
IOKit, CoreGraphics, and CoreFoundation APIs via `dlopen`; no Xcode or C
headers are required.

```sh
git clone https://github.com/pdlayer/shitfetch
cd shitfetch
zig build -Doptimize=ReleaseSafe
./zig-out/bin/shitfetch
```

### Windows

Requires `zig` (`0.17.1`). Run from a Command Prompt:

```bat
zig build -Doptimize=ReleaseSafe
# or via build-cl.bat:
build-cl.bat
```

Output is written to `zig-out\bin\shitfetch.exe`. Optional arguments to
`build-cl.bat`: `x64`, `x86`, `arm64`, `debug`, `release`, `clean`.

## Usage

```sh
shitfetch
shitfetch -t mini
shitfetch --modules os,kernel,cpu,gpu,memory,disk
shitfetch -l arch
shitfetch -l none
shitfetch -g
shitfetch -g /path/to/repo
shitfetch -g -t mini
shitfetch -g --spin
shitfetch --spin
shitfetch --spin=y --spin-shade=braille --spin-speed=1.5
shitfetch --obj model.obj
shitfetch --obj model.obj --spin
shitfetch --fire
shitfetch --cpu
shitfetch --gpu
shitfetch --gpu -l nvidia
shitfetch --image photo.png
shitfetch --image photo.png --image-protocol kitty
shitfetch --save card.png
shitfetch -g --qr
shitfetch --qr=https://ziglang.org --spin
shitfetch --uwu
```

## Configuration

Config file search paths:
- `$XDG_CONFIG_HOME/shitfetch/config.jsonc`
- `~/.config/shitfetch/config.jsonc` (Linux / Termux / macOS)
- `%APPDATA%\shitfetch\config.jsonc` (Windows)

The format is strict JSONC (`//` and `/* ... */` comments allowed):

```jsonc
{
  "template": "default",
  "logo": "auto",
  "separator": ": ",
  "colors": {
    "key": "logo",
    "value": "default"
  },
  "modules": [
    "os", "host", "kernel", "uptime",
    "packages", "shell", "display", "cpu", "gpu", "memory", "disk",
    "battery", "media"
  ],
  "disk": {
    "all": true,
    "showFs": true
  },
  "git": {
    "maxCommits": 5000,
    "maxAuthors": 3,
    "maxLanguages": 5,
    "maxDeps": 10,
    "barWidth": 30,
    "locBreakdown": true
  },
  "spin": {
    "enabled": false,
    "axis": "xy",
    "shade": "auto",
    "fps": 30
  }
}
```

Pass `-c PATH` to load another file, or `--no-config` to ignore the config file.

## Documentation

- `man 1 shitfetch` ([shitfetch.1](shitfetch.1)): command-line options, templates, modules, spin and `.obj` flags
- `man 5 shitfetch` ([shitfetch.5](shitfetch.5)): `config.jsonc` schema, custom layouts, custom logos
- `man 7 shitfetch` ([shitfetch.7](shitfetch.7)): platform support, package managers, caching

## License

BSD 3-Clause Clear License. See [LICENSE](LICENSE).
