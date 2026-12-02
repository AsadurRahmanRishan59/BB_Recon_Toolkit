#!/usr/bin/env bash
# =====================================================================
# Authorized bug bounty testing only.
# =====================================================================
#
# 01-company-asset-discovery.sh - from a company name, discover candidate
# root domains, ASNs and ranges, then heuristically test which candidates
# plausibly belong to the company.  Group A.  Script id: 01.
#
# Confirms scope: no (it has no scope). E1 (verify_owner: WHOIS/DNS/TLS on
# candidates) and E2 (ip_recon: probes of verified ranges) are its gates.
#
# Phases: asn -> free_sources -> paid_sources -> consolidate ->
#         verify_owner -> ip_recon -> summary
#   (ip_recon follows verify_owner so only verified ranges are probed.)
#
# PASS in verify_owner is a HEURISTIC, not proof of ownership. Review by
# hand before using any candidate as scope.
# =====================================================================

set -uo pipefail

VERSION="1.0.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./reconlib.sh
. "$SCRIPT_DIR/reconlib.sh"

SCRIPT_ID="01"

COMPANY=""
OUT_DIR=""
FROM_FILE=""
RATE=2
IP_RATE=50
IP_MAX=4096
# CONFIRM_COUNT comes from reconlib (used by --confirm-count via confirm_typed)

PHASES=(asn free_sources paid_sources consolidate verify_owner ip_recon summary)

SUFFIX_SET="inc ltd llc corp corporation co us usa group holdings"
GENERIC_SET="foundation university institute association society committee council trust charity research fund project academy school college hospital medical press journal magazine studio design software data labs airlines airline airways global international services solutions technologies systems bank financial online digital media network networks partners company limited america american united national"

HARD_FAIL=0

usage() {
  cat <<'EOF'
Usage: 01-company-asset-discovery.sh -k "<company name>" [options]

  Authorized bug bounty testing only. Discovers CANDIDATE assets for a
  company and heuristically tests ownership. PASS is a heuristic, not proof.

Required:
  -k "<company name>"    quote multi-word names

Options:
  -o <dir>               output dir (default ./company-discovery-<company_slug>)
  --from-file <file>     one domain per line, appended to the candidate pool
                         before consolidate (no bypass of verify_owner)
  --rate <N>             req/sec to third parties / between verify domains (default 2)
  --ip-rate <N>          packets/req per sec in ip_recon (default 50)
  --ip-max <N>           refuse ip_recon if verified-range IP count > N (default 4096)
  --confirm-count <N>    typed-confirmation answer for non-TTY ip_recon (= IP count)
  -H "Name: value" / -H1 <user> / -HBB <user> / --no-headers   (ip_recon only)
  --force                ignore resume markers
  --only <phase>         asn|free_sources|paid_sources|consolidate|verify_owner|ip_recon|summary
  --dry-run              print every phase/tool/API it would call; zero network
  -q, -h/--help
  --selftest             assert N(), match rule, company_slug, public_suffix_root, CIDR lookup

Env vars (each source skipped with a warning if unset):
  SECURITYTRAILS_API_KEY  CENSYS_API_ID  CENSYS_API_SECRET  SHODAN_API_KEY
  GITHUB_TOKEN   PSL_FILE (default /usr/share/publicsuffix/public_suffix_list.dat)
EOF
}

# =====================================================================
# Pure functions (selftest targets)
# =====================================================================
company_slug() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//'
}

# N(s): lowercase -> non-[a-z0-9] to spaces -> tokenize -> iterative trailing
# suffix strip (never empty: if all tokens are suffixes, keep the original).
norm_tokens() {
  local s="$1"; local -a toks orig
  s=$(printf '%s' "$s" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/ /g; s/^ +//; s/ +$//')
  read -r -a toks <<<"$s"
  orig=("${toks[@]+"${toks[@]}"}")
  local last
  while [ "${#toks[@]}" -gt 0 ]; do
    last="${toks[$(( ${#toks[@]} - 1 ))]}"
    case " $SUFFIX_SET " in
      *" $last "*) unset 'toks[${#toks[@]}-1]'; toks=("${toks[@]+"${toks[@]}"}") ;;
      *) break ;;
    esac
  done
  if [ "${#toks[@]}" -eq 0 ]; then printf '%s' "${orig[*]}"; else printf '%s' "${toks[*]}"; fi
}

# match_rule <normA> <normB>: 0 if they share a whole token len>=4 not generic.
match_rule() {
  local a="$1" b="$2" t
  for t in $a; do
    [ "${#t}" -ge 4 ] || continue
    case " $GENERIC_SET " in *" $t "*) continue ;; esac
    case " $b " in *" $t "*) return 0 ;; esac
  done
  return 1
}

