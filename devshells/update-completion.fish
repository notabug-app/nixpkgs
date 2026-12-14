# Fish completions for one of this repo's devShell update-* scripts.
#
# This file is a template: devshells/completions.nix fills in the command
# name, its option list and its positional arguments, then writes one
# generated copy per script into share/fish/vendor_completions.d/. Fish picks
# vendor directories up from $XDG_DATA_DIRS automatically; flake.nix's
# devShell exports that variable so a shell started under the environment
# (direnv, `nix develop --command fish`, ...) sees them.
#
# One `complete` call per command: fish handles option-prefix completion for
# declared flags on its own, so no hand-rolled word filtering is needed here.

complete -c __CMD_FULL__ __OPTION_ARGS__
__POSITIONAL_ARGS__
