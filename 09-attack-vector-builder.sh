#!/usr/bin/env bash
# =====================================================================
# Authorized bug bounty testing only.
# =====================================================================
#
# 09-attack-vector-builder.sh - consolidate every endpoint source into one
# testable list, keeping confirmed and unverified separate.  Group C.
# Script id: 09.  Confirms scope: no (zero network; still host_in_scope-
# filters every line).
#
# Phases: merge -> vectors -> variants -> summary
# Run order: 09 --only merge  ->  08  ->  full 09
# =====================================================================

set -uo pipefail

VERSION="1.0.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./reconlib.sh
. "$SCRIPT_DIR/reconlib.sh"

SCRIPT_ID="09"

FROM_DIR=""
OUT_DIR=""
EXACT_SCOPE_FILE=""
SCOPE_ROOT_ARG=""
BURP_SITEMAP=""
MERGE_UNVERIFIED=0
INCLUDE_UNCONFIRMED=0

PHASES=(merge vectors variants summary)
CONFIRMED_TAGS=" har crawl ffuf params burp "   # observed live
SEP=$'\x1f'

declare -A AGG_TAGS=()     # key -> space-separated tags
declare -A AGG_PARAMS=()   # key -> space-separated param names
declare -a AGG_KEYS=()
declare -A AGG_SEEN=()
declare -A GF_PATH=()      # normalized path -> comma gf patterns

usage() {
  cat <<'EOF'
Usage: 09-attack-vector-builder.sh --from <asset_dir> [options]

  Authorized bug bounty testing only. Zero network. Consolidates endpoint
  sources into FINAL / UNVERIFIED / API_UNCONFIRMED vector lists.

Options:
  --from <dir>            target root (required)
  -o <dir>                output root (defaults to --from)
  --exact-scope <file> / --scope-root <domain>
  -x <pattern>            exclude host (repeatable)
  --burp-sitemap <xml>    additional Burp export (python3 xml.etree)
  --merge-unverified      fold archive/js-only vectors into FINAL
  --include-unconfirmed   fold method-variant candidates into FINAL (label kept)
  --force / --only <phase> / --dry-run / -q / -h
  --selftest              assert normalization, dedup/tag union, split, gf, url?a&b
EOF
}

# =====================================================================
# Pure helpers (selftest targets)
# =====================================================================
# normalize_url: lowercase scheme+host; drop default port + fragment; sort query params
normalize_url() {
  local u="$1" scheme rest hostport host port pathquery path query
  scheme=$(printf '%s' "$u" | sed -E 's#^([A-Za-z]+)://.*#\1#' | tr '[:upper:]' '[:lower:]')
  case "$u" in *://*) rest=$(printf '%s' "$u" | sed -E 's#^[A-Za-z]+://##') ;; *) scheme=""; rest="$u" ;; esac
  rest="${rest%%#*}"                      # drop fragment
  hostport="${rest%%/*}"
  if [ "$hostport" = "$rest" ]; then pathquery=""; else pathquery="/${rest#*/}"; fi
  host="${hostport%%:*}"; host=$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]')
  if [ "$hostport" = "$host" ]; then port=""; else port="${hostport#*:}"; fi
  { [ "$scheme" = "http" ] && [ "$port" = "80" ]; } && port=""
  { [ "$scheme" = "https" ] && [ "$port" = "443" ]; } && port=""
  path="${pathquery%%\?*}"
  if [ "$pathquery" = "$path" ]; then query=""; else query="${pathquery#*\?}"; fi
  if [ -n "$query" ]; then query=$(printf '%s' "$query" | tr '&' '\n' | grep -Ev '^$' | LC_ALL=C sort | paste -sd'&' -); fi
  local out=""
  [ -n "$scheme" ] && out="${scheme}://"
  out="${out}${host}${port:+:$port}${path}"
  [ -n "$query" ] && out="${out}?${query}"
  printf '%s' "$out"
}

# params_from_query <url> -> comma-joined sorted-unique param names (names only)
params_from_query() {
  local u="$1" q
  case "$u" in *\?*) q="${u#*\?}" ;; *) return 0 ;; esac
  q="${q%%#*}"
  printf '%s' "$q" | tr '&' '\n' | sed -E 's/=.*$//' | grep -Ev '^$' | LC_ALL=C sort -u | paste -sd, -
}

