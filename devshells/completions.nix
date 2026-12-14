# Generates one bash-completion file per update-* script from the shared
# template (./update-completion.bash). The output lands in
# share/bash-completion/completions/ and is sourced by the default devShell's
# shellHook; see flake.nix.
{ pkgs }:
let
  lib = pkgs.lib;

  # One shared flag surface for every update-* script, matching
  # parse_common_args in devshells/update-lib.sh. update-flake takes two
  # extras on top of that: --all (every package) and --auto-push.
  commonFlags = [
    "-h"
    "--help"
    "-n"
    "--dry-run"
    "--status"
    "--no-commit"
  ];
  commands = {
    update-flake = commonFlags ++ [ "--all" "--auto-push" ];
    update-kernel = commonFlags;
    update-vaultwarden = commonFlags;
    update-helium = commonFlags;
  };

  # Only update-flake takes package names as positional arguments; its
  # completion offers them, the other scripts' does not.
  packageCommands = [ "update-flake" ];
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "update-completions";
  version = "0.1.0";
  src = ./update-completion.bash;

  # src is a single file, and the default unpack phase only knows how to
  # handle archives; copy it into the build directory instead.
  unpackPhase = ''
    cp "$src" update-completion.bash
  '';

  buildPhase = ''
    runHook preBuild
    install -d "$out/share/bash-completion/completions"
  ''
  + builtins.concatStringsSep "\n" (
      # __CMD_FUNCNAME__ becomes _update_<package>_completions; keeping the
      # whole name in one token stops sed from eating the underscores that
      # would otherwise sit on either side of a bare command-name placeholder.
      builtins.map (cmd: ''
        sed \
          -e "s|__CMD_FUNCNAME__|_update_${lib.removePrefix "update-" cmd}_completions|g" \
          -e "s|__CMD_FULL__|${cmd}|g" \
          -e "s|__FLAG_WORDS__|${builtins.concatStringsSep " " commands.${cmd}}|g" \
          -e "s|__OFFERS_PACKAGES__|${if builtins.elem cmd packageCommands then "true" else "false"}|g" \
          update-completion.bash > "$out/share/bash-completion/completions/${cmd}.bash"
      '') (builtins.attrNames commands)
    )
  + ''
    runHook postBuild
  '';

  meta = with lib; {
    description = "Bash completions for the update-* scripts from this flake's devShell";
    platforms = [ "x86_64-linux" "aarch64-linux" ];
  };
}
