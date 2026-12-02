#!/usr/bin/env bash
# =====================================================================
# Authorized bug bounty testing only.
# =====================================================================
#
# 00-pipeline-runner.sh - loop 02 and 04 (and, opt-in, 03 and 07) across
# every asset in a scope file, SEQUENTIALLY, with one batch-level scope
# confirmation.  Group E.  Script id: 00.
#
# 05, 06, 08, 09, 10 are never invoked by 00.
# =====================================================================

set -uo pipefail

VERSION="2.0.0"
SCRIPT_ID="00"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./reconlib.sh
. "$SCRIPT_DIR/reconlib.sh"

S02="$SCRIPT_DIR/02-subdomain-recon.sh"
S03="$SCRIPT_DIR/03-cloud-asset-recon.sh"
S04="$SCRIPT_DIR/04-archive-url-recon.sh"
S07="$SCRIPT_DIR/07-endpoint-bruteforce.sh"

SCOPE_FILE=""
BASE_DIR=""
EXACT=0
INCLUDE_CLOUD=0
INCLUDE_NOISY=0
KEYWORDS_MAP=""
GLOBAL_KEYWORDS=""
RATE=""
VERIFY=0
NO_PORTS=0; NO_SCREENS=0; NO_NMAP=0
declare -a EXCLUDE_PATHS=()
FS_SIZE=""

usage() {
  cat <<'EOF'
Usage: 00-pipeline-runner.sh [options] <scope_file>

  Loops 02 + 04 (and opt-in 03, 07) over every target in <scope_file>,
  one at a time. <scope_file>: one target per line (#/blank ignored).

Options:
  --exact                 treat the whole file as exact mode: lines are
                          grouped by registrable root; one 02/04 run per root
  -o <base_dir>           base output dir (default ./recon_target)
  --include-cloud         also run 03 per target
  --include-noisy         also run 07 per target (typed batch confirmation)
  --keywords-map <file>   CSV: target,keyword1;keyword2  (for 03)
  -k <keyword list>       global comma keywords for 03
  --rate <N>              forwarded to 04/03/07 (not 02 -- 02 is tiered)
  --confirm-count <N>     non-TTY typed answer for the --include-noisy count
  -x <pattern>            exclude (repeatable)
  -H1/-HBB/-H/--no-headers
  --no-ports/--no-screens/--no-nmap   forwarded to 02 as -p/-s/-n
  --exclude-path <pat>    forwarded to 07 (repeatable)
  -fs <size>              forwarded to 07
  --verify                forwarded to 04
  --dry-run               print the full per-target plan; invoke no child
  --force / --yes / -q
  -h, --help
  --selftest              run built-in assertions (keyword derivation,
                          CSV parsing, exact-mode root grouping)
EOF
}

# ---------------------------------------------------------------------
# Pure helpers (also exercised by --selftest)
# ---------------------------------------------------------------------
derive_keyword() { # <target> -> fallback keyword (first registrable label)
  local root label
  root=$(public_suffix_root "$1")
  label="${root%%.*}"
  printf '%s' "$label" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]//g'
}

# parse_kwmap_line <line> -> sets KV_TARGET, KV_KEYWORDS ("kw1,kw2") or returns 1
# CSV: target,keywords  where keywords is ';'-separated; fields may be
# RFC4180 double-quoted (then ',' and ';' inside are literal).
parse_kwmap_line() {
  local line="$1" rest t k
  KV_TARGET=""; KV_KEYWORDS=""
  case "$line" in ''|'#'*) return 1 ;; esac
  if [ "${line:0:1}" = '"' ]; then
    # quoted target
    rest="${line:1}"; t="${rest%%\"*}"; rest="${rest#*\"}"; rest="${rest#,}"
  else
    t="${line%%,*}"; rest="${line#*,}"
  fi
  [ -n "$t" ] || return 1
  KV_TARGET=$(printf '%s' "$t" | tr '[:upper:]' '[:lower:]' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
  # keywords field: strip surrounding quotes if present, split on ';'
  if [ "${rest:0:1}" = '"' ]; then rest="${rest:1}"; rest="${rest%\"}"; fi
  KV_KEYWORDS=$(printf '%s' "$rest" | tr ';' ',' | sed -E 's/,+/,/g; s/^,//; s/,$//')
  return 0
}

