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
# Phases:  collect -> scope -> split -> verify (opt-in) ->
#          archive_filter -> archive_dead -> archive_fetch -> archive_cloud -> summary
# =====================================================================

set -uo pipefail

VERSION="2.1.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./reconlib.sh
. "$SCRIPT_DIR/reconlib.sh"

SCRIPT_ID="04"

RATE=5
WB_RATE=0.5        # requests/sec to Wayback (decimals ok; 0.5 = 1 req / 2s)
FETCH_RETRIES=4
FETCH_BACKOFF=10
VERIFY=0
FETCH_ARCHIVE=0
CLOUD_ARCHIVE=0
INCLUDE_LIVE=0
VERSIONS=1
TARGET_CONFIRMED=0
SNAPSHOT_MODE="both"        # [C9] latest|oldest|both
INVENTORY=0                 # [C10]
INVENTORY_RATE=""           # default: same as --wb-rate
MAX_CAPTURES_PER_URL=500
MAX_URLS=0                  # [C13] cap on archive_scoped.txt (0 = unlimited)
GAU_FC=""                   # [C11] e.g. 404 (opt-in; see usage)
GF_ENABLE=0                 # [C16]
GF_CUSTOM=0
declare -a GF_PATTERNS=(ssrf redirect xss sqli idor lfi rce ssti)
COLLAPSE_LOCALES=0          # [B3] 0 = off; N>0 = keep <=N per locale-collapsed group
FETCH_FROM=""               # [B4] override archive_fetch input file
URO_VULN=0                  # [DEDUP] opt-in: uro's vulnerable-param filter (lossy; see usage)
declare -A ARCHIVE_STATUS=()   # [B1] status histogram filled by archive_dead
ARCHIVE_MISMATCH_N=0
OUT_DIR=""
EXACT_SCOPE_FILE=""
TARGET=""
declare -a EXTRA_PATTERNS=()

PHASES=(collect scope split verify archive_filter archive_dead archive_inventory archive_fetch archive_cloud summary)

# High-signal archive filter patterns (path/filename before ? or #)
HS_JS_RE='(config|admin|auth|internal|secret|env|settings|api|debug|private|staging)'
# [C5] broadened. NOTE: pdf/docx/xlsx deliberately NOT included (see --pattern in usage); .git/.svn/.ds_store
# are anchored to a path segment so ".github" / "forgit" do not match. Everything is matched lowercase.
HS_EXT_RE='\.(js\.map|json|ya?ml|xml|env|sql|bak|old|orig|tmp|swp|log|csv|toml|ini|conf|zip|tar\.gz|tgz|gz|7z|rar|war|jar|wadl|wsdl|pem|key|pfx|db|sqlite|dump|htpasswd)$'
# [B2] every term is anchored to a path-segment start ("/term"); the end allows only what real endpoints use
# (/ . or end, plus -ui/-resources for swagger), so product slugs like "/1pc--12v-linear-actuator-motor-g-1.html"
# or "/swagger-leather-bag.html" no longer match. Matched against the PATH only (see R4), lowercase.
HS_PATH_RE='(/swagger(-ui|-resources)?([/.]|$)|/openapi([/.]|$)|/api-docs([/.]|$)|/graphql([/.]|$)|/graphiql([/.]|$)|/actuator(/|$)|/heapdump([/.]|$)|/phpinfo([/.]|$)|(^|/)\.git(/|$)|(^|/)\.svn(/|$)|(^|/)\.ds_store$|/jenkins([/.]|$)|/debug(/|$)|/backups?(/|$)|/dumps?(/|$))'
# [C6] static-asset noise: dropped from archive_scoped.txt ONLY (never from all_raw.txt -- script 02 harvests hosts there)
NOISE_EXT_RE='\.(ttf|woff2?|eot|svg|png|jpe?g|gif|ico|css)(\?|#|$)'

# Cloud indicator patterns (aligned with 03-cloud-asset-recon.sh + PaaS/CDN/path-style)
CLOUD_STOR_RE='(\.s3\.amazonaws\.com|\.s3-[a-z0-9-]+\.amazonaws\.com|\.blob\.core\.windows\.net|\.storage\.googleapis\.com|storage\.googleapis\.com/[A-Za-z0-9._-]+|\.digitaloceanspaces\.com|\.backblazeb2\.com|\.wasabisys\.com|\.firebaseio\.com|firebasestorage\.googleapis\.com|\.firebasestorage\.app|\.r2\.dev|\.r2\.cloudflarestorage\.com|s3([.-][a-z0-9-]+)?\.amazonaws\.com/[A-Za-z0-9._-]+)'
CLOUD_PAAS_RE='([a-z0-9_-]+\.)+(cloudfront\.net|execute-api\.[a-z0-9-]+\.amazonaws\.com|elb\.amazonaws\.com|elasticbeanstalk\.com|lambda-url\.[a-z0-9-]+\.on\.aws|amplifyapp\.com|azurewebsites\.net|azureedge\.net|cloudapp\.azure\.com|azurefd\.net|table\.core\.windows\.net|queue\.core\.windows\.net|appspot\.com|cloudfunctions\.net|run\.app|web\.app|firebaseapp\.com|workers\.dev|pages\.dev|herokuapp\.com|vercel\.app|netlify\.app|fly\.dev|github\.io)'
CLOUD_KEY_RE='(s3_?bucket|storage_?bucket|aws_?s3_?bucket|aws_?bucket|r2_?bucket|firebase_?config|storageBucket|azure_?storage_?account)[[:space:]]*[:=][[:space:]]*["'\'']?[A-Za-z0-9._-]{3,80}["'\'']?'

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
  --fetch-archive       enable targeted archive workflow (archive_filter ->
                        archive_dead -> archive_fetch -> archive_cloud)
  --cloud-archive       run archive_cloud only (zero network: scans all_raw.txt
                        and any downloaded files in urls/archive_files/)
  --include-live        in archive_dead, keep live candidates for Wayback diffing
  --collapse-locales <N>  keep at most N candidates per locale-collapsed group
                        (URLs differing only by a leading /ad-en/, /ae-ar/, /us/ segment,
                        same host); 0 = off (default), 2 = recommended on multi-locale sites
  --fetch-from <file>   use this file as archive_fetch input instead of
                        archive_dead_candidates.txt (one URL per line, or code<TAB>url).
                        Lines are scope-filtered; archive_dead is skipped (no target traffic).
                        Enables archive_fetch by itself (no --fetch-archive needed).
  --uro-vuln            opt in to uro's vulnerable-parameter filter during dedup. LOSSY: it
                        drops URLs without such parameters. Default dedup never does that.
  Dedup tool precedence in the scope phase (install one): xcull > urldedupe > uro
    urldedupe: go install github.com/ameenmaali/urldedupe@latest
    uro:       pipx install uro
    A tool's output is used only if non-empty and not larger than its input; otherwise the
    next tool is tried, and with none usable the full list is kept (nothing is dropped silently).
  --wb-rate <N>         Wayback Machine requests/sec, decimals ok (default 0.5)
  --wb-retries <N>      retries per Wayback request on reset/429/5xx (default 4)
  --wb-backoff <S>      first retry wait in seconds, doubles each try (default 10)
  --versions <N>        distinct content versions to fetch per URL per mode (default 1)
  --snapshot-mode <m>   latest|oldest|both: which end of the archive timeline to fetch
                        (default both; files are suffixed _oldest / _latest)
  --inventory           add archive_inventory: CDX metadata timeline per candidate
                        (no bodies downloaded; 2 CDX requests per URL)
  --inventory-rate <N>  inventory requests/sec (default: same as --wb-rate)
  --max-captures-per-url <N>  inventory CDX row cap per URL (default 500)
  --max-urls <N>        cap archive_scoped.txt at N URLs (JS + high-signal always kept,
                        the rest evenly sampled). all_raw.txt is never truncated.
  --gau-fc <codes>      pass --fc <codes> to gau (e.g. 404). OFF by default: it drops
                        hostnames that only appear in matching captures, which script 02
                        harvests from all_raw.txt
  --gf                  run gf triage over archive_scoped.txt -> urls/gf/<pattern>.txt
  --gf-pattern <name>   gf pattern (repeatable; replaces the default list; implies --gf)
                        default: ssrf redirect xss sqli idor lfi rce ssti
  --pattern <regex>     extra high-signal regex for archive_filter (repeatable),
                        e.g. --pattern '\.(pdf|docx?|xlsx?)(\?|$)' for office docs
  --force               ignore resume markers, rerun every phase
  --only <phase>        collect|scope|split|verify|archive_filter|archive_dead|
                        archive_inventory|archive_fetch|archive_cloud|gf|summary
  --yes                 skip the y/N scope confirmation (verify/archive_dead)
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
      --wb-rate) [ $# -ge 2 ] || { echo "--wb-rate requires a number" >&2; exit 2; }; WB_RATE="$2"; shift 2 ;;
      --wb-retries) [ $# -ge 2 ] || { echo "--wb-retries requires a number" >&2; exit 2; }; FETCH_RETRIES="$2"; shift 2 ;;
      --wb-backoff) [ $# -ge 2 ] || { echo "--wb-backoff requires a number" >&2; exit 2; }; FETCH_BACKOFF="$2"; shift 2 ;;
      --versions) [ $# -ge 2 ] || { echo "--versions requires a number" >&2; exit 2; }; VERSIONS="$2"; shift 2 ;;
      --pattern) [ $# -ge 2 ] || { echo "--pattern requires a regex" >&2; exit 2; }; EXTRA_PATTERNS+=("$2"); shift 2 ;;
      --verify) VERIFY=1; shift ;;
      --fetch-archive) FETCH_ARCHIVE=1; shift ;;
      --cloud-archive) CLOUD_ARCHIVE=1; shift ;;
      --include-live) INCLUDE_LIVE=1; shift ;;
      --collapse-locales) [ $# -ge 2 ] || { echo "--collapse-locales requires a number" >&2; exit 2; }; COLLAPSE_LOCALES="$2"; shift 2 ;;
      --fetch-from) [ $# -ge 2 ] || { echo "--fetch-from requires a file" >&2; exit 2; }; FETCH_FROM="$2"; shift 2 ;;
      --uro-vuln) URO_VULN=1; shift ;;
      --snapshot-mode) [ $# -ge 2 ] || { echo "--snapshot-mode requires latest|oldest|both" >&2; exit 2; }; SNAPSHOT_MODE="$2"; shift 2 ;;
      --inventory) INVENTORY=1; shift ;;
      --inventory-rate) [ $# -ge 2 ] || { echo "--inventory-rate requires a number" >&2; exit 2; }; INVENTORY_RATE="$2"; shift 2 ;;
      --max-captures-per-url) [ $# -ge 2 ] || { echo "--max-captures-per-url requires a number" >&2; exit 2; }; MAX_CAPTURES_PER_URL="$2"; shift 2 ;;
      --max-urls) [ $# -ge 2 ] || { echo "--max-urls requires a number" >&2; exit 2; }; MAX_URLS="$2"; shift 2 ;;
      --gau-fc) [ $# -ge 2 ] || { echo "--gau-fc requires status code(s)" >&2; exit 2; }; GAU_FC="$2"; shift 2 ;;
      --gf) GF_ENABLE=1; shift ;;
      --gf-pattern) [ $# -ge 2 ] || { echo "--gf-pattern requires a name" >&2; exit 2; }
        GF_ENABLE=1; if [ "$GF_CUSTOM" -eq 0 ]; then GF_PATTERNS=(); GF_CUSTOM=1; fi; GF_PATTERNS+=("$2"); shift 2 ;;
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

  case "$VERSIONS" in ''|*[!0-9]*|0) echo "--versions must be a positive integer" >&2; exit 2 ;; esac
  printf '%s' "$WB_RATE" | grep -Eq '^([0-9]+([.][0-9]*)?|[.][0-9]+)$' && awk -v r="$WB_RATE" 'BEGIN{exit !(r>0)}' \
    || { echo "--wb-rate must be a positive number (decimals ok)" >&2; exit 2; }
  case "$FETCH_RETRIES" in ''|*[!0-9]*|0) echo "--wb-retries must be a positive integer" >&2; exit 2 ;; esac
  case "$FETCH_BACKOFF" in ''|*[!0-9]*|0) echo "--wb-backoff must be a positive integer (seconds)" >&2; exit 2 ;; esac
  export FETCH_RETRIES FETCH_BACKOFF
  case "$SNAPSHOT_MODE" in latest|oldest|both) ;; *) echo "--snapshot-mode must be latest, oldest or both" >&2; exit 2 ;; esac
  case "$MAX_CAPTURES_PER_URL" in ''|*[!0-9]*|0) echo "--max-captures-per-url must be a positive integer" >&2; exit 2 ;; esac
  case "$MAX_URLS" in ''|*[!0-9]*) echo "--max-urls must be a non-negative integer" >&2; exit 2 ;; esac
  case "$COLLAPSE_LOCALES" in ''|*[!0-9]*) echo "--collapse-locales must be a non-negative integer" >&2; exit 2 ;; esac
  case "$GAU_FC" in *[!0-9,]*) echo "--gau-fc takes comma-separated status codes" >&2; exit 2 ;; esac
  [ -n "$INVENTORY_RATE" ] || INVENTORY_RATE="$WB_RATE"
  printf '%s' "$INVENTORY_RATE" | grep -Eq '^([0-9]+([.][0-9]*)?|[.][0-9]+)$' && awk -v r="$INVENTORY_RATE" 'BEGIN{exit !(r>0)}' \
    || { echo "--inventory-rate must be a positive number" >&2; exit 2; }

  if [ -n "$ONLY" ]; then
    case "$ONLY" in
      collect|scope|split|verify|archive_filter|archive_dead|archive_inventory|archive_fetch|archive_cloud|gf|summary) ;;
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
  VERIFY_STATUS="$URL_DIR/archive_verify_status.tsv"   # status<TAB>url for EVERY probed URL
  CANDIDATES="$URL_DIR/archive_candidates.txt"
  DEAD_CANDIDATES="$URL_DIR/archive_dead_candidates.txt"
  ARCHIVE_FILES_DIR="$URL_DIR/archive_files"
  MANIFEST="$ARCHIVE_FILES_DIR/manifest.tsv"
  CLOUD_REFS="$ARCHIVE_FILES_DIR/cloud_refs.tsv"
  NOISE_URLS="$URL_DIR/archive_noise.txt"
  CONFIG_URLS="$URL_DIR/config_urls.txt"
  INVENTORY_TSV="$URL_DIR/archive_inventory.tsv"
  SNAPSHOT_TIMES="$URL_DIR/archive_snapshot_times.tsv"
  GF_DIR="$URL_DIR/gf"
  SUMMARY="$SUM_DIR/04.summary.txt"
}

