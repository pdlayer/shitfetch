# shitfetch

Minimal C11 system fetch tool for Linux, Android (Termux), and Windows.

Reads OS, hardware, display, disk, and package information directly from local
databases and system APIs. Supports built-in and custom ASCII logos, live
spinning logos (`--spin`), and Wavefront `.obj` 3D models (`--obj`) with `.mtl`
materials and PNG textures.

## Build & Install

### Linux

Requires `clang` (default, or pass `CC=gcc`), `make`, `pkg-config`, and `libdrm`
headers. `libpng` headers are optional (for PNG textures on `--obj` models).

```sh
git clone https://github.com/pdlayer/shitfetch
cd shitfetch
make
sudo make install
```

Packages:
- Debian / Ubuntu: `make deb`
- Arch Linux: `makepkg -si` (uses the included `PKGBUILD`)
- Nix: `nix run github:pdlayer/shitfetch`

### Android (Termux)

```sh
pkg install clang make pkg-config libdrm
# optional: pkg install libpng

git clone https://github.com/pdlayer/shitfetch
cd shitfetch
make
make PREFIX="$PREFIX" install
```

### Windows

Requires Visual Studio with the Desktop development with C++ workload. Run from
a Command Prompt:

```bat
build-cl.bat
```

Output is written to `build\shitfetch.exe`. Optional arguments: `x64`, `x86`,
`arm64`, `debug`, `clean`.

## Usage

```sh
shitfetch
shitfetch -t mini
shitfetch --modules os,kernel,cpu,gpu,memory,disk
shitfetch -l arch
shitfetch -l none
shitfetch --spin
shitfetch --spin=y --spin-shade=braille --spin-speed=1.5
shitfetch --obj model.obj
shitfetch --obj model.obj --spin
```

## Configuration

Config file search paths:
- `$XDG_CONFIG_HOME/shitfetch/config.jsonc`
- `~/.config/shitfetch/config.jsonc` (Linux / Termux)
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
    "packages", "shell", "display", "cpu", "gpu", "memory", "disk"
  ],
  "disk": {
    "all": true,
    "showFs": true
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
