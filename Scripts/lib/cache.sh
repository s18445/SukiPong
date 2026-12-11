#!/usr/bin/env bash
# Shared helpers for the local SukiPong source cache.
#
# Sourced by build.sh and by the Scripts/add_*.sh helpers. Nothing in this
# file touches the network or the filesystem until one of the functions is
# called.

is_true() {
  case "${1,,}" in
    1|true|yes|on) return 0 ;;
    *) return 1 ;;
  esac
}

log() {
  printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*" >&2
}

warn() {
  log "WARNING: $*"
}

die() {
  log "ERROR: $*"
  exit 1
}

sha_short() {
  printf '%s' "${1:0:12}"
}

# repo_cache_slug <url>
#
# Prints a filesystem-safe suffix derived from a repository URL. Forks and
# mirrors often share a basename, so a short hash of the full URL is appended
# to keep their caches in separate directories.
repo_cache_slug() {
  local url=$1 name hash
  name="${url%/}"
  name="${name%.git}"
  name="${name##*/}"
  name="${name##*:}"
  name="${name,,}"
  name=$(printf '%s' "$name" \
    | sed -e 's/[^a-z0-9._-]/-/g' -e 's/--*/-/g' -e 's/^[-._]*//' -e 's/[-._]*$//')
  [ -n "$name" ] || name=repo
  hash=$(printf '%s' "$url" | sha256sum | awk '{ print substr($1, 1, 8) }')
  printf '%s-%s\n' "$name" "$hash"
}

cache_init() {
  : "${CACHE_DIR:?CACHE_DIR is not set}"
  mkdir -p "$CACHE_DIR"/{repos,processed,patches,staging,bin,out}
  STATE_FILE="$CACHE_DIR/state.tsv"
  export CACHE_DIR STATE_FILE
  touch "$STATE_FILE"
}

state_get() {
  local key=$1
  [ -f "${STATE_FILE:-}" ] || return 1
  awk -F '\t' -v k="$key" '
    $1 == k { print $4; found = 1; exit }
    END { exit(found ? 0 : 1) }
  ' "$STATE_FILE"
}

state_set() {
  local key=$1 url=$2 ref=$3 sha=$4 tmp
  [ -n "${STATE_FILE:-}" ] || return 1
  tmp="${STATE_FILE}.tmp.$$"
  if [ -f "$STATE_FILE" ]; then
    awk -F '\t' -v k="$key" '$1 != k' "$STATE_FILE" > "$tmp"
  else
    : > "$tmp"
  fi
  printf '%s\t%s\t%s\t%s\n' "$key" "$url" "$ref" "$sha" >> "$tmp"
  mv "$tmp" "$STATE_FILE"
}

# True when tracked files in $1 differ from HEAD (index or working tree).
checkout_dirty() {
  local dir=$1
  git -C "$dir" diff --quiet --exit-code 2>/dev/null || return 0
  git -C "$dir" diff --cached --quiet --exit-code 2>/dev/null || return 0
  return 1
}

# Discard local modifications to tracked files in a cached checkout, restoring
# the pristine tree for $2. The cache is owned by this script: a checkout whose
# HEAD matches the resolved commit must contain that commit's files, otherwise
# a stale hand edit in .cache/repos/<name> silently overrides upstream (and a
# later incremental fetch would discard it anyway via reset --hard).
reset_cached_checkout() {
  local dir=$1 sha=$2
  if checkout_dirty "$dir"; then
    # The kernel tree is the integration target and is dirty after every
    # build by design (build.sh resets it before integrating); only warn
    # about hand-edited source caches such as susfs.
    case "$(basename "$dir")" in
      kernel|kernel-*) ;;
      *) warn "$(basename "$dir"): cached checkout has local modifications; resetting tracked files to ${sha:0:12}" ;;
    esac
  fi
  git -C "$dir" reset -q --hard "$sha" 2>/dev/null \
    || git -C "$dir" reset -q --hard HEAD
}