hash12() { printf '%s' "$1" | sha1sum | cut -c1-12; }

url_ext() {
  local p ext
  p=$(printf '%s' "$1" | sed -E 's/[?#].*$//')
  case "$p" in
    *.js.map) printf 'js.map' ;;
    *.tar.gz) printf 'tar.gz' ;;
    *.*)
      ext="${p##*.}"
      if printf '%s' "$ext" | grep -Eq '^[A-Za-z0-9]{1,8}$'; then
        printf '%s' "$ext" | tr '[:upper:]' '[:lower:]'
      else
        printf 'dat'
      fi ;;
    *) printf 'dat' ;;
  esac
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
    need_tools core curl || blocked=1          # httpx is optional (preferred when it is ProjectDiscovery's)
  fi
  if selected archive_inventory && { [ "$INVENTORY" -eq 1 ] || [ "$ONLY" = "archive_inventory" ]; }; then
    need_tools core curl jq || blocked=1
  fi
  if selected archive_dead && { [ "$FETCH_ARCHIVE" -eq 1 ] || [ "$ONLY" = "archive_dead" ]; }; then
    if ! resume_ok archive_dead "$DEAD_CANDIDATES"; then
      need_tools core curl || blocked=1
    fi
  fi
  if selected archive_fetch && { [ "$FETCH_ARCHIVE" -eq 1 ] || [ -n "$FETCH_FROM" ] || [ "$ONLY" = "archive_fetch" ]; }; then
    if ! resume_ok archive_fetch "$MANIFEST"; then
      need_tools core curl jq || blocked=1
    fi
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

  local attempted=0 succeeded=0 incomplete=0

  # [C12] per-source checkpoint. A source counts as finished only if its hidden
  # "<src>.ok" marker exists: a non-empty <src>.txt alone can be the partial output
  # of an interrupted / failed run, and must not be trusted.
  _src_done() { [ "$FORCE" -ne 1 ] && [ -f "$RAW_DIR/.$1.ok" ] && [ -s "$RAW_DIR/$1.txt" ]; }

  if have gau; then
    attempted=$((attempted + 1))
    if _src_done gau; then
      log "[=] gau output exists; skipping (--force to re-run)"
      succeeded=$((succeeded + 1))
    else
      rm -f "$RAW_DIR/.gau.ok"
      local -a gau_cmd=(gau --subs)
      [ -n "$GAU_FC" ] && gau_cmd+=(--fc "$GAU_FC")
      gau_cmd+=(--providers wayback,commoncrawl,otx,urlscan "$TARGET")
      log "running: ${gau_cmd[*]:0:$((${#gau_cmd[@]} - 1))}"
      if "${gau_cmd[@]}" > "$RAW_DIR/gau.txt" 2>"$RAW_DIR/gau.err"; then
        cat "$RAW_DIR/gau.err" >> "$LOG_FILE" 2>/dev/null
        succeeded=$((succeeded + 1)); log "gau: $(count_lines "$RAW_DIR/gau.txt") URLs"
        # [C11] gau exits 0 even when a provider was throttled mid-run
        if grep -qiE '429|rate.?limit|too many requests|timeout' "$RAW_DIR/gau.err"; then
          warn "gau: rate-limit/timeout signature in stderr; results may be INCOMPLETE (not checkpointed; re-run to retry)"
          incomplete=1
        else
          date '+%F %T' > "$RAW_DIR/.gau.ok"
        fi
      else
        cat "$RAW_DIR/gau.err" >> "$LOG_FILE" 2>/dev/null
        warn "gau exited non-zero"; incomplete=1
      fi
    fi
  else
    warn "skipping gau (not installed) -> go install github.com/lc/gau/v2/cmd/gau@latest"
  fi

  if have waybackurls; then
    attempted=$((attempted + 1))
    if _src_done waybackurls; then
      log "[=] waybackurls output exists; skipping (--force to re-run)"
      succeeded=$((succeeded + 1))
    else
      rm -f "$RAW_DIR/.waybackurls.ok"
      log "running: waybackurls"
      if waybackurls "$TARGET" > "$RAW_DIR/waybackurls.txt" 2>>"$LOG_FILE"; then
        succeeded=$((succeeded + 1)); log "waybackurls: $(count_lines "$RAW_DIR/waybackurls.txt") URLs"
        if [ -s "$RAW_DIR/waybackurls.txt" ]; then date '+%F %T' > "$RAW_DIR/.waybackurls.ok"
        else warn "waybackurls returned 0 URLs (exit 0): Wayback is probably erroring/timing out silently; re-run later"; fi
      else warn "waybackurls exited non-zero"; incomplete=1; fi
    fi
  else
    warn "skipping waybackurls (not installed) -> go install github.com/tomnomnom/waybackurls@latest"
  fi

  if have waymore; then
    attempted=$((attempted + 1))
    if _src_done waymore; then
      log "[=] waymore output exists; skipping (--force to re-run)"
      succeeded=$((succeeded + 1))
    else
      rm -f "$RAW_DIR/.waymore.ok"
      log "running: waymore -i $TARGET -mode U"
      if waymore -i "$TARGET" -mode U -oU "$RAW_DIR/waymore.txt" >>"$LOG_FILE" 2>&1; then
        succeeded=$((succeeded + 1)); log "waymore: $(count_lines "$RAW_DIR/waymore.txt") URLs"
        date '+%F %T' > "$RAW_DIR/.waymore.ok"
      else warn "waymore exited non-zero"; incomplete=1; fi
    fi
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
  if [ "$incomplete" -eq 0 ]; then
    mark_done collect
  else
    warn "collect INCOMPLETE (a source failed or was throttled): not marked done. Re-run the same command; finished sources are skipped."
  fi
}

