#!/usr/bin/env bash
# =====================================================================
# Authorized bug bounty testing only.
# =====================================================================
#
# 01-company-asset-discovery.sh - from a company name, discover candidate
# root domains, ASNs and ranges, then heuristically test which candidates
# plausibly belong to the company.  Group A.  Script id: 01.
#
# Confirms scope: no (it has no scope). E1 (verify_owner / seed_pivot /
# dns_enrich: WHOIS/DNS/TLS on candidates or --seed domains) and E2
# (ip_recon: probes of verified ranges) are its gates.
#
# Phases: asn -> free_sources -> paid_sources -> seed_pivot -> consolidate ->
#         verify_owner -> ip_recon -> dns_enrich -> summary
#   (ip_recon follows verify_owner so only verified ranges are probed;
#    seed_pivot and dns_enrich are no-ops unless --seed / --enrich-dns.)
#
# PASS in verify_owner is a HEURISTIC, not proof of ownership. Review by
# hand before using any candidate as scope. Seeds are YOUR assertion, never
# a verdict; anything derived from them stays an unverified candidate.
# =====================================================================

set -uo pipefail

VERSION="1.2.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./reconlib.sh
. "$SCRIPT_DIR/reconlib.sh"

SCRIPT_ID="01"

COMPANY=""
ALIASES=()
LEGAL_NAME=""
COUNTRY=""
SEEDS=()
OUT_DIR=""
FROM_FILE=""
RATE=2
IP_RATE=50
IP_MAX=4096
RIR_VERIFY=0
ENRICH_DNS=0
ENRICH_MAX=50
STALE_MONTHS=24
VERIFY_LIMIT=0
RANGES_FILE=""
SKIP_IP_RECON=0
# CONFIRM_COUNT comes from reconlib (used by --confirm-count via confirm_typed)

PHASES=(asn free_sources paid_sources seed_pivot consolidate verify_owner ip_recon dns_enrich summary)

SUFFIX_SET="inc ltd llc corp corporation co us usa group holdings"
GENERIC_SET="foundation university institute association society committee council trust charity research fund project academy school college hospital medical press journal magazine studio design software data labs airlines airline airways global international services solutions technologies systems bank financial online digital media network networks partners company limited america american united national"

HARD_FAIL=0
NAME_TOKENS=" "
SEED_HINT=""
RESOLVE_READY=0
VO_IP=""; VO_RANGE=""; VO_TLS_ORG=""; VO_TLS_C=""
WH_ORG=""; WH_CC=""; WH_EMAIL=""
TLS_ORG=""; TLS_C=""; TLS_CN=""; TLS_SANS=""

usage() {
  cat <<'USAGE'
Usage: 01-company-asset-discovery.sh -k "<company name>" [options]

  Authorized bug bounty testing only. Discovers CANDIDATE assets for a
  company and heuristically tests ownership. PASS is a heuristic, not proof.

Required:
  -k "<company name>"    quote multi-word names

Matching / identity (all opt-in; defaults unchanged):
  --alias "<name>"       extra legal/brand name for ownership matching (repeatable).
                         REQUIRED when -k has no distinctive token (e.g. "United Group")
  --legal-name "<name>"  registered legal entity: used like --alias, plus one extra crt.sh
                         organisation query (third-party call; non-fatal if unsupported)
  --country <CC>         ISO alpha-2 (e.g. BD). A KNOWN WHOIS/cert/RIR country that differs
                         stops counting as evidence and removes that ASN from verified_ranges
  --seed <domain>        human-confirmed domain (repeatable). E1: DNS/TLS/WHOIS to the seed;
                         its own A / SPF ip4 / MX / NS IPs -> Team Cymru -> non-cloud ASNs
                         (seed_asns.txt); VT/Chaos/IntelX pivots if keyed. With --rir-verify the
                         registry block around each non-cloud IP is promoted to verified_ranges
                         ONLY if its REGISTRANT matches -k/--alias (and --country, if given).
                         Derived roots stay UNVERIFIED; provider roots are set aside.

Options:
  -o <dir>               output dir (default ./company-discovery-<company_slug>)
  --from-file <file>     one domain per line, appended to the candidate pool
                         before consolidate (no bypass of verify_owner)
  --rate <N>             req/sec to third parties / between verify domains (default 2)
  --verify-limit <N>     verify only the N best-scored candidates (default 0 = all)
  --stale-months <N>     crt.sh-only candidates whose newest cert expired >N months ago
                         are TAGGED stale and verified last (default 24; never dropped)
  --rir-verify           RDAP + RIPEstat per ASN (third-party only) -> asn_enriched.tsv,
                         asn_prefixes.tsv (prefixes are NOT added to network_ranges)
  --enrich-dns           NS/MX/SPF/TXT/CNAME footprint for PASS + seed domains (E1 extension)
  --enrich-max <N>       typed confirmation above N domains (default 50; non-TTY: skipped)
  --verified-ranges-file <f>  CIDRs YOU confirmed (one per line, e.g. picked from asn_prefixes.tsv);
                         added to verified_ranges for ip_recon (still typed-confirm + --ip-max gated)
  --skip-ip-recon        never run ip_recon (E2 active probing), e.g. until program scope allows IP ranges
  --ip-rate <N>          packets/req per sec in ip_recon (default 50)
  --ip-max <N>           refuse ip_recon if verified-range IP count > N (default 4096)
  --confirm-count <N>    typed-confirmation answer for non-TTY ip_recon (= IP count)
  -H "Name: value" / -H1 <user> / -HBB <user> / --no-headers   (ip_recon only)
  --force                ignore resume markers
  --only <phase>         asn|free_sources|paid_sources|seed_pivot|consolidate|verify_owner|ip_recon|dns_enrich|summary
  --dry-run              print every phase/tool/API it would call; zero network
  -q, -h/--help
  --selftest             assert matching, filters, classifiers, CIDR/PSL helpers

Env vars (each source skipped with a warning if unset):
  SECURITYTRAILS_API_KEY  CENSYS_API_ID  CENSYS_API_SECRET  SHODAN_API_KEY
  GITHUB_TOKEN  NETLAS_API_KEY (NETLAS_QUERY overrides the default query)
  VT_API_KEY|VIRUSTOTAL_API_KEY  INTELX_API_KEY (INTELX_HOST, default 2.intelx.io)
  CHAOS_KEY  PSL_FILE (default /usr/share/publicsuffix/public_suffix_list.dat)
  (VT / IntelX / Chaos are domain-keyed: they run only for --seed roots.)
USAGE
}

# =====================================================================
# Primitives (unchanged)
# =====================================================================
company_slug() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//'
}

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

match_rule() {
  local a="$1" b="$2" t
  for t in $a; do
    [ "${#t}" -ge 4 ] || continue
    case " $GENERIC_SET " in *" $t "*) continue ;; esac
    case " $b " in *" $t "*) return 0 ;; esac
  done
  return 1
}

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
# Pure functions (selftest targets)
# =====================================================================
squash() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9'; }

urlenc() { printf '%s' "$1" | jq -sRr @uri; }

is_hostlike() { printf '%s' "$1" | grep -Eiq '^[a-z0-9.-]+\.[a-z]{2,}$'; }

# required_tokens <name>: non-generic tokens of N(name), any length.
required_tokens() {
  local t out=""
  for t in $(norm_tokens "$1"); do
    case " $GENERIC_SET " in *" $t "*) continue ;; esac
    out="$out $t"
  done
  printf '%s' "${out# }"
}

# distinctive_tokens <name>: required tokens that are also len>=4 (the ones
# match_rule could ever use). Empty output = the name can never match.
distinctive_tokens() {
  local t out=""
  for t in $(required_tokens "$1"); do
    [ "${#t}" -ge 4 ] || continue
    out="$out $t"
  done
  printf '%s' "${out# }"
}

# names_are_matchable: 0 if -k or any --alias/--legal-name has a distinctive token.
names_are_matchable() {
  local name; local -a names=("$COMPANY"); names+=("${ALIASES[@]+"${ALIASES[@]}"}")
  for name in "${names[@]}"; do
    [ -n "$(distinctive_tokens "$name")" ] && return 0
  done
  return 1
}

# name_matches <name> <normalised org>: the name is matchable AND every
# non-generic token of the name is present in the org (AND, not OR).
name_matches() {
  local t
  [ -n "$(distinctive_tokens "$1")" ] || return 1
  for t in $(required_tokens "$1"); do
    case " $2 " in *" $t "*) ;; *) return 1 ;; esac
  done
  return 0
}

# org_matches_company <org string>: 0 if the org matches -k or any alias.
org_matches_company() {
  local org="$1" nb name
  local -a names=("$COMPANY"); names+=("${ALIASES[@]+"${ALIASES[@]}"}")
  [ -n "$org" ] || return 1
  nb=$(norm_tokens "$org")
  for name in "${names[@]}"; do
    name_matches "$name" "$nb" && return 0
  done
  return 1
}

# build_name_tokens: NAME_TOKENS = distinctive tokens + squashed names, used
# only to SCORE candidates (token in registrable label). Never a verdict.
build_name_tokens() {
  local name t out=""
  local -a names=("$COMPANY"); names+=("${ALIASES[@]+"${ALIASES[@]}"}")
  for name in "${names[@]}"; do
    for t in $(distinctive_tokens "$name"); do out="$out $t"; done
    t=$(squash "$name"); [ "${#t}" -ge 5 ] && out="$out $t"
    t=$(squash "$(norm_tokens "$name")"); [ "${#t}" -ge 5 ] && out="$out $t"
  done
  NAME_TOKENS=" $(printf '%s\n' $out | LC_ALL=C sort -u | tr '\n' ' ')"
}

# label_has_name_token <string>: dots/hyphens ignored; substring test.
label_has_name_token() {
  local l tok; l=$(printf '%s' "$1" | tr -d '.-' | tr '[:upper:]' '[:lower:]')
  for tok in $NAME_TOKENS; do
    case "$l" in *"$tok"*) return 0 ;; esac
  done
  return 1
}

# tld_cc <host>: upper-case 2-letter ccTLD (uk -> GB) or fail.
tld_cc() {
  local t="${1##*.}"
  [ "${#t}" -eq 2 ] || return 1
  t=$(printf '%s' "$t" | tr '[:lower:]' '[:upper:]'); [ "$t" = "UK" ] && t="GB"
  printf '%s' "$t"
}

cc_norm() {
  local c; c=$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]' | tr -cd 'A-Z')
  [ "$c" = "UK" ] && c="GB"
  printf '%s' "$c"
}

# country_conflict <cc>: 0 ONLY if --country is set, <cc> is a known 2-letter
# code, and it differs. Unknown/empty never conflicts (fail-open on missing data,
# because the country is evidence-subtraction, not a gate on its own).
country_conflict() {
  [ -n "$COUNTRY" ] || return 1
  local c; c=$(cc_norm "$1")
  [ "${#c}" -eq 2 ] || return 1
  [ "$c" != "$COUNTRY" ]
}

# valid_tld <host>: last label is a real TLD (PSL if present, else heuristic).
valid_tld() {
  local t="${1##*.}" psl="${PSL_FILE:-$PSL_FILE_DEFAULT}"
  t=$(printf '%s' "$t" | tr '[:upper:]' '[:lower:]')
  if [ -r "$psl" ]; then LC_ALL=C grep -qxF "$t" "$psl" 2>/dev/null; return; fi
  [ "${#t}" -eq 2 ] && return 0
  case " com net org info biz edu gov io app dev cloud online site tech xyz " in *" $t "*) return 0 ;; esac
  return 1
}

# github_host_ok <host>: plausible real hostname from GitHub code-search text.
# Drops filenames, Java-style packages, code identifiers, and 2-label hosts
# whose "TLD" is also a common file/language extension (py sh rs pl ...)
# unless the label carries a company-name token.
github_host_ok() {
  local h; h=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
  local n t
  is_hostlike "$h" || return 1
  valid_tld "$h" || return 1
  case "$h" in com.*|org.*|net.*|io.*|edu.*|gov.*) return 1 ;; esac
  case "$h" in github.com|*.github.com|*.githubusercontent.com|*.githubassets.com|*.github.io) return 1 ;; esac
  printf '%s' "$h" | grep -Eq '\.(txt|md|png|jpe?g|gif|svg|ico|asp|aspx|php|html?|js|css|json|xml|ya?ml|adoc|pdf|csv|log|rst|toml|lock|java|class|jar|tsx?|jsx|rb|cpp|hpp|swift|kt|sql|conf|cfg|ini|env|properties|gradle|bat|ps1|vue|map|zip|tar|gz|exe|dll)$' && return 1
  n=$(printf '%s' "$h" | tr -cd '.' | wc -c | tr -d ' ')
  t="${h##*.}"
  if [ "$n" -lt 2 ]; then
    case " py sh rs pl cs go md pm " in *" $t "*) label_has_name_token "${h%.*}" || return 1 ;; esac
  fi
  return 0
}

# shared_platform_of <fqdn>: provider label if the name lives on a shared
# cloud/SaaS/CDN platform (so its ROOT says nothing about ownership).
shared_platform_of() {
  local h="$1" s p
  while read -r s p; do
    [ -n "$s" ] || continue
    case "$h" in "$s"|*".$s") printf '%s' "$p"; return 0 ;; esac
  done <<'LIST'
azurewebsites.net azure
azureedge.net azure
cloudapp.azure.com azure
cloudapp.net azure
trafficmanager.net azure
azure-api.net azure
azurefd.net azure
core.windows.net azure
database.windows.net azure
azurecontainer.io azure
amazonaws.com aws
cloudfront.net aws
elasticbeanstalk.com aws
awsglobalaccelerator.com aws
awsapprunner.com aws
herokuapp.com heroku
herokudns.com heroku
appspot.com gcp
googleusercontent.com gcp
cloudfunctions.net gcp
run.app gcp
googleapis.com gcp
web.app firebase
hosted.app firebase
onrender.com render
fly.dev fly
railway.app railway
netlify.com netlify
firebaseapp.com firebase
cloudflaressl.com cloudflare
workers.dev cloudflare
pages.dev cloudflare
r2.dev cloudflare
netlify.app netlify
vercel.app vercel
github.io github
githubusercontent.com github
gitlab.io gitlab
fastly.net fastly
akamaized.net akamai
akamaiedge.net akamai
edgekey.net akamai
edgesuite.net akamai
wixsite.com wix
wpengine.com wpengine
myshopify.com shopify
squarespace.com squarespace
blogspot.com blogger
wordpress.com wordpress
sharepoint.com m365
onmicrosoft.com m365
digitaloceanspaces.com digitalocean
linodeobjects.com linode
force.com salesforce
zendesk.com zendesk
atlassian.net atlassian
LIST
  return 1
}

