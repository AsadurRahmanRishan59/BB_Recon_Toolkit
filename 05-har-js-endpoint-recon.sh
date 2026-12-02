#!/usr/bin/env bash
# =====================================================================
# Authorized bug bounty testing only.
# Only run against a target that is in scope for a program you joined.
# =====================================================================
#
# 05-har-js-endpoint-recon.sh - extract JS files, endpoints, candidate
# secrets, and gf pattern matches from HAR captures merged with an
# asset's archive URLs.  Group C.  Script id: 05.
#
# Session model (decided): ONE run per target root, accumulating HARs.
# --har is repeatable; every file in har/ is processed on each run. To
# add a capture, pass it with --har and rerun --force; earlier captures
# are reprocessed, not lost.
#
# Every JS/map fetch goes through reconlib's scope-checked, rate-limited,
# header-attached fetch_url().
#
# Phases: parse_har -> merge_sources -> fetch_js -> beautify ->
#         check_maps -> extract_endpoints -> extract_secrets ->
#         gf_filter -> notes_template -> summary
# =====================================================================

set -uo pipefail

VERSION="2.0.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./reconlib.sh
. "$SCRIPT_DIR/reconlib.sh"

SCRIPT_ID="05"

TARGET_LABEL=""
declare -a HAR_INPUTS=()      # --har (repeatable)
ARCHIVE_JS_FILE=""
ARCHIVE_OTHER_FILE=""
FROM_DIR=""
EXACT_SCOPE_FILE=""
RATE=5
NO_MAPS=0
OUT_DIR=""

# if_out_filtered noise: asset exts, data: URIs, MIME strings, w3.org, localhost
NOISE_EXT_RE='\.(png|jpe?g|gif|svg|ico|css|woff2?|ttf|eot|map)(\?|#|$)'

PHASES=(parse_har merge_sources fetch_js beautify check_maps extract_endpoints extract_secrets gf_filter notes_template summary)
GF_PATTERNS=(idor ssrf sqli xss redirect lfi rce ssti)

HARD_FAIL=0

usage() {
  cat <<'EOF'
Usage: 05-har-js-endpoint-recon.sh [options] -t <target_label>

  Authorized bug bounty testing only. One target root, accumulating HARs.

Required:
  -t <label>               names the asset and the default -o (slug(label)).
                            Used as a regex root only if it is a valid
                            hostname; otherwise pass --exact-scope (or have
                            a scope_exact.txt in the target root), else exit 2.

Input (at least one of --har / an archive source required):
  --har <file>              HAR file (repeatable; copied into har/ chmod 600)
  --from <dir>              target root from earlier scripts; reads
                            urls/js_urls.txt and urls/other_urls.txt.
                            Mutually exclusive with the --archive-* pair.
  --archive-js-urls <file>  04's js_urls.txt for this target
  --archive-other-urls <f>  04's other_urls.txt for this target

Scope / headers / rate:
  --exact-scope <file>      exact-match scope file
  -x <pattern>              exclude pattern, repeatable
  -H "Name: value"          custom header, repeatable
  -H1 <username> / -HBB <username>   research-header shortcuts
  --no-headers              suppress all headers
  --rate <N>                requests/sec for JS/map downloads (default 5)

Other:
  --no-maps                 skip source-map discovery
  --force                   ignore resume markers (never affects notes.md)
  --only <phase>            one phase (see header for names)
  -o <dir>                  target root (default ./recon_target/<slug>;
                            with --from, defaults to the --from dir)
  -q, -h/--help
EOF
}