# ---------------------------------------------------------------------
# Phase 2: scope (no target traffic) -- strip fragments, scope-filter
# ---------------------------------------------------------------------
# [R2] Same decision as url_scope_filter (same host extraction rules), but host_in_scope runs once per
# unique host instead of once per URL: 2.8M URLs took ~17 min in the bash loop, seconds here.
_scope_filter_fast() { # stdin URLs -> stdout in-scope URLs
  local all hosts ok; all=$(mktemp); hosts=$(mktemp); ok=$(mktemp)
  tr -d '\r' | grep -v '^$' > "$all"
  awk '{ s=$0; sub(/^[A-Za-z][A-Za-z0-9+.-]*:\/\//,"",s); sub(/^\/\//,"",s); sub(/[\/?#].*$/,"",s); sub(/^.*@/,"",s)
         if (s ~ /^\[/) { sub(/^\[/,"",s); sub(/\].*$/,"",s) } else sub(/:.*$/,"",s); print tolower(s) }' "$all" | LC_ALL=C sort -u > "$hosts"
  local h
  while IFS= read -r h; do host_in_scope "$h" && printf '%s\n' "$h"; done < "$hosts" > "$ok"
  awk -v okf="$ok" 'BEGIN { while ((getline h < okf) > 0) good[h] = 1 }
       { s=$0; sub(/^[A-Za-z][A-Za-z0-9+.-]*:\/\//,"",s); sub(/^\/\//,"",s); sub(/[\/?#].*$/,"",s); sub(/^.*@/,"",s)
         if (s ~ /^\[/) { sub(/^\[/,"",s); sub(/\].*$/,"",s) } else sub(/:.*$/,"",s)
         if (tolower(s) in good) print $0 }' "$all"
  rm -f "$all" "$hosts" "$ok"
}

# [DEDUP] helpers. Every tool is treated as a plain stdin->stdout filter. xcull is accepted as an
# optional first choice, but its CLI is NOT verified: its output must pass the same sanity gate as the others.
_dedup_chain() { local t out=""; for t in xcull urldedupe uro; do have "$t" && out="$out $t"; done; printf '%s' "${out# }"; }

_uro_vuln_args() { # prints uro's vuln-filter args if THIS uro advertises them (capture first: no pipe, no SIGPIPE)
  local h; h=$(uro -h 2>&1 || true)
  case "$h" in
    *--vuln*) printf '%s' '--vuln' ;;
    *"-f vuln"*|*"vuln"*) printf '%s' '-f vuln' ;;
  esac
}

# <rest_in> <out>: sets DEDUP_USED; rc 0 = out written by an accepted tool, 1 = none accepted
_dedup_urls() {
  local in="$1" out="$2" t n_in n_out extra
  n_in=$(count_lines "$in")
  if [ "$n_in" -eq 0 ]; then : > "$out"; DEDUP_USED="(nothing to dedupe)"; return 0; fi
  for t in $(_dedup_chain); do
    case "$t" in
      xcull)     xcull < "$in" > "$out" 2>>"$LOG_FILE" ;;
      urldedupe) urldedupe < "$in" > "$out" 2>>"$LOG_FILE" ;;
      uro)
        extra=""
        if [ "$URO_VULN" -eq 1 ]; then
          extra=$(_uro_vuln_args)
          [ -n "$extra" ] || warn "--uro-vuln: this uro does not advertise a vuln filter; using plain uro"
        fi
        # shellcheck disable=SC2086
        uro $extra < "$in" > "$out" 2>>"$LOG_FILE" ;;
    esac
    n_out=$(count_lines "$out")
    if [ "$n_out" -gt 0 ] && [ "$n_out" -le "$n_in" ]; then DEDUP_USED="$t"; return 0; fi
    warn "dedup: $t gave unusable output ($n_out lines from $n_in); trying the next tool"
  done
  return 1
}

