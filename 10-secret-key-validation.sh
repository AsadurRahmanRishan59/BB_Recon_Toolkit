#!/usr/bin/env bash
# =====================================================================
# Authorized bug bounty testing only.
#
# 10-secret-key-validation.sh - validate candidate secrets (SecretFinder
# output) against the KEY'S OWN third-party service, never the bug bounty
# target.  Group D.  Script id: 10.  Confirms scope: n/a (E4 instead).
#
# Read-only checks only. LIVE / DEAD / UNKNOWN is the entire output; what
# you do with a LIVE key is your decision. Authenticating with a found key
# against its own service accesses a third party's (possibly the target's)
# account, which is why --program-policy-ack is required.
#
# Phases: classify -> per-type confirm + check -> report
# =====================================================================

set -uo pipefail

VERSION="2.0.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./reconlib.sh
. "$SCRIPT_DIR/reconlib.sh"

SCRIPT_ID="10"

SF_FILE=""
OUT_DIR=""
RATE=2
ASSUME_YES=0
POLICY_ACK=0

declare -A TYPE_ENABLED=( [aws]=1 [stripe]=1 [twilio]=1 [sendgrid]=1 [slack]=1 [github]=1 [google]=1 )

CLASSIFIED=""
RESULTS=""

usage() {
  cat <<'EOF'
Usage: 10-secret-key-validation.sh -i <sf_out.txt> --program-policy-ack [options]

  Validates candidate secrets against their OWN service. Never touches the
  bug bounty target.

Required:
  -i <file>              SecretFinder output (secrets/sf_out.txt: <js_url>\t<line>)
  --program-policy-ack   you confirm the program policy permits validating
                         discovered credentials (absent -> exit 2 before classify)

Options:
  -o <dir>               output dir (default: dir of -i)
  --rate <N>             checks/sec per key type (default 2)
  --only <types>         comma subset of aws,stripe,twilio,sendgrid,slack,github,google
  --yes                  skip the per-type y/N (NOT --program-policy-ack, NOT selection)
  -q, -h/--help
  --selftest             assert all 9 classification regexes + pairing window
EOF
}

mask() {
  local v="$1" n="${#1}"
  if [ "$n" -le 4 ]; then printf '****'; else printf '%s%s' "$(printf '%*s' $((n-4)) '' | tr ' ' '*')" "${v: -4}"; fi
}

parse_args() {
  local a
  while [ $# -gt 0 ]; do
    a="$1"
    case "$a" in
      -i) [ $# -ge 2 ] || { echo "-i requires a file" >&2; exit 2; }; SF_FILE="$2"; shift 2 ;;
      -o) [ $# -ge 2 ] || { echo "-o requires a dir" >&2; exit 2; }; OUT_DIR="$2"; shift 2 ;;
      --rate) [ $# -ge 2 ] || { echo "--rate requires a number" >&2; exit 2; }; RATE="$2"; shift 2 ;;
      --program-policy-ack) POLICY_ACK=1; shift ;;
      --only)
        [ $# -ge 2 ] || { echo "--only requires a list" >&2; exit 2; }
        local t; for t in aws stripe twilio sendgrid slack github google; do TYPE_ENABLED[$t]=0; done
        local _only; IFS=',' read -ra _only <<< "$2"
        for t in "${_only[@]}"; do
          t=$(printf '%s' "$t" | tr '[:upper:]' '[:lower:]' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
          if [ -n "${TYPE_ENABLED[$t]+x}" ]; then TYPE_ENABLED[$t]=1; else echo "unknown type in --only: $t" >&2; exit 2; fi
        done
        shift 2 ;;
      --yes) ASSUME_YES=1; shift ;;
      -q) QUIET=1; shift ;;
      -h|--help) usage; exit 0 ;;
      --selftest) _selftest; exit $? ;;
      *) echo "unexpected argument: $a" >&2; usage >&2; exit 2 ;;
    esac
  done
  [ -n "$SF_FILE" ] || { echo "missing required -i <sf_out.txt>" >&2; usage >&2; exit 2; }
  [ -r "$SF_FILE" ] || { echo "cannot read $SF_FILE" >&2; exit 2; }
}