parse_args() {
  local a
  while [ $# -gt 0 ]; do
    a="$1"
    case "$a" in
      -t) [ $# -ge 2 ] || { echo "-t requires a label" >&2; exit 2; }; TARGET_LABEL="$2"; shift 2 ;;
      --har) [ $# -ge 2 ] || { echo "--har requires a file" >&2; exit 2; }; HAR_INPUTS+=("$2"); shift 2 ;;
      --from) [ $# -ge 2 ] || { echo "--from requires a dir" >&2; exit 2; }; FROM_DIR="$2"; shift 2 ;;
      --archive-js-urls) [ $# -ge 2 ] || { echo "--archive-js-urls requires a file" >&2; exit 2; }; ARCHIVE_JS_FILE="$2"; shift 2 ;;
      --archive-other-urls) [ $# -ge 2 ] || { echo "--archive-other-urls requires a file" >&2; exit 2; }; ARCHIVE_OTHER_FILE="$2"; shift 2 ;;
      --exact-scope) [ $# -ge 2 ] || { echo "--exact-scope requires a file" >&2; exit 2; }; EXACT_SCOPE_FILE="$2"; shift 2 ;;
      -x|--exclude) [ $# -ge 2 ] || { echo "option $a requires an argument" >&2; exit 2; }; EXCLUDE_PATTERNS+=("$2"); shift 2 ;;
      -H) [ $# -ge 2 ] || { echo "-H requires a value" >&2; exit 2; }; add_raw_header "$2" || exit 2; shift 2 ;;
      -H1) [ $# -ge 2 ] || { echo "-H1 requires a username" >&2; exit 2; }; add_h1_header "$2" || exit 2; shift 2 ;;
      -HBB) [ $# -ge 2 ] || { echo "-HBB requires a username" >&2; exit 2; }; add_hbb_header "$2" || exit 2; shift 2 ;;
      --no-headers) NO_HEADERS=1; shift ;;
      --rate) [ $# -ge 2 ] || { echo "--rate requires a number" >&2; exit 2; }; RATE="$2"; shift 2 ;;
      --no-maps) NO_MAPS=1; shift ;;
      --force) FORCE=1; shift ;;
      --only) [ $# -ge 2 ] || { echo "--only requires a phase" >&2; exit 2; }; ONLY="$2"; shift 2 ;;
      -o) [ $# -ge 2 ] || { echo "-o requires a dir" >&2; exit 2; }; OUT_DIR="$2"; shift 2 ;;
      -q) QUIET=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) echo "unexpected argument: $a" >&2; usage >&2; exit 2 ;;
    esac
  done

  [ -n "$TARGET_LABEL" ] || { echo "missing required -t <target_label>" >&2; usage >&2; exit 2; }

  # --from is mutually exclusive with the explicit archive pair.
  if [ -n "$FROM_DIR" ] && { [ -n "$ARCHIVE_JS_FILE" ] || [ -n "$ARCHIVE_OTHER_FILE" ]; }; then
    echo "use either --from OR --archive-js-urls/--archive-other-urls, not both" >&2
    exit 2
  fi
  if [ -n "$FROM_DIR" ] && [ ! -d "$FROM_DIR" ]; then
    echo "--from is not a directory: $FROM_DIR" >&2; exit 2
  fi

  if [ "${#HAR_INPUTS[@]}" -eq 0 ] && [ -z "$FROM_DIR" ] && [ -z "$ARCHIVE_JS_FILE" ] && [ -z "$ARCHIVE_OTHER_FILE" ]; then
    echo "need at least one input source: --har and/or an archive source (--from or --archive-*)" >&2
    exit 2
  fi

  if [ -n "$ONLY" ]; then
    case "$ONLY" in
      parse_har|merge_sources|fetch_js|beautify|check_maps|extract_endpoints|extract_secrets|gf_filter|notes_template|summary) ;;
      *) echo "invalid --only phase '$ONLY'" >&2; exit 2 ;;
    esac
  fi
}