# infra_provider_of <fqdn>: well-known DNS / mail / email-delivery provider.
infra_provider_of() {
  local h="$1" s p
  case "$h" in
    *awsdns-*) printf 'aws-route53'; return 0 ;;
    *azure-dns.*) printf 'azure-dns'; return 0 ;;
    *ultradns.*) printf 'ultradns'; return 0 ;;
  esac
  while read -r s p; do
    [ -n "$s" ] || continue
    case "$h" in "$s"|*".$s") printf '%s' "$p"; return 0 ;; esac
  done <<'LIST'
google.com google
googlemail.com google
googledomains.com google-domains
outlook.com microsoft365
office365.com microsoft365
pphosted.com proofpoint
proofpoint.com proofpoint
mimecast.com mimecast
messagelabs.com symantec
zoho.com zoho
zoho.eu zoho
secureserver.net godaddy
domaincontrol.com godaddy
registrar-servers.com namecheap
protonmail.ch proton
yandex.net yandex
mailgun.org mailgun
sendgrid.net sendgrid
amazonses.com aws-ses
mandrillapp.com mandrill
cloudflare.com cloudflare
nsone.net ns1
dnsmadeeasy.com dnsmadeeasy
akam.net akamai-dns
dynect.net dyn
worldnic.com networksolutions
LIST
  return 1
}

# asn_provider <AS123|123>: "class:provider" for well-known cloud/CDN/hosting
# ASNs (short seed table -- extend as needed). Fails for everything else.
asn_provider() {
  local a="${1#AS}"
  case "$a" in
    16509|14618) printf 'cloud:aws' ;;
    8075) printf 'cloud:azure' ;;
    15169|396982) printf 'cloud:gcp' ;;
    31898) printf 'cloud:oracle' ;;
    45102) printf 'cloud:alibaba' ;;
    132203) printf 'cloud:tencent' ;;
    13335) printf 'cdn:cloudflare' ;;
    54113) printf 'cdn:fastly' ;;
    20940|16625|12222) printf 'cdn:akamai' ;;
    14061) printf 'hosting:digitalocean' ;;
    63949) printf 'hosting:linode' ;;
    20473) printf 'hosting:vultr' ;;
    16276) printf 'hosting:ovh' ;;
    24940) printf 'hosting:hetzner' ;;
    *) return 1 ;;
  esac
}

# cymru_ip <ip>: "AS<n>\t<prefix>\t<cc>" via Team Cymru DNS (third party; no
# target contact). Needs dig.
cymru_ip() {
  have dig || return 1
  is_ipv4 "$1" || return 1
  local a b c d txt
  IFS=. read -r a b c d <<<"$1"
  txt=$(dig +short +time=3 +tries=1 TXT "$d.$c.$b.$a.origin.asn.cymru.com" 2>>"$LOG_FILE" | head -1 | tr -d '"')
  [ -n "$txt" ] || return 1
  printf '%s' "$txt" | awk -F'[ ]*[|][ ]*' '{ f=$1; sub(/^ +/,"",f); sub(/ .*/,"",f); printf "AS%s\t%s\t%s", f, $2, $3 }'
}

# spf_parts <txt>: prints "inc:<host>" / "ip4:<cidr>" per mechanism of an SPF record.
spf_parts() {
  printf '%s' "$1" | tr ' ' '\n' | awk '
    { sub(/^[-+~?]/, "") }   # SPF qualifiers: "+ip4:x" / "~include:y" must parse like "ip4:x" / "include:y"
    /^include:/ {sub(/^include:/,""); print "inc:" $0; next}
    /^redirect=/ {sub(/^redirect=/,""); print "inc:" $0; next}
    /^ip4:/ {sub(/^ip4:/,""); print "ip4:" $0; next}
    /^ip6:/ {sub(/^ip6:/,""); print "ip6:" $0; next}'
}

# range_to_cidrs <start-ip> <end-ip>: minimal CIDR cover of an inclusive IPv4 range
# (RDAP/inetnum give ranges; 103.150.48.0 - 103.150.49.255 -> 103.150.48.0/23).
range_to_cidrs() {
  is_ipv4 "$1" && is_ipv4 "$2" || return 1
  local lo hi size bits
  lo=$(ip2int "$1"); hi=$(ip2int "$2")
  [ "$lo" -le "$hi" ] || return 1
  while [ "$lo" -le "$hi" ]; do
    size=1; bits=0
    while [ "$bits" -lt 32 ] && [ $(( lo % (size * 2) )) -eq 0 ] && [ $(( lo + size * 2 - 1 )) -le "$hi" ]; do
      size=$(( size * 2 )); bits=$(( bits + 1 ))
    done
    printf '%s/%d\n' "$(int2ip "$lo")" $(( 32 - bits ))
    lo=$(( lo + size ))
  done
}

# seed_root_hint: registrable roots of the --seed domains (space separated)
seed_root_hint() {
  local s h r out=""
  for s in ${SEEDS[@]+"${SEEDS[@]}"}; do
    h=$(printf '%s' "$s" | tr '[:upper:]' '[:lower:]' | sed -E 's/^\*\.//; s/\.$//; s#^https?://##; s#/.*$##')
    is_hostlike "$h" || continue
    r=$(public_suffix_root "$h") || r="$h"
    out="$out $r"
  done
  printf '%s' "${out# }"
}

# github_gated <host>: GitHub text is full of popular sites. Keep a host only if it
# carries a company-name token or sits under one of YOUR seed roots.
github_gated() {
  local h="$1" r
  label_has_name_token "$h" && return 0
  for r in $SEED_HINT; do case "$h" in "$r"|*".$r") return 0 ;; esac; done
  return 1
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
    # JSON first: carries the ASN number (plain mode yields bare CIDRs that
    # could only be stored as AS0 and never verified).
    local aj=""
    if have jq; then
      aj=$(asnmap -org "$company" -json -silent 2>>"$LOG_FILE" \
        | jq -r 'select(.as_number) | .as_number as $a | (.as_name // "-") as $n | (.as_range[]? // empty) | [$a,$n,.] | @tsv' 2>/dev/null)
    fi
    if [ -n "$aj" ]; then
      printf '%s\n' "$aj"
    else
      asnmap -org "$company" -silent 2>>"$LOG_FILE" | while IFS= read -r cidr; do
        [ -n "$cidr" ] && printf '%s\t%s\t%s\n' "AS0" "$company" "$cidr"
      done
    fi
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
      --alias) [ $# -ge 2 ] || { echo "--alias requires a name" >&2; exit 2; }; ALIASES+=("$2"); shift 2 ;;
      --legal-name) [ $# -ge 2 ] || { echo "--legal-name requires a name" >&2; exit 2; }; LEGAL_NAME="$2"; ALIASES+=("$2"); shift 2 ;;
      --country) [ $# -ge 2 ] || { echo "--country requires a 2-letter code" >&2; exit 2; }
        COUNTRY=$(cc_norm "$2"); [ "${#COUNTRY}" -eq 2 ] || { echo "--country must be an ISO alpha-2 code" >&2; exit 2; }; shift 2 ;;
      --seed) [ $# -ge 2 ] || { echo "--seed requires a domain" >&2; exit 2; }; SEEDS+=("$2"); shift 2 ;;
      --rir-verify) RIR_VERIFY=1; shift ;;
      --enrich-dns) ENRICH_DNS=1; shift ;;
      --enrich-max) [ $# -ge 2 ] || { echo "--enrich-max requires a number" >&2; exit 2; }; ENRICH_MAX="$2"; shift 2 ;;
      --stale-months) [ $# -ge 2 ] || { echo "--stale-months requires a number" >&2; exit 2; }; STALE_MONTHS="$2"; shift 2 ;;
      --verify-limit) [ $# -ge 2 ] || { echo "--verify-limit requires a number" >&2; exit 2; }; VERIFY_LIMIT="$2"; shift 2 ;;
      -o) [ $# -ge 2 ] || { echo "-o requires a dir" >&2; exit 2; }; OUT_DIR="$2"; shift 2 ;;
      --from-file) [ $# -ge 2 ] || { echo "--from-file requires a file" >&2; exit 2; }; FROM_FILE="$2"; shift 2 ;;
      --rate) [ $# -ge 2 ] || { echo "--rate requires a number" >&2; exit 2; }; RATE="$2"; shift 2 ;;
      --verified-ranges-file) [ $# -ge 2 ] || { echo "--verified-ranges-file requires a file" >&2; exit 2; }; RANGES_FILE="$2"; shift 2 ;;
      --skip-ip-recon) SKIP_IP_RECON=1; shift ;;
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
  case "$ENRICH_MAX$STALE_MONTHS$VERIFY_LIMIT" in *[!0-9]*) echo "--enrich-max/--stale-months/--verify-limit take whole numbers" >&2; exit 2 ;; esac
  if [ -n "$ONLY" ]; then
    case "$ONLY" in asn|free_sources|paid_sources|seed_pivot|consolidate|verify_owner|ip_recon|dns_enrich|summary) ;;
      *) echo "invalid --only phase '$ONLY'" >&2; exit 2 ;; esac
  fi
}

