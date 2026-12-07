{
  description = "shitfetch";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f (import nixpkgs { inherit system; }));
    in {
      packages = forAllSystems (pkgs: rec {
        default = pkgs.stdenv.mkDerivation {
          pname = "shitfetch";
          version = "2.0.0";
          src = ./.;

          nativeBuildInputs = [ pkgs.gnumake pkgs.zig ];

          buildPhase = ''
            runHook preBuild
            export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-cache"
            make PREFIX="$out"
            runHook postBuild
          '';

          installPhase = ''
            runHook preInstall
            make install PREFIX="$out"
            install -Dm644 shitfetch.bash $out/share/bash-completion/completions/shitfetch
            install -Dm644 shitfetch.fish $out/share/fish/vendor_completions.d/shitfetch.fish
            install -Dm644 shitfetch.zsh $out/share/zsh/site-functions/_shitfetch
            runHook postInstall
          '';
        };
      });

      apps = forAllSystems (pkgs: {
        default = {
          type = "app";
          program = "${self.packages.${pkgs.system}.default}/bin/shitfetch";
        };
      });

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          nativeBuildInputs = [ pkgs.gnumake pkgs.zig ];
        };
      });
    };
}