# [C7/C13] split a URL list into "keep verbatim" (JS + high-signal) and "rest".
_hs_split() { # <in> <keep_out> <rest_out>
  : > "$2"; : > "$3"
  HS_EXT_RE="$HS_EXT_RE" HS_PATH_RE="$HS_PATH_RE" awk -v keep="$2" -v rest="$3" '
    { u=$0; sub(/[?#].*$/,"",u); lu=tolower(u); lp=lu; sub(/^[a-z][a-z0-9+.-]*:\/\/[^\/]*/,"",lp)
      if (lu ~ /\.(js|mjs)$/ || lu ~ ENVIRON["HS_EXT_RE"] || lp ~ ENVIRON["HS_PATH_RE"]) print $0 > keep
      else print $0 > rest }' "$1"
}

phase_scope() {
  selected scope || return 0
  log "# ---- Phase 2: Scope filter ----"
  if [ ! -s "$ALL_RAW" ]; then warn "skipping scope: $ALL_RAW is empty or missing"; return 0; fi

  # [C15] strip URL-embedded credentials (user:pass@host). The class excludes / ? # so
  # "https://h.com?mail=a@b.com" is NOT touched. Idempotent, so it runs before the resume check.
  local n_cred
  n_cred=$(grep -Eic 'https?://[^/@?#]+@' "$ALL_RAW" || true)
  if [ "${n_cred:-0}" -gt 0 ]; then
    # Strip (not mask) the userinfo: "REDACTED@host" is still a bogus userinfo that would be sent to the
    # target (curl turns it into a Basic-auth header) and would not match the archived URL in Wayback CDX.
    grep -Ei 'https?://[^/@?#]+@' "$ALL_RAW" | sed -E 's|(https?://)[^/@?#]+@|\1|I' | usort > "$URL_DIR/archive_cred_urls.txt"
    sed -E 's|(https?://)[^/@?#]+@|\1|I' "$ALL_RAW" | usort > "$ALL_RAW.redacted" && mv "$ALL_RAW.redacted" "$ALL_RAW"
    warn "stripped credentials from $n_cred URL(s) in all_raw.txt (credential-free forms: archive_cred_urls.txt; originals only in urls/raw/*.txt)"
  fi

  if resume_ok scope "$SCOPED"; then return 0; fi
  begin_phase scope

  local n_raw n_pre n_noise n_scoped pre="$SCOPED.pre"
  n_raw=$(count_lines "$ALL_RAW")
  # strip fragments, then scope-filter
  sed -E 's/#.*$//' "$ALL_RAW" | grep -Ev '^$' | _scope_filter_fast | usort > "$pre"
  n_pre=$(count_lines "$pre")
  # [R1] LC_ALL=C: both inputs are C-sorted; comm in another locale mis-pairs lines (Discarded showed 0)
  LC_ALL=C comm -23 <(sed -E 's/#.*$//' "$ALL_RAW" | grep -Ev '^$' | usort) "$pre" > "$DISCARDED" 2>/dev/null || true
  log "scope filter ($SCOPE_MODE mode): kept $n_pre of $n_raw, discarded $((n_raw - n_pre))"

  # [C6] static-asset noise -> archive_scoped.txt only (all_raw.txt stays complete)
  grep -Eiv "$NOISE_EXT_RE" "$pre" > "$SCOPED" || true
  grep -Ei  "$NOISE_EXT_RE" "$pre" > "$NOISE_URLS" || true
  rm -f "$pre"
  n_noise=$(count_lines "$NOISE_URLS")
  log "noise filter: moved $n_noise static-asset URL(s) to $NOISE_URLS"

  # [DEDUP] precedence chain xcull > urldedupe > uro on the non-high-signal remainder
  local dd_chain; dd_chain=$(_dedup_chain)
  if [ -n "$dd_chain" ]; then
    cp "$SCOPED" "$URL_DIR/archive_scoped_full.txt"
    local keep rest; keep=$(mktemp); rest=$(mktemp)
    _hs_split "$URL_DIR/archive_scoped_full.txt" "$keep" "$rest"
    DEDUP_USED=""
    if _dedup_urls "$rest" "$rest.d"; then
      { cat "$keep"; cat "$rest.d"; } | usort > "$SCOPED.u"
      if [ -s "$SCOPED.u" ]; then mv "$SCOPED.u" "$SCOPED"; else rm -f "$SCOPED.u"; warn "dedup produced no output; kept the full list"; fi
      log "dedup (${DEDUP_USED:-none}): $(count_lines "$URL_DIR/archive_scoped_full.txt") -> $(count_lines "$SCOPED") URLs (backup: archive_scoped_full.txt)"
    else
      warn "no dedup tool produced usable output ($dd_chain); keeping the full list"
    fi
    rm -f "$keep" "$rest" "$rest.d"
  else
    warn "no dedup tool installed (xcull, urldedupe or uro); keeping the full list"
    warn "  urldedupe: go install github.com/ameenmaali/urldedupe@latest   |   uro: pipx install uro"
    rm -f "$URL_DIR/archive_scoped_full.txt"      # no stale backup from an earlier run that had a tool
  fi

  # [C13] optional cap on the scoped list (all_raw.txt is never truncated)
  if [ "$MAX_URLS" -gt 0 ] && [ "$(count_lines "$SCOPED")" -gt "$MAX_URLS" ]; then
    local ckeep crest nk room stride
    ckeep=$(mktemp); crest=$(mktemp)
    cp "$SCOPED" "$URL_DIR/archive_scoped_precap.txt"
    _hs_split "$SCOPED" "$ckeep" "$crest"
    nk=$(count_lines "$ckeep")
    if [ "$nk" -ge "$MAX_URLS" ]; then
      warn "--max-urls $MAX_URLS is smaller than the $nk JS/high-signal URLs; keeping only the first $MAX_URLS of those"
      head -n "$MAX_URLS" "$ckeep" > "$SCOPED"
    else
      room=$((MAX_URLS - nk))
      stride=$(( ($(count_lines "$crest") + room - 1) / room ))
      { cat "$ckeep"; awk -v s="$stride" 'NR % s == 1 || s == 1' "$crest" | head -n "$room"; } | usort > "$SCOPED"
    fi
    rm -f "$ckeep" "$crest"
    warn "capped archive_scoped.txt at $MAX_URLS (was $(count_lines "$URL_DIR/archive_scoped_precap.txt")); JS/high-signal kept, rest sampled evenly"
  fi

  n_scoped=$(count_lines "$SCOPED")
  log "scoped URLs for later phases: $n_scoped"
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
  # [C17] tolower(): "/App.JS" is JS. other_urls.txt stays "everything that is not JS" (what 05/09 already
  # read); config_urls.txt is an ADDITIONAL subset so existing consumers do not lose those URLs.
  awk '{ u=$0; sub(/[?#].*$/,"",u); if (tolower(u) ~ /\.(js|mjs)$/) print $0 }' "$SCOPED" | usort > "$JS_URLS" || : > "$JS_URLS"
  awk '{ u=$0; sub(/[?#].*$/,"",u); if (tolower(u) !~ /\.(js|mjs)$/) print $0 }' "$SCOPED" | usort > "$OTHER_URLS" || : > "$OTHER_URLS"
  awk '{ u=$0; sub(/[?#].*$/,"",u); if (tolower(u) ~ /\.(json|xml|ya?ml|env|bak|old|sql|zip|tar\.gz)$/) print $0 }' "$SCOPED" | usort > "$CONFIG_URLS" || : > "$CONFIG_URLS"

  log "split: $(count_lines "$JS_URLS") JS URLs, $(count_lines "$OTHER_URLS") other URLs ($(count_lines "$CONFIG_URLS") of them config-type -> $CONFIG_URLS)"
  mark_done split
}

# ---------------------------------------------------------------------
# Phase 4: verify (OPTIONAL -- the only phase that hits the target)
# ---------------------------------------------------------------------
# [C8] The Python "httpx" CLI shares its name with ProjectDiscovery's httpx. Only accept the latter.
_pd_httpx() {
  # [C8-fix] No "tool -h | grep -q": grep -q exits at the first match, the still-writing tool gets
  # SIGPIPE (exit 141) and under set -o pipefail the whole pipeline fails -> PD httpx was never detected.
  # Capture first (|| true), then match with a case glob: no pipe, no SIGPIPE.
  local b out
  for b in httpx-toolkit httpx; do
    have "$b" || continue
    out=$("$b" -h 2>&1 || true)
    case "$out" in
      *-rate-limit*) printf '%s' "$b"; return 0 ;;
    esac
  done
  return 1
}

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
  TARGET_CONFIRMED=1
  require_headers_or_warn
  begin_phase verify
  HEADERS_ALLOWED=1
  rm -f "$VERIFY_STATUS"
  # re-apply the CURRENT scope and exclusions: archive_scoped.txt may come from an earlier run
  local probe="$URL_DIR/.verify_input"
  _scope_filter_fast < "$SCOPED" > "$probe"
  if [ ! -s "$probe" ]; then warn "skipping verify: no URL is in the current scope"; return 0; fi

  # [C8] httpx path (needs ProjectDiscovery httpx + jq). Records .input, never .url: archive_dead
  # joins on the exact string we passed in, and httpx may normalise .url.
  local hx=""; hx=$(_pd_httpx) || hx=""
  if [ -n "$hx" ] && have jq && [ "$DRY_RUN" -ne 1 ]; then
    local -a HA=()
    [ "$NO_HEADERS" -eq 0 ] && HA=(${FETCH_H[@]+"${FETCH_H[@]}"})
    local jl; jl=$(mktemp)
    # [B5] title + body hash, only if THIS httpx advertises the flags (capture first: no pipe, no SIGPIPE)
    local hxhelp; hxhelp=$("$hx" -h 2>&1 || true)
    local -a HX_EXTRA=()
    case "$hxhelp" in *-title*) HX_EXTRA+=(-title) ;; esac
    case "$hxhelp" in *"-hash "*) HX_EXTRA+=(-hash sha256) ;; esac
    # no -follow-redirects on purpose: a redirect could leave scope, and the status we want is the URL's own
    cmdlog "[httpx verify] $(cmd_str "$hx" -l "$probe" -rl "$RATE" -threads 10 ${HA[@]+"${HA[@]}"})"
    "$hx" -l "$probe" -rl "$RATE" -threads 10 -timeout 10 -retries 0 -json -silent \
          ${HX_EXTRA[@]+"${HX_EXTRA[@]}"} -o "$jl" ${HA[@]+"${HA[@]}"} </dev/null 2>>"$LOG_FILE"
    # only these statuses count as "alive" in archive_verified.txt (same set as the curl loop)
    # 6 columns: status, input, length, type, title, body_sha256 ("-" when absent; "?" makes jq tolerate a non-object .hash)
    jq -r '[.status_code, (.input // .url), .content_length, .content_type, ((.title // "") | if . == "" then "-" else . end), (.hash.body_sha256? // .body_sha256? // .hash.sha256? // "-")] | @tsv' "$jl" 2>/dev/null \
      | awk -F'\t' '$1 ~ /^(2|3)[0-9][0-9]$/ || $1 == 401 || $1 == 403 || $1 == 405' > "$VERIFIED.part"
    # every response, then 000 for probed URLs that never answered
    { jq -r 'select((.status_code // 0) > 0) | [.status_code, (.input // .url)] | @tsv' "$jl" 2>/dev/null; } > "$VERIFY_STATUS.part"
    awk -F'\t' 'NR==FNR { seen[$2]=1; next } !($0 in seen) { print "000\t" $0 }' "$VERIFY_STATUS.part" "$probe" > "$VERIFY_STATUS.none"
    cat "$VERIFY_STATUS.none" >> "$VERIFY_STATUS.part"
    mv -f "$VERIFY_STATUS.part" "$VERIFY_STATUS"
    rm -f "$jl" "$VERIFY_STATUS.none"
    mv -f "$VERIFIED.part" "$VERIFIED"
    log "verify (httpx): $(count_lines "$VERIFIED") URLs returned a recorded status (of $(count_lines "$probe") probed)"
    if [ -s "$VERIFIED" ]; then mark_done verify; else warn "httpx recorded no live URL -> verify hard-fails"; HARD_FAIL=1; fi
    return 0
  fi
  warn "ProjectDiscovery httpx and/or jq not found; falling back to the slower curl loop"

  # fallback curl loop: write to .part and only publish on completion, so an interrupted run
  # can never leave a half-filled archive_verified.txt behind
  : > "$VERIFIED.part"
  : > "$VERIFY_STATUS.part"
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
    code=$(curl -sS -o "$out" -w '%{http_code}' --max-time 10 "${H[@]}" "$url" </dev/null 2>>"$LOG_FILE" || true)
    [ -n "$code" ] || code="000"
    printf '%s\t%s\n' "$code" "$url" >> "$VERIFY_STATUS.part"
    rate_sleep "$RATE"
    case "$code" in
      2??|3??|401|403|405) printf '%s\t%s\t-\t-\t-\t-\n' "$code" "$url" >> "$VERIFIED.part"; ok=$((ok + 1)) ;;
    esac
    rm -f "$out"
  done < "$probe"
  mv -f "$VERIFIED.part" "$VERIFIED"
  mv -f "$VERIFY_STATUS.part" "$VERIFY_STATUS"

  log "verify: $(count_lines "$VERIFIED") URLs returned a recorded status (of $attempted probed)"
  if [ "$attempted" -gt 0 ] && [ "$ok" -eq 0 ]; then warn "every verify probe failed -> verify hard-fails"; HARD_FAIL=1; fi
  [ -s "$VERIFIED" ] && mark_done verify
}