set_paths() {
  [ -n "$OUT_DIR" ] || OUT_DIR="./company-discovery-$(company_slug "$COMPANY")"
  case "$OUT_DIR" in /*) ;; *) OUT_DIR="$PWD/${OUT_DIR#./}" ;; esac
  OUT_DIR="${OUT_DIR%/}"
  LOG_DIR="$OUT_DIR/logs"
  RAW_DIR="$OUT_DIR/raw"
  # --- existing outputs (formats unchanged) ---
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
  # --- NEW outputs (additive) ---
  CRT_TSV="$RAW_DIR/crtsh.tsv"
  CAND_FQDNS="$OUT_DIR/candidate_fqdns.tsv"
  THIRD_PARTY="$OUT_DIR/third_party_hosted.txt"
  REJECTED="$OUT_DIR/rejected_candidates.tsv"
  SCORED="$OUT_DIR/candidates_scored.tsv"
  EVIDENCE="$OUT_DIR/verification_evidence.tsv"
  INVENTORY="$OUT_DIR/ip_inventory.tsv"
  ASN_ENRICHED="$OUT_DIR/asn_enriched.tsv"
  ASN_PREFIXES="$OUT_DIR/asn_prefixes.tsv"
  SEED_ROOTS="$OUT_DIR/seeds.txt"
  SEED_FP="$OUT_DIR/seed_fingerprints.json"
  SEED_RELATED="$OUT_DIR/seed_related_roots.txt"
  SEED_ASNS="$OUT_DIR/seed_asns.txt"
  DNS_FOOT="$OUT_DIR/dns_footprint.tsv"
  DOMS_FROM_IPS_TSV="$OUT_DIR/domains_from_ips.tsv"
  KEYWORDS="$OUT_DIR/keywords.txt"
  PIVOTS="$OUT_DIR/pivots.md"
  RESOLVE_MAP="$OUT_DIR/.resolve.tsv"
  # --- v1.2 additions ---
  ASN_BY_NAME="$RAW_DIR/asn_by_name.tsv"
  SEED_IPS="$OUT_DIR/seed_ips.tsv"
  SEED_IPS_RAW="$OUT_DIR/.seed_ips.raw"
  SEED_HOSTS_RAW="$OUT_DIR/.seed_hosts.raw"
  SEED_RANGES="$OUT_DIR/seed_ranges.tsv"
  SEED_PROVIDERS="$OUT_DIR/seed_providers.txt"
  SEED_CORR="$OUT_DIR/seed_corroboration.tsv"
}

# =====================================================================
# Phases
# =====================================================================
phase_asn() {
  selected asn || return 0
  log "# ---- Phase: asn ----"
  if resume_ok asn "$ASN_LIST"; then return 0; fi
  begin_phase asn
  names_are_matchable || warn "asn: '$COMPANY' has no distinctive token; ASN/range ownership can never be verified. Use --alias \"<legal or brand name>\"."
  local raw one nm nkey seen=" "; raw=$(mktemp); mkdir -p "$RAW_DIR"
  printf 'searched_name\tasn\torg\tcidr\n' > "$ASN_BY_NAME"
  local -a asn_names=("$COMPANY"); asn_names+=("${ALIASES[@]+"${ALIASES[@]}"}")
  for nm in "${asn_names[@]}"; do          # -k, every --alias, --legal-name (de-duplicated)
    nkey=$(squash "$nm"); case "$seen" in *" $nkey "*) continue ;; esac; seen="$seen$nkey "
    one=$(mktemp)
    run_asn_org "$nm" > "$one" 2>>"$LOG_FILE" || true
    cat "$one" >> "$raw"
    awk -F'\t' -v n="$nm" 'NF>=3 {print n "\t" $1 "\t" $2 "\t" $3}' "$one" >> "$ASN_BY_NAME"
    rm -f "$one"
  done
  # asn_list.txt: AS<n>\t<org>, sorted unique (drop placeholder AS0 rows w/o org)
  awk -F'\t' 'NF>=2 && $1!="" && $1!="AS0" {print $1"\t"$2}' "$raw" | usort > "$ASN_LIST" || : > "$ASN_LIST"
  # network_ranges.txt: <cidr>\tAS<n>, sorted unique (only rows with a cidr)
  awk -F'\t' 'NF>=3 && $3!="-" && $3!="" {print $3"\t"$1}' "$raw" | usort > "$NET_RANGES" || : > "$NET_RANGES"
  rm -f "$raw"
  log "asn: $(count_lines "$ASN_LIST") ASNs, $(count_lines "$NET_RANGES") ranges"
  mark_done asn
}

# crt_fetch <query-string> <outfile> [<tries>] -> 0 when valid JSON came back
crt_fetch() {
  local qs="$1" out="$2" tries="${3:-3}" try code
  for try in $(seq 1 "$tries"); do
    code=$(curl -sS --max-time 60 -o "$out" -w '%{http_code}' "https://crt.sh/?${qs}&output=json" 2>>"$LOG_FILE") || code=000
    if [ "$code" = "200" ] && jq -e . "$out" >/dev/null 2>&1; then return 0; fi
    warn "crt.sh attempt $try/$tries failed (HTTP $code)"
    [ "$try" -lt "$tries" ] && sleep $((try * 10))
  done
  return 1
}

# crt_to_tsv <json>: fqdn\tnot_before\tnot_after\tissuer, one row per name per cert.
crt_to_tsv() {
  jq -r '.[] | (.not_before // "") as $nb | (.not_after // "") as $na | (.issuer_name // "") as $is
         | ([(.common_name // ""), ((.name_value // "") | gsub(",";"\n") | split("\n")[])] | map(select(length>0)) | unique[])
         | [., $nb, $na, $is] | @tsv' "$1" 2>/dev/null \
  | awk -F'\t' 'BEGIN{OFS="\t"} {
      h=tolower($1); sub(/^\*\./,"",h); gsub(/^[ \t]+|[ \t]+$/,"",h)
      if (h ~ /^[a-z0-9.-]+\.[a-z][a-z]+$/) print h, $2, $3, $4 }'
}

phase_free_sources() {
  selected free_sources || return 0
  log "# ---- Phase: free_sources ----"
  if resume_ok free_sources "$FREE_DOMS"; then return 0; fi
  begin_phase free_sources
  mkdir -p "$RAW_DIR"
  : > "$FREE_DOMS"; : > "$CRT_TSV"
  local crt_ok=0
  if have curl && have jq; then
    local enc crt
    enc=$(printf '%s' "$COMPANY" | sed -E 's/ /+/g')
    crt=$(mktemp)
    if crt_fetch "q=${enc}" "$crt"; then
      crt_ok=1
      crt_to_tsv "$crt" >> "$CRT_TSV"
    fi
    rate_sleep "$RATE"
    if [ "$crt_ok" -eq 1 ] && [ -n "$LEGAL_NAME" ]; then
      # extra, opt-in organisation query; non-fatal (the O= form may not be honoured)
      if crt_fetch "O=$(urlenc "$LEGAL_NAME")" "$crt" 1; then
        crt_to_tsv "$crt" >> "$CRT_TSV"
        log "free_sources: crt.sh organisation query for '$LEGAL_NAME' merged"
      else
        warn "crt.sh organisation query for '$LEGAL_NAME' returned nothing usable (non-fatal)"
      fi
      rate_sleep "$RATE"
    fi
    rm -f "$crt"
    cut -f1 "$CRT_TSV" | usort > "$FREE_DOMS" || true
  else
    warn "crt.sh skipped (needs curl + jq)"
  fi
  # Manual steps -- printed, never fetched.
  say "manual (collect and feed back via --from-file / --seed):"
  say "  Google dork: intext:\"© $COMPANY\""
  say "  Google dork: intitle:\"$COMPANY\""
  say "  Google dork: \"$COMPANY\" \"all rights reserved\""
  say "  Reverse-WHOIS: search a reverse-whois service for \"$COMPANY\""
  say "  Registry: confirm the legal entity + country, then re-run with --legal-name/--alias/--country"
  if [ "$crt_ok" -eq 1 ]; then
    log "free_sources: $(count_lines "$FREE_DOMS") domains from crt.sh"
    mark_done free_sources
  else
    warn "crt.sh unavailable: 0 domains here does NOT mean none exist. Phase NOT marked done; re-run later."
  fi
}

# paid_clean: stdin hostnames -> the original filter chain (unchanged semantics)
paid_clean() {
  sed -E 's/^\*\.//; s/\.$//' | tr '[:upper:]' '[:lower:]' | grep -Ei '^[a-z0-9.-]+\.[a-z]{2,}$' \
    | grep -Eiv '\.(txt|md|png|jpe?g|gif|svg|ico|asp|aspx|php|html?|js|css|json|xml|ya?ml|adoc|pdf|csv|log|rst|toml|lock)$' \
    | grep -Eiv '(^|\.)(github\.com|githubusercontent\.com|githubassets\.com|github\.io)$' | usort
}

# inv_header: create ip_inventory.tsv with its header if missing
inv_header() { [ -s "$INVENTORY" ] || printf 'ip\tasn\tcc\tclass\tports\torg\tsource\n' > "$INVENTORY"; }

# inv_from_shodan: group raw/shodan_hosts.tsv by IP and classify (no probing)
inv_from_shodan() {
  [ -s "$RAW_DIR/shodan_hosts.tsv" ] || return 0
  printf 'ip\tasn\tcc\tclass\tports\torg\tsource\n' > "$INVENTORY"
  awk -F'\t' '{
      ip=$1
      if (!(ip in asn)) { asn[ip]=$2; cc[ip]=$3; org[ip]=$5; order[++n]=ip }
      p=$4
      if (index("," ports[ip] ",", "," p ",")==0) ports[ip]=(ports[ip]==""?p:ports[ip] "," p)
    } END { for (i=1;i<=n;i++) { ip=order[i]; print ip "\t" asn[ip] "\t" cc[ip] "\t" org[ip] "\t" ports[ip] } }' \
    "$RAW_DIR/shodan_hosts.tsv" \
  | while IFS=$'\t' read -r ip asn cc org ports; do
      local class="unknown" pr
      if pr=$(asn_provider "$asn"); then class="$pr"
      elif org_matches_company "$org"; then class="name-match"; fi
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$ip" "$asn" "$cc" "$class" "$ports" "$org" "shodan"
    done >> "$INVENTORY"
}

phase_paid_sources() {
  selected paid_sources || return 0
  log "# ---- Phase: paid_sources ----"
  if resume_ok paid_sources "$PAID_DOMS"; then return 0; fi
  begin_phase paid_sources
  mkdir -p "$RAW_DIR"
  local f
  for f in securitytrails shodan censys github netlas; do : > "$RAW_DIR/$f.txt"; done
  : > "$RAW_DIR/shodan_hosts.tsv"

  if [ -n "${SECURITYTRAILS_API_KEY:-}" ] && have curl && have jq; then
    curl -sS --max-time 30 -H "APIKEY: $SECURITYTRAILS_API_KEY" -H 'Content-Type: application/json' \
      -d "$(jq -nc --arg o "$COMPANY" '{filter:{whois_organization:$o}}')" \
      "https://api.securitytrails.com/v1/domains/list" 2>>"$LOG_FILE" \
      | jq -r '.records[]?.hostname // empty' 2>/dev/null >> "$RAW_DIR/securitytrails.txt" || true
    rate_sleep "$RATE"
  else warn "SecurityTrails skipped (SECURITYTRAILS_API_KEY unset or curl/jq missing)"; fi

  if [ -n "${SHODAN_API_KEY:-}" ] && have curl && have jq; then
    local q resp; resp=$(mktemp)
    for q in "org:\"$COMPANY\"" "ssl:\"$COMPANY\""; do
      curl -sS --max-time 30 "https://api.shodan.io/shodan/host/search?key=${SHODAN_API_KEY}&query=$(printf '%s' "$q" | sed 's/ /%20/g; s/"/%22/g')" > "$resp" 2>>"$LOG_FILE" || true
      jq -r '.matches[]?.hostnames[]? // empty' "$resp" 2>/dev/null >> "$RAW_DIR/shodan.txt" || true
      # data the old code threw away: ip / asn / country / port / org / hostnames / cert CN
      jq -r '.matches[]? | [(.ip_str // "-"), (.asn // "-"), (.location.country_code // "-"), ((.port // 0)|tostring), (.org // "-"), ((.hostnames // [])|join(",")), (.ssl.cert.subject.CN // "-")] | @tsv' "$resp" 2>/dev/null >> "$RAW_DIR/shodan_hosts.tsv" || true
      rate_sleep "$RATE"
    done
    rm -f "$resp"
  else warn "Shodan skipped (SHODAN_API_KEY unset or curl/jq missing)"; fi

  if [ -n "${CENSYS_API_ID:-}" ] && [ -n "${CENSYS_API_SECRET:-}" ] && have curl && have jq; then
    curl -sS --max-time 30 -u "${CENSYS_API_ID}:${CENSYS_API_SECRET}" \
      "https://search.censys.io/api/v2/hosts/search?q=services.tls.certificates.leaf_data.subject.organization:%22$(printf '%s' "$COMPANY" | sed 's/ /%20/g')%22" 2>>"$LOG_FILE" \
      | jq -r '.result.hits[]?.dns.names[]? // empty' 2>/dev/null >> "$RAW_DIR/censys.txt" || true
    rate_sleep "$RATE"
  else warn "Censys skipped (CENSYS_API_ID/SECRET unset or curl/jq missing)"; fi

  if [ -n "${GITHUB_TOKEN:-}" ] && have curl && have jq; then
    # quoted phrase; hostnames pulled from matched text fragments only, then
    # filtered (real TLD, no filenames / Java packages / identifiers).
    local gh h; gh=$(mktemp); SEED_HINT=$(seed_root_hint)
    curl -sS --max-time 30 -H "Authorization: token $GITHUB_TOKEN" -H "Accept: application/vnd.github.text-match+json" \
      "https://api.github.com/search/code?q=%22$(urlenc "$COMPANY")%22&per_page=100" > "$gh" 2>>"$LOG_FILE" || true
    jq -r '.items[]?.text_matches[]?.fragment // empty' "$gh" 2>/dev/null \
      | grep -oiE '[a-z0-9][a-z0-9_-]*(\.[a-z0-9_-]+)+' | tr '[:upper:]' '[:lower:]' | usort \
      | while IFS= read -r h; do github_host_ok "$h" && github_gated "$h" && printf '%s\n' "$h"; done >> "$RAW_DIR/github.txt"
    rm -f "$gh"
    rate_sleep "$RATE"
  else warn "GitHub skipped (GITHUB_TOKEN unset or curl/jq missing)"; fi

  if [ -n "${NETLAS_API_KEY:-}" ] && have curl && have jq; then
    # best effort: certificate-organisation query. Field names follow Netlas docs;
    # override the whole query with NETLAS_QUERY if your plan/schema differs.
    local nq="${NETLAS_QUERY:-certificate.subject.organization:\"$COMPANY\"}"
    curl -sS --max-time 30 -H "X-API-Key: $NETLAS_API_KEY" \
      "https://app.netlas.io/api/responses/?q=$(urlenc "$nq")&start=0" 2>>"$LOG_FILE" \
      | jq -r '.items[]?.data | ((.host // empty), (.domain // empty), (.certificate.names[]? // empty))' 2>/dev/null >> "$RAW_DIR/netlas.txt" || true
    rate_sleep "$RATE"
  else warn "Netlas skipped (NETLAS_API_KEY unset or curl/jq missing)"; fi

  { cat "$RAW_DIR/securitytrails.txt" "$RAW_DIR/shodan.txt" "$RAW_DIR/censys.txt" "$RAW_DIR/netlas.txt" | paid_clean
    cat "$RAW_DIR/github.txt"; } | usort > "$PAID_DOMS" || : > "$PAID_DOMS"
  inv_from_shodan
  log "paid_sources: $(count_lines "$PAID_DOMS") candidate domains"
  mark_done paid_sources
}


# --- shared record collectors (E1-class: DNS/TLS/WHOIS about a domain) ---
# whois_fields <D>: sets WH_ORG / WH_CC / WH_EMAIL (blank when absent or redacted)
whois_fields() {
  WH_ORG=""; WH_CC=""; WH_EMAIL=""
  have whois || return 1
  local out
  out=$(whois "$1" 2>>"$LOG_FILE")
  WH_ORG=$(printf '%s\n' "$out" | grep -iE '^[[:space:]]*(Registrant|Admin) Organi[sz]ation:' | sed -E 's/^[^:]*:[[:space:]]*//' | head -1)
  WH_CC=$(printf '%s\n' "$out" | grep -iE '^[[:space:]]*Registrant Country:' | sed -E 's/^[^:]*:[[:space:]]*//' | head -1)
  WH_EMAIL=$(printf '%s\n' "$out" | grep -iE '^[[:space:]]*(Registrant|Admin) Email:' | sed -E 's/^[^:]*:[[:space:]]*//' | head -1)
  if printf '%s' "$WH_ORG" | grep -Eiq 'redacted|privacy|proxy|whoisguard|data protected'; then WH_ORG=""; fi
  if ! printf '%s' "$WH_EMAIL" | grep -q '@' || printf '%s' "$WH_EMAIL" | grep -Eiq 'redacted|privacy|proxy|whoisguard|protect|anonym|select request|please query'; then WH_EMAIL=""; fi
  WH_CC=$(cc_norm "$WH_CC"); [ "${#WH_CC}" -eq 2 ] || WH_CC=""
  return 0
}

# tls_fields <host>: one TLS:443 handshake (cert read only). Sets TLS_ORG / TLS_C /
# TLS_CN / TLS_SANS (comma list). rc 0 if a certificate was read.
tls_fields() {
  TLS_ORG=""; TLS_C=""; TLS_CN=""; TLS_SANS=""
  have openssl || return 1
  local pem subj
  pem=$(timeout 10 openssl s_client -connect "$1:443" -servername "$1" </dev/null 2>/dev/null | openssl x509 2>/dev/null)
  [ -n "$pem" ] || return 1
  subj=$(printf '%s\n' "$pem" | openssl x509 -noout -subject -nameopt RFC2253 2>/dev/null | sed -E 's/^subject=[[:space:]]*//')
  TLS_ORG=$(printf '%s' "$subj" | grep -oE '(^|,)O=[^,]+' | sed -E 's/^,?O=//' | head -1)
  TLS_C=$(printf '%s' "$subj" | grep -oE '(^|,)C=[^,]+' | sed -E 's/^,?C=//' | head -1)
  TLS_CN=$(printf '%s' "$subj" | grep -oE '(^|,)CN=[^,]+' | sed -E 's/^,?CN=//' | head -1)
  TLS_SANS=$(printf '%s\n' "$pem" | openssl x509 -noout -ext subjectAltName 2>/dev/null | grep -oE 'DNS:[^, ]+' | sed 's/^DNS://' | tr '\n' ',' | sed 's/,$//')
  return 0
}

# dnsx_records <list> -> JSON lines (a, cname, ns, mx, txt) on stdout
dnsx_records() {
  have dnsx || return 1
  local rl; rl=$(awk -v r="$RATE" 'BEGIN{r=int(r); if(r<1)r=1; print r}')
  dnsx -l "$1" -a -cname -ns -mx -txt -json -silent -rl "$rl" 2>>"$LOG_FILE"
}