kwmap_lookup() { # <target> -> echo keywords (comma) from KEYWORDS_MAP, or empty
  local target="$1" line
  [ -n "$KEYWORDS_MAP" ] && [ -r "$KEYWORDS_MAP" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    line=$(printf '%s' "$line" | tr -d '\r')
    if parse_kwmap_line "$line"; then
      if [ "$KV_TARGET" = "$target" ]; then printf '%s' "$KV_KEYWORDS"; return 0; fi
    fi
  done < "$KEYWORDS_MAP"
  return 1
}

keywords_for() { # <target> -> keywords (comma) per the 3-step rule, or ""
  local target="$1" kw
  if kw=$(kwmap_lookup "$target"); then printf '%s' "$kw"; return 0; fi
  if [ -n "$GLOBAL_KEYWORDS" ]; then printf '%s' "$GLOBAL_KEYWORDS"; return 0; fi
  derive_keyword "$target"
}

is_ip_or_cidr() { is_ipv4 "$1" || cidr_bounds "$1" >/dev/null 2>&1; }

parse_args() {
  local a
  while [ $# -gt 0 ]; do
    a="$1"
    case "$a" in
      --exact) EXACT=1; shift ;;
      -o) [ $# -ge 2 ] || { echo "-o requires a dir" >&2; exit 2; }; BASE_DIR="$2"; shift 2 ;;
      --include-cloud) INCLUDE_CLOUD=1; shift ;;
      --include-noisy) INCLUDE_NOISY=1; shift ;;
      --keywords-map) [ $# -ge 2 ] || { echo "--keywords-map requires a file" >&2; exit 2; }; KEYWORDS_MAP="$2"; shift 2 ;;
      -k) [ $# -ge 2 ] || { echo "-k requires a list" >&2; exit 2; }; GLOBAL_KEYWORDS=$(printf '%s' "$2" | tr -d ' '); shift 2 ;;
      --rate) [ $# -ge 2 ] || { echo "--rate requires a number" >&2; exit 2; }; RATE="$2"; shift 2 ;;
      --confirm-count) [ $# -ge 2 ] || { echo "--confirm-count requires a number" >&2; exit 2; }; CONFIRM_COUNT="$2"; shift 2 ;;
      -x|--exclude) [ $# -ge 2 ] || { echo "$a requires an argument" >&2; exit 2; }; EXCLUDE_PATTERNS+=("$2"); shift 2 ;;
      -H1) [ $# -ge 2 ] || { echo "-H1 requires a username" >&2; exit 2; }; add_h1_header "$2" || exit 2; shift 2 ;;
      -HBB) [ $# -ge 2 ] || { echo "-HBB requires a username" >&2; exit 2; }; add_hbb_header "$2" || exit 2; shift 2 ;;
      -H) [ $# -ge 2 ] || { echo "-H requires a value" >&2; exit 2; }; add_raw_header "$2" || exit 2; shift 2 ;;
      --no-headers) NO_HEADERS=1; shift ;;
      --no-ports) NO_PORTS=1; shift ;;
      --no-screens) NO_SCREENS=1; shift ;;
      --no-nmap) NO_NMAP=1; shift ;;
      --exclude-path) [ $# -ge 2 ] || { echo "--exclude-path requires a pattern" >&2; exit 2; }; EXCLUDE_PATHS+=("$2"); shift 2 ;;
      -fs) [ $# -ge 2 ] || { echo "-fs requires a size" >&2; exit 2; }; FS_SIZE="$2"; shift 2 ;;
      --verify) VERIFY=1; shift ;;
      --dry-run) DRY_RUN=1; shift ;;
      --force) FORCE=1; shift ;;
      --yes) YES=1; shift ;;
      -q) QUIET=1; shift ;;
      -h|--help) usage; exit 0 ;;
      --selftest) _selftest; exit $? ;;
      -*) echo "unknown option: $a" >&2; usage >&2; exit 2 ;;
      *) if [ -z "$SCOPE_FILE" ]; then SCOPE_FILE="$a"; shift; else echo "unexpected argument: $a" >&2; exit 2; fi ;;
    esac
  done
  [ -n "$SCOPE_FILE" ] || { usage >&2; exit 2; }
  [ -r "$SCOPE_FILE" ] || { echo "scope file not readable: $SCOPE_FILE" >&2; exit 2; }
}

# Read targets (non-empty, non-comment) into TARGETS[].
read_targets() {
  TARGETS=()
  local line
  while IFS= read -r line || [ -n "$line" ]; do
    line=$(printf '%s' "$line" | tr -d '\r' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
    case "$line" in ''|'#'*) continue ;; esac
    TARGETS+=("$line")
  done < "$SCOPE_FILE"
  [ "${#TARGETS[@]}" -gt 0 ] || { echo "no targets found in $SCOPE_FILE" >&2; exit 2; }
}

