#!/usr/bin/env bash
# =====================================================================
# Authorized bug bounty testing only.
# =====================================================================
#
# 08-param-discovery.sh - hidden parameter discovery on endpoints that
# carry no parameters.  Group C.  Script id: 08.  Confirms scope: yes.
#
# Phases: arjun_pass -> x8_pass (--x8) -> summary
# No --dry-run: --max-endpoints is the guard.
# =====================================================================

set -uo pipefail

VERSION="1.0.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./reconlib.sh
. "$SCRIPT_DIR/reconlib.sh"

SCRIPT_ID="08"

RATE=5
FROM_DIR=""
INPUT_FILE=""
OUT_DIR=""
EXACT_SCOPE_FILE=""
SCOPE_ROOT_ARG=""
METHODS="GET"
CONFIRM_POST=0
MAX_ENDPOINTS=200
X8=0
declare -a EXCLUDE_PATHS=()

PHASES=(arjun_pass x8_pass summary)
SECLISTS="${SECLISTS_DIR:-/opt/SecLists}"
X8_WORDLIST="$SECLISTS/Discovery/Web-Content/burp-parameter-names.txt"

HARD_FAIL=0

usage() {
  cat <<'EOF'
Usage: 08-param-discovery.sh (--from <dir> | --input <file>) [options]

  Authorized bug bounty testing only. Guesses hidden parameters on
  parameter-free endpoints (produced by 09 --only merge).

Options:
  --from <asset_dir>     reads endpoints/endpoints_without_params.txt
                         (produced by 09 --only merge). Mutually exclusive
                         with --input.
  --input <file>         URL list; requires --exact-scope or --scope-root
  --exact-scope <file> / --scope-root <domain>
  -o <dir>               output root (default: --from, or dir of --input)
  --methods <list>       comma of GET,POST,JSON (default GET). POST/JSON need
                         --confirm-post
  --confirm-post         allow POST/JSON (state-changing) parameter guessing
  --max-endpoints <N>    refuse to run on more endpoints (default 200)
  --exclude-path <pat>   skip endpoints whose path matches this glob (repeatable)
  --x8                   also run x8
  -x <pattern>           exclude host (repeatable)
  -H / -H1 / -HBB / --no-headers
  --rate <N>             req/sec (default 5)
  --force / --only <phase> / --yes / -q / -h
EOF
}

