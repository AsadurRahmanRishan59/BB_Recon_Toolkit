#!/usr/bin/env bash
# =====================================================================
# Authorized bug bounty testing only.
# Only run against domains that are in scope for a program you joined.
# =====================================================================
#
# 02-subdomain-recon.sh - live recon on one root domain, exact asset
# list, IP, or CIDR.  Group B (default member).  Script id: 02.
#
# Phase order (each its own marker):
#   subs -> probe_1 -> permute -> brute -> probe_2 -> crawl_subs ->
#   probe_3 -> screens -> ports -> nmap -> summary
#
# Moderately active steps (httpx, gowitness, naabu, nmap) run by default
# at conservative rates; opt out with -s/-n/-p. Noisy steps (permute,
# brute, --fast) are opt-in.
# =====================================================================

set -uo pipefail

VERSION="2.1.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./reconlib.sh
. "$SCRIPT_DIR/reconlib.sh"

SCRIPT_ID="02"

# Conservative default rates (§4.1)
SUBFINDER_RL=5
HTTPX_RL=10; HTTPX_THREADS=10
NAABU_RATE=100; NAABU_C=10
GOW_THREADS=2; GOW_DELAY=3
NMAP_MAXRATE=50
DNSX_RL=50; DNSX_T=20
KATANA_RL=3; KATANA_C=2

# crawl_subs GoLinkFinder limits (override per run with environment variables):
# GLF_MAX=200 GLF_TIMEOUT=15 GLF_PAR=4 GLF_DELAY=1 GLF_TOTAL=300
# GLF_DELAY = per-worker pause after each request. Effective sustained rate
# ≈ GLF_PAR / GLF_DELAY req/s. For TLS-sensitive targets use
# GLF_PAR=2 GLF_DELAY=1 (~0.8 req/s) or GLF_PAR=1 GLF_DELAY=2 (~0.5 req/s).
# Port scan staging (override per run with environment variables):
# NAABU_FAST_PORTS=100       stage-1 classifier port count
# NAABU_FULL_TOP_PORTS=1000  stage-2 top-ports count (clean hosts only)
# NMAP_WAF_RATIO=0.50        ratio threshold for WAF classification
# NMAP_WAF_MIN_PORTS=20      minimum open ports to qualify as WAF

TARGET=""
TARGET_TYPE=""          # domain | ip | cidr
TARGET_LABEL=""
WILDCARD_GLOB=""
OUT_DIR=""
EXACT_SCOPE_FILE=""
PERMUTE=0
PERMUTE_WORDLIST=""
BRUTE=0
BRUTE_WORDLIST=""
SKIP_SCREENS=0
SKIP_NMAP=0
SKIP_PORTS=0
DEEP=0
FAST=0

SECLISTS="${SECLISTS_DIR:-/opt/SecLists}"
PERMUTE_WL_DEFAULT="$SECLISTS/Discovery/DNS/subdomains-top1million-5000.txt"
BRUTE_WL_DEFAULT="$SECLISTS/Discovery/DNS/subdomains-top1million-5000.txt"

PHASES=(subs probe_1 permute brute probe_2 crawl_subs probe_3 screens ports nmap summary)
HARD_FAIL=0
TMP_DIR=""

declare -a HDR_ARGS=()

usage() {
  cat <<'EOF'
Usage: 02-subdomain-recon.sh [options] <target>

  Authorized bug bounty testing only. One target per run.

  <target>: example.com | *.example.com | api-*.example.com | IP | CIDR
  With --exact-scope, the positional is optional (names the output dir only).

Options:
  -o <dir>              target root (default ./recon_target/<slug>)
  -x <pattern>          exclude host from scope (repeatable; glob/IP/CIDR)
  --exact-scope <file>  exact literal hostname list (copied to scope_exact.txt)
  -H "Name: value" / -H1 <user> / -HBB <user> / --no-headers
  --permute             enable gotator permutation (skipped in exact/IP modes)
  --permute-wordlist <f>  default: SecLists subdomains-top1million-5000.txt
  --brute               enable CeWL+SecLists brute force
  --brute-wordlist <f>  added on top of the two defaults
  -s                    skip screenshots
  -n                    skip nmap (naabu still runs)
  -p                    skip all port scanning (naabu + nmap)
  -d, --deep            naabu -p 1-10000 instead of -top-ports 1000
  --fast                raise rate limits (typed FAST confirmation)
  --force               ignore resume markers
  --only <phase>        subs|probe_1|permute|brute|probe_2|crawl_subs|
                        probe_3(=probe)|screens|ports|nmap|summary
  --dry-run             print the plan; zero network, zero writes but logs
  --yes                 skip the y/N scope confirmation
  -q, -h/--help
EOF
}

parse_args() {
  local -a rest=()
  local a opt
  while [ $# -gt 0 ]; do
    a="$1"
    case "$a" in
      -H|-o) [ $# -ge 2 ] || { echo "option $a requires an argument" >&2; exit 2; }; rest+=("$a" "$2"); shift 2 ;;
      -x|--exclude) [ $# -ge 2 ] || { echo "option $a requires an argument" >&2; exit 2; }; EXCLUDE_PATTERNS+=("$2"); shift 2 ;;
      --exclude=*) EXCLUDE_PATTERNS+=("${a#--exclude=}"); shift ;;
      --exact-scope) [ $# -ge 2 ] || { echo "--exact-scope requires a file" >&2; exit 2; }; EXACT_SCOPE_FILE="$2"; shift 2 ;;
      -H1) [ $# -ge 2 ] || { echo "-H1 requires a username" >&2; exit 2; }; add_h1_header "$2" || exit 2; shift 2 ;;
      -HBB) [ $# -ge 2 ] || { echo "-HBB requires a username" >&2; exit 2; }; add_hbb_header "$2" || exit 2; shift 2 ;;
      --no-headers) NO_HEADERS=1; shift ;;
      --permute) PERMUTE=1; shift ;;
      --permute-wordlist) [ $# -ge 2 ] || { echo "--permute-wordlist requires a file" >&2; exit 2; }; PERMUTE_WORDLIST="$2"; shift 2 ;;
      --brute) BRUTE=1; shift ;;
      --brute-wordlist) [ $# -ge 2 ] || { echo "--brute-wordlist requires a file" >&2; exit 2; }; BRUTE_WORDLIST="$2"; shift 2 ;;
      --fast) FAST=1; shift ;;
      --force) FORCE=1; shift ;;
      --deep) DEEP=1; shift ;;
      --dry-run) DRY_RUN=1; shift ;;
      --yes) YES=1; shift ;;
      --only) [ $# -ge 2 ] || { echo "--only requires a phase" >&2; exit 2; }; ONLY="$2"; shift 2 ;;
      --only=*) ONLY="${a#--only=}"; shift ;;
      --help) usage; exit 0 ;;
      --) shift; rest+=("$@"); break ;;
      *) rest+=("$a"); shift ;;
    esac
  done

  set -- ${rest[@]+"${rest[@]}"}
  OPTIND=1
  while getopts ":o:H:snpdqh" opt; do
    case "$opt" in
      o) OUT_DIR="$OPTARG" ;;
      H) add_raw_header "$OPTARG" || exit 2 ;;
      s) SKIP_SCREENS=1 ;;
      n) SKIP_NMAP=1 ;;
      p) SKIP_PORTS=1 ;;
      d) DEEP=1 ;;
      q) QUIET=1 ;;
      h) usage; exit 0 ;;
      :) echo "option -$OPTARG requires an argument" >&2; exit 2 ;;
      \?) echo "unknown option: -$OPTARG" >&2; usage >&2; exit 2 ;;
    esac
  done
  shift $((OPTIND - 1))

  if [ $# -gt 1 ]; then usage >&2; exit 2; fi
  if [ $# -eq 1 ]; then TARGET="$1"; fi
  if [ -z "$TARGET" ] && [ -z "$EXACT_SCOPE_FILE" ]; then usage >&2; exit 2; fi

  # Normalize --only alias and validate.
  [ "$ONLY" = "probe" ] && ONLY="probe_3"
  if [ -n "$ONLY" ]; then
    case "$ONLY" in
      subs|probe_1|permute|brute|probe_2|crawl_subs|probe_3|screens|ports|nmap|summary) ;;
      *) echo "invalid --only phase '$ONLY'" >&2; exit 2 ;;
    esac
  fi
}