# Pre-batch validation: IP/CIDR with --include-cloud needs a keyword entry.
validate_cloud_keywords() {
  [ "$INCLUDE_CLOUD" -eq 1 ] || return 0
  local t
  for t in "${TARGETS[@]}"; do
    if is_ip_or_cidr "$t"; then
      if ! kwmap_lookup "$t" >/dev/null && [ -z "$GLOBAL_KEYWORDS" ]; then
        die 2 "--include-cloud: IP/CIDR target '$t' has no -k/--keywords-map entry (cannot derive a keyword)"
      fi
    fi
  done
}

# ---------------------------------------------------------------------
# Child argument builders (per §4.3)
# ---------------------------------------------------------------------
common_child() { # args shared by 02/04/03: -x, headers, --force, -q, --yes
  CHILD_COMMON=()
  local p h
  for p in ${EXCLUDE_PATTERNS[@]+"${EXCLUDE_PATTERNS[@]}"}; do CHILD_COMMON+=(-x "$p"); done
  for h in ${CUSTOM_HEADERS[@]+"${CUSTOM_HEADERS[@]}"}; do CHILD_COMMON+=(-H "$h"); done
  [ "$NO_HEADERS" -eq 1 ] && CHILD_COMMON+=(--no-headers)
  [ "$FORCE" -eq 1 ] && CHILD_COMMON+=(--force)
  [ "$QUIET" -eq 1 ] && CHILD_COMMON+=(-q)
  CHILD_COMMON+=(--yes)
}

