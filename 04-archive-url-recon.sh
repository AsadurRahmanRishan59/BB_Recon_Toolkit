#!/usr/bin/env bash
# =====================================================================
# Authorized bug bounty testing only.
# Only run against a target that is in scope for a program you joined.
# =====================================================================
#
# 04-archive-url-recon.sh - passive historical URL mining for ONE
# hostname or root domain via third-party archives.  Group B (default
# member).  Script id: 04.
#
# NEVER sends requests to the target in its default mode. It queries
# third-party archives (gau / waybackurls / waymore -> Wayback, Common
# Crawl, OTX, URLScan) and scope-filters the result. The ONLY phase that
# touches the target is "verify", off unless --verify is passed.
#
# Phases:  collect -> scope -> split -> verify (opt-in) -> summary
# =====================================================================

set -uo pipefail

VERSION="2.0.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./reconlib.sh
. "$SCRIPT_DIR/reconlib.sh"

SCRIPT_ID="04"

RATE=5
VERIFY=0
OUT_DIR=""
EXACT_SCOPE_FILE=""
TARGET=""

PHASES=(collect scope split verify summary)

usage() {
  cat <<'EOF'
Usage: 04-archive-url-recon.sh [options] <target>

  Authorized bug bounty testing only. One asset per run.

  <target> is a single in-scope hostname (e.g. app.example.com) or a root
  domain (gau/waybackurls/waymore query it with subdomain-inclusive
  coverage; a scope filter afterward discards anything out of scope).
  An IP or CIDR is rejected (archives are domain-keyed).

Options:
  -o <dir>              target root (default ./recon_target/<slug>);
                        urls/ etc. are fixed subdirectories under it
  --exact-scope <file>  exact-match scope file (one hostname per line).
                        Otherwise wildcard-regex mode against <target>.
  -x <pattern>          exclude pattern, repeatable (domain glob, IP, CIDR)
  -H "Name: value"      custom header, repeatable (verify phase only)
  -H1 <username>        shortcut for X-HackerOne-Research
  -HBB <username>       shortcut for X-Bug-Bounty
  --no-headers          suppress all headers for this run
  --rate <N>            requests/sec for the OPTIONAL verify phase (default 5)
  --verify              probe collected+scoped URLs against the TARGET
                        (rate-limited, header attached, scope-checked).
                        OFF by default; this is the only phase that sends
                        requests to the target, so it confirms scope first.
  --force               ignore resume markers, rerun every phase
  --only <phase>        collect|scope|split|verify|summary
  --yes                 skip the y/N scope confirmation (verify only)
  -q                    quiet
  -h, --help
EOF
}

