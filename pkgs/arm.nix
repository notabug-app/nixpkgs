{
  final,
  prev,
  inputs,
  versions,
}:
let
  sys = prev.stdenv.hostPlatform.system;
in
prev.lib.optionalAttrs (sys == "aarch64-linux") {
  libraspberrypi = inputs.nixos-raspberrypi.packages.${sys}.libraspberrypi;
  raspberrypi-utils = inputs.nixos-raspberrypi.packages.${sys}.raspberrypi-utils;

  cf = inputs.cf.packages.${sys}.default;
  void = inputs.void.packages.${sys}.default;

  vaultwarden =
    let
      vw = versions.vaultwarden;
    in
    (prev.vaultwarden.override { dbBackend = "sqlite_system"; }).overrideAttrs (
      finalAttrs: previousAttrs: {
        version = vw.version;
        src = final.fetchFromGitHub {
          owner = "dani-garcia";
          repo = "vaultwarden";
          tag = vw.version;
          hash = vw.hash;
        };
        cargoDeps = final.rustPlatform.fetchCargoVendor {
          inherit (finalAttrs) src;
          hash = vw.cargoHash;
        };
        # vaultwarden 1.38.0 pulls in aws-lc-sys >= 0.42, whose build script
        # honors AWS_LC_SYS_USE_SYSTEM=1 (exported by the nixpkgs cargo setup
        # hook) and then requires a system-installed AWS-LC. Provide it via
        # buildInputs, matching upstream nixpkgs.
        buildInputs = final.lib.unique (
          previousAttrs.buildInputs
          ++ [
            final.aws-lc
            final.sqlite
          ]
        );
        cargoBuildFeatures = [
          "sqlite_system"
        ];
        cargoCheckFeatures = [
          "sqlite_system"
        ];
        passthru = (previousAttrs.passthru or { }) // {
          webvault = final.vaultwarden-vault;
        };
      }
    );

  vaultwarden-vault =
    let
      wv = versions.webvault;
    in
    final.stdenv.mkDerivation {
      pname = "vaultwarden-vault";
      version = wv.version;
      src = final.fetchzip {
        url = "https://github.com/dani-garcia/bw_web_builds/releases/download/${wv.version}/bw_web_${wv.version}.tar.gz";
        sha256 = wv.hash;
      };
      installPhase = ''
        mkdir -p $out/share/vaultwarden/vault
        cp -r . $out/share/vaultwarden/vault
      '';
    };
}
