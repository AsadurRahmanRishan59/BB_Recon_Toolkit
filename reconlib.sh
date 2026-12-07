#!/usr/bin/env bash
# =====================================================================
# reconlib.sh - shared library for the numbered recon toolkit scripts
#   (00-pipeline-runner, 01-company-asset-discovery, 02-subdomain-recon,
#    03-cloud-asset-recon, 04-archive-url-recon, 05-har-js-endpoint-recon,
#    06-site-crawl-recon, 07-endpoint-bruteforce, 08-param-discovery,
#    09-attack-vector-builder, 10-secret-key-validation)
#
# This file is meant to be SOURCED, not executed directly, e.g.:
#   . "$(dirname "$0")/reconlib.sh"
#
# The one exception is a self-test mode:
#   bash reconlib.sh --selftest
#
# Nothing in here prints output on its own unless a function is called.
# It defines functions and leaves logging destinations (LOG_FILE etc.)
# to be set by the calling script before any function here is used.
#
# Markers and logs are namespaced by SCRIPT_ID (the two-digit script id,
# e.g. 02), so a target root shared by several scripts never has one
# script's marker mistaken for another's:
#   logs/<SCRIPT_ID>.<phase>.done   logs/<SCRIPT_ID>.run.log
#
# Authorized bug bounty testing only.
# =====================================================================

RECONLIB_VERSION="2.0.0"

# Guard against double-sourcing in the same shell.
if [ -n "${RECONLIB_LOADED:-}" ]; then
  return 0 2>/dev/null || exit 0
fi
RECONLIB_LOADED=1

# ---------------------------------------------------------------------
# Globals the calling script is expected to set (sane defaults here).
# ---------------------------------------------------------------------
: "${QUIET:=0}"
: "${LOG_FILE:=/dev/null}"
: "${LOG_READY:=1}"
: "${SCRIPT_ID:=}"          # each script sets this to its NN (00..10)
: "${FORCE:=0}"
: "${ONLY:=}"
: "${YES:=0}"               # --yes: skips the y/N scope confirmation only
: "${DRY_RUN:=0}"           # --dry-run: no network, no writes but logs
: "${HEADERS_ALLOWED:=0}"   # set to 1 only inside phases that may send headers
: "${NO_HEADERS:=0}"        # --no-headers suppresses every header for the run
: "${CONFIRM_COUNT:=}"      # typed-confirmation answer for non-TTY runs
: "${C_RED:=}"; : "${C_GRN:=}"; : "${C_YEL:=}"; : "${C_CYN:=}"; : "${C_RST:=}"

declare -a CLI_HEADERS=()
declare -a CFG_HEADERS=()
declare -a CUSTOM_HEADERS=()
declare -a FETCH_H=()
declare -a SENS_RAW=()
declare -a SENS_RED=()
declare -a PRELOG=()
declare -a EXCLUDE_PATTERNS=()
declare -a MISSING_TOOLS=()   # accumulated by need_tools for the preflight report

REDACT_RE='(token|key|secret|auth|password|cookie)'

SCOPE_MODE=""        # "exact" | "regex" | "cidr"
SCOPE_RE=""          # used in regex mode
WILDCARD_RE=""       # optional narrowing glob, regex mode only
SCOPE_ROOT=""        # the root domain (regex) or file/cidr label, for logging
NET_LO=0             # cidr mode bounds (ints)
NET_HI=0
declare -A EXACT_SCOPE_SET=()   # used in exact mode: hostname -> 1

RATE_DEFAULT=5        # requests/sec, overridable per caller

PSL_FILE_DEFAULT="/usr/share/publicsuffix/public_suffix_list.dat"

# =======================================================================
# Small generic helpers
# =======================================================================
have() { command -v "$1" >/dev/null 2>&1; }
_ts() { date '+%H:%M:%S'; }
usort() { LC_ALL=C sort -u; }

count_lines() {
  if [ -f "$1" ]; then wc -l < "$1" | tr -d ' '; else echo 0; fi
}

# =======================================================================
# Logging
# =======================================================================
_logfile() {
  if [ "$LOG_READY" -eq 1 ]; then
    printf '%s\n' "$1" >> "$LOG_FILE"
  else
    PRELOG+=("$1")
  fi
}

_emit() { # color message -> console (colored, unless -q) + log (plain)
  local line="[$(_ts)] $2"
  _logfile "$line"
  if [ "$QUIET" -eq 0 ]; then
    printf '%s%s%s\n' "$1" "$line" "$C_RST"
  fi
}

log()  { _emit "$C_GRN" "$*"; }
say()  { _emit "" "$*"; }
warn() {
  local m
  case "$1" in \[*) m="$*" ;; *) m="[!] $*" ;; esac
  _emit "$C_YEL" "$m"
}
err() {
  local line="[$(_ts)] [x] $*"
  _logfile "$line"
  printf '%s%s%s\n' "$C_RED" "$line" "$C_RST" >&2
}
# die [code] message  -> default exit code 1
die() {
  local code=1
  case "$1" in ''|*[!0-9]*) ;; *) code="$1"; shift ;; esac
  err "$*"; exit "$code"
}
cmdlog() { _logfile "[$(_ts)] CMD: $*"; }