# org_matches_company <org string>: 0 if the org string matches the company.
org_matches_company() {
  local org="$1" na nb
  [ -n "$org" ] || return 1
  na=$(norm_tokens "$COMPANY"); nb=$(norm_tokens "$org")
  match_rule "$na" "$nb"
}

# cidr_for_ip <ip> <ranges_file> -> echoes the first CIDR containing ip (col 1), or fails
cidr_for_ip() {
  local ip="$1" f="$2" cidr lo hi v
  is_ipv4 "$ip" || return 1
  v=$(ip2int "$ip")
  while IFS=$'\t' read -r cidr _; do
    [ -n "$cidr" ] || continue
    read -r lo hi < <(cidr_bounds "$cidr") 2>/dev/null || continue
    if [ "$v" -ge "$lo" ] && [ "$v" -le "$hi" ]; then printf '%s' "$cidr"; return 0; fi
  done < "$f"
  return 1
}

# dedupe_cidrs: stdin = one CIDR per line (extra tab columns are ignored).
# stdout = IPv4 CIDRs with nested/duplicate blocks removed, sorted.
# CIDR blocks either nest or are disjoint, so after sorting by start
# (ascending) and end (descending), a block whose start is <= the highest
# end seen so far lies inside an earlier block and is dropped.
# IPv6 lines are skipped (the toolkit's math is IPv4-only).
dedupe_cidrs() {
  local cidr lo hi pfx
  while IFS=$'\t ' read -r cidr _; do
    [ -n "$cidr" ] || continue
    case "$cidr" in *:*) continue ;; esac
    read -r lo hi < <(cidr_bounds "$cidr") 2>/dev/null || continue
    pfx="${cidr#*/}"
    printf '%s %s %s/%s\n' "$lo" "$hi" "$(int2ip "$lo")" "$pfx"
  done | LC_ALL=C sort -k1,1n -k2,2nr -u | awk 'BEGIN{m=-1} $1>m {print $3; m=$2}'
}

# =====================================================================
# Wrapper (§5.0.10): run_asn_org <company> -> TSV AS<n>\t<org>\t<cidr|->
# =====================================================================
run_asn_org() {
  local company="$1" got=0
    if have amass; then
    amass intel -org "$company" 2>>"$LOG_FILE" | awk '
      /^ASN:[[:space:]]*[0-9]+/ {
        # v4: "ASN: 14907 - WIKIMEDIA - Wikimedia Foundation Inc."
        asn = "AS" $2
        org = $0
        sub(/^ASN:[[:space:]]*[0-9]+[[:space:]]*-[[:space:]]*/, "", org)
        printf "%s\t%s\t-\n", asn, org
        next
      }
      /^[[:space:]]+[0-9a-fA-F:.]+\/[0-9]+[[:space:]]*$/ {
        # v4 CIDR line belonging to the last ASN
        c = $1
        if (asn != "") printf "%s\t%s\t%s\n", asn, org, c
        next
      }
      /^AS[0-9]+/ {
        # v3: "AS14907, Org Name"
        a = $0; sub(/[,[:space:]].*/, "", a)
        o = $0; sub(/^AS[0-9]+[,[:space:]]+/, "", o)
        printf "%s\t%s\t-\n", a, o
      }
    '
    got=1
  fi
  if have asnmap; then
    asnmap -org "$company" -silent 2>>"$LOG_FILE" | while IFS= read -r cidr; do
      [ -n "$cidr" ] && printf '%s\t%s\t%s\n' "AS0" "$company" "$cidr"
    done
    got=1
  fi
  # metabigor only if neither produced anything
  if [ "$got" -eq 0 ] && have metabigor; then
    printf '%s\n' "$company" | metabigor net --org 2>>"$LOG_FILE" | while IFS= read -r line; do
      local asn cidr
      asn=$(printf '%s' "$line" | grep -oE 'AS[0-9]+' | head -1); [ -n "$asn" ] || asn="AS0"
      cidr=$(printf '%s' "$line" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+' | head -1)
      printf '%s\t%s\t%s\n' "$asn" "$company" "${cidr:--}"
    done
  fi
}

# =====================================================================
# Arg parsing
# =====================================================================
parse_args() {
  local a
  while [ $# -gt 0 ]; do
    a="$1"
    case "$a" in
      -k) [ $# -ge 2 ] || { echo "-k requires a company name" >&2; exit 2; }; COMPANY="$2"; shift 2 ;;
      -o) [ $# -ge 2 ] || { echo "-o requires a dir" >&2; exit 2; }; OUT_DIR="$2"; shift 2 ;;
      --from-file) [ $# -ge 2 ] || { echo "--from-file requires a file" >&2; exit 2; }; FROM_FILE="$2"; shift 2 ;;
      --rate) [ $# -ge 2 ] || { echo "--rate requires a number" >&2; exit 2; }; RATE="$2"; shift 2 ;;
      --ip-rate) [ $# -ge 2 ] || { echo "--ip-rate requires a number" >&2; exit 2; }; IP_RATE="$2"; shift 2 ;;
      --ip-max) [ $# -ge 2 ] || { echo "--ip-max requires a number" >&2; exit 2; }; IP_MAX="$2"; shift 2 ;;
      --confirm-count) [ $# -ge 2 ] || { echo "--confirm-count requires a number" >&2; exit 2; }; CONFIRM_COUNT="$2"; shift 2 ;;
      -H) [ $# -ge 2 ] || { echo "-H requires a value" >&2; exit 2; }; add_raw_header "$2" || exit 2; shift 2 ;;
      -H1) [ $# -ge 2 ] || { echo "-H1 requires a username" >&2; exit 2; }; add_h1_header "$2" || exit 2; shift 2 ;;
      -HBB) [ $# -ge 2 ] || { echo "-HBB requires a username" >&2; exit 2; }; add_hbb_header "$2" || exit 2; shift 2 ;;
      --no-headers) NO_HEADERS=1; shift ;;
      --force) FORCE=1; shift ;;
      --only) [ $# -ge 2 ] || { echo "--only requires a phase" >&2; exit 2; }; ONLY="$2"; shift 2 ;;
      --dry-run) DRY_RUN=1; shift ;;
      -q) QUIET=1; shift ;;
      -h|--help) usage; exit 0 ;;
      --selftest) _selftest; exit $? ;;
      *) echo "unexpected argument: $a" >&2; usage >&2; exit 2 ;;
    esac
  done
  [ -n "$COMPANY" ] || { echo "missing required -k <company name>" >&2; usage >&2; exit 2; }
  if [ -n "$ONLY" ]; then
    case "$ONLY" in asn|free_sources|paid_sources|consolidate|verify_owner|ip_recon|summary) ;;
      *) echo "invalid --only phase '$ONLY'" >&2; exit 2 ;; esac
  fi
}

