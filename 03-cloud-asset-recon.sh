#!/usr/bin/env bash
# =====================================================================
# Authorized bug bounty testing only.
# =====================================================================
#
# 03-cloud-asset-recon.sh - find cloud-hosted assets via reused DNS data,
# fresh CNAME lookups, bucket-name permutation, and crawl-body grepping;
# list filenames of exposed buckets WITHOUT ever downloading contents.
# Group B, always opt-in.  Script id: 03.  Confirms scope: yes (before
# katana_cloud); bucket_perm has its own y/N (E3).
#
# Phases: amass_cloud -> dnsx_cloud -> bucket_perm -> katana_cloud -> summary
#
# CONTENT RULE (absolute): never download or read file contents; filenames
# only. Every listable result MUST be confirmed to belong to the target by
# hand before it is treated as in scope.
# =====================================================================

set -uo pipefail

VERSION="1.1.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./reconlib.sh
. "$SCRIPT_DIR/reconlib.sh"

SCRIPT_ID="03"

RATE=2
OUT_DIR=""
FROM_DIR=""
EXACT_SCOPE_FILE=""
SCOPE_ROOT_ARG=""
declare -a KEYWORDS=()
KEYWORDS_FILE=""

PHASES=(amass_cloud dnsx_cloud bucket_perm katana_cloud summary)

# provider "referenced" hostname patterns (grep ERE)
PROV_RE='(\.s3\.amazonaws\.com|\.s3-[a-z0-9-]+\.amazonaws\.com|\.blob\.core\.windows\.net|\.storage\.googleapis\.com|storage\.googleapis\.com/|\.digitaloceanspaces\.com|\.backblazeb2\.com|\.wasabisys\.com|\.firebaseio\.com|firebasestorage\.googleapis\.com|\.firebasestorage\.app|\.r2\.dev|\.r2\.cloudflarestorage\.com)'

AFFIXES=(dev prod staging stage test qa uat backup backups assets static media files data logs public private internal cdn uploads images img docs web www app api admin config db archive old temp tmp s3 bucket storage store content dist build release)
SEPS=('' '-' '_' '.')

FLAG_RE='credential|\.env|\.sql|backup|\.pem|\.key|id_rsa|\.kdbx|secret|\.bak|\.p12|\.pfx'

HARD_FAIL=0

usage() {
  cat <<'EOF'
Usage: 03-cloud-asset-recon.sh [options]   (needs --from and/or -k/--keywords-file)

  Authorized bug bounty testing only. Lists cloud bucket FILENAMES only;
  never downloads contents. 03 never derives keywords itself.

Options:
  -o <dir>              target root (standalone default ./recon_target/cloud-<kw>)
  --from <asset_dir>    an existing target root (reads amass_raw.txt / unique.txt /
                        alive_urls.txt). Missing/non-dir -> exit 2.
  -k <keyword>          permutation keyword (repeatable)
  --keywords-file <f>   one keyword per line
  --scope-root <domain> regex scope root (for katana_cloud) when no scope_exact.txt
  --exact-scope <file>  exact scope list
  -x <pattern>          exclude host/bucket-name (repeatable)
  -H / -H1 / -HBB / --no-headers   (katana_cloud only; never sent to cloud providers)
  --rate <N>            base req/sec (default 2); effective rate = floor(N * provider coefficient), min 1; S3/GCS/Azure 1.0x, DO/Wasabi/Firebase 0.5x (exact rates in startup log)
  --force / --only <phase> / --dry-run / --yes / -q / -h
EOF
}

