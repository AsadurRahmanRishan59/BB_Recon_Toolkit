# BUILD_LOG.md

Append-only build journal for the Bug Bounty Recon Toolkit. One section
per phase gate: what was built, what tests passed, tool-version issues,
and any deviation from spec with its reason. Resolved ambiguities live in
`DECISIONS.md`.

---

## PHASE 0 — RECONCILIATION

### Reading
- Read the full spec (`Bug Bounty Recon Toolkit — Build Specification
  (rev. 2).md`, 839 lines) end to end.
- Read all six existing files in full: `reconlib.sh` (499 lines),
  `recon.sh` (1162), `archive_recon.sh` (351), `jsrecon.sh` (611),
  `run_all.sh` (173), `keycheck.sh` (431).
- The `Findings Report ...md` named in the prompt is **absent** from the
  directory — proceeded from the rev. 2 spec (the source of truth). See
  DECISIONS (u).

### Environment report (build host)
Host: Windows 11 Pro (10.0.26200); shell is **GNU bash 5.3.15 (Cygwin
x86_64)**; also PowerShell. Date 2026-11-28.

Core / scripting:
| Tool | Status | Notes |
| --- | --- | --- |
| bash | ✅ 5.3.15 (cygwin) | fine for all scripts |
| jq | ❌ MISSING | pinned core (§6). Affects 02 (has fallback), 05 parse_har (core), 07 result arrays (core), 01/03 JSON. See DECISIONS (o) |
| whois | ❌ MISSING | 01 verify_owner source 1 → skips cleanly. DECISIONS (t) |
| openssl | ✅ 3.5.7 | 01 verify_owner TLS source works |
| python3 | ⚠️ STUB | `python3` is a non-functional Windows Store alias |
| python | ✅ 3.12.10 | real Python 3 → used by 09 --burp-sitemap. DECISIONS (l) |
| curl | ✅ (mingw64) | fetch_url, 10's key checks |
| sed/awk/grep | ✅ | GNU |
| mktemp/comm/paste/xargs/find/date | ✅ | present |
| md5sum/sha1sum | ✅ | 05 uses sha1sum for hash12. DECISIONS (m) |
| bc | ❌ MISSING | rate_sleep → flat 1 s fallback; integer math elsewhere. DECISIONS (n) |
| shellcheck | ❌ MISSING | cannot run shellcheck; use `bash -n` for every script |

Recon tools (per the prompt's list) — **all MISSING** on this host (none
installed; do not install): amass, subfinder, assetfinder, findomain,
httpx, naabu, dnsx, katana, ffuf, arjun, gotator, gowitness, cewl,
js-beautify, gf, asnmap, metabigor, subjs, waymore, x8, aws, gau,
waybackurls, linkfinder, secretfinder.

SecLists / PSL:
- `SECLISTS_DIR` unset; `/opt/SecLists` absent → preflight will warn for
  wordlist-dependent phases (02 brute/permute, 07, 08 x8).
- `/usr/share/publicsuffix/public_suffix_list.dat` absent → 01/00
  `public_suffix_root` uses the documented heuristic fallback (spec §5,
  01), which is spec-correct behavior, not a defect.

### Consequence for the gates (Phase 0 step 4)
Because every external recon tool is absent, the **tool-independent**
verifications — `reconlib.sh --selftest`, each script's `--selftest`
(00/01/09/10), `bash -n` on every script, and the `--dry-run` smoke tests
(made report-only at preflight, DECISIONS (k)) — are the gates that pass
here and are the toolkit's safety-critical unit tests. Smoke tests that
genuinely exercise an absent tool (04 default collect, 05 HAR parse
without jq, 07/08 actual fuzzing, 10 live key check) cannot fully run on
this host; each such case is a recorded **environment limitation**, not a
toolkit bug, and its logic is verified by `--selftest` / `bash -n` /
`--dry-run` / targeted function tests instead. This matches the prompt's
rule: "a required tool is missing → note it, that's a real finding, not a
blocker."

### Gate 0 — PASS
- `DECISIONS.md` exists with entries a–j resolved plus new gaps k–v.
- `BUILD_LOG.md` has the environment report (this section).

---

## PHASE 1 — RENAME PASS

