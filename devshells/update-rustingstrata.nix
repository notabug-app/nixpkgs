{ pkgs }:
let
  common = import ./update-common.nix { inherit pkgs; };
in
pkgs.writeShellApplication {
  name = "update-rustingstrata";
  runtimeInputs = common.runtimeInputs;
  text = common.commonBash + ''
    show_usage() {
      cat <<'EOF'
    Usage: update-rustingstrata [--status|-n|--dry-run] [--no-commit] [-h]

    Bumps the pinned rustingstrata release in versions.json when a new
    GitHub release exists. x86_64-linux only; other systems are left
    untouched. --status reports whether an update is available without
    prefetching or writing anything.
    EOF
    }

    parse_common_args "$@"
    cd_repo_root

    TAG="$(latest_release_tag RustingStudio/RustingStrata)"
    VERSION="''${TAG#v}"
    [ -n "$VERSION" ] && [ "$VERSION" != "null" ] || fail "could not resolve latest rustingstrata release tag"

    CURRENT_VERSION="$(jq -r '.rustingstrata.version // empty' "$VERSIONS_JSON")"
    if [ "$DRY_RUN" -eq 1 ]; then
      if [ "$CURRENT_VERSION" = "$VERSION" ]; then
        echo "rustingstrata: up to date ($CURRENT_VERSION)"
      else
        report_available_update rustingstrata "$CURRENT_VERSION" "$VERSION"
      fi
      exit 0
    fi

    if version_is_pinned .rustingstrata.version "$VERSION"; then
      exit 0
    fi

    HASH="$(prefetch_url_sri "https://github.com/RustingStudio/RustingStrata/releases/download/v$VERSION/rustingstrata-linux-x86_64")"

    # SC2016: the filter variables are jq --args, literal inside single quotes.
    # shellcheck disable=SC2016
    update_versions_json \
      --arg v "$VERSION" \
      --arg hx "$HASH" \
      '.rustingstrata.version = $v | .rustingstrata.hash = $hx'

    record_update rustingstrata "$VERSION"

    if [ "$NO_COMMIT" -eq 0 ]; then
      commit_versions_bump "chore(rustingstrata): bump to $VERSION"
    fi
  '';
}
