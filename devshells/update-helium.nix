{ pkgs }:
let
  common = import ./update-common.nix { inherit pkgs; };
in
pkgs.writeShellApplication {
  name = "update-helium";
  runtimeInputs = common.runtimeInputs;
  text = common.commonBash + ''
    show_usage() {
      cat <<'EOF'
    Usage: update-helium [--status|-n|--dry-run] [--no-commit] [-h]

    Bumps the pinned helium release in versions.json when a new GitHub
    release exists. x86_64-linux only; other systems are left untouched.
    --status reports whether an update is available without prefetching or
    writing anything.
    EOF
    }

    parse_common_args "$@"
    cd_repo_root

    TAG="$(latest_release_tag imputnet/helium-linux)"
    VERSION="''${TAG#v}"
    [ -n "$VERSION" ] && [ "$VERSION" != "null" ] || fail "could not resolve latest helium release tag"

    CURRENT_VERSION="$(jq -r '.helium.version // empty' "$VERSIONS_JSON")"
    if [ "$DRY_RUN" -eq 1 ]; then
      if [ "$CURRENT_VERSION" = "$VERSION" ]; then
        echo "helium: up to date ($CURRENT_VERSION)"
      else
        report_available_update helium "$CURRENT_VERSION" "$VERSION"
      fi
      exit 0
    fi

    if version_is_pinned .helium.version "$VERSION"; then
      exit 0
    fi

    HASH="$(prefetch_url_sri "https://github.com/imputnet/helium-linux/releases/download/$VERSION/helium-$VERSION-x86_64_linux.tar.xz")"

    # SC2016: the filter variables are jq --args, literal inside single quotes.
    # shellcheck disable=SC2016
    update_versions_json \
      --arg v "$VERSION" \
      --arg hx "$HASH" \
      '.helium.version = $v | .helium["x86_64-linux"] = { hash: $hx, urlarch: "x86_64" }'

    record_update helium "$VERSION"

    if [ "$NO_COMMIT" -eq 0 ]; then
      commit_versions_bump "chore(helium): bump to $VERSION"
    fi
  '';
}