parse_args() {
  local a
  while [ $# -gt 0 ]; do
    a="$1"
    case "$a" in
      --from) [ $# -ge 2 ] || { echo "--from requires a dir" >&2; exit 2; }; FROM_DIR="$2"; shift 2 ;;
      --input) [ $# -ge 2 ] || { echo "--input requires a file" >&2; exit 2; }; INPUT_FILE="$2"; shift 2 ;;
      --exact-scope) [ $# -ge 2 ] || { echo "--exact-scope requires a file" >&2; exit 2; }; EXACT_SCOPE_FILE="$2"; shift 2 ;;
      --scope-root) [ $# -ge 2 ] || { echo "--scope-root requires a domain" >&2; exit 2; }; SCOPE_ROOT_ARG="$2"; shift 2 ;;
      -o) [ $# -ge 2 ] || { echo "-o requires a dir" >&2; exit 2; }; OUT_DIR="$2"; shift 2 ;;
      --methods) [ $# -ge 2 ] || { echo "--methods requires a list" >&2; exit 2; }; METHODS=$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]' | tr -d ' '); shift 2 ;;
      --confirm-post) CONFIRM_POST=1; shift ;;
      --max-endpoints) [ $# -ge 2 ] || { echo "--max-endpoints requires N" >&2; exit 2; }; MAX_ENDPOINTS="$2"; shift 2 ;;
      --exclude-path) [ $# -ge 2 ] || { echo "--exclude-path requires a pattern" >&2; exit 2; }; EXCLUDE_PATHS+=("$2"); shift 2 ;;
      --x8) X8=1; shift ;;
      -x|--exclude) [ $# -ge 2 ] || { echo "$a requires an argument" >&2; exit 2; }; EXCLUDE_PATTERNS+=("$2"); shift 2 ;;
      -H) [ $# -ge 2 ] || { echo "-H requires a value" >&2; exit 2; }; add_raw_header "$2" || exit 2; shift 2 ;;
      -H1) [ $# -ge 2 ] || { echo "-H1 requires a username" >&2; exit 2; }; add_h1_header "$2" || exit 2; shift 2 ;;
      -HBB) [ $# -ge 2 ] || { echo "-HBB requires a username" >&2; exit 2; }; add_hbb_header "$2" || exit 2; shift 2 ;;
      --no-headers) NO_HEADERS=1; shift ;;
      --rate) [ $# -ge 2 ] || { echo "--rate requires a number" >&2; exit 2; }; RATE="$2"; shift 2 ;;
      --force) FORCE=1; shift ;;
      --only) [ $# -ge 2 ] || { echo "--only requires a phase" >&2; exit 2; }; ONLY="$2"; shift 2 ;;
      --yes) YES=1; shift ;;
      -q) QUIET=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) echo "unexpected argument: $a" >&2; usage >&2; exit 2 ;;
    esac
  done

  if [ -n "$FROM_DIR" ] && [ -n "$INPUT_FILE" ]; then echo "--from and --input are mutually exclusive" >&2; exit 2; fi
  if [ -z "$FROM_DIR" ] && [ -z "$INPUT_FILE" ]; then echo "need --from or --input" >&2; usage >&2; exit 2; fi
  if [ -n "$FROM_DIR" ] && [ ! -d "$FROM_DIR" ]; then die 2 "--from is not a directory: $FROM_DIR"; fi
  if [ -n "$INPUT_FILE" ]; then
    [ -r "$INPUT_FILE" ] || die 2 "--input not readable: $INPUT_FILE"
    if [ -z "$EXACT_SCOPE_FILE" ] && [ -z "$SCOPE_ROOT_ARG" ]; then die 2 "--input requires --exact-scope or --scope-root"; fi
  fi
  # method validation
  local m
  for m in ${METHODS//,/ }; do
    case "$m" in GET) ;; POST|JSON) [ "$CONFIRM_POST" -eq 1 ] || die 2 "method $m requires --confirm-post (state-changing)";; *) die 2 "invalid method: $m";; esac
  done
  if [ -n "$ONLY" ]; then case "$ONLY" in arjun_pass|x8_pass|summary) ;; *) echo "invalid --only phase '$ONLY'" >&2; exit 2 ;; esac; fi
}