set_paths() {
  [ -n "$OUT_DIR" ] || OUT_DIR="./company-discovery-$(company_slug "$COMPANY")"
  case "$OUT_DIR" in /*) ;; *) OUT_DIR="$PWD/${OUT_DIR#./}" ;; esac
  OUT_DIR="${OUT_DIR%/}"
  LOG_DIR="$OUT_DIR/logs"
  ASN_LIST="$OUT_DIR/asn_list.txt"
  NET_RANGES="$OUT_DIR/network_ranges.txt"
  FREE_DOMS="$OUT_DIR/free_source_domains.txt"
  PAID_DOMS="$OUT_DIR/paid_source_domains.txt"
  CAND_ROOTS="$OUT_DIR/candidate_root_domains.txt"
  VERIFIED="$OUT_DIR/verified_candidates.txt"
  UNVERIFIED="$OUT_DIR/unverified_candidates.txt"
  VERIF_REPORT="$OUT_DIR/verification_report.tsv"
  VERIFIED_RANGES="$OUT_DIR/verified_ranges.txt"
  LIVE_IPS="$OUT_DIR/live_ips.txt"
  IP_HTTP="$OUT_DIR/ip_http_metadata.json"
  IP_DNS="$OUT_DIR/ip_dns_metadata.json"
  DOMS_FROM_IPS="$OUT_DIR/domains_from_ips.txt"
  SUMMARY="$OUT_DIR/summary.txt"
}

# =====================================================================
# Phases
# =====================================================================
phase_asn() {
  selected asn || return 0
  log "# ---- Phase: asn ----"
  if resume_ok asn "$ASN_LIST"; then return 0; fi
  begin_phase asn
  local raw; raw=$(mktemp)
  run_asn_org "$COMPANY" > "$raw" 2>>"$LOG_FILE" || true
  # asn_list.txt: AS<n>\t<org>, sorted unique (drop placeholder AS0 rows w/o org)
  awk -F'\t' 'NF>=2 && $1!="" && $1!="AS0" {print $1"\t"$2}' "$raw" | usort > "$ASN_LIST" || : > "$ASN_LIST"
  # network_ranges.txt: <cidr>\tAS<n>, sorted unique (only rows with a cidr)
  awk -F'\t' 'NF>=3 && $3!="-" && $3!="" {print $3"\t"$1}' "$raw" | usort > "$NET_RANGES" || : > "$NET_RANGES"
  rm -f "$raw"
  log "asn: $(count_lines "$ASN_LIST") ASNs, $(count_lines "$NET_RANGES") ranges"
  mark_done asn
}

phase_free_sources() {
  selected free_sources || return 0
  log "# ---- Phase: free_sources ----"
  if resume_ok free_sources "$FREE_DOMS"; then return 0; fi
  begin_phase free_sources
  : > "$FREE_DOMS"
  local crt_ok=0
  if have curl && have jq; then
    local enc crt try code
    enc=$(printf '%s' "$COMPANY" | sed -E 's/ /+/g')
    crt=$(mktemp)
    for try in 1 2 3; do
      code=$(curl -sS --max-time 60 -o "$crt" -w '%{http_code}' "https://crt.sh/?q=${enc}&output=json" 2>>"$LOG_FILE") || code=000
      if [ "$code" = "200" ] && jq -e . "$crt" >/dev/null 2>&1; then crt_ok=1; break; fi
      warn "crt.sh attempt $try/3 failed (HTTP $code)"
      [ "$try" -lt 3 ] && sleep $((try * 10))
    done
    if [ "$crt_ok" -eq 1 ]; then
      jq -r '.[] | (.common_name // empty), (.name_value // empty)' "$crt" 2>/dev/null \
        | tr ',' '\n' | sed -E 's/^\*\.//; s/^[[:space:]]+//; s/[[:space:]]+$//' \
        | grep -Ei '^[a-z0-9.-]+\.[a-z]{2,}$' | tr '[:upper:]' '[:lower:]' | usort > "$FREE_DOMS" || true
    fi
    rm -f "$crt"
    rate_sleep "$RATE"
  else
    warn "crt.sh skipped (needs curl + jq)"
  fi
  # Manual steps -- printed, never fetched.
  say "manual (collect and feed back via --from-file):"
  say "  Google dork: intext:\"© $COMPANY\""
  say "  Google dork: intitle:\"$COMPANY\""
  say "  Google dork: \"$COMPANY\" \"all rights reserved\""
  say "  Reverse-WHOIS: search a reverse-whois service for \"$COMPANY\""
  if [ "$crt_ok" -eq 1 ]; then
    log "free_sources: $(count_lines "$FREE_DOMS") domains from crt.sh"
    mark_done free_sources
  else
    warn "crt.sh unavailable: 0 domains here does NOT mean none exist. Phase NOT marked done; re-run later."
  fi
}

phase_paid_sources() {
  selected paid_sources || return 0
  log "# ---- Phase: paid_sources ----"
  if resume_ok paid_sources "$PAID_DOMS"; then return 0; fi
  begin_phase paid_sources
  local tmp; tmp=$(mktemp)

  if [ -n "${SECURITYTRAILS_API_KEY:-}" ] && have curl && have jq; then
    curl -sS --max-time 30 -H "APIKEY: $SECURITYTRAILS_API_KEY" -H 'Content-Type: application/json' \
      -d "{\"filter\":{\"whois_organization\":\"$COMPANY\"}}" \
      "https://api.securitytrails.com/v1/domains/list" 2>>"$LOG_FILE" \
      | jq -r '.records[]?.hostname // empty' 2>/dev/null >> "$tmp" || true
    rate_sleep "$RATE"
  else warn "SecurityTrails skipped (SECURITYTRAILS_API_KEY unset or curl/jq missing)"; fi

  if [ -n "${SHODAN_API_KEY:-}" ] && have curl && have jq; then
    local q
    for q in "org:\"$COMPANY\"" "ssl:\"$COMPANY\""; do
      curl -sS --max-time 30 "https://api.shodan.io/shodan/host/search?key=${SHODAN_API_KEY}&query=$(printf '%s' "$q" | sed 's/ /%20/g; s/"/%22/g')" 2>>"$LOG_FILE" \
        | jq -r '.matches[]?.hostnames[]? // empty' 2>/dev/null >> "$tmp" || true
      rate_sleep "$RATE"
    done
  else warn "Shodan skipped (SHODAN_API_KEY unset or curl/jq missing)"; fi

  if [ -n "${CENSYS_API_ID:-}" ] && [ -n "${CENSYS_API_SECRET:-}" ] && have curl && have jq; then
    curl -sS --max-time 30 -u "${CENSYS_API_ID}:${CENSYS_API_SECRET}" \
      "https://search.censys.io/api/v2/hosts/search?q=services.tls.certificates.leaf_data.subject.organization:%22$(printf '%s' "$COMPANY" | sed 's/ /%20/g')%22" 2>>"$LOG_FILE" \
      | jq -r '.result.hits[]?.dns.names[]? // empty' 2>/dev/null >> "$tmp" || true
    rate_sleep "$RATE"
  else warn "Censys skipped (CENSYS_API_ID/SECRET unset or curl/jq missing)"; fi

  if [ -n "${GITHUB_TOKEN:-}" ] && have curl; then
    curl -sS --max-time 30 -H "Authorization: token $GITHUB_TOKEN" -H "Accept: application/vnd.github.text-match+json" \
      "https://api.github.com/search/code?q=$(printf '%s' "$COMPANY" | sed 's/ /%20/g')" 2>>"$LOG_FILE" \
      | grep -oiE '[a-z0-9.-]+\.[a-z]{2,}' >> "$tmp" || true
    rate_sleep "$RATE"
  else warn "GitHub skipped (GITHUB_TOKEN unset or curl missing)"; fi

  sed -E 's/^\*\.//; s/\.$//' "$tmp" | tr '[:upper:]' '[:lower:]' | grep -Ei '^[a-z0-9.-]+\.[a-z]{2,}$' | grep -Eiv '\.(txt|md|png|jpe?g|gif|svg|ico|asp|aspx|php|html?|js|css|json|xml|ya?ml|adoc|pdf|csv|log|rst|toml|lock)$' | grep -Eiv '(^|\.)(github\.com|githubusercontent\.com|githubassets\.com|github\.io)$' | usort > "$PAID_DOMS" || : > "$PAID_DOMS"
  rm -f "$tmp"
  log "paid_sources: $(count_lines "$PAID_DOMS") candidate domains"
  mark_done paid_sources
}

phase_consolidate() {
  selected consolidate || return 0
  log "# ---- Phase: consolidate ----"
  if resume_ok consolidate "$CAND_ROOTS"; then return 0; fi
  begin_phase consolidate
  local tmp; tmp=$(mktemp)
  cat "$FREE_DOMS" "$PAID_DOMS" 2>/dev/null >> "$tmp"
  if [ -n "$FROM_FILE" ] && [ -r "$FROM_FILE" ]; then
    tr -d '\r' < "$FROM_FILE" | grep -Ev '^(#|$)' >> "$tmp"
  fi
  # lowercase, strip *., trailing dot; reduce each to registrable root
  local host root
  : > "$CAND_ROOTS.tmp"
  while IFS= read -r host; do
    host=$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]' | sed -E 's/^\*\.//; s/\.$//; s#^https?://##; s#/.*$##')
    [ -n "$host" ] || continue
    root=$(public_suffix_root "$host") || root="$host"
    printf '%s\n' "$root"
  done < "$tmp" | usort > "$CAND_ROOTS"
  rm -f "$tmp" "$CAND_ROOTS.tmp"
  log "consolidate: $(count_lines "$CAND_ROOTS") candidate root domains"
  mark_done consolidate
}

# --- verify_owner sources ---
vo_whois() { # <D> -> 0 if WHOIS org matches
  local D="$1" org
  have whois || return 1
  org=$(whois "$D" 2>>"$LOG_FILE" | grep -iE '^[[:space:]]*(Registrant|Admin) Organi[sz]ation:' | sed -E 's/^[^:]*:[[:space:]]*//' | head -1)
  printf '%s' "$org" | grep -Eiq 'redacted|privacy|proxy|whoisguard|data protected' && return 1
  org_matches_company "$org"
}
vo_tls() { # <D> -> 0 if cert O= matches (tries D then www.D)
  local D="$1" subj org host
  have openssl || return 1
  for host in "$D" "www.$D"; do
    subj=$(timeout 10 openssl s_client -connect "$host:443" -servername "$host" </dev/null 2>/dev/null | openssl x509 -noout -subject -nameopt RFC2253 2>/dev/null)
    [ -n "$subj" ] || continue
    org=$(printf '%s' "$subj" | grep -oE '(^|,)O=[^,]+' | sed -E 's/^,?O=//' | head -1)
    [ -n "$org" ] && org_matches_company "$org" && return 0
    [ "$host" = "$D" ] || break
  done
  return 1
}
vo_asn() { # <D> -> 0 if D's A record falls in a company range
  local D="$1" ip cidr asn org
  have dnsx || return 1
  ip=$(dnsx -a -resp-only -silent <<<"$D" 2>>"$LOG_FILE" | grep -oE '^[0-9.]+' | head -1)
  [ -n "$ip" ] || return 1
  cidr=$(cidr_for_ip "$ip" "$NET_RANGES") || return 1
  asn=$(awk -F'\t' -v c="$cidr" '$1==c{print $2; exit}' "$NET_RANGES")
  org=$(awk -F'\t' -v a="$asn" '$1==a{print $2; exit}' "$ASN_LIST")
  org_matches_company "$org"
}