# norm_path <url> -> path only, trailing / stripped, digit/UUID segments -> {id}
norm_path() {
  local u="$1" p
  p=$(printf '%s' "$u" | sed -E 's#^[A-Za-z]+://[^/]*##; s#\?.*$##; s/#.*$//')
  [ -z "$p" ] && p="/"
  [ "$p" != "/" ] && p="${p%/}"
  printf '%s' "$p" | awk -F'/' 'BEGIN{OFS="/"}{for(i=1;i<=NF;i++){if($i ~ /^[0-9]+$/ || $i ~ /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/) $i="{id}"}; print}'
}

# is_confirmed <space-tags> -> 0 if any tag in CONFIRMED_TAGS
is_confirmed() {
  local t
  for t in $1; do case "$CONFIRMED_TAGS" in *" $t "*) return 0 ;; esac; done
  return 1
}

sort_csv() { printf '%s' "$1" | tr ', ' '\n\n' | grep -Ev '^$' | LC_ALL=C sort -u | paste -sd, -; }

# =====================================================================
# Record accumulation
# =====================================================================
add_record() { # <method> <url> <params-csv> <tag>
  local method="$1" url="$2" params="$3" tag="$4" nurl key host
  host=$(printf '%s' "$url" | url_to_host)
  host_in_scope "$host" || return 0
  nurl=$(normalize_url "$url")
  # fold query params into the params set, and strip query from the stored URL key?
  # Dedup key is (METHOD, normalized URL) -- keep the normalized URL (with sorted query).
  key="${method}${SEP}${nurl}"
  if [ -z "${AGG_SEEN[$key]:-}" ]; then AGG_SEEN[$key]=1; AGG_KEYS+=("$key"); AGG_TAGS[$key]=""; AGG_PARAMS[$key]=""; fi
  AGG_TAGS[$key]="${AGG_TAGS[$key]} $tag"
  local qp; qp=$(params_from_query "$url")
  local allp="${params//,/ } ${qp//,/ }"
  [ -n "$(printf '%s' "$allp" | tr -d ' ')" ] && AGG_PARAMS[$key]="${AGG_PARAMS[$key]} $allp"
}

load_gf() {
  local f p url np
  for f in "$FROM_DIR"/gf/gf_*.txt; do
    [ -e "$f" ] || continue
    p=$(basename "$f"); p="${p#gf_}"; p="${p%.txt}"
    while IFS= read -r url; do
      [ -n "$url" ] || continue
      np=$(norm_path "$url")
      if [ -z "${GF_PATH[$np]:-}" ]; then GF_PATH[$np]="$p"; else case ",${GF_PATH[$np]}," in *",$p,"*) ;; *) GF_PATH[$np]="${GF_PATH[$np]},$p" ;; esac; fi
    done < "$f"
  done
}

# =====================================================================
# Source ingestion
# =====================================================================
ingest_sources() {
  local f line method url params tag

  # har_requests.txt : "METHOD url [p1, p2]"
  f="$FROM_DIR/endpoints/har_requests.txt"
  if [ -s "$f" ]; then
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      method=$(printf '%s' "$line" | awk '{print $1}')
      url=$(printf '%s' "$line" | awk '{print $2}')
      params=$(printf '%s' "$line" | grep -oE '\[[^]]*\]' | tr -d '[]' | tr -s ', ' ',' | sed -E 's/^,//; s/,$//')
      [ -n "$url" ] && add_record "${method:-GET}" "$url" "$params" har
    done < "$f"
  fi

  # all_crawl_urls.txt : "[tag] url" ; [archive] ignored
  f="$FROM_DIR/enumeration/crawl/all_crawl_urls.txt"
  if [ -s "$f" ]; then
    while IFS= read -r line; do
      case "$line" in
        '[katana] '*|'[katana-headless] '*) add_record GET "${line#*] }" "" crawl ;;
        '[golinkfinder] '*) add_record GET "${line#*] }" "" js ;;
        '[archive] '*) : ;;   # ignored (archive read directly below)
      esac
    done < "$f"
  fi

  # ffuf_discovered_urls.txt
  f="$FROM_DIR/enumeration/ffuf/ffuf_discovered_urls.txt"
  [ -s "$f" ] && while IFS= read -r url; do [ -n "$url" ] && add_record GET "$url" "" ffuf; done < "$f"

  # hidden_parameters_found.txt : "METHOD url?p1&p2"
  f="$FROM_DIR/enumeration/params/hidden_parameters_found.txt"
  if [ -s "$f" ]; then
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      method=$(printf '%s' "$line" | awk '{print $1}')
      url=$(printf '%s' "$line" | awk '{print $2}')
      params=$(params_from_query "$url")
      # strip the query for the bare URL
      add_record "${method:-GET}" "${url%%\?*}" "$params" params
    done < "$f"
  fi

  # if_out_filtered.txt
  f="$FROM_DIR/endpoints/if_out_filtered.txt"
  [ -s "$f" ] && while IFS= read -r url; do [ -n "$url" ] && add_record GET "$url" "" js; done < "$f"

  # archive_scoped.txt
  f="$FROM_DIR/urls/archive_scoped.txt"
  [ -s "$f" ] && while IFS= read -r url; do [ -n "$url" ] && add_record GET "$url" "" archive; done < "$f"

  # --burp-sitemap
  if [ -n "$BURP_SITEMAP" ] && [ -r "$BURP_SITEMAP" ]; then
    parse_burp "$BURP_SITEMAP" | while IFS=$'\t' read -r method url; do
      [ -n "$url" ] && printf '%s\t%s\n' "${method:-GET}" "$url"
    done > "$OUT_DIR/.burp.tmp"
    while IFS=$'\t' read -r method url; do add_record "${method:-GET}" "$url" "" burp; done < "$OUT_DIR/.burp.tmp"
    rm -f "$OUT_DIR/.burp.tmp"
  fi
}