parse_args() {
  local a
  while [ $# -gt 0 ]; do
    a="$1"
    case "$a" in
      -o) [ $# -ge 2 ] || { echo "-o requires a dir" >&2; exit 2; }; OUT_DIR="$2"; shift 2 ;;
      --from) [ $# -ge 2 ] || { echo "--from requires a dir" >&2; exit 2; }; FROM_DIR="$2"; shift 2 ;;
      -k) [ $# -ge 2 ] || { echo "-k requires a keyword" >&2; exit 2; }; KEYWORDS+=("$2"); shift 2 ;;
      --keywords-file) [ $# -ge 2 ] || { echo "--keywords-file requires a file" >&2; exit 2; }; KEYWORDS_FILE="$2"; shift 2 ;;
      --scope-root) [ $# -ge 2 ] || { echo "--scope-root requires a domain" >&2; exit 2; }; SCOPE_ROOT_ARG="$2"; shift 2 ;;
      --exact-scope) [ $# -ge 2 ] || { echo "--exact-scope requires a file" >&2; exit 2; }; EXACT_SCOPE_FILE="$2"; shift 2 ;;
      -x|--exclude) [ $# -ge 2 ] || { echo "$a requires an argument" >&2; exit 2; }; EXCLUDE_PATTERNS+=("$2"); shift 2 ;;
      -H) [ $# -ge 2 ] || { echo "-H requires a value" >&2; exit 2; }; add_raw_header "$2" || exit 2; shift 2 ;;
      -H1) [ $# -ge 2 ] || { echo "-H1 requires a username" >&2; exit 2; }; add_h1_header "$2" || exit 2; shift 2 ;;
      -HBB) [ $# -ge 2 ] || { echo "-HBB requires a username" >&2; exit 2; }; add_hbb_header "$2" || exit 2; shift 2 ;;
      --no-headers) NO_HEADERS=1; shift ;;
      --rate) [ $# -ge 2 ] || { echo "--rate requires a number" >&2; exit 2; }; RATE="$2"; shift 2 ;;
      --force) FORCE=1; shift ;;
      --only) [ $# -ge 2 ] || { echo "--only requires a phase" >&2; exit 2; }; ONLY="$2"; shift 2 ;;
      --dry-run) DRY_RUN=1; shift ;;
      --yes) YES=1; shift ;;
      -q) QUIET=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) echo "unexpected argument: $a" >&2; usage >&2; exit 2 ;;
    esac
  done

  # --from validation (§5.0.7): first action if given
  if [ -n "$FROM_DIR" ] && [ ! -d "$FROM_DIR" ]; then die 2 "--from is not a directory: $FROM_DIR"; fi

  # load keyword file
  if [ -n "$KEYWORDS_FILE" ] && [ -r "$KEYWORDS_FILE" ]; then
    local kw
    while IFS= read -r kw || [ -n "$kw" ]; do
      kw=$(printf '%s' "$kw" | tr -d '\r' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
      case "$kw" in ''|'#'*) continue ;; esac
      KEYWORDS+=("$kw")
    done < "$KEYWORDS_FILE"
  fi

  if [ -z "$FROM_DIR" ] && [ "${#KEYWORDS[@]}" -eq 0 ]; then
    die 2 "need --from and/or -k/--keywords-file (03 never derives keywords)"
  fi
  if [ -n "$ONLY" ]; then
    case "$ONLY" in amass_cloud|dnsx_cloud|bucket_perm|katana_cloud|summary) ;;
      *) echo "invalid --only phase '$ONLY'" >&2; exit 2 ;; esac
  fi
}

