{ pkgs }:
let
  common = import ./update-common.nix { inherit pkgs; };
in
pkgs.writeShellApplication {
  name = "update-kernel";
  runtimeInputs = common.runtimeInputs;
  text = common.commonBash + ''
    show_usage() {
      cat <<'EOF'
    Usage: update-kernel [--status|-n|--dry-run] [--no-commit] [base-version]

    Tracks the rpi-<base-version> branch of raspberrypi/linux and pins its HEAD
    commit, kernel version, and source hash in versions.json. The base version
    defaults to .kernel.branch in versions.json (e.g. 7.3.y).
    --status reports whether a new branch HEAD is available without fetching
    hashes or writing anything.
    EOF
    }

    parse_common_args "$@"
    cd_repo_root

    if [ "''${#REST_ARGS[@]}" -gt 0 ]; then
      # SC2016: $b is a jq --arg variable, literal inside the single quotes.
      # shellcheck disable=SC2016
      update_versions_json --arg b "''${REST_ARGS[0]}" '.kernel.branch = $b'
    fi

    BASE_VERSION="$(jq -r '.kernel.branch // empty' "$VERSIONS_JSON")"
    [ -n "$BASE_VERSION" ] || fail "no base-version argument and no .kernel.branch in versions.json"

    # Branch HEADs come straight from git: no API quota, no token scopes.
    BRANCH="rpi-$BASE_VERSION"
    COMMIT="$(git ls-remote https://github.com/raspberrypi/linux.git "refs/heads/$BRANCH" | awk '{print $1}')"
    [ -n "$COMMIT" ] || fail "branch $BRANCH not found on raspberrypi/linux"
    SHORT_COMMIT="''${COMMIT:0:7}"

    CURRENT_COMMIT="$(jq -r '.kernel.tag // empty' "$VERSIONS_JSON")"
    if [ "$DRY_RUN" -eq 1 ]; then
      if [ "$CURRENT_COMMIT" = "$COMMIT" ]; then
        echo "kernel: up to date (rpi-$BASE_VERSION @ $SHORT_COMMIT)"
      else
        report_available_update kernel "$(''${CURRENT_COMMIT:0:7})" "rpi-$BASE_VERSION @ $SHORT_COMMIT"
      fi
      exit 0
    fi

    if version_is_pinned .kernel.tag "$COMMIT"; then
      exit 0
    fi

    MAKEFILE="$(curl -fsSL "https://raw.githubusercontent.com/raspberrypi/linux/$COMMIT/Makefile")"

    # Same field-extraction semantics as before: "<name> = <value>" -> third word.
    parse_makefile_var() {
      printf '%s\n' "$MAKEFILE" | grep -E "^$1 =" | awk '{print $3}'
    }
    KERNEL_MAJOR="$(parse_makefile_var VERSION || true)"
    PATCHLEVEL="$(parse_makefile_var PATCHLEVEL || true)"
    SUBLEVEL="$(parse_makefile_var SUBLEVEL || true)"
    EXTRAVERSION="$(parse_makefile_var EXTRAVERSION || true)"

    [ -n "$KERNEL_MAJOR" ] && [ -n "$PATCHLEVEL" ] && [ -n "$SUBLEVEL" ] \
      || fail "could not parse kernel version from Makefile at $COMMIT"

    MOD_DIR_VERSION="$KERNEL_MAJOR.$PATCHLEVEL.$SUBLEVEL$EXTRAVERSION"

    SRC_HASH="$(prefetch_url_sri "https://github.com/raspberrypi/linux/archive/$COMMIT.tar.gz" source unpack)"

    # SC2016: the filter variables are jq --args, literal inside single quotes.
    # shellcheck disable=SC2016
    update_versions_json \
      --arg tag "$COMMIT" \
      --arg mdv "$MOD_DIR_VERSION" \
      --arg sh "$SRC_HASH" \
      '.kernel.tag = $tag | .kernel.modDirVersion = $mdv | .kernel.srcHash = $sh'

    record_update kernel "$MOD_DIR_VERSION ($SHORT_COMMIT)"

    if [ "$NO_COMMIT" -eq 0 ]; then
      commit_versions_bump "chore(kernel): bump to $MOD_DIR_VERSION ($SHORT_COMMIT)"
    fi
  '';
}