set_paths() {
  if [ -z "$OUT_DIR" ]; then
    if [ -n "$FROM_DIR" ]; then OUT_DIR="$FROM_DIR"; else OUT_DIR="./recon_target/$(slug "$TARGET_LABEL")"; fi
  fi
  case "$OUT_DIR" in /*) ;; *) OUT_DIR="$PWD/${OUT_DIR#./}" ;; esac
  OUT_DIR="${OUT_DIR%/}"
  ROOT="$OUT_DIR"
  HAR_DIR="$ROOT/har"
  JS_DIR="$ROOT/js"
  FILES_DIR="$JS_DIR/files"
  EP_DIR="$ROOT/endpoints"
  SEC_DIR="$ROOT/secrets"
  GF_DIR="$ROOT/gf"
  LOG_DIR="$ROOT/logs"
  SUM_DIR="$ROOT/summaries"
  NOTES="$ROOT/notes.md"
  SUMMARY="$SUM_DIR/05.summary.txt"

  JS_URLS="$JS_DIR/urls.txt"               # plain JS URLs (HAR ∪ archive)
  URL_MAP="$JS_DIR/url_map.txt"            # <hash12>\t<url>
  URL_POOL="$EP_DIR/url_pool.txt"          # HAR URLs ∪ archive js+other
  HAR_REQUESTS="$EP_DIR/har_requests.txt"  # RF: METHOD url [p1, p2]
  IF_OUT="$EP_DIR/if_out.txt"
  IF_OUT_FILTERED="$EP_DIR/if_out_filtered.txt"
  SF_OUT="$SEC_DIR/sf_out.txt"

  # internal working files (not in the registry)
  HAR_JS_URLS="$ROOT/.har_js_urls.tmp"
  HAR_ALL_URLS="$ROOT/.har_all_urls.tmp"
}

hash12() { printf '%s' "$1" | sha1sum | cut -c1-12; }

# Resolve archive js/other inputs from --from or the explicit pair.
resolve_archive_inputs() {
  AR_JS=""; AR_OTHER=""
  if [ -n "$FROM_DIR" ]; then
    [ -s "$FROM_DIR/urls/js_urls.txt" ] && AR_JS="$FROM_DIR/urls/js_urls.txt"
    [ -s "$FROM_DIR/urls/other_urls.txt" ] && AR_OTHER="$FROM_DIR/urls/other_urls.txt"
    if [ -z "$AR_JS" ] && [ -z "$AR_OTHER" ]; then
      warn "--from $FROM_DIR has no urls/js_urls.txt or urls/other_urls.txt; proceeding HAR-only"
    fi
  else
    [ -n "$ARCHIVE_JS_FILE" ] && [ -r "$ARCHIVE_JS_FILE" ] && AR_JS="$ARCHIVE_JS_FILE"
    [ -n "$ARCHIVE_OTHER_FILE" ] && [ -r "$ARCHIVE_OTHER_FILE" ] && AR_OTHER="$ARCHIVE_OTHER_FILE"
  fi
}

# ---------------------------------------------------------------------
# Wrappers (§5.0.10)
# ---------------------------------------------------------------------
run_linkfinder() { # <beautified_js_file> -> one endpoint per line, exit 0
  local f="$1" bin=""
  if have linkfinder.py; then bin="linkfinder.py"; elif have linkfinder; then bin="linkfinder"; else return 0; fi
  "$bin" -i "$f" -o cli 2>>"$LOG_FILE" || true
}

run_secretfinder() { # <beautified_js_file> -> tool's "name -> value" lines
  local f="$1" bin=""
  if have secretfinder.py; then bin="secretfinder.py"; elif have secretfinder; then bin="secretfinder"; else return 0; fi
  "$bin" -i "$f" -o cli 2>>"$LOG_FILE" | grep -v "No result" || true
}

# ---------------------------------------------------------------------
# Preflight
# ---------------------------------------------------------------------
preflight() {
  MISSING_TOOLS=()
  local blocked=0
  if selected parse_har && [ "${#HAR_INPUTS[@]}" -gt 0 ]; then
    need_tools core jq || blocked=1
  fi
  # fetch_js uses curl (reconlib) -- core, always present check:
  if selected fetch_js; then need_tools core curl || blocked=1; fi
  # beautify/extract/* are best-effort (warn+skip), not blocking.
  local m
  for m in ${MISSING_TOOLS[@]+"${MISSING_TOOLS[@]}"}; do warn "preflight: $m"; done
  [ "$blocked" -eq 1 ] && die 2 "preflight: a core tool is missing (see warnings); not installing anything"
}

# ---------------------------------------------------------------------
# Phase 1: parse_har -> har_requests.txt (RF) + HAR url sets
# ---------------------------------------------------------------------
phase_parse_har() {
  selected parse_har || return 0
  log "# ---- Phase 1: Parse HAR ----"
  : > "$HAR_JS_URLS"; : > "$HAR_ALL_URLS"
  if [ "${#HAR_INPUTS[@]}" -eq 0 ] && [ -z "$(find "$HAR_DIR" -maxdepth 1 -name '*.har' 2>/dev/null)" ]; then
    log "[=] no HAR input, skipping HAR parsing"
    : > "$HAR_REQUESTS"
    return 0
  fi
  if ! have jq; then
    warn "jq not installed; cannot parse HAR -> apt install jq (continuing with archive sources only)"
    : > "$HAR_REQUESTS"
    return 0
  fi
  if resume_ok parse_har "$HAR_REQUESTS"; then return 0; fi
  begin_phase parse_har
  mkdir -p "$HAR_DIR" "$EP_DIR"

  # Copy each new --har into har/ (chmod 600 -- contains cookies/tokens).
  local hf base
  for hf in ${HAR_INPUTS[@]+"${HAR_INPUTS[@]}"}; do
    [ -r "$hf" ] || { warn "HAR not readable: $hf"; continue; }
    base=$(basename "$hf")
    if [ "$(cd "$(dirname "$hf")" && pwd)/$base" != "$HAR_DIR/$base" ]; then
      cp -f "$hf" "$HAR_DIR/$base" 2>>"$LOG_FILE" || warn "could not copy $hf into $HAR_DIR"
    fi
    chmod 600 "$HAR_DIR/$base" 2>/dev/null || true
  done

  local tmp_rf tmp_all tmp_js f
  tmp_rf=$(mktemp); tmp_all=$(mktemp); tmp_js=$(mktemp)
  for f in "$HAR_DIR"/*.har; do
    [ -e "$f" ] || continue
    # RF lines: METHOD url [p1, p2]; params = query + form + top-level JSON body keys
    jq -r '
      .log.entries[]? | .request as $r
      | ($r.method // "GET") as $m
      | ($r.url // empty) as $u
      | select($u != "")
      | ( [ $r.queryString[]?.name ]
          + [ $r.postData.params[]?.name ]
          + ( ($r.postData.text // "")
              | if (type=="string" and (startswith("{"))) then (try (fromjson | keys) catch []) else [] end ) ) as $pn
      | ( $pn | map(select(. != null and . != "")) | unique ) as $p
      | if ($p|length)>0 then "\($m) \($u) [\($p|join(", "))]" else "\($m) \($u)" end
    ' "$f" 2>>"$LOG_FILE" >> "$tmp_rf" || true
    # all request URLs
    jq -r '.log.entries[]?.request.url // empty' "$f" 2>>"$LOG_FILE" >> "$tmp_all" || true
    # JS URLs: response mimeType ~ javascript, or path ends .js/.mjs
    jq -r '.log.entries[]? | select((.response.content.mimeType? // "" | test("javascript";"i")) or (.request.url // "" | test("\\.(js|mjs)(\\?|$)";"i"))) | .request.url // empty' "$f" 2>>"$LOG_FILE" >> "$tmp_js" || true
  done

  # scope-filter RF by the URL (2nd field)
  : > "$HAR_REQUESTS"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    local u h
    u=$(printf '%s' "$line" | awk '{print $2}')
    h=$(printf '%s' "$u" | url_to_host)
    host_in_scope "$h" && printf '%s\n' "$line"
  done < "$tmp_rf" | usort > "$HAR_REQUESTS"

  tr -d '\r' < "$tmp_all" | grep -Ev '^(#|$)' | url_scope_filter | usort > "$HAR_ALL_URLS"
  tr -d '\r' < "$tmp_js"  | grep -Ev '^(#|$)' | url_scope_filter | usort > "$HAR_JS_URLS"
  rm -f "$tmp_rf" "$tmp_all" "$tmp_js"

  log "HAR: $(count_lines "$HAR_REQUESTS") in-scope requests, $(count_lines "$HAR_JS_URLS") JS URLs, $(count_lines "$HAR_ALL_URLS") total URLs"
  mark_done parse_har
}

# ---------------------------------------------------------------------
# Phase 2: merge_sources -> js/urls.txt + endpoints/url_pool.txt
# ---------------------------------------------------------------------
phase_merge_sources() {
  selected merge_sources || return 0
  log "# ---- Phase 2: Merge HAR + archive sources ----"
  if resume_ok merge_sources "$JS_URLS"; then return 0; fi
  begin_phase merge_sources
  mkdir -p "$JS_DIR" "$EP_DIR"
  resolve_archive_inputs

  # js/urls.txt = HAR JS URLs ∪ archive JS URLs (scope-filtered, unique)
  { cat "$HAR_JS_URLS" 2>/dev/null
    [ -n "$AR_JS" ] && url_scope_filter < "$AR_JS"
  } | grep -Ev '^$' | usort > "$JS_URLS"

  # endpoints/url_pool.txt = HAR URLs ∪ archive JS and other URLs (scope-filtered)
  { cat "$HAR_ALL_URLS" 2>/dev/null
    [ -n "$AR_JS" ] && url_scope_filter < "$AR_JS"
    [ -n "$AR_OTHER" ] && url_scope_filter < "$AR_OTHER"
  } | grep -Ev '^$' | usort > "$URL_POOL"

  log "merged: $(count_lines "$JS_URLS") JS URLs, $(count_lines "$URL_POOL") URLs in url_pool"
  mark_done merge_sources
}

# ---------------------------------------------------------------------
# Phase 3: fetch_js
# ---------------------------------------------------------------------
phase_fetch_js() {
  selected fetch_js || return 0
  log "# ---- Phase 3: Fetch JS files (sends requests to $TARGET_LABEL; rate=${RATE}/s) ----"
  if [ ! -s "$JS_URLS" ]; then warn "skipping fetch_js: $JS_URLS is empty or missing"; return 0; fi
  require_headers_or_warn
  if resume_ok fetch_js "$URL_MAP"; then return 0; fi
  begin_phase fetch_js
  mkdir -p "$FILES_DIR"
  HEADERS_ALLOWED=1

  : > "$URL_MAP"
  local url h attempted=0 ok=0
  while IFS= read -r url; do
    [ -n "$url" ] || continue
    h=$(hash12 "$url")
    printf '%s\t%s\n' "$h" "$url" >> "$URL_MAP"
    if [ -s "$FILES_DIR/${h}.js.src" ] && [ "$FORCE" -ne 1 ]; then ok=$((ok+1)); continue; fi
    attempted=$((attempted+1))
    if fetch_url "$url" "$FILES_DIR/${h}.js.src" "$RATE" 15; then
      # enforce 5MB cap
      if [ "$(wc -c < "$FILES_DIR/${h}.js.src" 2>/dev/null || echo 0)" -gt 5242880 ]; then
        warn "JS over 5MB cap, truncating marker: $url"; head -c 5242880 "$FILES_DIR/${h}.js.src" > "$FILES_DIR/${h}.js.src.cap" && mv "$FILES_DIR/${h}.js.src.cap" "$FILES_DIR/${h}.js.src"
      fi
      ok=$((ok+1))
    fi
  done < "$JS_URLS"

  local n; n=$(find "$FILES_DIR" -maxdepth 1 -name '*.js.src' -size +0c 2>/dev/null | wc -l | tr -d ' ')
  log "fetch_js: $n JS files on disk"
  if [ "$attempted" -gt 0 ] && [ "$ok" -eq 0 ]; then warn "every JS fetch failed -> fetch_js hard-fails"; HARD_FAIL=1; fi
  [ "$n" -gt 0 ] && mark_done fetch_js
}

# ---------------------------------------------------------------------
# Phase 4: beautify
# ---------------------------------------------------------------------
phase_beautify() {
  selected beautify || return 0
  log "# ---- Phase 4: Beautify ----"
  if ! have js-beautify; then warn "js-beautify not installed; skipping -> npm install -g js-beautify"; return 0; fi
  if resume_ok beautify "$FILES_DIR"; then return 0; fi
  begin_phase beautify
  local f base n=0
  for f in "$FILES_DIR"/*.js.src; do
    [ -e "$f" ] || continue
    base="${f%.src}"
    js-beautify "$f" > "$base" 2>>"$LOG_FILE" || { warn "beautify failed: $f"; cp -f "$f" "$base"; }
    n=$((n+1))
  done
  log "beautify: $n files"
  [ "$n" -gt 0 ] && mark_done beautify
}

# ---------------------------------------------------------------------
# Phase 5: check_maps (reads sourceMappingURL, resolves, scope-checks, fetches)
# ---------------------------------------------------------------------
phase_check_maps() {
  selected check_maps || return 0
  if [ "$NO_MAPS" -eq 1 ]; then log "[=] skipped: source maps (--no-maps)"; return 0; fi
  log "# ---- Phase 5: Check source maps (sends requests to $TARGET_LABEL; rate=${RATE}/s) ----"
  if [ ! -s "$URL_MAP" ]; then warn "skipping check_maps: $URL_MAP is empty or missing"; return 0; fi
  if resume_ok check_maps "$FILES_DIR"; then return 0; fi
  begin_phase check_maps
  HEADERS_ALLOWED=1

  local h url out n=0 smu map_url origin base
  while IFS=$'\t' read -r h url; do
    [ -n "$url" ] || continue
    local src="$FILES_DIR/${h}.js.src"
    [ -s "$src" ] || continue
    out="$FILES_DIR/${h}.js.map"
    [ -s "$out" ] && [ "$FORCE" -ne 1 ] && continue
    # read the last sourceMappingURL= comment
    smu=$(grep -oE 'sourceMappingURL=[^[:space:]"'"'"']+' "$src" 2>/dev/null | tail -1 | sed -E 's/^sourceMappingURL=//')
    if [ -z "$smu" ]; then smu="$(basename "$url").map"; fi   # fallback guess
    case "$smu" in
      data:*) continue ;;                                     # inline map, nothing to fetch
      http://*|https://*) map_url="$smu" ;;
      //*) map_url="https:${smu}" ;;
      /*) origin=$(printf '%s' "$url" | sed -E 's#^([A-Za-z]+://[^/]+).*#\1#'); map_url="${origin}${smu}" ;;
      *) base=$(printf '%s' "$url" | sed -E 's#[^/]*$##'); map_url="${base}${smu}" ;;
    esac
    if fetch_url "$map_url" "$out" "$RATE" 10; then
      if have jq && jq -e . "$out" >/dev/null 2>&1; then n=$((n+1)); else rm -f "$out"; fi
    fi
  done < "$URL_MAP"

  log "check_maps: $n source maps found"
  mark_done check_maps
}

# ---------------------------------------------------------------------
# Phase 6: extract_endpoints (LinkFinder; relative resolved against JS origin)
# ---------------------------------------------------------------------
phase_extract_endpoints() {
  selected extract_endpoints || return 0
  log "# ---- Phase 6: Extract endpoints (LinkFinder) ----"
  if ! have linkfinder.py && ! have linkfinder; then
    warn "LinkFinder not installed; skipping -> https://github.com/GerbenJavado/LinkFinder"
    : > "$IF_OUT"; : > "$IF_OUT_FILTERED"
    return 0
  fi
  if resume_ok extract_endpoints "$IF_OUT"; then return 0; fi
  begin_phase extract_endpoints
  mkdir -p "$EP_DIR"

  : > "$IF_OUT"
  local f h url origin ep tmp
  for f in "$FILES_DIR"/*.js; do
    [ -e "$f" ] || continue
    case "$f" in *.js.src) continue ;; esac
    h=$(basename "$f"); h="${h%.js}"
    url=$(awk -F'\t' -v k="$h" '$1==k{print $2; exit}' "$URL_MAP" 2>/dev/null)
    origin=""
    [ -n "$url" ] && origin=$(printf '%s' "$url" | sed -E 's#^([A-Za-z]+://[^/]+).*#\1#')
    tmp=$(mktemp)
    run_linkfinder "$f" > "$tmp"
    while IFS= read -r ep; do
      [ -n "$ep" ] || continue
      case "$ep" in
        http://*|https://*) printf '%s\n' "$ep" ;;
        //*) printf 'https:%s\n' "$ep" ;;
        /*) [ -n "$origin" ] && printf '%s%s\n' "$origin" "$ep" || printf '%s\n' "$ep" ;;
        *) [ -n "$origin" ] && printf '%s/%s\n' "$origin" "$ep" || printf '%s\n' "$ep" ;;
      esac
    done < "$tmp" >> "$IF_OUT"
    rm -f "$tmp"
  done

  # scope-filter, dedupe
  url_scope_filter < "$IF_OUT" | usort > "${IF_OUT}.s" && mv "${IF_OUT}.s" "$IF_OUT"

  # filtered: drop asset exts, data: URIs, MIME strings, w3.org, localhost
  grep -Eiv "$NOISE_EXT_RE" "$IF_OUT" 2>/dev/null \
    | grep -Eiv '^data:' \
    | grep -Eiv '^(application|text|image|audio|video|font)/' \
    | grep -Eiv 'w3\.org' \
    | grep -Eiv 'localhost' \
    | usort > "$IF_OUT_FILTERED" || cp -f "$IF_OUT" "$IF_OUT_FILTERED"

  log "endpoints: $(count_lines "$IF_OUT") raw, $(count_lines "$IF_OUT_FILTERED") after noise filter"
  [ -s "$IF_OUT" ] && mark_done extract_endpoints
}

# ---------------------------------------------------------------------
# Phase 7: extract_secrets (SecretFinder; each line prefixed <js_url>\t)
# ---------------------------------------------------------------------
phase_extract_secrets() {
  selected extract_secrets || return 0
  log "# ---- Phase 7: Extract secrets (SecretFinder) ----"
  if ! have secretfinder.py && ! have secretfinder; then
    warn "SecretFinder not installed; skipping -> https://github.com/m4ll0k/SecretFinder"
    : > "$SF_OUT"
    return 0
  fi
  if resume_ok extract_secrets "$SF_OUT"; then return 0; fi
  begin_phase extract_secrets
  mkdir -p "$SEC_DIR"

  : > "$SF_OUT"
  local f h url line tmp
  for f in "$FILES_DIR"/*.js; do
    [ -e "$f" ] || continue
    case "$f" in *.js.src) continue ;; esac
    h=$(basename "$f"); h="${h%.js}"
    url=$(awk -F'\t' -v k="$h" '$1==k{print $2; exit}' "$URL_MAP" 2>/dev/null)
    [ -n "$url" ] || url="$f"
    tmp=$(mktemp)
    run_secretfinder "$f" > "$tmp"
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      printf '%s\t%s\n' "$url" "$line" >> "$SF_OUT"
    done < "$tmp"
    rm -f "$tmp"
  done
  usort < "$SF_OUT" > "${SF_OUT}.s" && mv "${SF_OUT}.s" "$SF_OUT"

  log "secrets: $(count_lines "$SF_OUT") candidate(s) flagged for MANUAL validation (10's job)"
  [ -s "$SF_OUT" ] && mark_done extract_secrets
}

# ---------------------------------------------------------------------
# Phase 8: gf_filter over url_pool ∪ if_out_filtered
# ---------------------------------------------------------------------
phase_gf_filter() {
  selected gf_filter || return 0
  log "# ---- Phase 8: gf pattern filter ----"
  if ! have gf; then
    warn "gf not installed; skipping -> go install github.com/tomnomnom/gf@latest (+ pattern files)"
    return 0
  fi
  if resume_ok gf_filter "$GF_DIR"; then return 0; fi
  begin_phase gf_filter
  mkdir -p "$GF_DIR"

  local combined; combined=$(mktemp)
  cat "$URL_POOL" "$IF_OUT_FILTERED" 2>/dev/null | grep -Ev '^$' | usort > "$combined"

  local p out n fired=0
  for p in "${GF_PATTERNS[@]}"; do
    out="$GF_DIR/gf_${p}.txt"; rm -f "$out"
    gf "$p" < "$combined" 2>>"$LOG_FILE" | usort > "$out.tmp" 2>/dev/null || : > "$out.tmp"
    if [ -s "$out.tmp" ]; then
      mv "$out.tmp" "$out"; n=$(count_lines "$out"); fired=$((fired+1)); log "  gf_${p}.txt: $n hit(s)"
    else rm -f "$out.tmp"; fi
  done
  rm -f "$combined"
  log "gf_filter: $fired of ${#GF_PATTERNS[@]} buckets had hits (empty buckets not created)"
  mark_done gf_filter
}

# ---------------------------------------------------------------------
# Phase 9: notes_template (created once, never overwritten)
# ---------------------------------------------------------------------
phase_notes_template() {
  selected notes_template || return 0
  log "# ---- Phase 9: Notes template ----"
  if [ -s "$NOTES" ]; then
    log "[=] notes.md already exists, leaving it untouched (never overwritten, even with --force)"
    return 0
  fi
  cat > "$NOTES" <<EOF_NOTES
# Recon notes -- ${TARGET_LABEL}
Generated: $(date '+%Y-%m-%d %H:%M:%S')

## Target
- Label: ${TARGET_LABEL}
- Scope mode: ${SCOPE_MODE}
- Rate limit: ${RATE} req/s
- Research header(s): ${#CUSTOM_HEADERS[@]} configured (redacted in logs)

## Scope

## Interesting endpoints
<!-- Copy for every interesting endpoint; fill every field. -->
### Endpoint:
- Feature:
- Object reference:
- User-controlled input:
- Possible test:
- Impact if broken:
- Priority:

## Auth flows

## Hypotheses

## Findings

## Dead ends
EOF_NOTES
  log "notes.md created at $NOTES"
}

# ---------------------------------------------------------------------
# Phase 10: summary
# ---------------------------------------------------------------------
phase_summary() {
  selected summary || return 0
  log "# ---- Phase 10: Summary ----"
  mkdir -p "$SUM_DIR"
  local n_req n_js n_pool n_files n_beaut n_maps n_if n_iff n_sf fired
  n_req=$(count_lines "$HAR_REQUESTS")
  n_js=$(count_lines "$JS_URLS")
  n_pool=$(count_lines "$URL_POOL")
  n_files=$(find "$FILES_DIR" -maxdepth 1 -name '*.js.src' 2>/dev/null | wc -l | tr -d ' ')
  n_beaut=$(find "$FILES_DIR" -maxdepth 1 -name '*.js' ! -name '*.js.src' 2>/dev/null | wc -l | tr -d ' ')
  n_maps=$(find "$FILES_DIR" -maxdepth 1 -name '*.js.map' 2>/dev/null | wc -l | tr -d ' ')
  n_if=$(count_lines "$IF_OUT")
  n_iff=$(count_lines "$IF_OUT_FILTERED")
  n_sf=$(count_lines "$SF_OUT")
  fired=$(find "$GF_DIR" -maxdepth 1 -name 'gf_*.txt' 2>/dev/null | xargs -r -n1 basename | paste -sd, -)
  [ -z "$fired" ] && fired="none"
  {
    printf '%-24s%s\n' "Target label:"        "$TARGET_LABEL"
    printf '%-24s%s\n' "HAR requests (RF):"   "$n_req"
    printf '%-24s%s\n' "JS URLs (merged):"    "$n_js"
    printf '%-24s%s\n' "url_pool URLs:"       "$n_pool"
    printf '%-24s%s\n' "JS files fetched:"    "$n_files"
    printf '%-24s%s\n' "JS files beautified:" "$n_beaut"
    printf '%-24s%s\n' "Source maps:"         "$n_maps"
    printf '%-24s%s\n' "Endpoints (raw):"     "$n_if"
    printf '%-24s%s\n' "Endpoints (filtered):" "$n_iff"
    printf '%-24s%s\n' "Secrets flagged:"     "$n_sf"
    printf '%-24s%s\n' "gf buckets fired:"    "$fired"
    printf '%-24s%s\n' "Target root:"         "$ROOT"
  } > "$SUMMARY"
  while IFS= read -r line; do log "$line"; done < "$SUMMARY"
}

# ---------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------
main() {
  parse_args "$@"
  init_colors
  set_paths

  # Unverified-candidates guard on any explicit scope file.
  if [ -n "$EXACT_SCOPE_FILE" ]; then
    local dir; dir=$(dirname "$EXACT_SCOPE_FILE")
    if [ -f "$dir/unverified_candidates.txt" ] && [ "$(basename "$EXACT_SCOPE_FILE")" != "verified_candidates.txt" ]; then
      die 2 "unverified-candidates guard: only verified_candidates.txt may be used from a 01 output dir"
    fi
  fi

  # Scope resolution (§5.0.3): exact-scope, else scope_exact.txt, else -t as root.
  if [ -n "$EXACT_SCOPE_FILE" ]; then
    scope_setup_exact "$EXACT_SCOPE_FILE" || die 2 "could not load scope file"
  elif [ -s "$ROOT/scope_exact.txt" ]; then
    scope_setup_exact "$ROOT/scope_exact.txt" || die 2 "could not load $ROOT/scope_exact.txt"
  elif is_hostname "$TARGET_LABEL"; then
    scope_setup_regex "$TARGET_LABEL"
  else
    die 2 "cannot determine scope: -t '$TARGET_LABEL' is not a valid hostname; pass --exact-scope or place a scope_exact.txt in $ROOT"
  fi

  mkdir -p "$ROOT" "$HAR_DIR" "$JS_DIR" "$FILES_DIR" "$EP_DIR" "$SEC_DIR" "$GF_DIR" "$LOG_DIR" "$SUM_DIR" \
    || die 2 "cannot create output dirs under $ROOT"
  LOG_FILE="$LOG_DIR/05.run.log"
  : >> "$LOG_FILE"; LOG_READY=1
  printf '\n===== 05-har-js-endpoint-recon.sh %s run started %s =====\n' "$VERSION" "$(date '+%Y-%m-%d %H:%M:%S')" >> "$LOG_FILE"
  local l; for l in ${PRELOG[@]+"${PRELOG[@]}"}; do printf '%s\n' "$l" >> "$LOG_FILE"; done

  build_headers

  log "Target: $TARGET_LABEL | Scope: ${SCOPE_MODE} | Rate: ${RATE}/s | HARs: ${#HAR_INPUTS[@]} | from: $([ -n "$FROM_DIR" ] && echo "$FROM_DIR" || echo none) | root: $ROOT"
  if [ "${#EXCLUDE_PATTERNS[@]}" -gt 0 ]; then log "excluding (${#EXCLUDE_PATTERNS[@]}): ${EXCLUDE_PATTERNS[*]}"; fi

  preflight

  phase_parse_har
  phase_merge_sources
  phase_fetch_js
  phase_beautify
  phase_check_maps
  phase_extract_endpoints
  phase_extract_secrets
  phase_gf_filter
  phase_notes_template
  local ONLY_SAVE="$ONLY"; ONLY=""
  phase_summary
  ONLY="$ONLY_SAVE"

  rm -f "$HAR_JS_URLS" "$HAR_ALL_URLS" 2>/dev/null
  [ "$HARD_FAIL" -eq 1 ] && exit 1
  exit 0
}

main "$@"
exit 0