phase_verify_owner() {
  selected verify_owner || return 0
  log "# ---- Phase: verify_owner (E1: WHOIS/DNS/TLS to candidates) ----"
  if [ ! -s "$CAND_ROOTS" ]; then warn "no candidate roots to verify"; : > "$VERIFIED"; : > "$UNVERIFIED"; return 0; fi
  if resume_ok verify_owner "$VERIF_REPORT"; then return 0; fi
  begin_phase verify_owner
  : > "$VERIFIED"; : > "$UNVERIFIED"; : > "$VERIF_REPORT"
  printf 'domain\twhois\ttls\tasn\tverdict\tevidence\n' >> "$VERIF_REPORT"

  local D w t asn n ev verdict
  while IFS= read -r D; do
    [ -n "$D" ] || continue
    w=no; t=no; asn=no; n=0; ev=""
    if vo_whois "$D"; then w=yes; n=$((n+1)); ev="${ev}whois;"; fi
    if vo_tls   "$D"; then t=yes; n=$((n+1)); ev="${ev}tls;"; fi
    if vo_asn   "$D"; then asn=yes; n=$((n+1)); ev="${ev}asn;"; fi
    if [ "$n" -ge 2 ]; then verdict=PASS; printf '%s\n' "$D" >> "$VERIFIED"
    elif [ "$n" -eq 1 ]; then verdict=PARTIAL; printf '%s\tPARTIAL\n' "$D" >> "$UNVERIFIED"
    else verdict=FAIL; printf '%s\tFAIL\n' "$D" >> "$UNVERIFIED"; fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$D" "$w" "$t" "$asn" "$verdict" "${ev:-none}" >> "$VERIF_REPORT"
    rate_sleep "$RATE"
  done < "$CAND_ROOTS"

  # verified_ranges.txt: rows of network_ranges whose ASN org matches the company
  : > "$VERIFIED_RANGES"
  local cidr as org
  while IFS=$'\t' read -r cidr as; do
    [ -n "$cidr" ] || continue
    org=$(awk -F'\t' -v a="$as" '$1==a{print $2; exit}' "$ASN_LIST")
    org_matches_company "$org" && printf '%s\t%s\n' "$cidr" "$as" >> "$VERIFIED_RANGES"
  done < "$NET_RANGES"

  log "verify_owner: $(count_lines "$VERIFIED") PASS, $(count_lines "$UNVERIFIED") unverified, $(count_lines "$VERIFIED_RANGES") verified ranges"
  say "NOTE: PASS is a heuristic, not proof of ownership. Review by hand before using as scope."
  mark_done verify_owner
}