PY=""
pick_python() {
  local c
  for c in python3 python; do
    if command -v "$c" >/dev/null 2>&1 && "$c" -c 'import sys; sys.exit(0 if sys.version_info[0]==3 else 1)' >/dev/null 2>&1; then PY="$c"; return 0; fi
  done
  return 1
}

parse_burp() { # <xml> -> stdout "METHOD\tURL"
  if ! pick_python; then warn "no python3 for --burp-sitemap; skipping"; return 0; fi
  "$PY" - "$1" <<'PYEOF'
import sys, xml.etree.ElementTree as ET
try:
    tree = ET.parse(sys.argv[1]); root = tree.getroot()
except Exception as e:
    sys.stderr.write("burp parse error: %s\n" % e); sys.exit(0)
for item in root.iter('item'):
    url = item.findtext('url') or ''
    method = item.findtext('method') or 'GET'
    url = (url or '').strip()
    if url:
        print("%s\t%s" % (method.strip(), url))
PYEOF
}

# =====================================================================
# Formatting + output
# =====================================================================
format_line() { # <key> -> "METHOD URL [p] | src=.. | gf=.. [| confirmed=endpoint]"
  local key="$1" method="${key%%$SEP*}" url="${key#*$SEP}"
  local tags params np gf line
  tags=$(sort_csv "${AGG_TAGS[$key]}")
  params=$(sort_csv "${AGG_PARAMS[$key]}")
  np=$(norm_path "$url")
  gf="${GF_PATH[$np]:-}"
  line="$method $url"
  [ -n "$params" ] && line="$line [$(printf '%s' "$params" | sed 's/,/, /g')]"
  line="$line | src=$tags"
  [ -n "$gf" ] && line="$line | gf=$gf"
  case " ${AGG_TAGS[$key]} " in *" params "*) line="$line | confirmed=endpoint" ;; esac
  printf '%s\n' "$line"
}

phase_merge() {
  selected merge || return 0
  log "# ---- Phase: merge ----"
  mkdir -p "$EP_DIR"
  AGG_TAGS=(); AGG_PARAMS=(); AGG_KEYS=(); AGG_SEEN=(); GF_PATH=()
  load_gf
  ingest_sources

  : > "$MERGED"
  local key
  for key in ${AGG_KEYS[@]+"${AGG_KEYS[@]}"}; do format_line "$key"; done | usort > "$MERGED"
  log "merge: $(count_lines "$MERGED") merged vectors"

  # endpoints_without_params.txt: confirmed tag, GET, no params, no query
  : > "$EP_NOPARAMS"
  for key in ${AGG_KEYS[@]+"${AGG_KEYS[@]}"}; do
    local method="${key%%$SEP*}" url="${key#*$SEP}"
    [ "$method" = "GET" ] || continue
    is_confirmed "${AGG_TAGS[$key]}" || continue
    [ -n "$(printf '%s' "${AGG_PARAMS[$key]}" | tr -d ' ')" ] && continue
    case "$url" in *\?*) continue ;; esac
    printf '%s\n' "$url"
  done | usort > "$EP_NOPARAMS"
  log "endpoints_without_params: $(count_lines "$EP_NOPARAMS")"
  mark_done merge
}