enabled() { [ "${TYPE_ENABLED[$1]}" -eq 1 ]; }
emit_c()  { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$CLASSIFIED"; }

# =====================================================================
# Classification (exact §5,10 regexes; 5-line pairing window)
#   Reads the SecretFinder-line part (after the first tab) of each line.
# =====================================================================
classify_file() { # <sf_file> <classified_out>
  local sf="$1"; CLASSIFIED="$2"; : > "$CLASSIFIED"
  local -a VAL=(); local l
  while IFS= read -r l || [ -n "$l" ]; do
    case "$l" in *$'\t'*) VAL+=("${l#*$'\t'}") ;; *) VAL+=("$l") ;; esac
  done < "$sf"
  local n=${#VAL[@]} i m

  for ((i=0;i<n;i++)); do
    l="${VAL[$i]}"; [ -n "$l" ] || continue
    if enabled stripe;   then for m in $(grep -oE '\b(sk|rk)_(live|test)_[0-9A-Za-z]{24,99}\b' <<<"$l"); do emit_c stripe "$m" - "line $((i+1))"; done; fi
    if enabled sendgrid; then for m in $(grep -oE '\bSG\.[0-9A-Za-z_-]{22}\.[0-9A-Za-z_-]{43}\b' <<<"$l"); do emit_c sendgrid "$m" - "line $((i+1))"; done; fi
    if enabled slack;    then for m in $(grep -oE '\bxox[baprs]-[0-9A-Za-z-]{10,72}\b' <<<"$l"); do emit_c slack "$m" - "line $((i+1))"; done; fi
    if enabled github;   then for m in $(grep -oE '\bgh[pousr]_[0-9A-Za-z]{36}\b' <<<"$l"); do emit_c github "$m" - "line $((i+1))"; done; fi
    if enabled google;   then for m in $(grep -oE '\bAIza[0-9A-Za-z_-]{35}\b' <<<"$l"); do emit_c google "$m" - "line $((i+1))"; done; fi
  done

  # AWS: AKIA access key paired with nearest 40-char secret within 5 lines
  if enabled aws; then
    local -a AI=() AV=() SI=() SV=()
    for ((i=0;i<n;i++)); do
      for m in $(grep -oE '\bAKIA[0-9A-Z]{16}\b' <<<"${VAL[$i]}"); do AI+=("$i"); AV+=("$m"); done
      for m in $(grep -oE '\b[A-Za-z0-9/+=]{40}\b' <<<"${VAL[$i]}"); do SI+=("$i"); SV+=("$m"); done
    done
    _pair_within5 aws "best-effort pairing — CONFIRM MANUALLY" aws_id_only "AWS access key with no secret within 5 lines" \
      AI AV SI SV
  fi

  # Twilio: AC SID paired with nearest 32-hex token within 5 lines; token
  # requires 'token' on its own or the immediately preceding line (DECISIONS f)
  if enabled twilio; then
    local -a CI=() CV=() TI=() TV=()
    for ((i=0;i<n;i++)); do
      for m in $(grep -oE '\bAC[0-9a-f]{32}\b' <<<"${VAL[$i]}"); do CI+=("$i"); CV+=("$m"); done
      local has=0
      grep -qi 'token' <<<"${VAL[$i]}" && has=1
      [ "$i" -gt 0 ] && grep -qi 'token' <<<"${VAL[$((i-1))]}" && has=1
      if [ "$has" -eq 1 ]; then for m in $(grep -oE '\b[0-9a-f]{32}\b' <<<"${VAL[$i]}"); do TI+=("$i"); TV+=("$m"); done; fi
    done
    _pair_within5 twilio "best-effort pairing — CONFIRM MANUALLY" twilio_sid_only "Twilio SID with no token within 5 lines" \
      CI CV TI TV
  fi

  LC_ALL=C sort -u "$CLASSIFIED" -o "$CLASSIFIED"
}

