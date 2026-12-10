# Bug Bounty Recon Toolkit

A bash reconnaissance toolkit for **authorized bug bounty testing only**. It
starts from a company name, a root domain, or an exact in-scope asset list and
carries it through passive discovery, live probing, archive mining,
JS/endpoint extraction, cloud checks, crawling, brute-forcing, and attack-
vector consolidation — ending in a file you test by hand in Burp. It is **not**
a vulnerability scanner: it organizes attack surface; humans find the bugs.

> Only run this against assets that are in scope for a program you have joined.
> Unauthorized scanning is illegal in most jurisdictions.

---

## 1. Overview

**Scope-first.** Every request to a host that is (or could become) part of the
target is preceded by a `host_in_scope` check. The only exceptions are four
named, gated steps:

| ID | Where | What happens | Gate |
| --- | --- | --- | --- |
| **E1** | `01` `verify_owner` | WHOIS + DNS + a TLS:443 handshake (cert read only) to *candidate* domains | read-only; 01's own invocation |
| **E2** | `01` `ip_recon` | ping / 4-port scan / HTTP GET / DNS on IPs in *verified* ranges | typed IP-count confirmation |
| **E3** | `03` `bucket_perm` | anonymous list-only GETs to third-party cloud endpoints for *guessed* bucket names | y/N confirmation; never downloads |
| **E4** | `10` | authenticated read-only calls to a candidate key's **own** service | per-type confirm + `--program-policy-ack` |

**Observation vs. interaction.** Passive collection (archives, CT logs, search
APIs) never touches the target. Anything that contacts the target, a candidate,
or a third party on the target's behalf is gated as above.

