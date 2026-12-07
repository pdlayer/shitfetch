pkgname=shitfetch
pkgver=2.0.0
pkgrel=1
pkgdesc='minimal system fetch written in Zig'
arch=('x86_64' 'aarch64')
url='https://github.com/pdlayer/shitfetch'
license=('BSD-3-Clause-Clear')
depends=('glibc')
makedepends=('zig')
source=(
	'LICENSE'
	'Makefile'
	'build.zig'
	'build.zig.zon'
	'main.zig'
	'types.zig'
	'ansi.zig'
	'ascii.zig'
	'mini_ascii.zig'
	'color.zig'
	'config.zig'
	'detect.zig'
	'detect_disk.zig'
	'detect_display.zig'
	'detect_gpu.zig'
	'detect_pkgs.zig'
	'detect_rpm.zig'
	'logo.zig'
	'obj.zig'
	'render.zig'
	'spin.zig'
	'util.zig'
	'shitfetch.1'
	'shitfetch.5'
	'shitfetch.7'
	'shitfetch.bash'
	'shitfetch.fish'
	'shitfetch.zsh'
)
b2sums=(
	'SKIP' 'SKIP' 'SKIP' 'SKIP' 'SKIP' 'SKIP' 'SKIP' 'SKIP'
	'SKIP' 'SKIP' 'SKIP' 'SKIP' 'SKIP' 'SKIP' 'SKIP' 'SKIP'
	'SKIP' 'SKIP' 'SKIP' 'SKIP' 'SKIP' 'SKIP' 'SKIP' 'SKIP'
	'SKIP' 'SKIP' 'SKIP' 'SKIP'
)

build() {
	cd "$srcdir"
	zig build -Doptimize=ReleaseSafe -Dascii-dir=/usr/share/shitfetch/ascii
}

check() {
	cd "$srcdir"
	zig build test
}

package() {
	cd "$srcdir"
	install -Dm755 zig-out/bin/shitfetch "$pkgdir/usr/bin/shitfetch"
	install -Dm644 shitfetch.1 "$pkgdir/usr/share/man/man1/shitfetch.1"
	install -Dm644 shitfetch.5 "$pkgdir/usr/share/man/man5/shitfetch.5"
	install -Dm644 shitfetch.7 "$pkgdir/usr/share/man/man7/shitfetch.7"
	install -Dm644 shitfetch.bash "$pkgdir/usr/share/bash-completion/completions/shitfetch"
	install -Dm644 shitfetch.fish "$pkgdir/usr/share/fish/vendor_completions.d/shitfetch.fish"
	install -Dm644 shitfetch.zsh "$pkgdir/usr/share/zsh/site-functions/_shitfetch"
	install -Dm644 LICENSE "$pkgdir/usr/share/licenses/shitfetch/LICENSE"
}
