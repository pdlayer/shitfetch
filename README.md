# shitfetch

A fast, minimal system fetch tool for **Linux**, **Android (Termux)**, and **Windows**.

Shows your OS, hardware, display, disks, and installed packages next to an ASCII logo—or a spinning 3D model right in your terminal.

## Highlights

- **Instant startup** — finishes in a couple of milliseconds with zero bloat.
- **Works everywhere** — Linux (including Bedrock Linux and ZFS), Android/Termux, and Windows.
- **Knows your packages** — counts packages across 35+ package managers (`pacman`, `dpkg`, `rpm`, `apk`, `xbps`, `portage`, `nix`, `guix`, `flatpak`, `snap`, `pacstall`, `homebrew`, `scoop`, `choco`, `cygwin`, and more).
- **Spinning logos & 3D models** — spin any ASCII logo in place with `--spin`, or display a `.obj` 3D model (with `.mtl` colors and PNG textures) with `--obj`.
- **Easy to customize** — simple JSONC config file, custom layouts, colors, `default`/`mini` templates, and custom ASCII art.

## Install

### Linux

You'll need `clang` (used by default; or pass `CC=gcc`), `make`, `pkg-config`, and `libdrm` headers (`libdrm-dev` / `libdrm`). Install `libpng` headers too if you want PNG textures on `--obj` models.

```sh
git clone https://github.com/pdlayer/shitfetch
cd shitfetch
make
sudo make install
```

Other options:
- **Debian / Ubuntu:** `make deb` builds a `.deb` package.
- **Arch Linux:** a `PKGBUILD` is included in the repository (`makepkg -si`).
- **Nix / NixOS:** `nix run github:pdlayer/shitfetch`

### Android (Termux)

```sh
pkg install clang make pkg-config libdrm
# optional: pkg install libpng   (for PNG textures on --obj models)

git clone https://github.com/pdlayer/shitfetch
cd shitfetch
make
make PREFIX="$PREFIX" install
```

### Windows

Install Visual Studio with the **Desktop development with C++** workload, then run `build-cl.bat` from a normal Command Prompt (it locates Visual Studio automatically):

```bat
build-cl.bat
```

The binary is written to `build\shitfetch.exe`. You can also pass an architecture (`x64`, `x86`, `arm64`) or `debug` / `clean`.

## Quick Start

```sh
# Run with default settings
shitfetch

# Compact layout
shitfetch -t mini

# Pick only the info you want
shitfetch --modules os,kernel,cpu,gpu,memory,disk

# Try another distro logo, or hide it
shitfetch -l arch
shitfetch -l none

# Spin the logo in place (press any key to stop)
shitfetch --spin
shitfetch --spin=y --spin-shade=braille --spin-speed=1.5

# Show a 3D .obj model as your logo (static or spinning)
shitfetch --obj model.obj
shitfetch --obj model.obj --spin
```

## Configuration

`shitfetch` works out of the box with no setup. If you want to customize it, create a config file at:

- **Linux / Termux:** `~/.config/shitfetch/config.jsonc` (or `$XDG_CONFIG_HOME/shitfetch/config.jsonc`)
- **Windows:** `%APPDATA%\shitfetch\config.jsonc`

Comments (`//` and `/* ... */`) are allowed:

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

Use `-c PATH` to try a different config file, or `--no-config` to temporarily ignore your config.

## Want More?

All options, custom line layouts, and custom logo tips are covered in the manuals:

- `man 1 shitfetch` ([shitfetch.1](shitfetch.1)) — flags, examples, spin & 3D options
- `man 5 shitfetch` ([shitfetch.5](shitfetch.5)) — `config.jsonc` guide and custom logos
- `man 7 shitfetch` ([shitfetch.7](shitfetch.7)) — supported platforms, package managers, and notes

## License

BSD 3-Clause Clear License — see [LICENSE](LICENSE).
