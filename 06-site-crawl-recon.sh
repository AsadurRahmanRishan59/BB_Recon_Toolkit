#!/usr/bin/env bash
# =====================================================================
# Authorized bug bounty testing only.
# =====================================================================
#
# 06-site-crawl-recon.sh - broader HTML/JS endpoint crawl of live hosts,
# reusing 02's alive URLs and 04's archive URLs.  Group C.  Script id: 06.
# Confirms scope: yes.
#
# Phases: seed -> crawl -> headless (--headless) -> golinkfinder ->
#         consolidate -> summary
#
# Archive URLs are MERGED, never re-fetched (06 re-requests nothing from
# the archive). 06 does not re-run gau/waybackurls.
# =====================================================================

set -uo pipefail

VERSION="1.0.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./reconlib.sh
. "$SCRIPT_DIR/reconlib.sh"

SCRIPT_ID="06"

RATE=5
FROM_DIR=""
OUT_DIR=""
EXACT_SCOPE_FILE=""
SCOPE_ROOT_ARG=""
HEADLESS=0

PHASES=(seed crawl headless golinkfinder consolidate summary)

usage() {
  cat <<'EOF'
Usage: 06-site-crawl-recon.sh --from <asset_dir> [options]

  Authorized bug bounty testing only. Requires 02's alive_urls.txt.

Options:
  --from <dir>          target root (required); reads subdomains/alive_urls.txt
                        and urls/archive_scoped.txt
  -o <dir>              target root (defaults to --from)
  --exact-scope <file> / --scope-root <domain>   scope (§5.0.3)
  -x <pattern>          exclude (repeatable)
  -H / -H1 / -HBB / --no-headers
  --rate <N>            req/sec -> katana -rl (default 5)
  --headless            second katana pass for JS-rendered content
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
      --exact-scope) [ $# -ge 2 ] || { echo "--exact-scope requires a file" >&2; exit 2; }; EXACT_SCOPE_FILE="$2"; shift 2 ;;
      --scope-root) [ $# -ge 2 ] || { echo "--scope-root requires a domain" >&2; exit 2; }; SCOPE_ROOT_ARG="$2"; shift 2 ;;
      -x|--exclude) [ $# -ge 2 ] || { echo "$a requires an argument" >&2; exit 2; }; EXCLUDE_PATTERNS+=("$2"); shift 2 ;;
      -H) [ $# -ge 2 ] || { echo "-H requires a value" >&2; exit 2; }; add_raw_header "$2" || exit 2; shift 2 ;;
      -H1) [ $# -ge 2 ] || { echo "-H1 requires a username" >&2; exit 2; }; add_h1_header "$2" || exit 2; shift 2 ;;
      -HBB) [ $# -ge 2 ] || { echo "-HBB requires a username" >&2; exit 2; }; add_hbb_header "$2" || exit 2; shift 2 ;;
      --no-headers) NO_HEADERS=1; shift ;;
      --rate) [ $# -ge 2 ] || { echo "--rate requires a number" >&2; exit 2; }; RATE="$2"; shift 2 ;;
      --headless) HEADLESS=1; shift ;;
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
  if [ -n "$ONLY" ]; then
    case "$ONLY" in seed|crawl|headless|golinkfinder|consolidate|summary) ;;
      *) echo "invalid --only phase '$ONLY'" >&2; exit 2 ;; esac
  fi
}