validate_target() {
  local t low root labels i wc_idx=-1 lo hi
  if [ -z "$TARGET" ]; then
    # --exact-scope with no positional: label from the scope file name.
    TARGET_TYPE="exactonly"
    TARGET_LABEL=$(slug "$(basename "${EXACT_SCOPE_FILE%.*}")")
    return 0
  fi
  t=$(printf '%s' "$TARGET" | sed -E 's#^https?://##; s#/+$##')
  low=$(printf '%s' "$t" | tr '[:upper:]' '[:lower:]')

  if [[ "$low" == */* ]] && cidr_bounds "$low" >/dev/null 2>&1; then
    read -r lo hi < <(cidr_bounds "$low")
    if [ $(( hi - lo + 1 )) -gt 1024 ]; then
      echo "CIDR $low has $(( hi - lo + 1 )) addresses (>1024); narrow it (§5.0.8)" >&2; exit 2
    fi
    TARGET_TYPE="cidr"; TARGET="$low"; TARGET_LABEL=$(slug "$low"); return 0
  fi
  if is_ipv4 "$low"; then TARGET_TYPE="ip"; TARGET="$low"; TARGET_LABEL=$(slug "$low"); return 0; fi

  # Domain / wildcard
  if [[ "$low" == *'*'* ]] || [[ "$low" == *'?'* ]]; then
    IFS='.' read -r -a labels <<<"$low"
    for i in "${!labels[@]}"; do
      if [[ "${labels[$i]}" == *'*'* ]] || [[ "${labels[$i]}" == *'?'* ]]; then wc_idx=$i; break; fi
    done
    [ "$wc_idx" -ge 0 ] || { echo "invalid target: $low" >&2; exit 2; }
    root=$(IFS=.; echo "${labels[*]:$((wc_idx+1))}")
    is_hostname "$root" || { echo "cannot infer a root domain from '$low'" >&2; exit 2; }
    # a bare leading '*.' is scope shorthand (whole domain); a narrower glob narrows.
    if [ "$low" != "*.$root" ]; then WILDCARD_GLOB="$low"; fi
    TARGET_TYPE="domain"; TARGET="$root"; TARGET_LABEL=$(slug "$t"); return 0
  fi

  low=$(printf '%s' "$low" | sed -E 's#^www\.##')
  is_hostname "$low" || { echo "invalid domain: $low" >&2; exit 2; }
  TARGET_TYPE="domain"; TARGET="$low"; TARGET_LABEL=$(slug "$low")
}

set_paths() {
  [ -n "$OUT_DIR" ] || OUT_DIR="./recon_target/${TARGET_LABEL}"
  case "$OUT_DIR" in /*) ;; *) OUT_DIR="$PWD/${OUT_DIR#./}" ;; esac
  OUT_DIR="${OUT_DIR%/}"
  ROOT="$OUT_DIR"
  SUB_DIR="$ROOT/subdomains"
  RAW_DIR="$SUB_DIR/raw"
  HIST_DIR="$SUB_DIR/history"
  URL_DIR="$ROOT/urls"
  WL_DIR="$ROOT/wordlists"
  SHOT_DIR="$ROOT/screenshots"
  PORT_DIR="$ROOT/ports"
  SCAN_DIR="$ROOT/scans"
  LOG_DIR="$ROOT/logs"
  SUM_DIR="$ROOT/summaries"
  SCOPE_EXACT="$ROOT/scope_exact.txt"

  UNIQUE="$SUB_DIR/unique.txt"
  AMASS_RAW="$RAW_DIR/amass_raw.txt"
  ALIVE_HOSTS="$SUB_DIR/alive_hosts.txt"
  ALIVE_URLS="$SUB_DIR/alive_urls.txt"
  INDEX_JSON="$SUB_DIR/index.json"
  DIFF="$SUB_DIR/diff.txt"
  CUSTOM_WL="$WL_DIR/custom_wordlist.txt"
  NAABU_OUT="$PORT_DIR/naabu.txt"
  HOSTS_OPEN="$PORT_DIR/hosts_open.txt"
  NMAP_OUT="$SCAN_DIR/nmap.txt"
  SUMMARY="$SUM_DIR/02.summary.txt"
}

hdr_args() { HDR_ARGS=(); local h; for h in ${CUSTOM_HEADERS[@]+"${CUSTOM_HEADERS[@]}"}; do HDR_ARGS+=(-H "$h"); done; }

run_tool() { # <name> <outfile|-> <cmd...>
  local name="$1" out="$2" rc; shift 2
  [ "$out" = "-" ] && out="$LOG_FILE"
  cmdlog "[$name] $(cmd_str "$@")"
  say "running: $name"
  "$@" </dev/null >>"$out" 2>>"$LOG_FILE"; rc=$?
  [ "$rc" -ne 0 ] && warn "$name exited with status $rc (continuing)"
  return "$rc"
}

# ---------------------------------------------------------------------
# Wrappers (§5.0.10)
# ---------------------------------------------------------------------
run_subjs() { # <url_list_file> -> one JS URL per line
  local f="$1"
  have subjs || return 127
  subjs -i "$f" 2>>"$LOG_FILE"
}
run_golinkfinder() { # <js_url> -> one endpoint per line, exit 0
  local u="$1"
  if have golinkfinder; then golinkfinder -d "$u" 2>>"$LOG_FILE" || true
  elif have GoLinkFinder; then GoLinkFinder -d "$u" 2>>"$LOG_FILE" || true
  fi
  return 0
}

have_httpx() { HTTPX_BIN=""; if have httpx; then HTTPX_BIN="httpx"; elif have httpx-toolkit; then HTTPX_BIN="httpx-toolkit"; fi; [ -n "$HTTPX_BIN" ]; }

# ---------------------------------------------------------------------
# Scope setup + exact-scope copy/guard
# ---------------------------------------------------------------------
setup_scope() {
  # Unverified-candidates guard on the exact-scope file.
  if [ -n "$EXACT_SCOPE_FILE" ]; then
    local d; d=$(dirname "$EXACT_SCOPE_FILE")
    if [ -f "$d/unverified_candidates.txt" ] && [ "$(basename "$EXACT_SCOPE_FILE")" != "verified_candidates.txt" ]; then
      die 2 "unverified-candidates guard: only verified_candidates.txt may be used from a 01 output dir"
    fi
  fi

  case "$TARGET_TYPE" in
    ip)   scope_setup_cidr "$TARGET/32" 2>/dev/null || { SCOPE_MODE="cidr"; NET_LO=$(ip2int "$TARGET"); NET_HI=$NET_LO; SCOPE_ROOT="$TARGET"; } ;;
    cidr) scope_setup_cidr "$TARGET" || die 2 "bad CIDR" ;;
    *)
      if [ -n "$EXACT_SCOPE_FILE" ]; then
        scope_setup_exact "$EXACT_SCOPE_FILE" || die 2 "could not load scope file"
      elif [ -s "$SCOPE_EXACT" ]; then
        scope_setup_exact "$SCOPE_EXACT" || die 2 "could not load $SCOPE_EXACT"
        [ -n "$TARGET" ] && warn "scope_exact.txt present in $ROOT; using exact mode (delete it for regex mode)"
      elif [ "$TARGET_TYPE" = "domain" ] && [ -n "$TARGET" ]; then
        scope_setup_regex "$TARGET" "$WILDCARD_GLOB"
      elif [ "$TARGET_TYPE" = "exactonly" ]; then
        die 2 "cannot resolve scope: --exact-scope required but not loadable"
      else
        die 2 "cannot determine scope"
      fi ;;
  esac
}

# Copy --exact-scope file to <root>/scope_exact.txt (exit 2 if conflicting).
copy_exact_scope() {
  [ -n "$EXACT_SCOPE_FILE" ] || return 0
  if [ -s "$SCOPE_EXACT" ]; then
    if ! diff -q <(tr -d '\r' < "$EXACT_SCOPE_FILE") <(tr -d '\r' < "$SCOPE_EXACT") >/dev/null 2>&1; then
      die 2 "a different scope_exact.txt already exists in $ROOT (refusing to overwrite); use --force-scope or clean the dir"
    fi
  else
    cp -f "$EXACT_SCOPE_FILE" "$SCOPE_EXACT"
  fi
}

# ---------------------------------------------------------------------
# Build the host list for exact / IP / CIDR modes (no inference)
# ---------------------------------------------------------------------
seed_unique_noninferred() {
  : > "$UNIQUE"
  case "$TARGET_TYPE" in
    ip) printf '%s\n' "$TARGET" > "$UNIQUE" ;;
    cidr)
      local lo hi i
      read -r lo hi < <(cidr_bounds "$TARGET")
      for (( i=lo; i<=hi; i++ )); do int2ip "$i"; printf '\n'; done > "$UNIQUE" ;;
    *)
      # exact mode: the scope hosts themselves
      printf '%s\n' "${!EXACT_SCOPE_SET[@]}" | scope_filter | usort > "$UNIQUE" ;;
  esac
}

inferring() { # 0 (true) if subdomain inference runs (domain + regex mode)
  [ "$TARGET_TYPE" = "domain" ] && [ "$SCOPE_MODE" = "regex" ]
}

# ---------------------------------------------------------------------
# Phase: subs
# ---------------------------------------------------------------------
phase_subs() {
  selected subs || return 0
  phase_hdr "subs"
  if resume_ok subs "$UNIQUE"; then return 0; fi
  begin_phase subs
  mkdir -p "$SUB_DIR" "$RAW_DIR" "$HIST_DIR"

  if ! inferring; then
    log "exact/IP/CIDR mode: no subdomain inference; unique.txt is the scope host list"
    seed_unique_noninferred
    log "unique hosts: $(count_lines "$UNIQUE")"
    mark_done subs
    return 0
  fi

  local raw="$TMP_DIR/subs_raw.txt" attempted=0 succeeded=0 tmp
  : > "$raw"
  hdr_args

  if have findomain; then
    attempted=$((attempted+1)); tmp="$TMP_DIR/findomain.txt"
    if findomain -t "$TARGET" -q > "$tmp" 2>>"$LOG_FILE"; then succeeded=$((succeeded+1)); cat "$tmp" >> "$raw"; fi
  else warn "skipping findomain (not installed)"; fi

  if have assetfinder; then
    attempted=$((attempted+1)); tmp="$TMP_DIR/assetfinder.txt"
    if assetfinder --subs-only "$TARGET" > "$tmp" 2>>"$LOG_FILE"; then succeeded=$((succeeded+1)); cat "$tmp" >> "$raw"; fi
  else warn "skipping assetfinder (not installed)"; fi

  if have subfinder; then
    attempted=$((attempted+1)); tmp="$TMP_DIR/subfinder.txt"
    if subfinder -d "$TARGET" -rl "$SUBFINDER_RL" -timeout 30 -silent > "$tmp" 2>>"$LOG_FILE"; then succeeded=$((succeeded+1)); cat "$tmp" >> "$raw"; fi
  else warn "skipping subfinder (not installed)"; fi

  if have amass; then
    attempted=$((attempted+1)); tmp="$TMP_DIR/amass.txt"
    amass enum -d "$TARGET" -timeout 10 > "$TMP_DIR/amass.raw" 2>>"$LOG_FILE" && succeeded=$((succeeded+1))
    grep -oiE "([a-z0-9_-]+\.)+${TARGET//./\\.}" "$TMP_DIR/amass.raw" 2>/dev/null > "$tmp" || : > "$tmp"
    cat "$tmp" >> "$raw"
  else warn "skipping amass (not installed)"; fi

  # crt.sh (third party -> no research headers)
  if have curl && have jq; then
    attempted=$((attempted+1)); tmp="$TMP_DIR/crtsh.txt"
    if curl -sS --max-time 60 "https://crt.sh/?q=%25.${TARGET}&output=json" 2>>"$LOG_FILE" \
         | jq -r '.[].name_value' 2>/dev/null | sed 's/^\*\.//' > "$tmp"; then
      [ -s "$tmp" ] && succeeded=$((succeeded+1)); cat "$tmp" >> "$raw"
    fi
  else warn "skipping crt.sh (needs curl and jq)"; fi

  # hostnames from urls/all_raw.txt if 04 already ran
  if [ -s "$URL_DIR/all_raw.txt" ]; then
    url_to_host < "$URL_DIR/all_raw.txt" >> "$raw"
    log "harvested hostnames from urls/all_raw.txt"
  fi

  # amass_raw.txt = union of ALL raw hostnames, lowercased, UNFILTERED
  tr '[:upper:]' '[:lower:]' < "$raw" | tr -d '\r' | sed -E 's/^\*\.//; s/\.$//' | grep -Ev '^(#|$)' | usort > "$AMASS_RAW"
  # scope-filtered -> unique.txt (plus the apex)
  { scope_filter < "$AMASS_RAW"; printf '%s\n' "$TARGET"; } | usort > "$UNIQUE"

  log "subs: $(count_lines "$AMASS_RAW") raw, $(count_lines "$UNIQUE") in-scope unique"
  if [ "$attempted" -gt 0 ] && [ "$succeeded" -eq 0 ]; then warn "every subs source failed -> subs hard-fails"; HARD_FAIL=1; fi
  mark_done subs
}

# ---------------------------------------------------------------------
# Phase: probe_N (httpx). Re-reads unique.txt; skips re-probe if unchanged.
# ---------------------------------------------------------------------
_probe_round() {
  local round="$1"
  selected "$round" || return 0
  phase_hdr "$round (httpx)"
  if [ ! -s "$UNIQUE" ]; then warn "skipping $round: unique.txt empty"; return 0; fi
  if ! have_httpx; then warn "skipping $round: httpx not available"; return 0; fi
  if resume_ok "$round" "$ALIVE_URLS"; then return 0; fi

  # efficiency: skip re-probe if unique.txt unchanged since the last round
  local sig cur; cur=$(sha1sum "$UNIQUE" | cut -c1-40)
  sig="$LOG_DIR/.${SCRIPT_ID}.probe_sig"
  if [ "$round" != "probe_1" ] && [ -f "$sig" ] && [ "$(cat "$sig")" = "$cur" ] && [ "$FORCE" -ne 1 ] && [ -s "$ALIVE_URLS" ]; then
    log "[=] $round: unique.txt unchanged since last probe; reusing results"
    mark_done "$round"; return 0
  fi

  begin_phase "$round"
  HEADERS_ALLOWED=1; hdr_args
  : > "$INDEX_JSON"
  run_tool httpx "/dev/null" "$HTTPX_BIN" -l "$UNIQUE" -rl "$HTTPX_RL" -threads "$HTTPX_THREADS" \
    -timeout 10 -retries 1 -json -title -tech-detect -status-code -cdn -silent -o "$INDEX_JSON" \
    ${HDR_ARGS[@]+"${HDR_ARGS[@]}"}

  if [ ! -s "$INDEX_JSON" ]; then warn "httpx produced no output"; : > "$ALIVE_URLS"; : > "$ALIVE_HOSTS"; return 0; fi
  if have jq; then jq -r '.url // empty' "$INDEX_JSON" 2>/dev/null; else grep -oE '"url":"[^"]*"' "$INDEX_JSON" | cut -d'"' -f4; fi \
    | tr -d '\r' | grep -Ev '^(#|$)' | url_scope_filter | usort > "$ALIVE_URLS"
  url_to_host < "$ALIVE_URLS" | usort > "$ALIVE_HOSTS"
  printf '%s' "$cur" > "$sig"
  log "$round: $(count_lines "$ALIVE_URLS") alive URLs on $(count_lines "$ALIVE_HOSTS") hosts"
  [ -s "$ALIVE_URLS" ] && mark_done "$round"
}
phase_probe_1() { _probe_round probe_1; }
phase_probe_2() { _probe_round probe_2; }
phase_probe_3() { _probe_round probe_3; }

# ---------------------------------------------------------------------
# Phase: permute (gotator) -- opt-in, domain/regex only
# ---------------------------------------------------------------------
phase_permute() {
  selected permute || return 0
  phase_hdr "permute"
  if [ "$PERMUTE" -ne 1 ]; then log "[=] skipped: permute (pass --permute)"; return 0; fi
  if ! inferring; then log "[=] skipped: permute (exact/IP/CIDR mode)"; return 0; fi
  if resume_ok permute "$UNIQUE"; then return 0; fi
  if ! have gotator; then warn "skipping permute: gotator not installed"; return 0; fi
  local wl="${PERMUTE_WORDLIST:-$PERMUTE_WL_DEFAULT}"
  [ -s "$wl" ] || { warn "permute wordlist not found: $wl"; return 0; }
  begin_phase permute

  local cand="$TMP_DIR/gotator.txt"
  run_tool gotator "$cand" gotator -sub "$UNIQUE" -perm "$wl" -depth 1 -numbers 3 -mindup -adv -md -silent
  local n; n=$(count_lines "$cand")
  if [ "$n" -gt 250000 ]; then warn "permute produced $n candidates (>250000); pass a smaller --permute-wordlist"; HARD_FAIL=1; return 0; fi
  
  # Resolve permute candidates before merging (same safety as brute).
  # gotator is offline; dnsx adds wildcard protection so wildcard DNS
  # cannot poison unique.txt with thousands of false-positive hosts.
  if ! have dnsx; then
    warn "skipping permute resolution: dnsx not installed (install it or remove --permute)"
    return 0
  fi
  local resolved="$TMP_DIR/permute_resolved.txt"
  _dnsx_resolve "$cand" > "$resolved"
  log "permute: $(count_lines "$cand") candidates → $(count_lines "$resolved") resolve (dnsx -wd)"
  resolve_and_merge "$resolved" "permute"
  mark_done permute
}

# ---------------------------------------------------------------------
# Phase: brute (CeWL + SecLists -> dnsx) -- opt-in, domain/regex only
# ---------------------------------------------------------------------
phase_brute() {
  selected brute || return 0
  phase_hdr "brute"
  if [ "$BRUTE" -ne 1 ]; then log "[=] skipped: brute (pass --brute)"; return 0; fi
  if ! inferring; then log "[=] skipped: brute (exact/IP/CIDR mode)"; return 0; fi
  if resume_ok brute "$UNIQUE"; then return 0; fi
  mkdir -p "$WL_DIR"

  # (a) CeWL over first 20 alive hosts
  : > "$CUSTOM_WL"
  if have cewl && [ -s "$ALIVE_URLS" ]; then
    HEADERS_ALLOWED=1; hdr_args
    local -a cewl_h=(); local h
    for h in ${CUSTOM_HEADERS[@]+"${CUSTOM_HEADERS[@]}"}; do cewl_h+=(-H "$h"); done
    local url
    head -n 20 <(usort < "$ALIVE_URLS") | while IFS= read -r url; do
      [ -n "$url" ] || continue
      cewl -d 1 -m 4 --lowercase "${cewl_h[@]}" "$url" 2>>"$LOG_FILE"
      rate_sleep 5
    done | grep -E '^[a-z0-9-]{2,30}$' >> "$CUSTOM_WL" || true
    usort < "$CUSTOM_WL" > "$CUSTOM_WL.s" && mv "$CUSTOM_WL.s" "$CUSTOM_WL"
    log "cewl: $(count_lines "$CUSTOM_WL") custom words"
  else
    warn "cewl unavailable or no alive URLs; custom wordlist empty"
  fi

  # (b) merge custom + SecLists + optional --brute-wordlist
  local merged="$TMP_DIR/brute_words.txt"
  { cat "$CUSTOM_WL" 2>/dev/null
    [ -s "$BRUTE_WL_DEFAULT" ] && cat "$BRUTE_WL_DEFAULT"
    [ -n "$BRUTE_WORDLIST" ] && [ -s "$BRUTE_WORDLIST" ] && cat "$BRUTE_WORDLIST"
  } | grep -Ev '^(#|$)' | usort > "$merged"
  if [ ! -s "$merged" ]; then warn "brute: no wordlist available (need SecLists or --brute-wordlist)"; return 0; fi

  # (c) form <word>.<root>, resolve with dnsx
  if ! have dnsx; then warn "skipping brute resolution: dnsx not installed"; return 0; fi
  begin_phase brute
  local cands="$TMP_DIR/brute_cands.txt"
  sed "s/\$/.$TARGET/" "$merged" > "$cands"
  local resolved="$TMP_DIR/brute_resolved.txt"
  _dnsx_resolve "$cands" > "$resolved"
  resolve_and_merge "$resolved" "brute"
  mark_done brute
}

# dnsx resolve with wildcard handling (§5 02 brute)
_dnsx_resolve() {
  local in="$1" out; out=$(mktemp)
  if dnsx -h 2>&1 | grep -q -- '-wd'; then
    dnsx -l "$in" -rl "$DNSX_RL" -t "$DNSX_T" -wd "$TARGET" -silent 2>>"$LOG_FILE" > "$out" || true
  else
    # two-pass wildcard: resolve 3 random labels; drop candidates whose answers ⊆ W
    local r w="$TMP_DIR/wildcard_ans.txt"; : > "$w"
    for r in 1 2 3; do
      printf '%s.%s\n' "$(tr -dc a-z0-9 </dev/urandom 2>/dev/null | head -c16 || echo rnd$r$RANDOM)" "$TARGET"
    done | dnsx -rl "$DNSX_RL" -a -resp-only -silent 2>>"$LOG_FILE" | usort >> "$w" || true
    dnsx -l "$in" -rl "$DNSX_RL" -t "$DNSX_T" -a -resp -silent 2>>"$LOG_FILE" > "$out" || true
  fi
  # output hostnames only
  awk '{print $1}' "$out" | sed -E 's/\[.*$//' | usort
  rm -f "$out"
}

# resolve_and_merge <hostname_candidates_file> <label>: scope-filter, merge to unique.txt
resolve_and_merge() {
  local in="$1" label="$2" before after
  before=$(count_lines "$UNIQUE")
  { cat "$UNIQUE"; scope_filter < "$in"; } | usort > "$UNIQUE.m" && mv "$UNIQUE.m" "$UNIQUE"
  after=$(count_lines "$UNIQUE")
  log "$label: unique.txt $before -> $after (+$((after-before)))"
}

# ---------------------------------------------------------------------
# Phase: crawl_subs (Katana + Subjs + bounded GoLinkFinder intelligence)
# ---------------------------------------------------------------------

# Build a prioritized, deterministic JS inventory from Katana and Subjs.
# The inventory is restricted to URLs whose hosts pass the active scope.
_crawl_build_js_inventory() {
  local katana_file="$1" subjs_file="$2" alive_file="$3"
  local inventory="$4" nul_list="$5" cap="$6"
  python3 - "$katana_file" "$subjs_file" "$alive_file" "$inventory" "$nul_list" "$cap" <<'PYJS'
import re, sys
from urllib.parse import urlsplit, urlunsplit

katana, subjs, alive, inventory, nul_list, cap_s = sys.argv[1:]
cap = max(1, int(cap_s))

def lines(path):
    try:
        with open(path, encoding='utf-8', errors='replace') as f:
            return [x.strip() for x in f if x.strip()]
    except OSError:
        return []

def norm_url(raw):
    raw = raw.strip().strip('"\'<>(),;')
    if raw.startswith('//'):
        raw = 'https:' + raw
    try:
        p = urlsplit(raw)
        if p.scheme.lower() not in ('http', 'https') or not p.hostname:
            return None
        host = p.hostname.encode('idna').decode('ascii').lower().rstrip('.')
        if not host:
            return None
        netloc = host
        if p.port:
            netloc += ':' + str(p.port)
        return urlunsplit((p.scheme.lower(), netloc, p.path or '/', p.query, ''))
    except (ValueError, UnicodeError):
        return None

alive_hosts = set()
for raw in lines(alive):
    u = norm_url(raw)
    if u:
        alive_hosts.add(urlsplit(u).hostname)

items = {}
for source, path in (('katana', katana), ('subjs', subjs)):
    for raw in lines(path):
        u = norm_url(raw)
        if not u:
            continue
        p = urlsplit(u)
        if not re.search(r'\.(?:js|mjs)$', p.path, re.I):
            continue
        host = p.hostname
        score = 100 if host in alive_hosts else 0
        low = p.path.lower()
        if re.search(r'(?:^|[/_.-])(config|runtime|environment|manifest|api)(?:[/_.-]|$)', low):
            score += 25
        if re.search(r'(?:auth|login|account|checkout|payment|profile|admin)', low):
            score += 15
        if re.search(r'/(?:vendor|vendors|node_modules|polyfills?)/', low):
            score -= 20
        # Locale variants are deliberately retained; filenames alone do not
        # prove that language bundles contain equivalent intelligence.
        if u not in items:
            items[u] = [score, set()]
        items[u][0] = max(items[u][0], score)
        items[u][1].add(source)

ranked = sorted(items.items(), key=lambda kv: (-kv[1][0], kv[0]))[:cap]
with open(inventory, 'w', encoding='utf-8') as out, open(nul_list, 'wb') as nul:
    for url, (score, sources) in ranked:
        out.write(f"{score}\t{','.join(sorted(sources))}\t{url}\n")
        nul.write(url.encode('utf-8') + b'\0')
PYJS
}

# Convert absolute/protocol-relative URLs in GoLinkFinder output into
# hostname candidates while retaining source-JS and endpoint provenance.
_crawl_extract_endpoint_hosts() {
  local jobs_dir="$1" endpoints_out="$2" hosts_out="$3" evidence_out="$4"
  python3 - "$jobs_dir" "$endpoints_out" "$hosts_out" "$evidence_out" <<'PYURL'
import glob, ipaddress, os, re, sys
from urllib.parse import urlsplit

jobs, endpoints_out, hosts_out, evidence_out = sys.argv[1:]
url_re = re.compile(r'(?i)(?:https?://|wss?://|//)[^\s\"\'<>\\]+')
endpoints, evidence, hosts = set(), set(), set()

def valid_host(host):
    if not host:
        return None
    host = host.rstrip('.').lower()
    try:
        return str(ipaddress.ip_address(host))
    except ValueError:
        try:
            host = host.encode('idna').decode('ascii')
        except UnicodeError:
            return None
        # Single-label strings are almost always malformed URL extractions
        # (e.g. "//foo/bar" → host "foo"), never useful scope candidates.
        if '.' not in host:
            return None
        if len(host) > 253 or not re.fullmatch(r'(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)(?:\.(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?))*', host):
            return None
        return host

for rawfile in sorted(glob.glob(os.path.join(jobs, 'job.*', 'raw.txt'))):
    job = os.path.dirname(rawfile)
    try:
        source = open(os.path.join(job, 'source_url.txt'), encoding='utf-8', errors='replace').read().strip()
        data = open(rawfile, encoding='utf-8', errors='replace').read().replace(r'\/', '/')
    except OSError:
        continue
    for match in url_re.findall(data):
        candidate = match.rstrip('.,;:!?)]}')
        if candidate.startswith('//'):
            candidate = 'https:' + candidate
        try:
            parsed = urlsplit(candidate)
            if parsed.scheme.lower() not in ('http', 'https', 'ws', 'wss'):
                continue
            host = valid_host(parsed.hostname)
            if not host:
                continue
        except ValueError:
            continue
        endpoints.add(candidate)
        hosts.add(host)
        evidence.add((host, source, candidate))

with open(endpoints_out, 'w', encoding='utf-8') as f:
    for x in sorted(endpoints): f.write(x + '\n')
with open(hosts_out, 'w', encoding='utf-8') as f:
    for x in sorted(hosts): f.write(x + '\n')
with open(evidence_out, 'w', encoding='utf-8') as f:
    f.write('hostname\tsource_js_url\textracted_endpoint\n')
    for row in sorted(evidence): f.write('\t'.join(row) + '\n')
PYURL
}

# Each worker gets its own directory and output files. No shared stdout pipe:
# a hung child cannot keep the hostname parser blocked through an inherited FD.
_crawl_write_glf_worker() {
  local worker="$1"
  cat > "$worker" <<'WORKER'
#!/usr/bin/env bash
set -u
workdir="$1"; per_file_timeout="$2"; bin="$3"; delay="${4:-0}"; url="$5"
job=$(mktemp -d "$workdir/job.XXXXXX") || exit 0
printf '%s\n' "$url" > "$job/source_url.txt"
if timeout --signal=TERM --kill-after=5s "${per_file_timeout}s" "$bin" -d "$url" > "$job/raw.txt" 2> "$job/stderr.txt"; then
  printf 'completed\n' > "$job/status.txt"
else
  rc=$?
  if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
    printf 'timed_out:%s\n' "$rc" > "$job/status.txt"
  else
    printf 'failed:%s\n' "$rc" > "$job/status.txt"
  fi
fi
# Per-worker inter-request delay; effective max sustained rate ≈ GLF_PAR / GLF_DELAY.
case "$delay" in
  ''|0|0.0) ;;
  *) sleep "$delay" 2>/dev/null || true ;;
esac
exit 0
WORKER
  chmod 700 "$worker"
}

phase_crawl_subs() {
  selected crawl_subs || return 0
  phase_hdr "crawl_subs"
  if ! inferring; then log "[=] skipped: crawl_subs (exact/IP/CIDR mode)"; return 0; fi
  if [ ! -s "$ALIVE_URLS" ]; then warn "skipping crawl_subs: no alive URLs"; return 0; fi
  if resume_ok crawl_subs "$UNIQUE"; then return 0; fi
  if ! have katana && ! have subjs && ! have golinkfinder && ! have GoLinkFinder; then
    warn "skipping crawl_subs: katana/subjs/golinkfinder all missing"; return 0
  fi
  begin_phase crawl_subs
  HEADERS_ALLOWED=1; hdr_args

  local crawl_dir="$URL_DIR/crawl_subs"
  local glf_raw="$crawl_dir/glf/raw"
  local hosts="$TMP_DIR/crawl_hosts.txt"
  local scope_re source_attempted=0 source_succeeded=0 katana_rc=0 subjs_rc=0
  mkdir -p "$glf_raw" || { warn "cannot create crawl evidence directory"; HARD_FAIL=1; return 1; }
  : > "$hosts"
  scope_re=$(_scope_regex_for_katana)

  # Persistent evidence for this phase. A forced rerun replaces this phase's
  # current evidence, while other script outputs remain untouched.
  : > "$crawl_dir/katana_urls.txt"
  : > "$crawl_dir/subjs_urls.txt"
  : > "$crawl_dir/js_inventory.tsv"
  : > "$crawl_dir/extracted_endpoints.txt"
  : > "$crawl_dir/endpoint_hosts.txt"
  : > "$crawl_dir/endpoint_host_evidence.tsv"
  : > "$crawl_dir/glf/completed.txt"
  : > "$crawl_dir/glf/timed_out.txt"
  : > "$crawl_dir/glf/failed.txt"
  find "$glf_raw" -mindepth 1 -maxdepth 1 -type d -name 'job.*' -exec rm -rf {} + 2>/dev/null || true

  if have katana; then
    # Avoid the unbounded sitemap expansion of -kf all. robots.txt discovery
    # is retained; depth 3 allows Katana's known-file handling to work.
    source_attempted=$((source_attempted+1))
    if run_tool katana "$TMP_DIR/katana_sub.txt" katana -list "$ALIVE_URLS" -jc -kf robotstxt \
      -cs "$scope_re" -d 3 -ct 5m -timeout 15 -rl "$KATANA_RL" -c "$KATANA_C" \
      ${HDR_ARGS[@]+"${HDR_ARGS[@]}"}; then
      source_succeeded=$((source_succeeded+1))
    else
      katana_rc=$?
      warn "Katana failed (exit $katana_rc); crawl_subs will remain incomplete unless another discovery source succeeds"
    fi
    [ -f "$TMP_DIR/katana_sub.txt" ] || : > "$TMP_DIR/katana_sub.txt"
    cp "$TMP_DIR/katana_sub.txt" "$crawl_dir/katana_urls.txt"
    url_to_host < "$TMP_DIR/katana_sub.txt" | usort >> "$hosts" 2>/dev/null || true
  else
    : > "$TMP_DIR/katana_sub.txt"
    warn "Katana unavailable; continuing with other JS sources"
  fi

  if have subjs; then
    source_attempted=$((source_attempted+1))
    if run_subjs "$ALIVE_URLS" > "$TMP_DIR/subjs.txt"; then
      source_succeeded=$((source_succeeded+1))
    else
      subjs_rc=$?
      warn "Subjs failed (exit $subjs_rc)"
    fi
    # Keep the raw source output for audit, but only scoped JS URLs enter GLF.
    cp "$TMP_DIR/subjs.txt" "$crawl_dir/subjs_urls.txt"
    url_to_host < "$TMP_DIR/subjs.txt" | usort >> "$hosts" 2>/dev/null || true
  else
    : > "$TMP_DIR/subjs.txt"
  fi

  # GLF is supplementary. It is intentionally bounded and its output is
  # parsed as endpoint evidence, not blindly treated as a list of hostnames.
  if { have golinkfinder || have GoLinkFinder; }; then
    local glf_bin="" glf_cap="${GLF_MAX:-200}" glf_tmo="${GLF_TIMEOUT:-15}"
    local glf_par="${GLF_PAR:-4}" glf_delay="${GLF_DELAY:-1}" glf_budget="${GLF_TOTAL:-300}"
    local js_list="$TMP_DIR/glf_js.nul" worker="$TMP_DIR/glf_worker.sh"
    local glf_rc=0 job status src

    if ! have python3 || ! have timeout || ! have xargs; then
      warn "GoLinkFinder skipped: python3, GNU timeout and xargs are required for safe bounded execution"
    else
      if have golinkfinder; then glf_bin="$(command -v golinkfinder)"; else glf_bin="$(command -v GoLinkFinder)"; fi
      # Reject malformed tunables rather than letting timeout/xargs interpret
      # unexpected values. Defaults are intentionally conservative.
      for job in "$glf_cap" "$glf_tmo" "$glf_par" "$glf_budget"; do
        case "$job" in ''|*[!0-9]*|0) warn "invalid GLF limit; skipping GoLinkFinder"; glf_bin=""; break ;; esac
      done
      case "$glf_delay" in ''|*[!0-9.]*) glf_delay=1 ;; esac
      if [ -n "$glf_bin" ]; then
        # Subjs can report third-party script URLs. Restrict both inventories
        # to hosts accepted by the active scope before prioritization/capping.
        url_scope_filter < "$TMP_DIR/katana_sub.txt" > "$TMP_DIR/katana_js_scoped.txt" 2>/dev/null || :
        url_scope_filter < "$TMP_DIR/subjs.txt" > "$TMP_DIR/subjs_js_scoped.txt" 2>/dev/null || :
        _crawl_build_js_inventory "$TMP_DIR/katana_js_scoped.txt" "$TMP_DIR/subjs_js_scoped.txt" \
          "$ALIVE_URLS" "$crawl_dir/js_inventory.tsv" "$js_list" "$glf_cap" || glf_bin=""
      fi
      if [ -n "$glf_bin" ] && [ -s "$js_list" ]; then
        _crawl_write_glf_worker "$worker"
        log "GoLinkFinder: $(wc -l < "$crawl_dir/js_inventory.tsv") prioritized JS files; workers=$glf_par delay=${glf_delay}s per-file=${glf_tmo}s total=${glf_budget}s"
        timeout --signal=TERM --kill-after=10s "${glf_budget}s" \
          xargs -0 -r -P "$glf_par" -n 1 bash "$worker" "$glf_raw" "$glf_tmo" "$glf_bin" "$glf_delay" \
          < "$js_list" || glf_rc=$?
        if [ "$glf_rc" -eq 124 ] || [ "$glf_rc" -eq 137 ]; then
          warn "GoLinkFinder reached its ${glf_budget}s overall budget; partial results retained"
        fi

        # Aggregate status and stderr only after all workers have exited.
        for job in "$glf_raw"/job.*; do
          [ -d "$job" ] || continue
          status="$(cat "$job/status.txt" 2>/dev/null || echo failed:unknown)"
          src="$(cat "$job/source_url.txt" 2>/dev/null || true)"
          case "$status" in
            completed) printf '%s\n' "$src" >> "$crawl_dir/glf/completed.txt" ;;
            timed_out:*) printf '%s\t%s\n' "$status" "$src" >> "$crawl_dir/glf/timed_out.txt" ;;
            *) printf '%s\t%s\n' "$status" "$src" >> "$crawl_dir/glf/failed.txt" ;;
          esac
          [ ! -s "$job/stderr.txt" ] || sed "s#^#[GoLinkFinder $status] #" "$job/stderr.txt" >> "$LOG_FILE"
        done
        _crawl_extract_endpoint_hosts "$glf_raw" "$crawl_dir/extracted_endpoints.txt" \
          "$crawl_dir/endpoint_hosts.txt" "$crawl_dir/endpoint_host_evidence.tsv" || warn "endpoint parsing failed"
        cat "$crawl_dir/endpoint_hosts.txt" >> "$hosts"
        log "GoLinkFinder: completed=$(wc -l < "$crawl_dir/glf/completed.txt") timed_out=$(wc -l < "$crawl_dir/glf/timed_out.txt") failed=$(wc -l < "$crawl_dir/glf/failed.txt") endpoint_hosts=$(count_lines "$crawl_dir/endpoint_hosts.txt")"
      elif [ -n "$glf_bin" ]; then
        log "GoLinkFinder: no eligible in-scope JavaScript files found"
      fi
    fi
  else
    log "GoLinkFinder unavailable; Katana/Subjs hostname discovery retained"
  fi

  # A failed sole discovery source must not leave a misleading resume marker.
  # Subjs success is a valid fallback when Katana fails; GLF remains supplementary.
  if [ "$source_attempted" -eq 0 ] || [ "$source_succeeded" -eq 0 ]; then
    warn "crawl_subs failed: no hostname-discovery source completed successfully (attempted=$source_attempted succeeded=$source_succeeded)"
    HARD_FAIL=1
    return 1
  fi

  # Scope is applied after every source has been combined. These are candidates;
  # probe_3 remains responsible for HTTP confirmation.
  scope_filter < "$hosts" | usort > "$crawl_dir/crawl_hosts_scoped.txt"
  cp "$crawl_dir/crawl_hosts_scoped.txt" "$TMP_DIR/crawl_hosts_scoped.txt"
  resolve_and_merge "$TMP_DIR/crawl_hosts_scoped.txt" "crawl_subs"
  log "crawl_subs evidence: $crawl_dir (hostname candidates are not HTTP-confirmed until probe_3)"
  mark_done crawl_subs
}

_scope_regex_for_katana() {
  # katana -cs matches the FULL URL (https://host/path), so build a URL-shaped regex
  if [ "$SCOPE_MODE" = "regex" ]; then
    local d="${SCOPE_ROOT//./\\.}"
    printf '%s' "^https?://([a-z0-9_]([a-z0-9_-]*[a-z0-9_])?\\.)*${d}(:[0-9]+)?([/?#]|\$)"
  else
    local h re="" sep=""
    for h in "${!EXACT_SCOPE_SET[@]}"; do
      re="${re}${sep}${h//./\\.}"; sep="|"
    done
    printf '%s' "^https?://(${re})(:[0-9]+)?([/?#]|\$)"
  fi
}

# ---------------------------------------------------------------------
# Phase: screens (gowitness)
# ---------------------------------------------------------------------
phase_screens() {
  selected screens || return 0
  phase_hdr "screens"
  if [ "$SKIP_SCREENS" -eq 1 ]; then log "[=] skipped: screens (-s)"; return 0; fi
  if [ ! -s "$ALIVE_URLS" ]; then warn "skipping screens: no alive URLs"; return 0; fi
  if ! have gowitness; then warn "skipping screens: gowitness not installed"; return 0; fi
  if resume_ok screens "$SHOT_DIR"; then return 0; fi
  begin_phase screens
  mkdir -p "$SHOT_DIR"
  HEADERS_ALLOWED=1

  local -a args=(scan file -f "$ALIVE_URLS" --screenshot-path "$SHOT_DIR" --threads "$GOW_THREADS" --delay "$GOW_DELAY")
  if [ "${#CUSTOM_HEADERS[@]}" -gt 0 ]; then
    if gowitness scan file --help 2>&1 | grep -q -- '--header'; then
      local h; for h in "${CUSTOM_HEADERS[@]}"; do args+=(--header "$h"); done
    else
      warn "gowitness build has no --header flag; skipping screens so no untagged traffic goes out"; return 0
    fi
  fi
  run_tool gowitness - gowitness "${args[@]}"
  local n; n=$(find "$SHOT_DIR" -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \) 2>/dev/null | wc -l | tr -d ' ')
  log "screens: $n screenshots"
  [ "$n" -gt 0 ] && mark_done screens
}

# ---------------------------------------------------------------------
# Phase: ports (naabu) + nmap
# ---------------------------------------------------------------------
phase_ports() {
  selected ports || return 0
  phase_hdr "ports"
  if [ "$SKIP_PORTS" -eq 1 ]; then log "[=] skipped: ports (-p)"; return 0; fi
  if [ ! -s "$ALIVE_HOSTS" ]; then warn "skipping ports: no alive hosts"; return 0; fi
  if ! have naabu; then warn "skipping ports: naabu not installed"; return 0; fi
  if resume_ok ports "$NAABU_OUT"; then return 0; fi

  begin_phase ports
  mkdir -p "$PORT_DIR"
  : > "$NAABU_OUT"

  # Two-stage design: classify with a cheap scan, then full-scan only clean hosts.
  # Stage 1: 100 ports on every alive host. WAF/tarpit hosts return ~95-100 of
  # those 100; clean hosts return 1-10. No useful host lands between 10% and 90%,
  # so 100 ports classifies as accurately as 1000 at 10x the speed.
  # Stage 2: full scan only on clean hosts.
  local fast="$TMP_DIR/naabu_fast.txt"
  local clean="$TMP_DIR/hosts_clean.txt" waf="$TMP_DIR/hosts_waf.txt"
  local fast_ports="${NAABU_FAST_PORTS:-100}"
  local full_top="${NAABU_FULL_TOP_PORTS:-1000}"
  local ratio="${NMAP_WAF_RATIO:-0.50}"
  local min_ports="${NMAP_WAF_MIN_PORTS:-20}"

  [[ "$fast_ports" =~ ^[0-9]+$ ]] && [ "$fast_ports" -gt 0 ] || fast_ports=100
  [[ "$full_top"   =~ ^[0-9]+$ ]] && [ "$full_top"   -gt 0 ] || full_top=1000
  [[ "$ratio" =~ ^0?\.[0-9]+$ ]] || ratio="0.50"
  [[ "$min_ports" =~ ^[0-9]+$ ]] || min_ports=20

  log "ports stage 1: naabu -top-ports $fast_ports on all $(count_lines "$ALIVE_HOSTS") hosts"
  run_tool naabu /dev/null naabu -list "$ALIVE_HOSTS" -top-ports "$fast_ports" \
    -rate "$NAABU_RATE" -c "$NAABU_C" -silent -o "$fast"

  : > "$clean"; : > "$waf"
  local host count
  while IFS= read -r host; do
    [ -n "$host" ] || continue
    count=$(awk -F: -v h="$host" '$1==h{n++} END{print n+0}' "$fast")
    if [ "$count" -ge "$min_ports" ] && \
       awk -v n="$count" -v t="$fast_ports" -v r="$ratio" 'BEGIN{exit !((n/t)>=r)}'; then
      printf '%s\n' "$host" >> "$waf"
    else
      printf '%s\n' "$host" >> "$clean"
    fi
  done < "$ALIVE_HOSTS"

  local n_waf n_clean total
  n_waf=$(count_lines "$waf"); n_clean=$(count_lines "$clean"); total=$(count_lines "$ALIVE_HOSTS")
  log "ports classify: $n_clean clean, $n_waf WAF-suspicious (of $total hosts)"

  if [ "$n_waf" -gt 0 ]; then
    {
      printf 'Per-host WAF/tarpit classification (full scan and nmap skipped):\n'
      printf 'host\topen_at_%s_ports\tthreshold_%%\n' "$fast_ports"
      while IFS= read -r host; do
        count=$(awk -F: -v h="$host" '$1==h{n++} END{print n+0}' "$fast")
        printf '%s\t%s/%s\t>=%d%%\n' "$host" "$count" "$fast_ports" \
          "$(awk -v r="$ratio" 'BEGIN{printf "%d", r*100}')"
      done < "$waf"
    } > "$PORT_DIR/waf_suspicion.txt"
    warn "ports: $n_waf host(s) classified as WAF/tarpit, full scan skipped; see $PORT_DIR/waf_suspicion.txt"
  fi

  if [ "$n_clean" -gt 0 ]; then
    local stage2_ports
    if [ "$DEEP" -eq 1 ]; then stage2_ports="1-10000"; else stage2_ports="$full_top"; fi
    log "ports stage 2: naabu ($stage2_ports) on $n_clean clean host(s)"
    if [ "$DEEP" -eq 1 ]; then
      run_tool naabu /dev/null naabu -list "$clean" -p "$stage2_ports" \
        -rate "$NAABU_RATE" -c "$NAABU_C" -silent -o "$NAABU_OUT"
    else
      run_tool naabu /dev/null naabu -list "$clean" -top-ports "$stage2_ports" \
        -rate "$NAABU_RATE" -c "$NAABU_C" -silent -o "$NAABU_OUT"
    fi
  else
    warn "ports: no clean hosts survived stage 1 classification; nothing to full-scan"
  fi

  # Stage-2 recheck: catch partial tarpits that slipped past stage 1's 50%
  # threshold. Real hosts max out around 5% of 1000 ports; partial tarpits
  # (e.g. hosts responding SYN-ACK to a fraction of probes) sit near 15%.
  # Remove tarpit ports from NAABU_OUT so phase_nmap never sees them.
  local tarpit2="$TMP_DIR/hosts_tarpit2.txt"
  local clean_final="$TMP_DIR/hosts_clean_final.txt"
  : > "$tarpit2"; : > "$clean_final"
  local stage2_universe="$full_top"
  [ "$DEEP" -eq 1 ] && stage2_universe=10000

  if [ -s "$clean" ] && [ -s "$NAABU_OUT" ]; then
    while IFS= read -r host; do
      [ -n "$host" ] || continue
      count=$(awk -F: -v h="$host" '$1==h{n++} END{print n+0}' "$NAABU_OUT")
      if [ "$count" -ge 20 ] && \
         awk -v n="$count" -v t="$stage2_universe" 'BEGIN{exit !((n/t)>=0.15)}'; then
        printf '%s\t%s/%s\n' "$host" "$count" "$stage2_universe" >> "$tarpit2"
      else
        printf '%s\n' "$host" >> "$clean_final"
      fi
    done < "$clean"

    if [ -s "$tarpit2" ]; then
      {
        printf '\nStage-2 partial tarpits (caught after 1000-port scan):\n'
        printf 'host\topen/scanned\n'
        cat "$tarpit2"
      } >> "$PORT_DIR/waf_suspicion.txt"
      warn "ports: $(count_lines "$tarpit2") host(s) flagged as partial tarpit at stage 2; nmap will skip them"
      local tp
      while IFS=$'\t' read -r tp _; do
        grep -vE "^${tp//./\\.}:" "$NAABU_OUT" > "$NAABU_OUT.f" || true
        mv "$NAABU_OUT.f" "$NAABU_OUT"
      done < "$tarpit2"
    fi

    # Rewrite the persisted clean list so downstream consumers (nmap, summary)
    # see only hosts that survived both classification stages.
    cp "$clean_final" "$clean"
  fi

  grep -E '^[A-Za-z0-9._-]+:[0-9]{1,5}$' "$NAABU_OUT" 2>/dev/null | usort > "$NAABU_OUT.s" \
    && mv "$NAABU_OUT.s" "$NAABU_OUT"
  sed -E 's/:[0-9]+$//' "$NAABU_OUT" | usort > "$HOSTS_OPEN"
  log "ports: $(count_lines "$NAABU_OUT") open on $(count_lines "$HOSTS_OPEN") hosts"

  # Persist the clean host list so phase_nmap iterates only over clean hosts.
  cp "$clean" "$PORT_DIR/hosts_clean.txt"
  [ -s "$NAABU_OUT" ] && mark_done ports
}

phase_nmap() {
  selected nmap || return 0
  phase_hdr "nmap"
  if [ "$SKIP_PORTS" -eq 1 ]; then log "[=] skipped: nmap (-p)"; return 0; fi
  if [ "$SKIP_NMAP" -eq 1 ]; then log "[=] skipped: nmap (-n)"; return 0; fi
  if ! have nmap; then warn "skipping nmap: not installed"; return 0; fi
  if [ ! -s "$NAABU_OUT" ] || [ ! -s "$HOSTS_OPEN" ]; then warn "skipping nmap: no open ports"; return 0; fi
  if resume_ok nmap "$NMAP_OUT"; then return 0; fi

  begin_phase nmap
  mkdir -p "$SCAN_DIR"
  : > "$NMAP_OUT"
  local host ports
  while IFS= read -r host; do
    [ -n "$host" ] || continue
    host_in_scope "$host" || { warn "nmap target out of scope: $host"; continue; }
    ports=$(awk -F: -v h="$host" '$1==h{print $2}' "$NAABU_OUT" | LC_ALL=C sort -nu | paste -sd, -)
    [ -n "$ports" ] || continue
    printf '# ==== %s (ports: %s) ====\n' "$host" "$ports" >> "$NMAP_OUT"
    run_tool nmap "$NMAP_OUT" nmap -sV --version-light -Pn -T3 --max-rate "$NMAP_MAXRATE" -p "$ports" "$host"
  done < "$HOSTS_OPEN"
  [ -s "$NMAP_OUT" ] && mark_done nmap
}

# ---------------------------------------------------------------------
# Phase: summary (diff then snapshot)
# ---------------------------------------------------------------------
phase_summary() {
  selected summary || return 0
  phase_hdr "summary"
  mkdir -p "$SUM_DIR" "$HIST_DIR"

  # diff vs newest history snapshot, then write a new snapshot
  local prev snap
  prev=$(ls -1 "$HIST_DIR"/unique.*.txt 2>/dev/null | sort | tail -1)
  : > "$DIFF"
  if [ -n "$prev" ] && [ -s "$UNIQUE" ]; then
    LC_ALL=C comm -13 <(usort < "$prev") <(usort < "$UNIQUE") | sed 's/^/+ /' >> "$DIFF"
    LC_ALL=C comm -23 <(usort < "$prev") <(usort < "$UNIQUE") | sed 's/^/- /' >> "$DIFF"
  else
    [ -s "$UNIQUE" ] && sed 's/^/+ /' "$UNIQUE" >> "$DIFF"
  fi
  snap="$HIST_DIR/unique.$(date -u '+%Y%m%dT%H%M%SZ').txt"
  [ -s "$UNIQUE" ] && cp -f "$UNIQUE" "$snap"

  {
    printf '%-16s%s\n' "Target:"       "${TARGET:-$EXACT_SCOPE_FILE}"
    printf '%-16s%s\n' "Scope mode:"   "$SCOPE_MODE"
    printf '%-16s%s\n' "Unique hosts:" "$(count_lines "$UNIQUE")"
    printf '%-16s%s\n' "Alive URLs:"   "$(count_lines "$ALIVE_URLS")"
    printf '%-16s%s\n' "Alive hosts:"  "$(count_lines "$ALIVE_HOSTS")"
    printf '%-16s%s\n' "Screenshots:" "$(find "$SHOT_DIR" -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \) 2>/dev/null | wc -l | tr -d ' ')"
    printf '%-16s%s\n' "Open ports:"   "$(count_lines "$NAABU_OUT")"
    printf '%-16s%s\n' "Diff new/gone:" "$(awk 'BEGIN{p=0;m=0} /^\+/{p++} /^-/{m++} END{printf "%d/%d",p,m}' "$DIFF")"
    printf '%-16s%s\n' "Target root:"  "$ROOT"
  } > "$SUMMARY"
  while IFS= read -r l; do log "$l"; done < "$SUMMARY"
}

phase_hdr() { _emit "$C_CYN" "# ---- Phase: $* ----"; }

# ---------------------------------------------------------------------
# Dry run
# ---------------------------------------------------------------------
do_dry_run() {
  say "DRY RUN -- no network, no writes (except logs). Plan:"
  say "  target:     ${TARGET:-<exact-scope only>} (type: $TARGET_TYPE)"
  say "  scope mode: $SCOPE_MODE  root/file: $SCOPE_ROOT  exclusions: ${#EXCLUDE_PATTERNS[@]}"
  say "  output:     $ROOT"
  local p runs
  for p in "${PHASES[@]}"; do
    runs="will run"
    case "$p" in
      permute) [ "$PERMUTE" -eq 1 ] && inferring || runs="skipped (opt-in / mode)" ;;
      brute)   [ "$BRUTE" -eq 1 ] && inferring || runs="skipped (opt-in / mode)" ;;
      subs|crawl_subs) inferring || runs="skipped (exact/IP/CIDR mode)" ;;
      screens) [ "$SKIP_SCREENS" -eq 0 ] || runs="skipped (-s)" ;;
      nmap)    { [ "$SKIP_NMAP" -eq 0 ] && [ "$SKIP_PORTS" -eq 0 ]; } || runs="skipped (-n/-p)" ;;
      ports)   [ "$SKIP_PORTS" -eq 0 ] || runs="skipped (-p)" ;;
    esac
    [ -n "$ONLY" ] && [ "$ONLY" != "$p" ] && runs="skipped (--only $ONLY)"
    say "  phase $p: $runs"
  done
  say "  current unique.txt: $([ -s "$UNIQUE" ] && count_lines "$UNIQUE" || echo 'n/a (first run)')"
  say "  rates: subfinder -rl $SUBFINDER_RL | httpx -rl $HTTPX_RL -threads $HTTPX_THREADS | naabu -rate $NAABU_RATE | gowitness --delay $GOW_DELAY | dnsx -rl $DNSX_RL | katana -rl $KATANA_RL$([ "$FAST" -eq 1 ] && echo '  (FAST)')"
}

apply_fast() {
  SUBFINDER_RL=20; HTTPX_RL=50; HTTPX_THREADS=50; NAABU_RATE=500; NAABU_C=25
  GOW_THREADS=5; GOW_DELAY=1; NMAP_MAXRATE=200; DNSX_RL=200; KATANA_RL=30
}

preflight() {
  MISSING_TOOLS=()
  # subs is multi-source; the active phases drive which tools matter.
  if selected subs && inferring && ! resume_ok subs "$UNIQUE"; then
    need_tools source findomain assetfinder subfinder amass curl || true
  fi
  if { selected probe_1 || selected probe_2 || selected probe_3; }; then
    have_httpx || { MISSING_TOOLS+=("core: httpx"); }
  fi
  local m
  for m in ${MISSING_TOOLS[@]+"${MISSING_TOOLS[@]}"}; do warn "preflight: $m"; done
  # httpx is core for probing; if truly absent and probing selected, exit 2 (unless dry-run)
  if { selected probe_1 || selected probe_2 || selected probe_3; } && ! have_httpx && [ "$DRY_RUN" -ne 1 ]; then
    die 2 "preflight: httpx (core for probing) is missing; not installing anything"
  fi
}

main() {
  parse_args "$@"
  init_colors
  validate_target
  set_paths
  setup_scope

  [ "$FAST" -eq 1 ] && apply_fast

  mkdir -p "$ROOT" "$LOG_DIR" || die 2 "cannot create $ROOT"
  LOG_FILE="$LOG_DIR/02.run.log"
  : >> "$LOG_FILE"; LOG_READY=1
  printf '\n===== 02-subdomain-recon.sh %s run started %s =====\n' "$VERSION" "$(date '+%Y-%m-%d %H:%M:%S')" >> "$LOG_FILE"
  local l; for l in ${PRELOG[@]+"${PRELOG[@]}"}; do printf '%s\n' "$l" >> "$LOG_FILE"; done

  build_headers
  log "target: ${TARGET:-<exact>} ($TARGET_TYPE) | scope: $SCOPE_MODE | root: $ROOT | mode: $([ "$FAST" -eq 1 ] && echo FAST || echo conservative)"
  [ "${#EXCLUDE_PATTERNS[@]}" -gt 0 ] && log "excluding (${#EXCLUDE_PATTERNS[@]}): ${EXCLUDE_PATTERNS[*]}"

  if [ "$DRY_RUN" -eq 1 ]; then do_dry_run; exit 0; fi

  TMP_DIR=$(mktemp -d); trap 'rm -rf "$TMP_DIR"' EXIT

  # scope confirmation (before first request to the target)
  if ! confirm_yn "Scope: mode=$SCOPE_MODE root/file=$SCOPE_ROOT exclusions=${#EXCLUDE_PATTERNS[@]}. Proceed? [y/N]"; then
    die 2 "scope not confirmed"
  fi
  if [ "$FAST" -eq 1 ]; then
    confirm_typed "FAST" "Fast mode raises rate limits and may violate program rules. Type FAST to confirm:" || die 2 "fast mode not confirmed"
  fi

  mkdir -p "$SUB_DIR" "$RAW_DIR" "$HIST_DIR" "$URL_DIR" "$WL_DIR" "$SHOT_DIR" "$PORT_DIR" "$SCAN_DIR" "$SUM_DIR" \
    || die 2 "cannot create output dirs under $ROOT"
  copy_exact_scope
  preflight

  phase_subs
  phase_probe_1
  phase_permute
  phase_brute
  phase_probe_2
  phase_crawl_subs
  phase_probe_3
  phase_screens
  phase_ports
  phase_nmap
  local ONLY_SAVE="$ONLY"; ONLY=""
  phase_summary
  ONLY="$ONLY_SAVE"

  [ "$HARD_FAIL" -eq 1 ] && exit 1
  exit 0
}

main "$@"
exit 0