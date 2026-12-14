{ pkgs }:
let
  common = import ./update-common.nix { inherit pkgs; };
in
pkgs.writeShellApplication {
  name = "update-vaultwarden";
  runtimeInputs = common.runtimeInputs;
  text = common.commonBash + ''
    show_usage() {
      cat <<'EOF'
    Usage: update-vaultwarden [--status|-n|--dry-run] [--no-commit] [-h]

    Bumps the pinned vaultwarden release (plus its bundled web frontend from
    bw_web_builds) in versions.json, including the cargo vendor hash.
    --status reports whether updates are available without prefetching or
    computing hashes.
    EOF
    }

    parse_common_args "$@"
    cd_repo_root

    VW_TAG="$(latest_release_tag dani-garcia/vaultwarden)"
    [ -n "$VW_TAG" ] || fail "could not resolve latest vaultwarden release tag"
    VW_VERSION="''${VW_TAG#v}"

    WEB_TAG="$(latest_release_tag dani-garcia/bw_web_builds)"
    [ -n "$WEB_TAG" ] || fail "could not resolve latest bw_web_builds release tag"

    CURRENT_VW="$(jq -r '.vaultwarden.version // empty' "$VERSIONS_JSON")"
    CURRENT_WEB="$(jq -r '.webvault.version // empty' "$VERSIONS_JSON")"

    if [ "$DRY_RUN" -eq 1 ]; then
      if [ "$CURRENT_VW" != "$VW_VERSION" ]; then
        report_available_update vaultwarden "$CURRENT_VW" "$VW_VERSION"
      fi
      if [ "$CURRENT_WEB" != "$WEB_TAG" ]; then
        report_available_update webvault "$CURRENT_WEB" "$WEB_TAG"
      fi
      if [ "$CURRENT_VW" = "$VW_VERSION" ] && [ "$CURRENT_WEB" = "$WEB_TAG" ]; then
        echo "vaultwarden: up to date ($CURRENT_VW, web $CURRENT_WEB)"
      fi
      exit 0
    fi

    if version_is_pinned .vaultwarden.version "$VW_VERSION" \
      && version_is_pinned .webvault.version "$WEB_TAG"; then
      exit 0
    fi

    OLD_VW="$CURRENT_VW"
    OLD_WEB="$CURRENT_WEB"
    VW_HASH="$(prefetch_url_sri "https://github.com/dani-garcia/vaultwarden/archive/refs/tags/$VW_TAG.tar.gz" source unpack)"
    WEB_HASH="$(prefetch_url_sri "https://github.com/dani-garcia/bw_web_builds/releases/download/$WEB_TAG/bw_web_$WEB_TAG.tar.gz" source unpack)"
    CARGO_HASH="$(fetch_cargo_vendor_hash dani-garcia vaultwarden "$VW_TAG" "$VW_HASH")"

    # SC2016: the filter variables are jq --args, literal inside single quotes.
    # shellcheck disable=SC2016
    update_versions_json \
      --arg vw_ver "$VW_VERSION" \
      --arg vw_hash "$VW_HASH" \
      --arg vw_cargo "$CARGO_HASH" \
      --arg web_ver "$WEB_TAG" \
      --arg web_hash "$WEB_HASH" \
      '.vaultwarden.version = $vw_ver | .vaultwarden.hash = $vw_hash | .vaultwarden.cargoHash = $vw_cargo | .webvault.version = $web_ver | .webvault.hash = $web_hash'

    [ "$VW_VERSION" != "$OLD_VW" ] && record_update vaultwarden "$VW_VERSION"
    [ "$WEB_TAG" != "$OLD_WEB" ] && record_update webvault "$WEB_TAG"

    if [ "$NO_COMMIT" -eq 0 ]; then
      if [ "$VW_VERSION" != "$OLD_VW" ]; then
        commit_versions_bump "chore(vaultwarden): bump to $VW_VERSION"
      else
        commit_versions_bump "chore(webvault): bump to $WEB_TAG"
      fi
    fi
  '';
}