# ---------------------------------------------------------------------
# Phase 5: archive_filter (zero target traffic)
# ---------------------------------------------------------------------
phase_archive_filter() {
  selected archive_filter || return 0
  if [ "$FETCH_ARCHIVE" -ne 1 ] && [ "$INVENTORY" -ne 1 ] && [ "$ONLY" != "archive_filter" ]; then
    log "[=] skipped: archive_filter (pass --fetch-archive or --inventory)"
    return 0
  fi
  log "# ---- Phase 5: Archive filter (high-signal JS/maps/configs/backups) ----"
  if [ ! -s "$JS_URLS" ] && [ ! -s "$OTHER_URLS" ]; then
    warn "skipping archive_filter: $JS_URLS and $OTHER_URLS are empty or missing"
    return 0
  fi
  if resume_ok archive_filter "$CANDIDATES"; then return 0; fi
  begin_phase archive_filter

  local tmp; tmp=$(mktemp)
  if [ -s "$JS_URLS" ]; then
    # [E2] regexes via ENVIRON: awk -v would process "\." as an escape (gawk turns it into "." = any char)
    url_scope_filter < "$JS_URLS" | HS_JS_RE="$HS_JS_RE" HS_PATH_RE="$HS_PATH_RE" awk '
      { u=$0; sub(/[?#].*$/, "", u); lu=tolower(u); lp=lu; sub(/^[a-z][a-z0-9+.-]*:\/\/[^\/]*/, "", lp)
        if (lu ~ ENVIRON["HS_JS_RE"] || lp ~ ENVIRON["HS_PATH_RE"]) print $0 }
    ' >> "$tmp"
  fi
  if [ -s "$OTHER_URLS" ]; then
    url_scope_filter < "$OTHER_URLS" | HS_EXT_RE="$HS_EXT_RE" HS_PATH_RE="$HS_PATH_RE" awk '
      { u=$0; sub(/[?#].*$/, "", u); lu=tolower(u); lp=lu; sub(/^[a-z][a-z0-9+.-]*:\/\/[^\/]*/, "", lp)   # [R4] path-only for HS_PATH_RE
        if (lu ~ ENVIRON["HS_EXT_RE"] || lp ~ ENVIRON["HS_PATH_RE"]) print $0 }
    ' >> "$tmp"
  fi
  if [ "${#EXTRA_PATTERNS[@]}" -gt 0 ]; then
    local pat
    for pat in "${EXTRA_PATTERNS[@]}"; do
      { [ -s "$JS_URLS" ] && cat "$JS_URLS"; [ -s "$OTHER_URLS" ] && cat "$OTHER_URLS"; } \
        | url_scope_filter | grep -E "$pat" >> "$tmp" 2>/dev/null || true
    done
  fi

  usort < "$tmp" > "$CANDIDATES"
  rm -f "$tmp"

  # [B3] collapse locale variants (/ad-en/x, /ae-ar/x, /ae/x -> one base path per host)
  if [ "$COLLAPSE_LOCALES" -gt 0 ] && [ -s "$CANDIDATES" ]; then
    local collapsed="$CANDIDATES.collapsed" orig_n new_n
    awk -v n="$COLLAPSE_LOCALES" '
      { url=$0; rest=url; sub(/^[A-Za-z][A-Za-z0-9+.-]*:\/\//, "", rest)
        host=rest; sub(/[\/?#].*$/, "", host); path=substr(rest, length(host) + 1)
        seg=path; sub(/^\/+/, "", seg); sub(/[\/?#].*$/, "", seg); seg=tolower(seg)
        key=tolower(host) SUBSEP path
        # [a-z][a-z] instead of {2}: interval expressions are missing from older mawk
        if (seg ~ /^[a-z][a-z](-[a-z][a-z])?$/) { base=path; sub(/^\/[^\/?#]+/, "", base); key=tolower(host) SUBSEP base }
        if (cnt[key] < n) { print url; cnt[key]++ } }' "$CANDIDATES" > "$collapsed"
    orig_n=$(count_lines "$CANDIDATES"); new_n=$(count_lines "$collapsed")
    if [ "$new_n" -lt "$orig_n" ]; then
      mv "$collapsed" "$CANDIDATES"
      warn "collapsed locale variants: $orig_n -> $new_n candidates (kept <=$COLLAPSE_LOCALES per host+base path)"
    else
      rm -f "$collapsed"
    fi
  fi

  log "archive_filter: $(count_lines "$CANDIDATES") high-signal candidate(s)"
  mark_done archive_filter
}

# ---------------------------------------------------------------------
# Phase 6: archive_dead (probe candidates or reuse archive_verified.txt)
# ---------------------------------------------------------------------
# [B2] extension/content-type mismatch. Only meaningful for 2xx: every dead URL answers with an HTML 404 page.
# prints the expected kind and returns 0 when the URL looks like an SPA/HTML fallback for a non-HTML resource.
_ct_mismatch() { # <url> <code> <content-type>
  local url="$1" code="$2" ct="${3,,}" p expected=""
  case "$code" in 2??) ;; *) return 1 ;; esac
  p="${url%%[?#]*}"; p="${p,,}"
  case "$p" in
    *.json)     expected="json" ;;
    *.js|*.mjs) expected="javascript" ;;
    *.xml)      expected="xml" ;;
    *.env)      expected="text/plain" ;;
    *) return 1 ;;
  esac
  { [ -n "$ct" ] && [ "$ct" != "-" ]; } || return 1
  case "$ct" in
    *html*) ;;
    *json*)       [ "$expected" = "json" ] && return 1 ;;
    *javascript*) [ "$expected" = "javascript" ] && return 1 ;;
    *xml*)        [ "$expected" = "xml" ] && return 1 ;;
    *) return 1 ;;
  esac
  printf '%s' "$expected"; return 0
}

# [B1] status histogram. Hints are phrased as what the numbers are CONSISTENT with, not as diagnoses.
_dead_status_report() { # <dead_n> <total_n>
  local dead_n="$1" total_n="$2" c n tot=0 hist=""
  for c in "${!ARCHIVE_STATUS[@]}"; do tot=$((tot + ARCHIVE_STATUS[$c])); done
  for c in $(printf '%s\n' "${!ARCHIVE_STATUS[@]}" | LC_ALL=C sort); do hist="$hist $c=${ARCHIVE_STATUS[$c]}"; done
  if [ "$dead_n" -gt 0 ]; then
    log "archive_dead: $dead_n candidate(s) selected for Wayback fetch (status:${hist:- n/a})"
    return 0
  fi
  [ "$INCLUDE_LIVE" -eq 0 ] && [ "$total_n" -gt 0 ] || return 0
  warn "archive_dead: 0 dead candidates from $total_n candidate(s)"
  if [ "$tot" -eq 0 ]; then warn "  (no per-URL status was recorded in this run)"; return 0; fi
  warn "  status distribution:"
  for c in $(printf '%s\n' "${!ARCHIVE_STATUS[@]}" | LC_ALL=C sort); do warn "    HTTP $c : ${ARCHIVE_STATUS[$c]}"; done
  warn "  hints:"
  local p200 p403
  p200=$(( 100 * ${ARCHIVE_STATUS[200]:-0} / tot )); p403=$(( 100 * ${ARCHIVE_STATUS[403]:-0} / tot ))
  [ "$p200" -ge 80 ] && warn "    ${p200}% answered 200: consistent with a catch-all SPA route, but also with files that really exist"
  [ "$p403" -ge 50 ] && warn "    ${p403}% answered 403: consistent with a WAF/edge block (existence unknown)"
  [ "$ARCHIVE_MISMATCH_N" -gt 0 ] && warn "    $ARCHIVE_MISMATCH_N URL(s) answered 2xx with an HTML content-type for a non-HTML extension (likely fallback pages)"
  warn "    none of this looks removed from the target. --include-live fetches their snapshots anyway"
}