phase_vectors() {
  selected vectors || return 0
  log "# ---- Phase: vectors (split) ----"
  [ -s "$MERGED" ] || { warn "no merged_endpoints.txt; run --only merge first"; return 0; }
  : > "$FINAL"; : > "$UNVERIFIED"
  local line tags
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    tags=$(printf '%s' "$line" | sed -E 's/.*\| src=([^|]*).*/\1/' | tr ',' ' ')
    if is_confirmed "$tags"; then printf '%s\n' "$line" >> "$FINAL"
    else
      if [ "$MERGE_UNVERIFIED" -eq 1 ]; then printf '%s\n' "$line" >> "$FINAL"; else printf '%s\n' "$line" >> "$UNVERIFIED"; fi
    fi
  done < "$MERGED"
  usort < "$FINAL" > "$FINAL.s" && mv "$FINAL.s" "$FINAL"
  usort < "$UNVERIFIED" > "$UNVERIFIED.s" && mv "$UNVERIFIED.s" "$UNVERIFIED"
  log "vectors: $(count_lines "$FINAL") FINAL, $(count_lines "$UNVERIFIED") UNVERIFIED"
  mark_done vectors
}

phase_variants() {
  selected variants || return 0
  log "# ---- Phase: variants ----"
  [ -s "$FINAL" ] || { warn "no FINAL vectors; skipping variants"; : > "$API_UNCONF"; return 0; }
  : > "$API_UNCONF"
  # collect normalized URLs that have a non-GET record (from merged)
  local nonget; nonget=$(mktemp)
  grep -vE '^GET ' "$MERGED" 2>/dev/null | awk '{print $2}' | while IFS= read -r u; do normalize_url "$u"; echo; done | grep -Ev '^$' | usort > "$nonget"

  local line method url rest np m
  while IFS= read -r line; do
    method=$(printf '%s' "$line" | awk '{print $1}')
    [ "$method" = "GET" ] || continue
    url=$(printf '%s' "$line" | awk '{print $2}')
    np=$(norm_path "$url")
    printf '%s' "$np" | grep -Eq '(^|/)api(/|$)|/v[0-9]+(/|$)' || continue
    # skip if a non-GET record with same normalized URL exists
    grep -qxF "$(normalize_url "$url")" "$nonget" && continue
    for m in POST PUT DELETE PATCH; do
      printf '%s %s | src=variant | UNCONFIRMED — verify in Burp before testing; do not fuzz state-changing methods on an unconfirmed candidate\n' "$m" "$url"
    done
  done < "$FINAL" | usort > "$API_UNCONF"
  rm -f "$nonget"

  if [ "$INCLUDE_UNCONFIRMED" -eq 1 ] && [ -s "$API_UNCONF" ]; then
    cat "$API_UNCONF" >> "$FINAL"; usort < "$FINAL" > "$FINAL.s" && mv "$FINAL.s" "$FINAL"
  fi
  log "variants: $(count_lines "$API_UNCONF") API_UNCONFIRMED candidates"
  mark_done variants
}

phase_summary() {
  selected summary || return 0
  log "# ---- Phase: summary ----"
  mkdir -p "$SUM_DIR"
  {
    printf '%-26s%s\n' "Merged vectors:"       "$(count_lines "$MERGED")"
    printf '%-26s%s\n' "endpoints_without_params:" "$(count_lines "$EP_NOPARAMS")"
    printf '%-26s%s\n' "FINAL (confirmed):"    "$(count_lines "$FINAL")"
    printf '%-26s%s\n' "UNVERIFIED:"           "$(count_lines "$UNVERIFIED")"
    printf '%-26s%s\n' "API_UNCONFIRMED:"      "$(count_lines "$API_UNCONF")"
    printf '%-26s%s\n' "Target root:"          "$ROOT"
  } > "$SUMMARY"
  while IFS= read -r l; do log "$l"; done < "$SUMMARY"
}