parse_args() {
  local -a rest=()
  local a
  while [ $# -gt 0 ]; do
    a="$1"
    case "$a" in
      -H|-o)
        [ $# -ge 2 ] || { echo "option $a requires an argument" >&2; exit 2; }
        rest+=("$a" "$2"); shift 2 ;;
      --exact-scope)
        [ $# -ge 2 ] || { echo "--exact-scope requires a file" >&2; exit 2; }
        EXACT_SCOPE_FILE="$2"; shift 2 ;;
      -x|--exclude)
        [ $# -ge 2 ] || { echo "option $a requires an argument" >&2; exit 2; }
        EXCLUDE_PATTERNS+=("$2"); shift 2 ;;
      -H1) [ $# -ge 2 ] || { echo "-H1 requires a username" >&2; exit 2; }; add_h1_header "$2" || exit 2; shift 2 ;;
      -HBB) [ $# -ge 2 ] || { echo "-HBB requires a username" >&2; exit 2; }; add_hbb_header "$2" || exit 2; shift 2 ;;
      --no-headers) NO_HEADERS=1; shift ;;
      --rate) [ $# -ge 2 ] || { echo "--rate requires a number" >&2; exit 2; }; RATE="$2"; shift 2 ;;
      --verify) VERIFY=1; shift ;;
      --force)  FORCE=1; shift ;;
      --only) [ $# -ge 2 ] || { echo "--only requires a phase" >&2; exit 2; }; ONLY="$2"; shift 2 ;;
      --yes) YES=1; shift ;;
      -q) QUIET=1; shift ;;
      -h|--help) usage; exit 0 ;;
      --) shift; rest+=("$@"); break ;;
      *) rest+=("$a"); shift ;;
    esac
  done

  set -- ${rest[@]+"${rest[@]}"}
  local opt
  OPTIND=1
  while getopts ":o:H:qh" opt; do
    case "$opt" in
      o) OUT_DIR="$OPTARG" ;;
      H) add_raw_header "$OPTARG" || exit 2 ;;
      q) QUIET=1 ;;
      h) usage; exit 0 ;;
      :) echo "option -$OPTARG requires an argument" >&2; exit 2 ;;
      \?) echo "unknown option: -$OPTARG" >&2; usage >&2; exit 2 ;;
    esac
  done
  shift $((OPTIND - 1))

  if [ $# -ne 1 ]; then usage >&2; exit 2; fi
  TARGET=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's#^https?://##; s#/+$##')

  # IP/CIDR targets are rejected (§5.0.8): archives are domain-keyed.
  if is_ipv4 "$TARGET" || cidr_bounds "$TARGET" >/dev/null 2>&1; then
    echo "04 does not accept an IP or CIDR target (archives are domain-keyed): $TARGET" >&2
    exit 2
  fi

  if [ -n "$ONLY" ]; then
    case "$ONLY" in
      collect|scope|split|verify|summary) ;;
      *) echo "invalid --only phase '$ONLY'" >&2; exit 2 ;;
    esac
  fi
}

# Unverified-candidates guard (§5.0.3): a scope file whose directory holds
# a 01 output (unverified_candidates.txt) must be named verified_candidates.txt.
guard_scope_file() {
  local f="$1" dir
  [ -n "$f" ] || return 0
  dir=$(dirname "$f")
  if [ -f "$dir/unverified_candidates.txt" ]; then
    if [ "$(basename "$f")" != "verified_candidates.txt" ]; then
      die 2 "unverified-candidates guard: $f sits in a 01 output dir; only verified_candidates.txt may be used as scope (delete/rename or pass the verified file)"
    fi
  fi
}