init_colors() {
  if [ -t 1 ] && [ "$QUIET" -eq 0 ]; then
    C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YEL=$'\033[33m'; C_CYN=$'\033[36m'; C_RST=$'\033[0m'
  fi
}

# =======================================================================
# Redaction
# =======================================================================
redact_header() { # "Name: value" -> same, or "Name: [REDACTED]" if name is sensitive
  local h="$1" name
  name="${h%%:*}"
  if printf '%s' "$name" | grep -Eiq "$REDACT_RE"; then
    printf '%s: [REDACTED]' "$name"
  else
    printf '%s' "$h"
  fi
}

redact_text() { # replace raw sensitive strings; also Bearer <x> and long tokens
  local s="$1" i=0
  while [ "$i" -lt "${#SENS_RAW[@]}" ]; do
    s="${s//"${SENS_RAW[$i]}"/"${SENS_RED[$i]}"}"
    i=$((i + 1))
  done
  # Independent text rules (§5.0.6): Bearer tokens and any 32+ char run.
  s=$(printf '%s' "$s" | sed -E 's/[Bb]earer[[:space:]]+[A-Za-z0-9._~+/-]+=*/Bearer [REDACTED]/g; s/[A-Za-z0-9_-]{32,}/[REDACTED]/g')
  printf '%s' "$s"
}

cmd_str() { # printable command line with secrets redacted
  local a out=""
  for a in "$@"; do
    a=$(redact_text "$a")
    if [ "${#a}" -gt 200 ]; then a="${a:0:200}...[truncated]"; fi
    out+="$(printf '%q' "$a") "
  done
  printf '%s' "${out% }"
}

# =======================================================================
# Header handling
# =======================================================================
norm_header() { # validate + normalise "Name:value" -> "Name: value"
  local h name value
  h=$(printf '%s' "$1" | tr -d '\r\n')
  case "$h" in *:*) ;; *) return 1 ;; esac
  name=$(printf '%s' "${h%%:*}" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
  value=$(printf '%s' "${h#*:}" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
  printf '%s' "$name" | grep -Eq '^[A-Za-z0-9-]+$' || return 1
  [ -n "$value" ] || return 1
  printf '%s: %s' "$name" "$value"
}

hname_lc() { printf '%s' "${1%%:*}" | tr '[:upper:]' '[:lower:]'; }

add_h1_header() {
  local h
  h=$(norm_header "X-HackerOne-Research: $1") || { echo "invalid username for -H1" >&2; return 1; }
  CLI_HEADERS+=("$h")
}
add_hbb_header() {
  local h
  h=$(norm_header "X-Bug-Bounty: $1") || { echo "invalid username for -HBB" >&2; return 1; }
  CLI_HEADERS+=("$h")
}
add_raw_header() {
  local h
  h=$(norm_header "$1") || { echo "invalid -H header (expected 'Name: value')" >&2; return 1; }
  CLI_HEADERS+=("$h")
}

# build_headers: merge ~/.config/recon/headers.conf with CLI_HEADERS (CLI
# wins on name collision). --no-headers empties everything.
build_headers() {
  local cfg="$HOME/.config/recon/headers.conf"
  local line h n cli_names=" "
  CFG_HEADERS=(); CUSTOM_HEADERS=(); FETCH_H=(); SENS_RAW=(); SENS_RED=()

  if [ "$NO_HEADERS" -eq 1 ]; then
    log "custom headers: suppressed (--no-headers)"
    return 0
  fi

  if [ -r "$cfg" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line=$(printf '%s' "$line" | tr -d '\r' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
      case "$line" in ''|'#'*) continue ;; esac
      if h=$(norm_header "$line"); then
        CFG_HEADERS+=("$h")
      else
        warn "ignoring a malformed line in $cfg (expected 'Name: value')"
      fi
    done < "$cfg"
    log "loaded header config: $cfg"
  fi

  for h in ${CLI_HEADERS[@]+"${CLI_HEADERS[@]}"}; do
    cli_names+="$(hname_lc "$h") "
  done
  for h in ${CFG_HEADERS[@]+"${CFG_HEADERS[@]}"}; do
    n=$(hname_lc "$h")
    case "$cli_names" in *" $n "*) continue ;; esac
    CUSTOM_HEADERS+=("$h")
  done
  for h in ${CLI_HEADERS[@]+"${CLI_HEADERS[@]}"}; do
    CUSTOM_HEADERS+=("$h")
  done

  for h in ${CUSTOM_HEADERS[@]+"${CUSTOM_HEADERS[@]}"}; do
    FETCH_H+=(-H "$h")
    if [ "$(redact_header "$h")" != "$h" ]; then
      SENS_RAW+=("$h"); SENS_RED+=("$(redact_header "$h")")
    fi
  done

  if [ "${#CUSTOM_HEADERS[@]}" -eq 0 ]; then
    log "custom headers: none"
  else
    log "custom headers in use (${#CUSTOM_HEADERS[@]}):"
    for h in "${CUSTOM_HEADERS[@]}"; do log "  $(redact_header "$h")"; done
  fi
}

require_headers_or_warn() {
  [ "$NO_HEADERS" -eq 1 ] && return 0
  if [ "${#CUSTOM_HEADERS[@]}" -eq 0 ]; then
    warn "no research header set (-H1/-HBB/-H) -- many programs require one on every request. Continuing anyway."
  fi
}

# =======================================================================
# Validation / math
# =======================================================================
is_ipv4() {
  local ip="$1" o o1 o2 o3 o4
  printf '%s' "$ip" | grep -Eq '^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$' || return 1
  IFS=. read -r o1 o2 o3 o4 <<<"$ip"
  for o in "$o1" "$o2" "$o3" "$o4"; do [ "$o" -le 255 ] || return 1; done
  return 0
}

ip2int() { local a b c d; IFS=. read -r a b c d <<<"$1"; echo $(( (a << 24) + (b << 16) + (c << 8) + d )); }
int2ip() { local v="$1"; printf '%d.%d.%d.%d' $(( (v >> 24) & 255 )) $(( (v >> 16) & 255 )) $(( (v >> 8) & 255 )) $(( v & 255 )); }

cidr_bounds() { # a.b.c.d/NN -> "lo hi" as ints, or fail
  local cidr="$1" ip pfx lo size
  case "$cidr" in */*) ;; *) return 1 ;; esac
  ip="${cidr%/*}"; pfx="${cidr#*/}"
  is_ipv4 "$ip" || return 1
  printf '%s' "$pfx" | grep -Eq '^[0-9]{1,2}$' || return 1
  [ "$pfx" -ge 0 ] && [ "$pfx" -le 32 ] || return 1
  lo=$(ip2int "$ip")
  size=$(( 1 << (32 - pfx) ))
  lo=$(( lo & ~(size - 1) & 0xFFFFFFFF ))
  printf '%d %d\n' "$lo" "$(( lo + size - 1 ))"
}