# =====================================================================
# Self-test
# =====================================================================
_selftest() {
  local fail=0
  SCOPE_MODE="regex"; scope_setup_regex "example.com"
  # normalization: lowercase host, drop default port, sort query, drop fragment
  [ "$(normalize_url 'HTTPS://APP.Example.com:443/a?b=2&a=1#frag')" = "https://app.example.com/a?a=1&b=2" ] \
    || { echo "FAIL: normalize_url ($(normalize_url 'HTTPS://APP.Example.com:443/a?b=2&a=1#frag'))"; fail=1; }
  # url?a&b parsing
  [ "$(params_from_query 'https://x/a?id=1&name=x&id=2')" = "id,name" ] || { echo "FAIL: params_from_query ($(params_from_query 'https://x/a?id=1&name=x'))"; fail=1; }
  # norm_path digit/uuid -> {id}
  [ "$(norm_path 'https://x/api/users/123/')" = "/api/users/{id}" ] || { echo "FAIL: norm_path digit ($(norm_path 'https://x/api/users/123/'))"; fail=1; }
  [ "$(norm_path 'https://x/v1/a/550e8400-e29b-41d4-a716-446655440000')" = "/v1/a/{id}" ] || { echo "FAIL: norm_path uuid"; fail=1; }
  # dedup + tag/param union
  AGG_TAGS=(); AGG_PARAMS=(); AGG_KEYS=(); AGG_SEEN=(); GF_PATH=()
  add_record GET "https://app.example.com/x?b=1&a=2" "" har
  add_record GET "https://app.example.com/x?a=2&b=1" "c" archive
  [ "${#AGG_KEYS[@]}" -eq 1 ] || { echo "FAIL: dedup key (got ${#AGG_KEYS[@]})"; fail=1; }
  local k="${AGG_KEYS[0]}"
  [ "$(sort_csv "${AGG_TAGS[$k]}")" = "archive,har" ] || { echo "FAIL: tag union ($(sort_csv "${AGG_TAGS[$k]}"))"; fail=1; }
  [ "$(sort_csv "${AGG_PARAMS[$k]}")" = "a,b,c" ] || { echo "FAIL: param union ($(sort_csv "${AGG_PARAMS[$k]}"))"; fail=1; }
  # split: har+archive share a key -> confirmed (har present)
  is_confirmed "${AGG_TAGS[$k]}" || { echo "FAIL: split should be confirmed"; fail=1; }
  is_confirmed "archive js" && { echo "FAIL: archive/js only should be unverified"; fail=1; }
  # gf match: whole-path equality on normalized path
  GF_PATH["/api/users/{id}"]="idor"
  [ "${GF_PATH[$(norm_path 'https://app.example.com/api/users/42')]:-}" = "idor" ] || { echo "FAIL: gf path match"; fail=1; }
  if [ "$fail" -eq 0 ]; then echo "09 selftest: ALL PASS"; return 0; else echo "09 selftest: FAILURES ABOVE"; return 1; fi
}

# =====================================================================
parse_args() {
  local a
  while [ $# -gt 0 ]; do
    a="$1"
    case "$a" in
      --from) [ $# -ge 2 ] || { echo "--from requires a dir" >&2; exit 2; }; FROM_DIR="$2"; shift 2 ;;
      -o) [ $# -ge 2 ] || { echo "-o requires a dir" >&2; exit 2; }; OUT_DIR="$2"; shift 2 ;;
      --exact-scope) [ $# -ge 2 ] || { echo "--exact-scope requires a file" >&2; exit 2; }; EXACT_SCOPE_FILE="$2"; shift 2 ;;
      --scope-root) [ $# -ge 2 ] || { echo "--scope-root requires a domain" >&2; exit 2; }; SCOPE_ROOT_ARG="$2"; shift 2 ;;
      -x|--exclude) [ $# -ge 2 ] || { echo "$a requires an argument" >&2; exit 2; }; EXCLUDE_PATTERNS+=("$2"); shift 2 ;;
      --burp-sitemap) [ $# -ge 2 ] || { echo "--burp-sitemap requires a file" >&2; exit 2; }; BURP_SITEMAP="$2"; shift 2 ;;
      --merge-unverified) MERGE_UNVERIFIED=1; shift ;;
      --include-unconfirmed) INCLUDE_UNCONFIRMED=1; shift ;;
      --force) FORCE=1; shift ;;
      --only) [ $# -ge 2 ] || { echo "--only requires a phase" >&2; exit 2; }; ONLY="$2"; shift 2 ;;
      --dry-run) DRY_RUN=1; shift ;;
      -q) QUIET=1; shift ;;
      -h|--help) usage; exit 0 ;;
      --selftest) scope_setup_regex "example.com"; _selftest; exit $? ;;
      *) echo "unexpected argument: $a" >&2; usage >&2; exit 2 ;;
    esac
  done
  [ -n "$FROM_DIR" ] || { echo "--from is required" >&2; usage >&2; exit 2; }
  [ -d "$FROM_DIR" ] || die 2 "--from is not a directory: $FROM_DIR"
  if [ -n "$ONLY" ]; then
    case "$ONLY" in merge|vectors|variants|summary) ;; *) echo "invalid --only phase '$ONLY'" >&2; exit 2 ;; esac
  fi
}

