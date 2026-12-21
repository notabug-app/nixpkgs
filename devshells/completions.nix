# Generates completions for every update-* script of this flake's devShell
# from shared templates (./update-completion.bash, ./update-completion.fish):

# - share/bash-completion/completions/<cmd>.bash, sourced by the default
#   devShell's shellHook; see flake.nix.
# - share/fish/vendor_completions.d/<cmd>.fish, discovered by fish through
#   the $XDG_DATA_DIRS export of that same shellHook.
{ pkgs }:
let
  lib = pkgs.lib;

  # One shared option surface for every update-* script, matching
  # parse_common_args in devshells/update-lib.sh. Options without a short
  # flag carry an empty short; renderers skip it (bash compgen word lists
  # omit the short column entirely, fish drops the `-s` pair).
  commonFlags = [
    { short = "-h"; long = "--help"; }
    { short = "-n"; long = "--dry-run"; }
    { short = "-s"; long = "--status"; }
    { short = ""; long = "--no-commit"; }
  ];

  # update-flake takes two options on top of that: --all (every package) and
  # --auto-push (push to origin after committing; never the default).
  extraFlags = [
    { short = ""; long = "--all"; }
    { short = ""; long = "--auto-push"; }
  ];

  commands = {
    update-kernel = commonFlags;
    update-vaultwarden = commonFlags;
    update-helium = commonFlags;
    update-rustingstrata = commonFlags;
    update-flake = commonFlags ++ extraFlags;
  };

  # Only update-flake takes package names as positional arguments. Keep this
  # list in sync with the package dispatch in devshells/update-lib.sh.
  packages = [ "flake" "kernel" "vaultwarden" "helium" "rustingstrata" ];
  positionalCommands = [ "update-flake" ];

  takesPositional = cmd: builtins.elem cmd positionalCommands;

  # Sed-safe renderers: flag lists and package names contain no `|`, `&` or
  # quotes, so they go straight into the replacement side of `s||`.
  # Options without a short flag carry an empty short; drop it so the word
  # list has no blank entries in between.
  bashFlagWords = cmd: builtins.concatStringsSep " " (
    map (f: builtins.concatStringsSep " " (lib.filter (s: s != "") [ f.short f.long ])) commands.${cmd}
  );
  # fish wants bare option names after `-s`/`-l` (no leading dashes).
  fishOptionArgs = cmd: builtins.concatStringsSep " " (builtins.concatLists (
    map (f: lib.optionals (f.short != "") [ "-s" (lib.removePrefix "-" f.short) ] ++ [ "-l" (lib.removePrefix "--" f.long) ]) commands.${cmd}
  ));
  fishPackagesLine = cmd: "complete -c ${cmd} -a '${builtins.concatStringsSep " " packages}'";
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "update-completions";
  version = "0.2.0";
  srcs = [ ./update-completion.bash ./update-completion.fish ];

  # The default unpack phase only knows how to handle archives; copy the
  # template files into the build directory instead.
  unpackPhase = ''
    cp "${./update-completion.bash}" update-completion.bash
    cp "${./update-completion.fish}" update-completion.fish
  '';

  buildPhase = ''
    runHook preBuild
    install -d \
      "$out/share/bash-completion/completions" \
      "$out/share/fish/vendor_completions.d"
  ''
  + builtins.concatStringsSep "\n" (
      # __CMD_FUNCNAME__ becomes _update_<package>_completions; keeping the
      # whole name in one token stops sed from eating the underscores that
      # would otherwise sit on either side of a bare command-name placeholder.
      builtins.map (cmd: ''
        sed \
          -e "s|__CMD_FUNCNAME__|_update_${lib.removePrefix "update-" cmd}_completions|g" \
          -e "s|__CMD_FULL__|${cmd}|g" \
          -e "s|__FLAG_WORDS__|${bashFlagWords cmd}|g" \
          -e "s|__OFFERS_PACKAGES__|${if takesPositional cmd then "true" else "false"}|g" \
          update-completion.bash > "$out/share/bash-completion/completions/${cmd}.bash"
        sed \
          -e "s|__CMD_FULL__|${cmd}|g" \
          -e "s|__OPTION_ARGS__|${fishOptionArgs cmd}|g" \
          -e "s|__POSITIONAL_ARGS__|${if takesPositional cmd then fishPackagesLine cmd else "# no positional arguments"}|g" \
          update-completion.fish > "$out/share/fish/vendor_completions.d/${cmd}.fish"
      '') (builtins.attrNames commands)
    )
  + ''
    runHook postBuild
  '';

  meta = with lib; {
    description = "Completions (bash + fish) for the update-* scripts from this flake's devShell";
    platforms = [ "x86_64-linux" "aarch64-linux" ];
  };
}