### Built
- **reconlib.sh rewritten to v2.0.0** (the shared foundation every script
  depends on), adding the full spec function set while preserving the
  existing good logic:
  - `SCRIPT_ID` plumbing; markers/logs namespaced `logs/<NN>.<phase>.done`
    via `_marker()`, used by `resume_ok`/`begin_phase`/`mark_done`.
  - New: `slug` (DECISIONS d), `public_suffix_root` + `_psl_root`
    (PSL algo w/ heuristic fallback), `scope_setup_cidr`, `scope_resolve`
    (§5.0.3 order 1–3), cidr branch in `host_in_scope`, `confirm_yn`,
    `confirm_typed` (§5.0.4), `need_tools core|source` (§5.0.2 preflight),
    `is_hostname`, `die [code]`.
  - `fetch_url` upgraded: leading `--no-headers`/`--third-party` opts,
    `HEADERS_ALLOWED` gating, `DRY_RUN` no-op, run-wide `NO_HEADERS`.
  - `build_headers` honors `--no-headers`; `redact_text` now also applies
    the Bearer-token and 32+char-run text rules (§5.0.6).
  - `--selftest` expanded to assert: header parse + **collision** (temp
    headers.conf), redaction (name + text), all three scope modes incl.
    **cidr**, `-x` glob/literal-IP/CIDR, CIDR math, `slug`,
    `public_suffix_root`, and **marker skip logic**.
- **Renames (mv):** recon.sh→02-subdomain-recon.sh;
  archive_recon.sh→04-archive-url-recon.sh;
  jsrecon.sh→05-har-js-endpoint-recon.sh;
  run_all.sh→00-pipeline-runner.sh; keycheck.sh→10-secret-key-validation.sh.
- **Five forwarding stubs** written at the old names (§6 template), each
  printing the rename notice and `exec`-ing the new script.
- **SCRIPT_ID wired** into all five renamed scripts. 04/05/10 source
  reconlib and use its NN-prefixed markers directly. 02 is still
  standalone (full reconlib conversion deferred to its Phase-2 rewrite);
  its own `resume_ok`/`begin_phase`/`mark_done` were changed to the
  `logs/<SCRIPT_ID>.<phase>.done` form via a local `_marker()`.
- 00's internal `RECON_SH`/`ARCHIVE_SH` paths repointed to the new
  filenames (its full rewrite is Phase 2).

### Bug fixed during this phase
- `cidr_bounds` emitted no trailing newline, so `read lo hi < <(cidr_bounds)
  || continue` in `exclude_match` treated the EOF as failure and skipped
  the `-x` CIDR branch (caught by the new selftest). Changed its `printf`
  to end with `\n`.

### Tests (Gate 1)
- `bash reconlib.sh --selftest` → **ALL PASS**.
- `bash -n` on all 11 files (6 new-named + reconlib + 5 stubs, less overlap)
  → all OK.
- Stub forwarding verified (each old name prints the notice and forwards).
- Behavioral smokes to prove NN markers + rename integrity:
  - 05 `-t example.com --har fake.har --no-maps` → exit 0, created
    `notes.md`, wrote marker `05.merge_sources.done` (NN prefix confirmed).
  - 04 `example.com` default mode → exit 0, zero target traffic. No markers
    because all 3 archive source tools are absent → clean skip (DECISIONS
    h); Phase 2 adds the preflight that turns all-sources-missing into
    exit 2 (then this host's 04 real-run smoke is an env limitation — its
    logic will be verified via `--only scope`/`--only split` on seeded
    input).
  - 10 fake GitHub-token file, non-interactive, no `--yes` → exit 0, wrote
    `key_status.txt`, zero network (per-type confirm read EOF → skipped).
  - 02/00/04 `-h` print usage (internal "Usage:" banners still show old
    names — cosmetic, fixed in each script's Phase-2 rewrite).

### Deviations / notes
- New phases NOT added (per Phase-1 scope). 02's exact-scope filename
  guard, three-round probe, permute/brute/crawl_subs, and 00's
  include-cloud/keywords-map are Phase-2 work.
- shellcheck unavailable on this host → `bash -n` is the syntax gate.

### Gate 1 — PASS (reconlib selftest ALL PASS; renames + stubs + marker
plumbing verified; all scripts parse).