set_paths() {
  [ -n "$OUT_DIR" ] || OUT_DIR="$FROM_DIR"
  case "$OUT_DIR" in /*) ;; *) OUT_DIR="$PWD/${OUT_DIR#./}" ;; esac
  OUT_DIR="${OUT_DIR%/}"
  ROOT="$OUT_DIR"
  EP_DIR="$ROOT/endpoints"
  LOG_DIR="$ROOT/logs"
  SUM_DIR="$ROOT/summaries"
  MERGED="$EP_DIR/merged_endpoints.txt"
  EP_NOPARAMS="$EP_DIR/endpoints_without_params.txt"
  FINAL="$EP_DIR/FINAL_ATTACK_VECTORS.txt"
  UNVERIFIED="$EP_DIR/attack_vectors_UNVERIFIED.txt"
  API_UNCONF="$EP_DIR/attack_vectors_API_UNCONFIRMED.txt"
  SUMMARY="$SUM_DIR/09.summary.txt"
}

do_dry_run() {
  say "DRY RUN -- zero network. from: $FROM_DIR  root: $ROOT"
  local f
  for f in endpoints/har_requests.txt enumeration/crawl/all_crawl_urls.txt enumeration/ffuf/ffuf_discovered_urls.txt enumeration/params/hidden_parameters_found.txt endpoints/if_out_filtered.txt urls/archive_scoped.txt; do
    say "  source $f: $([ -s "$FROM_DIR/$f" ] && count_lines "$FROM_DIR/$f" || echo 0) line(s)"
  done
  say "  burp-sitemap: ${BURP_SITEMAP:-none}"
  say "  outputs: merged_endpoints.txt, endpoints_without_params.txt, FINAL/UNVERIFIED/API_UNCONFIRMED"
}

main() {
  parse_args "$@"
  init_colors
  set_paths

  if [ -n "$EXACT_SCOPE_FILE" ]; then scope_setup_exact "$EXACT_SCOPE_FILE" || die 2 "bad scope file"
  elif [ -s "$FROM_DIR/scope_exact.txt" ]; then scope_setup_exact "$FROM_DIR/scope_exact.txt" || die 2 "bad scope_exact.txt"
  elif [ -n "$SCOPE_ROOT_ARG" ]; then scope_setup_regex "$SCOPE_ROOT_ARG"
  elif is_hostname "$(basename "$FROM_DIR")"; then scope_setup_regex "$(basename "$FROM_DIR")"
  else die 2 "cannot determine scope: pass --scope-root or --exact-scope"; fi

  if [ "$DRY_RUN" -eq 1 ]; then do_dry_run; exit 0; fi

  mkdir -p "$ROOT" "$EP_DIR" "$LOG_DIR" "$SUM_DIR" || die 2 "cannot create $ROOT"
  LOG_FILE="$LOG_DIR/09.run.log"; : >> "$LOG_FILE"; LOG_READY=1
  printf '\n===== 09-attack-vector-builder.sh %s run started %s =====\n' "$VERSION" "$(date '+%Y-%m-%d %H:%M:%S')" >> "$LOG_FILE"
  local l; for l in ${PRELOG[@]+"${PRELOG[@]}"}; do printf '%s\n' "$l" >> "$LOG_FILE"; done
  log "from: $FROM_DIR | scope: $SCOPE_MODE/$SCOPE_ROOT | root: $ROOT"

  phase_merge
  phase_vectors
  phase_variants
  local ONLY_SAVE="$ONLY"; ONLY=""
  phase_summary
  ONLY="$ONLY_SAVE"
  exit 0
}

main "$@"
exit 0