# Resolve a branch, tag, or full commit to a commit SHA. Prints nothing and
# returns non-zero when offline or when the ref cannot be resolved. A single
# failed ls-remote must not silently turn into "use the cached commit": DNS,
# VPN and GitLab hiccups are common, so retry a few times before giving up.
resolve_remote_sha() {
  local url=$1 ref=${2:-} out peeled plain candidate attempt

  if [[ "$ref" =~ ^[0-9a-fA-F]{40}$ ]]; then
    printf '%s\n' "${ref,,}"
    return 0
  fi

  is_true "${OFFLINE:-false}" && return 1

  for attempt in 1 2 3; do
    candidate=""
    if [ -z "$ref" ]; then
      if out=$(git ls-remote --symref "$url" HEAD 2>/dev/null); then
        candidate=$(printf '%s\n' "$out" | awk '
          $2 == "HEAD" && $1 ~ /^[0-9a-f]{40}$/ { print $1; exit }
        ')
      fi
    else
      if out=$(git ls-remote "$url" \
        "$ref" \
        "${ref}^{}" \
        "refs/heads/$ref" \
        "refs/tags/$ref" \
        "refs/tags/$ref^{}" 2>/dev/null); then
        peeled=$(printf '%s\n' "$out" | awk '$2 ~ /\^\{\}$/ { print $1; exit }')
        plain=$(printf '%s\n' "$out" | awk '$2 !~ /\^\{\}$/ { print $1; exit }')
        candidate="${peeled:-$plain}"
      fi
    fi
    if [ -n "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
    [ "$attempt" -lt 3 ] && sleep 2
  done
  return 1
}

# sync_repo <cache-name> <url> <ref-or-empty> [depth] [soft-fail]
#
# Keeps one shallow clone per component under .cache/repos. It asks the remote
# for the current commit first and only fetches when that commit differs from
# what is already checked out. Prints the resolved commit on stdout. With
# soft-fail=true it returns 1 instead of dying, which lets the caller try a
# mirror.
sync_repo() {
  local name=$1 url=$2 ref=${3:-} depth=${4:-1} soft=${5:-false}
  local dir="$CACHE_DIR/repos/$name"

  [ -n "${STATE_FILE:-}" ] || cache_init
  local remote_sha local_sha new_sha

  local_sha=""
  if [ -d "$dir/.git" ]; then
    local_sha=$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)
  fi

  remote_sha=$(resolve_remote_sha "$url" "$ref" || true)

  if is_true "${CHECK_ONLY:-false}"; then
    if [ -n "$remote_sha" ] && [ "$remote_sha" != "$local_sha" ]; then
      if [ -n "$local_sha" ]; then
        log "  $name: update available $(sha_short "$local_sha") -> $(sha_short "$remote_sha")"
      else
        log "  $name: not cached (would download $(sha_short "$remote_sha"))"
      fi
    elif [ -n "$remote_sha" ]; then
      log "  $name: up to date $(sha_short "$local_sha")"
    elif [ -n "$local_sha" ]; then
      # No remote answer is not "up to date": say the status is unknown.
      log "  $name: cannot reach $url; cached $(sha_short "$local_sha") (remote status unknown)"
    else
      log "  $name: not cached (remote unavailable)"
    fi
    printf '%s\n' "${remote_sha:-$local_sha}"
    return 0
  fi

  if ! is_true "${REFRESH:-false}" && [ -n "$remote_sha" ] && [ "$remote_sha" = "$local_sha" ]; then
    log "  $name: up to date $(sha_short "$local_sha")"
    # HEAD matching upstream is not enough: the files the add_*.sh scripts
    # copy come from the working tree, so restore tracked files that were
    # edited locally in the cache instead of building from them silently.
    reset_cached_checkout "$dir" "$local_sha"
    state_set "$name" "$url" "$ref" "$local_sha"
    printf '%s\n' "$local_sha"
    return 0
  fi

  if [ -z "$remote_sha" ]; then
    if is_true "$soft"; then
      # Let the caller try a mirror before falling back to the cache. The
      # fallback wrapper owns the last-resort cached-checkout handling.
      warn "$name: cannot reach $url"
      return 1
    fi
    if [ -n "$local_sha" ]; then
      warn "$name: cannot reach $url; using cached $(sha_short "$local_sha")"
      reset_cached_checkout "$dir" "$local_sha"
      printf '%s\n' "$local_sha"
      return 0
    fi
    die "$name: not cached and remote is unavailable ($url)"
  fi

  if [ ! -d "$dir/.git" ]; then
    log "  $name: cloning $url"
    mkdir -p "$(dirname "$dir")"
    git -c init.defaultBranch=main init -q "$dir"
    git -C "$dir" remote add origin "$url"
  else
    if [ "$(git -C "$dir" remote get-url origin 2>/dev/null || true)" != "$url" ]; then
      git -C "$dir" remote set-url origin "$url"
    fi
  fi

  log "  $name: updating $(sha_short "$local_sha") -> $(sha_short "$remote_sha")"

  # Deepen only a shallow checkout. Once a component holds full history
  # (FinaSU's version code counts commits), fetch incrementally on later
  # updates instead of re-shallowing and downloading everything again.
  local -a depth_opt=(--depth="$depth")
  if [ -n "$local_sha" ] \
     && [ "$(git -C "$dir" rev-parse --is-shallow-repository 2>/dev/null || echo true)" != true ]; then
    depth_opt=()
  fi

  # Fetching the named ref is friendlier to servers than fetching a raw SHA;
  # fall back to the SHA for pinned commits.
  if ! git -C "$dir" fetch -q "${depth_opt[@]}" origin "${ref:-HEAD}" 2>/dev/null; then
    if ! git -C "$dir" fetch -q "${depth_opt[@]}" origin "$remote_sha" 2>/dev/null; then
      if is_true "$soft"; then
        warn "$name: could not fetch $url (${ref:-HEAD})"
        return 1
      fi
      die "$name: could not fetch $url (${ref:-HEAD})"
    fi
  fi

  if ! git -C "$dir" reset -q --hard "$remote_sha" 2>/dev/null; then
    git -C "$dir" reset -q --hard FETCH_HEAD
  fi

  new_sha=$(git -C "$dir" rev-parse HEAD)
  state_set "$name" "$url" "$ref" "$new_sha"
  printf '%s\n' "$new_sha"
}

# sync_repo_with_fallback <cache-name> <url> <ref> <fallback-url>
#
# Tries the primary URL first, then the fallback when the primary is
# unreachable or fails mid-transfer. Prints the resolved commit on stdout.
# Only when neither remote can be reached does it fall back to the cached
# checkout (reset to its pristine commit); previously a cached checkout made
# the primary look successful, so the mirror was never tried.
sync_repo_with_fallback() {
  local name=$1 url=$2 ref=${3:-} fallback=${4:-} sha
  local dir="$CACHE_DIR/repos/$name"

  if sha=$(sync_repo "$name" "$url" "$ref" 1 true); then
    printf '%s\n' "$sha"
    return 0
  fi

  if [ -n "$fallback" ] && [ "$fallback" != "$url" ]; then
    warn "$name: $url is unavailable; trying fallback $fallback"
    if sha=$(sync_repo "$name" "$fallback" "$ref" 1 true); then
      printf '%s\n' "$sha"
      return 0
    fi
  fi

  if [ -d "$dir/.git" ]; then
    sha=$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)
    if [ -n "$sha" ]; then
      warn "$name: cannot reach $url${fallback:+ or $fallback}; using cached $(sha_short "$sha")"
      reset_cached_checkout "$dir" "$sha"
      if ! is_true "${CHECK_ONLY:-false}"; then
        state_set "$name" "$url" "$ref" "$sha"
      fi
      printf '%s\n' "$sha"
      return 0
    fi
  fi

  if [ -n "$fallback" ] && [ "$fallback" != "$url" ]; then
    die "$name: both $url and $fallback are unavailable and no cached checkout is available"
  fi
  die "$name: $url is unavailable and no cached checkout is available"
}