---
## PHASE 2 — MODIFIED SCRIPT FEATURES (04, 05, 02, 00)

### 04-archive-url-recon.sh (rewritten v2.0.0)
- `-o` is now the **target root** (§5.0.1); writes `urls/…`, `logs/04.*`,
  `summaries/04.summary.txt`.
- Exact `gau --subs --providers wayback,commoncrawl,otx,urlscan`; waymore
  `-i -mode U`; `urls/raw/{gau,waybackurls,waymore}.txt` → `all_raw.txt`.
- **IP/CIDR target → exit 2** (§5.0.8). Scope resolution §5.0.3 (exact file
  / target-root scope_exact.txt / regex). **Unverified-candidates guard**.
- Preflight (phase-aware): collect = multi-source {gau,waybackurls,waymore};
  all missing → exit 2 only when collect will run. verify source {httpx,curl}.
- verify records `<status>\t<URL>` for 2xx/3xx/401/403/405; **scope
  confirmation** (confirm_yn) before the first target request; `--yes` skips.
- scope strips fragments before filtering; split classifies JS by the path
  **before `?`** (`.js`/`.mjs`).
- **Tests:** `bash -n` OK. Default run → preflight exit 2 (archive tools
  absent here — env limit). IP target → exit 2. Guard → exit 2 on wrong
  name. `--only scope`/`--only split` on seeded `all_raw.txt`: fragment
  stripped, out-of-scope `other.com` → `archive_discarded.txt`, `bundle.mjs?v=2`
  → JS. All correct.

### 05-har-js-endpoint-recon.sh (rewritten v2.0.0)
- Added `--from <dir>` (reads `urls/js_urls.txt`+`other_urls.txt`; HAR-only
  fallback with warning); mutually exclusive with `--archive-*` pair.
  Dropped the non-spec `--archive-urls`.
- `-t` scope fallback (§5.0.3): regex only if `-t` is a hostname, else
  `--exact-scope`/`scope_exact.txt` required → exit 2. Unverified guard.
- **`endpoints/har_requests.txt`** now true RF (`METHOD url [p1, p2]`) with
  params = query names + form field names + top-level JSON body keys (jq).
- `js/urls.txt` + `endpoints/url_pool.txt` are plain scope-filtered URL
  lists (§3.2). `js/url_map.txt` = `<hash12>\t<url>`, **hash12 = first 12
  of sha1** (DECISIONS m). `js/files/<hash12>.js.src/.js/.js.map`.
- `har/*.har` copied **chmod 600**. check_maps reads the `sourceMappingURL=`
  comment and resolves it. `run_linkfinder`/`run_secretfinder` wrappers
  (§5.0.10). if_out_filtered noise filter extended (data:, MIME, w3.org,
  localhost). gf pattern set fixed to {idor,ssrf,sqli,xss,redirect,lfi,rce,
  **ssti**} over url_pool ∪ if_out_filtered. secrets prefixed `<js_url>\t`.
  Summary → `summaries/05.summary.txt`.
- Preflight: jq is **core** for parse_har when a HAR is given.
- **Tests:** `bash -n` OK. `--har` + no jq → preflight exit 2 (env limit;
  jq is pinned core and no non-bash fallback is allowed, Rule 3). Logic
  verified without jq/network via `--only`: merge → `js/urls.txt` (other.com
  dropped), `url_pool.txt` correct; `notes_template` → notes.md;
  `summary` → `summaries/05.summary.txt`. sha1 hash12 confirmed.

### 02-subdomain-recon.sh (rewritten v2.0.0; now sources reconlib)
- New phase order with per-round markers: subs → probe_1 → permute → brute
  → probe_2 → crawl_subs → probe_3 → screens → ports → nmap → summary;
  `--only probe` aliases probe_3.
- New phases: permute (gotator, 250k cap), brute (CeWL+SecLists+optional,
  dnsx with `-wd` or the two-pass wildcard method), crawl_subs (katana +
  `run_subjs` + `run_golinkfinder`, hostnames only). Three httpx rounds,
  each re-reads unique.txt (skips re-probe when unchanged).
