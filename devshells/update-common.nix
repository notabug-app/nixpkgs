{ pkgs }:
let
  # One toolchain for every update script, and one shared bash prelude
  # (devshells/update-lib.sh) that gets baked into each derivation at build
  # time so the scripts stay reviewable as plain shell.
  runtimeInputs = with pkgs; [
    bash
    coreutils
    curl
    gh
    git
    gnugrep
    gawk
    jq
    nix
    gnused
  ];
in
{
  inherit runtimeInputs;
  commonBash = builtins.readFile ./update-lib.sh;
}
