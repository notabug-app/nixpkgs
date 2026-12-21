# Bash completions for one of this repo's devShell update-* scripts.
#
# This file is a template: devshells/completions.nix fills in a function
# name, the command it completes and the flag list, then writes one generated
# copy per script into share/bash-completion/completions/. The copies are
# sourced by the devShells.default shellHook in flake.nix, but can also be
# loaded manually.
#
# Plain functions plus `complete -F` on purpose: no bash-completion package
# needed, and it works with the store bash that nix develop uses.

__CMD_FUNCNAME__() {
  local cur pos=0 word i
  cur="${COMP_WORDS[COMP_CWORD]}"

  # Flags are offered before any positional argument is typed, and whenever
  # the word being completed itself starts with "-", since every script
  # accepts its options at any position.
  for ((i = 1; i < COMP_CWORD; i++)); do
    word="${COMP_WORDS[i]}"
    case "$word" in
      -*) ;;
      *) pos=$((pos + 1)) ;;
    esac
  done

  # Offer flags when nothing non-flag has been typed yet and the word being
  # completed is empty or itself starts with "-". A non-empty prefix that
  # doesn't look like a flag falls through to package-name completion, so
  # "update-flake k<TAB>" offers kernel.
  if [[ "$cur" == -* ]] || { [ "$pos" -eq 0 ] && [ -z "$cur" ]; }; then
    COMPREPLY=($(compgen -W "__FLAG_WORDS__" -- "$cur"))
    return 0
  fi

  # Only update-flake takes repeatable package names as positional arguments;
  # for the other scripts __OFFERS_PACKAGES__ is set to "false".
  if [ "__OFFERS_PACKAGES__" = true ]; then
    COMPREPLY=($(compgen -W "flake kernel vaultwarden helium rustingstrata" -- "$cur"))
  else
    COMPREPLY=()
  fi
}

complete -F __CMD_FUNCNAME__ __CMD_FULL__