- §3 dir contract (subdomains/{raw,history}, urls, wordlists, screenshots,
  ports, scans, summaries, logs). `amass_raw.txt` = unfiltered union;
  `unique.txt` scope-filtered + apex. summary: diff `+ host`/`- host` vs
  newest `history/unique.<UTC>.txt` then new snapshot.
- `--dry-run` (the smoke test); `--fast` rates per §4.1 + typed `FAST`;
  CIDR >1024 → exit 2; `-d` → naabu `-p 1-10000`. Exact-scope copied to
  `scope_exact.txt` (conflict → exit 2); unverified guard; scope confirm.
- **Tests:** `bash -n` OK. `--dry-run` across domain/wildcard/CIDR/exact →
  plan printed, **only `logs/02.run.log` written, zero network**. Exact-mode
  `--only subs` seeds unique.txt from scope; scope_exact.txt copied;
  conflict guard → exit 2. `--only summary` diff → `+ a.example.com` /
  `- d.example.com`; `summaries/02.summary.txt` correct.

### 00-pipeline-runner.sh (rewritten v2.0.0; sources reconlib)
- Required positional `<scope_file>`; `--exact` (groups lines by
  `public_suffix_root`, one shared `scope_exact.txt` + one 02/04 run per
  root); `-o <base>` default `./recon_target`, passes `-o <base>/<slug>`.
- `--include-cloud` with 3-step keyword rule (`--keywords-map` CSV RFC4180
  / global `-k` / derive); IP/CIDR + cloud w/o keyword → **exit 2 pre-batch**.
- §4.3 forwarding table implemented (02/04/03; `--no-ports/-screens/-nmap`
  → `-p/-s/-n`; `--verify`→04; `--rate` to 04/03 not 02; `-x`, headers,
  `--force`, `-q`, `--yes`). 04 skipped for IP/CIDR. Per-target failures
  logged to `batch_summary.txt`, never abort the batch; `pipeline.log`
  concatenates child logs. `--dry-run` prints the plan, no child invoked.
- `--selftest` (keyword derivation, CSV parse incl. quoted fields, exact
  root grouping). **`--include-noisy` (07) typed-count confirmation is a
  stub here — wired in Phase 4** per the build order.
- **Tests:** `bash -n` OK. `--selftest` ALL PASS. Dry-run regex + exact
  modes print the full per-target plan; exact mode grouped
  app/api.example.com → example.com and shop.other.co.uk → other.co.uk;
  IP target → "04 skipped"; IP+cloud w/o keyword → exit 2.

### Gate 2 — PASS
- 04: logic verified via --only (archive tools + jq absent here limit the
  full default-mode smoke; documented env limitation).
- 05: logic verified via --only (jq absent limits the HAR smoke; documented).
- 02: `--dry-run` smoke passes; non-network logic verified.
- 00: `--selftest` ALL PASS; `--dry-run` smoke passes.
- No script exceeded the 3-attempt fix limit.

---
## PHASE 3 — BUILD 01-company-asset-discovery.sh (new, v1.0.0)

- Sources reconlib. SCRIPT_ID=01; markers/log/outputs under its own `-o`
  dir (default `./company-discovery-<company_slug>`). Confirms scope: no.
- Phases asn → free_sources → paid_sources → consolidate → verify_owner →
  ip_recon → summary (ip_recon after verify_owner, verified ranges only).
- **verify_owner implemented exactly**:
  - `norm_tokens` = N(): lowercase → non-[a-z0-9]→space → tokenize →
    iterative trailing-suffix strip over {inc,ltd,llc,corp,corporation,co,
    us,usa,group,holdings}, never empty (all-suffix keeps original).
  - `match_rule`: shared whole token length ≥4 not in the generic set.
  - Three independent sources: `vo_whois` (Registrant/Admin Organisation,
    privacy/redacted → no match), `vo_tls` (`openssl s_client -connect D:443
    -servername D`, parse `O=`, retry `www.D` once), `vo_asn` (dnsx A →
    `cidr_for_ip` in network_ranges → ASN org match). Independence note in
    header (source 3 only corroborates). Verdict PASS(≥2)/PARTIAL(1)/FAIL(0);
    writes `verified_candidates.txt`, `unverified_candidates.txt`
    (`<domain>\t<PARTIAL|FAIL|FROM_IP>`), `verification_report.tsv`,
    `verified_ranges.txt`.