phase_archive_dead() {
  selected archive_dead || return 0
  if [ "$FETCH_ARCHIVE" -ne 1 ] && [ "$ONLY" != "archive_dead" ]; then
    log "[=] skipped: archive_dead (pass --fetch-archive)"
    return 0
  fi
  log "# ---- Phase 6: Archive dead-on-target check ----"
  if [ -n "$FETCH_FROM" ] && [ "$ONLY" != "archive_dead" ]; then
    log "[=] skipped: archive_dead (--fetch-from supplies the archive_fetch input; no traffic to the target)"
    return 0
  fi
  if [ ! -s "$CANDIDATES" ]; then
    warn "skipping archive_dead: $CANDIDATES is empty or missing"
    : > "$DEAD_CANDIDATES"
    return 0
  fi
  if resume_ok archive_dead "$DEAD_CANDIDATES"; then return 0; fi
  ARCHIVE_STATUS=(); ARCHIVE_MISMATCH_N=0

  # Fast path: reuse archive_verified.txt if verify COMPLETED (unless --include-live).
  # [E1] -s alone is not proof of completion (an interrupted verify leaves a partial file); require the marker.
  if [ -s "$VERIFY_STATUS" ] && [ -f "$(_marker verify)" ] && [ "$INCLUDE_LIVE" -eq 0 ]; then
    begin_phase archive_dead
    : > "$DEAD_CANDIDATES"
    local url vcode unprobed=0
    while IFS= read -r url; do
      [ -n "$url" ] || continue
      host_in_scope "$(printf '%s' "$url" | url_to_host)" || continue
      vcode=$(U="$url" awk -F'\t' '$2==ENVIRON["U"] { print $1; exit }' "$VERIFY_STATUS")
      if [ -z "$vcode" ]; then unprobed=$((unprobed + 1)); continue; fi
      ARCHIVE_STATUS["$vcode"]=$(( ${ARCHIVE_STATUS["$vcode"]:-0} + 1 ))
      case "$vcode" in
        404|410|000) printf '%s\t%s\t-\n' "$vcode" "$url" >> "$DEAD_CANDIDATES" ;;
      esac
    done < "$CANDIDATES"
    [ "$unprobed" -gt 0 ] && warn "archive_dead: $unprobed candidate(s) were not probed by verify; not selected (re-run with --force --verify)"
    log "archive_dead: $(count_lines "$DEAD_CANDIDATES") dead candidate(s) (derived from verify results)"
    _dead_status_report "$(count_lines "$DEAD_CANDIDATES")" "$(count_lines "$CANDIDATES")"
    mark_done archive_dead
    return 0
  fi

  if [ "$TARGET_CONFIRMED" -eq 0 ]; then
    if ! confirm_yn "Scope: mode=$SCOPE_MODE root/file=$SCOPE_ROOT exclusions=${#EXCLUDE_PATTERNS[@]}. archive_dead will probe $(count_lines "$CANDIDATES") candidate URL(s) on $TARGET. Proceed? [y/N]"; then
      warn "archive_dead not confirmed; skipping"
      return 0
    fi
    TARGET_CONFIRMED=1
  fi
  require_headers_or_warn
  begin_phase archive_dead
  HEADERS_ALLOWED=1

  : > "$DEAD_CANDIDATES"
  local url host code ctype probe_out expected flag
  local -a H=()
  [ "$NO_HEADERS" -eq 0 ] && H=(${FETCH_H[@]+"${FETCH_H[@]}"})
  while IFS= read -r url; do
    [ -n "$url" ] || continue
    host=$(printf '%s' "$url" | url_to_host)
    host_in_scope "$host" || continue
    # [B2] ONE request yields status AND content-type. "|| true": curl still prints "000<TAB>" on a connect
    # failure, so the old "|| echo 000" produced "000000", which never matched the 000 case.
    probe_out=$(curl -sS -I -o /dev/null -w '%{http_code}\t%{content_type}' --max-time 10 ${H[@]+"${H[@]}"} "$url" </dev/null 2>>"$LOG_FILE" || true)
    [ -n "$probe_out" ] || probe_out=$'000\t'
    case "$probe_out" in *$'\t'*) ;; *) probe_out="${probe_out}"$'\t' ;; esac
    # [C14] WAFs often answer HEAD with 403 but serve GET; retry those with GET as well as 405
    if [ "${probe_out%%$'\t'*}" = "405" ] || [ "${probe_out%%$'\t'*}" = "403" ]; then
      probe_out=$(curl -sS -o /dev/null -w '%{http_code}\t%{content_type}' --max-time 10 ${H[@]+"${H[@]}"} "$url" </dev/null 2>>"$LOG_FILE" || true)
      [ -n "$probe_out" ] || probe_out=$'000\t'
      case "$probe_out" in *$'\t'*) ;; *) probe_out="${probe_out}"$'\t' ;; esac
    fi
    code="${probe_out%%$'\t'*}"; ctype="${probe_out#*$'\t'}"; [ -n "$ctype" ] || ctype="-"
    rate_sleep "$RATE"
    ARCHIVE_STATUS["$code"]=$(( ${ARCHIVE_STATUS["$code"]:-0} + 1 ))     # [B1]
    flag=""
    if expected=$(_ct_mismatch "$url" "$code" "$ctype"); then
      flag=$'\tMISMATCH'; ARCHIVE_MISMATCH_N=$((ARCHIVE_MISMATCH_N + 1))
      warn "content-type mismatch: $url -> $ctype (expected $expected)"
    fi
    if [ "$INCLUDE_LIVE" -eq 1 ]; then
      printf '%s\t%s\t%s%s\n' "$code" "$url" "$ctype" "$flag" >> "$DEAD_CANDIDATES"
    else
      case "$code" in
        404|410|000) printf '%s\t%s\t%s%s\n' "$code" "$url" "$ctype" "$flag" >> "$DEAD_CANDIDATES" ;;
      esac
    fi
  done < "$CANDIDATES"

  _dead_status_report "$(count_lines "$DEAD_CANDIDATES")" "$(count_lines "$CANDIDATES")"
  mark_done archive_dead
}

# ---------------------------------------------------------------------
# [R3] A Wayback outage can answer with an HTML page. Empty body = "no captures"; anything else must parse.
_cdx_json_ok() { [ ! -s "$1" ] || jq -e . "$1" >/dev/null 2>&1; }
_cdx_text_ok() { [ ! -s "$1" ] || head -c 14 "$1" | grep -qE '^[0-9]{14}$'; }

# [C10] Phase 6b: archive_inventory (third-party CDX metadata only; no snapshot bodies)
# ---------------------------------------------------------------------
phase_archive_inventory() {
  selected archive_inventory || return 0
  if [ "$INVENTORY" -ne 1 ] && [ "$ONLY" != "archive_inventory" ]; then
    log "[=] skipped: archive_inventory (pass --inventory)"
    return 0
  fi
  log "# ---- Phase 6b: Archive inventory (CDX metadata only; no snapshot download) ----"
  if [ ! -s "$CANDIDATES" ]; then
    warn "skipping archive_inventory: $CANDIDATES is empty or missing (run archive_filter first)"
    return 0
  fi
  if resume_ok archive_inventory "$INVENTORY_TSV"; then return 0; fi
  begin_phase archive_inventory

  local TAB=$'\t' src="$CANDIDATES" IFAIL="$URL_DIR/.inventory_failed"
  local url enc tmp_json tmp_txt rows total unique first last capped n failed=0 done_list
  done_list=$(mktemp); : > "$IFAIL"
  # resumable per URL: an interrupted run keeps finished rows; --force starts over
  if [ "$FORCE" -ne 1 ] && [ -s "$INVENTORY_TSV" ] && [ -s "$SNAPSHOT_TIMES" ]; then
    tail -n +2 "$INVENTORY_TSV" | cut -f1 > "$done_list"
  else
    printf 'url\ttotal_captures\tunique_snapshots\tfirst_seen\tlast_seen\tcapped\n' > "$INVENTORY_TSV"
    printf 'url\ttimestamp\tdigest\tstatus\tlength\n' > "$SNAPSHOT_TIMES"
  fi
  n=$(count_lines "$src")
  log "archive_inventory: $n URL(s), 2 CDX request(s) each at $INVENTORY_RATE req/s (~$(awk -v n="$n" -v r="$INVENTORY_RATE" 'BEGIN{m=n*2/r/60; if (m<1) printf "<1"; else printf "%d", m+0.5}') min)"

  while IFS= read -r url; do
    [ -n "$url" ] || continue
    if grep -qxF -- "$url" "$done_list" 2>/dev/null; then continue; fi
    enc=$(jq -rn --arg u "$url" '$u|@uri')
    tmp_json=$(mktemp); tmp_txt=$(mktemp); rows=$(mktemp)

    # (1) content versions: collapse=digest is correct HERE (it yields one row per content run)
    # (2) true capture count + true last capture: last N rows (limit=-N); first_seen comes from (1)
    if ! fetch_url --third-party \
           "https://web.archive.org/cdx/search/cdx?url=${enc}&output=json&fl=timestamp,digest,statuscode,length&filter=statuscode:200&collapse=digest&limit=${MAX_CAPTURES_PER_URL}" \
           "$tmp_json" "$INVENTORY_RATE" 60 \
       || ! fetch_url --third-party \
           "https://web.archive.org/cdx/search/cdx?url=${enc}&fl=timestamp&filter=statuscode:200&limit=-${MAX_CAPTURES_PER_URL}" \
           "$tmp_txt" "$INVENTORY_RATE" 60; then
      failed=$((failed + 1)); printf '%s\n' "$url" >> "$IFAIL"
      rm -f "$tmp_json" "$tmp_txt" "$rows"; continue
    fi

    if ! _cdx_json_ok "$tmp_json" || ! _cdx_text_ok "$tmp_txt"; then
      warn "inventory: CDX reply is not valid (Wayback outage/throttle page?): $url"
      failed=$((failed + 1)); printf '%s\n' "$url" >> "$IFAIL"
      rm -f "$tmp_json" "$tmp_txt" "$rows"; continue
    fi
    unique=0; first=""
    if [ -s "$tmp_json" ]; then
      jq -r '.[1:][]? | @tsv' "$tmp_json" 2>/dev/null | while IFS=$'\t' read -r ts dig st len; do
        [ -n "$ts" ] && printf '%s\t%s\t%s\t%s\t%s\n' "$url" "$ts" "$dig" "$st" "$len"
      done > "$rows"
      unique=$(cut -f3 "$rows" | usort | grep -c . || true)       # distinct contents (A,B,A = 2)
      first=$(head -n1 "$rows" | cut -f2)
    fi
    total=$(grep -cE '^[0-9]{14}' "$tmp_txt" 2>/dev/null || true)
    last=$(tail -n1 "$tmp_txt" 2>/dev/null | grep -oE '^[0-9]{14}' || true)
    capped=0
    [ "${total:-0}" -ge "$MAX_CAPTURES_PER_URL" ] && capped=1
    [ "$(count_lines "$rows")" -ge "$MAX_CAPTURES_PER_URL" ] && capped=1

    cat "$rows" >> "$SNAPSHOT_TIMES"
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$url" "${total:-0}" "${unique:-0}" "${first:--}" "${last:--}" "$capped" >> "$INVENTORY_TSV"
    rm -f "$tmp_json" "$tmp_txt" "$rows"
  done < "$src"
  rm -f "$done_list"

  log "archive_inventory: $(($(count_lines "$INVENTORY_TSV") - 1)) URL(s) -> $INVENTORY_TSV"
  log "archive_inventory: timeline -> $SNAPSHOT_TIMES"
  if [ "$failed" -gt 0 ]; then
    warn "archive_inventory: $failed URL(s) failed after retries -> $IFAIL ; phase NOT marked done; re-run to retry only those"
    return 0
  fi
  mark_done archive_inventory
}

