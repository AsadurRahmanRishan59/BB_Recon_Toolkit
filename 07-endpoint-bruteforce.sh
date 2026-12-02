#!/usr/bin/env bash
# =====================================================================
# Authorized bug bounty testing only.
# =====================================================================
#
# 07-endpoint-bruteforce.sh - directory, file, and API-route brute-forcing
# with ffuf. The noisiest script; always opt-in.  Group C.  Script id: 07.
# Confirms scope: yes.  Refuses to run without --confirm-noisy.
#
# Phases: dir_fuzz -> file_fuzz -> api_fuzz -> summary
# =====================================================================

set -uo pipefail

VERSION="1.0.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./reconlib.sh
. "$SCRIPT_DIR/reconlib.sh"

SCRIPT_ID="07"

RATE=20
FROM_DIR=""
OUT_DIR=""
EXACT_SCOPE_FILE=""
SCOPE_ROOT_ARG=""
CONFIRM_NOISY=0
FS_SIZE=""
declare -a EXCLUDE_PATHS=()

PHASES=(dir_fuzz file_fuzz api_fuzz summary)

SECLISTS="${SECLISTS_DIR:-/opt/SecLists}"
WL_DIR_LIST="$SECLISTS/Discovery/Web-Content/raft-large-directories.txt"
WL_FILE_LIST="$SECLISTS/Discovery/Web-Content/raft-large-files.txt"
WL_API_LIST="$SECLISTS/Discovery/Web-Content/api/api-endpoints.txt"

MC_DIR="200,201,202,203,204,301,302,307,308,401,403,405"
MC_FILE="200,201,202,203,204,301,302,307,308,401,403"
MC_API="200,201,202,203,204,301,302,307,308,401,403,405,500"

HARD_FAIL=0

usage() {
  cat <<'EOF'
Usage: 07-endpoint-bruteforce.sh --from <asset_dir> --confirm-noisy [options]

  Authorized bug bounty testing only. The noisiest script. Requires both
  --from (02's alive_urls.txt) and --confirm-noisy (except with --dry-run).

Options:
  --from <dir>            target root (required)
  -o <dir>                target root (defaults to --from)
  --confirm-noisy         required to run (not required with --dry-run)
  --exact-scope <file> / --scope-root <domain>
  -x <pattern>            exclude host (repeatable)
  --exclude-path <glob>   remove matching words from the wordlist before
                          fuzzing (glob vs /<word>; * matches across /) (repeatable)
  -fs <size>              ffuf -fs (only if given; never auto-guessed)
  -H / -H1 / -HBB / --no-headers
  --rate <N>              ffuf -rate (default 20)
  --force / --only <phase> / --dry-run / --yes / -q / -h
EOF
}

parse_args() {
  local a
  while [ $# -gt 0 ]; do
    a="$1"
    case "$a" in
      --from) [ $# -ge 2 ] || { echo "--from requires a dir" >&2; exit 2; }; FROM_DIR="$2"; shift 2 ;;
      -o) [ $# -ge 2 ] || { echo "-o requires a dir" >&2; exit 2; }; OUT_DIR="$2"; shift 2 ;;
      --confirm-noisy) CONFIRM_NOISY=1; shift ;;
      --exact-scope) [ $# -ge 2 ] || { echo "--exact-scope requires a file" >&2; exit 2; }; EXACT_SCOPE_FILE="$2"; shift 2 ;;
      --scope-root) [ $# -ge 2 ] || { echo "--scope-root requires a domain" >&2; exit 2; }; SCOPE_ROOT_ARG="$2"; shift 2 ;;
      -x|--exclude) [ $# -ge 2 ] || { echo "$a requires an argument" >&2; exit 2; }; EXCLUDE_PATTERNS+=("$2"); shift 2 ;;
      --exclude-path) [ $# -ge 2 ] || { echo "--exclude-path requires a pattern" >&2; exit 2; }; EXCLUDE_PATHS+=("$2"); shift 2 ;;
      -fs) [ $# -ge 2 ] || { echo "-fs requires a size" >&2; exit 2; }; FS_SIZE="$2"; shift 2 ;;
      -H) [ $# -ge 2 ] || { echo "-H requires a value" >&2; exit 2; }; add_raw_header "$2" || exit 2; shift 2 ;;
      -H1) [ $# -ge 2 ] || { echo "-H1 requires a username" >&2; exit 2; }; add_h1_header "$2" || exit 2; shift 2 ;;
      -HBB) [ $# -ge 2 ] || { echo "-HBB requires a username" >&2; exit 2; }; add_hbb_header "$2" || exit 2; shift 2 ;;
      --no-headers) NO_HEADERS=1; shift ;;
      --rate) [ $# -ge 2 ] || { echo "--rate requires a number" >&2; exit 2; }; RATE="$2"; shift 2 ;;
      --force) FORCE=1; shift ;;
      --only) [ $# -ge 2 ] || { echo "--only requires a phase" >&2; exit 2; }; ONLY="$2"; shift 2 ;;
      --dry-run) DRY_RUN=1; shift ;;
      --yes) YES=1; shift ;;
      -q) QUIET=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) echo "unexpected argument: $a" >&2; usage >&2; exit 2 ;;
    esac
  done
  [ -n "$FROM_DIR" ] || { echo "--from is required" >&2; usage >&2; exit 2; }
  [ -d "$FROM_DIR" ] || die 2 "--from is not a directory: $FROM_DIR"
  # --confirm-noisy required unless --dry-run
  if [ "$CONFIRM_NOISY" -ne 1 ] && [ "$DRY_RUN" -ne 1 ]; then
    die 2 "07 refuses to run without --confirm-noisy (the noisiest script)"
  fi
  if [ -n "$ONLY" ]; then
    case "$ONLY" in dir_fuzz|file_fuzz|api_fuzz|summary) ;;
      *) echo "invalid --only phase '$ONLY'" >&2; exit 2 ;; esac
  fi
}