- `run_asn_org` wrapper (amass intel -org → asnmap -org → metabigor
  fallback) → `asn_list.txt` (AS\torg), `network_ranges.txt` (cidr\tAS).
- free_sources crt.sh + printed manual dorks/reverse-WHOIS; paid_sources
  SecurityTrails/Shodan/Censys/GitHub (each skipped if its env var unset).
  consolidate → `public_suffix_root` → candidate_root_domains.txt.
- ip_recon (E2): typed IP-count confirmation (`confirm_typed`,
  `--confirm-count` for non-TTY), `--ip-max` guard, fixed ports
  80/443/8080/8443, nmap -sn → naabu → httpx -tls-grab → dnsx; roots from
  IPs appended to unverified_candidates.txt as `<root>\tFROM_IP`.
- `company_slug` (runs of non-alnum → single `-`, trimmed).
- `--dry-run` (prints every phase/tool/API, zero network); `--selftest`.
- **Bug caught by selftest:** my test wrongly expected `N('Foo-US LLC')`
  = "foo us"; since `us` and `llc` are both suffixes, correct output is
  "foo". Fixed the test (implementation was right).
- **Tests (Gate 3):** `bash -n` OK. `--selftest` ALL PASS (N(), match rule,
  company_slug, public_suffix_root, cidr lookup). `-k "Example Corp"
  --dry-run` → zero network, **no files/dir created**. `--only consolidate`
  on seeded sources → roots example.com / example.co.uk / other.net.

### Gate 3 — PASS (dry-run zero network; selftest ALL PASS).

---
## PHASE 4 — 00 CONFIRMATION + BUILD 03

### 4a. 00 --include-noisy typed-count confirmation
- Added `--confirm-count` parsing; replaced the Phase-2 stub
  `noisy_batch_confirm` with the real §5.0.4 flow: prints
  "This batch will run ffuf against N targets." and requires the user to
  type N (N = number of units). `confirm_typed` enforces that `--yes` does
  NOT skip it and that non-TTY needs `--confirm-count N` equal to N.
- **Tests (fake 07 stub, echo-only):** `--dry-run --include-noisy` prints
  the planned 07 lines and does NOT prompt. Non-TTY `--yes --confirm-count 5`
  (N=2) → "does not match the required answer '2'" → exit 2. Non-TTY
  `--yes --confirm-count 2` → runs the fake 07 per target with
  `--from <outroot> --confirm-noisy`. Stub removed afterward.

### 4b. 03-cloud-asset-recon.sh (new, v1.0.0)
- Phases amass_cloud → dnsx_cloud → bucket_perm → katana_cloud → summary.
- `--from` validated first (non-dir → exit 2). Standalone-safe: with no
  `--from` data, amass/dnsx/katana skip cleanly and only bucket_perm runs;
  neither `--from` nor a keyword → exit 2. 03 never derives keywords.
- amass_cloud greps `amass_raw.txt`; dnsx_cloud is the authoritative CNAME
  source over `unique.txt`; both tag `referenced`.
- bucket_perm (E3): candidate gen = each keyword plus `K S A` / `A S K`
  over 42 affixes × 4 separators; `-x` removed; dedup; >10000 → exit 2.
  Per-provider validation (S3-style 3–63 `[a-z0-9.-]`; Azure 3–24 `[a-z0-9]`
  with separators removed). y/N E3 gate stating 3P infra / unrelated-party
  risk / no download. Probes S3/GCS/DO/Backblaze/Wasabi/Firebase (S3-style)
  and Azure (DNS-resolve then container list); R2 not probed by name. Status
  mapping listable / exists-not-listable / not-found / error:<code|timeout>;
  `not-found`/`error` only in `bucket_probe_all.tsv`, existing buckets also
  in `cloud_assets_found.txt`. **Never downloads**; filenames extracted from
  the listing, sensitive ones flagged (`FLAG_RE`); listables annotated to
  confirm ownership.
- katana_cloud: **`-do`-independent design** — scope-confirmed, runs
  `katana -d 3 -jc -cs <regex> -sr -srd <tmp>` (local response storage),
  greps the stored files for provider patterns, deletes the tmp dir.
  Headers only here (never to cloud providers).