# ---------------------------------------------------------------------
# Phase 7: archive_fetch (third-party Wayback CDX + raw id_ snapshots)
# ---------------------------------------------------------------------
# [B4] --fetch-from: accept "url" or "code<TAB>url[<TAB>...]" lines, drop comments/blanks/duplicates, and
# scope-filter (archive_fetch only talks to the archive, but a stray out-of-scope URL would still pollute the manifest).
_normalize_fetch_input() { # <in> <out>
  local in="$1" out="$2" t u n_in n_out
  t=$(mktemp); u=$(mktemp)
  tr -d '\r' < "$in" | awk '
    { sub(/^[ \t]+/, ""); sub(/[ \t]+$/, ""); if ($0 == "" || $0 ~ /^#/) next
      n = split($0, a, "\t"); line = (n >= 2 && a[2] != "") ? a[1] "\t" a[2] : "custom\t" a[1]
      if (!seen[line]++) print line }' > "$t"
  cut -f2 "$t" | _scope_filter_fast | LC_ALL=C sort -u > "$u"
  awk -F'\t' -v okf="$u" 'BEGIN { while ((getline l < okf) > 0) ok[l] = 1 } ($2 in ok)' "$t" > "$out"
  n_in=$(count_lines "$t"); n_out=$(count_lines "$out")
  [ "$n_out" -lt "$n_in" ] && warn "--fetch-from: dropped $((n_in - n_out)) out-of-scope line(s)"
  rm -f "$t" "$u"
}

phase_archive_fetch() {
  selected archive_fetch || return 0
  # --fetch-from is itself a request to fetch: it enables this phase (and only this one)
  if [ "$FETCH_ARCHIVE" -ne 1 ] && [ -z "$FETCH_FROM" ] && [ "$ONLY" != "archive_fetch" ]; then
    log "[=] skipped: archive_fetch (pass --fetch-archive or --fetch-from)"
    return 0
  fi
  log "# ---- Phase 7: Archive fetch (Wayback CDX + raw snapshots; third-party only) ----"
  local fetch_input="$DEAD_CANDIDATES"
  if [ -n "$FETCH_FROM" ]; then
    if [ ! -s "$FETCH_FROM" ]; then
      warn "skipping archive_fetch: --fetch-from $FETCH_FROM is empty or missing"
      return 0
    fi
    fetch_input="$URL_DIR/archive_fetch_input.tsv"
    _normalize_fetch_input "$FETCH_FROM" "$fetch_input"
    log "archive_fetch: using --fetch-from $FETCH_FROM ($(count_lines "$fetch_input") in-scope URL(s))"
  fi
  if [ ! -s "$fetch_input" ]; then
    warn "skipping archive_fetch: $fetch_input is empty or missing"
    return 0
  fi
  # a custom input must not be skipped because a DIFFERENT input finished earlier (per-URL .cdx_checked still dedupes)
  if [ -z "$FETCH_FROM" ] && resume_ok archive_fetch "$MANIFEST"; then return 0; fi
  begin_phase archive_fetch
  mkdir -p "$ARCHIVE_FILES_DIR"

  [ -f "$MANIFEST" ] || : > "$MANIFEST"
  local TAB=$'\t' live_code url h ext enc cdx_url cdx_tmp ts_list ts wb_url out_file saved=0
  local mode order fetch_n seen_ts url_failed ckey
  cdx_tmp=$(mktemp)
  local CHECKED="$ARCHIVE_FILES_DIR/.cdx_checked" FAILED="$ARCHIVE_FILES_DIR/.fetch_failed" failed=0 empty=0
  [ "$FORCE" -eq 1 ] && : > "$CHECKED"
  [ -f "$CHECKED" ] || : > "$CHECKED"
  : > "$FAILED"

  local -a snap_modes=()
  case "$SNAPSHOT_MODE" in
    oldest) snap_modes=(oldest) ;;
    latest) snap_modes=(latest) ;;
    *)      snap_modes=(oldest latest) ;;
  esac
  ckey="${SNAPSHOT_MODE}:${VERSIONS}"      # [C9] checkpoint key includes the mode
  log "archive_fetch: snapshot-mode=$SNAPSHOT_MODE versions=$VERSIONS wb-rate=$WB_RATE"

  while IFS=$'\t' read -r live_code url _rest; do      # _rest absorbs the content-type / MISMATCH columns
    [ -n "$url" ] || continue
    if grep -qxF -- "${ckey}${TAB}${url}" "$CHECKED" 2>/dev/null; then continue; fi   # all CDX/snapshot work done
    h=$(hash12 "$url")
    ext=$(url_ext "$url")
    enc=$(jq -rn --arg u "$url" '$u|@uri')
    url_failed=0
    seen_ts=" "

    for mode in "${snap_modes[@]}"; do
      # [C2] No CDX digest-collapsing here: it only merges ADJACENT identical rows, and with limit=-N it
      # returned the first capture of the newest content run rather than the newest capture.
      # oldest = ascending, latest = sort=reverse. For --versions >1 we over-fetch rows and
      # de-duplicate by digest client-side, so "N versions" still means N distinct contents.
      if [ "$mode" = "oldest" ]; then order=""; else order="&sort=reverse"; fi
      fetch_n="$VERSIONS"; [ "$VERSIONS" -gt 1 ] && fetch_n=$((VERSIONS * 20))
      cdx_url="https://web.archive.org/cdx/search/cdx?url=${enc}&output=json&fl=timestamp,digest&filter=statuscode:200${order}&limit=${fetch_n}"

      # [C3] 60s: filtered CDX queries on big hosts routinely exceed 20s
      if ! fetch_url --third-party "$cdx_url" "$cdx_tmp" "$WB_RATE" 60; then
        failed=$((failed + 1)); url_failed=1; printf 'cdx\t%s\t%s\n' "$mode" "$url" >> "$FAILED"
        continue
      fi
      if ! _cdx_json_ok "$cdx_tmp"; then
        warn "CDX reply is not JSON (Wayback outage/throttle page?): $url"
        failed=$((failed + 1)); url_failed=1; printf 'cdx-bad-reply\t%s\t%s\n' "$mode" "$url" >> "$FAILED"
        continue
      fi
      ts_list=$(jq -r '.[1:][]? | @tsv' "$cdx_tmp" 2>/dev/null | awk -F'\t' '!seen[$2]++ { print $1 }' | head -n "$VERSIONS" || true)
      [ -n "$ts_list" ] || continue       # lookup worked, no 200 captures for this end of the timeline

      while IFS= read -r ts; do
        [ -n "$ts" ] || continue
        case "$seen_ts" in *" $ts "*) continue ;; esac     # oldest == latest capture: fetch once
        seen_ts="${seen_ts}${ts} "
        if [ "$VERSIONS" -gt 1 ]; then
          out_file="$ARCHIVE_FILES_DIR/${h}_${mode}_${ts}.${ext}"
        else
          out_file="$ARCHIVE_FILES_DIR/${h}_${mode}.${ext}"
        fi
        if [ -s "$out_file" ] && [ "$FORCE" -ne 1 ]; then
          if ! grep -qF "${h}${TAB}${live_code}${TAB}${ts}${TAB}${url}" "$MANIFEST" 2>/dev/null; then
            printf '%s\t%s\t%s\t%s\t%s\n' "$h" "$live_code" "$ts" "$url" "$mode" >> "$MANIFEST"
          fi
          saved=$((saved + 1))
          continue
        fi

        wb_url="https://web.archive.org/web/${ts}id_/${url}"
        if fetch_url --third-party "$wb_url" "$out_file" "$WB_RATE" 30; then
          if [ ! -s "$out_file" ]; then
            rm -f "$out_file"
            empty=$((empty + 1)); warn "empty snapshot dropped: $url ($ts)"
            continue
          fi
          # Enforce 5MB cap (matches 05-har-js-endpoint-recon.sh)
          if [ "$(wc -c < "$out_file" 2>/dev/null || echo 0)" -gt 5242880 ]; then
            warn "snapshot over 5MB cap, truncating: $url ($ts)"
            head -c 5242880 "$out_file" > "${out_file}.cap" && mv "${out_file}.cap" "$out_file"
          fi
          if ! grep -qF "${h}${TAB}${live_code}${TAB}${ts}${TAB}${url}" "$MANIFEST" 2>/dev/null; then
            printf '%s\t%s\t%s\t%s\t%s\n' "$h" "$live_code" "$ts" "$url" "$mode" >> "$MANIFEST"
          fi
          saved=$((saved + 1))
        else
          rm -f "$out_file"
          url_failed=1; failed=$((failed + 1)); printf 'snapshot\t%s\t%s\t%s\n' "$mode" "$ts" "$url" >> "$FAILED"
        fi
      done <<< "$ts_list"
    done
    if [ "$url_failed" -eq 0 ]; then printf '%s\t%s\n' "$ckey" "$url" >> "$CHECKED"; fi
  done < "$fetch_input"

  rm -f "$cdx_tmp"
  log "archive_fetch: $saved snapshot(s) saved in $ARCHIVE_FILES_DIR (empty dropped: $empty, failed: $failed)"
  if [ "$failed" -gt 0 ]; then
    warn "archive_fetch: $failed request(s) failed after retries -> $FAILED ; phase NOT marked done. Re-run the same command to retry only those (finished URLs are skipped)."
    return 0
  fi
  mark_done archive_fetch
}