set_paths() {
  [ -n "$OUT_DIR" ] || OUT_DIR="$FROM_DIR"
  case "$OUT_DIR" in /*) ;; *) OUT_DIR="$PWD/${OUT_DIR#./}" ;; esac
  OUT_DIR="${OUT_DIR%/}"
  ROOT="$OUT_DIR"
  ALIVE_IN="$FROM_DIR/subdomains/alive_urls.txt"
  FFUF_DIR="$ROOT/enumeration/ffuf"
  RAW_DIR="$FFUF_DIR/raw"
  LOG_DIR="$ROOT/logs"
  SUM_DIR="$ROOT/summaries"
  DISCOVERED="$FFUF_DIR/ffuf_discovered_urls.txt"
  SUMMARY="$SUM_DIR/07.summary.txt"
}

host_slug() { printf '%s' "$1" | sed -E 's#^[A-Za-z]+://##; s#[:/].*$##' | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9.-]/_/g'; }

# Build a filtered wordlist: drop words whose "/<word>" matches any --exclude-path glob.
filter_wordlist() { # <src> -> stdout
  local src="$1" w
  if [ "${#EXCLUDE_PATHS[@]}" -eq 0 ]; then grep -Ev '^(#|$)' "$src"; return 0; fi
  local -a res=()
  local p
  for p in "${EXCLUDE_PATHS[@]}"; do res+=("$(printf '%s' "$p" | sed -E 's#([.^$+{}()|\\])#\\\1#g; s#\*#.*#g; s#\?#.#g')"); done
  while IFS= read -r w; do
    case "$w" in '#'*|'') continue ;; esac
    local drop=0 r
    for r in "${res[@]}"; do
      if printf '/%s' "$w" | grep -Eiq "^${r}$"; then drop=1; break; fi
    done
    [ "$drop" -eq 0 ] && printf '%s\n' "$w"
  done < "$src"
}

seeds() { url_scope_filter < "$ALIVE_IN" | usort; }

run_ffuf_phase() { # <phase> <wordlist> <mc> <url-template...>  (templates use {B})
  local phase="$1" wl="$2" mc="$3"; shift 3
  local -a templates=("$@")
  selected "$phase" || return 0
  log "# ---- Phase: $phase ----"
  if [ ! -s "$ALIVE_IN" ]; then warn "skipping $phase: no alive URLs ($ALIVE_IN)"; return 0; fi
  if ! have ffuf; then warn "skipping $phase: ffuf not installed"; return 0; fi
  if [ ! -s "$wl" ]; then warn "skipping $phase: wordlist not found: $wl"; return 0; fi
  if resume_ok "$phase" "$RAW_DIR"; then return 0; fi
  begin_phase "$phase"
  mkdir -p "$RAW_DIR"
  HEADERS_ALLOWED=1
  local -a H=(); local h; for h in ${CUSTOM_HEADERS[@]+"${CUSTOM_HEADERS[@]}"}; do H+=(-H "$h"); done

  local fwl; fwl=$(mktemp); filter_wordlist "$wl" > "$fwl"
  local B hs tmpl url out attempted=0 ok=0
  while IFS= read -r B; do
    [ -n "$B" ] || continue
    B="${B%/}"
    host_in_scope "$(printf '%s' "$B" | url_to_host)" || continue
    hs=$(host_slug "$B")
    for tmpl in "${templates[@]}"; do
      url="${tmpl//\{B\}/$B}"
      out="$RAW_DIR/${hs}.${phase%_fuzz}.json"
      attempted=$((attempted+1))
      local -a args=(-w "$fwl" -u "$url" -t 10 -rate "$RATE" -timeout 10 -maxtime 3600 -ac -mc "$mc" -of json -o "$out" -s)
      [ -n "$FS_SIZE" ] && args+=(-fs "$FS_SIZE")
      args+=(${H[@]+"${H[@]}"})
      cmdlog "[ffuf] $(cmd_str ffuf "${args[@]}")"
      ffuf "${args[@]}" >>"$LOG_FILE" 2>&1 && ok=$((ok+1)) || warn "ffuf non-zero for $url"
    done
  done < <(seeds)
  rm -f "$fwl"

  [ -z "$FS_SIZE" ] && log "note: no -fs baseline set; soft-404 noise possible"
  if [ "$attempted" -gt 0 ] && [ "$ok" -eq 0 ]; then warn "$phase: every ffuf run failed -> hard-fail"; HARD_FAIL=1; fi
  log "$phase done"
  [ "$attempted" -gt 0 ] && [ "$ok" -gt 0 ] && mark_done "$phase"
}

phase_dir_fuzz()  { run_ffuf_phase dir_fuzz  "$WL_DIR_LIST"  "$MC_DIR"  '{B}/FUZZ'; }
phase_file_fuzz() { run_ffuf_phase file_fuzz "$WL_FILE_LIST" "$MC_FILE" '{B}/FUZZ'; }
phase_api_fuzz()  { run_ffuf_phase api_fuzz  "$WL_API_LIST"  "$MC_API"  '{B}/FUZZ' '{B}/api/FUZZ'; }

aggregate() {
  # {dir,file,api}_fuzz_results.json = jq -s arrays; ffuf_discovered_urls.txt = all URLs
  local t
  if have jq; then
    for t in dir file api; do
      local arr="$FFUF_DIR/${t}_fuzz_results.json"
      local -a files; mapfile -t files < <(find "$RAW_DIR" -maxdepth 1 -name "*.${t}.json" 2>/dev/null)
      if [ "${#files[@]}" -gt 0 ]; then jq -s '.' "${files[@]}" > "$arr" 2>/dev/null || echo '[]' > "$arr"; else echo '[]' > "$arr"; fi
    done
    find "$RAW_DIR" -maxdepth 1 -name '*.json' 2>/dev/null -exec jq -r '.results[]?.url // empty' {} \; 2>/dev/null \
      | grep -Ev '^$' | url_scope_filter | post_exclude_path | usort > "$DISCOVERED"
  else
    : > "$DISCOVERED"
    warn "jq missing; cannot aggregate ffuf JSON into discovered URLs"
  fi
}

# post-run --exclude-path filter against the result URL path
post_exclude_path() {
  if [ "${#EXCLUDE_PATHS[@]}" -eq 0 ]; then cat; return 0; fi
  local -a res=(); local p
  for p in "${EXCLUDE_PATHS[@]}"; do res+=("$(printf '%s' "$p" | sed -E 's#([.^$+{}()|\\])#\\\1#g; s#\*#.*#g; s#\?#.#g')"); done
  local url path drop r
  while IFS= read -r url; do
    path=$(printf '%s' "$url" | sed -E 's#^[A-Za-z]+://[^/]+##; s#\?.*$##')
    drop=0
    for r in "${res[@]}"; do printf '%s' "$path" | grep -Eiq "^${r}$" && { drop=1; break; }; done
    [ "$drop" -eq 0 ] && printf '%s\n' "$url"
  done
}

phase_summary() {
  selected summary || return 0
  log "# ---- Phase: summary ----"
  mkdir -p "$SUM_DIR"
  aggregate
  {
    printf '%-20s%s\n' "Hosts fuzzed:"   "$(seeds | wc -l | tr -d ' ')"
    printf '%-20s%s\n' "Discovered URLs:" "$(count_lines "$DISCOVERED")"
    printf '%-20s%s\n' "-fs baseline:"   "${FS_SIZE:-none (soft-404 noise possible)}"
    printf '%-20s%s\n' "exclude-paths:"  "${#EXCLUDE_PATHS[@]}"
    printf '%-20s%s\n' "Target root:"    "$ROOT"
  } > "$SUMMARY"
  while IFS= read -r l; do log "$l"; done < "$SUMMARY"
}

do_dry_run() {
  say "DRY RUN -- zero requests. from: $FROM_DIR  root: $ROOT"
  say "  hosts (02 alive_urls, scope-filtered): $([ -s "$ALIVE_IN" ] && seeds | wc -l | tr -d ' ' || echo 'n/a -- run 02 first')"
  say "  dir_fuzz:  $WL_DIR_LIST  B/FUZZ  -mc $MC_DIR"
  say "  file_fuzz: $WL_FILE_LIST  B/FUZZ  -mc $MC_FILE"
  say "  api_fuzz:  $WL_API_LIST  B/FUZZ & B/api/FUZZ  -mc $MC_API"
  say "  ffuf flags: -t 10 -rate $RATE -timeout 10 -maxtime 3600 -ac -of json -s${FS_SIZE:+ -fs $FS_SIZE}"
  say "  exclude-paths (${#EXCLUDE_PATHS[@]}): ${EXCLUDE_PATHS[*]:-none}"
  say "  --confirm-noisy required for a real run."
}

main() {
  parse_args "$@"
  init_colors
  set_paths

  if [ -n "$EXACT_SCOPE_FILE" ]; then scope_setup_exact "$EXACT_SCOPE_FILE" || die 2 "bad scope file"
  elif [ -s "$FROM_DIR/scope_exact.txt" ]; then scope_setup_exact "$FROM_DIR/scope_exact.txt" || die 2 "bad scope_exact.txt"
  elif [ -n "$SCOPE_ROOT_ARG" ]; then scope_setup_regex "$SCOPE_ROOT_ARG"
  elif is_hostname "$(basename "$FROM_DIR")"; then scope_setup_regex "$(basename "$FROM_DIR")"
  else die 2 "cannot determine scope: pass --scope-root or --exact-scope"; fi

  if [ "$DRY_RUN" -eq 1 ]; then do_dry_run; exit 0; fi

  mkdir -p "$ROOT" "$FFUF_DIR" "$RAW_DIR" "$LOG_DIR" "$SUM_DIR" || die 2 "cannot create $ROOT"
  LOG_FILE="$LOG_DIR/07.run.log"; : >> "$LOG_FILE"; LOG_READY=1
  printf '\n===== 07-endpoint-bruteforce.sh %s run started %s =====\n' "$VERSION" "$(date '+%Y-%m-%d %H:%M:%S')" >> "$LOG_FILE"
  local l; for l in ${PRELOG[@]+"${PRELOG[@]}"}; do printf '%s\n' "$l" >> "$LOG_FILE"; done
  build_headers

  log "from: $FROM_DIR | scope: $SCOPE_MODE/$SCOPE_ROOT | rate: ${RATE}/s | confirm-noisy: yes"
  if ! confirm_yn "Scope: mode=$SCOPE_MODE root/file=$SCOPE_ROOT exclusions=${#EXCLUDE_PATTERNS[@]}. 07 brute-forces the target (NOISY). Proceed? [y/N]"; then
    die 2 "scope not confirmed"
  fi
  require_headers_or_warn

  phase_dir_fuzz
  phase_file_fuzz
  phase_api_fuzz
  local ONLY_SAVE="$ONLY"; ONLY=""
  phase_summary
  ONLY="$ONLY_SAVE"
  [ "$HARD_FAIL" -eq 1 ] && exit 1
  exit 0
}

main "$@"
exit 0