- `-o` standalone default `./recon_target/cloud-<kw>`; with `--from`,
  defaults to it. `--dry-run` prints providers + candidate count, zero
  requests.
- **Tests (Gate 4):** `bash -n` OK. `--dry-run -k example` → zero requests,
  **no files**, 337 candidates (1 + 42×4×2). No `--from`/no `-k` → exit 2.
  `--from` non-dir → exit 2.

### Gate 4 — PASS
- 00 `--dry-run` works; `--include-noisy` fails on wrong count, succeeds on
  correct count (fake 07 stub); 03 `--dry-run -k example` sends zero requests.

---
## PHASE 5 — BUILD 06, 07, 09, 08, 10 (build order per §8)

### 06-site-crawl-recon.sh (new, v1.0.0)
- Phases seed → crawl → headless(--headless) → golinkfinder → consolidate
  → summary. seed = 02's alive_urls scope-filtered (missing → exit 2).
- crawl: `katana -d 5 -jc -kf robotstxt,sitemapxml -cs <scope> -c 10 -p 10
  -timeout 30 -retry 2 -rl <rate>` (--rate→-rl). headless adds `-hl`
  (+`-no-sandbox` as root). golinkfinder over in-scope .js/.mjs from the
  crawl (relative resolved against JS origin). consolidate tags
  [katana]/[katana-headless]/[golinkfinder]/[archive]; **archive merged,
  never fetched**. `run_golinkfinder` wrapper. `-o` defaults to `--from`.
- **Tests:** `bash -n` OK. `--dry-run --from` prints seed (2) + archive (1)
  counts, zero files. `--only consolidate` tags correctly; archive merged,
  out-of-scope dropped.

### 07-endpoint-bruteforce.sh (new, v1.0.0)
- Phases dir_fuzz → file_fuzz → api_fuzz → summary. **`--confirm-noisy`
  required** (exit 2 without it, except `--dry-run`). ffuf per base URL:
  `-t 10 -rate <rate> -timeout 10 -maxtime 3600 -ac -of json -s`, `-fs`
  only if given, `-fc 404` dropped. dir=raft-large-directories (-mc …405),
  file=raft-large-files (no 405), api=B/FUZZ + B/api/FUZZ (-mc …405,500).
  `--exclude-path` glob removes words (`/<word>`, `*` across `/`) before
  fuzzing and filters result URLs after. Outputs per-host raw JSON,
  `{dir,file,api}_fuzz_results.json` (jq -s), `ffuf_discovered_urls.txt`.
- **Tests:** `bash -n` OK. `--dry-run` prints hosts/wordlists/flags/mc.
  No `--confirm-noisy` (non-dry) → exit 2. exclude-path glob verified
  (`/admin*` drops admin + admin/users).

### 09-attack-vector-builder.sh (new, v1.0.0) — highest-risk logic
- Phases merge → vectors → variants → summary. Sources per §5,09 table
  with exact tags (har/crawl/js/ffuf/params/archive/burp; `[archive]` in
  all_crawl_urls ignored). `normalize_url` (lowercase scheme+host, drop
  default port+fragment, sort query), dedup key (METHOD, normalized URL)
  with **union of tags+params**, `norm_path` (digit/UUID → {id}) for gf
  whole-path equality. Split confirmed={har,crawl,ffuf,params,burp} →
  FINAL; archive/js-only → UNVERIFIED. Variants: confirmed GET on api/v[0-9]
  paths with no non-GET twin → POST/PUT/DELETE/PATCH → API_UNCONFIRMED
  (warning suffix). `params` annotated `| confirmed=endpoint` (DECISIONS i).
  `endpoints_without_params.txt` = confirmed GET, no params/query.
  `--burp-sitemap` via python3/python xml.etree (DECISIONS l). `--selftest`.