# _pair_within5 <type> <ctx> <lone_type> <lone_ctx> <keyIdxArr> <keyValArr> <secIdxArr> <secValArr>
_pair_within5() {
  local typ="$1" ctx="$2" lone="$3" lonectx="$4"
  local -n __KI="$5" __KV="$6" __SI="$7" __SV="$8"
  local a s best bestd d
  for ((a=0;a<${#__KI[@]};a++)); do
    best=-1; bestd=999
    for ((s=0;s<${#__SI[@]};s++)); do
      d=$(( __KI[a]>__SI[s] ? __KI[a]-__SI[s] : __SI[s]-__KI[a] ))
      if [ "$d" -le 5 ] && [ "$d" -lt "$bestd" ]; then bestd=$d; best=$s; fi
    done
    if [ "$best" -ge 0 ]; then emit_c "$typ" "${__KV[$a]}" "${__SV[$best]}" "$ctx"
    else emit_c "$lone" "${__KV[$a]}" - "$lonectx"; fi
  done
}

# =====================================================================
# Confirm + check
# =====================================================================
confirm_type() {
  local t="$1" n
  n=$(awk -F'\t' -v t="$t" '$1==t' "$CLASSIFIED" | wc -l | tr -d ' ')
  [ "$n" -gt 0 ] || return 1
  log "-- $t: $n candidate(s) --"
  awk -F'\t' -v t="$t" '$1==t{print}' "$CLASSIFIED" | while IFS=$'\t' read -r ty v1 v2 ctx; do
    if [ "$v2" != "-" ]; then say "  $(mask "$v1")  +  $(mask "$v2")   ($ctx)"; else say "  $(mask "$v1")   ($ctx)"; fi
  done
  [ "$ASSUME_YES" -eq 1 ] && return 0
  printf 'Check these %s candidate %s key(s) against the real service now? [y/N]: ' "$n" "$t" >&2
  local ans=""; IFS= read -r ans || ans=""
  case "$ans" in y|Y) return 0 ;; *) log "skipped: $t (not confirmed)"; return 1 ;; esac
}

emit_r() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$RESULTS"; }

check_aws() {
  local id="$1" secret="$2" out
  have aws || { warn "aws CLI not installed; skipping AWS checks"; return; }
  out=$(AWS_ACCESS_KEY_ID="$id" AWS_SECRET_ACCESS_KEY="$secret" AWS_DEFAULT_REGION=us-east-1 aws sts get-caller-identity --output json 2>&1)
  if printf '%s' "$out" | grep -q '"Account"'; then
    local acct; acct=$(printf '%s' "$out" | grep -oE '"Account": *"[0-9]+"' | grep -oE '[0-9]+')
    emit_r aws "$(mask "$id")" LIVE "account=$acct"
  elif printf '%s' "$out" | grep -qiE 'InvalidClientTokenId|SignatureDoesNotMatch|AuthFailure'; then
    emit_r aws "$(mask "$id")" DEAD "-"
  else emit_r aws "$(mask "$id")" UNKNOWN "$(printf '%s' "$out" | head -c 120)"; fi
  rate_sleep "$RATE"
}
check_stripe() { local k="$1" c; c=$(curl -sS -o /dev/null -w '%{http_code}' -u "${k}:" --max-time 10 "https://api.stripe.com/v1/balance" 2>>"$LOG_FILE"); case "$c" in 200) emit_r stripe "$(mask "$k")" LIVE "http_$c";; 401) emit_r stripe "$(mask "$k")" DEAD "http_$c";; *) emit_r stripe "$(mask "$k")" UNKNOWN "http_$c";; esac; rate_sleep "$RATE"; }
check_twilio() { local s="$1" tk="$2" c; c=$(curl -sS -o /dev/null -w '%{http_code}' -u "${s}:${tk}" --max-time 10 "https://api.twilio.com/2010-04-01/Accounts/${s}.json" 2>>"$LOG_FILE"); case "$c" in 200) emit_r twilio "$(mask "$s")" LIVE "http_$c";; 401) emit_r twilio "$(mask "$s")" DEAD "http_$c";; *) emit_r twilio "$(mask "$s")" UNKNOWN "http_$c";; esac; rate_sleep "$RATE"; }
check_sendgrid() { local k="$1" c; c=$(curl -sS -o /dev/null -w '%{http_code}' -H "Authorization: Bearer ${k}" --max-time 10 "https://api.sendgrid.com/v3/scopes" 2>>"$LOG_FILE"); case "$c" in 200) emit_r sendgrid "$(mask "$k")" LIVE "http_$c";; 401) emit_r sendgrid "$(mask "$k")" DEAD "http_$c";; *) emit_r sendgrid "$(mask "$k")" UNKNOWN "http_$c";; esac; rate_sleep "$RATE"; }
check_slack() { local k="$1" o; o=$(curl -sS -X POST -H "Authorization: Bearer ${k}" --max-time 10 "https://slack.com/api/auth.test" 2>>"$LOG_FILE"); if printf '%s' "$o" | grep -q '"ok":true'; then emit_r slack "$(mask "$k")" LIVE "$(printf '%s' "$o" | head -c 100)"; elif printf '%s' "$o" | grep -q '"ok":false'; then emit_r slack "$(mask "$k")" DEAD "-"; else emit_r slack "$(mask "$k")" UNKNOWN "-"; fi; rate_sleep "$RATE"; }
check_github() { local k="$1" c; c=$(curl -sS -o /dev/null -w '%{http_code}' -H "Authorization: token ${k}" --max-time 10 "https://api.github.com/user" 2>>"$LOG_FILE"); case "$c" in 200) emit_r github "$(mask "$k")" LIVE "http_$c";; 401) emit_r github "$(mask "$k")" DEAD "http_$c";; *) emit_r github "$(mask "$k")" UNKNOWN "http_$c";; esac; rate_sleep "$RATE"; }
check_google() {
  local k="$1" c body
  body=$(mktemp)
  c=$(curl -sS -o "$body" -w '%{http_code}' --max-time 10 "https://www.googleapis.com/discovery/v1/apis/customsearch/v1/rest?key=${k}" 2>>"$LOG_FILE")
  if [ "$c" = "200" ]; then emit_r google "$(mask "$k")" LIVE "discovery-doc accepted; may be restricted to another API (referrer/IP/API) and still live elsewhere"
  elif { [ "$c" = "400" ] || [ "$c" = "403" ]; } && grep -q 'API_KEY_INVALID' "$body"; then emit_r google "$(mask "$k")" DEAD "API_KEY_INVALID; caveat: a key restricted to another API may still be live there"
  else emit_r google "$(mask "$k")" UNKNOWN "http_$c; caveat: a key restricted to another API may still be live there"; fi
  rm -f "$body"; rate_sleep "$RATE"
}

