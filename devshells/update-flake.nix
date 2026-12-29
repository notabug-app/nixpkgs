{ pkgs }:
let
  common = import ./update-common.nix { inherit pkgs; };
in
pkgs.writeShellApplication {
  name = "update-flake";
  runtimeInputs = common.runtimeInputs;
  text = common.commonBash + ''
    show_usage() {
      cat <<'EOF'
    Usage: update-flake [options] [package...]

    Updates flake inputs and pinned packages, then commits to the staging
    branch. Nothing is pushed unless --auto-push is passed; CI passes it, so
    the push lands on staging directly and its push-triggered build runs once.

    Options:
      --all                  Flake inputs plus every package below
      -n | --dry-run |
      --status               Report updates that are available; change nothing
      --auto-push            Push origin/staging after committing
      --no-commit            Stage nothing and commit nothing
      -h | --help            Show this help

    Packages (any combination, repeatable):
      flake                  every flake input below
      kernel                 raspberrypi/linux rpi-* branch HEAD
      vaultwarden            vaultwarden release + bw_web_builds bundle
      helium                 imputnet/helium-linux release (x86_64-linux)
      rustingstrata          RustingStudio/RustingStrata release (x86_64-linux)

    Flake inputs, each updatable on its own so one broken input does not hold
    back the rest:
      nixpkgs nixos-raspberrypi treefmt-nix cf void firn

    Examples:
      update-flake --all --status      # see what would change
      update-flake kernel helium       # bump just two packages
      update-flake void                # bump only the void input
      update-flake --all --auto-push   # bump everything and publish
    EOF
    }

    ALL_TARGETS=(flake kernel vaultwarden helium rustingstrata)
    # The flake's own inputs, updatable individually. `flake` as a target means
    # all of them; naming one updates only that input.
    FLAKE_INPUTS=(nixpkgs nixos-raspberrypi treefmt-nix cf void firn)
    RAW_TARGETS=()   # user-supplied selections; "ALL" is the --all marker

    # Everything here is parsed locally so unknown words land in RAW_TARGETS
    # and get validated by resolve_targets (with a helpful error), instead of
    # being swallowed by parse_common_args' generic REST_ARGS bucket.
    parse_local_args() {
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --all) RAW_TARGETS+=("ALL") ;;
          -n|--dry-run|--status) DRY_RUN=1 ;;
          --auto-push) AUTO_PUSH=1 ;;
          --no-commit) NO_COMMIT=1 ;;
          -h|--help) show_usage; exit 0 ;;
          *) RAW_TARGETS+=("$1") ;;
        esac
        shift
      done
    }

    # Resolve --all / package names into a deduplicated, ordered TARGETS list.
    # Package targets come first in ALL_TARGETS order, then any flake input
    # named explicitly, so `flake void` updates all inputs and then void again
    # (a no-op the second time) rather than reordering the work.
    resolve_targets() {
      local r valid t
      declare -A SELECTED=()

      for r in "''${RAW_TARGETS[@]+"''${RAW_TARGETS[@]}"}"; do
        if [ "$r" = "ALL" ]; then
          for t in "''${ALL_TARGETS[@]}"; do SELECTED["$t"]=1; done
          continue
        fi
        valid=0
        for t in "''${ALL_TARGETS[@]+"''${ALL_TARGETS[@]}"}" "''${FLAKE_INPUTS[@]}"; do
          [ "$r" = "$t" ] && { valid=1; break; }
        done
        [ "$valid" -eq 1 ] || fail "unknown target '$r' (expected one of: flake kernel vaultwarden helium rustingstrata nixpkgs nixos-raspberrypi treefmt-nix cf void firn)"
        SELECTED["$r"]=1
      done

      TARGETS=()
      for t in "''${ALL_TARGETS[@]}"; do
        [ "''${SELECTED[$t]:-0}" = "1" ] && TARGETS+=("$t")
      done
      for t in "''${FLAKE_INPUTS[@]}"; do
        [ "''${SELECTED[$t]:-0}" = "1" ] && TARGETS+=("$t")
      done
      # The [ ... ] && append above legitimately fails for unselected targets;
      # return 0 so the function's status doesn't trip `set -e` when nothing
      # was selected.
      return 0
    }

    # Resolves and applies one input at a time. A bare `nix flake update`
    # refreshes every input in a single resolution, so one unreachable or
    # non-evaluating input would fail the whole run; naming each input keeps a
    # broken void from holding back nixpkgs. Each candidate is resolved against
    # a scratch copy and applied only if that input's own revision moved.
    update_flake_inputs() {
      # `scratch` stays global on purpose: the EXIT trap fires at script exit,
      # after this function has returned and its locals are gone; a
      # function-local variable would already be unset by then, and under
      # `set -u` that expansion error would make every successful run fail.
      local name candidate old_rev new_rev
      local -a INPUTS=("$@")
      if [ "''${#INPUTS[@]}" -eq 0 ]; then
        INPUTS=("''${FLAKE_INPUTS[@]}")
      fi
      scratch=""
      trap 'rm -f "$scratch"' EXIT

      for name in "''${INPUTS[@]}"; do
        candidate="$(mktemp)"
        cp -- flake.lock "$candidate"
        scratch="$candidate"

        # A failure here means this input is unreachable; warn and move to the
        # next one instead of abandoning the whole update.
        if ! nix flake update "$name" --accept-flake-config \
          --output-lock-file "$candidate"; then
          rm -f "$candidate"
          echo "warning: could not update input $name; carrying on with the rest" >&2
          continue
        fi

        if cmp -s flake.lock "$candidate"; then
          rm -f "$candidate"
          continue
        fi

        old_rev="$(jq -r --arg n "$name" '.nodes[$n].locked.rev // "unlocked"' flake.lock)"
        new_rev="$(jq -r --arg n "$name" '.nodes[$n].locked.rev // "unlocked"' "$candidate")"

        if [ "$DRY_RUN" -eq 1 ]; then
          printf 'flake input %s: %s -> %s (update available)\n' \
            "$name" "''${old_rev:0:7}" "''${new_rev:0:7}"
          rm -f "$candidate"
          continue
        fi

        # Apply this input's lock and keep it as the new base, so later inputs
        # resolve against the revision just landed rather than the original one.
        cp -- "$candidate" flake.lock
        rm -f "$candidate"
        record_update flake "$name (''${old_rev:0:7} -> ''${new_rev:0:7})"
      done
    }

    AUTO_PUSH=0
    TARGETS=()
    parse_local_args "$@"
    cd_repo_root
    resolve_targets
    [ "''${#TARGETS[@]}" -gt 0 ] \
      || fail "nothing selected; pass --all or some of: flake kernel vaultwarden helium rustingstrata"

    if [ "$DRY_RUN" -eq 1 ]; then
      echo "Status check: reporting available updates, changing nothing."
    else
      # Keep staging in sync with origin before touching anything (local only;
      # CI checks out a fresh staging branch instead).
      if [ "''${GITHUB_ACTIONS:-}" != "true" ]; then
        if [ -n "$(git status --porcelain -uno)" ]; then
          fail "working tree has uncommitted changes; stash or commit them first"
        fi

        ORIGINAL_BRANCH="$(git branch --show-current 2>/dev/null || true)"

        echo "Fetching origin..."
        # --quiet keeps git from printing per-ref fetch noise; real progress
        # still goes to the terminal via our own echo lines above.
        git fetch --quiet origin staging main

        if [ "$ORIGINAL_BRANCH" != "staging" ]; then
          echo "Switching to staging branch..."
          if git show-ref --verify --quiet refs/heads/staging; then
            git checkout staging
          else
            git checkout -b staging --track origin/staging
          fi
        fi

        git pull --ff-only --quiet origin staging
        if ! git merge-base --is-ancestor origin/main staging; then
          echo "Merging origin/main into staging..."
          git merge --no-edit --quiet origin/main
        fi
      fi
    fi

    rm -f "$UPDATE_MSG_FILE"

    for target in "''${TARGETS[@]}"; do
      case "$target" in
        flake)
          echo "Checking for flake input updates..."
          update_flake_inputs
          ;;
        nixpkgs|nixos-raspberrypi|treefmt-nix|cf|void|firn)
          echo "Checking flake input $target..."
          update_flake_inputs "$target"
          ;;
        kernel|vaultwarden|helium|rustingstrata)
          echo "Checking for $target updates..."
          if [ "$DRY_RUN" -eq 1 ]; then
            "update-$target" --status
          else
            "update-$target" --no-commit
          fi
          ;;
      esac
    done

    if [ "$DRY_RUN" -eq 1 ]; then
      echo "(dry run) no files were changed"
      exit 0
    fi

    # Always add flake.lock and versions.json; whichever did not move stages
    # nothing extra, so git add is safe for any subset of targets.
    git add flake.lock versions.json

    if git diff --cached --quiet; then
      echo "No changes to commit"
      rm -f "$UPDATE_MSG_FILE"
      if [ "''${GITHUB_ACTIONS:-}" != "true" ] && [ -n "''${ORIGINAL_BRANCH:-}" ] \
        && [ "$ORIGINAL_BRANCH" != "staging" ]; then
        echo "Switching back to ''${ORIGINAL_BRANCH}..."
        git checkout "''${ORIGINAL_BRANCH}"
      fi
      exit 0
    fi

    COMMIT_MSG="chore: update flake and packages"
    # Naming a single input gives that PR its own subject, so the changelog
    # reads as one input per commit instead of a generic flake bump.
    if [ "''${#TARGETS[@]}" -eq 1 ]; then
      case "''${TARGETS[0]}" in
        nixpkgs|nixos-raspberrypi|treefmt-nix|cf|void|firn)
          COMMIT_MSG="chore(flake): update ''${TARGETS[0]}" ;;
      esac
    fi
    if [ -s "$UPDATE_MSG_FILE" ]; then
      COMMIT_MSG="$COMMIT_MSG

    Updates:
    $(cat "$UPDATE_MSG_FILE")"
    fi
    rm -f "$UPDATE_MSG_FILE"

    if [ "$NO_COMMIT" -eq 1 ]; then
      git restore --staged flake.lock versions.json 2>/dev/null || true
      echo "--no-commit: changes left in the working tree"
      exit 0
    fi

    git commit -m "$COMMIT_MSG"
    echo "Changes committed to staging!"

    if [ "$AUTO_PUSH" -eq 1 ]; then
      echo "Pushing changes to origin/staging..."
      git push origin staging
      echo "Pushed to origin/staging. GitHub Actions will build packages and merge into main on completion."
    else
      echo "Not pushing (pass --auto-push to publish). To push manually:"
      echo "  git push origin staging"
    fi
  '';
}