# ---------------------------------------------------------------------
# Phase 8: archive_cloud (zero network -- scans all_raw.txt + downloaded files)
# ---------------------------------------------------------------------
phase_archive_cloud() {
  selected archive_cloud || return 0
  if [ "$FETCH_ARCHIVE" -ne 1 ] && [ "$CLOUD_ARCHIVE" -ne 1 ] && [ "$ONLY" != "archive_cloud" ]; then
    log "[=] skipped: archive_cloud (pass --fetch-archive or --cloud-archive)"
    return 0
  fi
  log "# ---- Phase 8: Archive cloud-hosting extraction (zero network) ----"
  if resume_ok archive_cloud "$CLOUD_REFS"; then return 0; fi
  begin_phase archive_cloud
  mkdir -p "$ARCHIVE_FILES_DIR"

  local tmp m f src_label
  tmp=$(mktemp)

  # [R5] columns 1-4 unchanged; +5 line number inside the scanned file, +6 name_matches_target.
  # Shared multi-tenant hosts (pages.dev, github.io, ...) prove nothing about the target unless the name does.
  local tlabel; tlabel=$(printf '%s' "$TARGET" | awk -F. '{ l = (NF >= 2 ? $(NF-1) : $1); print tolower(l) }')
  [ "${#tlabel}" -ge 3 ] || tlabel=""
  _scan_cloud_file() {
    local file="$1" label="$2"
    [ -s "$file" ] || return 0
    _cloud_emit() { # <kind> <subkind> <ere>   (NOT "_emit": reconlib uses that name for log())
      grep -nEioa -- "$3" "$file" 2>/dev/null | awk -v k="$1" -v s="$2" -v lab="$label" -v tl="$tlabel" '
        { ln = $0; sub(/:.*/, "", ln); m = substr($0, length(ln) + 2)
          if (m == "" || (m in seen)) next; seen[m] = 1
          printf "%s\t%s\t%s\t%s\t%s\t%s\n", k, s, m, lab, ln, ((tl != "" && index(tolower(m), tl)) ? "yes" : "no") }' >> "$tmp"
    }
    _cloud_emit storage provider_url "[a-z0-9_.-]*${CLOUD_STOR_RE}"
    _cloud_emit paas_cdn host "$CLOUD_PAAS_RE"
    _cloud_emit config_hint key_value "$CLOUD_KEY_RE"
  }

  [ -s "$ALL_RAW" ] && _scan_cloud_file "$ALL_RAW" "urls/all_raw.txt"
  if [ -d "$ARCHIVE_FILES_DIR" ]; then
    for f in "$ARCHIVE_FILES_DIR"/*; do
      [ -f "$f" ] || continue
      case "$f" in "$MANIFEST"|"$CLOUD_REFS") continue ;; esac
      src_label="archive_files/$(basename "$f")"
      if [ -s "$MANIFEST" ]; then
        local h_base; h_base=$(basename "$f"); h_base="${h_base%%.*}"; h_base="${h_base%%_*}"
        local mapped; mapped=$(awk -F'\t' -v k="$h_base" '$1==k{print $4; exit}' "$MANIFEST" 2>/dev/null || true)
        [ -n "$mapped" ] && src_label="$mapped"
      fi
      # [C4] Wayback id_ returns the origin's raw bytes; a gzip body must be decompressed to be greppable
      local scan_f="$f" dec=""
      if [ "$(head -c 2 "$f" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = "1f8b" ]; then
        dec=$(mktemp)
        if gzip -dc "$f" > "$dec" 2>/dev/null && [ -s "$dec" ]; then scan_f="$dec"; else rm -f "$dec"; dec=""; fi
      fi
      _scan_cloud_file "$scan_f" "$src_label"
      [ -n "$dec" ] && rm -f "$dec"
    done
  fi

  usort < "$tmp" > "$CLOUD_REFS"
  rm -f "$tmp"
  log "archive_cloud: $(count_lines "$CLOUD_REFS") unique cloud reference(s) -> $CLOUD_REFS"
  mark_done archive_cloud
}

# ---------------------------------------------------------------------
# [C16] gf triage (zero network): URL-parameter classification of archive_scoped.txt
# ---------------------------------------------------------------------
run_gf_patterns() {
  local src="$1"
  { [ "$GF_ENABLE" -eq 1 ] || [ "${ONLY:-}" = "gf" ]; } && selected gf || return 0
  if ! have gf; then
    warn "gf not installed; skipping (go install github.com/tomnomnom/gf@latest)"
    return 0
  fi
  if ! ls "$HOME"/.gf/*.json >/dev/null 2>&1; then
    warn "no gf patterns in ~/.gf; clone 1ndianl33t/Gf-Patterns or geeknik/Gf-Patterns first"
    return 0
  fi
  [ -s "$src" ] || { warn "gf: source URL list empty"; return 0; }

  mkdir -p "$GF_DIR"
  local pat out n total=0 avail
  avail=$(gf -list 2>/dev/null)
  for pat in "${GF_PATTERNS[@]}"; do
    if ! printf '%s\n' "$avail" | grep -qxF -- "$pat"; then
      warn "gf pattern '$pat' not found; skipping"
      continue
    fi
    out="$GF_DIR/${pat}.txt"
    # gf exits non-zero when nothing matches; that is a normal empty result, not a failure
    { gf "$pat" < "$src" 2>>"$LOG_FILE" || true; } | usort > "$out"
    n=$(count_lines "$out")
    total=$((total + n))
    log "gf $pat: $n URL(s) -> $out"
    if [ "$(count_lines "$src")" -ge 20 ] && [ $((n * 100 / $(count_lines "$src"))) -ge 90 ]; then
      warn "gf $pat matched >=90% of all URLs: ~/.gf/$pat.json almost certainly contains an over-broad/empty regex (output is not triage). Diagnose: jq -r '.patterns[]?,.pattern?' ~/.gf/$pat.json | while IFS= read -r p; do printf '%s %s\n' \"\$(grep -ciE -- \"\$p\" $src)\" \"\$p\"; done | sort -rn | head"
    fi
  done
  log "gf: $total categorized URL(s) across ${#GF_PATTERNS[@]} pattern(s)"
}

# ---------------------------------------------------------------------
# Phase 9: summary
# ---------------------------------------------------------------------
phase_summary() {
  selected summary || return 0
  log "# ---- Phase 9: Summary ----"      # [C18] was mislabelled "Phase 5"
  mkdir -p "$SUM_DIR"
  {
    printf '%-18s%s\n' "Target:"        "$TARGET"
    printf '%-18s%s\n' "Scope mode:"    "$SCOPE_MODE"
    printf '%-18s%s\n' "Raw URLs:"      "$(count_lines "$ALL_RAW")"
    printf '%-18s%s\n' "Scoped URLs:"   "$(count_lines "$SCOPED")"
    printf '%-18s%s\n' "Discarded:"     "$(count_lines "$DISCARDED")"
    printf '%-18s%s\n' "JS URLs:"       "$(count_lines "$JS_URLS")"
    printf '%-18s%s\n' "Other URLs:"    "$(count_lines "$OTHER_URLS")"
    # [C19] summary reflects inventory + gf output
    [ -s "$CONFIG_URLS" ] && printf '%-18s%s\n' "Config-type URLs:" "$(count_lines "$CONFIG_URLS") (subset of other)"
    [ -s "$NOISE_URLS" ]  && printf '%-18s%s\n' "Static noise:"    "$(count_lines "$NOISE_URLS") (kept out of scoped)"
    if [ "$VERIFY" -eq 1 ]; then
      printf '%-18s%s\n' "Verified alive:" "$(count_lines "$VERIFIED")"
    else
      printf '%-18s%s\n' "Verified:"    "skipped (--verify not passed)"
    fi
    if [ "$FETCH_ARCHIVE" -eq 1 ] || [ -s "$CANDIDATES" ] || [ -s "$MANIFEST" ]; then
      printf '%-18s%s\n' "HS candidates:"  "$(count_lines "$CANDIDATES")"
      printf '%-18s%s\n' "Dead/selected:"  "$(count_lines "$DEAD_CANDIDATES")"
      printf '%-18s%s\n' "Snapshots:"      "$(count_lines "$MANIFEST")"
    fi
    if [ -s "$INVENTORY_TSV" ] && [ "$(count_lines "$INVENTORY_TSV")" -gt 1 ]; then
      printf '%-18s%s\n' "Inventoried:" "$(awk -F'\t' 'NR>1 { n++; t+=$2; u+=$3; if ($6==1) c++ } END { printf "%d URL(s), %d captures, %d unique snapshots%s", n, t, u, (c ? sprintf(" (%d capped)", c) : "") }' "$INVENTORY_TSV")"
    fi
    if [ "$GF_ENABLE" -eq 1 ] && [ -d "$GF_DIR" ] && [ -n "$(ls -A "$GF_DIR" 2>/dev/null)" ]; then
      local g
      for g in "$GF_DIR"/*.txt; do
        [ -s "$g" ] && printf '%-18s%s\n' "gf $(basename "$g" .txt):" "$(count_lines "$g")"
      done
    fi
    if [ "$FETCH_ARCHIVE" -eq 1 ] || [ "$CLOUD_ARCHIVE" -eq 1 ] || [ -s "$CLOUD_REFS" ]; then
      printf '%-18s%s\n' "Cloud refs:"     "$(count_lines "$CLOUD_REFS")"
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
  run_gf_patterns "$SCOPED"
  phase_verify
  phase_archive_filter
  phase_archive_dead
  phase_archive_inventory
  phase_archive_fetch
  phase_archive_cloud
  local ONLY_SAVE="$ONLY"; ONLY=""
  phase_summary
  ONLY="$ONLY_SAVE"

  [ "$HARD_FAIL" -eq 1 ] && exit 1
  exit 0
}

main "$@"
exit 0