csv_add() { local -n _ref="$1"; case ",${_ref}," in *",$2,"*) ;; *) _ref="${_ref:+$_ref,}$2" ;; esac; }

# label_host <host> <domain-root>: provider label for an infra hostname
label_host() {
  local h="${1%.}" root="$2" p r
  if p=$(infra_provider_of "$h"); then printf '%s' "$p"; return; fi
  if p=$(shared_platform_of "$h"); then printf '%s' "$p"; return; fi
  r=$(public_suffix_root "$h" 2>/dev/null) || r="$h"
  if [ "$r" = "$root" ]; then printf 'self'; else printf 'other:%s' "$r"; fi
}

# footprint_rows <dnsx-json>: domain\tns\tmx\tspf_includes\tspf_ip\ttxt_tokens\tcname_classes
footprint_rows() {
  jq -r 'def d: if . == "" then "-" else . end;
         [.host, ((.ns//[])|map(sub("\\.$";""))|join(",")|d), ((.mx//[])|map(sub("\\.$";"")|sub("^[0-9]+ +";""))|join(",")|d),
          ((.cname//[])|map(sub("\\.$";""))|join(",")|d), ((.txt//[])|join("\u001f")|d)] | @tsv' "$1" 2>/dev/null \
  | while IFS=$'\t' read -r d ns mx cn txt; do
      local root nsl="" mxl="" cnl="" incl="" ipl="" tokl="" x t part tok
      root=$(public_suffix_root "$d" 2>/dev/null) || root="$d"
      for x in ${ns//,/ }; do [ "$x" = "-" ] || csv_add nsl "$(label_host "$x" "$root")"; done
      for x in ${mx//,/ }; do [ "$x" = "-" ] || csv_add mxl "$(label_host "$x" "$root")"; done
      for x in ${cn//,/ }; do [ "$x" = "-" ] || csv_add cnl "$(label_host "$x" "$root")"; done
      while IFS= read -r t; do
        [ -n "$t" ] && [ "$t" != "-" ] || continue
        case "$t" in
          v=spf1*) while IFS= read -r part; do
                     case "$part" in
                       inc:*) csv_add incl "$(label_host "${part#inc:}" "$root")" ;;
                       ip4:*|ip6:*) csv_add ipl "${part#*:}" ;;
                     esac
                   done < <(spf_parts "$t") ;;
          MS=*) csv_add tokl "MS" ;;
          *) tok=$(printf '%s' "$t" | grep -oiE '^[a-z0-9._-]*(verification|challenge)[a-z0-9._-]*' | head -1)
             [ -n "$tok" ] && csv_add tokl "$tok" ;;
        esac
      done < <(printf '%s\n' "$txt" | tr '\037' '\n')   # trailing newline: read drops an unterminated LAST line (= the only SPF record)
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$d" "${nsl:--}" "${mxl:--}" "${incl:--}" "${ipl:--}" "${tokl:--}" "${cnl:--}"
    done
}

# related_add <host> <via>: record a root found through a seed's records
related_add() {
  local h="$1" via="$2" r
  h=$(printf '%s' "${h%.}" | tr '[:upper:]' '[:lower:]' | sed -E 's/^\*\.//')
  is_hostlike "$h" || return 0
  infra_provider_of "$h" >/dev/null && return 0
  shared_platform_of "$h" >/dev/null && return 0
  r=$(public_suffix_root "$h") || return 0
  [ "$r" = "$CUR_SEED" ] && return 0
  case "$r" in gmail.com|yahoo.com|hotmail.com|outlook.com|icloud.com|proton.me|protonmail.com|live.com|qq.com|163.com) return 0 ;; esac
  # a seed's DNS/mail HOSTING provider is infrastructure, not a sibling: keep it out of the candidate pool
  if [ "$via" = "ns-mx" ]; then printf '%s\tseed=%s;via=%s\n' "$r" "$CUR_SEED" "$via" >> "$SEED_PROVIDERS"; return 0; fi
  printf '%s\tseed=%s;via=%s\n' "$r" "$CUR_SEED" "$via" >> "$SEED_RELATED"
}

seed_third_party() { # <root>: domain-keyed pivots (third parties only; seeds only)
  local root="$1" key id host
  key="${VT_API_KEY:-${VIRUSTOTAL_API_KEY:-}}"
  if [ -n "$key" ] && have curl && have jq; then
    curl -sS --max-time 30 -H "x-apikey: $key" "https://www.virustotal.com/api/v3/domains/$root/subdomains?limit=40" 2>>"$LOG_FILE" \
      | jq -r '.data[]?.id // empty' 2>/dev/null >> "$RAW_DIR/pivot_vt.txt" || true
    rate_sleep "$RATE"
  fi
  if [ -n "${CHAOS_KEY:-}" ] && have curl && have jq; then
    curl -sS --max-time 30 -H "Authorization: $CHAOS_KEY" "https://dns.projectdiscovery.io/dns/$root/subdomains" 2>>"$LOG_FILE" \
      | jq -r --arg d "$root" '.subdomains[]? | . + "." + $d' 2>/dev/null >> "$RAW_DIR/pivot_chaos.txt" || true
    rate_sleep "$RATE"
  fi
  if [ -n "${INTELX_API_KEY:-}" ] && have curl && have jq; then
    host="${INTELX_HOST:-2.intelx.io}"
    id=$(curl -sS --max-time 30 -H "x-key: $INTELX_API_KEY" -H 'Content-Type: application/json' \
          -d "$(jq -nc --arg t "$root" '{term:$t,maxresults:1000,media:0,target:1,terminate:[],timeout:20}')" \
          "https://$host/phonebook/search" 2>>"$LOG_FILE" | jq -r '.id // empty' 2>/dev/null)
    if [ -n "$id" ]; then
      sleep 3
      curl -sS --max-time 30 -H "x-key: $INTELX_API_KEY" "https://$host/phonebook/search/result?id=$id&limit=1000" 2>>"$LOG_FILE" \
        | jq -r '.selectors[]?.selectorvalue // empty' 2>/dev/null >> "$RAW_DIR/pivot_intelx.txt" || true
    fi
    rate_sleep "$RATE"
  fi
}

dnsx_a() { # <list> -> JSON lines (A records only)
  have dnsx || return 1
  local rl; rl=$(awk -v r="$RATE" 'BEGIN{r=int(r); if(r<1)r=1; print r}')
  dnsx -l "$1" -a -json -silent -rl "$rl" 2>>"$LOG_FILE"
}

seed_ip_add() { # <ip> <source> <host> <seed>  -> raw list of infrastructure IPs the seed itself declares
  is_ipv4 "$1" || return 0
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$SEED_IPS_RAW"
}

# seed_range_for_ip <ip> <asn>: RDAP (third party) -> the registry block that holds the IP.
# PROMOTED to seed_ranges.tsv only if the block's REGISTRANT matches the company/alias AND, when
# --country is given, its country equals it. Anything else is logged and left alone.
seed_range_for_ip() {
  local ip="$1" asn="$2" rd start end cc holder c bits
  rd=$(mktemp)
  if ! fetch_url --third-party "https://rdap.org/ip/$ip" "$rd" "$RATE" 30 || ! jq -e . "$rd" >/dev/null 2>&1; then
    rm -f "$rd"; warn "seed range: RDAP lookup failed for $ip"; return 1
  fi
  start=$(jq -r '.startAddress // empty' "$rd" 2>/dev/null)
  end=$(jq -r '.endAddress // empty' "$rd" 2>/dev/null)
  cc=$(jq -r '.country // empty' "$rd" 2>/dev/null)
  holder=$(jq -r '[.. | objects | select(has("roles")) | select(.roles[]? == "registrant") | .vcardArray[1][]? | select(.[0]=="fn") | .[3]] | .[0] // empty' "$rd" 2>/dev/null)
  rm -f "$rd"
  [ -n "$start" ] && [ -n "$end" ] || { warn "seed range: RDAP for $ip had no address range"; return 1; }
  if [ -z "$holder" ] || ! org_matches_company "$holder"; then
    log "seed range: $ip sits in $start-$end held by '${holder:-unknown}' (${cc:-?}); registrant does not match -> NOT promoted"; return 0
  fi
  if [ -n "$COUNTRY" ] && [ "$(cc_norm "$cc")" != "$COUNTRY" ]; then
    log "seed range: $ip block country '${cc:-?}' != $COUNTRY -> NOT promoted"; return 0
  fi
  for c in $(range_to_cidrs "$start" "$end"); do
    bits="${c#*/}"
    if [ "$bits" -lt 16 ]; then warn "seed range: $c is larger than /16 -> NOT promoted"; continue; fi
    awk -F'\t' -v c="$c" '$1==c{f=1} END{exit !f}' "$SEED_RANGES" 2>/dev/null \
      || printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$c" "$asn" "$ip" "$holder" "${cc:--}" "rdap-ip:registrant-match" >> "$SEED_RANGES"
    log "seed range: $c ($asn) promoted: registrant '$holder', country ${cc:-?}"
  done
}

phase_seed_pivot() {
  selected seed_pivot || return 0
  [ "${#SEEDS[@]}" -gt 0 ] || return 0
  log "# ---- Phase: seed_pivot (E1: DNS/TLS/WHOIS to --seed domains; third-party pivots) ----"
  if resume_ok seed_pivot "$SEED_FP"; then return 0; fi
  begin_phase seed_pivot
  mkdir -p "$RAW_DIR"
  local s h root
  : > "$SEED_ROOTS.tmp"; : > "$RAW_DIR/seed.txt"
  for s in "${SEEDS[@]}"; do
    h=$(printf '%s' "$s" | tr '[:upper:]' '[:lower:]' | sed -E 's/^\*\.//; s/\.$//; s#^https?://##; s#/.*$##')
    is_hostlike "$h" || { warn "seed '$s' is not a hostname; ignored"; continue; }
    root=$(public_suffix_root "$h") || root="$h"
    printf '%s\n' "$root" >> "$SEED_ROOTS.tmp"
    printf '%s\n%s\n' "$root" "$h" >> "$RAW_DIR/seed.txt"
  done
  usort < "$SEED_ROOTS.tmp" > "$SEED_ROOTS"; rm -f "$SEED_ROOTS.tmp"
  usort < "$RAW_DIR/seed.txt" > "$RAW_DIR/seed.txt.u" && mv "$RAW_DIR/seed.txt.u" "$RAW_DIR/seed.txt"
  if [ ! -s "$SEED_ROOTS" ]; then warn "seed_pivot: no usable seeds"; return 0; fi
  : > "$RAW_DIR/seed_tls.txt"; : > "$SEED_RELATED"; : > "$SEED_ASNS"; : > "$SEED_PROVIDERS"; : > "$SEED_RANGES"
  : > "$RAW_DIR/pivot_vt.txt"; : > "$RAW_DIR/pivot_chaos.txt"; : > "$RAW_DIR/pivot_intelx.txt"
  : > "$SEED_IPS_RAW"; : > "$SEED_HOSTS_RAW"
  [ -n "${VT_API_KEY:-${VIRUSTOTAL_API_KEY:-}}" ] || warn "VirusTotal pivot skipped (VT_API_KEY unset)"
  [ -n "${CHAOS_KEY:-}" ] || warn "Chaos pivot skipped (CHAOS_KEY unset)"
  [ -n "${INTELX_API_KEY:-}" ] || warn "IntelX pivot skipped (INTELX_API_KEY unset)"
  have dig || warn "Team Cymru ASN lookups need dig; seed IPs will not be mapped to ASNs"

  local dj fp; dj=$(mktemp); fp=$(mktemp)
  if ! dnsx_records "$SEED_ROOTS" > "$dj"; then warn "seed DNS records skipped (dnsx missing or failed)"; : > "$dj"; fi
  local w_org w_cc w_email t_org t_c t_cn t_sans host dobj ip san m
  while IFS= read -r root; do
    CUR_SEED="$root"
    log "seed_pivot: fingerprinting $root"
    whois_fields "$root" || true
    w_org="$WH_ORG"; w_cc="$WH_CC"; w_email="$WH_EMAIL"
    t_org=""; t_c=""; t_cn=""; t_sans=""
    for host in "$root" "www.$root"; do
      if tls_fields "$host"; then t_org="$TLS_ORG"; t_c="$TLS_C"; t_cn="$TLS_CN"; t_sans="$TLS_SANS"; break; fi
    done
    for san in ${t_sans//,/ }; do
      printf '%s\n' "$san" >> "$RAW_DIR/seed_tls.txt"
      related_add "$san" "san"
    done
    [ -n "$w_email" ] && related_add "${w_email##*@}" "whois-email"
    dobj=$(jq -c --arg r "$root" 'select(.host==$r)' "$dj" 2>/dev/null | head -1)
    ip=""
    if [ -n "$dobj" ]; then
      ip=$(printf '%s' "$dobj" | jq -r '.a[0]? // empty' 2>/dev/null)
      for m in $(printf '%s' "$dobj" | jq -r '(.ns[]?, .mx[]?) | sub("^[0-9]+ +";"")' 2>/dev/null); do related_add "$m" "ns-mx"; done
      printf '%s' "$dobj" | jq -r '.txt[]? | select(startswith("v=spf1"))' 2>/dev/null | while IFS= read -r m; do
        spf_parts "$m" | sed -n 's/^inc://p'
      done | while IFS= read -r m; do related_add "$m" "spf"; done
      # infrastructure the seed ITSELF declares: its A records, its SPF ip4 list, and its own MX/NS hosts
      for m in $(printf '%s' "$dobj" | jq -r '.a[]?' 2>/dev/null); do seed_ip_add "$m" a "$root" "$root"; done
      printf '%s' "$dobj" | jq -r '.txt[]? | select(startswith("v=spf1"))' 2>/dev/null | while IFS= read -r m; do
        spf_parts "$m" | sed -n 's/^ip4://p'
      done | while IFS= read -r m; do seed_ip_add "${m%%/*}" spf "spf:$m" "$root"; done
      for m in $(printf '%s' "$dobj" | jq -r '(.mx[]? | sub("^[0-9]+ +";"")), (.ns[]?)' 2>/dev/null); do
        m="${m%.}"
        [ "$(label_host "$m" "$root")" = "self" ] && printf '%s\t%s\n' "$m" "$root" >> "$SEED_HOSTS_RAW"
      done
    fi
    seed_third_party "$root"
    jq -nc --arg root "$root" --arg wo "$w_org" --arg wc "$w_cc" --arg we "$w_email" \
       --arg to "$t_org" --arg tc "$t_c" --arg tcn "$t_cn" --arg ts "$t_sans" \
       --arg ip "$ip" --argjson dns "${dobj:-null}" \
       '{root:$root, whois:{org:$wo,country:$wc,email:$we}, tls:{org:$to,c:$tc,cn:$tcn,sans:($ts|split(",")|map(select(length>0)))}, ip:$ip, dns:$dns}' >> "$fp"
    rate_sleep "$RATE"
  done < "$SEED_ROOTS"

  # resolve the seed's own MX/NS hosts (one batch) and add their IPs
  if [ -s "$SEED_HOSTS_RAW" ]; then
    local hl; hl=$(mktemp)
    awk -F'\t' 'NF{print $1}' "$SEED_HOSTS_RAW" | usort > "$hl"
    if dnsx_a "$hl" > "$hl.json"; then
      jq -r '.host as $h | .a[]? | [$h, .] | @tsv' "$hl.json" 2>/dev/null | while IFS=$'\t' read -r m ip; do
        seed_ip_add "$ip" own-host "$m" "$(awk -F'\t' -v h="$m" '$1==h{print $2; exit}' "$SEED_HOSTS_RAW")"
      done
    fi
    rm -f "$hl" "$hl.json"
  fi

  # ip -> ASN (Team Cymru DNS, third party) -> class. Non-cloud ASNs become seed_asns.txt;
  # with --rir-verify, the registry block around each non-cloud IP is looked up and promoted
  # to seed_ranges.tsv ONLY when its registrant matches (see seed_range_for_ip).
  printf 'ip\tsource\thost\tasn\tprefix\tcc\tclass\n' > "$SEED_IPS"
  local src sd r asn prefix acc cls
  awk -F'\t' '{ if (!($1 in s)) { o[++n]=$1; s[$1]=$2; h[$1]=$3; d[$1]=$4 } else if (index("," s[$1] ",", "," $2 ",")==0) s[$1]=s[$1] "," $2 }
              END { for (i=1;i<=n;i++) print o[i] "\t" s[o[i]] "\t" h[o[i]] "\t" d[o[i]] }' "$SEED_IPS_RAW" \
  | while IFS=$'\t' read -r ip src host sd; do
      asn="-"; prefix="-"; acc="-"; cls="unmapped"
      if r=$(cymru_ip "$ip" </dev/null); then
        IFS=$'\t' read -r asn prefix acc <<<"$r"
        cls=$(asn_provider "$asn" 2>/dev/null || true)
        if [ -n "$cls" ]; then :; else
          cls="other"
          printf '%s\t%s\t%s\n' "$asn" "$sd" "${acc:--}" >> "$SEED_ASNS"
          if [ "$RIR_VERIFY" -eq 1 ] && have curl && have jq \
             && ! { [ -s "$SEED_RANGES" ] && cidr_for_ip "$ip" "$SEED_RANGES" >/dev/null 2>&1; }; then
            seed_range_for_ip "$ip" "$asn" </dev/null || true
          fi
        fi
      fi
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$ip" "$src" "$host" "${asn:--}" "${prefix:--}" "${acc:--}" "$cls" >> "$SEED_IPS"
    done
  rm -f "$SEED_IPS_RAW" "$SEED_HOSTS_RAW"
  awk -F'\t' '!s[$1]++' "$SEED_ASNS" > "$SEED_ASNS.u" && mv "$SEED_ASNS.u" "$SEED_ASNS"
  usort < "$SEED_RELATED" > "$SEED_RELATED.u" && mv "$SEED_RELATED.u" "$SEED_RELATED"
  usort < "$SEED_PROVIDERS" > "$SEED_PROVIDERS.u" && mv "$SEED_PROVIDERS.u" "$SEED_PROVIDERS"
  jq -s --arg c "$COMPANY" '{company:$c, generated:(now|todate), seeds:., suggested_aliases:([.[]|(.whois.org, .tls.org)]|map(select(. != null and . != ""))|unique)}' "$fp" > "$SEED_FP" 2>>"$LOG_FILE" || : > "$SEED_FP"
  local sug; sug=$(jq -r '.suggested_aliases[]?' "$SEED_FP" 2>/dev/null | tr '\n' ';')
  [ -n "$sug" ] && say "seed_pivot: legal-entity strings seen on seeds (NOT applied; review, then pass as --alias/--legal-name): $sug"
  rm -f "$dj" "$fp"
  log "seed_pivot: $(count_lines "$SEED_ROOTS") seed root(s); $(( $(count_lines "$SEED_IPS") > 0 ? $(count_lines "$SEED_IPS") - 1 : 0 )) infrastructure IP(s); non-cloud ASN(s): $(awk -F'\t' '{printf "%s ", $1}' "$SEED_ASNS"); promoted range(s): $(count_lines "$SEED_RANGES"); $(count_lines "$SEED_RELATED") related root(s) (unverified); $(count_lines "$SEED_PROVIDERS") provider root(s) set aside"
  mark_done seed_pivot
}

phase_consolidate() {
  selected consolidate || return 0
  log "# ---- Phase: consolidate ----"
  if resume_ok consolidate "$CAND_ROOTS"; then return 0; fi
  begin_phase consolidate
  mkdir -p "$RAW_DIR"
  local pool rows f src; pool=$(mktemp); rows=$(mktemp)
  # pool: fqdn \t source \t last_seen \t first_seen   (nothing is dropped here)
  if [ -s "$CRT_TSV" ]; then awk -F'\t' '{print $1"\tcrt.sh\t"$3"\t"$2}' "$CRT_TSV" >> "$pool"
  elif [ -s "$FREE_DOMS" ]; then awk 'NF{print $1"\tcrt.sh\t-\t-"}' "$FREE_DOMS" >> "$pool"; fi
  local have_raw=0
  for f in "$RAW_DIR"/*.txt; do
    [ -f "$f" ] || continue
    have_raw=1; src=$(basename "$f" .txt)
    awk -v s="$src" 'NF{print $1"\t"s"\t-\t-"}' "$f" >> "$pool"
  done
  [ "$have_raw" -eq 0 ] && [ -s "$PAID_DOMS" ] && awk 'NF{print $1"\tpaid\t-\t-"}' "$PAID_DOMS" >> "$pool"
  if [ -s "$SEED_RELATED" ]; then awk -F'\t' 'NF{print $1"\tseed-pivot\t-\t-"}' "$SEED_RELATED" >> "$pool"; fi
  if [ -n "$FROM_FILE" ] && [ -r "$FROM_FILE" ]; then
    tr -d '\r' < "$FROM_FILE" | grep -Ev '^(#|$)' | awk '{print $1"\tfrom-file\t-\t-"}' >> "$pool"
  fi
  : > "$THIRD_PARTY.tmp"
  printf 'item\treason\n' > "$REJECTED"
  # one row per unique normalised name, sources/dates merged
  awk -F'\t' '{
      f=tolower($1); sub(/^[a-z]+:\/\//,"",f); sub(/\/.*$/,"",f); sub(/:[0-9]+$/,"",f); sub(/^\*\./,"",f); sub(/\.$/,"",f); gsub(/^[ \t]+|[ \t]+$/,"",f)
      if (f=="") next
      if (!(f in seen)) { seen[f]=1; order[++n]=f; src[f]=$2; ls[f]=$3; fs[f]=$4 }
      else {
        if (index("," src[f] ",", "," $2 ",")==0) src[f]=src[f] "," $2
        if ($3!="-" && (ls[f]=="-" || $3>ls[f])) ls[f]=$3
        if ($4!="-" && (fs[f]=="-" || $4<fs[f])) fs[f]=$4
      }
    } END { for (i=1;i<=n;i++) { f=order[i]; print f "\t" src[f] "\t" fs[f] "\t" ls[f] } }' "$pool" > "$pool.n"
  local fq srcs fs ls prov root
  while IFS=$'\t' read -r fq srcs fs ls; do
    if ! is_hostlike "$fq"; then printf '%s\tinvalid_host\n' "$fq" >> "$REJECTED"; continue; fi
    if prov=$(shared_platform_of "$fq"); then
      # a shared platform's ROOT proves nothing; keep the NAME if it carries the company
      # token or came from the user -- it is a direct cloud lead for script 03.
      if label_has_name_token "$fq" || printf '%s' "$srcs" | grep -Eq '(^|,)(from-file|seed)'; then
        printf '%s\t%s\t%s\n' "$fq" "$prov" "$srcs" >> "$THIRD_PARTY.tmp"
      else
        printf '%s\tshared_platform:%s\n' "$fq" "$prov" >> "$REJECTED"
      fi
      continue
    fi
    root=$(public_suffix_root "$fq") || root="$fq"
    printf '%s\t%s\t%s\t%s\t%s\n' "$root" "$fq" "$srcs" "$fs" "$ls" >> "$rows"
  done < "$pool.n"
  # candidate_root_domains.txt (format unchanged: one root per line)
  cut -f1 "$rows" | usort > "$CAND_ROOTS"
  # candidate_fqdns.tsv: every name kept, with provenance + dates ('#' header = ignored by list readers)
  { printf '# fqdn\tsources\tfirst_seen\tlast_seen\t(UNVERIFIED candidates: scope-filter before use)\n'
    cut -f2- "$rows" | LC_ALL=C sort -u; } > "$CAND_FQDNS"
  { printf '# fqdn\tprovider\tsources\t(names on shared platforms that carry the company token or came from you: leads for 03)\n'
    LC_ALL=C sort -u "$THIRD_PARTY.tmp"; } > "$THIRD_PARTY"
  # candidates_scored.tsv: review order + tags (nothing is excluded by it)
  local cutoff; cutoff=$(date -u -d "-${STALE_MONTHS} months" +%Y-%m-%d 2>/dev/null || true)
  { printf 'root\tsources\tn_names\tlast_seen\tstale\ttoken_in_label\tcc_tld\tcc_match\n'
    awk -F'\t' -v cutoff="$cutoff" -v toks="$NAME_TOKENS" -v cc="$COUNTRY" '
      BEGIN { ntok=split(toks, T, " ") }
      { r=$1; if (!(r in seen)) { seen[r]=1; order[++n]=r }
        cnt[r]++
        k=split($3, S, ",")
        for (i=1;i<=k;i++) if (index("," src[r] ",", "," S[i] ",")==0) src[r]=(src[r]==""?S[i]:src[r] "," S[i])
        if ($5!="-" && (ls[r]=="" || $5>ls[r])) ls[r]=$5 }
      END {
        for (i=1;i<=n;i++) {
          r=order[i]; m=split(r, L, "."); lab=L[1]; gsub(/-/,"",lab); tld=L[m]
          tok="no"; for (j=1;j<=ntok;j++) if (T[j]!="" && index(lab, T[j])>0) { tok="yes"; break }
          c="-"; if (length(tld)==2) { c=toupper(tld); if (c=="UK") c="GB" }
          cm="-"; if (cc!="" && c!="-") cm=(c==cc?"yes":"no")
          last=(ls[r]==""?"-":ls[r]); stale="no"; alive=0
          ns=split(src[r], SS, ",")
          for (q=1;q<=ns;q++) if (SS[q]!="crt.sh" && SS[q]!="github") alive=1
          if (!alive && cutoff!="" && last!="-" && substr(last,1,10)<cutoff) stale="yes"
          print r "\t" src[r] "\t" cnt[r] "\t" last "\t" stale "\t" tok "\t" c "\t" cm
        } }' "$rows" | LC_ALL=C sort -t$'\t' -k1,1; } > "$SCORED"
  rm -f "$pool" "$pool.n" "$rows" "$THIRD_PARTY.tmp"
  log "consolidate: $(count_lines "$CAND_ROOTS") candidate root domains ($(( $(count_lines "$CAND_FQDNS") - 1 )) names kept, $(( $(count_lines "$THIRD_PARTY") - 1 )) third-party-hosted leads, $(( $(count_lines "$REJECTED") - 1 )) rejected)"
  mark_done consolidate
}


CUR_SEED=""

# ---- verification legs (unchanged verdict logic: 2-of-3 = PASS, 1 = PARTIAL) ----
vo_whois() { # <D> -> 0 if WHOIS registrant org matches (and country does not conflict)
  whois_fields "$1" || return 1
  [ -n "$WH_ORG" ] || return 1
  country_conflict "$WH_CC" && return 1
  org_matches_company "$WH_ORG"
}

vo_tls() { # <D> -> 0 if cert O= matches (tries D then www.D); records the cert seen
  local D="$1" host seen=0
  VO_TLS_ORG=""; VO_TLS_C=""
  for host in "$D" "www.$D"; do
    tls_fields "$host" || continue
    if [ "$seen" -eq 0 ]; then VO_TLS_ORG="$TLS_ORG"; VO_TLS_C="$TLS_C"; seen=1; fi
    if [ -n "$TLS_ORG" ] && org_matches_company "$TLS_ORG" && ! country_conflict "$TLS_C"; then
      VO_TLS_ORG="$TLS_ORG"; VO_TLS_C="$TLS_C"; return 0
    fi
  done
  return 1
}

is_resolved() { awk -F'\t' -v d="$1" '$1==d{f=1} END{exit !f}' "$RESOLVE_MAP" 2>/dev/null; }

vo_asn() { # <D> -> 0 if D's A record falls in a company range (uses the batched map)
  local D="$1" ip cidr as org
  VO_IP=$(awk -F'\t' -v d="$D" '$1==d{print $2; exit}' "$RESOLVE_MAP" 2>/dev/null)
  VO_RANGE=""
  ip="$VO_IP"
  [ -n "$ip" ] || return 1
  if [ -s "$NET_RANGES" ] && cidr=$(cidr_for_ip "$ip" "$NET_RANGES"); then
    as=$(awk -F'\t' -v c="$cidr" '$1==c{print $2; exit}' "$NET_RANGES")
    org=$(awk -F'\t' -v a="$as" '$1==a{print $2; exit}' "$ASN_LIST")
    if org_matches_company "$org"; then VO_RANGE="$cidr"; return 0; fi
  fi
  # registry block promoted from the seed's own infrastructure (registrant matched + country ok)
  if [ -s "$SEED_RANGES" ] && cidr=$(cidr_for_ip "$ip" "$SEED_RANGES"); then VO_RANGE="$cidr"; return 0; fi
  return 1
}

# build_resolve_map <file>: ONE batched dnsx A lookup for all candidates (replaces
# a dnsx spawn per domain). RESOLVE_READY=1 only when it demonstrably worked.
build_resolve_map() {
  : > "$RESOLVE_MAP"; RESOLVE_READY=0
  have dnsx && have jq || return 0
  local rl total
  rl=$(awk -v r="$RATE" 'BEGIN{r=int(r); if(r<1)r=1; print r}')
  total=$(count_lines "$1")
  if dnsx -l "$1" -a -json -silent -rl "$rl" 2>>"$LOG_FILE" \
       | jq -r 'select((.a // []) | length > 0) | [.host, .a[0]] | @tsv' > "$RESOLVE_MAP" 2>>"$LOG_FILE"; then
    if [ ! -s "$RESOLVE_MAP" ] && [ "$total" -gt 5 ]; then
      warn "batched resolve returned nothing for $total domains; not trusting it (TLS will not be skipped)"
      : > "$RESOLVE_MAP"; return 0
    fi
    RESOLVE_READY=1
  fi
}

# verify_order: candidates best-scored first (token in label, country match,
# seeds up; stale / foreign-cc down). Order only -- nothing is excluded.
verify_order() {
  local ord; ord=$(mktemp)
  if [ -s "$SCORED" ]; then
    awk -F'\t' 'NR>1 { s=($6=="yes"?4:0)+($8=="yes"?2:0)-($8=="no"?2:0)-($5=="yes"?3:0)+(index($2,"seed")>0?5:0); print s "\t" $1 }' "$SCORED" \
      | LC_ALL=C sort -t$'\t' -k1,1nr -k2,2 | cut -f2 | grep -Fxf "$CAND_ROOTS" > "$ord" || true
    grep -Fxvf "$ord" "$CAND_ROOTS" >> "$ord" || true
  else
    cp "$CAND_ROOTS" "$ord"
  fi
  cat "$ord"; rm -f "$ord"
}

# rir_enrich_step: opt-in (--rir-verify). RDAP (via rdap.org redirect) + RIPEstat per
# ASN: holder, country, org handle, contact-email domains, announced prefixes. Third
# parties only; the target is never contacted. Prefixes are written to their OWN file
# and are NOT added to network_ranges (a human decides).
rir_enrich_step() {
  [ "$RIR_VERIFY" -eq 1 ] || return 0
  have curl && have jq || { warn "--rir-verify needs curl + jq"; return 0; }
  local list; list=$(mktemp)
  { [ -s "$ASN_LIST" ] && awk -F'\t' '$1 ~ /^AS[0-9]+$/ {print $1"\t"$2}' "$ASN_LIST"
    [ -s "$SEED_ASNS" ] && awk -F'\t' '$1 ~ /^AS[0-9]+$/ {print $1"\tseed:"$2}' "$SEED_ASNS"
  } 2>/dev/null | awk -F'\t' '!s[$1]++' > "$list"
  if [ ! -s "$list" ]; then rm -f "$list"; return 0; fi
  log "rir_enrich: RDAP + RIPEstat for $(count_lines "$list") ASN(s) (third-party only)"
  printf 'asn\tholder\tcc\tregistry\torg_handle\tcontact_email_domains\tprefixes\tprovider\treason\n' > "$ASN_ENRICHED"
  printf 'prefix\tasn\n' > "$ASN_PREFIXES"
  local as org n rd pf holder allnames cc reg handle e er emails npfx nm cstat estat prov cand
  while IFS=$'\t' read -r as org; do
    n="${as#AS}"; rd=$(mktemp); pf=$(mktemp)
    holder="-"; cc="-"; reg="-"; handle="-"; emails=""; npfx=0; allnames="$org"
    if fetch_url --third-party "https://rdap.org/autnum/$n" "$rd" "$RATE" 30 && jq -e . "$rd" >/dev/null 2>&1; then
      holder=$(jq -r '([.. | objects | select(has("roles")) | select(.roles[]? == "registrant") | .vcardArray[1][]? | select(.[0]=="fn") | .[3]] | .[0]) // .name // "-"' "$rd" 2>/dev/null)
      allnames="$org;$(jq -r '[(.. | objects | select(has("vcardArray")) | .vcardArray[1][]? | select(.[0]=="fn") | .[3]), .name] | map(select(. != null and . != "")) | join(";")' "$rd" 2>/dev/null)"
      cc=$(jq -r '.country // "-"' "$rd" 2>/dev/null)
      reg=$(jq -r '.port43 // "-"' "$rd" 2>/dev/null)
      handle=$(jq -r '([.. | objects | select(has("roles")) | select(.roles[]? == "registrant") | .handle] | .[0]) // ([.entities[]?.handle] | .[0]) // "-"' "$rd" 2>/dev/null)
      for e in $(jq -r '[.. | objects | select(has("vcardArray")) | .vcardArray[1][]? | select(.[0]=="email") | .[3]] | unique[]' "$rd" 2>/dev/null); do
        er=$(public_suffix_root "${e##*@}" 2>/dev/null) || er="${e##*@}"
        csv_add emails "$er"
      done
    fi
    if fetch_url --third-party "https://stat.ripe.net/data/announced-prefixes/data.json?resource=AS$n" "$pf" "$RATE" 30 && jq -e . "$pf" >/dev/null 2>&1; then
      jq -r --arg a "$as" '.data.prefixes[]?.prefix | [., $a] | @tsv' "$pf" 2>/dev/null >> "$ASN_PREFIXES"
      npfx=$(jq -r '[.data.prefixes[]?] | length' "$pf" 2>/dev/null)
    fi
    nm=no
    local -a cands=()
    IFS=';' read -r -a cands <<<"$allnames"      # IFS applies to this read only
    for cand in "${cands[@]+"${cands[@]}"}"; do [ -n "$cand" ] && org_matches_company "$cand" && { nm=yes; break; }; done
    if [ -z "$COUNTRY" ]; then cstat="n/a"
    elif country_conflict "$cc"; then cstat="MISMATCH($cc!=$COUNTRY)"
    elif [ "${#cc}" -eq 2 ]; then cstat="ok"
    else cstat="unknown"; fi
    estat="n/a"
    if [ -n "$emails" ]; then
      estat=no
      for er in ${emails//,/ }; do
        if { [ -s "$VERIFIED" ] && grep -qxF "$er" "$VERIFIED"; } || { [ -s "$SEED_ROOTS" ] && grep -qxF "$er" "$SEED_ROOTS"; }; then estat=yes; break; fi
      done
    fi
    prov=$(asn_provider "$as" 2>/dev/null || true)
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$as" "${holder:--}" "${cc:--}" "${reg:--}" "${handle:--}" "${emails:--}" "${npfx:-0}" "${prov:--}" "name=$nm;country=$cstat;email_in_verified=$estat" >> "$ASN_ENRICHED"
    rm -f "$rd" "$pf"
  done < "$list"
  rm -f "$list"
  log "rir_enrich: wrote $(( $(count_lines "$ASN_ENRICHED") - 1 )) ASN row(s) -> asn_enriched.tsv, prefixes -> asn_prefixes.tsv"
  local hint
  hint=$(awk -F'\t' 'NR>1 && $9 ~ /name=yes/ && $9 !~ /MISMATCH/ && $9 ~ /email_in_verified=yes/ {printf "%s(%s) ", $1, $2}' "$ASN_ENRICHED")
  [ -n "$hint" ] && say "rir_enrich: registry holder + country + contact email corroborate: $hint-- review asn_prefixes.tsv and pass the CIDRs you accept via --verified-ranges-file (only registry blocks around YOUR seed's own IPs are promoted automatically; see seed_ranges.tsv)"
}

# write_seed_corroboration: which candidates share infrastructure with a seed. TAGS ONLY: no verdict
# changes, no promotion. Rows appear only when at least one signal is "yes".
write_seed_corroboration() {
  [ -s "$SEED_ROOTS" ] && [ -s "$EVIDENCE" ] || return 0
  local sans d wo wc we to tc ip cc al rg s1 s2 s3 s4
  sans=$(mktemp)
  if [ -s "$RAW_DIR/seed_tls.txt" ]; then
    while IFS= read -r d; do public_suffix_root "$d" 2>/dev/null || printf '%s' "$d"; echo; done < "$RAW_DIR/seed_tls.txt" | usort > "$sans"
  fi
  printf 'domain\tip\tshares_ip_with_seed\tip_in_seed_or_verified_range\tin_seed_tls_sans\twhois_email_is_seed_domain\n' > "$SEED_CORR"
  tail -n +2 "$EVIDENCE" | while IFS=$'\t' read -r d wo wc we to tc ip cc al rg; do
    grep -qxF "$d" "$SEED_ROOTS" && continue
    s1=no; s2=no; s3=no; s4=no
    if [ "$ip" != "-" ]; then
      [ -s "$SEED_IPS" ] && awk -F'\t' -v i="$ip" 'NR>1 && $1==i{f=1} END{exit !f}' "$SEED_IPS" && s1=yes
      { [ -s "$SEED_RANGES" ] && cidr_for_ip "$ip" "$SEED_RANGES" >/dev/null 2>&1; } && s2=yes
      { [ -s "$VERIFIED_RANGES" ] && cidr_for_ip "$ip" "$VERIFIED_RANGES" >/dev/null 2>&1; } && s2=yes
    fi
    grep -qxF "$d" "$sans" 2>/dev/null && s3=yes
    [ "$we" != "-" ] && grep -qxF "${we##*@}" "$SEED_ROOTS" && s4=yes
    if [ "$s1$s2$s3$s4" != "nononono" ]; then printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$d" "$ip" "$s1" "$s2" "$s3" "$s4"; fi
  done >> "$SEED_CORR"
  rm -f "$sans"
}

phase_verify_owner() {
  selected verify_owner || return 0
  log "# ---- Phase: verify_owner (E1: WHOIS/DNS/TLS to candidates) ----"
  if [ ! -s "$CAND_ROOTS" ]; then warn "no candidate roots to verify"; : > "$VERIFIED"; : > "$UNVERIFIED"; return 0; fi
  if ! names_are_matchable; then
    warn "verify_owner: '$COMPANY' has no distinctive token (all tokens generic/short), so no WHOIS/TLS/ASN match is possible; skipping E1 probes. Re-run with --alias \"<legal or brand name>\"."
    : > "$VERIFIED"; : > "$UNVERIFIED"
    rir_enrich_step
    return 0
  fi
  if resume_ok verify_owner "$VERIF_REPORT"; then return 0; fi
  begin_phase verify_owner
  : > "$VERIFIED"; : > "$UNVERIFIED"; : > "$VERIF_REPORT"
  printf 'domain\twhois\ttls\tasn\tverdict\tevidence\n' >> "$VERIF_REPORT"
  printf 'domain\twhois_org\twhois_cc\twhois_email\ttls_org\ttls_c\tip\tcc_tld\tasn_leg\trange\n' > "$EVIDENCE"

  local ordered; ordered=$(mktemp)
  verify_order > "$ordered"
  if [ "$VERIFY_LIMIT" -gt 0 ]; then head -n "$VERIFY_LIMIT" "$ordered" > "$ordered.l" && mv "$ordered.l" "$ordered"; log "verify_owner: --verify-limit $VERIFY_LIMIT (best-scored first)"; fi
  build_resolve_map "$ordered"

  local D w t asn n ev verdict
  while IFS= read -r D; do
    [ -n "$D" ] || continue
    w=no; t=no; asn=no; n=0; ev=""
    WH_ORG=""; WH_CC=""; WH_EMAIL=""; VO_TLS_ORG=""; VO_TLS_C=""; VO_IP=""; VO_RANGE=""
    # cheapest leg first (local lookup), then WHOIS, then TLS only if it can still matter
    if vo_asn "$D"; then asn=yes; n=$((n+1)); fi
    if vo_whois "$D"; then w=yes; n=$((n+1)); fi
    if [ "$RESOLVE_READY" -eq 1 ] && ! is_resolved "$D"; then t=skip          # nothing to handshake with
    elif [ $((n + 1)) -lt 2 ]; then t=skip                                      # 2-of-3 already unreachable
    elif vo_tls "$D"; then t=yes; n=$((n+1)); fi
    [ -s "$SEED_ROOTS" ] && grep -qxF "$D" "$SEED_ROOTS" && ev="${ev}seed;"
    [ "$w" = yes ] && ev="${ev}whois;"
    [ "$t" = yes ] && ev="${ev}tls;"
    [ "$asn" = yes ] && ev="${ev}asn;"
    if [ "$n" -ge 2 ]; then verdict=PASS; printf '%s\n' "$D" >> "$VERIFIED"
    elif [ "$n" -eq 1 ]; then verdict=PARTIAL; printf '%s\tPARTIAL\n' "$D" >> "$UNVERIFIED"
    else verdict=FAIL; printf '%s\tFAIL\n' "$D" >> "$UNVERIFIED"; fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$D" "$w" "$t" "$asn" "$verdict" "${ev:-none}" >> "$VERIF_REPORT"
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$D" "${WH_ORG:--}" "${WH_CC:--}" "${WH_EMAIL:--}" "${VO_TLS_ORG:--}" "${VO_TLS_C:--}" "${VO_IP:--}" "$(tld_cc "$D" || echo -)" "$asn" "${VO_RANGE:--}" >> "$EVIDENCE"
    rate_sleep "$RATE"
  done < "$ordered"
  rm -f "$ordered" "$RESOLVE_MAP"

  rir_enrich_step

  # verified_ranges.txt: rows of network_ranges whose ASN org matches the company
  # (and, with --country + --rir-verify, whose RIR country is not a known mismatch)
  : > "$VERIFIED_RANGES"
  local cidr as org acc
  while IFS=$'\t' read -r cidr as; do
    [ -n "$cidr" ] || continue
    org=$(awk -F'\t' -v a="$as" '$1==a{print $2; exit}' "$ASN_LIST")
    org_matches_company "$org" || continue
    if [ -s "$ASN_ENRICHED" ]; then
      acc=$(awk -F'\t' -v a="$as" '$1==a{print $3; exit}' "$ASN_ENRICHED")
      if country_conflict "$acc"; then log "verified_ranges: $cidr ($as) excluded: RIR country $acc != $COUNTRY"; continue; fi
    fi
    printf '%s\t%s\n' "$cidr" "$as" >> "$VERIFIED_RANGES"
  done < "$NET_RANGES"
  # registry blocks around the SEED'S OWN infrastructure whose registrant matched (seed_ranges.tsv)
  if [ -s "$SEED_RANGES" ]; then
    local sr_cidr sr_as sr_rest
    while IFS=$'\t' read -r sr_cidr sr_as sr_rest; do
      [ -n "$sr_cidr" ] || continue
      awk -F'\t' -v c="$sr_cidr" '$1==c{f=1} END{exit !f}' "$VERIFIED_RANGES" 2>/dev/null \
        || printf '%s\t%s\n' "$sr_cidr" "$sr_as" >> "$VERIFIED_RANGES"
    done < "$SEED_RANGES"
  fi
  write_seed_corroboration

  log "verify_owner: $(count_lines "$VERIFIED") PASS, $(count_lines "$UNVERIFIED") unverified, $(count_lines "$VERIFIED_RANGES") verified ranges"
  say "NOTE: PASS is a heuristic, not proof of ownership. Review by hand before using as scope."
  mark_done verify_owner
}


# ingest_ranges_file: human-asserted CIDRs (--verified-ranges-file) -> verified_ranges.txt.
# Same gates as any verified range: IPv4 only, typed IP-count confirmation, --ip-max.
ingest_ranges_file() {
  [ -n "$RANGES_FILE" ] || return 0
  [ -r "$RANGES_FILE" ] || { warn "--verified-ranges-file '$RANGES_FILE' not readable"; return 0; }
  local c
  touch "$VERIFIED_RANGES"
  while IFS= read -r c; do
    c="${c%%[[:space:]#]*}"; [ -n "$c" ] || continue
    if ! cidr_bounds "$c" >/dev/null 2>&1; then warn "ignoring '$c' (not an IPv4 CIDR)"; continue; fi
    awk -F'\t' -v c="$c" '$1==c{f=1} END{exit !f}' "$VERIFIED_RANGES" 2>/dev/null || printf '%s\tuser\n' "$c" >> "$VERIFIED_RANGES"
  done < "$RANGES_FILE"
}

phase_ip_recon() {
  selected ip_recon || return 0
  log "# ---- Phase: ip_recon (E2: probes of VERIFIED ranges only) ----"
  if [ "$SKIP_IP_RECON" -eq 1 ]; then
    log "ip_recon skipped (--skip-ip-recon); verified_ranges.txt is kept for later: $(count_lines "$VERIFIED_RANGES") range(s)"
    return 0
  fi
  ingest_ranges_file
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
  # extract hostnames from httpx tls + dnsx ptr -> domains_from_ips.txt (unfiltered; format unchanged)
  if have jq; then
    { jq -r '(.tls.subject_cn // empty), (.tls.subject_an[]? // empty), (.host // empty)' "$IP_HTTP" 2>/dev/null
      jq -r '.ptr[]? // empty' "$IP_DNS" 2>/dev/null; } | tr '[:upper:]' '[:lower:]' | grep -Ei '^[a-z0-9.-]+\.[a-z]{2,}$' | usort > "$DOMS_FROM_IPS" || true
    # NEW: same names WITH provenance (which IP / range / field), so the best
    # evidence -- a cert or PTR served from inside a verified range -- is not lost.
    { printf '# name\tip\tcidr\tsource\n'
      { jq -r '(.host // "") as $ip | ((.tls.subject_cn // empty) | [., $ip, "tls_cn"]), ((.tls.subject_an[]? // empty) | [., $ip, "tls_san"]) | @tsv' "$IP_HTTP" 2>/dev/null
        jq -r '(.host // "") as $ip | ((.ptr[]? // empty) | [., $ip, "ptr"]) | @tsv' "$IP_DNS" 2>/dev/null
      } | tr '[:upper:]' '[:lower:]' | while IFS=$'\t' read -r nm ip src; do
            printf '%s' "$nm" | grep -Eiq '^[a-z0-9.-]+\.[a-z]{2,}$' || continue
            cidr=$(cidr_for_ip "$ip" "$VERIFIED_RANGES") || cidr="-"
            printf '%s\t%s\t%s\t%s\n' "$nm" "$ip" "$cidr" "$src"
          done | LC_ALL=C sort -u
    } > "$DOMS_FROM_IPS_TSV"
  fi
  # NEW: inventory rows for live IPs inside verified ranges (class = verified-range)
  if [ -s "$LIVE_IPS" ]; then
    inv_header
    local ip ports iasn
    while IFS= read -r ip; do
      ports=$(grep -E "^${ip//./\\.}:" "$OUT_DIR/.openports.tmp" 2>/dev/null | cut -d: -f2 | usort | tr '\n' ',' | sed 's/,$//')
      cidr=$(cidr_for_ip "$ip" "$VERIFIED_RANGES") || cidr=""
      iasn=$(awk -F'\t' -v c="$cidr" '$1==c && $2 ~ /^AS[0-9]+$/ {print $2; exit}' "$VERIFIED_RANGES")
      printf '%s\t%s\t-\tverified-range\t%s\t-\tip_recon\n' "$ip" "${iasn:--}" "${ports:--}" >> "$INVENTORY"
    done < "$LIVE_IPS"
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

phase_dns_enrich() {
  selected dns_enrich || return 0
  [ "$ENRICH_DNS" -eq 1 ] || return 0
  log "# ---- Phase: dns_enrich (E1 extension: NS/MX/SPF/TXT/CNAME of PASS + seed domains) ----"
  if resume_ok dns_enrich "$DNS_FOOT"; then return 0; fi
  if ! { have dnsx && have jq; }; then warn "dns_enrich needs dnsx + jq"; return 0; fi
  local tl n; tl=$(mktemp)
  { cat "$VERIFIED" 2>/dev/null; cat "$SEED_ROOTS" 2>/dev/null; } | awk 'NF{print $1}' | usort > "$tl"
  if [ ! -s "$tl" ]; then warn "dns_enrich: no PASS or seed domains to enrich"; rm -f "$tl"; return 0; fi
  n=$(count_lines "$tl")
  if [ "$n" -gt "$ENRICH_MAX" ]; then
    if [ -t 0 ]; then
      confirm_typed "$n" "Type the domain count ($n) to confirm DNS enrichment above --enrich-max $ENRICH_MAX:" \
        || { warn "dns_enrich not confirmed; skipping"; rm -f "$tl"; return 0; }
    else
      warn "dns_enrich: $n domains > --enrich-max $ENRICH_MAX and no TTY for confirmation; skipping (raise --enrich-max)"
      rm -f "$tl"; return 0
    fi
  fi
  begin_phase dns_enrich
  if dnsx_records "$tl" > "$tl.json"; then
    { printf 'domain\tns\tmx\tspf_includes\tspf_ip\ttxt_tokens\tcname_classes\n'; footprint_rows "$tl.json"; } > "$DNS_FOOT"
    log "dns_enrich: $(( $(count_lines "$DNS_FOOT") - 1 )) domain footprint row(s) -> dns_footprint.tsv"
    mark_done dns_enrich
  else
    warn "dns_enrich: dnsx failed; phase not marked done"
  fi
  rm -f "$tl" "$tl.json"
}

# write_keywords: lower-case brand/legal/label keywords for 03 (-k / --keywords-map).
write_keywords() {
  local name t d l
  local -a names=("$COMPANY"); names+=("${ALIASES[@]+"${ALIASES[@]}"}")
  {
    for name in "${names[@]}"; do
      squash "$name"; echo
      squash "$(norm_tokens "$name")"; echo
      for t in $(distinctive_tokens "$name"); do echo "$t"; done
    done
    { cat "$VERIFIED" "$SEED_ROOTS" 2>/dev/null; } | while IFS= read -r d; do
      l="${d%%.*}"; echo "$l"; echo "${l//-/}"
    done
    evidence_orgs | while IFS= read -r t; do squash "$t"; echo; done
    [ -s "$SEED_FP" ] && jq -r '.suggested_aliases[]?' "$SEED_FP" 2>/dev/null | while IFS= read -r t; do squash "$t"; echo; done
  } 2>/dev/null | tr '[:upper:]' '[:lower:]' | grep -E '^[a-z0-9-]{3,40}$' | usort > "$KEYWORDS" || : > "$KEYWORDS"
  # generic words would make 03 guess other companies' buckets: drop them
  local g; for g in $GENERIC_SET; do grep -vxF "$g" "$KEYWORDS" > "$KEYWORDS.t"; mv "$KEYWORDS.t" "$KEYWORDS"; done
}

# evidence_orgs / evidence_emails: orgs and registrant emails seen on PASS + seed domains ONLY
# (a non-PASS homonym's registrant must never become a pivot or a keyword).
evidence_orgs() {
  [ -s "$EVIDENCE" ] || return 0
  { cat "$VERIFIED" "$SEED_ROOTS" 2>/dev/null; } | awk 'NF{print $1}' | LC_ALL=C sort -u > "$EVIDENCE.k"
  awk -F'\t' 'NR==FNR{k[$1]=1; next} FNR>1 && ($1 in k){ if ($2!="-") print $2; if ($5!="-") print $5 }' "$EVIDENCE.k" "$EVIDENCE"
  rm -f "$EVIDENCE.k"
}
evidence_emails() {
  [ -s "$EVIDENCE" ] || return 0
  { cat "$VERIFIED" "$SEED_ROOTS" 2>/dev/null; } | awk 'NF{print $1}' | LC_ALL=C sort -u > "$EVIDENCE.k"
  awk -F'\t' 'NR==FNR{k[$1]=1; next} FNR>1 && ($1 in k) && $4!="-"{ print $4 }' "$EVIDENCE.k" "$EVIDENCE"
  rm -f "$EVIDENCE.k"
}

# write_pivots: ready-to-run queries for a HUMAN. Printed to a file, never executed.
write_pivots() {
  local d o orgs roots emails
  roots=$( { cat "$VERIFIED" "$SEED_ROOTS" 2>/dev/null; } | awk 'NF{print $1}' | usort)
  orgs=$( { evidence_orgs
            [ -s "$SEED_FP" ] && jq -r '.suggested_aliases[]?' "$SEED_FP" 2>/dev/null
            [ -n "$(distinctive_tokens "$COMPANY")" ] && printf '%s\n' "$COMPANY"
            [ -n "$LEGAL_NAME" ] && printf '%s\n' "$LEGAL_NAME"; } 2>/dev/null | awk 'NF' | usort)
  emails=$( { evidence_emails
              [ -s "$SEED_FP" ] && jq -r '.seeds[]?.whois.email // empty' "$SEED_FP" 2>/dev/null; } 2>/dev/null | awk 'NF' | usort)
  {
    printf '# Pivots for: %s\n\n' "$COMPANY"
    printf 'Generated by 01 %s on %s. **Nothing here is verified scope.** Run by hand, review every result, and add to scope only what you can justify.\n\n' "$VERSION" "$(date -u +%Y-%m-%d)"
    printf '## Roots used as anchors (PASS heuristics + your seeds)\n\n'
    if [ -n "$roots" ]; then printf '%s\n' "$roots" | sed 's/^/- /'; else printf '_none yet_\n'; fi
    printf '\n## Shodan\n\n'
    for d in $roots; do printf '%s\n' "- \`hostname:\"$d\"\`" "- \`ssl.cert.subject.cn:\"$d\"\`"; done
    while IFS= read -r o; do [ -n "$o" ] && printf '%s\n' "- \`ssl:\"$o\"\`" "- \`org:\"$o\"\`"; done <<< "$orgs"
    if [ -s "$ASN_ENRICHED" ]; then
      awk -F'\t' 'NR>1 && $8=="-" && $9 !~ /MISMATCH/ {print "- `asn:" $1 "`  (" $2 ", " $3 "; " $9 ")"}' "$ASN_ENRICHED"
    fi
    printf '\n## Netlas / Censys (certificate organisation)\n\n'
    while IFS= read -r o; do [ -n "$o" ] && printf '%s\n' "- Netlas: \`certificate.subject.organization:\"$o\"\`" "- Censys: \`services.tls.certificates.leaf_data.subject.organization:\"$o\"\`"; done <<< "$orgs"
    printf '\n## Reverse WHOIS (manual; registrant emails / orgs seen)\n\n'
    if [ -n "$emails" ]; then printf '%s\n' "$emails" | sed 's/^/- email: /'; fi
    while IFS= read -r o; do [ -n "$o" ] && printf '%s\n' "- org: $o"; done <<< "$orgs"
    printf '\n## Domain-keyed passive sources (run per anchor root)\n\n'
    for d in $roots; do printf '%s\n' "- IntelX phonebook / VirusTotal subdomains+siblings / Chaos: \`$d\`"; done
    printf '\n## Fingerprints to collect by hand from a CONFIRMED host\n\n'
    printf '%s\n' '- favicon hash: fetch the favicon, compute mmh3, then Shodan `http.favicon.hash:<value>`' \
                  '- analytics / tag-manager IDs (GA, GTM) from page source, then search them in a reverse-analytics service' \
                  '- footer legal-entity string and registered address, then confirm against the national company registry' \
                  '- `security.txt`, privacy-policy and app-store developer pages: they name the legal entity and list sibling domains'
  } > "$PIVOTS"
}

phase_summary() {
  selected summary || return 0
  log "# ---- Phase: summary ----"
  write_keywords
  write_pivots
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
    printf '%-22s%s\n' "Names kept (fqdns):" "$(( $(count_lines "$CAND_FQDNS") > 0 ? $(count_lines "$CAND_FQDNS") - 1 : 0 ))"
    printf '%-22s%s\n' "3rd-party hosted:"   "$(( $(count_lines "$THIRD_PARTY") > 0 ? $(count_lines "$THIRD_PARTY") - 1 : 0 ))"
    printf '%-22s%s\n' "Seeds / related:"    "$(count_lines "$SEED_ROOTS") / $(count_lines "$SEED_RELATED")"
    printf '%-22s%s\n' "Seed ASNs / ranges:" "$(count_lines "$SEED_ASNS") / $(count_lines "$SEED_RANGES")"
    printf '%-22s%s\n' "Keywords:"           "$(count_lines "$KEYWORDS")"
    printf '\nPASS is a heuristic, not proof of ownership. Review by hand.\n'
  } > "$SUMMARY"
  while IFS= read -r l; do log "$l"; done < "$SUMMARY"
}


# =====================================================================
# Dry run
# =====================================================================
do_dry_run() {
  say "DRY RUN -- zero network calls. Company: $COMPANY  Output: $OUT_DIR"
  [ "${#ALIASES[@]}" -gt 0 ] && say "aliases: ${ALIASES[*]}"
  [ -n "$COUNTRY" ] && say "country gate: $COUNTRY (known mismatching WHOIS/cert/RIR country stops counting as evidence)"
  names_are_matchable || say "WARNING: '$COMPANY' has no distinctive token; verify_owner would skip. Use --alias."
  say "phase asn:           run_asn_org for -k and each --alias/--legal-name: amass intel -org, asnmap -org -json, metabigor net --org (fallback)"
  say "phase free_sources:  crt.sh identity JSON (q=$COMPANY)$([ -n "$LEGAL_NAME" ] && echo " + O=$LEGAL_NAME"); keeps names + cert dates; prints dorks"
  say "phase paid_sources:  SecurityTrails$([ -n "${SECURITYTRAILS_API_KEY:-}" ] && echo '(key set)' || echo '(skip:no key)'), Shodan$([ -n "${SHODAN_API_KEY:-}" ] && echo '(key set)' || echo '(skip:no key)'), Censys$([ -n "${CENSYS_API_ID:-}" ] && echo '(id set)' || echo '(skip:no id)'), GitHub$([ -n "${GITHUB_TOKEN:-}" ] && echo '(token set)' || echo '(skip:no token)'), Netlas$([ -n "${NETLAS_API_KEY:-}" ] && echo '(key set)' || echo '(skip:no key)')"
  if [ "${#SEEDS[@]}" -gt 0 ]; then
    say "phase seed_pivot:    E1 DNS/TLS/WHOIS to seeds (${SEEDS[*]}); own A/SPF-ip4/MX/NS IPs -> Team Cymru DNS -> non-cloud ASNs$([ "$RIR_VERIFY" -eq 1 ] && echo '; RDAP block around each IP, promoted only if registrant matches'); VT$([ -n "${VT_API_KEY:-${VIRUSTOTAL_API_KEY:-}}" ] && echo '(key)' || echo '(skip)') Chaos$([ -n "${CHAOS_KEY:-}" ] && echo '(key)' || echo '(skip)') IntelX$([ -n "${INTELX_API_KEY:-}" ] && echo '(key)' || echo '(skip)')"
  else
    say "phase seed_pivot:    no-op (no --seed)"
  fi
  say "phase consolidate:   union -> shared-platform split -> public_suffix_root -> candidate_root_domains.txt (+ candidate_fqdns.tsv, candidates_scored.tsv, third_party_hosted.txt, rejected_candidates.tsv)"
  say "phase verify_owner:  one batched dnsx A; per candidate (best-scored first): asn(local), whois, openssl :443 only if still reachable (E1)$([ "$RIR_VERIFY" -eq 1 ] && echo '; + RDAP/RIPEstat per ASN (third-party)')"
  [ "$SKIP_IP_RECON" -eq 1 ] && say "phase ip_recon:      SKIPPED (--skip-ip-recon)" || \
  say "phase ip_recon:      typed IP-count confirm; nmap -sn, naabu -p 80,443,8080,8443, httpx -tls-grab, dnsx (E2, verified ranges only)"
  if [ "$ENRICH_DNS" -eq 1 ]; then say "phase dns_enrich:     dnsx NS/MX/TXT/CNAME for PASS + seed domains (E1 extension; typed confirm above --enrich-max $ENRICH_MAX)"
  else say "phase dns_enrich:     no-op (no --enrich-dns)"; fi
  say "phase summary:       summary.txt, keywords.txt, pivots.md"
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
  COMPANY="Example Corp"; ALIASES=()
  org_matches_company "Example Corp Holdings" || { echo "FAIL: match shared token"; fail=1; }
  org_matches_company "Global Services Ltd" && { echo "FAIL: match should reject generic-only"; fail=1; }
  match_rule "$(norm_tokens 'Ex')" "$(norm_tokens 'Example')" && { echo "FAIL: short token should not match"; fail=1; }
  # generic-only names are unmatchable; aliases fix it; AU must never match the BD alias
  COMPANY="United Group"; ALIASES=()
  names_are_matchable && { echo "FAIL: generic-only name should be unmatchable"; fail=1; }
  org_matches_company "United Group Limited" && { echo "FAIL: generic-only name must not match"; fail=1; }
  ALIASES=("United Enterprises")
  names_are_matchable || { echo "FAIL: alias should make name matchable"; fail=1; }
  org_matches_company "United Enterprises & Co. Ltd." || { echo "FAIL: alias should match BD entity"; fail=1; }
  org_matches_company "United Group Limited" && { echo "FAIL: alias must not match AU entity"; fail=1; }
  [ "$(distinctive_tokens 'Example Corp')" = "example" ] || { echo "FAIL: distinctive_tokens"; fail=1; }
  # A2: AND over non-generic tokens (homonyms with ONE shared token no longer match)
  COMPANY="Acme Widgets"; ALIASES=()
  org_matches_company "Acme Bank" && { echo "FAIL: AND rule (Acme Bank)"; fail=1; }
  org_matches_company "Acme Widgets Ltd" || { echo "FAIL: AND rule (Acme Widgets Ltd)"; fail=1; }
  COMPANY="Royal Dutch Shell"
  org_matches_company "Royal Caribbean Cruises" && { echo "FAIL: AND rule (Royal Caribbean)"; fail=1; }
  org_matches_company "Royal Dutch Shell plc" || { echo "FAIL: AND rule (Royal Dutch Shell plc)"; fail=1; }
  COMPANY="Example Corp"; ALIASES=()
  # country gate
  COUNTRY="BD"
  country_conflict "AU" || { echo "FAIL: country conflict AU vs BD"; fail=1; }
  country_conflict "BD" && { echo "FAIL: same country must not conflict"; fail=1; }
  country_conflict "" && { echo "FAIL: unknown country must not conflict"; fail=1; }
  country_conflict "Bangladesh" && { echo "FAIL: non-alpha2 must not conflict"; fail=1; }
  COUNTRY=""
  country_conflict "AU" && { echo "FAIL: no --country, no conflict"; fail=1; }
  [ "$(tld_cc a.co.uk)" = "GB" ] || { echo "FAIL: tld_cc uk"; fail=1; }
  tld_cc example.com >/dev/null && { echo "FAIL: tld_cc gtld"; fail=1; }
  # classifiers
  [ "$(shared_platform_of foo.azurewebsites.net)" = "azure" ] || { echo "FAIL: shared_platform azure"; fail=1; }
  [ "$(shared_platform_of azurewebsites.net)" = "azure" ] || { echo "FAIL: shared_platform apex"; fail=1; }
  shared_platform_of example.com >/dev/null && { echo "FAIL: shared_platform false positive"; fail=1; }
  shared_platform_of notazurewebsites.net >/dev/null && { echo "FAIL: shared_platform suffix boundary"; fail=1; }
  [ "$(infra_provider_of aspmx.l.google.com)" = "google" ] || { echo "FAIL: infra google"; fail=1; }
  [ "$(infra_provider_of ns-12.awsdns-03.org)" = "aws-route53" ] || { echo "FAIL: infra route53"; fail=1; }
  infra_provider_of mail.example.com >/dev/null && { echo "FAIL: infra false positive"; fail=1; }
  [ "$(asn_provider AS16509)" = "cloud:aws" ] || { echo "FAIL: asn_provider aws"; fail=1; }
  [ "$(asn_provider 13335)" = "cdn:cloudflare" ] || { echo "FAIL: asn_provider cf"; fail=1; }
  asn_provider AS134178 >/dev/null && { echo "FAIL: asn_provider false positive"; fail=1; }
  [ "$(spf_parts 'v=spf1 ip4:203.0.113.0/24 include:_spf.google.com -all' | tr '\n' ' ')" = "ip4:203.0.113.0/24 inc:_spf.google.com " ] || { echo "FAIL: spf_parts"; fail=1; }
  # v1.2.0 regression locks ------------------------------------------------------------
  # (1) SPF with "+" qualifiers (the real united.com.bd record shape) must yield every ip4
  local spf got
  spf='v=spf1 +mx +ip4:103.150.48.77 +ip4:103.150.48.4 +ip4:103.150.48.93 +ip4:103.150.48.11 -all'
  got=$(spf_parts "$spf" | tr '\n' ' ')
  [ "$got" = "ip4:103.150.48.77 ip4:103.150.48.4 ip4:103.150.48.93 ip4:103.150.48.11 " ] || { echo "FAIL: spf_parts +qualifiers (got: $got)"; fail=1; }
  [ "$(spf_parts 'v=spf1 ip4:1.2.3.0/24 ~include:_spf.google.com -ip4:9.9.9.9 ?redirect=x.example.com' | tr '\n' ' ')" = "ip4:1.2.3.0/24 inc:_spf.google.com ip4:9.9.9.9 inc:x.example.com " ] || { echo "FAIL: spf_parts mixed qualifiers"; fail=1; }
  [ "$(spf_parts 'v=spf1 mx -all')" = "" ] || { echo "FAIL: spf_parts mechanisms without addresses"; fail=1; }
  # (1b) footprint_rows must keep the LAST (here: only) TXT record -- v1.1.0 silently dropped it
  if have jq; then
    local fj; fj=$(mktemp)
    printf '%s\n' '{"host":"united.com.bd","a":["172.104.35.212"],"mx":["filter.united.com.bd"],"ns":["dns1.sambd.net","dns2.sambd.net"],"txt":["v=spf1 +mx +ip4:103.150.48.77 +ip4:103.150.48.4 +ip4:103.150.48.93 +ip4:103.150.48.11 ~all"]}' > "$fj"
    got=$(RATE=1000 footprint_rows "$fj" 2>/dev/null | cut -f5)
    [ "$got" = "103.150.48.77,103.150.48.4,103.150.48.93,103.150.48.11" ] || { echo "FAIL: footprint_rows single-TXT SPF (got: $got)"; fail=1; }
    rm -f "$fj"
  fi
  # (2) registry range -> CIDR cover (APNIC inetnum 103.150.48.0 - 103.150.49.255 is one /23)
  [ "$(range_to_cidrs 103.150.48.0 103.150.49.255)" = "103.150.48.0/23" ] || { echo "FAIL: range_to_cidrs /23"; fail=1; }
  [ "$(range_to_cidrs 10.0.0.1 10.0.0.6 | tr '\n' ' ')" = "10.0.0.1/32 10.0.0.2/31 10.0.0.4/31 10.0.0.6/32 " ] || { echo "FAIL: range_to_cidrs uneven"; fail=1; }
  [ "$(range_to_cidrs 192.0.2.5 192.0.2.5)" = "192.0.2.5/32" ] || { echo "FAIL: range_to_cidrs single"; fail=1; }
  range_to_cidrs 10.0.0.9 10.0.0.1 >/dev/null && { echo "FAIL: range_to_cidrs reversed range"; fail=1; }
  # (3) the BD alias matches the APNIC org-name spelling seen in WHOIS ("CO" upper-case, no dot)
  COMPANY="United Group"; ALIASES=("United Enterprises")
  org_matches_company "United Enterprises & CO Ltd." || { echo "FAIL: alias vs APNIC org-name spelling"; fail=1; }
  # (4) GitHub gate: popular sites out, company-token / seed-root hosts in
  build_name_tokens; SEED_HINT="united.com.bd"
  github_gated bloomberg.com && { echo "FAIL: github gate let bloomberg.com through"; fail=1; }
  github_gated mail.united.com.bd || { echo "FAIL: github gate dropped a seed-root host"; fail=1; }
  github_gated portal.unitedgroup.rs || { echo "FAIL: github gate dropped a name-token host"; fail=1; }
  [ "$(shared_platform_of x--y.us-central1.hosted.app)" = "firebase" ] || { echo "FAIL: hosted.app platform"; fail=1; }
  SEED_HINT=""; COMPANY="Example Corp"; ALIASES=(); NAME_TOKENS=" "
  # github host filter (PSL-less heuristic so the test is machine-independent)
  COMPANY="United Group"; ALIASES=(); build_name_tokens
  local h
  for h in setup.py build.sh Foo.java com.acme.app System.out.println README.md a_b.example.org github.com; do
    PSL_FILE=/nonexistent github_host_ok "$h" && { echo "FAIL: github filter should drop $h"; fail=1; }
  done
  for h in portal.example.org unitedgroup.rs shop.example.co.uk; do
    PSL_FILE=/nonexistent github_host_ok "$h" || { echo "FAIL: github filter should keep $h"; fail=1; }
  done
  label_has_name_token "unitedgroup" || { echo "FAIL: name token in label"; fail=1; }
  label_has_name_token "randomthing" && { echo "FAIL: name token false positive"; fail=1; }
  COMPANY="Example Corp"; ALIASES=(); NAME_TOKENS=" "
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
  build_name_tokens

  if [ "$DRY_RUN" -eq 1 ]; then do_dry_run; exit 0; fi

  mkdir -p "$OUT_DIR" "$LOG_DIR" "$RAW_DIR" || die 2 "cannot create $OUT_DIR"
  LOG_FILE="$LOG_DIR/01.run.log"; : >> "$LOG_FILE"; LOG_READY=1
  printf '\n===== 01-company-asset-discovery.sh %s run started %s =====\n' "$VERSION" "$(date '+%Y-%m-%d %H:%M:%S')" >> "$LOG_FILE"
  local l; for l in ${PRELOG[@]+"${PRELOG[@]}"}; do printf '%s\n' "$l" >> "$LOG_FILE"; done
  build_headers
  log "company: $COMPANY | output: $OUT_DIR | rate: ${RATE}/s"

  phase_asn
  phase_free_sources
  phase_paid_sources
  phase_seed_pivot
  phase_consolidate
  phase_verify_owner
  phase_ip_recon
  phase_dns_enrich
  local ONLY_SAVE="$ONLY"; ONLY=""
  phase_summary
  ONLY="$ONLY_SAVE"

  [ "$HARD_FAIL" -eq 1 ] && exit 1
  exit 0
}

main "$@"
exit 0