# cache_file <state-key> <url> <destination> <version>
#
# Downloads a single file once per <version>. If the file is already present
# and the recorded version matches, no network request is made.
cache_file() {
  local key=$1 url=$2 dest=$3 version=$4 cached

  [ -n "${STATE_FILE:-}" ] || cache_init
  cached=$(state_get "$key" || true)

  if [ -f "$dest" ] && [ -n "$version" ] && [ "$cached" = "$version" ]; then
    log "  $key: cached"
    return 0
  fi

  if is_true "${CHECK_ONLY:-false}"; then
    log "  $key: missing or outdated (would download)"
    return 0
  fi

  if is_true "${OFFLINE:-false}"; then
    if [ -f "$dest" ]; then
      warn "$key: offline; using cached file"
      return 0
    fi
    die "$key: offline and not cached ($url)"
  fi

  log "  $key: downloading"
  mkdir -p "$(dirname "$dest")"
  # Some networks stall on curl but handle wget fine, so try both. The speed
  # limit aborts dead transfers instead of hanging the build forever.
  if ! curl -fsSL --connect-timeout 20 --retry 2 \
       --speed-limit 1024 --speed-time 30 "$url" -o "$dest.tmp"; then
    rm -f "$dest.tmp"
    if command -v wget >/dev/null 2>&1 \
       && wget -q --timeout=30 --tries=2 -O "$dest.tmp" "$url"; then
      :
    else
      rm -f "$dest.tmp"
      if [ -f "$dest" ]; then
        warn "$key: download failed; using cached file"
        return 0
      fi
      die "$key: download failed ($url)"
    fi
  fi
  mv "$dest.tmp" "$dest"
  state_set "$key" "$url" "$version" "$version"
}