set_paths() {
  if [ -z "$OUT_DIR" ]; then
    if [ -n "$FROM_DIR" ]; then OUT_DIR="$FROM_DIR"; else OUT_DIR="$(dirname "$INPUT_FILE")"; fi
  fi
  case "$OUT_DIR" in /*) ;; *) OUT_DIR="$PWD/${OUT_DIR#./}" ;; esac
  OUT_DIR="${OUT_DIR%/}"
  ROOT="$OUT_DIR"
  PARAM_DIR="$ROOT/enumeration/params"
  LOG_DIR="$ROOT/logs"
  SUM_DIR="$ROOT/summaries"
  OUTFILE="$PARAM_DIR/hidden_parameters_found.txt"
  SUMMARY="$SUM_DIR/08.summary.txt"
  ENDPOINTS_IN="${FROM_DIR:+$FROM_DIR}/endpoints/endpoints_without_params.txt"
}

run_x8() { # <url> <method> <delay_ms>
  local url="$1" method="$2" delay="$3"
  have x8 || return 0
  [ -s "$X8_WORDLIST" ] || { warn "x8 wordlist missing: $X8_WORDLIST"; return 0; }
  x8 -u "$url" -X "$method" -w "$X8_WORDLIST" --output-format url --delay "$delay" 2>>"$LOG_FILE" | grep -oE '[?&][A-Za-z0-9_.-]+=' | tr -d '?&=' || true
}

# exclude-path test against an endpoint's path
path_excluded() {
  [ "${#EXCLUDE_PATHS[@]}" -gt 0 ] || return 1
  local path; path=$(printf '%s' "$1" | sed -E 's#^[A-Za-z]+://[^/]*##; s#\?.*$##')
  local p r
  for p in "${EXCLUDE_PATHS[@]}"; do
    r=$(printf '%s' "$p" | sed -E 's#([.^$+{}()|\\])#\\\1#g; s#\*#.*#g; s#\?#.#g')
    printf '%s' "$path" | grep -Eiq "^${r}$" && return 0
  done
  return 1
}

load_endpoints() {
  ENDPOINTS=()
  local src line
  if [ -n "$FROM_DIR" ]; then
    [ -s "$ENDPOINTS_IN" ] || die 2 "no $ENDPOINTS_IN — run '09 --only merge' first"
    src="$ENDPOINTS_IN"
  else
    src="$INPUT_FILE"
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    line=$(printf '%s' "$line" | tr -d '\r' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
    case "$line" in ''|'#'*) continue ;; esac
    host_in_scope "$(printf '%s' "$line" | url_to_host)" || continue
    path_excluded "$line" && continue
    ENDPOINTS+=("$line")
  done < "$src"
  local n="${#ENDPOINTS[@]}"
  if [ "$n" -gt "$MAX_ENDPOINTS" ]; then die 2 "$n endpoints exceeds --max-endpoints $MAX_ENDPOINTS (raise it deliberately)"; fi
  log "endpoints to test: $n (methods: $METHODS)"
}

arjun_delay() { # echo D (0 if rate>=5 else ceil(1/rate))
  if [ "$RATE" -ge 5 ] 2>/dev/null; then echo 0; else echo $(( (1 + RATE - 1) / RATE )); fi
}

phase_arjun_pass() {
  selected arjun_pass || return 0
  log "# ---- Phase: arjun_pass (sends requests to the target; rate=${RATE}/s) ----"
  if ! have arjun; then warn "arjun not installed; skipping arjun_pass -> pip install arjun"; return 0; fi
  if resume_ok arjun_pass "$OUTFILE"; then return 0; fi
  begin_phase arjun_pass
  : > "$OUTFILE"   # fresh/forced run: start clean (resume path returned above)
  HEADERS_ALLOWED=1
  local D; D=$(arjun_delay)
  local url method tmp params
  for url in ${ENDPOINTS[@]+"${ENDPOINTS[@]}"}; do
    for method in ${METHODS//,/ }; do
      tmp=$(mktemp)
      cmdlog "[arjun] $(cmd_str arjun -u "$url" -m "$method" --stable -d "$D" -oJ "$tmp")"
      arjun -u "$url" -m "$method" --stable -d "$D" -oJ "$tmp" >>"$LOG_FILE" 2>&1 || true
      params=$(parse_arjun "$tmp")
      [ -n "$params" ] && printf '%s %s?%s\n' "$method" "$url" "$params" >> "$OUTFILE"
      rm -f "$tmp"
      rate_sleep "$RATE"
    done
  done
  log "arjun_pass: $(count_lines "$OUTFILE") parameterized endpoints so far"
  mark_done arjun_pass
}

parse_arjun() { # <json> -> & -joined param names
  [ -s "$1" ] || return 0
  if have jq; then
    jq -r 'to_entries[]? | .value.params[]? // .value[]? // empty' "$1" 2>/dev/null | grep -Ev '^$' | paste -sd'&' -
  else
    grep -oE '"[A-Za-z0-9_.-]+"' "$1" | tr -d '"' | paste -sd'&' -
  fi
}

phase_x8_pass() {
  selected x8_pass || return 0
  log "# ---- Phase: x8_pass ----"
  if [ "$X8" -ne 1 ]; then log "[=] skipped: x8 (pass --x8)"; return 0; fi
  if ! have x8; then warn "x8 not installed; skipping"; return 0; fi
  if resume_ok x8_pass "$OUTFILE"; then return 0; fi
  begin_phase x8_pass
  HEADERS_ALLOWED=1
  local delay=$(( RATE>0 ? 1000/RATE : 1000 ))
  local url method params
  for url in ${ENDPOINTS[@]+"${ENDPOINTS[@]}"}; do
    for method in ${METHODS//,/ }; do
      params=$(run_x8 "$url" "$method" "$delay" | grep -Ev '^$' | usort | paste -sd'&' -)
      [ -n "$params" ] && printf '%s %s?%s\n' "$method" "$url" "$params" >> "$OUTFILE"
      rate_sleep "$RATE"
    done
  done
  usort < "$OUTFILE" > "$OUTFILE.s" && mv "$OUTFILE.s" "$OUTFILE"
  log "x8_pass done"
  mark_done x8_pass
}

phase_summary() {
  selected summary || return 0
  log "# ---- Phase: summary ----"
  mkdir -p "$SUM_DIR"
  {
    printf '%-26s%s\n' "Endpoints tested:" "${#ENDPOINTS[@]}"
    printf '%-26s%s\n' "Methods:"          "$METHODS"
    printf '%-26s%s\n' "Parameterized found:" "$(count_lines "$OUTFILE")"
    printf '%-26s%s\n' "Target root:"       "$ROOT"
  } > "$SUMMARY"
  while IFS= read -r l; do log "$l"; done < "$SUMMARY"
}

main() {
  parse_args "$@"
  init_colors
  set_paths

  if [ -n "$EXACT_SCOPE_FILE" ]; then scope_setup_exact "$EXACT_SCOPE_FILE" || die 2 "bad scope file"
  elif [ -n "$FROM_DIR" ] && [ -s "$FROM_DIR/scope_exact.txt" ]; then scope_setup_exact "$FROM_DIR/scope_exact.txt" || die 2 "bad scope_exact.txt"
  elif [ -n "$SCOPE_ROOT_ARG" ]; then scope_setup_regex "$SCOPE_ROOT_ARG"
  elif [ -n "$FROM_DIR" ] && is_hostname "$(basename "$FROM_DIR")"; then scope_setup_regex "$(basename "$FROM_DIR")"
  else die 2 "cannot determine scope: pass --scope-root or --exact-scope"; fi

  mkdir -p "$ROOT" "$PARAM_DIR" "$LOG_DIR" "$SUM_DIR" || die 2 "cannot create $ROOT"
  LOG_FILE="$LOG_DIR/08.run.log"; : >> "$LOG_FILE"; LOG_READY=1
  printf '\n===== 08-param-discovery.sh %s run started %s =====\n' "$VERSION" "$(date '+%Y-%m-%d %H:%M:%S')" >> "$LOG_FILE"
  local l; for l in ${PRELOG[@]+"${PRELOG[@]}"}; do printf '%s\n' "$l" >> "$LOG_FILE"; done
  build_headers
  [ -f "$OUTFILE" ] || : > "$OUTFILE"

  load_endpoints
  log "from: ${FROM_DIR:-<input>} | scope: $SCOPE_MODE/$SCOPE_ROOT | rate: ${RATE}/s"
  if ! confirm_yn "Scope: mode=$SCOPE_MODE root/file=$SCOPE_ROOT exclusions=${#EXCLUDE_PATTERNS[@]}. 08 sends param-guess requests. Proceed? [y/N]"; then
    die 2 "scope not confirmed"
  fi
  require_headers_or_warn

  phase_arjun_pass
  phase_x8_pass
  local ONLY_SAVE="$ONLY"; ONLY=""
  phase_summary
  ONLY="$ONLY_SAVE"
  [ "$HARD_FAIL" -eq 1 ] && exit 1
  exit 0
}

main "$@"
exit 0