**Opt-in for noisy steps.** Directory brute-forcing (`07`), cloud bucket
probing (`03`), archive verification and dead-link checks (`04 --verify`,
`04 --fetch-archive`), permutation/brute
subdomains (`02 --permute`/`--brute`), `--fast`, headless crawl (`06
--headless`), non-GET param discovery (`08`), and credential validation (`10`)
never run by default. Moderately active `02` steps (httpx, gowitness, naabu,
nmap -sV) **do** run by default at conservative rates; opt out with
`-s`/`-n`/`-p` (and `00`'s `--no-screens`/`--no-nmap`/`--no-ports`).

**Never auto-escalate.** A discovered *candidate* is never treated as confirmed
scope. Scripts propose; humans confirm.

---

## 2. Prerequisites

### Install block

Core / scripting:
```bash
sudo apt install -y jq whois openssl curl python3 bc
# SecLists (set SECLISTS_DIR or install to /opt/SecLists)
sudo git clone --depth 1 https://github.com/danielmiessler/SecLists /opt/SecLists
# Public Suffix List (optional; a heuristic is used if absent)
sudo apt install -y publicsuffix   # provides /usr/share/publicsuffix/public_suffix_list.dat
```

ProjectDiscovery + Go tools:
```bash
go install -v github.com/projectdiscovery/subfinder/v2/cmd/subfinder@latest
go install -v github.com/projectdiscovery/httpx/cmd/httpx@latest
go install -v github.com/projectdiscovery/naabu/v2/cmd/naabu@latest
go install -v github.com/projectdiscovery/dnsx/cmd/dnsx@latest
go install -v github.com/projectdiscovery/katana/cmd/katana@latest
go install -v github.com/projectdiscovery/asnmap/cmd/asnmap@latest
go install github.com/tomnomnom/assetfinder@latest
go install github.com/tomnomnom/waybackurls@latest
go install github.com/tomnomnom/gf@latest           # + install ~/.gf pattern files
go install github.com/lc/gau/v2/cmd/gau@latest
go install github.com/lc/subjs@latest
go install github.com/sensepost/gowitness@latest
go install github.com/ffuf/ffuf/v2@latest
go install github.com/j3ssie/metabigor@latest
# gotator, GoLinkfinderEVO, findomain: see each project's releases
```

Python / other:
```bash
pipx install arjun
pip install waymore
cargo install x8
sudo apt install -y amass nmap cewl
npm install -g js-beautify
# LinkFinder + SecretFinder: clone the repos, or pip install linkfinder secretfinder
# aws CLI v2 (10 only): https://aws.amazon.com/cli/
```

### Version pins (flags target these)
`amass v4.2.0` (v5 changed its CLI — re-verify `-org`/`enum -d`/`intel -org`),
`katana v1.0+`, `httpx v1.3+`, `naabu v2.1+`, `subfinder v2.6+`, `dnsx v1.2+`
(falls back to the two-pass wildcard method in `02 brute` if `-wd` is absent),
`ffuf v2.1+`, `arjun v2.2+`, `gotator v1.0+` (no built-in wordlist — the
SecLists top-5000 is the unconditional default), `gowitness v3+`, `cewl v6+`,
`js-beautify v1.14+`, LinkFinder, SecretFinder, `gf v3+`, `jq v1.6+`, `whois`,
`openssl v3+`, `aws` CLI v2. v0x is not used (replaced by CeWL in `02 brute`).

### Environment variables
`SECLISTS_DIR` (default `/opt/SecLists`), `PSL_FILE` (default
`/usr/share/publicsuffix/public_suffix_list.dat`), and the `01` paid sources:
`SECURITYTRAILS_API_KEY`, `CENSYS_API_ID`, `CENSYS_API_SECRET`,
`SHODAN_API_KEY`, `GITHUB_TOKEN`. Each paid source is skipped (with a warning)
if its variable is unset. Research headers: `~/.config/recon/headers.conf`
(one `Name: value` per line).

---

## 3. Directory contract

Every script that writes target output writes under one **target root**
`recon_target/<slug>/` (slug: §5.0.8 — `*`→`wild` standalone, else `_`). `-o`
is always the target root; subdirectories are fixed. `01` writes to its own
directory (`./company-discovery-<company_slug>`), before any target exists.

```
recon_target/
├── batch_summary.txt, pipeline.log     (00, batch level)
└── <slug>/
    ├── scope_exact.txt   notes.md
    ├── subdomains/ (+ raw/, history/)   wordlists/
    ├── urls/ (+ raw/, archive_files/, gf/)   screenshots/  ports/  scans/   cloud/
    ├── har/  js/ (+ files/)  endpoints/  secrets/  gf/
    ├── enumeration/ (crawl/, ffuf/ (+ raw/), params/)
    ├── summaries/   logs/
```

### File registry (one producer each)

Formats: **HL** host/line, **BU** base URL/line, **RF** `METHOD URL [p1, p2]`,
**URL** absolute URL/line. `#`/blank lines ignored in every input list.

| Path (under target root) | Producer | Format | Consumers |
| --- | --- | --- | --- |
| `scope_exact.txt` | user / `02` | host or IP per line | scope-resolving scripts |
| `notes.md` | `05` | Markdown; never overwritten | you |
| `subdomains/unique.txt` | `02` | HL scope-filtered | `02`,`03`,`04` |
| `subdomains/alive_hosts.txt` | `02` | HL | `02` |
| `subdomains/alive_urls.txt` | `02` | BU | `02`,`03`,`06`,`07` |
| `subdomains/index.json` | `02` | httpx JSONL | you |
| `subdomains/diff.txt` | `02` | `+ host`/`- host` | you |
| `subdomains/history/unique.<UTC>.txt` | `02` | snapshot | `02` |
| `subdomains/raw/amass_raw.txt` | `02` | HL unfiltered union | `03` |
| `wordlists/custom_wordlist.txt` | `02` | word/line | `02` |
| `urls/raw/{gau,waybackurls,waymore}.txt` | `04` | URL (may contain embedded credentials) | `04` |
| `urls/all_raw.txt` | `04` | URL union | `04`, `02` (hostname harvest) |
| `urls/archive_scoped.txt` | `04` | URL scoped, static noise removed | `06`,`09` |
| `urls/archive_discarded.txt` | `04` | URL (audit) | you |
| `urls/archive_noise.txt` | `04` | URL (static assets) | you |
| `urls/archive_scoped_full.txt`, `urls/archive_scoped_precap.txt` | `04` | pre-dedup / pre-cap backup | you |
| `urls/archive_cred_urls.txt` | `04` | URL with credentials stripped | you |
| `urls/js_urls.txt`, `urls/other_urls.txt` | `04` | URL | `04`, `05` |
| `urls/config_urls.txt` | `04` | URL (subset of other) | you |
| `urls/gf/<pattern>.txt` | `04 --gf` | URL | you |
| `urls/archive_verified.txt` | `04 --verify` | TSV: status/url/length/type/title/body sha256 | `04`, you |
| `urls/archive_verify_status.tsv` | `04 --verify` | TSV: status/url, every probed URL | `04` |
| `urls/archive_candidates.txt` | `04` | URL (high-signal) | `04` |
| `urls/archive_dead_candidates.txt` | `04` | TSV: status/url/content-type[/MISMATCH] | `04` |
| `urls/archive_inventory.tsv`, `urls/archive_snapshot_times.tsv` | `04 --inventory` | TSV with header | you |
| `urls/archive_fetch_input.tsv` | `04 --fetch-from` | TSV: code/url | `04` |
| `urls/archive_files/<hash12>_<oldest\|latest>[_<ts>].<ext>` | `04` | raw Wayback snapshot | `04`, you |
| `urls/archive_files/manifest.tsv` | `04` | TSV: hash12/live code/timestamp/url/mode | `04`, you |
| `urls/archive_files/cloud_refs.tsv` | `04` | TSV: kind/subkind/match/source/line/name_matches_target | you |
| `screenshots/*.png` | `02` | gowitness | you |
| `ports/naabu.txt` | `02` | `host:port` | `02` |
| `ports/hosts_open.txt` | `02` | HL | `02` |
| `scans/nmap.txt` | `02` | nmap -oN | you |
| `cloud/cloud_assets_found.txt` | `03` | 5-column TSV: provider/url/status/flagged/XML error code or `-` | you |
| `cloud/bucket_probe_all.tsv` | `03` | same incl. not-found/error | you |
| `har/*.har` | `05` (chmod 600) | HAR JSON (cookies!) | `05` |
| `js/urls.txt` | `05` | URL | `05` |
| `js/url_map.txt` | `05` | `<hash12>\t<url>` (sha1) | `05`,`10` |
| `js/files/<hash12>.js.src`/`.js`/`.js.map` | `05` | raw/beautified/map | `05` |
| `endpoints/har_requests.txt` | `05` | RF | `09` |
| `endpoints/url_pool.txt` | `05` | URL | `05` |
| `endpoints/if_out.txt` | `05` | URL | you |
| `endpoints/if_out_filtered.txt` | `05` | URL | `09` |
| `secrets/sf_out.txt` | `05` | `<js_url>\t<line>` | `10` |
| `secrets/key_status.txt` | `10` | TSV type/key/status/detail | you |
| `gf/gf_<pattern>.txt` | `05` | URL | `09` |
| `enumeration/crawl/{katana,katana_headless,golinkfinder}_results.txt` | `06` | URL | `06` |
| `enumeration/crawl/all_crawl_urls.txt` | `06` | `<tag> <URL>` | `09` |
| `enumeration/ffuf/raw/<host>.<type>.json` | `07` | ffuf JSON | `07` |
| `enumeration/ffuf/{dir,file,api}_fuzz_results.json` | `07` | JSON array | you |
| `enumeration/ffuf/ffuf_discovered_urls.txt` | `07` | URL | `09` |
| `enumeration/params/hidden_parameters_found.txt` | `08` | `METHOD url?p1&p2` | `09` |
| `endpoints/merged_endpoints.txt` | `09` | RF + fields | `09` |
| `endpoints/endpoints_without_params.txt` | `09` | URL | `08` |
| `endpoints/FINAL_ATTACK_VECTORS.txt` | `09` | RF + fields | you |
| `endpoints/attack_vectors_UNVERIFIED.txt` | `09` | same | you |
| `endpoints/attack_vectors_API_UNCONFIRMED.txt` | `09` | same | you |
| `summaries/<NN>.summary.txt` | script `NN` | text | you |
| `logs/<NN>.run.log`, `logs/<NN>.<phase>.done` | script `NN` | text / marker | script |
| `batch_summary.txt`, `pipeline.log` | `00` | TSV / concatenated logs | you |

---

## 4. Header & rate propagation (single source of truth)

Research headers are attached **only** by phases that contact the target (see
the per-phase matrix in the build spec §4.1). Third parties (crt.sh, archives,
SecurityTrails/Shodan/Censys/GitHub, key services, cloud providers, WHOIS)
**never** receive research headers. `--no-headers` suppresses every header.

Headers: `-H "Name: value"` (repeatable), `-H1 <user>` →
`X-HackerOne-Research`, `-HBB <user>` → `X-Bug-Bounty`, plus
`~/.config/recon/headers.conf` (CLI wins on name collision). A header is
redacted in logs when its **name** matches `(token|key|secret|auth|password|
cookie)`; `Bearer <x>` and any 32+ char run are redacted in log text.

In `04`, the target-touching phases are `verify` and `archive_dead`.

Rates: `--rate <N>` is requests/second to the destination; each script maps it
to its tools (e.g. `06`/`04`/`03` → katana/httpx `-rl`, `07` → ffuf `-rate`).
`02` uses tiered per-tool rates (no `--rate`); `--fast` raises them after a
typed `FAST` confirmation.

**00's forwarding:** `00` runs only `02`, `04` (+ opt-in `03`, `07`). It
forwards `-o <base>/<slug>`, `-x`, headers, `--force`, `-q`, `--yes`;
`--rate` to 04/03/07 (not 02); `--no-ports/-screens/-nmap` → `02 -p/-s/-n`;
`--verify` → 04; `--exclude-path`/`-fs` → 07; `-k`/`--keywords-map` → 03;
`--exact` → each child's `--exact-scope <slug>/scope_exact.txt`. `--dry-run` is
not forwarded (00 prints its own plan). `02 --fast` is not reachable via 00.

---

## 5. Script reference

| Script | Group | id | Input | Output root | Touches target | --dry-run | confirms scope |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `reconlib.sh` | lib | — | sourced | — | no | — | — |
| `01-company-asset-discovery.sh` | A | 01 | `-k` company | `company-discovery-<slug>` | E1/E2 | yes | no |
| `02-subdomain-recon.sh` | B | 02 | `<target>` | `recon_target/<slug>` | yes (default) | yes | yes |
| `03-cloud-asset-recon.sh` | B opt-in | 03 | `--from`/`-k` | `recon_target/<slug>` | E3 + katana | yes | yes |
| `04-archive-url-recon.sh` | B | 04 | `<target>` | `recon_target/<slug>` | `--verify`, `--fetch-archive` | no | yes, before target traffic |
| `05-har-js-endpoint-recon.sh` | C | 05 | `-t`,`--har`/`--from` | `recon_target/<slug>` | fetch_js/maps | no | yes |
| `06-site-crawl-recon.sh` | C | 06 | `--from` | `recon_target/<slug>` | yes | yes | yes |
| `07-endpoint-bruteforce.sh` | C | 07 | `--from` | `recon_target/<slug>` | yes (noisy) | yes | yes |
| `08-param-discovery.sh` | C | 08 | `--from`/`--input` | `recon_target/<slug>` | yes | no | yes |
| `09-attack-vector-builder.sh` | C | 09 | `--from` | `recon_target/<slug>` | no | yes | no |
| `10-secret-key-validation.sh` | D | 10 | `-i` | dir of `-i` | 3P only (E4) | no | n/a |
| `00-pipeline-runner.sh` | E | 00 | `<scope_file>` | `recon_target/` | via children | yes | yes (batch) |

Exit codes (everywhere, build spec §5.0.7): `0` all phases that ran completed;
`1` at least one phase hard-failed (attempted work, zero units succeeded);
`2` aborted before work (bad args, missing file/dir, preflight, scope
unresolved, confirmation declined, guard).

---

## 6. Outputs index

See the **file registry** in §3 — it is the single "which script wrote this"
lookup.

---

## 7. Start here (decision tree)

- Exact asset list → `02 --exact-scope <file>`
- True open wildcard → `02 example.com`
- "Open Scope" / company name only → `01 -k "Company"`, verify by hand, feed
  `verified_candidates.txt` to `02 --exact-scope`
- New HAR for an existing asset → `05 -t <label> --har <file> --from <root>`
- Broader crawl beyond JS → `06 --from <root>` (after `02` + `04`)
- Policy allows brute-forcing → `07 --from <root> --confirm-noisy`, else skip
- Parameter-free endpoint list ready → `09 --only merge` then `08 --from <root>`
- Ready to consolidate → `09 --from <root>`
- Candidate secrets found → `10 -i secrets/sf_out.txt --program-policy-ack`
- Cloud bucket exposure (any point) → `03 -k <keyword>` (standalone) or
  `03 --from <root>`
- Batch across many targets → `00 <scope_file>`

---

## 8. Pipeline flow

```
            ┌─────────────────────── Group E: 00 (orchestration) ───────────────────────┐
            │                      wraps Group B across every target                     │
 Group A    │   Group B (per domain)                Group C (per asset)      Group D      │
 ┌──────┐   │   ┌────┐   ┌────┐   ┌────┐            ┌────┐ ┌────┐ ┌────┐     ┌────┐        │
 │  01  │──▶│──▶│ 02 │──▶│ 04 │   │ 03 │  ──────▶   │ 05 │ │ 06 │ │ 07 │     │ 10 │        │
 └──────┘   │   └────┘   └────┘   └────┘            └────┘ └────┘ └────┘     └────┘        │
 verify →   │     │        │        (opt-in)           │     │      │           ▲          │
 scope      │     └────────┴───────────────────────────┴─────┴──────┴──▶ 08 ─▶ 09 ─▶ (you)│
            └────────────────────────────────────────────────────────────────────────────┘
                 00 invokes 02, 04, and opt-in 03 / 07 only.
```

---

## 9. Per-script usage

Each script has `-h/--help`; smoke tests below are safe to run.

- **reconlib.sh** — shared library, not a group member. See §11.
  `bash reconlib.sh --selftest`.
- **01** — company → candidate roots/ASNs/ranges + heuristic ownership test.
  *When NOT to use:* a program gives an exact asset list or true wildcard.
  Smoke: `./01-company-asset-discovery.sh -k "Example Corp" --dry-run`.
  (asn ~1–3 min; verify_owner ~2 s/candidate — rough, not a benchmark.)
- **02** — subdomain recon (subs → 3 probe rounds → permute/brute/crawl_subs →
  screens/ports/nmap). *When NOT to use:* program restricts scanning (pass
  `-p`/`-s`, confirm the rate before `--fast`). Smoke:
  `./02-subdomain-recon.sh --dry-run example.com`. (subs ~2–5 min typical.)
- **03** — cloud assets (reused DNS + CNAME + bucket permutation + crawl grep);
  filenames only, never downloads. *When NOT to use:* no cloud in scope / no
  keyword basis. Smoke: `./03-cloud-asset-recon.sh -k example --dry-run`.
- **04** — archive URL mining; default mode never hits the target. See §12.
  *When NOT to use:* IP/CIDR targets. `--verify` and `--fetch-archive` add target
  traffic. Smoke: `./04-archive-url-recon.sh example.com` (zero target requests).
- **05** — HAR/JS/endpoint/secret extraction (accumulates HARs per root).
  *When NOT to use:* no HAR and no archive input. Smoke:
  `./05-har-js-endpoint-recon.sh -t example.com --har session.har --no-maps`.
- **06** — broader crawl of live hosts, merging archive URLs (never re-fetched).
  *When NOT to use:* `02` has not produced `alive_urls.txt`. Smoke:
  `./06-site-crawl-recon.sh --from ./recon_target/example.com --dry-run`.
- **07** — directory/file/API brute-force (noisiest; `--confirm-noisy`). *When
  NOT to use:* program does not permit brute-forcing. Smoke:
  `./07-endpoint-bruteforce.sh --from ./recon_target/example.com --dry-run`.
- **08** — hidden parameter discovery on parameter-free endpoints. *When NOT to
  use:* before `09 --only merge` produced its input. Smoke:
  `./08-param-discovery.sh --input ./endpoints.txt --scope-root example.com -o /tmp/p`.
- **09** — consolidate every endpoint source → FINAL / UNVERIFIED /
  API_UNCONFIRMED. *When NOT to use:* before any of 05/06/07/08 produced
  output. Smoke: `./09-attack-vector-builder.sh --from ./recon_target/example.com --dry-run`.
- **10** — validate candidate secrets against their own service (never the
  target); `--program-policy-ack` required. Smoke: a file with one fake GitHub
  token, confirm → `DEAD` (401). `--selftest`.
- **00** — batch 02/04 (+opt-in 03/07) across a scope file, sequentially.
  Smoke: `./00-pipeline-runner.sh --dry-run ./scope_exact.txt`. `--selftest`.

---

## 10. Safety / ethics

- The four named exceptions **E1–E4** are the only requests not covered by the
  scope-first rule, each gated (§1). `01`'s `verify_owner` **PASS is a
  heuristic, not proof of ownership** — review by hand before using a candidate
  as scope.
- `03` lists bucket **filenames only** and never downloads contents; every
  listable bucket must be confirmed to belong to the target first.
- `09` never presents a method **variant** as observed (API_UNCONFIRMED carries
  a "verify in Burp; do not fuzz state-changing methods" warning).
- `10` requires **per-type confirmation** and `--program-policy-ack`;
  authenticating with a found key accesses a third party's (possibly the
  target's) account, which is not universally permitted.
- Header/rate conventions (§4) keep research headers off third parties and
  enforce conservative defaults.

---

## 11. `reconlib.sh` (v2.0.0)

Source it (`. "$SCRIPT_DIR/reconlib.sh"`); running it directly only supports
`--selftest`. Needs bash 4+ (associative arrays). The caller sets `SCRIPT_ID`,
`LOG_FILE`, `LOG_DIR`, `PHASES` and its option flags (`QUIET`, `FORCE`, `ONLY`,
`YES`, `DRY_RUN`, `NO_HEADERS`).

| Area | Functions | Behaviour |
| --- | --- | --- |
| Logging | `log`, `say`, `warn`, `err`, `die [code]`, `cmdlog`, `init_colors` | Console and log file; `-q` still prints errors |
| Redaction | `redact_header`, `redact_text`, `cmd_str` | Sensitive header names, `Bearer`, 32+ char runs |
| Headers | `add_h1_header`, `add_hbb_header`, `add_raw_header`, `build_headers`, `require_headers_or_warn` | CLI overrides `~/.config/recon/headers.conf` |
| Scope setup | `scope_setup_regex`, `scope_setup_exact`, `scope_setup_cidr`, `scope_resolve` | Regex mode covers the apex and all subdomains |
| Scope checks | `host_in_scope`, `exclude_match`, `scope_filter`, `url_scope_filter`, `url_to_host` | Exclusions apply in every mode |
| Confirmation | `confirm_yn`, `confirm_typed` | `--yes` skips only y/N; non-TTY without an answer exits 2 |
| Fetch | `fetch_url [--no-headers] [--third-party] <url> <out> [rate] [timeout]` | See below |
| Rate / preflight | `rate_sleep`, `need_tools core\|source` | Invalid rate falls back to 1 req/s |
| Resume | `resume_ok`, `begin_phase`, `mark_done`, `selected` | Markers: `logs/<id>.<phase>.done` |
| Utilities | `have`, `usort`, `count_lines`, `slug`, `is_ipv4`, `is_hostname`, `cidr_bounds`, `ip2int`, `int2ip`, `glob_to_regex`, `public_suffix_root` | |

**`fetch_url`.** Without `--third-party` it scope-checks the host and attaches
headers only when `HEADERS_ALLOWED=1`. With `--third-party` it sends no research
headers, follows up to 5 HTTPS redirects, accepts only 2xx, and retries
connection errors, 429 and 5xx with exponential backoff (`FETCH_RETRIES=4`,
`FETCH_BACKOFF=10`).

**Resume markers do not record options.** A phase is skipped if its marker and
non-empty output exist. `--force` and `--only` bypass this.

---

## 12. `04-archive-url-recon.sh` (v2.1.0)

```
./04-archive-url-recon.sh [options] <target>
```

Put `-o` and `-H` **before** `<target>`; after it they cause a usage error.
Pass `example.com`, not `*.example.com`.

> **Use `--force` after changing scope or `-x`.** A resumed run keeps the old
> `archive_scoped.txt`. `verify` and `archive_dead` re-check scope before sending
> requests, but the list itself is not rebuilt.

Scope: `--exact-scope <file>`, else `<root>/scope_exact.txt`, else `<target>`
and its subdomains. Collection queries only `<target>`, even in exact mode.

### Phases

| Phase | Runs when | Contacts | Does |
| --- | --- | --- | --- |
| `collect` | default | archives | `gau`, `waybackurls`, `waymore` |
| `scope` | default | none | strip credentials and fragments, filter scope and noise, dedup, optional cap |
| `split` | default | none | JS, other, config lists |
| `gf` | `--gf` | none | parameter triage |
| `verify` | `--verify` | **target** | ProjectDiscovery httpx + jq, else curl |
| `archive_filter` | `--fetch-archive`, `--inventory` | none | high-signal candidates |
| `archive_dead` | `--fetch-archive` | **target** unless reusing a completed `verify` | keeps 404/410/000 |
| `archive_inventory` | `--inventory` | Wayback CDX | capture timeline, no bodies |
| `archive_fetch` | `--fetch-archive`, `--fetch-from` | Wayback | raw snapshots, 5 MB cap |
| `archive_cloud` | `--fetch-archive`, `--cloud-archive` | none | cloud/PaaS/CDN references |
| `summary` | always | none | `summaries/04.summary.txt` |

`--only <phase>` runs one phase (plus `summary`).

### Which URLs `--fetch-archive` downloads

Only candidates that no longer exist on the target are fetched from the archive.

- **Without `verify`:** `archive_dead` checks each candidate against the target
  (HEAD, retried with GET on 403/405) and keeps 404, 410 and 000 (no response).
- **After a completed `verify`:** its results are reused with no new requests,
  and the same rule applies (404, 410, 000).
- **Exceptions:** `--include-live` checks the target and keeps every status.
  `--fetch-from` skips the check and fetches the in-scope URLs you supply.

### Options

| Option | Default | Meaning |
| --- | --- | --- |
| `-o <dir>` | `./recon_target/<slug>` | target root |
| `--exact-scope <file>`, `-x <pattern>` | — | scope and exclusions |
| `-H`, `-H1`, `-HBB`, `--no-headers` | — | headers (§4) |
| `--rate <N>` | 5 | req/s for `verify` and `archive_dead` |
| `--verify`, `--fetch-archive`, `--cloud-archive`, `--inventory`, `--gf` | off | enable phases (table above) |
| `--include-live` | off | `archive_dead` keeps every status |
| `--collapse-locales <N>` | 0 (off) | max candidates per locale-variant group |
| `--fetch-from <file>` | — | custom `archive_fetch` input, scope-filtered |
| `--wb-rate <N>` | 0.5 | Wayback req/s |
| `--wb-retries <N>`, `--wb-backoff <S>` | 4, 10 | retry policy |
| `--versions <N>` | 1 | distinct versions per URL per mode |
| `--snapshot-mode latest\|oldest\|both` | both | which end of the timeline |
| `--inventory-rate <N>` | `--wb-rate` | CDX req/s |
| `--max-captures-per-url <N>` | 500 | inventory row cap |
| `--max-urls <N>` | 0 (off) | cap on scoped URLs |
| `--gau-fc <codes>` | — | passed to `gau --fc` |
| `--gf-pattern <name>` | ssrf redirect xss sqli idor lfi rce ssti | repeatable; replaces list |
| `--pattern <regex>` | — | extra candidate regex, repeatable |
| `--uro-vuln` | off | lossy `uro` vulnerable-parameter filter |
| `--force`, `--only <phase>`, `--yes`, `-q`, `-h` | — | run control |

`--cloud-archive` does not isolate `archive_cloud`: the default phases still run
(or resume). Use `--only archive_cloud` for a strictly offline scan.

### Dependencies

At least one of `gau`, `waybackurls`, `waymore`. `curl` and `jq` for archive
fetch and inventory. Optional: ProjectDiscovery `httpx`, one of `xcull` /
`urldedupe` / `uro`, `gf` with patterns in `~/.gf`.

### Examples

```bash
./04-archive-url-recon.sh example.com                        # passive
./04-archive-url-recon.sh -H1 <handle> --verify example.com  # probes target
./04-archive-url-recon.sh -H1 <handle> --fetch-archive example.com
./04-archive-url-recon.sh --inventory example.com            # timeline only
./04-archive-url-recon.sh --only archive_cloud example.com   # offline
```

Exit codes follow §5; hard failure (`1`) comes from `collect` or `verify`. If a
source returns nothing but another succeeds, `collect` can still be marked done;
use `--force` to retry it.