phase_ip_recon() {
  selected ip_recon || return 0
  log "# ---- Phase: ip_recon (E2: probes of VERIFIED ranges only) ----"
  if [ ! -s "$VERIFIED_RANGES" ]; then warn "no verified ranges; skipping ip_recon"; return 0; fi
  if resume_ok ip_recon "$LIVE_IPS"; then return 0; fi

   # Collapse nested/duplicate CIDRs and drop IPv6, so the count is true and
  # nothing is probed twice.
  local v6 total=0 cidr lo hi
  v6=$(awk -F'\t' '$1 ~ /:/' "$VERIFIED_RANGES" | wc -l | tr -d ' ')
  [ "$v6" -gt 0 ] && warn "ip_recon: ignoring $v6 IPv6 range(s) (IPv4 only)"
  awk -F'\t' '{print $1}' "$VERIFIED_RANGES" | dedupe_cidrs > "$OUT_DIR/.ranges.tmp"
  if [ ! -s "$OUT_DIR/.ranges.tmp" ]; then
    warn "no IPv4 verified ranges; skipping ip_recon"
    rm -f "$OUT_DIR/.ranges.tmp"; return 0
  fi
  while IFS= read -r cidr; do
    read -r lo hi < <(cidr_bounds "$cidr") || continue
    total=$(( total + (hi - lo + 1) ))
  done < "$OUT_DIR/.ranges.tmp"
  log "verified ranges cover $total unique IPv4 address(es) in $(count_lines "$OUT_DIR/.ranges.tmp") block(s)"
  if [ "$total" -gt "$IP_MAX" ]; then
    warn "ip_recon: $total IPs exceeds --ip-max $IP_MAX; raise --ip-max or narrow ranges (phase hard-fails)"
    HARD_FAIL=1; rm -f "$OUT_DIR/.ranges.tmp"; return 0
  fi

  if ! confirm_typed "$total" "Type the IP count ($total) to confirm probing verified ranges:"; then
    warn "ip_recon not confirmed; skipping"
    rm -f "$OUT_DIR/.ranges.tmp"; return 0
  fi
  begin_phase ip_recon
  HEADERS_ALLOWED=1

  : > "$LIVE_IPS"; : > "$IP_HTTP"; : > "$IP_DNS"; : > "$DOMS_FROM_IPS"
  if have nmap; then
    nmap -sn -n -PE -PP --max-rate "$IP_RATE" -iL "$OUT_DIR/.ranges.tmp" 2>>"$LOG_FILE" \
      | grep -oE '([0-9]+\.){3}[0-9]+' | usort > "$LIVE_IPS" || true
  else warn "nmap missing; cannot ping-sweep verified ranges"; fi

  if [ -s "$LIVE_IPS" ] && have naabu; then
    naabu -l "$LIVE_IPS" -p 80,443,8080,8443 -rate "$IP_RATE" -silent > "$OUT_DIR/.openports.tmp" 2>>"$LOG_FILE" || true
  fi
  if [ -s "$OUT_DIR/.openports.tmp" ] && have httpx; then
    local -a H=(); local h
    for h in ${CUSTOM_HEADERS[@]+"${CUSTOM_HEADERS[@]}"}; do H+=(-H "$h"); done
    httpx -l "$OUT_DIR/.openports.tmp" -tls-grab -json -rl "$IP_RATE" "${H[@]}" 2>>"$LOG_FILE" > "$IP_HTTP" || true
  fi
  if [ -s "$LIVE_IPS" ] && have dnsx; then
    dnsx -l "$LIVE_IPS" -ptr -a -aaaa -cname -ns -mx -txt -resp -json 2>>"$LOG_FILE" > "$IP_DNS" || true
  fi
  # extract hostnames from httpx tls + dnsx ptr -> domains_from_ips.txt (unfiltered)
  if have jq; then
    { jq -r '(.tls.subject_cn // empty), (.tls.subject_an[]? // empty), (.host // empty)' "$IP_HTTP" 2>/dev/null
      jq -r '.ptr[]? // empty' "$IP_DNS" 2>/dev/null; } | tr '[:upper:]' '[:lower:]' | grep -Ei '^[a-z0-9.-]+\.[a-z]{2,}$' | usort > "$DOMS_FROM_IPS" || true
  fi
  # append new roots as <root>\tFROM_IP to unverified_candidates.txt (never verified)
  local host root
  while IFS= read -r host; do
    root=$(public_suffix_root "$host") || root="$host"
    grep -qxF "$root" "$VERIFIED" 2>/dev/null && continue
    grep -qF "$(printf '%s\tFROM_IP' "$root")" "$UNVERIFIED" 2>/dev/null && continue
    printf '%s\tFROM_IP\n' "$root" >> "$UNVERIFIED"
  done < "$DOMS_FROM_IPS"
  rm -f "$OUT_DIR/.ranges.tmp" "$OUT_DIR/.openports.tmp"
  log "ip_recon: $(count_lines "$LIVE_IPS") live IPs, $(count_lines "$DOMS_FROM_IPS") hostnames from IPs"
  mark_done ip_recon
}

