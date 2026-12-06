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

VERSION="1.0.0"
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
  --rate <N>            req/sec (default 2; overrides the gentle default)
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
add_found() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$FOUND"; }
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
azure_name() { printf '%s' "$1" | sed 's/[._-]//g' ; }            # separators removed                # separators removed
azure_valid(){ printf '%s' "$(azure_name "$1")" | grep -Eq '^[a-z0-9]{3,24}$'; }

# extract filenames (<Key> or <Name>) from a listing body, flag sensitive
extract_flagged() { # <body_file> -> comma list of flagged filenames
  grep -oE '<(Key|Name)>[^<]+</(Key|Name)>' "$1" 2>/dev/null | sed -E 's#</?(Key|Name)>##g' \
    | grep -Ei "$FLAG_RE" | head -50 | paste -sd, - 2>/dev/null
}

probe_s3_style() { # <provider> <bucket> <url>
  local prov="$1" bucket="$2" url="$3" body code flagged
  body=$(mktemp)
  code=$(curl -sS -o "$body" -w '%{http_code}' --max-time 10 "$url" 2>>"$LOG_FILE" || echo "000")
  if grep -q 'ListBucketResult\|EnumerationResults\|<ListBucketResult' "$body" 2>/dev/null && [ "$code" = "200" ]; then
    flagged=$(extract_flagged "$body"); [ -n "$flagged" ] || flagged="-"
    add_found "$prov" "$url" "listable" "$flagged"
    add_probe "$prov" "$url" "listable" "$flagged"
    log "  LISTABLE: $prov $bucket (confirm it belongs to the target before treating as in scope)"
  else
    case "$code" in
      403) add_found "$prov" "$url" "exists-not-listable" "-"; add_probe "$prov" "$url" "exists-not-listable" "-" ;;
      404) add_probe "$prov" "$url" "not-found" "-" ;;
      000) add_probe "$prov" "$url" "error:timeout" "-" ;;
      *)   add_probe "$prov" "$url" "error:$code" "-" ;;
    esac
  fi
  rm -f "$body"
  rate_sleep "$RATE"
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
    say "DRY: would probe $ncand candidates against S3/Azure/GCS/DO/Backblaze/Wasabi/Firebase (R2 not probed by name); zero requests now."
    rm -f "$cands"; return 0
  fi

  # E3 confirmation (y/N): states 3P infra, unrelated-party risk, no download.
  if ! confirm_yn "bucket_perm will send anonymous list-only GETs for $ncand names to third-party cloud providers. Names may belong to UNRELATED parties; nothing is downloaded. Proceed? [y/N]"; then
    warn "bucket_perm not confirmed; skipping"; rm -f "$cands"; return 0
  fi
  begin_phase bucket_perm
  mkdir -p "$CLOUD_DIR"
  : > "$FOUND" 2>/dev/null || true
  : > "$PROBE_ALL"

  if ! have curl; then warn "curl missing; cannot probe buckets"; rm -f "$cands"; return 0; fi

  local n c
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    if s3_valid "$c"; then
      probe_s3_style S3 "$c" "https://${c}.s3.amazonaws.com/"
      probe_s3_style GCS "$c" "https://storage.googleapis.com/${c}/"
      local r
      for r in nyc3 ams3 sgp1 sfo2 sfo3 fra1 syd1; do probe_s3_style DO "$c" "https://${c}.${r}.digitaloceanspaces.com/"; done
      for r in us-west-001 us-west-002 us-west-004 us-east-005 eu-central-003; do probe_s3_style B2 "$c" "https://${c}.s3.${r}.backblazeb2.com/"; done
      for r in us-east-1 us-east-2 us-west-1 eu-central-1 ap-northeast-1; do probe_s3_style Wasabi "$c" "https://${c}.s3.${r}.wasabisys.com/"; done
      probe_s3_style Firebase "$c" "https://firebasestorage.googleapis.com/v0/b/${c}.appspot.com/o"
    fi
    if azure_valid "$c"; then
      local an; an=$(azure_name "$c")
      # DNS-resolve the account first; NXDOMAIN -> not-found
      if host "${an}.blob.core.windows.net" >/dev/null 2>&1 || nslookup "${an}.blob.core.windows.net" >/dev/null 2>&1; then
        local ctr
        for ctr in '$web' public assets static uploads backup media files data; do
          probe_s3_style Azure "$an" "https://${an}.blob.core.windows.net/${ctr}?restype=container&comp=list"
        done
      else
        add_probe Azure "${an}.blob.core.windows.net" "not-found" "-"
      fi
    fi
  done < "$cands"
  rm -f "$cands"
  log "bucket_perm: $(count_lines "$PROBE_ALL") probes, $(grep -cE '\t(listable|exists-not-listable)\t' "$FOUND" 2>/dev/null || echo 0) existing"
  mark_done bucket_perm
}

# ---------------------------------------------------------------------
# katana_cloud (scope-confirmed; -sr -srd local storage + grep; no -do)
# ---------------------------------------------------------------------
_scope_regex() {
  if [ "$SCOPE_MODE" = "regex" ]; then printf '%s' "$SCOPE_RE"
  else local h first=1 re=""; for h in "${!EXACT_SCOPE_SET[@]}"; do re="${re}$([ "$first" -eq 1 ] && echo '' || echo '|')$(printf '%s' "$h" | sed -E 's/\./\\./g')"; first=0; done; printf '(%s)' "$re"; fi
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
  say "phase bucket_perm:  $ncand candidate names across S3/Azure/GCS/DO/Backblaze/Wasabi/Firebase (R2 not probed by name); E3 y/N gate"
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