set_paths() {
  [ -n "$OUT_DIR" ] || OUT_DIR="$FROM_DIR"
  case "$OUT_DIR" in /*) ;; *) OUT_DIR="$PWD/${OUT_DIR#./}" ;; esac
  OUT_DIR="${OUT_DIR%/}"
  ROOT="$OUT_DIR"
  CRAWL_DIR="$ROOT/enumeration/crawl"
  LOG_DIR="$ROOT/logs"
  SUM_DIR="$ROOT/summaries"
  ALIVE_IN="$FROM_DIR/subdomains/alive_urls.txt"
  ARCHIVE_IN="$FROM_DIR/urls/archive_scoped.txt"
  SEEDS="$CRAWL_DIR/.seeds.txt"
  KATANA_OUT="$CRAWL_DIR/katana_results.txt"
  KATANA_HL_OUT="$CRAWL_DIR/katana_headless_results.txt"
  GLF_OUT="$CRAWL_DIR/golinkfinder_results.txt"
  ALL_CRAWL="$CRAWL_DIR/all_crawl_urls.txt"
  SUMMARY="$SUM_DIR/06.summary.txt"
}

run_golinkfinder() { # <js_url> -> endpoints
  local u="$1"
  if have golinkfinder; then golinkfinder -d "$u" 2>>"$LOG_FILE" || true
  elif have GoLinkFinder; then GoLinkFinder -d "$u" 2>>"$LOG_FILE" || true
  fi
  return 0
}

_scope_regex() {
  if [ "$SCOPE_MODE" = "regex" ]; then printf '%s' "$SCOPE_RE"
  else local h first=1 re=""; for h in "${!EXACT_SCOPE_SET[@]}"; do re="${re}$([ "$first" -eq 1 ] && echo '' || echo '|')$(printf '%s' "$h" | sed -E 's/\./\\./g')"; first=0; done; printf '(%s)' "$re"; fi
}

resolve_ep() { # <endpoint> <origin> -> absolute URL
  local ep="$1" origin="$2"
  case "$ep" in
    http://*|https://*) printf '%s\n' "$ep" ;;
    //*) printf 'https:%s\n' "$ep" ;;
    /*) [ -n "$origin" ] && printf '%s%s\n' "$origin" "$ep" || printf '%s\n' "$ep" ;;
    *) [ -n "$origin" ] && printf '%s/%s\n' "$origin" "$ep" || printf '%s\n' "$ep" ;;
  esac
}

phase_seed() {
  selected seed || return 0
  log "# ---- Phase: seed ----"
  if [ ! -s "$ALIVE_IN" ]; then die 2 "seed: $ALIVE_IN is empty/missing — run 02 first"; fi
  if resume_ok seed "$SEEDS"; then return 0; fi
  begin_phase seed
  mkdir -p "$CRAWL_DIR"
  url_scope_filter < "$ALIVE_IN" | usort > "$SEEDS"
  log "seed: $(count_lines "$SEEDS") in-scope seed URLs"
  [ -s "$SEEDS" ] && mark_done seed
}

phase_crawl() {
  selected crawl || return 0
  log "# ---- Phase: crawl (katana; sends requests to the target; rate=${RATE}/s) ----"
  if [ ! -s "$SEEDS" ]; then warn "skipping crawl: no seeds"; return 0; fi
  if ! have katana; then warn "skipping crawl: katana not installed"; : > "$KATANA_OUT"; return 0; fi
  if resume_ok crawl "$KATANA_OUT"; then return 0; fi
  begin_phase crawl
  HEADERS_ALLOWED=1
  local -a H=(); local h; for h in ${CUSTOM_HEADERS[@]+"${CUSTOM_HEADERS[@]}"}; do H+=(-H "$h"); done
  katana -list "$SEEDS" -d 5 -jc -kf robotstxt,sitemapxml -cs "$(_scope_regex)" -c 10 -p 10 \
    -timeout 30 -retry 2 -rl "$RATE" -silent -o "$KATANA_OUT" ${H[@]+"${H[@]}"} >>"$LOG_FILE" 2>&1 || true
  url_scope_filter < "$KATANA_OUT" | usort > "$KATANA_OUT.s" && mv "$KATANA_OUT.s" "$KATANA_OUT"
  log "crawl: $(count_lines "$KATANA_OUT") URLs"
  [ -s "$KATANA_OUT" ] && mark_done crawl
}

phase_headless() {
  selected headless || return 0
  log "# ---- Phase: headless ----"
  if [ "$HEADLESS" -ne 1 ]; then log "[=] skipped: headless (pass --headless)"; return 0; fi
  if [ ! -s "$SEEDS" ]; then warn "skipping headless: no seeds"; return 0; fi
  if ! have katana; then warn "skipping headless: katana not installed"; return 0; fi
  if resume_ok headless "$KATANA_HL_OUT"; then return 0; fi
  begin_phase headless
  HEADERS_ALLOWED=1
  local -a H=(); local h; for h in ${CUSTOM_HEADERS[@]+"${CUSTOM_HEADERS[@]}"}; do H+=(-H "$h"); done
  local -a extra=(); [ "$(id -u 2>/dev/null || echo 1000)" = "0" ] && extra=(-no-sandbox)
  katana -list "$SEEDS" -hl -d 3 -jc -cs "$(_scope_regex)" -c 5 -p 5 -timeout 30 -retry 2 -rl "$RATE" \
    -silent -o "$KATANA_HL_OUT" ${extra[@]+"${extra[@]}"} ${H[@]+"${H[@]}"} >>"$LOG_FILE" 2>&1 || true
  url_scope_filter < "$KATANA_HL_OUT" | usort > "$KATANA_HL_OUT.s" && mv "$KATANA_HL_OUT.s" "$KATANA_HL_OUT"
  log "headless: $(count_lines "$KATANA_HL_OUT") URLs"
  [ -s "$KATANA_HL_OUT" ] && mark_done headless
}

phase_golinkfinder() {
  selected golinkfinder || return 0
  log "# ---- Phase: golinkfinder ----"
  if ! have golinkfinder && ! have GoLinkFinder; then warn "skipping golinkfinder: not installed"; : > "$GLF_OUT"; return 0; fi
  if resume_ok golinkfinder "$GLF_OUT"; then return 0; fi
  begin_phase golinkfinder
  HEADERS_ALLOWED=1
  : > "$GLF_OUT"
  local jsurl origin
  cat "$KATANA_OUT" "$KATANA_HL_OUT" 2>/dev/null | grep -Ei '\.(js|mjs)(\?|$)' | url_scope_filter | usort | while IFS= read -r jsurl; do
    origin=$(printf '%s' "$jsurl" | sed -E 's#^([A-Za-z]+://[^/]+).*#\1#')
    run_golinkfinder "$jsurl" | while IFS= read -r ep; do [ -n "$ep" ] && resolve_ep "$ep" "$origin"; done
    rate_sleep "$RATE"
  done | url_scope_filter | usort > "$GLF_OUT"
  log "golinkfinder: $(count_lines "$GLF_OUT") endpoints"
  [ -s "$GLF_OUT" ] && mark_done golinkfinder
}

phase_consolidate() {
  selected consolidate || return 0
  log "# ---- Phase: consolidate ----"
  if resume_ok consolidate "$ALL_CRAWL"; then return 0; fi
  begin_phase consolidate
  : > "$ALL_CRAWL"
  [ -s "$KATANA_OUT" ]    && sed 's#^#[katana] #'          "$KATANA_OUT"    >> "$ALL_CRAWL"
  [ -s "$KATANA_HL_OUT" ] && sed 's#^#[katana-headless] #' "$KATANA_HL_OUT" >> "$ALL_CRAWL"
  [ -s "$GLF_OUT" ]       && sed 's#^#[golinkfinder] #'    "$GLF_OUT"       >> "$ALL_CRAWL"
  # archive URLs merged, NEVER fetched
  if [ -s "$ARCHIVE_IN" ]; then url_scope_filter < "$ARCHIVE_IN" | sed 's#^#[archive] #' >> "$ALL_CRAWL"; fi
  usort < "$ALL_CRAWL" > "$ALL_CRAWL.s" && mv "$ALL_CRAWL.s" "$ALL_CRAWL"
  log "consolidate: $(count_lines "$ALL_CRAWL") tagged crawl URLs"
  mark_done consolidate
}

phase_summary() {
  selected summary || return 0
  log "# ---- Phase: summary ----"
  mkdir -p "$SUM_DIR"
  {
    printf '%-20s%s\n' "Seeds:"            "$(count_lines "$SEEDS")"
    printf '%-20s%s\n' "katana:"           "$(count_lines "$KATANA_OUT")"
    printf '%-20s%s\n' "katana-headless:"  "$(count_lines "$KATANA_HL_OUT")"
    printf '%-20s%s\n' "golinkfinder:"     "$(count_lines "$GLF_OUT")"
    printf '%-20s%s\n' "archive (merged):" "$([ -s "$ARCHIVE_IN" ] && count_lines "$ARCHIVE_IN" || echo 0)"
    printf '%-20s%s\n' "all_crawl_urls:"   "$(count_lines "$ALL_CRAWL")"
    printf '%-20s%s\n' "Target root:"      "$ROOT"
  } > "$SUMMARY"
  while IFS= read -r l; do log "$l"; done < "$SUMMARY"
}

do_dry_run() {
  say "DRY RUN -- zero requests. from: $FROM_DIR  root: $ROOT"
  say "  seeds (02 alive_urls, scope-filtered): $([ -s "$ALIVE_IN" ] && url_scope_filter < "$ALIVE_IN" | wc -l | tr -d ' ' || echo 'n/a -- run 02 first')"
  say "  archive URLs to merge (never fetched): $([ -s "$ARCHIVE_IN" ] && url_scope_filter < "$ARCHIVE_IN" | wc -l | tr -d ' ' || echo 0)"
  say "  crawl:      katana -d 5 -jc -kf robotstxt,sitemapxml -cs <scope> -rl $RATE"
  say "  headless:   $([ "$HEADLESS" -eq 1 ] && echo 'katana -hl -d 3' || echo 'skipped (pass --headless)')"
  say "  golinkfinder over in-scope .js/.mjs from the crawl; consolidate tags [katana]/[katana-headless]/[golinkfinder]/[archive]"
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

  mkdir -p "$ROOT" "$CRAWL_DIR" "$LOG_DIR" "$SUM_DIR" || die 2 "cannot create $ROOT"
  LOG_FILE="$LOG_DIR/06.run.log"; : >> "$LOG_FILE"; LOG_READY=1
  printf '\n===== 06-site-crawl-recon.sh %s run started %s =====\n' "$VERSION" "$(date '+%Y-%m-%d %H:%M:%S')" >> "$LOG_FILE"
  local l; for l in ${PRELOG[@]+"${PRELOG[@]}"}; do printf '%s\n' "$l" >> "$LOG_FILE"; done
  build_headers

  log "from: $FROM_DIR | scope: $SCOPE_MODE/$SCOPE_ROOT | rate: ${RATE}/s | headless: $([ "$HEADLESS" -eq 1 ] && echo on || echo off)"
  if ! confirm_yn "Scope: mode=$SCOPE_MODE root/file=$SCOPE_ROOT exclusions=${#EXCLUDE_PATTERNS[@]}. 06 will crawl the target. Proceed? [y/N]"; then
    die 2 "scope not confirmed"
  fi
  require_headers_or_warn

  phase_seed
  phase_crawl
  phase_headless
  phase_golinkfinder
  phase_consolidate
  local ONLY_SAVE="$ONLY"; ONLY=""
  phase_summary
  ONLY="$ONLY_SAVE"
  exit 0
}

main "$@"
exit 0