set_paths() {
  if [ -z "$OUT_DIR" ]; then
    if [ -n "$FROM_DIR" ]; then OUT_DIR="$FROM_DIR"
    else
      local kwslug; kwslug=$(printf '%s' "$(IFS=-; echo "${KEYWORDS[*]}")" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9-]/-/g')
      OUT_DIR="./recon_target/cloud-${kwslug}"
    fi
  fi
  case "$OUT_DIR" in /*) ;; *) OUT_DIR="$PWD/${OUT_DIR#./}" ;; esac
  OUT_DIR="${OUT_DIR%/}"
  ROOT="$OUT_DIR"
  CLOUD_DIR="$ROOT/cloud"
  LOG_DIR="$ROOT/logs"
  SUM_DIR="$ROOT/summaries"
  FOUND="$CLOUD_DIR/cloud_assets_found.txt"
  PROBE_ALL="$CLOUD_DIR/bucket_probe_all.tsv"
  SUMMARY="$SUM_DIR/03.summary.txt"
  AMASS_RAW="${FROM_DIR:+$FROM_DIR}/subdomains/raw/amass_raw.txt"
  UNIQUE_IN="${FROM_DIR:+$FROM_DIR}/subdomains/unique.txt"
  ALIVE_IN="${FROM_DIR:+$FROM_DIR}/subdomains/alive_urls.txt"
}

have_from_data() { [ -s "$AMASS_RAW" ] || [ -s "$ALIVE_IN" ]; }

# record to found + probe_all
add_found() { printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "-" >> "$FOUND"; }
add_probe() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$PROBE_ALL"; }

# ---------------------------------------------------------------------
# amass_cloud: grep amass_raw.txt for provider patterns -> referenced
# ---------------------------------------------------------------------
phase_amass_cloud() {
  selected amass_cloud || return 0
  log "# ---- Phase: amass_cloud ----"
  if [ ! -s "$AMASS_RAW" ]; then warn "amass_cloud skipped (no $AMASS_RAW; standalone-safe)"; return 0; fi
  if resume_ok amass_cloud "$FOUND"; then return 0; fi
  begin_phase amass_cloud
  local h n=0
  grep -Eio "[a-z0-9_.-]*${PROV_RE}" "$AMASS_RAW" 2>/dev/null | usort | while IFS= read -r h; do
    [ -n "$h" ] || continue
    add_found "referenced" "$h" "referenced" "-";
  done
  n=$(grep -Eic "$PROV_RE" "$AMASS_RAW" 2>/dev/null || echo 0)
  log "amass_cloud: $n provider references in amass_raw.txt"
  mark_done amass_cloud
}

# ---------------------------------------------------------------------
# dnsx_cloud: CNAME resolution of unique.txt (authoritative CNAME source)
# ---------------------------------------------------------------------
phase_dnsx_cloud() {
  selected dnsx_cloud || return 0
  log "# ---- Phase: dnsx_cloud ----"
  if [ ! -s "$UNIQUE_IN" ]; then warn "dnsx_cloud skipped (no $UNIQUE_IN; standalone-safe)"; return 0; fi
  if ! have dnsx; then warn "dnsx_cloud skipped: dnsx not installed"; return 0; fi
  if resume_ok dnsx_cloud "$FOUND"; then return 0; fi
  begin_phase dnsx_cloud
  local line host cname n=0
  dnsx -l "$UNIQUE_IN" -cname -resp -rl "$RATE" -silent 2>>"$LOG_FILE" | while IFS= read -r line; do
    cname=$(printf '%s' "$line" | grep -Eio "[a-z0-9_.-]*${PROV_RE}" | head -1)
    [ -n "$cname" ] || continue
    host=$(printf '%s' "$line" | awk '{print $1}')
    add_found "referenced" "$host -> $cname" "referenced" "-"
  done
  log "dnsx_cloud done"
  mark_done dnsx_cloud
}

# ---------------------------------------------------------------------
# bucket_perm (E3)
# ---------------------------------------------------------------------
gen_candidates() { # -> stdout unique candidate base names
  local K A S
  for K in "${KEYWORDS[@]}"; do
    K=$(printf '%s' "$K" | tr '[:upper:]' '[:lower:]')
    printf '%s\n' "$K"
    for A in "${AFFIXES[@]}"; do
      for S in "${SEPS[@]}"; do
        printf '%s%s%s\n' "$K" "$S" "$A"
        printf '%s%s%s\n' "$A" "$S" "$K"
      done
    done
  done | usort
}

s3_valid()   { printf '%s' "$1" | grep -Eq '^[a-z0-9.-]{3,63}$'; }
azure_name() { printf '%s' "$1" | sed 's/[._-]//g' ; }            # separators removed
azure_valid(){ printf '%s' "$(azure_name "$1")" | grep -Eq '^[a-z0-9]{3,24}$'; }

# extract filenames (<Key> or <Name>) from a listing body, flag sensitive
extract_flagged() { # <body_file> -> comma list of flagged filenames
  grep -oE '<(Key|Name)>[^<]+</(Key|Name)>' "$1" 2>/dev/null | sed -E 's#</?(Key|Name)>##g' \
    | grep -Ei "$FLAG_RE" | head -50 | paste -sd, - 2>/dev/null
}

# ---------------------------------------------------------------------
# bucket_perm (E3) -- PARALLEL per-provider rewrite
#
# Research basis (live-run Section 3 + documented rate limits, see chat
# deliverable #1 for citations):
#   S3:      >=5,500 GET/HEAD req/s per partitioned prefix (AWS docs)  -> 1.0x
#   GCS:     buckets initially support ~5,000 object reads/s (GCS docs) -> 1.0x
#   Azure:   default 20,000 req/s per storage account (MS docs); the
#            real fix here is ACCOUNT-LEVEL DEDUP (36->9 probes for this
#            run), not a lower rate                                    -> 1.0x
#   DO:      DO's own best-practice guidance names ~150 req/s as the
#            point where sustained traffic needs a support ticket; we
#            probe many DIFFERENT unrelated buckets, so we stay well
#            under that -> 0.5x (conservative, undocumented exact ceiling
#            for anonymous cross-bucket enumeration specifically)
#   Wasabi:  NOT DOCUMENTED for the S3-compatible data-plane anonymous
#            GET. Wasabi's own FAQ says it does not publish req/s limits
#            and enforces a qualitative policy for "standard commercial
#            workloads" -- anonymous bucket-name guessing isn't that,
#            so -> 0.5x conservative estimate, undocumented.
#   Firebase: NOT DOCUMENTED at all for the v0/b/.../o list endpoint
#            pre-auth. Rides on GCS infra -> 0.5x conservative estimate,
#            undocumented.
#   B2:      disabled entirely, see comment at the (removed) B2 loop
#            below -- 1725/1725 false positives in the live run because
#            the API rejects ALL anonymous requests regardless of
#            bucket existence; no rate would fix this.
# ---------------------------------------------------------------------

# extract the first <Code>...</Code> from an XML error body, or "-"
extract_xml_code() {
  local c
  c=$(grep -oE '<Code>[^<]+</Code>' "$1" 2>/dev/null | head -1 | sed -E 's#</?Code>##g')
  [ -n "$c" ] && printf '%s' "$c" || printf '%s' "-"
}

# base * (num/den) as an integer, floor, minimum 1
_prov_rate() {
  local base="$1" num="$2" den="$3" r
  r=$(( (base * num) / den ))
  [ "$r" -ge 1 ] || r=1
  printf '%s' "$r"
}

# probe_bucket <provider> <bucket_label> <url> <outdir> <rate>
#   writes to <outdir>/probe_all.tsv always, and to <outdir>/found.txt
#   for listable / exists-not-listable / exists-private-409 only.
#   5 columns: provider  url  status  flagged  xml_error_code
probe_bucket() {
  local prov="$1" bucket="$2" url="$3" outdir="$4" rate="$5"
  local body code xmlcode status flagged
  body=$(mktemp)
  code=$(curl -sS -o "$body" -w '%{http_code}' --max-time 10 "$url" 2>>"${outdir}/error.log" || echo "000")

  if [ "$code" = "200" ] && grep -q 'ListBucketResult\|EnumerationResults' "$body" 2>/dev/null; then
    flagged=$(extract_flagged "$body"); [ -n "$flagged" ] || flagged="-"
    status="listable"
    printf '%s\t%s\t%s\t%s\t%s\n' "$prov" "$url" "$status" "$flagged" "-" >> "${outdir}/found.txt"
    printf '%s\t%s\t%s\t%s\t%s\n' "$prov" "$url" "$status" "$flagged" "-" >> "${outdir}/probe_all.tsv"
    log "  LISTABLE: $prov $bucket (confirm it belongs to the target before treating as in scope)"
  else
    xmlcode=$(extract_xml_code "$body")
    case "$code" in
      403)
        case "$xmlcode" in
          NoSuchBucket) status="not-found" ;;
          AccessDenied) status="exists-not-listable" ;;
          UserProjectAccountProblem) status="orphaned-billing-dead" ;;
          InvalidBucketName|InvalidArgument) status="not-found" ;;
          *) status="unverified-403" ;;
        esac ;;
      409)
        case "$xmlcode" in
          PublicAccessNotPermitted) status="exists-private-409" ;;
          -) status="error:409:unknown" ;;
          *) status="error:409:${xmlcode}" ;;
        esac ;;
      404) status="not-found" ;;
      000) status="error:timeout" ;;
      *)   status="error:${code}" ;;
    esac
    printf '%s\t%s\t%s\t%s\t%s\n' "$prov" "$url" "$status" "-" "$xmlcode" >> "${outdir}/probe_all.tsv"
    case "$status" in
      exists-not-listable|exists-private-409)
        printf '%s\t%s\t%s\t%s\t%s\n' "$prov" "$url" "$status" "-" "$xmlcode" >> "${outdir}/found.txt" ;;
    esac
  fi
  rm -f "$body"
  rate_sleep "$rate"
}

_bp_outdir_init() { # <outdir>
  mkdir -p "$1"
  : > "$1/found.txt"; : > "$1/probe_all.tsv"; : > "$1/error.log"
}

worker_s3() { # <cands_file> <outdir> <rate>
  local cands="$1" outdir="$2" rate="$3" c
  _bp_outdir_init "$outdir"
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    s3_valid "$c" || continue
    probe_bucket S3 "$c" "https://${c}.s3.amazonaws.com/" "$outdir" "$rate"
  done < "$cands"
  mark_done "bucket_perm.S3"
}

worker_gcs() {
  local cands="$1" outdir="$2" rate="$3" c
  _bp_outdir_init "$outdir"
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    s3_valid "$c" || continue
    probe_bucket GCS "$c" "https://storage.googleapis.com/${c}/" "$outdir" "$rate"
  done < "$cands"
  mark_done "bucket_perm.GCS"
}

worker_do() {
  local cands="$1" outdir="$2" rate="$3" c r
  _bp_outdir_init "$outdir"
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    s3_valid "$c" || continue
    for r in nyc3 ams3 sgp1 sfo2 sfo3 fra1 syd1; do
      probe_bucket DO "$c" "https://${c}.${r}.digitaloceanspaces.com/" "$outdir" "$rate"
    done
  done < "$cands"
  mark_done "bucket_perm.DO"
}

worker_wasabi() {
  local cands="$1" outdir="$2" rate="$3" c r
  _bp_outdir_init "$outdir"
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    s3_valid "$c" || continue
    for r in us-east-1 us-east-2 us-west-1 eu-central-1 ap-northeast-1; do
      probe_bucket Wasabi "$c" "https://${c}.s3.${r}.wasabisys.com/" "$outdir" "$rate"
    done
  done < "$cands"
  mark_done "bucket_perm.Wasabi"
}

worker_firebase() {
  local cands="$1" outdir="$2" rate="$3" c
  _bp_outdir_init "$outdir"
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    s3_valid "$c" || continue
    probe_bucket Firebase "$c" "https://firebasestorage.googleapis.com/v0/b/${c}.appspot.com/o" "$outdir" "$rate"
  done < "$cands"
  mark_done "bucket_perm.Firebase"
}

# Azure worker: DEDUPLICATE at account level BEFORE probing (Finding D).
# 4 separator variants of "storage-wm" all normalize to one account via
# azure_name(); probe each unique account once (9 containers), not once
# per raw candidate -- this is what cuts 36 probes down to 9 for a run
# like the one in Section 3.
worker_azure() {
  local cands="$1" outdir="$2" rate="$3" c tmp accounts an ctr
  _bp_outdir_init "$outdir"
  tmp=$(mktemp)
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    azure_valid "$c" && printf '%s\n' "$(azure_name "$c")" >> "$tmp"
  done < "$cands"
  accounts=$(mktemp)
  sort -u "$tmp" > "$accounts"
  rm -f "$tmp"
  while IFS= read -r an; do
    [ -n "$an" ] || continue
    if host "${an}.blob.core.windows.net" >/dev/null 2>&1 || nslookup "${an}.blob.core.windows.net" >/dev/null 2>&1; then
      for ctr in '$web' public assets static uploads backup media files data; do
        probe_bucket Azure "$an" "https://${an}.blob.core.windows.net/${ctr}?restype=container&comp=list" "$outdir" "$rate"
      done
    else
      printf '%s\t%s\t%s\t%s\t%s\n' "Azure" "${an}.blob.core.windows.net" "not-found" "-" "-" >> "$outdir/probe_all.tsv"
    fi
  done < "$accounts"
  rm -f "$accounts"
  mark_done "bucket_perm.Azure"
}

# _bp_count_match <ERE> <file> -> integer count, never prints twice.
#   (grep -c already prints "0" and exits 1 on no match; "grep -c ... ||
#   echo 0" double-prints in that case -- avoid that anti-pattern here.)
_bp_count_match() {
  local n
  n=$(grep -cE "$1" "$2" 2>/dev/null)
  [ -n "$n" ] || n=0
  printf '%s' "$n"
}

# write the per-provider breakdown as a SIBLING file to 03.summary.txt
# (phase_summary() is a do-not-touch function, so this cannot be appended
# inside 03.summary.txt itself -- see chat deliverable #4)
_bp_write_provider_summary() {
  local f pf pa
  f="$SUM_DIR/03.summary_providers.txt"
  mkdir -p "$SUM_DIR"
  {
    printf -- '--- Per-provider results (bucket_perm) ---\n'
    for pf in S3 GCS Azure DO Wasabi Firebase; do
      pa="$CLOUD_DIR/by_provider/$pf/probe_all.tsv"
      if [ -f "$pa" ]; then
        printf '%-10s listable=%-4s exists=%-4s exists-409=%-4s not-found=%-4s orphaned=%-4s error=%-4s\n' \
          "$pf:" \
          "$(_bp_count_match $'\tlistable\t' "$pa")" \
          "$(_bp_count_match $'\texists-not-listable\t' "$pa")" \
          "$(_bp_count_match $'\texists-private-409\t' "$pa")" \
          "$(_bp_count_match $'\tnot-found\t' "$pa")" \
          "$(_bp_count_match $'\torphaned-billing-dead\t' "$pa")" \
          "$(_bp_count_match $'\terror' "$pa")"
      else
        printf '%-10s skipped (no output)\n' "$pf:"
      fi
    done
    printf '%-10s DISABLED (100%% false positive in live testing -- see comment in code)\n' "B2:"
  } > "$f"
  log "bucket_perm: per-provider breakdown written to $f (phase_summary is protected; not merged into 03.summary.txt)"
}

phase_bucket_perm() {
  selected bucket_perm || return 0
  log "# ---- Phase: bucket_perm (E3: anonymous list-only GETs to 3P cloud providers) ----"
  if resume_ok bucket_perm "$PROBE_ALL"; then return 0; fi

  local cands; cands=$(mktemp)
  gen_candidates | while IFS= read -r c; do exclude_match "$c" || printf '%s\n' "$c"; done | usort > "$cands"
  local ncand; ncand=$(count_lines "$cands")
  if [ "$ncand" -gt 10000 ]; then rm -f "$cands"; die 2 "bucket_perm: $ncand candidates (>10000); narrow -k or add -x"; fi
  log "bucket_perm: $ncand candidate names across providers"

  if [ "$DRY_RUN" -eq 1 ]; then
    say "DRY: would probe $ncand candidates against S3/Azure/GCS/DO/Wasabi/Firebase in PARALLEL (B2 disabled; R2 not probed by name); zero requests now."
    rm -f "$cands"; return 0
  fi

  if ! confirm_yn "bucket_perm will send anonymous list-only GETs for $ncand names to third-party cloud providers (parallel workers). Names may belong to UNRELATED parties; nothing is downloaded. Proceed? [y/N]"; then
    warn "bucket_perm not confirmed; skipping"; rm -f "$cands"; return 0
  fi

  if ! have curl; then warn "curl missing; cannot probe buckets"; rm -f "$cands"; return 0; fi

  # --force clears per-provider markers too (they are outside PHASES/begin_phase's reach)
  if [ "${FORCE:-0}" -eq 1 ]; then
    local pf0
    for pf0 in S3 GCS Azure DO Wasabi Firebase; do rm -f "$(_marker "bucket_perm.$pf0")"; done
  fi

  begin_phase bucket_perm
  mkdir -p "$CLOUD_DIR" "$CLOUD_DIR/by_provider"
  # Preserve amass/dnsx rows; bucket_perm appends its findings and phase_summary dedupes with usort.
  : > "$PROBE_ALL"

  # --rate semantics: --rate is the BASE req/sec. Each provider's EFFECTIVE
  # rate is base x coefficient (see research comment above this function):
  #   S3=1.0x GCS=1.0x Azure=1.0x DO=0.5x Wasabi=0.5x Firebase=0.5x
  # Effective rate is floor(base*coef), minimum 1 req/sec.
  local r_s3 r_gcs r_azure r_do r_wasabi r_firebase
  r_s3=$(_prov_rate "$RATE" 1 1)
  r_gcs=$(_prov_rate "$RATE" 1 1)
  r_azure=$(_prov_rate "$RATE" 1 1)
  r_do=$(_prov_rate "$RATE" 1 2)
  r_wasabi=$(_prov_rate "$RATE" 1 2)
  r_firebase=$(_prov_rate "$RATE" 1 2)
  log "bucket_perm: --rate $RATE is the base req/sec; effective per-provider rates: S3=$r_s3 GCS=$r_gcs Azure=$r_azure DO=$r_do Wasabi=$r_wasabi Firebase=$r_firebase req/s (coefficients: S3/GCS/Azure=1.0x documented; DO/Wasabi/Firebase=0.5x conservative, see research notes). B2 disabled (100% false-positive anonymous endpoint)."

  mkdir -p "$CLOUD_DIR/by_provider/S3" "$CLOUD_DIR/by_provider/GCS" "$CLOUD_DIR/by_provider/Azure" \
           "$CLOUD_DIR/by_provider/DO" "$CLOUD_DIR/by_provider/Wasabi" "$CLOUD_DIR/by_provider/Firebase"

  # --only-provider (Section 7): implemented as ONLY_PROVIDER env var, NOT
  # as a new CLI flag, because parse_args() is a do-not-touch function.
  #   ONLY_PROVIDER=S3 ./03-cloud-asset-recon.sh -k example --from ./recon_target/example
  local only="${ONLY_PROVIDER:-}"
  if [ -n "$only" ]; then
    case "$only" in
      S3|GCS|Azure|DO|Wasabi|Firebase) ;;
      B2) warn "B2 is disabled; cannot set ONLY_PROVIDER=B2"; rm -f "$cands"; return 0 ;;
      *) rm -f "$cands"; die 2 "invalid ONLY_PROVIDER '$only' (valid: S3 GCS Azure DO Wasabi Firebase)" ;;
    esac
    log "bucket_perm: ONLY_PROVIDER=$only -- running a single provider worker; overall bucket_perm.done will NOT be written"
  fi

  declare -a WORKER_PIDS=()

  _bp_cleanup() {
    warn "bucket_perm: signal received -- stopping all provider workers (no orphan curl/bash left running)"
    local p
    for p in ${WORKER_PIDS[@]+"${WORKER_PIDS[@]}"}; do kill "$p" 2>/dev/null; done
    wait 2>/dev/null
    rm -f "$cands"
    warn "bucket_perm: partial by_provider/*/probe_all.tsv files were KEPT as audit data"
    exit 130
  }
  trap _bp_cleanup INT TERM

  _bp_maybe_start() { # <PROVIDER> <worker_func> <outdir> <rate>
    local prov="$1" fn="$2" outdir="$3" rate="$4"
    if [ -n "$only" ] && [ "$only" != "$prov" ]; then return 0; fi
    if resume_ok "bucket_perm.$prov" "$outdir/probe_all.tsv"; then
      log "[=] $prov worker: resuming (marker + output present)"
      return 0
    fi
    "$fn" "$cands" "$outdir" "$rate" &
    WORKER_PIDS+=($!)
  }

  _bp_maybe_start S3       worker_s3       "$CLOUD_DIR/by_provider/S3"       "$r_s3"
  _bp_maybe_start GCS      worker_gcs      "$CLOUD_DIR/by_provider/GCS"      "$r_gcs"
  _bp_maybe_start Azure    worker_azure    "$CLOUD_DIR/by_provider/Azure"    "$r_azure"
  _bp_maybe_start DO       worker_do       "$CLOUD_DIR/by_provider/DO"       "$r_do"
  _bp_maybe_start Wasabi   worker_wasabi   "$CLOUD_DIR/by_provider/Wasabi"   "$r_wasabi"
  _bp_maybe_start Firebase worker_firebase "$CLOUD_DIR/by_provider/Firebase" "$r_firebase"

  # B2 is DISABLED BY DEFAULT.
  # B2's S3-compatible endpoint (s3.{region}.backblazeb2.com) requires
  # signed auth for ALL requests. Anonymous GET returns AccessDenied with
  # 'Unauthenticated requests are not allowed for this api' regardless of
  # bucket existence. This is not a fixable false positive -- the API
  # itself rejects anonymous requests. In a live run, 1725/1725 B2
  # probes were false positives. To probe B2, use the public file URL
  # pattern (https://f{cluster}.backblazeb2.com/file/{bucket}/) which
  # requires knowing the cluster ID -- not derivable from bucket name.
  # B2 by name-guessing is fundamentally blind.

  if [ "${#WORKER_PIDS[@]}" -gt 0 ]; then
    wait "${WORKER_PIDS[@]}" 2>/dev/null
  fi
  trap - INT TERM

  local pf
  for pf in S3 GCS Azure DO Wasabi Firebase; do
    [ -f "$CLOUD_DIR/by_provider/$pf/found.txt" ] && cat "$CLOUD_DIR/by_provider/$pf/found.txt" >> "$FOUND"
    [ -f "$CLOUD_DIR/by_provider/$pf/probe_all.tsv" ] && cat "$CLOUD_DIR/by_provider/$pf/probe_all.tsv" >> "$PROBE_ALL"
  done
  rm -f "$cands"

  _bp_write_provider_summary

  log "bucket_perm: $(count_lines "$PROBE_ALL") probes, $(grep -cE $'\t(listable|exists-not-listable|exists-private-409)\t' "$FOUND" 2>/dev/null || echo 0) existing"

  if [ -z "$only" ]; then
    local all_done=1 pf2
    for pf2 in S3 GCS Azure DO Wasabi Firebase; do
      [ -f "$(_marker "bucket_perm.$pf2")" ] || all_done=0
    done
    if [ "$all_done" -eq 1 ]; then
      mark_done bucket_perm
    else
      warn "bucket_perm: not every provider marker is present (some workers may have been skipped/interrupted); overall marker NOT written -- rerun to finish the remaining providers"
    fi
  fi
}