set_paths() {
  [ -n "$OUT_DIR" ] || OUT_DIR="./recon_target/$(slug "$TARGET")"
  case "$OUT_DIR" in /*) ;; *) OUT_DIR="$PWD/${OUT_DIR#./}" ;; esac
  OUT_DIR="${OUT_DIR%/}"
  ROOT="$OUT_DIR"
  URL_DIR="$ROOT/urls"
  RAW_DIR="$URL_DIR/raw"
  LOG_DIR="$ROOT/logs"
  SUM_DIR="$ROOT/summaries"
  ALL_RAW="$URL_DIR/all_raw.txt"
  SCOPED="$URL_DIR/archive_scoped.txt"
  DISCARDED="$URL_DIR/archive_discarded.txt"
  JS_URLS="$URL_DIR/js_urls.txt"
  OTHER_URLS="$URL_DIR/other_urls.txt"
  VERIFIED="$URL_DIR/archive_verified.txt"
  SUMMARY="$SUM_DIR/04.summary.txt"
}

# ---------------------------------------------------------------------
# Preflight (§5.0.2): check only the tools of phases that will run.
# ---------------------------------------------------------------------
preflight() {
  MISSING_TOOLS=()
  local blocked=0
  if selected collect; then
    if ! resume_ok collect "$ALL_RAW"; then
      need_tools source gau waybackurls waymore || blocked=1
    fi
  fi
  if selected verify && [ "$VERIFY" -eq 1 ]; then
    need_tools source httpx curl || blocked=1
  fi
  local m
  for m in ${MISSING_TOOLS[@]+"${MISSING_TOOLS[@]}"}; do warn "preflight: $m"; done
  if [ "$blocked" -eq 1 ]; then
    die 2 "preflight: a phase has no usable tool (see warnings above); not installing anything"
  fi
}

# ---------------------------------------------------------------------
# Phase 1: collect (third parties only -- no target traffic)
# ---------------------------------------------------------------------
phase_collect() {
  selected collect || return 0
  log "# ---- Phase 1: Collect (third-party archives only; no traffic to $TARGET) ----"
  if resume_ok collect "$ALL_RAW"; then return 0; fi
  begin_phase collect
  mkdir -p "$RAW_DIR"

  local attempted=0 succeeded=0

  if have gau; then
    attempted=$((attempted + 1))
    log "running: gau --subs --providers wayback,commoncrawl,otx,urlscan"
    if gau --subs --providers wayback,commoncrawl,otx,urlscan "$TARGET" > "$RAW_DIR/gau.txt" 2>>"$LOG_FILE"; then
      succeeded=$((succeeded + 1)); log "gau: $(count_lines "$RAW_DIR/gau.txt") URLs"
    else warn "gau exited non-zero"; fi
  else
    warn "skipping gau (not installed) -> go install github.com/lc/gau/v2/cmd/gau@latest"
  fi

  if have waybackurls; then
    attempted=$((attempted + 1))
    log "running: waybackurls"
    if waybackurls "$TARGET" > "$RAW_DIR/waybackurls.txt" 2>>"$LOG_FILE"; then
      succeeded=$((succeeded + 1)); log "waybackurls: $(count_lines "$RAW_DIR/waybackurls.txt") URLs"
    else warn "waybackurls exited non-zero"; fi
  else
    warn "skipping waybackurls (not installed) -> go install github.com/tomnomnom/waybackurls@latest"
  fi

  if have waymore; then
    attempted=$((attempted + 1))
    log "running: waymore -i $TARGET -mode U"
    if waymore -i "$TARGET" -mode U -oU "$RAW_DIR/waymore.txt" >>"$LOG_FILE" 2>&1; then
      succeeded=$((succeeded + 1)); log "waymore: $(count_lines "$RAW_DIR/waymore.txt") URLs"
    else warn "waymore exited non-zero"; fi
  else
    warn "skipping waymore (not installed) -> pip install --break-system-packages waymore"
  fi

  if [ "$attempted" -eq 0 ]; then
    # No source ran at all. Preflight should have exited 2 already; reach
    # here only under --only, so treat as a clean empty skip.
    warn "no archive source available; nothing collected"
    : > "$ALL_RAW"
    return 0
  fi
  if [ "$succeeded" -eq 0 ]; then
    : > "$ALL_RAW"
    warn "every archive source attempted failed -> collect hard-fails"
    HARD_FAIL=1
    return 0
  fi

  cat "$RAW_DIR"/*.txt 2>/dev/null | tr -d '\r' | sed -E 's/[[:space:]]+$//' | grep -Ev '^(#|$)' | usort > "$ALL_RAW"
  log "collected: $(count_lines "$ALL_RAW") unique raw URLs (pre-scope-filter)"
  mark_done collect
}

# ---------------------------------------------------------------------
# Phase 2: scope (no target traffic) -- strip fragments, scope-filter
# ---------------------------------------------------------------------
phase_scope() {
  selected scope || return 0
  log "# ---- Phase 2: Scope filter ----"
  if [ ! -s "$ALL_RAW" ]; then warn "skipping scope: $ALL_RAW is empty or missing"; return 0; fi
  if resume_ok scope "$SCOPED"; then return 0; fi
  begin_phase scope

  local n_raw n_scoped
  n_raw=$(count_lines "$ALL_RAW")
  # strip fragments, then scope-filter
  sed -E 's/#.*$//' "$ALL_RAW" | grep -Ev '^$' | url_scope_filter | usort > "$SCOPED"
  n_scoped=$(count_lines "$SCOPED")
  comm -23 <(sed -E 's/#.*$//' "$ALL_RAW" | grep -Ev '^$' | usort) "$SCOPED" > "$DISCARDED" 2>/dev/null || true

  log "scope filter ($SCOPE_MODE mode): kept $n_scoped of $n_raw, discarded $((n_raw - n_scoped))"
  if [ -s "$SCOPED" ]; then mark_done scope; else warn "no in-scope URLs survived scope filtering"; fi
}

# ---------------------------------------------------------------------
# Phase 3: split (no target traffic)
# ---------------------------------------------------------------------
phase_split() {
  selected split || return 0
  log "# ---- Phase 3: Split JS vs other URLs ----"
  if [ ! -s "$SCOPED" ]; then warn "skipping split: $SCOPED is empty or missing"; return 0; fi
  if resume_ok split "$JS_URLS"; then return 0; fi
  begin_phase split

  # JS = path (before ?) ends .js or .mjs
  awk '{ u=$0; sub(/\?.*$/,"",u); if (u ~ /\.(js|mjs)$/) print $0 }' "$SCOPED" | usort > "$JS_URLS" || : > "$JS_URLS"
  awk '{ u=$0; sub(/\?.*$/,"",u); if (u !~ /\.(js|mjs)$/) print $0 }' "$SCOPED" | usort > "$OTHER_URLS" || : > "$OTHER_URLS"

  log "split: $(count_lines "$JS_URLS") JS URLs, $(count_lines "$OTHER_URLS") other URLs"
  mark_done split
}

# ---------------------------------------------------------------------
# Phase 4: verify (OPTIONAL -- the only phase that hits the target)
# ---------------------------------------------------------------------
phase_verify() {
  selected verify || return 0
  if [ "$VERIFY" -ne 1 ]; then log "[=] skipped: verify (pass --verify; this is the only phase that sends requests to $TARGET)"; return 0; fi
  log "# ---- Phase 4: Verify (THIS PHASE SENDS REQUESTS TO $TARGET) ----"
  if [ ! -s "$SCOPED" ]; then warn "skipping verify: $SCOPED is empty or missing"; return 0; fi
  if resume_ok verify "$VERIFIED"; then return 0; fi

  # scope confirmation before the first request to the target
  if ! confirm_yn "Scope: mode=$SCOPE_MODE root/file=$SCOPE_ROOT exclusions=${#EXCLUDE_PATTERNS[@]}. --verify will send requests to $TARGET. Proceed? [y/N]"; then
    warn "verify not confirmed; skipping"
    return 0
  fi
  require_headers_or_warn
  begin_phase verify
  HEADERS_ALLOWED=1

  : > "$VERIFIED"
  local url out code attempted=0 ok=0
  while IFS= read -r url; do
    [ -n "$url" ] || continue
    attempted=$((attempted + 1))
    out=$(mktemp)
    # capture status with curl; fetch_url handles scope + headers + rate
    if [ "$DRY_RUN" -eq 1 ]; then rm -f "$out"; continue; fi
    local host; host=$(printf '%s' "$url" | url_to_host)
    host_in_scope "$host" || { rm -f "$out"; continue; }
    local -a H=(); [ "$NO_HEADERS" -eq 0 ] && H=(${FETCH_H[@]+"${FETCH_H[@]}"})
    code=$(curl -sS -o "$out" -w '%{http_code}' --max-time 10 "${H[@]}" "$url" </dev/null 2>>"$LOG_FILE" || echo "000")
    rate_sleep "$RATE"
    case "$code" in
      2??|3??|401|403|405) printf '%s\t%s\n' "$code" "$url" >> "$VERIFIED"; ok=$((ok + 1)) ;;
    esac
    rm -f "$out"
  done < "$SCOPED"

  log "verify: $(count_lines "$VERIFIED") URLs returned a recorded status (of $attempted probed)"
  if [ "$attempted" -gt 0 ] && [ "$ok" -eq 0 ]; then warn "every verify probe failed -> verify hard-fails"; HARD_FAIL=1; fi
  [ -s "$VERIFIED" ] && mark_done verify
}

# ---------------------------------------------------------------------
# Phase 5: summary
# ---------------------------------------------------------------------
phase_summary() {
  selected summary || return 0
  log "# ---- Phase 5: Summary ----"
  mkdir -p "$SUM_DIR"
  {
    printf '%-18s%s\n' "Target:"        "$TARGET"
    printf '%-18s%s\n' "Scope mode:"    "$SCOPE_MODE"
    printf '%-18s%s\n' "Raw URLs:"      "$(count_lines "$ALL_RAW")"
    printf '%-18s%s\n' "Scoped URLs:"   "$(count_lines "$SCOPED")"
    printf '%-18s%s\n' "Discarded:"     "$(count_lines "$DISCARDED")"
    printf '%-18s%s\n' "JS URLs:"       "$(count_lines "$JS_URLS")"
    printf '%-18s%s\n' "Other URLs:"    "$(count_lines "$OTHER_URLS")"
    if [ "$VERIFY" -eq 1 ]; then
      printf '%-18s%s\n' "Verified alive:" "$(count_lines "$VERIFIED")"
    else
      printf '%-18s%s\n' "Verified:"    "skipped (--verify not passed)"
    fi
    printf '%-18s%s\n' "Target root:"   "$ROOT"
  } > "$SUMMARY"
  while IFS= read -r line; do log "$line"; done < "$SUMMARY"
}

# ---------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------
HARD_FAIL=0

main() {
  parse_args "$@"
  init_colors
  set_paths

  guard_scope_file "$EXACT_SCOPE_FILE"

  # Scope resolution (§5.0.3): exact-scope file, else target-root scope_exact.txt, else regex.
  if [ -n "$EXACT_SCOPE_FILE" ]; then
    scope_setup_exact "$EXACT_SCOPE_FILE" || die 2 "could not load scope file"
  elif [ -s "$ROOT/scope_exact.txt" ]; then
    scope_setup_exact "$ROOT/scope_exact.txt" || die 2 "could not load $ROOT/scope_exact.txt"
    warn "using exact mode from $ROOT/scope_exact.txt (delete it to use regex mode)"
  else
    is_hostname "$TARGET" || die 2 "cannot determine scope: '$TARGET' is not a valid hostname (use --exact-scope)"
    scope_setup_regex "$TARGET"
  fi

  mkdir -p "$ROOT" "$URL_DIR" "$RAW_DIR" "$LOG_DIR" "$SUM_DIR" || die 2 "cannot create output dirs under $ROOT"
  LOG_FILE="$LOG_DIR/04.run.log"
  : >> "$LOG_FILE"
  LOG_READY=1
  printf '\n===== 04-archive-url-recon.sh %s run started %s =====\n' "$VERSION" "$(date '+%Y-%m-%d %H:%M:%S')" >> "$LOG_FILE"
  local l; for l in ${PRELOG[@]+"${PRELOG[@]}"}; do printf '%s\n' "$l" >> "$LOG_FILE"; done

  build_headers

  log "Target: $TARGET | Scope mode: ${SCOPE_MODE} | Verify: $([ "$VERIFY" -eq 1 ] && echo on || echo off) | root: $ROOT"
  if [ "${#EXCLUDE_PATTERNS[@]}" -gt 0 ]; then log "excluding (${#EXCLUDE_PATTERNS[@]}): ${EXCLUDE_PATTERNS[*]}"; fi

  preflight

  phase_collect
  phase_scope
  phase_split
  phase_verify
  local ONLY_SAVE="$ONLY"; ONLY=""
  phase_summary
  ONLY="$ONLY_SAVE"

  [ "$HARD_FAIL" -eq 1 ] && exit 1
  exit 0
}

main "$@"
exit 0