- **Tests (5c + 5e):** `bash -n` OK. `--selftest` ALL PASS. Merge against a
  fabricated tree: `/users?a=1&b=2` and `?b=2&a=1` **merged to one line**
  `src=archive,har [a, b]`; `gf=idor` via `/api/items/{id}`; `[archive]` in
  all_crawl ignored; params → `confirmed=endpoint`; out-of-scope dropped;
  endpoints_without_params = confirmed GET/no-param only. Full run: 7 FINAL,
  3 UNVERIFIED (archive/js-only), 4 API_UNCONFIRMED (GET /api/items/42
  variants). **End-to-end 09→08→09** chain verified: a param found by 08 on
  a parameter-free endpoint moves it into FINAL as `src=har,params |
  confirmed=endpoint`.

### 08-param-discovery.sh (new, v1.0.0)
- Phases arjun_pass → x8_pass(--x8) → summary. `--from` reads 09's
  `endpoints_without_params.txt` (absent → exit 2); `--input` requires
  `--exact-scope`/`--scope-root`; the two are mutually exclusive.
  `--methods` GET default; POST/JSON need `--confirm-post`. `--max-endpoints`
  (200) guard → exit 2. arjun `-u -m --stable -d <D> -oJ` with
  D=0 if rate≥5 else ceil(1/rate); `run_x8` wrapper (delay 1000/rate,
  burp-parameter-names.txt). Output `hidden_parameters_found.txt`
  (`METHOD url?p1&p2`). No `--dry-run` (guarded by --max-endpoints).
- **Tests:** `bash -n` OK. Consumes 09's endpoints_without_params.txt
  (4 endpoints). `--input` smoke writes the outfile; out-of-scope dropped.
  Guards: input-without-scope, POST-without-confirm-post, from+input,
  max-endpoints all → exit 2. Fresh-run truncation fix applied.

### 10-secret-key-validation.sh (rewritten v2.0.0)
- `--program-policy-ack` required before classify (absent → exit 2). The
  nine exact regexes (AKIA/40-char secret/stripe/AC SID/32-hex token/
  SG/xox/gh/AIza). **5-line pairing window** for AWS (AKIA↔secret) and
  Twilio (AC↔token); Twilio token requires 'token' on its own or the
  preceding line (DECISIONS f). Classification reads the value part (after
  the tab). Google check uses the real **discovery-document endpoint** with
  the restriction caveat on every row. TSV `key_status.txt`. Masking
  `****<last4>`. `--yes` skips per-type y/N but not the ack/selection.
  `--selftest`.