phase_summary() {
  selected summary || return 0
  log "# ---- Phase: summary ----"
  {
    printf '%-22s%s\n' "Company:"            "$COMPANY"
    printf '%-22s%s\n' "ASNs:"               "$(count_lines "$ASN_LIST")"
    printf '%-22s%s\n' "Network ranges:"     "$(count_lines "$NET_RANGES")"
    printf '%-22s%s\n' "Free-source domains:" "$(count_lines "$FREE_DOMS")"
    printf '%-22s%s\n' "Paid-source domains:" "$(count_lines "$PAID_DOMS")"
    printf '%-22s%s\n' "Candidate roots:"    "$(count_lines "$CAND_ROOTS")"
    printf '%-22s%s\n' "Verified (PASS):"    "$(count_lines "$VERIFIED")"
    printf '%-22s%s\n' "Unverified:"         "$(count_lines "$UNVERIFIED")"
    printf '%-22s%s\n' "Verified ranges:"    "$(count_lines "$VERIFIED_RANGES")"
    printf '%-22s%s\n' "Live IPs:"           "$(count_lines "$LIVE_IPS")"
    printf '%-22s%s\n' "Output dir:"         "$OUT_DIR"
    printf '\nPASS is a heuristic, not proof of ownership. Review by hand.\n'
  } > "$SUMMARY"
  while IFS= read -r l; do log "$l"; done < "$SUMMARY"
}