glob_to_regex() { # "api-*.example.com" -> anchored ERE; '*' any run, '?' one char
  printf '%s' "$1" | sed -E 's/([.^$+{}()|\\])/\\\1/g; s/\*/.*/g; s/\?/./g' | sed -E 's/^/^/; s/$/$/'
}

is_hostname() { # plausible DNS hostname containing a dot
  printf '%s' "$1" | grep -Eq '^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?)*\.[a-zA-Z]{2,}$'
}

# slug(target): §5.0.8 + DECISIONS(d).
#   lowercase; a standalone '*' label -> 'wild'; an embedded '*' -> '_';
#   every char outside [a-z0-9.-] -> '_'; collapse repeated '_'.
slug() {
  local s="$1"
  s=$(printf '%s' "$s" | tr '[:upper:]' '[:lower:]')
  # standalone '*' label (whole label is '*') -> 'wild'
  s=$(printf '%s' "$s" | sed -E 's/(^|\.)\*(\.|$)/\1wild\2/g')
  # any remaining embedded '*' -> '_'
  s=${s//\*/_}
  # every char outside [a-z0-9.-] -> '_'
  s=$(printf '%s' "$s" | sed -E 's/[^a-z0-9.-]/_/g')
  # collapse repeated '_'
  s=$(printf '%s' "$s" | sed -E 's/_+/_/g')
  printf '%s' "$s"
}

# public_suffix_root <host>: §5, 01. PSL algorithm if PSL_FILE exists,
# else heuristic (last two labels; last three when the SLD is in a known
# set and the TLD is two letters).
public_suffix_root() {
  local host psl labels n tld sld
  host=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/^\*\.//; s/\.$//')
  [ -n "$host" ] || return 1
  psl="${PSL_FILE:-$PSL_FILE_DEFAULT}"

  if [ -r "$psl" ]; then
    _psl_root "$host" "$psl" && return 0
    # fall through to heuristic if PSL yielded nothing
  fi

  IFS='.' read -r -a labels <<<"$host"
  n=${#labels[@]}
  if [ "$n" -le 2 ]; then printf '%s' "$host"; return 0; fi
  tld="${labels[$((n-1))]}"
  sld="${labels[$((n-2))]}"
  case " co com org net gov edu ac " in
    *" $sld "*)
      if [ "${#tld}" -eq 2 ]; then
        printf '%s.%s.%s' "${labels[$((n-3))]}" "$sld" "$tld"; return 0
      fi ;;
  esac
  printf '%s.%s' "$sld" "$tld"
}

# _psl_root <host> <pslfile>: longest matching public-suffix rule (handles
# wildcard '*.' and '!' exception rules), then suffix + one label.
_psl_root() {
  local host="$1" psl="$2" labels n i cand rule best_len=-1 exception=0
  IFS='.' read -r -a labels <<<"$host"
  n=${#labels[@]}
  # Build candidate suffixes from longest to shortest; check PSL membership.
  local -a rules
  # exception rules first (they win)
  for (( i=0; i<n; i++ )); do
    cand=$(IFS=.; echo "${labels[*]:$i}")
    if LC_ALL=C grep -qxF "!$cand" "$psl" 2>/dev/null; then
      # exception: the public suffix is cand minus its first label; the
      # registrable domain is cand itself.
      printf '%s' "$cand"; return 0
    fi
  done
  # normal + wildcard rules: find the longest matching suffix
  local suffix_labels=0
  for (( i=0; i<n; i++ )); do
    cand=$(IFS=.; echo "${labels[*]:$i}")
    local cand_labels=$(( n - i ))
    # exact rule
    if LC_ALL=C grep -qxF "$cand" "$psl" 2>/dev/null; then
      if [ "$cand_labels" -gt "$suffix_labels" ]; then suffix_labels=$cand_labels; fi
    fi
    # wildcard rule: *.<cand-without-first-label>
    if [ "$i" -lt "$((n-1))" ]; then
      local rest=$(IFS=.; echo "${labels[*]:$((i+1))}")
      if LC_ALL=C grep -qxF "*.$rest" "$psl" 2>/dev/null; then
        if [ "$cand_labels" -gt "$suffix_labels" ]; then suffix_labels=$cand_labels; fi
      fi
    fi
  done
  if [ "$suffix_labels" -ge 1 ] && [ "$suffix_labels" -lt "$n" ]; then
    # registrable = suffix plus one more label
    local take=$(( suffix_labels + 1 ))
    printf '%s' "$(IFS=.; echo "${labels[*]:$((n-take))}")"
    return 0
  fi
  return 1
}

# =======================================================================
# Scope checking
# =======================================================================
scope_setup_regex() { # <root_domain> [<wildcard_glob>]
  local domain="$1" wildcard="${2:-}" domain_esc
  SCOPE_MODE="regex"
  SCOPE_ROOT="$domain"
  domain_esc="${domain//./\\.}"
  SCOPE_RE="^([a-z0-9_]([a-z0-9_-]*[a-z0-9_])?\\.)*${domain_esc}\$"
  if [ -n "$wildcard" ]; then
    WILDCARD_RE=$(glob_to_regex "$(printf '%s' "$wildcard" | tr '[:upper:]' '[:lower:]')")
  else
    WILDCARD_RE=""
  fi
}

scope_setup_exact() { # <scope_file>
  local f="$1" line h
  SCOPE_MODE="exact"
  SCOPE_ROOT="$f"
  EXACT_SCOPE_SET=()
  [ -r "$f" ] || { err "scope file not readable: $f"; return 1; }
  while IFS= read -r line || [ -n "$line" ]; do
    line=$(printf '%s' "$line" | tr -d '\r' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
    case "$line" in ''|'#'*) continue ;; esac
    h=$(printf '%s' "$line" | tr '[:upper:]' '[:lower:]' | sed -E 's#^https?://##; s#/+$##; s/^\*\.//; s/\.$//')
    [ -n "$h" ] && EXACT_SCOPE_SET["$h"]=1
  done < "$f"
  if [ "${#EXACT_SCOPE_SET[@]}" -eq 0 ]; then
    err "scope file $f contained no usable hostnames"
    return 1
  fi
  return 0
}

scope_setup_cidr() { # <cidr>
  local cidr="$1"
  cidr_bounds "$cidr" >/dev/null 2>&1 || { err "invalid CIDR: $cidr"; return 1; }
  SCOPE_MODE="cidr"
  SCOPE_ROOT="$cidr"
  read -r NET_LO NET_HI < <(cidr_bounds "$cidr")
  return 0
}

# scope_resolve <exact_scope_file|""> <target_root_dir|""> <root_candidate|""> <wildcard_glob|"">
#   Implements §5.0.3 order 1-3 (cidr mode is 02-only, set directly there).
#   Returns 0 and sets SCOPE_* on success; returns 2 on "cannot resolve".
scope_resolve() {
  local exact_file="$1" root_dir="$2" root_cand="$3" wildcard="${4:-}"
  if [ -n "$exact_file" ]; then
    scope_setup_exact "$exact_file" || return 2
    return 0
  fi
  if [ -n "$root_dir" ] && [ -s "$root_dir/scope_exact.txt" ]; then
    scope_setup_exact "$root_dir/scope_exact.txt" || return 2
    [ -n "$root_cand" ] && warn "a scope_exact.txt is present in $root_dir; using exact mode (delete it to use regex mode)"
    return 0
  fi
  if [ -n "$root_cand" ] && is_hostname "$root_cand"; then
    scope_setup_regex "$root_cand" "$wildcard"
    return 0
  fi
  return 2
}

exclude_match() { # host_or_ip -> 0 if it matches an -x pattern (drop it)
  local h="$1" p lo hi v
  for p in ${EXCLUDE_PATTERNS[@]+"${EXCLUDE_PATTERNS[@]}"}; do
    p="${p,,}"
    case "$p" in
      */*)
        is_ipv4 "$h" || continue
        read -r lo hi < <(cidr_bounds "$p") 2>/dev/null || continue
        v=$(ip2int "$h")
        [ "$v" -ge "$lo" ] && [ "$v" -le "$hi" ] && return 0 ;;
      *)
        # Bash glob matching avoids spawning grep once per candidate host.
        [[ "$h" == $p ]] && return 0 ;;
    esac
  done
  return 1
}

host_in_scope() { # <host_or_ip> -> 0 if in scope under the active mode, not excluded
  local h="$1" v
  # Normalize only a leading wildcard marker and trailing DNS dot.
  case "$1" in
    \*.*) h="${1#*.}"; h="${h,,}" ;;
    *) h="${1,,}" ;;
  esac
  h="${h%.}"
  case "$SCOPE_MODE" in
    exact)
      [ -n "${EXACT_SCOPE_SET[$h]:-}" ] || return 1 ;;
    regex)
      [[ "$h" =~ $SCOPE_RE ]] || return 1
      if [ -n "$WILDCARD_RE" ]; then
        [[ "$h" =~ $WILDCARD_RE ]] || return 1
      fi ;;
    cidr)
      is_ipv4 "$h" || return 1
      v=$(ip2int "$h")
      [ "$v" -ge "$NET_LO" ] && [ "$v" -le "$NET_HI" ] || return 1 ;;
    *) return 1 ;;
  esac
  exclude_match "$h" && return 1
  return 0
}

url_to_host() { # stream of URLs -> bare hostnames; fast path for common HTTP(S) URLs
  local line rest host
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line//$'\r'/}"
    [ -n "$line" ] || continue
    rest="$line"
    if [[ "$rest" == *://* ]]; then rest="${rest#*://}"; fi
    rest="${rest#//}"
    host="${rest%%[/?#]*}"
    host="${host##*@}"
    if [[ "$host" == \[*\]* ]]; then
      host="${host#\[}"; host="${host%%\]*}"
    else
      host="${host%%:*}"
    fi
    printf '%s\n' "${host,,}"
  done
}

scope_filter() { # stdin: bare hostnames -> stdout: in-scope only
  local line h
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line//$'\r'/}"
    case "$line" in
      \*.*) h="${line#*.}"; h="${h,,}" ;;
      *) h="${line,,}" ;;
    esac
    h="${h%.}"
    [ -n "$h" ] || continue
    host_in_scope "$h" && printf '%s\n' "$h"
  done
}

url_scope_filter() { # stdin: URLs -> stdout: URLs whose host is in scope
  local line rest authority h
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line//$'\r'/}"
    [ -n "$line" ] || continue
    rest="$line"
    if [[ "$rest" == *://* ]]; then rest="${rest#*://}"; fi
    rest="${rest#//}"
    authority="${rest%%[/?#]*}"
    authority="${authority##*@}"
    if [[ "$authority" == \[*\]* ]]; then
      h="${authority#\[}"; h="${h%%\]*}"
    else
      h="${authority%%:*}"
    fi
    h="${h,,}"
    host_in_scope "$h" && printf '%s\n' "$line"
  done
}

# =======================================================================
# Confirmation (§5.0.4)
# =======================================================================
# confirm_yn <prompt>  -- y/N scope confirmation; --yes (YES=1) skips it.
#   Non-TTY stdin without --yes -> exit 2.
confirm_yn() {
  local prompt="$1" ans=""
  [ "$YES" -eq 1 ] && return 0
  if [ ! -t 0 ]; then
    die 2 "non-interactive stdin and no --yes: refusing to proceed without scope confirmation"
  fi
  printf '%s ' "$prompt" >&2
  IFS= read -r ans || ans=""
  case "$ans" in y|Y) return 0 ;; *) return 1 ;; esac
}

# confirm_typed <expected> <prompt>  -- the user must type <expected> exactly.
#   --yes NEVER skips it. Non-TTY -> use CONFIRM_COUNT if set (must equal
#   <expected>), else exit 2.
confirm_typed() {
  local expected="$1" prompt="$2" ans=""
  if [ ! -t 0 ]; then
    if [ -n "$CONFIRM_COUNT" ]; then
      if [ "$CONFIRM_COUNT" = "$expected" ]; then return 0; fi
      die 2 "--confirm-count '$CONFIRM_COUNT' does not match the required answer '$expected'"
    fi
    die 2 "non-interactive stdin: typed confirmation required (expected '$expected'); pass --confirm-count"
  fi
  printf '%s ' "$prompt" >&2
  IFS= read -r ans || ans=""
  if [ "$ans" = "$expected" ]; then return 0; fi
  return 1
}

# =======================================================================
# Preflight tool checks (§5.0.2)
#   need_tools core|source <names...>
#     core   : each name is the sole tool of its phase; any missing -> record
#              a BLOCKING miss (caller should exit 2).
#     source : the names are alternatives; ALL missing -> blocking; SOME
#              missing -> warning only.
#   Returns 0 if the phase can run, 1 if it is blocked (all/needed missing).
#   Records human-readable lines in MISSING_TOOLS for the preflight report.
# =======================================================================
need_tools() {
  local kind="$1"; shift
  local t present=0 missing=""
  for t in "$@"; do
    if have "$t"; then present=$((present + 1)); else missing="${missing:+$missing }$t"; fi
  done
  case "$kind" in
    core)
      if [ -n "$missing" ]; then
        MISSING_TOOLS+=("core: $missing")
        return 1
      fi ;;
    source)
      if [ "$present" -eq 0 ]; then
        MISSING_TOOLS+=("source(all missing): $*")
        return 1
      elif [ -n "$missing" ]; then
        MISSING_TOOLS+=("source(some missing): $missing")
      fi ;;
  esac
  return 0
}

# =======================================================================
# Rate limiting
# =======================================================================
rate_sleep() { # <requests_per_second>  (decimals allowed: 0.5 = one request / 2s)
  local rate="${1:-$RATE_DEFAULT}"
  if [ -z "$rate" ] || ! printf '%s' "$rate" | grep -Eq '^([0-9]+([.][0-9]*)?|[.][0-9]+)$' \
     || ! awk -v r="$rate" 'BEGIN{exit !(r>0)}'; then
    rate=1
  fi
  sleep "$(awk -v r="$rate" 'BEGIN{printf "%.3f", 1/r}')"
}

# =======================================================================
# Safe fetch wrapper
#   fetch_url [--no-headers] [--third-party] <url> <out> [<rate>] [<timeout_s>]
#   - scope-checks the host unless --third-party is passed
#   - attaches FETCH_H only if HEADERS_ALLOWED=1 and neither --no-headers
#     (per-call) nor NO_HEADERS (run-wide) is set, and not --third-party
#   - logs the redacted command; sleeps per rate; never aborts the script
#   - returns 0 on success, 1 on transient failure (after retries),
#     2 on permanent HTTP error (3xx/4xx except 408/429; caller checkpoints)
# =======================================================================
fetch_url() {
  local no_hdr=0 third_party=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-headers) no_hdr=1; shift ;;
      --third-party) third_party=1; shift ;;
      *) break ;;
    esac
  done
  local url="$1" out="$2" rate="${3:-$RATE_DEFAULT}" timeout="${4:-15}" host rc
  local -a hdrs=()

  if [ "$third_party" -eq 0 ]; then
    host=$(printf '%s' "$url" | url_to_host)
    if ! host_in_scope "$host"; then
      warn "refusing out-of-scope fetch: $url"
      return 1
    fi
  fi

  if [ "$third_party" -eq 0 ] && [ "$HEADERS_ALLOWED" -eq 1 ] && [ "$no_hdr" -eq 0 ] && [ "$NO_HEADERS" -eq 0 ]; then
    hdrs=(${FETCH_H[@]+"${FETCH_H[@]}"})
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    cmdlog "[fetch_url DRY] $(cmd_str curl -sS --max-time "$timeout" ${hdrs[@]+"${hdrs[@]}"} "$url")"
    return 0
  fi

  if [ "$third_party" -eq 1 ]; then
    # Third-party archives (Wayback etc.): retry with exponential backoff on
    # connection resets/timeouts and on HTTP 429/5xx. Never touches the target.
    local tries="${FETCH_RETRIES:-4}" base="${FETCH_BACKOFF:-10}" attempt=1 code wait
    while :; do
      cmdlog "[fetch_url] (try $attempt/$tries) $(cmd_str curl -sS --compressed --max-time "$timeout" "$url" -o "$out")"
      code=$(curl -sS --compressed --max-time "$timeout" -w '%{http_code}' "$url" -o "$out" </dev/null 2>>"$LOG_FILE")
      rc=$?
      if [ "$rc" -eq 0 ]; then
        case "$code" in
          2??) rate_sleep "$rate"; return 0 ;;
          408|429|5??) rc=99 ;;                   # timeout/throttled/server error -> retry
          3??|4??)                                # permanent HTTP error -> do NOT retry
             rm -f "$out"; rate_sleep "$rate"
             warn "fetch got HTTP $code (permanent, not retrying): $url"
             return 2 ;;
          *) rm -f "$out"; rate_sleep "$rate"
             warn "fetch got HTTP $code: $url"; return 1 ;;
        esac
      fi
      if [ "$attempt" -ge "$tries" ]; then
        rm -f "$out"
        warn "fetch failed after $attempt tries (curl exit $rc, http ${code:-000}): $url"
        return 1
      fi
      wait=$(( base * (1 << (attempt - 1)) ))     # 10s, 20s, 40s ...
      warn "fetch retry $attempt/$tries in ${wait}s (curl exit $rc, http ${code:-000}): $url"
      sleep "$wait"
      attempt=$((attempt + 1))
    done
  fi

  cmdlog "[fetch_url] $(cmd_str curl -sS --max-time "$timeout" ${hdrs[@]+"${hdrs[@]}"} "$url" -o "$out")"
  curl -sS --max-time "$timeout" ${hdrs[@]+"${hdrs[@]}"} "$url" -o "$out" </dev/null 2>>"$LOG_FILE"
  rc=$?
  rate_sleep "$rate"
  if [ "$rc" -ne 0 ]; then
    warn "fetch failed (curl exit $rc): $url"
    return 1
  fi
  return 0
}

# =======================================================================
# Resume markers (§5.0.2) -- namespaced by SCRIPT_ID
#   Caller must set LOG_DIR, SCRIPT_ID, FORCE, ONLY.
# =======================================================================
_marker() { printf '%s/%s.%s.done' "$LOG_DIR" "${SCRIPT_ID:-NN}" "$1"; }

resume_ok() { # <phase> <output_file_or_dir>
  [ "${FORCE:-0}" -eq 1 ] && return 1
  [ -n "${ONLY:-}" ] && return 1
  [ -f "$(_marker "$1")" ] || return 1
  if [ -d "$2" ]; then
    [ -n "$(find "$2" -type f -print -quit 2>/dev/null)" ] || return 1
  else
    [ -s "$2" ] || return 1
  fi
  log "[=] resuming: $1 (output exists)"
  return 0
}

begin_phase() { # clear this phase's marker and (in full runs) later markers
  local p="$1" x found=0
  for x in ${PHASES[@]+"${PHASES[@]}"}; do
    if [ "$x" = "$p" ]; then found=1; rm -f "$(_marker "$x")"; continue; fi
    if [ "$found" -eq 1 ] && [ -z "${ONLY:-}" ]; then rm -f "$(_marker "$x")"; fi
  done
}

mark_done() { date '+%Y-%m-%d %H:%M:%S' > "$(_marker "$1")"; }

selected() { [ -z "${ONLY:-}" ] || [ "${ONLY:-}" = "$1" ]; }

# =======================================================================
# Self-test mode: `bash reconlib.sh --selftest`
# =======================================================================
_selftest_main() {
  local fail=0 h lo hi tf td

  # --- header parsing + collision ---
  if h=$(norm_header "X-Test: value"); then
    [ "$h" = "X-Test: value" ] || { echo "FAIL: norm_header spacing"; fail=1; }
  else
    echo "FAIL: norm_header rejected a valid header"; fail=1
  fi
  norm_header "no-colon-here" >/dev/null 2>&1 && { echo "FAIL: norm_header accepted invalid"; fail=1; }

  CLI_HEADERS=(); add_h1_header "alice"
  [ "${CLI_HEADERS[0]}" = "X-HackerOne-Research: alice" ] || { echo "FAIL: add_h1_header"; fail=1; }

  # header collision: CLI wins over config for the same name
  td=$(mktemp -d)
  mkdir -p "$td/.config/recon"
  printf 'X-Dup: fromconfig\nX-Only: cfgval\n' > "$td/.config/recon/headers.conf"
  ( HOME="$td" CLI_HEADERS=("X-Dup: fromcli") NO_HEADERS=0
    build_headers >/dev/null 2>&1
    dup=0; only=0
    for x in "${CUSTOM_HEADERS[@]}"; do
      [ "$x" = "X-Dup: fromcli" ] && dup=1
      [ "$x" = "X-Dup: fromconfig" ] && { echo "FAIL: config header should have lost collision"; exit 3; }
      [ "$x" = "X-Only: cfgval" ] && only=1
    done
    [ "$dup" -eq 1 ] || { echo "FAIL: CLI header missing after collision"; exit 3; }
    [ "$only" -eq 1 ] || { echo "FAIL: non-colliding config header dropped"; exit 3; }
    exit 0
  ) || fail=1
  rm -rf "$td"

  # --- redaction: name-based and text-based ---
  [ "$(redact_header 'Authorization: Bearer abc')" = "Authorization: [REDACTED]" ] \
    || { echo "FAIL: redact_header name-based"; fail=1; }
  [ "$(redact_header 'X-Foo: bar')" = "X-Foo: bar" ] \
    || { echo "FAIL: redact_header false positive"; fail=1; }
  SENS_RAW=("supersecretvalue"); SENS_RED=("[REDACTED]")
  case "$(redact_text 'x supersecretvalue y')" in *'[REDACTED]'*) ;; *) echo "FAIL: redact_text raw"; fail=1 ;; esac
  SENS_RAW=(); SENS_RED=()
  case "$(redact_text 'token=ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789')" in *'[REDACTED]'*) ;; *) echo "FAIL: redact_text 32+ run"; fail=1 ;; esac

  # --- regex scope mode ---
  scope_setup_regex "example.com"
  host_in_scope "example.com" || { echo "FAIL: regex apex"; fail=1; }
  host_in_scope "api.example.com" || { echo "FAIL: regex subdomain"; fail=1; }
  host_in_scope "evil.com" && { echo "FAIL: regex accepted out-of-scope"; fail=1; }
  host_in_scope "notexample.com" && { echo "FAIL: regex suffix confusion"; fail=1; }

  scope_setup_regex "example.com" "api-*.example.com"
  host_in_scope "api-prod.example.com" || { echo "FAIL: regex narrowed positive"; fail=1; }
  host_in_scope "www.example.com" && { echo "FAIL: regex narrowed should reject"; fail=1; }

  # --- exact scope mode ---
  tf=$(mktemp)
  printf 'app.example.com\nexample.com\n# comment\n\nwww.example.org\n' > "$tf"
  scope_setup_exact "$tf"
  host_in_scope "app.example.com" || { echo "FAIL: exact known host"; fail=1; }
  host_in_scope "beta.example.com" && { echo "FAIL: exact accepted unlisted sub"; fail=1; }
  host_in_scope "www.example.org" || { echo "FAIL: exact second host"; fail=1; }
  rm -f "$tf"

  # --- cidr scope mode ---
  scope_setup_cidr "203.0.113.0/24"
  host_in_scope "203.0.113.5" || { echo "FAIL: cidr inside"; fail=1; }
  host_in_scope "203.0.114.5" && { echo "FAIL: cidr outside"; fail=1; }
  host_in_scope "example.com" && { echo "FAIL: cidr accepted hostname"; fail=1; }

  # --- exclude patterns: glob, literal IP, CIDR ---
  scope_setup_regex "example.com"
  EXCLUDE_PATTERNS=("*.internal.example.com")
  host_in_scope "db.internal.example.com" && { echo "FAIL: -x glob not applied"; fail=1; }
  host_in_scope "api.example.com" || { echo "FAIL: -x glob over-matched"; fail=1; }
  EXCLUDE_PATTERNS=("blog.example.com")
  host_in_scope "blog.example.com" && { echo "FAIL: -x literal host"; fail=1; }
  host_in_scope "blog2.example.com" || { echo "FAIL: -x literal over-matched"; fail=1; }
  scope_setup_cidr "10.0.0.0/8"
  EXCLUDE_PATTERNS=("10.1.2.0/24")
  host_in_scope "10.1.2.3" && { echo "FAIL: -x CIDR not applied"; fail=1; }
  host_in_scope "10.9.9.9" || { echo "FAIL: -x CIDR over-matched"; fail=1; }
  EXCLUDE_PATTERNS=("10.5.5.5")
  host_in_scope "10.5.5.5" && { echo "FAIL: -x literal IP not applied"; fail=1; }
  EXCLUDE_PATTERNS=()

  # --- CIDR math ---
  read -r lo hi < <(cidr_bounds "203.0.113.0/30")
  [ "$(int2ip "$lo")" = "203.0.113.0" ] || { echo "FAIL: cidr_bounds lo"; fail=1; }
  [ "$(int2ip "$hi")" = "203.0.113.3" ] || { echo "FAIL: cidr_bounds hi"; fail=1; }

  # --- slug ---
  [ "$(slug '*.example.com')" = "wild.example.com" ] || { echo "FAIL: slug standalone wildcard"; fail=1; }
  [ "$(slug 'api-*.example.com')" = "api-_.example.com" ] || { echo "FAIL: slug embedded wildcard"; fail=1; }
  [ "$(slug '10.0.0.0/24')" = "10.0.0.0_24" ] || { echo "FAIL: slug cidr"; fail=1; }
  [ "$(slug 'Example.COM')" = "example.com" ] || { echo "FAIL: slug lowercase"; fail=1; }

  # --- public_suffix_root (heuristic path; PSL may be absent) ---
  [ "$(PSL_FILE=/nonexistent public_suffix_root 'x.example.com')" = "example.com" ] \
    || { echo "FAIL: psl_root simple"; fail=1; }
  [ "$(PSL_FILE=/nonexistent public_suffix_root 'a.b.example.co.uk')" = "example.co.uk" ] \
    || { echo "FAIL: psl_root two-level"; fail=1; }

  # --- marker skip logic ---
  td=$(mktemp -d)
  ( LOG_DIR="$td" SCRIPT_ID=99 FORCE=0 ONLY="" PHASES=(a b c)
    out="$td/out.txt"; echo data > "$out"
    mark_done a
    resume_ok a "$out" >/dev/null || { echo "FAIL: resume_ok should skip"; exit 3; }
    FORCE=1
    resume_ok a "$out" >/dev/null && { echo "FAIL: --force should rerun"; exit 3; }
    FORCE=0
    : > "$out"
    resume_ok a "$out" >/dev/null && { echo "FAIL: empty output should rerun"; exit 3; }
    exit 0
  ) || fail=1
  rm -rf "$td"

  if [ "$fail" -eq 0 ]; then
    echo "reconlib.sh selftest: ALL PASS"
    return 0
  else
    echo "reconlib.sh selftest: FAILURES ABOVE"
    return 1
  fi
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  if [ "${1:-}" = "--selftest" ]; then
    _selftest_main
    exit $?
  else
    echo "reconlib.sh is a library meant to be sourced, e.g.:" >&2
    echo "  . \"\$(dirname \"\$0\")/reconlib.sh\"" >&2
    echo "Run with --selftest to verify this library's own logic." >&2
    exit 1
  fi
fi