# ---------------------------------------------------------------------
# katana_cloud (scope-confirmed; -sr -srd local storage + grep; no -do)
# ---------------------------------------------------------------------
# NEW (fixed — URL-shaped, katana -cs compatible):
_scope_regex() {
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

phase_katana_cloud() {
  selected katana_cloud || return 0
  log "# ---- Phase: katana_cloud ----"
  if [ ! -s "$ALIVE_IN" ]; then warn "katana_cloud skipped (no $ALIVE_IN; standalone-safe)"; return 0; fi
  if ! have katana; then warn "katana_cloud skipped: katana not installed"; return 0; fi
  if resume_ok katana_cloud "$FOUND"; then return 0; fi

  # scope confirmation (katana hits the target)
  if ! confirm_yn "katana_cloud will crawl $(count_lines "$ALIVE_IN") live URLs on the target. Scope: $SCOPE_MODE/$SCOPE_ROOT. Proceed? [y/N]"; then
    warn "katana_cloud not confirmed; skipping"; return 0
  fi
  begin_phase katana_cloud
  HEADERS_ALLOWED=1
  local -a H=(); local h; for h in ${CUSTOM_HEADERS[@]+"${CUSTOM_HEADERS[@]}"}; do H+=(-H "$h"); done
  local scoped; scoped=$(mktemp); url_scope_filter < "$ALIVE_IN" > "$scoped"
  local srd; srd=$(mktemp -d)
  katana -list "$scoped" -d 3 -jc -cs "$(_scope_regex)" -rl "$RATE" -sr -srd "$srd" -silent ${H[@]+"${H[@]}"} >>"$LOG_FILE" 2>&1 || true
  # grep stored responses (local only) for provider patterns
  local n=0 host
  grep -rEioh "[a-z0-9_.-]*${PROV_RE}" "$srd" 2>/dev/null | usort | while IFS= read -r host; do
    [ -n "$host" ] && add_found "referenced" "$host" "referenced" "-"
  done
  rm -rf "$srd" "$scoped"
  log "katana_cloud: provider references grepped from local responses"
  mark_done katana_cloud
}

phase_summary() {
  selected summary || return 0
  log "# ---- Phase: summary ----"
  mkdir -p "$SUM_DIR" "$CLOUD_DIR"
  [ -f "$FOUND" ] || : > "$FOUND"
  [ -f "$PROBE_ALL" ] || : > "$PROBE_ALL"
  # de-dup found
  usort < "$FOUND" > "$FOUND.s" 2>/dev/null && mv "$FOUND.s" "$FOUND"
  {
    printf '%-22s%s\n' "Keywords:"     "${KEYWORDS[*]:-<from --from only>}"
    printf '%-22s%s\n' "listable:"     "$(grep -c $'\tlistable\t' "$FOUND" 2>/dev/null || echo 0)"
    printf '%-22s%s\n' "exists-not-listable:" "$(grep -c $'\texists-not-listable\t' "$FOUND" 2>/dev/null || echo 0)"
    printf '%-22s%s\n' "referenced:"   "$(grep -c $'\treferenced\t' "$FOUND" 2>/dev/null || echo 0)"
    printf '%-22s%s\n' "total probes:" "$(count_lines "$PROBE_ALL")"
    printf '%-22s%s\n' "Target root:"  "$ROOT"
    printf '\nEvery listable bucket must be confirmed to belong to the target before use.\n'
  } > "$SUMMARY"
  while IFS= read -r l; do log "$l"; done < "$SUMMARY"
}

do_dry_run() {
  say "DRY RUN -- zero requests. Keywords: ${KEYWORDS[*]:-<none, --from only>}  Output: $ROOT"
  local ncand; ncand=$(gen_candidates | wc -l | tr -d ' ')
  say "phase amass_cloud:  grep ${AMASS_RAW:-<none>} for provider patterns"
  say "phase dnsx_cloud:   dnsx -cname over ${UNIQUE_IN:-<none>}"
  say "phase bucket_perm:  $ncand candidate names across S3/Azure/GCS/DO/Wasabi/Firebase in PARALLEL workers (B2 disabled; R2 not probed by name); E3 y/N gate"
  say "phase katana_cloud: katana -sr -srd <tmp> over ${ALIVE_IN:-<none>}; grep local responses (no -do); scope-confirmed"
  say "phase summary:      cloud/cloud_assets_found.txt, cloud/bucket_probe_all.tsv, summaries/03.summary.txt"
  say "content rule: filenames only, never downloaded; flagged: $FLAG_RE"
}

main() {
  parse_args "$@"
  init_colors
  set_paths

  # scope resolution for katana_cloud (regex/exact); standalone-ok
  if [ -n "$EXACT_SCOPE_FILE" ]; then scope_setup_exact "$EXACT_SCOPE_FILE" || die 2 "bad scope file"
  elif [ -n "$FROM_DIR" ] && [ -s "$FROM_DIR/scope_exact.txt" ]; then scope_setup_exact "$FROM_DIR/scope_exact.txt" || true
  elif [ -n "$SCOPE_ROOT_ARG" ]; then scope_setup_regex "$SCOPE_ROOT_ARG"
  elif [ -n "$FROM_DIR" ] && is_hostname "$(basename "$FROM_DIR")"; then scope_setup_regex "$(basename "$FROM_DIR")"
  else SCOPE_MODE=""; fi

  if [ "$DRY_RUN" -eq 1 ]; then do_dry_run; exit 0; fi

  mkdir -p "$ROOT" "$CLOUD_DIR" "$LOG_DIR" "$SUM_DIR" || die 2 "cannot create $ROOT"
  LOG_FILE="$LOG_DIR/03.run.log"; : >> "$LOG_FILE"; LOG_READY=1
  printf '\n===== 03-cloud-asset-recon.sh %s run started %s =====\n' "$VERSION" "$(date '+%Y-%m-%d %H:%M:%S')" >> "$LOG_FILE"
  local l; for l in ${PRELOG[@]+"${PRELOG[@]}"}; do printf '%s\n' "$l" >> "$LOG_FILE"; done
  build_headers
  [ -f "$FOUND" ] || : > "$FOUND"

  log "keywords: ${KEYWORDS[*]:-<none>} | from: ${FROM_DIR:-<none>} | scope: ${SCOPE_MODE:-none} | root: $ROOT"
  if [ -n "$FROM_DIR" ] && ! have_from_data; then
    warn "--from $FROM_DIR has neither amass_raw.txt nor alive_urls.txt; only bucket_perm will run"
  fi

  phase_amass_cloud
  phase_dnsx_cloud
  phase_bucket_perm
  phase_katana_cloud
  local ONLY_SAVE="$ONLY"; ONLY=""
  phase_summary
  ONLY="$ONLY_SAVE"

  [ "$HARD_FAIL" -eq 1 ] && exit 1
  exit 0
}

main "$@"
exit 0