# =====================================================================
# Dry run
# =====================================================================
do_dry_run() {
  say "DRY RUN -- zero network calls. Company: $COMPANY  Output: $OUT_DIR"
  say "phase asn:           run_asn_org via amass intel -org, asnmap -org, metabigor net --org (fallback)"
  say "phase free_sources:  crt.sh identity JSON; prints Google dorks + reverse-WHOIS (manual, via --from-file)"
  say "phase paid_sources:  SecurityTrails$([ -n "${SECURITYTRAILS_API_KEY:-}" ] && echo '(key set)' || echo '(skip:no key)'), Shodan$([ -n "${SHODAN_API_KEY:-}" ] && echo '(key set)' || echo '(skip:no key)'), Censys$([ -n "${CENSYS_API_ID:-}" ] && echo '(id set)' || echo '(skip:no id)'), GitHub$([ -n "${GITHUB_TOKEN:-}" ] && echo '(token set)' || echo '(skip:no token)')"
  say "phase consolidate:   union -> public_suffix_root -> candidate_root_domains.txt"
  say "phase verify_owner:  per candidate: whois, openssl s_client :443 (-servername), dnsx A -> ASN match (E1)"
  say "phase ip_recon:      typed IP-count confirm; nmap -sn, naabu -p 80,443,8080,8443, httpx -tls-grab, dnsx (E2, verified ranges only)"
  say "phase summary:       summary.txt"
  say "rates: --rate $RATE/s (3P + between verify domains), --ip-rate $IP_RATE/s (ip_recon), --ip-max $IP_MAX"
}