phase_check() {
  RESULTS=$(mktemp)
  local t
  for t in stripe sendgrid slack github google; do
    enabled "$t" || continue
    if confirm_type "$t"; then
      awk -F'\t' -v t="$t" '$1==t{print $2}' "$CLASSIFIED" | usort | while IFS= read -r v; do [ -n "$v" ] && "check_$t" "$v"; done
    fi
  done
  if enabled aws; then
    if confirm_type aws; then
      awk -F'\t' '$1=="aws"{print $2"\t"$3}' "$CLASSIFIED" | while IFS=$'\t' read -r id sec; do [ -n "$id" ] && [ -n "$sec" ] && check_aws "$id" "$sec"; done
    fi
    local u; u=$(awk -F'\t' '$1=="aws_id_only"' "$CLASSIFIED" | wc -l | tr -d ' ')
    [ "$u" -gt 0 ] && warn "$u AWS access key(s) with no paired secret — left for manual review"
  fi
  if enabled twilio; then
    if confirm_type twilio; then
      awk -F'\t' '$1=="twilio"{print $2"\t"$3}' "$CLASSIFIED" | while IFS=$'\t' read -r s tk; do [ -n "$s" ] && [ -n "$tk" ] && check_twilio "$s" "$tk"; done
    fi
    local u2; u2=$(awk -F'\t' '$1=="twilio_sid_only"' "$CLASSIFIED" | wc -l | tr -d ' ')
    [ "$u2" -gt 0 ] && warn "$u2 Twilio SID(s) with no paired token — left for manual review"
  fi
}

phase_report() {
  local out="$OUT_DIR/key_status.txt"
  {
    printf 'type\tmasked_key\tstatus\tdetail\n'
    if [ -s "$RESULTS" ]; then cat "$RESULTS"; else printf '(no checks run — nothing confirmed or classified)\n'; fi
  } > "$out"
  log "written: $out"
  while IFS= read -r l; do say "$l"; done < "$out"
  local live; live=$(awk -F'\t' '$3=="LIVE"' "$RESULTS" 2>/dev/null | wc -l | tr -d ' '); [ -n "$live" ] || live=0
  [ "$live" -gt 0 ] && warn "$live key(s) LIVE. This script stops here — reporting is your decision."
}