- **Tests:** `bash -n` OK. `--selftest` ALL PASS (all 9 regexes + AWS/Twilio
  pairing + negatives: lone 32-hex and lone 40-char don't classify). No
  ack → exit 2. **Live smoke:** fake ghp_ token → DEAD (http_401), masked,
  TSV, no error. (nameref-collision bug in `_pair_within5` fixed; my
  selftest fixtures had wrong lengths — corrected, regexes were right.)

### Gate 5 — PASS
- Every script `bash -n` OK (17 files incl. stubs). Selftests ALL PASS
  (reconlib, 00, 01, 09, 10). 09 merge/split and the 09→08→09 three-way
  split verified on fabricated inputs. Tool-dependent fuzz/crawl/probe
  phases are limited only by the absent tools on this host (documented),
  with their pure logic unit/▸dry-run tested.

---
## FINAL REPORT

### Files created / modified
**Library + scripts (all executable):**
- `reconlib.sh` — rewritten v2.0.0 (SCRIPT_ID markers, full function set, selftest).
- `01-company-asset-discovery.sh` — NEW v1.0.0.
- `02-subdomain-recon.sh` — renamed from recon.sh, rewritten v2.0.0 (sources reconlib).
- `03-cloud-asset-recon.sh` — NEW v1.0.0.
- `04-archive-url-recon.sh` — renamed from archive_recon.sh, rewritten v2.0.0.
- `05-har-js-endpoint-recon.sh` — renamed from jsrecon.sh, rewritten v2.0.0.
- `06-site-crawl-recon.sh` — NEW v1.0.0.
- `07-endpoint-bruteforce.sh` — NEW v1.0.0.
- `08-param-discovery.sh` — NEW v1.0.0.
- `09-attack-vector-builder.sh` — NEW v1.0.0.
- `10-secret-key-validation.sh` — renamed from keycheck.sh, rewritten v2.0.0.
- `00-pipeline-runner.sh` — renamed from run_all.sh, rewritten v2.0.0.

**Forwarding stubs (old names, §6 template):** `recon.sh`, `archive_recon.sh`,
`jsrecon.sh`, `run_all.sh`, `keycheck.sh`.

**Docs:** `README.md` (NEW, §7 11 sections incl. install block), `DECISIONS.md`,
`BUILD_LOG.md`.

### Gate results
- Gate 0 PASS — DECISIONS.md (a–j + k–v) + environment report.
- Gate 1 PASS — reconlib `--selftest` ALL PASS; renames + stubs + NN markers.
- Gate 2 PASS — 04/05/02/00 feature work; 02 `--dry-run` + 00 `--selftest`
  smokes pass; 04/05 logic verified via `--only` (tool/jq limits documented).
- Gate 3 PASS — 01 `--dry-run` zero network; `--selftest` ALL PASS.
- Gate 4 PASS — 00 `--include-noisy` typed-count (fake 07 stub) correct;
  03 `--dry-run` zero requests.
- Gate 5 PASS — 06/07/08/09/10 built; selftests (reconlib/00/01/09/10) ALL
  PASS; 09 merge + 09→08→09 three-way split verified on fabricated inputs;
  10 live smoke DEAD(401).
- Final: 17 files `bash -n` OK.

### Tool-version / environment issues (build host: Cygwin bash 5.3 on Win11)
- **All external recon tools absent** (amass/subfinder/httpx/naabu/dnsx/
  katana/ffuf/arjun/gotator/gowitness/cewl/js-beautify/gf/asnmap/metabigor/
  subjs/waymore/x8/aws/gau/waybackurls/linkfinder/secretfinder) — the
  tool-invocation phases could not be exercised live; their pure logic was
  verified via `--selftest`, `--dry-run`, `--only` on seeded inputs, and
  targeted function tests.
- `jq` absent → 05 `parse_har` is core and exits 2 when a HAR is given
  (documented env limitation; Rule 3 forbids a python HAR fallback).
- `python3` is a Store stub; `python` is real Python 3.12 → 09 selects it for
  `--burp-sitemap` (DECISIONS l).
- `bc` absent → `rate_sleep` uses a flat-1s fallback; all other rate math is
  integer (DECISIONS n). `whois` absent → 01 WHOIS source skips cleanly.
- `shellcheck` absent → `bash -n` is the syntax gate.
- SecLists / PSL absent → wordlist phases warn; `public_suffix_root` uses the
  spec heuristic (spec-correct).

### Spec gaps resolved
See DECISIONS.md a–v. Operator resolutions a–j used as given; new gaps k–v
(dry-run preflight is report-only; python3→python; sha1 hash12; bc/jq/whois
env; 01 markers; §4.1 rate authority; 02 `-d`→`-p 1-10000`; NN summary/log
naming; absent Findings Report; 00 exact grouping via public_suffix_root).

### Deviations from spec (with reason)
- **02 `--fast` naabu rate = 500** (§4.1), not the pre-rename recon.sh's 1000;
  **gowitness `--delay 1`**, not 0. §4.1 is the single source of truth for
  rates (DECISIONS q).
- **02 `-d/--deep` → naabu `-p 1-10000`** per §5,02 (dropped the pre-rename
  top-5000-frequency-list approach) (DECISIONS r).
- **05 hash12 = sha1** (§3.2), replacing jsrecon.sh's md5 (DECISIONS m).
- **Dropped 05's non-spec `--archive-urls`** single-file flag and the
  inline-HAR-body/`js/inline` optimization (not in §3.2); kept to the exact
  registry outputs.
- **`--dry-run` preflight is report-only** (no exit 2 on missing tools), so
  dry-run smokes complete on any host; real runs still exit 2 on a missing
  core tool (DECISIONS k).
- No function the spec says to implement was stubbed. Where a wrapper needs a
  missing tool, it warns/skips and the fact is logged (not faked), per Rule 2.

### Stop-and-report conditions
None hit. No smoke test failed after 3 attempts; no genuine spec contradiction;
no missing tool blocked a whole phase (dry-run/selftest/`--only` paths cover
the tool-independent logic, and tool-dependent phases degrade with a warning
or a documented exit 2).

### Build complete.