# =====================================================================
# Self-test
# =====================================================================
_selftest() {
  local fail=0
  # company_slug
  [ "$(company_slug 'Example Corp, Inc.')" = "example-corp-inc" ] || { echo "FAIL: company_slug"; fail=1; }
  [ "$(company_slug '  ACME--Widgets!! ')" = "acme-widgets" ] || { echo "FAIL: company_slug trim"; fail=1; }
  # N() normalization + suffix strip
  [ "$(norm_tokens 'Example Corp')" = "example" ] || { echo "FAIL: N strip corp ($(norm_tokens 'Example Corp'))"; fail=1; }
  [ "$(norm_tokens 'Example Corp Holdings')" = "example" ] || { echo "FAIL: N strip holdings"; fail=1; }
  [ "$(norm_tokens 'Acme Widgets')" = "acme widgets" ] || { echo "FAIL: N dash->space, no suffix ($(norm_tokens 'Acme Widgets'))"; fail=1; }
  [ "$(norm_tokens 'Foo-US LLC')" = "foo" ] || { echo "FAIL: N strips trailing us+llc ($(norm_tokens 'Foo-US LLC'))"; fail=1; }
  [ "$(norm_tokens 'Co Inc')" = "co inc" ] || { echo "FAIL: N all-suffix keeps original ($(norm_tokens 'Co Inc'))"; fail=1; }
  # match rule
  COMPANY="Example Corp"
  org_matches_company "Example Corp Holdings" || { echo "FAIL: match shared token"; fail=1; }
  org_matches_company "Global Services Ltd" && { echo "FAIL: match should reject generic-only"; fail=1; }
  match_rule "$(norm_tokens 'Ex')" "$(norm_tokens 'Example')" && { echo "FAIL: short token should not match"; fail=1; }
  # public_suffix_root (reconlib)
  [ "$(PSL_FILE=/nonexistent public_suffix_root 'a.b.example.co.uk')" = "example.co.uk" ] || { echo "FAIL: psl root"; fail=1; }
  # CIDR lookup
  local f; f=$(mktemp); printf '203.0.113.0/24\tAS1\n198.51.100.0/24\tAS2\n' > "$f"
  [ "$(cidr_for_ip 203.0.113.9 "$f")" = "203.0.113.0/24" ] || { echo "FAIL: cidr_for_ip hit"; fail=1; }
  cidr_for_ip 10.0.0.1 "$f" >/dev/null && { echo "FAIL: cidr_for_ip should miss"; fail=1; }
  rm -f "$f"
  if [ "$fail" -eq 0 ]; then echo "01 selftest: ALL PASS"; return 0; else echo "01 selftest: FAILURES ABOVE"; return 1; fi
}

# =====================================================================
# Main
# =====================================================================
main() {
  parse_args "$@"
  init_colors
  set_paths

  if [ "$DRY_RUN" -eq 1 ]; then do_dry_run; exit 0; fi

  mkdir -p "$OUT_DIR" "$LOG_DIR" || die 2 "cannot create $OUT_DIR"
  LOG_FILE="$LOG_DIR/01.run.log"; : >> "$LOG_FILE"; LOG_READY=1
  printf '\n===== 01-company-asset-discovery.sh %s run started %s =====\n' "$VERSION" "$(date '+%Y-%m-%d %H:%M:%S')" >> "$LOG_FILE"
  local l; for l in ${PRELOG[@]+"${PRELOG[@]}"}; do printf '%s\n' "$l" >> "$LOG_FILE"; done
  build_headers
  log "company: $COMPANY | output: $OUT_DIR | rate: ${RATE}/s"

  phase_asn
  phase_free_sources
  phase_paid_sources
  phase_consolidate
  phase_verify_owner
  phase_ip_recon
  local ONLY_SAVE="$ONLY"; ONLY=""
  phase_summary
  ONLY="$ONLY_SAVE"

  [ "$HARD_FAIL" -eq 1 ] && exit 1
  exit 0
}

main "$@"
exit 0