# =====================================================================
# Self-test: all 9 classification regexes + pairing window
# =====================================================================
_selftest() {
  local fail=0 tf cf
  tf=$(mktemp); cf=$(mktemp)
  # exact-length fixtures: AWS secret=40, SendGrid 22.43, Google 35 after AIza,
  # GitHub 36 after ghp_, Twilio AC+32hex / token 32hex
  cat > "$tf" <<EOF
http://x/a.js	AWS key -> AKIAIOSFODNN7EXAMPLE
http://x/a.js	aws_secret -> ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef01234567
http://x/b.js	stripe sk_live_abcdef1234567890ABCDEF1234
http://x/b.js	sendgrid SG.ABCDEFGHIJKLMNOPQRSTUV.ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789abcdefg
http://x/c.js	slack xoxb-1234567890-ABCDEFGHIJ
http://x/c.js	github ghp_0123456789abcdefghijklmnopqrstuvwxyz
http://x/d.js	google AIzaABCDEFGHIJKLMNOPQRSTUVWXYZ012345678
http://x/e.js	twilio sid ACaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
http://x/e.js	auth_token = 0123456789abcdef0123456789abcdef
EOF
  TYPE_ENABLED=( [aws]=1 [stripe]=1 [twilio]=1 [sendgrid]=1 [slack]=1 [github]=1 [google]=1 )
  classify_file "$tf" "$cf"
  check_has() { grep -q "^$1	" "$cf" || { echo "FAIL: no $1 classified"; fail=1; }; }
  check_has aws; check_has stripe; check_has sendgrid; check_has slack; check_has github; check_has google; check_has twilio
  # aws pairing: AKIA + secret within 5 lines
  grep -q '^aws	AKIAIOSFODNN7EXAMPLE	ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef01234567	' "$cf" || { echo "FAIL: aws pairing"; fail=1; }
  # twilio pairing: SID + token (token on an 'auth_token' line)
  grep -q '^twilio	ACaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa	0123456789abcdef0123456789abcdef	' "$cf" || { echo "FAIL: twilio pairing"; fail=1; }
  # negative: a lone 32-hex with no 'token' context and no SID must NOT classify as twilio
  printf 'http://x/z.js\trandom 0123456789abcdef0123456789abcdef\n' > "$tf"
  classify_file "$tf" "$cf"
  grep -q '^twilio' "$cf" && { echo "FAIL: 32-hex without token/SID should not pair"; fail=1; }
  # negative: AWS secret pattern alone (no AKIA) must not classify
  printf 'http://x/z.js\tjust ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef01234567 here\n' > "$tf"
  classify_file "$tf" "$cf"
  grep -q '^aws	' "$cf" && { echo "FAIL: AWS secret alone should not classify"; fail=1; }
  rm -f "$tf" "$cf"
  if [ "$fail" -eq 0 ]; then echo "10 selftest: ALL PASS"; return 0; else echo "10 selftest: FAILURES ABOVE"; return 1; fi
}

main() {
  parse_args "$@"
  init_colors
  [ -n "$OUT_DIR" ] || OUT_DIR="$(dirname "$SF_FILE")"
  mkdir -p "$OUT_DIR" || { echo "cannot create $OUT_DIR" >&2; exit 2; }
  LOG_FILE="$OUT_DIR/10.run.log"; : >> "$LOG_FILE"; LOG_READY=1

  # --program-policy-ack required before any check (before classify)
  [ "$POLICY_ACK" -eq 1 ] || die 2 "--program-policy-ack is required (confirm the program permits validating discovered credentials)"

  log "10-secret-key-validation.sh $VERSION | input: $SF_FILE | rate: ${RATE}/s per type"
  log "every check hits the KEY'S OWN service (AWS/Stripe/Twilio/etc.), never the bug bounty target (E4)"

  CLASSIFIED=$(mktemp)
  classify_file "$SF_FILE" "$CLASSIFIED"
  log "classified: $(count_lines "$CLASSIFIED") candidate(s)"
  phase_check
  phase_report
  rm -f "$CLASSIFIED" "$RESULTS"
  exit 0
}

main "$@"
exit 0