# ---------------------------------------------------------------------
# Plan / run one unit: a (target, outdir, scope_mode) tuple.
#   scope_arg is either "" (regex, target positional) or the exact file.
# ---------------------------------------------------------------------
run_or_plan_unit() {
  local target="$1" slugdir="$2" exact_file="$3"
  local outroot="$BASE_DIR/$slugdir"
  common_child
  local -a a02=() a04=() a03=() a07=()

  # 02
  a02=("${CHILD_COMMON[@]}" -o "$outroot")
  [ "$NO_PORTS" -eq 1 ] && a02+=(-p)
  [ "$NO_SCREENS" -eq 1 ] && a02+=(-s)
  [ "$NO_NMAP" -eq 1 ] && a02+=(-n)
  if [ -n "$exact_file" ]; then a02+=(--exact-scope "$exact_file" "$target"); else a02+=("$target"); fi

  # 04 (skipped for IP/CIDR)
  local do04=1
  if is_ip_or_cidr "$target"; then do04=0; fi
  if [ "$do04" -eq 1 ]; then
    a04=("${CHILD_COMMON[@]}" -o "$outroot")
    [ -n "$RATE" ] && a04+=(--rate "$RATE")
    [ "$VERIFY" -eq 1 ] && a04+=(--verify)
    if [ -n "$exact_file" ]; then a04+=(--exact-scope "$exact_file" "$target"); else a04+=("$target"); fi
  fi

  # 03 (--include-cloud)
  if [ "$INCLUDE_CLOUD" -eq 1 ]; then
    a03=("${CHILD_COMMON[@]}" -o "$outroot" --from "$outroot")
    [ -n "$RATE" ] && a03+=(--rate "$RATE")
    local kw; kw=$(keywords_for "$target")
    local k; for k in ${kw//,/ }; do a03+=(-k "$k"); done
    [ -n "$exact_file" ] && a03+=(--exact-scope "$exact_file")
  fi

  # 07 (--include-noisy) -- PHASE 4 wiring (typed confirm + invocation).
  if [ "$INCLUDE_NOISY" -eq 1 ]; then
    a07=("${CHILD_COMMON[@]}" --from "$outroot" --confirm-noisy)
    [ -n "$RATE" ] && a07+=(--rate "$RATE")
    local xp; for xp in ${EXCLUDE_PATHS[@]+"${EXCLUDE_PATHS[@]}"}; do a07+=(--exclude-path "$xp"); done
    [ -n "$FS_SIZE" ] && a07+=(-fs "$FS_SIZE")
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    say "== target: $target  (out: $outroot) =="
    say "   02: $(cmd_str "$S02" "${a02[@]}")"
    [ "$do04" -eq 1 ] && say "   04: $(cmd_str "$S04" "${a04[@]}")" || say "   04: skipped (IP/CIDR target)"
    [ "$INCLUDE_CLOUD" -eq 1 ] && say "   03: $(cmd_str "$S03" "${a03[@]}")"
    [ "$INCLUDE_NOISY" -eq 1 ] && say "   07: $(cmd_str "$S07" "${a07[@]}")  [typed batch confirm pending - Phase 4]"
    return 0
  fi

  # Real run: 02 then 04 (then 03, 07) sequentially; never stop batch on failure.
  _run_child "$target" 02 "$S02" "${a02[@]}"
  [ "$do04" -eq 1 ] && _run_child "$target" 04 "$S04" "${a04[@]}" || { [ "$do04" -eq 0 ] && record "$target" 04 "skipped(ip/cidr)"; }
  [ "$INCLUDE_CLOUD" -eq 1 ] && _run_child "$target" 03 "$S03" "${a03[@]}"
  if [ "$INCLUDE_NOISY" -eq 1 ]; then
    run_noisy "$target" "$outroot" "${a07[@]}"
  fi
}

record() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$BATCH_SUMMARY"; }

_run_child() { # <target> <id> <script> <args...>
  local target="$1" id="$2" script="$3"; shift 3
  if [ ! -x "$script" ] && [ ! -f "$script" ]; then
    warn "$id not found at $script; recording as missing"
    record "$target" "$id" "missing"
    BATCH_RC=1
    return 0
  fi
  log "== $target : running $id =="
  bash "$script" "$@"
  local rc=$?
  record "$target" "$id" "$rc"
  [ "$rc" -ne 0 ] && BATCH_RC=1
  # append child run.log to pipeline.log
  local clog="$BASE_DIR/$(_outslug_for "$target")/logs/${id}.run.log"
  [ -f "$clog" ] && { printf '\n----- %s %s -----\n' "$target" "$id" >> "$PIPELINE_LOG"; cat "$clog" >> "$PIPELINE_LOG"; }
  return 0
}

# run_noisy is fully wired in Phase 4 (typed-count confirmation already
# done once at batch level); it forwards --confirm-noisy to each 07.
run_noisy() {
  local target="$1" outroot="$2"; shift 2
  if [ ! -f "$S07" ]; then warn "07 not present yet (built in Phase 5); skipping noisy for $target"; record "$target" 07 "skipped(no-07)"; return 0; fi
  log "== $target : running 07 (noisy) =="
  bash "$S07" "$@"
  local rc=$?; record "$target" 07 "$rc"; [ "$rc" -ne 0 ] && BATCH_RC=1
  return 0
}

_outslug_for() { printf '%s' "${UNIT_SLUG[$1]:-$(slug "$1")}"; }

# ---------------------------------------------------------------------
# Build the unit list (regex: one per target; exact: one per registrable root)
# ---------------------------------------------------------------------
declare -A UNIT_SLUG=()      # target -> output slug dir
build_units() {
  UNITS_TARGET=(); UNITS_SLUG=(); UNITS_EXACT=()
  local t
  if [ "$EXACT" -eq 0 ]; then
    for t in "${TARGETS[@]}"; do
      local s; s=$(slug "$t")
      UNITS_TARGET+=("$t"); UNITS_SLUG+=("$s"); UNITS_EXACT+=("")
      UNIT_SLUG["$t"]="$s"
    done
  else
    # group lines by registrable root (IP/CIDR -> keyed by themselves)
    declare -A GROUP=()
    for t in "${TARGETS[@]}"; do
      local root
      if is_ip_or_cidr "$t"; then root="$t"; else root=$(public_suffix_root "$t"); fi
      GROUP["$root"]="${GROUP["$root"]:+${GROUP["$root"]}$'\n'}$t"
    done
    local root s f
    for root in "${!GROUP[@]}"; do
      s=$(slug "$root")
      f="$BASE_DIR/$s/scope_exact.txt"
      if [ "$DRY_RUN" -ne 1 ]; then
        mkdir -p "$BASE_DIR/$s"
        printf '%s\n' "${GROUP["$root"]}" | grep -Ev '^$' > "$f"
      fi
      UNITS_TARGET+=("$root"); UNITS_SLUG+=("$s"); UNITS_EXACT+=("$f")
      UNIT_SLUG["$root"]="$s"
    done
  fi
}

# ---------------------------------------------------------------------
# Self-test
# ---------------------------------------------------------------------
_selftest() {
  local fail=0
  # keyword derivation
  [ "$(derive_keyword example.com)" = "example" ] || { echo "FAIL: derive example.com"; fail=1; }
  [ "$(PSL_FILE=/nonexistent derive_keyword shop.example.co.uk)" = "example" ] || { echo "FAIL: derive co.uk"; fail=1; }
  [ "$(derive_keyword my-shop.com)" = "myshop" ] || { echo "FAIL: derive dash strip"; fail=1; }
  # CSV parsing
  parse_kwmap_line 'example.com,foo;bar'
  { [ "$KV_TARGET" = "example.com" ] && [ "$KV_KEYWORDS" = "foo,bar" ]; } || { echo "FAIL: csv simple ($KV_TARGET|$KV_KEYWORDS)"; fail=1; }
  parse_kwmap_line '"a,b.com","x;y;z"'
  { [ "$KV_TARGET" = "a,b.com" ] && [ "$KV_KEYWORDS" = "x,y,z" ]; } || { echo "FAIL: csv quoted ($KV_TARGET|$KV_KEYWORDS)"; fail=1; }
  parse_kwmap_line '# comment' && { echo "FAIL: csv should skip comment"; fail=1; }
  # exact-mode root grouping
  local td; td=$(mktemp -d)
  BASE_DIR="$td/out"; EXACT=1; DRY_RUN=1
  TARGETS=(app.example.com api.example.com shop.other.co.uk)
  build_units
  # expect 2 distinct roots: example.com and other.co.uk
  local roots; roots=$(printf '%s\n' "${UNITS_TARGET[@]}" | sort | paste -sd, -)
  [ "$roots" = "example.com,other.co.uk" ] || { echo "FAIL: exact grouping ($roots)"; fail=1; }
  rm -rf "$td"
  if [ "$fail" -eq 0 ]; then echo "00 selftest: ALL PASS"; return 0; else echo "00 selftest: FAILURES ABOVE"; return 1; fi
}

# ---------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------
BATCH_RC=0

main() {
  parse_args "$@"
  [ -n "$BASE_DIR" ] || BASE_DIR="./recon_target"
  case "$BASE_DIR" in /*) ;; *) BASE_DIR="$PWD/${BASE_DIR#./}" ;; esac
  BASE_DIR="${BASE_DIR%/}"
  init_colors

  read_targets
  validate_cloud_keywords
  build_units

  BATCH_SUMMARY="$BASE_DIR/batch_summary.txt"
  PIPELINE_LOG="$BASE_DIR/pipeline.log"

  # batch scope confirmation (lists targets + scripts)
  say "Batch: ${#UNITS_TARGET[@]} unit(s), one at a time. Scripts: 02, 04$([ "$INCLUDE_CLOUD" -eq 1 ] && echo ', 03')$([ "$INCLUDE_NOISY" -eq 1 ] && echo ', 07')"
  local i
  for i in "${!UNITS_TARGET[@]}"; do say "  - ${UNITS_TARGET[$i]} -> $BASE_DIR/${UNITS_SLUG[$i]}"; done

  if [ "$DRY_RUN" -eq 1 ]; then
    say "DRY RUN -- no child invoked."
    for i in "${!UNITS_TARGET[@]}"; do
      run_or_plan_unit "${UNITS_TARGET[$i]}" "${UNITS_SLUG[$i]}" "${UNITS_EXACT[$i]}"
    done
    exit 0
  fi

  mkdir -p "$BASE_DIR"
  LOG_FILE="$PIPELINE_LOG"; : >> "$LOG_FILE"; LOG_READY=1
  : > "$BATCH_SUMMARY"; printf 'target\tscript\texit_code\n' >> "$BATCH_SUMMARY"

  if ! confirm_yn "Proceed with the batch above? [y/N]"; then
    die 2 "batch not confirmed"
  fi

  # --include-noisy typed-count confirmation is wired in Phase 4.
  if [ "$INCLUDE_NOISY" -eq 1 ]; then
    noisy_batch_confirm
  fi

  for i in "${!UNITS_TARGET[@]}"; do
    run_or_plan_unit "${UNITS_TARGET[$i]}" "${UNITS_SLUG[$i]}" "${UNITS_EXACT[$i]}"
  done

  say "Batch complete. Summary: $BATCH_SUMMARY"
  [ "$BATCH_RC" -ne 0 ] && exit 1
  exit 0
}

# --include-noisy typed-count confirmation (§5.0.4). N = number of units
# that will get a 07 run. --yes does NOT skip it; non-TTY needs
# --confirm-count N that equals N (confirm_typed enforces both).
noisy_batch_confirm() {
  local n="${#UNITS_TARGET[@]}"
  say "This batch will run ffuf against $n target(s)."
  confirm_typed "$n" "Type the number $n to confirm the noisy (07) batch:" \
    || die 2 "noisy batch count not confirmed (expected $n)"
}

main "$@"
exit 0
