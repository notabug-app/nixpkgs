# Standardized conventions shared by the update-* scripts in devshells/.
# This file is baked into every script at build time via builtins.readFile
# (see devshells/update-common.nix), so it must stay plain bash: no Nix
# interpolation, no external state beyond what the functions declare.

set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
VERSIONS_JSON="$REPO_ROOT/versions.json"
UPDATE_MSG_FILE="$REPO_ROOT/.update-messages"

NO_COMMIT=0
DRY_RUN=0
REST_ARGS=()

fail() {
  echo "error: $*" >&2
  exit 1
}

cd_repo_root() {
  cd "$REPO_ROOT"
}

# Shared CLI surface. --no-commit suppresses a git commit inside the script;
# -h/--help prints show_usage when the caller defines it. Remaining arguments
# land in REST_ARGS for package-specific handling.
parse_common_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-commit)
        NO_COMMIT=1
        ;;
      # One spelling of "report what is available, change nothing", shared by
      # every update-* script so --status behaves the same everywhere.
      -n|--dry-run|--status)
        DRY_RUN=1
        ;;
      -h|--help)
        if declare -f show_usage >/dev/null 2>&1; then
          show_usage
        fi
        exit 0
        ;;
      *)
        REST_ARGS+=("$1")
        ;;
    esac
    shift
  done
}

# --- GitHub -----------------------------------------------------------------

# Latest release tag for a repo, e.g. `latest_release_tag imputnet/helium-linux`.
# Uses the gh CLI so CI can authenticate via GITHUB_TOKEN/GH_TOKEN and local
# runs share the same code path; unauthenticated requests fall back gracefully.
# Kernel branch HEADs are fetched with `git ls-remote` instead: branch tracking
# needs no API quota or token scopes, which keeps it out of the App-token's way.
latest_release_tag() {
  gh api "repos/$1/releases/latest" --jq '.tag_name // empty'
}

strip_v_prefix() {
  sed -E 's/^v//'
}

# --- nix --------------------------------------------------------------------

# Prefetch a URL and echo its SRI hash (nix store prefetch-file convention).
# Usage: prefetch_url_sri <url> [name] [unpack]
prefetch_url_sri() {
  local url="$1"
  local extra=()
  [ -n "${2:-}" ] && extra+=(--name "$2")
  [ "${3:-}" = "unpack" ] && extra+=(--unpack)

  local json sri
  json="$(nix store prefetch-file --json "${extra[@]}" "$url")" || return 1
  sri="$(jq -er '.hash // error("prefetch returned no hash")' <<<"$json")"
  printf '%s\n' "$sri" | grep -Eq '^(sha256|sha512)-[A-Za-z0-9+/=]+$' \
    || fail "unexpected hash format: $sri"
  echo "$sri"
}

# Compute a fetchCargoVendor cargoHash by running the fetcher with the
# placeholder hash and parsing the mismatch report. The flake is imported by
# absolute path so the computation does not depend on the caller's cwd.
fetch_cargo_vendor_hash() { # <owner> <repo> <tag> <src-sri-hash>
  local owner="$1" repo="$2" tag="$3" src_hash="$4"
  local placeholder="sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="

  local report got
  # Import the flake's pinned nixpkgs input, NOT the repo flake itself: this
  # repo is flake-only (no default.nix), so `import (builtins.getFlake ...)`
  # coerces the flake to its source path and fails looking for default.nix.
  report="$(nix build --no-link --impure --expr "
    let
      pkgs = import (builtins.getFlake \"path:$REPO_ROOT\").inputs.nixpkgs { };
    in pkgs.rustPlatform.fetchCargoVendor {
      src = pkgs.fetchFromGitHub {
        owner = \"$owner\";
        repo = \"$repo\";
        tag = \"$tag\";
        hash = \"$src_hash\";
      };
      hash = \"$placeholder\";
    }
  " 2>&1)" || true

  # nix right-aligns the "got:" column, so the hash is separated by
  # variable whitespace (e.g. "got:    sha256-..."). Match on the label and
  # pull the first sha256 token from the matched line; sed exits 0 even on no
  # match, so this stays safe under pipefail/set -e.
  got="$(printf '%s\n' "$report" | sed -nE 's/.*got:[[:space:]]+(sha256-[A-Za-z0-9+\/=]+).*/\1/p' | head -n1)"
  if [ -z "$got" ] || [ "$got" = "$placeholder" ]; then
    # Surface the underlying nix error instead of swallowing it.
    printf '%s\n' "$report" | tail -n 20 >&2
    fail "could not parse cargoHash from mismatch report"
  fi
  echo "$got"
}

# --- versions.json ------------------------------------------------------------

# Read a value from versions.json. Errors on null, false, or missing keys;
# use `jq -r '<expr> // empty' "$VERSIONS_JSON"` directly for optional reads.
json_get() {
  jq -er "$1" "$VERSIONS_JSON"
}

# Echo "0" when versions.json already holds $2 under the given filter (e.g.
# `version_is_pinned .helium.version "$NEW"`), otherwise "1". This is the one
# compare step every update script runs before doing any network work.
version_is_pinned() { # <jq-filter> <pinned-version>
  local current
  current="$(json_get "$1" 2>/dev/null || true)"
  [ "$current" = "$2" ]
}

# Standardized "what would change" report line, e.g.
# `report_available_update helium 0.23.1.1 0.24.0.0`.
report_available_update() { # <label> <current> <available>
  printf '%s: %s -> %s (update available)\n' "$1" "$2" "$3"
}

# Atomically patch versions.json. jq options (e.g. --arg v 1) and the filter
# are forwarded in order; this helper appends the file as the final input so
# a failed jq never leaves a half-written versions.json behind.
update_versions_json() { # [jq-options...] <filter>
  local tmp
  tmp="$(mktemp "$VERSIONS_JSON.XXXXXX")"
  if jq "$@" "$VERSIONS_JSON" >"$tmp"; then
    mv -- "$tmp" "$VERSIONS_JSON"
  else
    rm -f "$tmp"
    return 1
  fi
}

# Record a one-line summary for the orchestrator's commit message, e.g.
# `record_update helium 0.23.1.1` -> "helium: 0.23.1.1".
record_update() {
  printf '%s: %s\n' "$1" "$2" >>"$UPDATE_MSG_FILE"
}

# Commit versions.json with a standardized message when called without
# --no-commit. Prints "No changes to commit." and exits 0 when there is
# nothing staged; never pushes (the orchestrator owns remote state).
commit_versions_bump() { # <message>
  git add "$VERSIONS_JSON"
  if git diff --cached --quiet; then
    echo "No changes to commit."
    return 0
  fi
  git commit -m "$1"
  echo "Changes committed."
}
