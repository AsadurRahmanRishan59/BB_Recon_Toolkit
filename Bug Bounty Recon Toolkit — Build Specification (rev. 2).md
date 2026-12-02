# Bug Bounty Recon Toolkit — Build Specification (rev. 2)

**What this document guarantees.** Every file the toolkit writes has exactly one producer and is listed in the §3 file registry with its format. Every flag has one authoritative definition: cross-cutting flags in §5.0, script-specific flags in that script's table. Every external tool whose command line cannot be pinned on paper is invoked through a named wrapper function whose input and output contracts are fully specified, so an implementer adapts only the wrapper body. Every cross-cutting rule has one home (§5.0); elsewhere it appears as a one-line cross-reference. **What it does not guarantee:** third-party tool behavior beyond the versions in §6.3.

---

## 1. Overview

### What this is

A bash reconnaissance toolkit for authorized bug bounty testing. It starts from a company name, a root domain, or an exact list of in-scope assets from a program policy, and carries it through passive discovery, live probing, archive mining, JavaScript/endpoint extraction, cloud asset checks, crawling, brute-forcing, and attack-vector consolidation, ending in a file you test from by hand in Burp.

It is **not** a vulnerability scanner. It finds and organizes attack surface; every bug is found by a human reading its output and testing by hand.

### The philosophy, with its exceptions named

- **Scope-first.** Every request addressed to a host that is, or could become, part of the target is preceded by a `host_in_scope` check on that host. The only requests not covered by that check are the four named exceptions below, each of which is gated.
- **Observation vs. interaction.** Passive collection (archives, certificate-transparency logs, third-party search APIs) never contacts the target or its candidates. Anything that contacts the target, a candidate, or a third party's resources on the target's behalf is interaction and is gated as described below.
- **Opt-in for noisy or risky steps.** Directory brute-forcing (07), cloud bucket probing (03), archive-URL verification (04 `--verify`), permutation/brute-force subdomain discovery (02 `--permute`/`--brute`), `--fast`, headless crawling (06 `--headless`), non-GET parameter discovery (08), and credential validation (10) never run by default. **Moderately active steps in 02 (httpx probing, gowitness, naabu, nmap -sV) do run by default**, at conservative rates; they are opt-out via `-s`, `-n`, `-p`, and via 00's `--no-screens`/`--no-nmap`/`--no-ports`.
- **Never auto-escalate.** A script that discovers a *candidate* (a guessed domain, bucket name, or hostname) never treats it as confirmed scope. Scripts propose; humans confirm.

### Named exceptions to the scope-first rule

| ID | Where | What happens | Gate |
| --- | --- | --- | --- |
| E1 | 01 `verify_owner` | WHOIS lookup, DNS resolution, and a TLS handshake on port 443 (certificate read only, no HTTP request) to *candidate* domains that are not yet in any scope | none beyond 01's own invocation; read-only |
| E2 | 01 `ip_recon` | Ping, 4-port TCP scan, HTTP GET, DNS lookups against IPs in network ranges whose ASN owner name matched the company | restricted to *verified* ranges; typed-count confirmation (§5.0.4) |
| E3 | 03 `bucket_perm` | Anonymous list-only GETs to third-party cloud-provider endpoints for *guessed* bucket names; a name may belong to an unrelated party | y/N confirmation stating this; never downloads contents |
| E4 | 10 | Authenticated read-only calls to a candidate key's own third-party service; the account may belong to the target | per-type confirmation plus a program-policy prompt |

### The groups

| Group | Name | When it runs | Scripts |
| --- | --- | --- | --- |
| **A** | Target Discovery | Once per engagement, only when starting from a company name or an "Open Scope" program with no fixed asset list | `01` |
| **B** | Per-Domain Recon | Once per in-scope root domain or exact asset | `02`, `04` (default members); `03` (always opt-in, never a default member) |
| **C** | Per-Asset Enumeration | Each time you have new material for one asset (a HAR capture, a crawl, a fuzzing run) | `05`, `06`, `07`, `08`, `09` |
| **D** | Validation | After candidate secrets are found | `10` |
| **E** | Orchestration | Batch runs across Group B | `00` |

`reconlib.sh` is a shared library sourced by every numbered script, not a group member.

---

## 2. Methodology → Script Mapping

This document is the methodology of record. It has 28 stages: 22 from the manual methodology (Part 1 Reconnaissance, Part 2 Enumeration) and 6 toolkit additions (marked †).

| Stage | Covered by | Notes |
| --- | --- | --- |
| 1.1.1 Company name → ASNs & ranges | `01` `asn` | Amass Intel, ASNmap, Metabigor fallback |
| 1.1.2 Ranges → live IPs & metadata | `01` `ip_recon` | Five internal steps (ping sweep → port scan → HTTP metadata → DNS metadata → domain extraction) all inside this one phase; runs **after** `verify_owner`, verified ranges only |
| 1.1.3 Root domains, free methods | `01` `free_sources` | crt.sh automated; dorking and reverse WHOIS are printed as manual steps; results come back via `--from-file` |
| 1.1.4 Root domains, paid methods | `01` `paid_sources` | Skipped per source if its env var is unset |
| 1.1.5 Consolidate root domains | `01` `consolidate` + `verify_owner` | `verify_owner` is a toolkit safety phase (§5, 01) |
| 1.2.1 Subdomain scraping | `02` `subs` | findomain, assetfinder, subfinder, amass, crt.sh; plus hostnames read from `urls/all_raw.txt` if `04` already ran |
| 1.2.2 Consolidate + httpx round 1 | `02` `subs` + `probe_1` |  |
| 1.2.3 Brute force with custom wordlist | `02` `brute` | Wordlist from CeWL + SecLists (v0x is not used: its CLI cannot be specified here) |
| 1.2.4 Consolidate + httpx round 2 | `02` `probe_2` | Covers `permute` + `brute` results |
| 1.2.5 Crawl + JS link discovery for new subdomains | `02` `crawl_subs` | Hostnames only; URL extraction is `06`'s job |
| 1.2.6 Consolidate + httpx round 3 (final) | `02` `probe_3` + `summary` |  |
| 1.2.7 † Screenshots | `02` `screens` |  |
| 1.2.8 † Port scanning | `02` `ports` |  |
| 1.2.9 † Service detection | `02` `nmap` |  |
| 1.3.1 Amass enum for cloud domains | `03` `amass_cloud` | Greps `02`'s `amass_raw.txt`; does not re-run Amass |
| 1.3.2 DNSx for cloud domains | `03` `dnsx_cloud` | CNAME resolution of `02`'s subdomain list |
| 1.3.3 Cloud\_Enum-style bucket brute force | `03` `bucket_perm` |  |
| 1.3.4 Katana crawl for cloud references | `03` `katana_cloud` |  |
| 1.3.5 Consolidate cloud assets | `03` `summary` |  |
| 1.4.1 † Passive archive URL mining | `04` |  |
| 2.1 Manual crawl via proxy | Input to `09` via `--burp-sitemap` | No dedicated script |
| 2.2 Automated crawl | `06` | Reuses `04`'s archive URLs; does not re-query archives |
| 2.2.1 † JS analysis (LinkFinder, SecretFinder) | `05` |  |
| 2.2.2 † Secret/key validation | `10` |  |
| 2.3 Brute-force endpoints/files/API routes | `07` |  |
| 2.4 Consolidate all endpoints | `09` `merge` | Writes `endpoints/merged_endpoints.txt` |
| 2.5 Hidden parameter discovery | `08` |  |
| 2.6 Consolidate final attack vectors | `09` |  |

---

## 3. Directory Contract

### 3.1 Layout

Every script that writes target output writes under one **target root**: `recon_target/<slug>/` (slug rule: §5.0.8). Subdirectories are fixed by this section; `-o` never changes them (§5.0.1).

```
recon_target/
├── batch_summary.txt, pipeline.log     (00, batch level — not per target)
└── <slug>/                             target root
    ├── scope_exact.txt
    ├── notes.md
    ├── subdomains/   (+ raw/, history/)
    ├── wordlists/
    ├── urls/         (+ raw/)
    ├── screenshots/  ports/  scans/
    ├── cloud/
    ├── har/  js/ (+ files/)  endpoints/  secrets/  gf/
    ├── enumeration/  (crawl/, ffuf/ (+ raw/), params/)
    ├── summaries/
    └── logs/
```

`01` writes to its own directory (default `./company-discovery-<company-slug>`), outside any target root, because it runs before any target exists.

### 3.2 File registry (every file has exactly one producer)

Formats: **HL** = one lowercase hostname per line; **BU** = one base URL `scheme://host[:port]` per line; **RF** = record format `METHOD URL` or `METHOD URL [p1, p2]` (§5, 09); **URL** = one absolute URL per line. `#` comments and blank lines are ignored in every input list.

| Path (under target root) | Producer | Format | Consumers |
| --- | --- | --- | --- |
| `scope_exact.txt` | user, or `02` (copy of `--exact-scope` file) | one literal hostname or IP per line | every scope-resolving script (§5.0.3) |
| `notes.md` | `05` | Markdown template; created if absent, never overwritten while present | you |
| `subdomains/unique.txt` | `02` | HL, scope-filtered, sorted unique | `02`, `03`, `04`→ none |
| `subdomains/alive_hosts.txt` | `02` | HL, hosts that answered httpx | `02` (ports) |
| `subdomains/alive_urls.txt` | `02` | BU, one per live service | `02` (screens), `03`, `06`, `07` |
| `subdomains/index.json` | `02` | httpx `-json` JSONL | you |
| `subdomains/diff.txt` | `02` | lines `+ host` / `- host` vs. previous snapshot | you |
| `subdomains/history/unique.<UTC yyyymmddThhmmssZ>.txt` | `02` | snapshot of `unique.txt` | `02` |
| `subdomains/raw/amass_raw.txt` | `02` | HL, **unfiltered** union of hostnames emitted by amass, subfinder, assetfinder, findomain, crt.sh (despite the filename, all sources) | `03` |
| `wordlists/custom_wordlist.txt` | `02` | one word per line | `02` |
| `urls/raw/{gau,waybackurls,waymore}.txt` | `04` | URL | `04` |
| `urls/all_raw.txt` | `04` | URL, union of raw, sorted unique | `04`, `02` (optional hostname harvest) |
| `urls/archive_scoped.txt` | `04` | URL, scope-filtered, fragment-stripped | `06`, `09` |
| `urls/archive_discarded.txt` | `04` | URL, out-of-scope audit trail | you |
| `urls/js_urls.txt`, `urls/other_urls.txt` | `04` | URL (JS = path ends `.js`/`.mjs`) | `05` |
| `urls/archive_verified.txt` | `04` (`--verify`) | `<status>\t<URL>` | you |
| `screenshots/*.png` | `02` | gowitness output | you |
| `ports/naabu.txt` | `02` | `host:port` | `02` |
| `ports/hosts_open.txt` | `02` | HL, hosts with ≥1 open port | `02` (nmap) |
| `scans/nmap.txt` | `02` | nmap `-oN` | you |
| `cloud/cloud_assets_found.txt` | `03` | TSV `provider\tbucket_url\tstatus\tflagged_filenames`; status ∈ `listable`, `exists-not-listable`, `referenced` (never `not-found`) | you |
| `cloud/bucket_probe_all.tsv` | `03` | same columns, **every** probe incl. `not-found` and `error:<code\|timeout>` | you |
| `har/*.har` | `05` (copied in, chmod 600) | HAR JSON — **contains cookies/tokens** | `05` |
| `js/urls.txt` | `05` | URL of JS files | `05` |
| `js/url_map.txt` | `05` | `<hash12>\t<url>` (hash12 = first 12 hex of sha1(url)) | `05`, `10` |
| `js/files/<hash12>.js.src` / `.js` / `.js.map` | `05` | raw / beautified / source map | `05` |
| `endpoints/har_requests.txt` | `05` | RF; params = query-param names + form/JSON top-level body keys; headers and cookies never written | `09` |
| `endpoints/url_pool.txt` | `05` | URL = scope-filtered union of HAR URLs and archive JS/other URLs | `05` (gf) |
| `endpoints/if_out.txt` | `05` | URL (LinkFinder output, relative paths resolved against the origin of the JS file they came from) | you |
| `endpoints/if_out_filtered.txt` | `05` | URL, noise-filtered `if_out.txt` | `09` |
| `secrets/sf_out.txt` | `05` | `<js_url>\t<SecretFinder line>` | `10` |
| `secrets/key_status.txt` | `10` | TSV `type\tmasked_key\tstatus\tdetail` | you |
| `gf/gf_<pattern>.txt` | `05` | URL; only non-empty buckets get a file | `09` |
| `enumeration/crawl/katana_results.txt`, `katana_headless_results.txt`, `golinkfinder_results.txt` | `06` | URL | `06` |
| `enumeration/crawl/all_crawl_urls.txt` | `06` | `<tag> <URL>`, tag ∈ `[katana]` `[katana-headless]` `[golinkfinder]` `[archive]` | `09` |
| `enumeration/ffuf/raw/<host-slug>.<type>.json` | `07` | ffuf JSON | `07` |
| `enumeration/ffuf/{dir,file,api}_fuzz_results.json` | `07` | JSON array of the per-host results (via `jq -s`) | you |
| `enumeration/ffuf/ffuf_discovered_urls.txt` | `07` | URL | `09` |
| `enumeration/params/hidden_parameters_found.txt` | `08` | `METHOD url?param1&param2` | `09` |
| `endpoints/merged_endpoints.txt` | `09` | RF + trailing fields (§5, 09) | `09` |
| `endpoints/endpoints_without_params.txt` | `09` | URL: confirmed-source, GET, no query string, no known params | `08` |
| `endpoints/FINAL_ATTACK_VECTORS.txt` | `09` | RF + trailing fields | you |
| `endpoints/attack_vectors_UNVERIFIED.txt` | `09` | same | you |
| `endpoints/attack_vectors_API_UNCONFIRMED.txt` | `09` | same | you |
| `summaries/<NN>.summary.txt` | the script `NN` | text; counts reported per category, never blended | you |
| `logs/<NN>.run.log` | script `NN` | text, redacted | you |
| `logs/<NN>.<phase>.done` | script `NN` | empty marker file | script `NN` |
| `<base_dir>/batch_summary.txt` | `00` | TSV `target\tscript\texit_code` | you |
| `<base_dir>/pipeline.log` | `00` | concatenation of children's `run.log` output for this batch | you |

`01`'s own directory (`-o`): `asn_list.txt`, `network_ranges.txt`, `free_source_domains.txt`, `paid_source_domains.txt`, `candidate_root_domains.txt`, `verified_candidates.txt`, `unverified_candidates.txt`, `verification_report.tsv`, `verified_ranges.txt`, `live_ips.txt`, `ip_http_metadata.json`, `ip_dns_metadata.json`, `domains_from_ips.txt`, `summary.txt`, `logs/`. Formats are in `01`'s output contract.

---

## 4. Header & Rate Propagation (single source of truth for who sends what to whom)

### 4.1 Per-phase matrix

"Dest." = where packets go: **target** (hosts in scope), **cand.** (candidates, not yet in scope), **3P** (third-party service), **local** (no network). "Hdr" = research headers (§5.0.6) sent.

| Script / phase | Dest. | Hdr | Rate control (default) |
| --- | --- | --- | --- |
| 01 `asn`, `free_sources`, `paid_sources` | 3P | no | `--rate` 2/s |
| 01 `consolidate`, `summary` | local | — | — |
| 01 `verify_owner` (E1) | cand. (WHOIS, DNS, TLS:443) | no | `--rate` 2/s between domains |
| 01 `ip_recon` (E2) | cand. IPs in verified ranges | yes | `--ip-rate` 50 packets/s; ports fixed 80,443,8080,8443 |
| 02 `subs` | 3P (subfinder `-rl 5`; crt.sh) + DNS | no | subfinder `-rl 5` |
| 02 `permute`, `brute` (DNS part) | DNS resolvers | no | dnsx `-rl 50 -t 20` |
| 02 `brute` (CeWL part) | target | yes | CeWL is sequential and has no rate flag; capped at 20 hosts, depth 1 |
| 02 `crawl_subs` | target | yes | katana `-rl 10 -c 5` |
| 02 `probe_1/2/3` | target | yes | httpx `-rl 10 -threads 10` |
| 02 `screens` | target | yes (if gowitness supports `--header`, else warn and send none) | gowitness `--threads 2 --delay 3` |
| 02 `ports` | target IPs | n/a | naabu `-rate 100 -c 10` |
| 02 `nmap` | target IPs | n/a | nmap `--max-rate 50` |
| 02 `--fast` | as above | as above | subfinder `-rl 20`; httpx `-rl 50 -threads 50`; naabu `-rate 500 -c 25`; gowitness `--threads 5 --delay 1`; nmap `--max-rate 200`; dnsx `-rl 200`; katana `-rl 30` |
| 03 `amass_cloud` | local | — | — |
| 03 `dnsx_cloud` | DNS | no | dnsx `-rl <rate>` |
| 03 `bucket_perm` (E3) | 3P cloud providers | **no** | `--rate` 2/s |
| 03 `katana_cloud` | target | yes | katana `-rl <rate>` |
| 04 `collect` | 3P archives | no | tools' defaults |
| 04 `verify` | target | yes | `--rate` 5/s |
| 05 `fetch_js`, `check_maps` | target | yes | `--rate` 5/s |
| 05 other phases | local | — | — |
| 06 all fetching phases | target | yes | `--rate` 5/s → katana `-rl <rate>` |
| 07 | target | yes | `--rate` 20 → ffuf `-rate <rate>` |
| 08 | target | yes | `--rate` 5 (§5, 08) |
| 09 | local | — | — |
| 10 (E4) | 3P (key's own service) | no | `--rate` 2/s per key type |
| 00 | none itself | — | forwards per §4.3 |

Standalone, nothing is inherited: pass `-H*`, `-x`, and scope flags to every script yourself.

### 4.2 Which phases may send headers

Only rows marked "yes" above. Third-party hosts (crt.sh, archives, SecurityTrails/Shodan/Censys/GitHub, key services, cloud providers, WHOIS servers) never receive research headers, and `headers.conf` is never applied to them. `--no-headers` (§5.0.6) suppresses every header for a run.

### 4.3 `00`'s forwarding table (00 runs only 02, 04, and optionally 03 and 07)

| Flag from `00` | → `02` | → `04` | → `03` (`--include-cloud`) | → `07` (`--include-noisy`) |
| --- | --- | --- | --- | --- |
| `-o <base>` (as `-o <base>/<slug>`) | ✔ | ✔ | ✔ | ✔ (as `--from <base>/<slug>`) |
| `-x` (each) | ✔ | ✔ | ✔ | ✔ |
| `-H1`, `-HBB`, `-H`, `--no-headers` | ✔ | ✔ | ✔ | ✔ |
| `--rate` | ✘ (02 uses tiered rates) | ✔ (affects `--verify` only) | ✔ (overrides 2/s) | ✔ (overrides 20) |
| `--force`, `-q` | ✔ | ✔ | ✔ | ✔ |
| `--exact` (00) | child gets `--exact-scope <slug>/scope_exact.txt` | same | same file | same file |
| `--no-ports` / `--no-screens` / `--no-nmap` | `-p` / `-s` / `-n` | ✘ | ✘ | ✘ |
| `--verify` | ✘ | ✔ | ✘ | ✘ |
| `--exclude-path`, `-fs` | ✘ | ✘ | ✘ | ✔ |
| `-k` / `--keywords-map` | ✘ | ✘ | `-k` per target | ✘ |
| `--yes` | always passed after 00's own confirmation | ✔ | ✔ | ✔ + `--confirm-noisy` |
| `--dry-run` | not forwarded; 00 prints its own plan and invokes no child |  |  |  |

`02 --fast` cannot be requested through `00`.

---

## 5. Per-Script Specifications

### 5.0 Conventions (authoritative; script sections only say how they consume these)

#### 5.0.1 `-o` semantics

`-o <dir>` is **always the target root** (§3.1). Subdirectories are fixed by §3 and never altered. Defaults: `./recon_target/<slug>` where slug derives from the script's target (positional target for 02/04; `-t` label for 05; `--scope-root` or `--from` directory name otherwise). When `--from <dir>` is given, `-o` defaults to that directory. Exceptions, stated once: `01 -o` is 01's own directory; `10 -o` is the directory for `key_status.txt` (default: directory of `-i`); `03` standalone (no `--from`) uses `-o` as its target root, default `./recon_target/cloud-<slug of keywords joined by '-'>`. `00` passes `-o <base>/<slug>` to every child.

#### 5.0.2 Phases, markers, resume, preflight

- Every script has an id `NN` (00–10). Marker for a phase: `logs/<NN>.<phase>.done` under the target root (01: under its own directory). Run log: `logs/<NN>.run.log`. Old unprefixed markers from pre-rename versions are ignored; a first run after upgrading re-executes every phase. `reconlib` functions take the script id from `SCRIPT_ID`.
- A phase is skipped on rerun iff its marker exists **and** its primary output exists and is non-empty **and** `--force` is absent **and** (`--only` is absent or names this phase). `--only <phase>` runs just that phase (still subject to the marker unless `--force`). Markers do not track upstream changes: after changing inputs, rerun with `--force`.
- **Preflight (before any request):** every script computes the phases that will run and checks the tools they need. Each phase's tools are classified **core** (sole tool of the phase) or **source** (one of several alternatives). A missing core tool → exit 2 listing it. All sources of a multi-source phase missing → exit 2. Some sources missing → warning only.

#### 5.0.3 Scope resolution (one rule for every script that checks scope)

Resolution order, first match wins:

1. `--exact-scope <file>` → **exact mode** (literal hostname/IP list; a host not literally present is out of scope even if it is a subdomain of something present). `02` copies the file to `<target_root>/scope_exact.txt`; if that file already exists with different content, exit 2.
2. `<target_root>/scope_exact.txt` exists → exact mode.
3. A root domain → **regex mode**: `scope_setup_regex <root> [<glob>]`. A target `example.com` or `*.example.com` covers `example.com` and every subdomain; `api-*.example.com` covers only hostnames matching that glob. The root comes from: 02/04 positional target; 05 `-t` (only if it is a valid hostname); 03/06/07/08/09 `--scope-root <domain>`; else, if the target-root directory name is a valid hostname containing a dot, that name; else **exit 2** ("cannot determine scope").
4. A single IP or CIDR (02 only) → **cidr mode**: `host_in_scope` matches IPs inside the CIDR; domain phases do not run.

The resolved mode, root/file, and exclusion count are printed and logged at start. If a `scope_exact.txt` sits in the target root and a script is given a root-domain target without `--exact-scope`, mode 2 still wins and a warning says so; delete the file to use regex mode.

**Unverified-candidates guard (single rule):** any scope file passed to 02, 04, 05, 00 (as positional or `--exact-scope`) whose directory contains `unverified_candidates.txt` (i.e. a 01 output directory) must be named exactly `verified_candidates.txt`; otherwise exit 2. Files in directories without that sibling are not name-checked. This is a deliberate speed bump, not proof of ownership.

**`-x <pattern>` (repeatable):** glob matched against the *entire* hostname (or candidate bucket name in 03 `bucket_perm`), case-insensitive; a literal IP or CIDR is also accepted. A pattern without wildcards matches only a string equal to it: `-x checkout` excludes a host/candidate named exactly `checkout`; use `-x '*checkout*'` for substring. Exclusions are applied inside `host_in_scope`, so every fetch honors them.

#### 5.0.4 Confirmation semantics (defined once, in reconlib)

- **Scope confirmation (y/N):** before the first request to the target, scripts marked "confirms scope" print `Scope: mode=<m> root/file=<x> exclusions=<n>` and ask `Proceed? [y/N]`. `--yes` skips this prompt only. Non-TTY stdin without `--yes` → exit 2.
- **Typed confirmation:** the user must type an exact string (a count or a word). `--yes` never skips it. Non-TTY → exit 2, except where a script lists `--confirm-count N` (00 noisy batch; 01 `ip_recon`), which supplies the typed answer and must equal the real count or the script exits 2. Typed confirmations: 01 `ip_recon` (type the IP count), 02 `--fast` (type `FAST`), 00 `--include-noisy` (type the target count).
- **`--confirm-noisy` (07)** is a flag, not a prompt. 00 passes it only after its own typed confirmation.

#### 5.0.5 `--rate <N>`

Requests per second to the destination class in §4. Each script maps it to its tools as §4.1 states; the default is the number shown in §4.1 and repeated in the script's table.

#### 5.0.6 Headers

`-H "Name: value"` (repeatable), `-H1 <user>` → `X-HackerOne-Research: <user>`, `-HBB <user>` → `X-Bug-Bounty: <user>`, `~/.config/recon/headers.conf` (one `Name: value` per line, `#` comments; CLI wins on name collision). Headers are attached only by phases marked "yes" in §4.1. `reconlib` sets `HEADERS_ALLOWED=1` only inside those phases; `fetch_url` takes `--no-headers` and every third-party call site passes it. `--no-headers` on a script's command line suppresses all headers (headers.conf included) for the whole run. **Redaction:** a header is redacted (`Name: [REDACTED]`) when its **name** matches `(token|key|secret|auth|password|cookie)` case-insensitively; independently, `redact_text` replaces any `Bearer <x>` and any `[A-Za-z0-9_\-]{32,}` run in log text with `[REDACTED]`. `-H1`/`-HBB` usernames are not redacted.

#### 5.0.7 Exit codes and hard-fail thresholds

- `0` = every phase that ran completed. API-key-unset skips and standalone-safe skips (03) are warnings and count as clean.
- `1` = at least one phase hard-failed. **Hard-fail threshold, one rule everywhere:** a phase hard-fails when it attempted work and *zero* units succeeded (all sources of a multi-source phase failed; all fetches in a fetch loop failed; a single-tool phase's tool exited non-zero). Individual unit failures are warnings. A tool missing at preflight is exit 2, never a silent skip (§5.0.2).
- `2` = aborted before any work: bad arguments, missing required file/dir (e.g. `--from` not a directory), preflight failure, scope cannot be resolved, confirmation not given, unverified-candidates guard.
- `--from <dir>`: `[ -d "$FROM_DIR" ] || die 2` is the very first action.

#### 5.0.8 Slugs and target kinds

`slug(target)`: lowercase; `*` → `wild`; every character outside `[a-z0-9.-]` → `_`; collapse repeated `_`. `*.example.com` → `wild.example.com`; `10.0.0.0/24` → `10.0.0.0_24`. 01's `company_slug` is a different rule (stated in 01). Target kinds for 02: domain/wildcard, single IP, CIDR (≤1024 addresses, else exit 2). IP/CIDR targets skip `subs`, `permute`, `brute`, `crawl_subs`; `04` exits 2 on an IP/CIDR (archives are domain-keyed); `00` skips `04` for IP/CIDR targets with a logged note, which is not a failure.

#### 5.0.9 Authoritative common flags

| Flag | Definition |
| --- | --- |
| `-o <dir>` | §5.0.1 |
| `--from <asset_dir>` | Existing target root from earlier scripts (validated §5.0.7). Mutually exclusive with a script's own alternative input where stated |
| `--exact-scope <file>` | §5.0.3 |
| `--scope-root <domain>` | Regex-mode root for 03/06/07/08/09 when no `scope_exact.txt` exists and the directory name is not a hostname (required for `08 --input`) |
| `-x <pattern>` | §5.0.3 |
| `-H`, `-H1`, `-HBB`, `--no-headers` | §5.0.6; accepted by every script marked "yes" in §4.1 |
| `--rate <N>` | §5.0.5 |
| `--force` | Ignore markers (§5.0.2) |
| `--only <phase>` | §5.0.2; valid names listed per script |
| `--dry-run` | Only on 00, 01, 02, 03, 06, 07, 09: print what would run and counts; zero network calls, zero writes except logs |
| `--yes` | Skip the y/N scope confirmation (§5.0.4) |
| `-q` | Quiet console (log file unaffected) |
| `-h`, `--help` | Usage |
| `--selftest` | Only on reconlib, 00, 01, 09, 10: run built-in assertions on that script's pure functions; print `ALL PASS` or the failures |

#### 5.0.10 Wrapper functions (the only place a fragile tool CLI is encoded)

Each wrapper lives in the script that uses it, takes the arguments shown, and **must** satisfy the stated output contract; the body adapts to the installed tool version.

- `run_asn_org <company>` → stdout TSV `AS<number>\t<org name>\t<cidr or ->`, one line per range (used by 01 for amass intel, asnmap, metabigor).
- `run_golinkfinder <js_url>` → stdout one endpoint per line (relative or absolute), exit 0 even if none.
- `run_subjs <url_list_file>` → stdout one JS URL per line.
- `run_x8 <url> <method> <delay_ms>` → stdout one parameter name per line.
- `run_linkfinder <beautified_js_file>` → stdout one endpoint per line.
- `run_secretfinder <beautified_js_file>` → stdout the tool's `name -> value` lines.

---

### `reconlib.sh` — shared library

**Purpose:** scope checking, headers, rate limiting, safe fetch, markers, logging, confirmation, for every script. Never sends a request on its own.

**Functions:** header parsing (`add_h1_header`, `add_hbb_header`, `add_raw_header`, `build_headers`); redaction (`redact_header`, `redact_text`, `cmd_str`, §5.0.6); scope setup (`scope_setup_regex <root> [<glob>]`, `scope_setup_exact <file>`, `scope_setup_cidr <cidr>`, `scope_resolve` implementing §5.0.3); `host_in_scope <host>` (returns 0/1, applies `-x`); `url_to_host`, `url_scope_filter` (stdin URLs), `scope_filter` (stdin hostnames); `rate_sleep <rps>` (sleep `1/rps`; flat 1 s if `bc` is missing); `fetch_url [--no-headers] <url> <out> [<rate>] [<timeout_s>]` (scope-checks the host unless the caller passes `--third-party`, attaches headers only if `HEADERS_ALLOWED=1` and `--no-headers` is absent, logs the redacted command, sleeps per rate, never aborts the script on one failed fetch, returns non-zero on failure); markers (`resume_ok`, `begin_phase`, `mark_done`, `selected`, per §5.0.2); `confirm_yn`, `confirm_typed <expected> <prompt>` (§5.0.4); preflight helper `need_tools core|source <names...>`; logging (`log`, `say`, `warn`, `err`, `die`, `cmdlog`); validation (`is_ipv4`, `ip2int`, `int2ip`, `cidr_bounds`, `glob_to_regex`, `slug`); `public_suffix_root <hostname>` (§5, 01).

**Self-test:** `bash reconlib.sh --selftest` asserts: both scope modes and cidr mode, `-x` glob/IP/CIDR semantics, header parsing and collision rules, redaction (name-based and text-based), CIDR math, `slug`, marker skip logic.

---

### `01-company-asset-discovery.sh`

**Purpose:** from a company name, discover candidate root domains, ASNs and ranges, then test which candidates plausibly belong to the company. **Group:** A. **Script id:** 01. **Confirms scope:** no (it has no scope; E1/E2 are its gates).

**Phases (in order):** `asn` → `free_sources` → `paid_sources` → `consolidate` → `verify_owner` → `ip_recon` → `summary`. (`ip_recon` follows `verify_owner` so that only verified ranges are ever probed.)

**Flags** (common flags per §5.0.9: `--rate` default 2, `--only`, `--force`, `--dry-run`, `-q`, `-h`, `--selftest`, `-H*`/`--no-headers` for `ip_recon` only):

| Flag | Default | Notes |
| --- | --- | --- |
| `-k <company name>` | required | Quote multi-word names. Missing → exit 2 |
| `-o <dir>` | `./company-discovery-<company_slug>` | `company_slug`: lowercase; every run of non-alphanumeric characters (spaces, punctuation) → one `-`; strip leading/trailing `-`. "Example Corp, Inc." → `example-corp-inc` |
| `--from-file <file>` | none | One domain per line (`#` comments, blanks ignored). Appended to the candidate pool before `consolidate`; no bypass of `verify_owner` |
| `--ip-rate <N>` | 50 | Packets/requests per second in `ip_recon` (ranges are impractical at 2/s) |
| `--ip-max <N>` | 4096 | Refuse `ip_recon` if the total verified-range IP count exceeds N (phase hard-fails with a message to raise N or narrow ranges) |
| `--confirm-count <N>` | none | Typed-confirmation answer for non-TTY runs of `ip_recon`; must equal the IP count |

**Env vars:** `SECURITYTRAILS_API_KEY`, `CENSYS_API_ID`, `CENSYS_API_SECRET`, `SHODAN_API_KEY`, `GITHUB_TOKEN` — each source skipped with a warning if unset. `PSL_FILE` (default `/usr/share/publicsuffix/public_suffix_list.dat`).

**Phase specs**

- `asn`: `run_asn_org "<company>"` via, in order, `amass intel -org`, `asnmap -org`; `metabigor net --org` only if both returned nothing. All three are normalized by the wrapper. Writes `asn_list.txt` (TSV `AS<number>\t<org name>`, sorted unique) and `network_ranges.txt` (TSV `<cidr>\tAS<number>`, sorted unique).
- `free_sources`: crt.sh identity search `https://crt.sh/?q=<url-encoded company>&output=json`; hostnames from `common_name` and each line of `name_value` (strip leading `*.`) → `free_source_domains.txt` (one hostname per line). Printed to console/log for manual use, never fetched: Google dork queries `intext:"© <company>"`, `intitle:"<company>"`, `"<company>" "all rights reserved"`, and a reverse-WHOIS prompt. Manually collected results return via `--from-file`.
- `paid_sources` → `paid_source_domains.txt` (one hostname per line, first 3 result pages per source): SecurityTrails `POST /v1/domains/list` with filter `whois_organization = <company>`; Shodan `GET /shodan/host/search?query=org:"<company>"` and `ssl:"<company>"` (collect `hostnames`); Censys v2 hosts search on `services.tls.certificates.leaf_data.subject.organization:"<company>"` (collect `dns.names`); GitHub code search `"<company>"` with `Accept: application/vnd.github.text-match+json` (extract hostnames from fragments by regex). All results are candidates only.
- `consolidate`: union of `free_source_domains.txt`, `paid_source_domains.txt`, `--from-file`; lowercase; strip `*.` and trailing dot; reduce each name to its registrable root via `public_suffix_root`; sort unique → `candidate_root_domains.txt` (one root per line).
- `public_suffix_root <host>`: if `PSL_FILE` exists, apply the Public Suffix List algorithm (longest matching rule, wildcard and exception rules) and return suffix plus one label; else heuristic: last two labels, or last three when the second-level label is in {co, com, org, net, gov, edu, ac} and the TLD is two letters.
- `verify_owner`: see below. Also writes `verified_ranges.txt` (rows of `network_ranges.txt` whose ASN org name matches the company by the match rule) and `verification_report.tsv` (`domain\twhois\ttls\tasn\tverdict\tevidence`).
- `ip_recon` (E2): prints verified-range count and total IPs; typed confirmation of the IP count (§5.0.4). Fixed port set **80, 443, 8080, 8443**, never more. Steps: (1) `nmap -sn -n -PE -PP --max-rate <ip-rate>` over verified ranges → `live_ips.txt`; (2) `naabu -p 80,443,8080,8443 -rate <ip-rate>` on live IPs; (3) `httpx -tls-grab -json -rl <ip-rate>` (+ research headers) on open `ip:port` → `ip_http_metadata.json` (JSONL); (4) `dnsx -ptr -a -aaaa -cname -ns -mx -txt -resp -json` on live IPs → `ip_dns_metadata.json` (JSONL); (5) extract hostnames from httpx `tls.subject_cn`, `tls.subject_an`, `host`, and dnsx PTR answers → `domains_from_ips.txt` (HL, unfiltered). Roots of those hostnames not already verified are **appended to `unverified_candidates.txt` as `<root>\tFROM_IP`**; they never become verified here and are never fed back into `consolidate`. Read-only probes only; no exploitation.
- `summary`: `summary.txt` with counts per phase.

**`verify_owner` (fully specified).** Applies to every domain in `candidate_root_domains.txt`.

*Normalization `N(s)`:* (1) lowercase; (2) replace every character not in `[a-z0-9]` with a single space (so `-us` becomes the word `us`, and punctuation is gone); (3) split on whitespace into tokens; (4) repeatedly remove the **last** token while it is in the suffix set {`inc`, `ltd`, `llc`, `corp`, `corporation`, `co`, `us`, `usa`, `group`, `holdings`}, but never reduce the list to empty (if every token is a suffix, keep the original tokens). Order is: lowercase → punctuation to spaces → tokenize → iterative suffix strip.

*Match rule:* a source string matches iff `N(company)` and `N(string)` share at least one **whole token** of length ≥ 4 that is not in the generic set {`global`, `international`, `services`, `solutions`, `technologies`, `systems`, `bank`, `financial`, `online`, `digital`, `media`, `network`, `networks`, `partners`, `company`, `limited`, `america`, `american`, `united`, `national`}. Substring hits never count. `"Example Corp"` matches `"Example Corp Holdings"` (shared `example`); `"Ex"` does not match `"Example"`.

*Sources, per candidate root `D`:* (1) **WHOIS:** `whois D`; take values of lines matching `^\s*(Registrant|Admin) Organi[sz]ation:`; a value containing `redacted`, `privacy`, `proxy`, `whoisguard`, or `data protected` counts as no match. (2) **TLS:** `timeout 10 openssl s_client -connect D:443 -servername D </dev/null 2>/dev/null | openssl x509 -noout -subject -nameopt RFC2253`; parse `O=` with `(^|,)O=([^,]+)`; if the handshake to `D` fails, try `www.D` once (SNI set to the same name). Certificates without `O=` (domain-validated) yield no match. (3) **ASN:** resolve `D`'s A records (`dnsx -a -resp-only`), find the first CIDR in `network_ranges.txt` containing an address (`cidr_bounds`), look up its ASN in `asn_list.txt`, match the org name.

*Independence note:* sources 1 and 2 are independent of the company name input; **source 3 is not** — `asn_list.txt` was itself produced by searching that name, so source 3 can only corroborate.

*Verdict:* **PASS** (≥2 sources match) → `verified_candidates.txt`; **PARTIAL** (exactly 1) and **FAIL** (0) → `unverified_candidates.txt` (format `<domain>\t<PARTIAL|FAIL|FROM_IP>`). Expect PASS to be uncommon: DV certificates lack `O=` and WHOIS is often redacted. Even PASS is described to the user as a heuristic needing manual review before use as scope.

**Outputs:** see §3.2 (01 directory); `verified_candidates.txt` is one root domain per line. **When NOT to use:** the program gives an exact asset list or a true wildcard — go to `02`/`00`. **Exit codes:** §5.0.7. **Resume:** §5.0.2. **Smoke test:** `./01-company-asset-discovery.sh -k "Example Corp" --dry-run` prints every phase, tool, and API it would call; zero network calls. `--selftest` covers `N()`, the match rule, `company_slug`, `public_suffix_root`, CIDR lookup.

---

### `02-subdomain-recon.sh`

**Purpose:** live recon on one root domain, exact asset list, IP, or CIDR. **Group:** B (default member). **Script id:** 02. **Confirms scope:** yes.

**Phases (in order):** `subs` → `probe_1` → `permute` → `brute` → `probe_2` → `crawl_subs` → `probe_3` → `screens` → `ports` → `nmap` → `summary`. Each probe round is its own phase with its own marker. `--only probe` is an alias for `probe_3`.

**Exact-scope and IP/CIDR modes:** `subs`, `permute`, `brute`, `crawl_subs` do not run (zero subdomain inference); the host list is the scope file (or the IP/CIDR addresses), `unique.txt` is that list, and probing/screens/ports/nmap run normally.

**Flags** (common flags per §5.0.9: `-o`, `--exact-scope`, `-x`, `-H*`/`--no-headers`, `--force`, `--only`, `--dry-run`, `--yes`, `-q`, `-h`; no `--rate` — rates are tiered per tool, §4.1):

| Flag | Default | Notes |
| --- | --- | --- |
| `<target>` positional | required | Root domain, `*.domain.com`, `api-*.domain.com`, IP, or CIDR (§5.0.8). With `--exact-scope`, the positional is optional and only names the output directory |
| `--permute` | off | Enables `permute`. Skipped with a log line in exact/IP modes |
| `--permute-wordlist <file>` | `$SECLISTS_DIR/Discovery/DNS/subdomains-top1million-5000.txt` | **Decided:** gotator has no built-in wordlist; its `-perm` file is this SecLists list by default. Stated in `--help` and the README |
| `--brute` | off | Enables `brute` |
| `--brute-wordlist <file>` | none | Added on top of the two default sources; never replaces them |
| `-s` | off | Skip `screens` |
| `-n` | off | Skip `nmap` (naabu still runs) |
| `-p` | off | Skip `ports` and `nmap` |
| `-d`, `--deep` | off | naabu `-p 1-10000` instead of `-top-ports 1000` (naabu's `-top-ports` accepts only 100/1000/full) |
| `--fast` | off | Raises rates per §4.1; adds typed confirmation `FAST` after the scope confirmation (§5.0.4) |

**Phase specs**

- `subs`: sources (multi-source): `findomain`, `assetfinder`, `subfinder -rl 5`, `amass enum -d <root>` (v4.2.0), crt.sh `https://crt.sh/?q=%25.<root>&output=json` (60 s timeout), plus hostnames parsed from `urls/all_raw.txt` if present. The union of all raw hostnames (lowercased, unfiltered) is written to `subdomains/raw/amass_raw.txt`; scope-filtered → `subdomains/unique.txt`. Hard-fails only if every source fails (§5.0.7).
- `probe_N`: `httpx -rl 10 -threads 10 -json` (+ headers) over `unique.txt`; writes `alive_hosts.txt` (HL), `alive_urls.txt` (BU), `index.json` (JSONL). Each round re-reads the current `unique.txt` (`probe_1` after `subs`, `probe_2` after `permute`+`brute`, `probe_3` after `crawl_subs`).
- `permute`: `gotator -sub unique.txt -perm <wordlist> -depth 1 -numbers 3 -mindup -adv -md -silent` → candidates; refuse (hard-fail) if more than 250,000 candidates, telling the user to pass a smaller `--permute-wordlist`. Resolve with `dnsx` (wildcard handling as in `brute`); scope-filter; add to `unique.txt`.
- `brute`: (a) build `wordlists/custom_wordlist.txt`: for the first 20 hosts of `alive_urls.txt` (sorted), run `cewl -d 1 -m 4 --lowercase <url>` (+ `-H` per research header), keep tokens matching `^[a-z0-9-]{2,30}$`; (b) merge `custom_wordlist.txt` + `$SECLISTS_DIR/Discovery/DNS/subdomains-top1million-5000.txt` + optional `--brute-wordlist`, `sort -u`; (c) form `<word>.<root>`, resolve with `dnsx -rl 50 -t 20`. Wildcard handling: if `dnsx` supports `-wd`, use `-wd <root>`; otherwise resolve three random 16-character labels under `<root>`; if any resolves, record the answer set W and drop every candidate whose answers are all in W. Scope-filter; add to `unique.txt`.
- `crawl_subs`: `katana -jc -kf robotstxt,sitemapxml -cs <scope regex> -rl 10 -c 5` over `alive_urls.txt`, `run_subjs`, and `run_golinkfinder` over discovered JS URLs; **hostnames only** are extracted, scope-filtered, merged into `unique.txt`. Katana's crawl scope is the regex derived from the resolved scope, so out-of-scope URLs are never requested.
- `screens`: `gowitness` v3 over `alive_urls.txt` into `screenshots/`. `ports`: `naabu -list <hosts> -top-ports 1000 -rate 100 -c 10` → `ports/naabu.txt`, `ports/hosts_open.txt`. `nmap`: per host in `hosts_open.txt`, `nmap -sV --version-light -Pn -T3 --max-rate 50 -p <its open ports> -oN` appended to `scans/nmap.txt`.
- `summary`: diff then snapshot: previous = newest `subdomains/history/unique.*.txt` (none → first run, every host is `+`); `diff.txt` = sorted `comm` result as `+ host`/`- host`; then write the new snapshot. Also `summaries/02.summary.txt`.

**Safety:** every host passes `host_in_scope` before any probe, screenshot, scan, or crawl seed. **When NOT to use:** if the program restricts scanning, pass `-p` (and `-s` if screenshots are restricted); confirm the rate limit before `--fast`. **Exit codes:** §5.0.7. **Smoke test:** `./02-subdomain-recon.sh --dry-run example.com` prints phases and estimated host/query counts; zero network calls.

---

### `03-cloud-asset-recon.sh`

**Purpose:** find cloud-hosted assets via reused DNS data, fresh CNAME lookups, bucket-name permutation, and crawl-body grepping; list filenames of exposed buckets without ever downloading contents. **Group:** B, **always explicit opt-in**, never a default member. **Script id:** 03. **Confirms scope:** yes (before `katana_cloud`); `bucket_perm` has its own y/N confirmation (E3).

**Phases:** `amass_cloud` → `dnsx_cloud` → `bucket_perm` → `katana_cloud` → `summary`.

**Flags** (common: `-o`, `--from`, `-x`, `-H*`/`--no-headers`, `--scope-root`, `--exact-scope`, `--rate` default 2, `--force`, `--only`, `--dry-run`, `--yes`, `-q`, `-h`):

| Flag | Default | Notes |
| --- | --- | --- |
| `-k <keyword>` | none, repeatable | Keywords for permutation. 03 itself **never derives keywords**; 00 may derive and pass them, with a warning (see 00) |
| `--keywords-file <file>` | none | One keyword per line |

**`--from` rules:** missing/non-directory → exit 2 before phase 1. If `--from` is absent, or exists but lacks both `subdomains/raw/amass_raw.txt` and `subdomains/alive_urls.txt`, `amass_cloud`, `dnsx_cloud`, `katana_cloud` are skipped with a warning (clean, exit 0) and only `bucket_perm` runs — so 03 works fully standalone from keywords. With neither `--from` nor any keyword → exit 2.

**Phase specs**

- `amass_cloud`: grep `subdomains/raw/amass_raw.txt` (hostnames only) for the provider patterns in the table below; matches → status `referenced`. Does not re-run Amass.
- `dnsx_cloud`: `dnsx -cname -resp -rl <rate>` over `subdomains/unique.txt`; CNAME targets matching provider patterns → `referenced`. This, not `amass_raw.txt`, is the authoritative CNAME source.
- `bucket_perm` (E3): candidate generation: for each keyword K, the names `K`, and for each affix A in the fixed list {`dev`,`prod`,`staging`,`stage`,`test`,`qa`,`uat`,`backup`,`backups`,`assets`,`static`,`media`,`files`,`data`,`logs`,`public`,`private`,`internal`,`cdn`,`uploads`,`images`,`img`,`docs`,`web`,`www`,`app`,`api`,`admin`,`config`,`db`,`archive`,`old`,`temp`,`tmp`,`s3`,`bucket`,`storage`,`store`,`content`,`dist`,`build`,`release`} and separator S in {\`\`,`-`,`_`,`.`}: `K S A` and `A S K`. Remove names matching any `-x`; deduplicate; refuse (exit 2) if more than 10,000 candidates remain. Each candidate is validated per provider (S3-style: 3–63 chars of `[a-z0-9.-]`; Azure account: 3–24 chars `[a-z0-9]` only, separators removed; invalid ones skipped for that provider). Before probing: print candidate × provider counts and ask y/N stating that this probes third-party infrastructure, that names may belong to unrelated parties, and that nothing is downloaded. No headers sent.
- `katana_cloud`: **design decided; no `-do`, no gate.** Run `katana -list <alive_urls.txt scope-filtered> -d 3 -jc -cs <scope regex> -rl <rate> -sr -srd <tmp dir>` (stores responses locally; out-of-scope URLs are never requested because crawl scope is the in-scope regex). Then grep the stored response files (local only) for provider hostname patterns → `referenced` rows; delete the tmp dir. This behaves identically whatever katana's `-do` does, because `-do` is never passed.
- `summary`: counts per provider/status to `summaries/03.summary.txt`.

**Providers, probe URLs, and status mapping** (HTTP GET, anonymous, 10 s timeout; first response page only, at most 1000 keys, no pagination):

| Provider | Probe | Pattern for `referenced` | listable | exists-not-listable | not-found |
| --- | --- | --- | --- | --- | --- |
| S3 | `https://<n>.s3.amazonaws.com/`; on 301/307 re-probe once at `Location` if its host ends `.amazonaws.com` | `.s3.amazonaws.com`, `.s3-*.amazonaws.com` | 200 + `ListBucketResult` | 403 (or unfollowed redirect) | 404 `NoSuchBucket` |
| Azure Blob | DNS-resolve `<n>.blob.core.windows.net` (NXDOMAIN → not-found); if it resolves, probe `https://<n>.blob.core.windows.net/<c>?restype=container&comp=list` for containers `$web`, `public`, `assets`, `static`, `uploads`, `backup`, `media`, `files`, `data` | `.blob.core.windows.net` | 200 + `EnumerationResults` | account resolves, no container listable | NXDOMAIN |
| GCS | `https://storage.googleapis.com/<n>/` | `.storage.googleapis.com`, `storage.googleapis.com/` | 200 + `ListBucketResult` | 403 | 404 |
| DO Spaces | `https://<n>.<r>.digitaloceanspaces.com/`, r ∈ nyc3, ams3, sgp1, sfo2, sfo3, fra1, syd1 | `.digitaloceanspaces.com` | as S3 | as S3 | as S3 |
| Backblaze B2 | `https://<n>.s3.<r>.backblazeb2.com/`, r ∈ us-west-001, us-west-002, us-west-004, us-east-005, eu-central-003 | `.backblazeb2.com` | as S3 | as S3 | as S3 |
| Wasabi | `https://<n>.s3.<r>.wasabisys.com/`, r ∈ us-east-1, us-east-2, us-west-1, eu-central-1, ap-northeast-1 | `.wasabisys.com` | as S3 | as S3 | as S3 |
| Firebase Storage | `https://firebasestorage.googleapis.com/v0/b/<n>.appspot.com/o` and `<n>.firebasestorage.app` | `.firebaseio.com`, `firebasestorage.googleapis.com`, `.firebasestorage.app` | 200 + `items` | 403 | 404 |
| Cloudflare R2 | **not probed by name** (public R2 buckets use account-scoped or random `pub-<hash>.r2.dev` hostnames that cannot be guessed) | `.r2.dev`, `.r2.cloudflarestorage.com` | — | — | — |

Any other response, unfollowed redirect, or timeout → `error:<code|timeout>` in `bucket_probe_all.tsv` only. 403 is reported as `exists-not-listable`, never discarded.

**Content rule (absolute):** never download or read file contents; filenames only. Filenames matching `credential|\.env|\.sql|backup|\.pem|\.key|id_rsa|\.kdbx|secret|\.bak|\.p12|\.pfx` are listed in `flagged_filenames`; what to do next is always yours. Every listable result is annotated: "confirm this bucket actually belongs to the target before treating it as in scope."

**When NOT to use:** the program does not list cloud storage as in scope, or you have no keyword basis. **Exit codes:** §5.0.7. **Smoke test:** `./03-cloud-asset-recon.sh -k example --dry-run` prints providers and candidate counts; zero requests.

---

### `04-archive-url-recon.sh`

**Purpose:** passive historical URL mining for one hostname or root domain via third-party archives. **Group:** B (default member). **Script id:** 04. **Confirms scope:** only when `--verify` is passed.

**Phases:** `collect` → `scope` → `split` → `verify` (opt-in) → `summary`.

**Flags** (common: `-o`, `--exact-scope`, `-x`, `-H*`/`--no-headers` (verify only), `--rate` default 5 (verify only), `--force`, `--only`, `--yes`, `-q`, `-h`; no `--dry-run`: the default mode already sends nothing to the target):

| Flag | Default | Notes |
| --- | --- | --- |
| `<target>` positional | required | Hostname or root domain. IP/CIDR → exit 2 (§5.0.8) |
| `--verify` | off | The only phase that contacts the target |

**Phase specs**

- `collect` (multi-source): `gau --subs --providers wayback,commoncrawl,otx,urlscan <target>` → `urls/raw/gau.txt`; `waybackurls` → `urls/raw/waybackurls.txt`; `waymore -i <target> -mode U` → `urls/raw/waymore.txt`. Union, sorted unique → `urls/all_raw.txt`. These tools query only third-party archives.
- `scope`: strip fragments; `url_scope_filter` → `urls/archive_scoped.txt`; rejected → `urls/archive_discarded.txt`.
- `split`: URLs whose path (before `?`) ends `.js` or `.mjs` → `urls/js_urls.txt`; every other scoped URL → `urls/other_urls.txt`.
- `verify`: for each scoped URL, `fetch_url` (headers sent) at `--rate`; record `<status>\t<URL>` for any HTTP response with status 200–399, 401, 403, 405 → `urls/archive_verified.txt`. `summary` → `summaries/04.summary.txt`.

**Safety:** `collect`, `scope`, `split` send nothing to the target. **When NOT to use:** no reason to skip in default mode; use `--verify` only when you accept the request volume. **Exit codes:** §5.0.7. **Smoke test:** `./04-archive-url-recon.sh example.com` completes with zero requests to `example.com`.

---

### `05-har-js-endpoint-recon.sh`

**Purpose:** extract JS files, endpoints, candidate secrets, and pattern matches from HAR captures merged with an asset's archive URLs. **Group:** C. **Script id:** 05. **Confirms scope:** yes (before `fetch_js`).

**Session model (decided):** 05 is **one run per target root, accumulating HARs**: `--har` is repeatable and every file in `har/` is processed on each run. To add a new capture, pass it with `--har` and rerun with `--force`; earlier captures are reprocessed, not lost. (Chosen over per-session subdirectories because every downstream script reads singleton paths.)

**Phases:** `parse_har` → `merge_sources` → `fetch_js` → `beautify` → `check_maps` → `extract_endpoints` → `extract_secrets` → `gf_filter` → `notes_template` → `summary`.

**Flags** (common: `-o`, `--from`, `--exact-scope`, `-x`, `-H*`/`--no-headers`, `--rate` default 5, `--force`, `--only`, `--yes`, `-q`, `-h`):

| Flag | Default | Notes |
| --- | --- | --- |
| `-t <label>` | required | Names the asset and the default `-o` (`slug(label)`). Scope: per §5.0.3; as a root only if it is a valid hostname, otherwise `--exact-scope` or `scope_exact.txt` is required (exit 2 if none) |
| `--har <file>` | none, repeatable | Copied into `har/` (chmod 600; skipped if already that file). Contains cookies/tokens — the README warns; they are never written to any other file |
| `--archive-js-urls <file>`, `--archive-other-urls <file>` | none | Pair; mutually exclusive with `--from` (both given → exit 2) |
| `--no-maps` | off | Skip `check_maps` |

`--from <dir>` reads `urls/js_urls.txt` and `urls/other_urls.txt`; if both are empty/missing it proceeds HAR-only with a warning. At least one of a HAR or an archive source is required (else exit 2).

**Phase specs**

- `parse_har`: for each `har/*.har`, with `jq`, emit `METHOD url [params]` to `endpoints/har_requests.txt` (params = query names, form-field names, top-level JSON body keys; headers/cookies/bodies never written); scope-filtered; sorted unique. Record JS URLs (response mimeType containing `javascript`, or path ending `.js`/`.mjs`).
- `merge_sources`: `js/urls.txt` = HAR JS URLs ∪ archive JS URLs (scope-filtered, sorted unique); `endpoints/url_pool.txt` = HAR URLs ∪ archive JS and other URLs (scope-filtered).
- `fetch_js`: `fetch_url` each URL in `js/urls.txt` not already present (unless `--force`), 5 MB cap, `--rate`; save to `js/files/<hash12>.js.src`; append `<hash12>\t<url>` to `js/url_map.txt`. Individual failures warn; hard-fail only if all fail.
- `beautify`: `js-beautify` each `.js.src` → `<hash12>.js`.
- `check_maps`: if a `.js.src` contains a `sourceMappingURL=` comment, resolve it against the JS URL, scope-check, fetch → `<hash12>.js.map`.
- `extract_endpoints`: `run_linkfinder` per `.js`; relative results are resolved against the origin of that file's URL (via `url_map.txt`); scope-filtered; all → `endpoints/if_out.txt`. `if_out_filtered.txt` removes: asset extensions (`png|jpe?g|gif|svg|ico|css|woff2?|ttf|eot|map`), `data:` URIs, MIME-type strings (`^(application|text|image|audio|video|font)/`), `w3.org`, `localhost`.
- `extract_secrets`: `run_secretfinder` per `.js`; each output line is prefixed `<js_url>\t` → `secrets/sf_out.txt`. Never validates anything (that is 10's job).
- `gf_filter`: for each pattern in {`idor`,`ssrf`,`sqli`,`xss`,`redirect`,`lfi`,`rce`,`ssti`}, run `gf <pattern>` over `url_pool.txt` ∪ `if_out_filtered.txt`; write `gf/gf_<pattern>.txt` only if non-empty.
- `notes_template`: create `notes.md` (sections: Target, Scope, Interesting endpoints, Auth flows, Hypotheses, Findings, Dead ends) **only if absent**. It is never overwritten while present, even with `--force`; if deleted, it is regenerated.
- `summary` → `summaries/05.summary.txt`.

**Safety:** every JS/map fetch is scope-checked first; out-of-scope HAR URLs (e.g. analytics) are discarded unfetched. **When NOT to use:** no HAR and no archive input. **Exit codes:** §5.0.7. **Smoke test:** `./05-har-js-endpoint-recon.sh -t example.com --har /path/session.har --no-maps` completes and creates `notes.md`.

---

### `06-site-crawl-recon.sh`

**Purpose:** broader HTML/JS endpoint crawl of live hosts, reusing `02`'s live URLs and `04`'s archive URLs. **Group:** C. **Script id:** 06. **Confirms scope:** yes.

**Phases:** `seed` → `crawl` → `headless` (only with `--headless`) → `golinkfinder` → `consolidate` → `summary`.

**Flags** (common: `-o`, `--from` (required), `--exact-scope`, `--scope-root`, `-x`, `-H*`/`--no-headers`, `--rate` default 5, `--force`, `--only`, `--dry-run`, `--yes`, `-q`, `-h`): `--headless` (off) — second katana pass for JS-rendered content.

**Phase specs**

- `seed`: seeds = `subdomains/alive_urls.txt` passed through `url_scope_filter`. Missing/empty → exit 2 ("run 02 first").
- `crawl`: `katana -list <seeds> -d 5 -jc -kf robotstxt,sitemapxml -cs <scope regex> -c 10 -p 10 -timeout 30 -retry 2 -rl <rate> -silent -o katana_results.txt`. **`--rate` maps to `-rl`.** The `-cs` regex is built from the resolved scope (one `-cs` per host in exact mode), so out-of-scope URLs are never requested; `-fs rdn` is not used.
- `headless`: `katana -list <seeds> -hl -d 3 -jc -cs <regex> -c 5 -p 5 -timeout 30 -retry 2 -rl <rate> -silent`, plus `-no-sandbox` when running as root.
- `golinkfinder`: for each in-scope `.js`/`.mjs` URL in the katana results, `run_golinkfinder`; relative endpoints resolved against the JS URL's origin; scope-filtered; paced at `--rate` → `golinkfinder_results.txt`. This is a deliberate wider-set second pass than 05's HAR-derived JS.
- `consolidate`: `all_crawl_urls.txt` lines `[katana] <url>`, `[katana-headless] <url>`, `[golinkfinder] <url>`, and `[archive] <url>` copied from `urls/archive_scoped.txt` if present. **Archive URLs are merged, never fetched** (decided: 06 re-requests nothing from the archive). 06 does not re-run gau/waybackurls.

**Safety:** every kept URL passes `host_in_scope`. **When NOT to use:** `02` has not produced `alive_urls.txt`. **Smoke test:** `./06-site-crawl-recon.sh --from ./recon_target/example.com --dry-run` prints seed and archive counts; zero requests.

---

### `07-endpoint-bruteforce.sh`

**Purpose:** directory, file, and API-route brute-forcing with ffuf. The noisiest script; always opt-in. **Group:** C. **Script id:** 07. **Confirms scope:** yes.

**Phases:** `dir_fuzz` → `file_fuzz` → `api_fuzz` → `summary`.

**Flags** (common: `-o`, `--from` (required), `--exact-scope`, `--scope-root`, `-x`, `-H*`/`--no-headers`, `--rate` default 20, `--force`, `--only`, `--dry-run`, `--yes`, `-q`, `-h`):

| Flag | Default | Notes |
| --- | --- | --- |
| `--confirm-noisy` | required to run | Without it the script exits 2 (not required with `--dry-run`) |
| `--exclude-path <pattern>` | none, repeatable | Case-insensitive **glob** matched against `/<word>` (and, post-run, against the result URL's path); `*` matches across `/`. Matching words are removed from the wordlist *before* fuzzing, so excluded paths are never requested |
| `-fs <size>` | none | Passed to ffuf `-fs` only if given. Never auto-guessed. If absent, the script logs that no baseline size was set (soft-404 noise possible) |

**Targets and requests:** hosts = `subdomains/alive_urls.txt` through `url_scope_filter` (no way to disable). For each base URL B (no trailing slash), ffuf runs with `-t 10 -rate <rate> -timeout 10 -maxtime 3600 -ac -of json -s`, no recursion, headers via `-H`, `-fs` if given:

| Phase | URL pattern | Wordlist (`$SECLISTS_DIR`) | `-mc` |
| --- | --- | --- | --- |
| `dir_fuzz` | `B/FUZZ` | `Discovery/Web-Content/raft-large-directories.txt` | `200,201,202,203,204,301,302,307,308,401,403,405` |
| `file_fuzz` | `B/FUZZ` (no `-e`: the list already carries extensions) | `Discovery/Web-Content/raft-large-files.txt` | `200,201,202,203,204,301,302,307,308,401,403` |
| `api_fuzz` | `B/FUZZ` and `B/api/FUZZ` | `Discovery/Web-Content/api/api-endpoints.txt`, leading `/` stripped | `200,201,202,203,204,301,302,307,308,401,403,405,500` |

`-fc 404` is dropped (redundant: 404 is outside every `-mc`). `-ac` is on for every invocation (single-page apps return 200 for every path).

**Outputs:** per-host runs write `enumeration/ffuf/raw/<host-slug>.<type>.json`; `{dir,file,api}_fuzz_results.json` are `jq -s` arrays of those; `ffuf_discovered_urls.txt` is every result URL, sorted unique. **Safety:** refuses without `--confirm-noisy`; every URL scope-checked first. **When NOT to use:** the program does not explicitly permit brute-forcing. **Smoke test:** `./07-endpoint-bruteforce.sh --from ./recon_target/example.com --dry-run` prints hosts, wordlists, flags.

---

### `08-param-discovery.sh`

**Purpose:** hidden parameter discovery on endpoints that carry no parameters. **Group:** C. **Script id:** 08. **Confirms scope:** yes.

**Phases:** `arjun_pass` → `x8_pass` (only with `--x8`) → `summary`.

**Flags** (common: `-o`, `--exact-scope`, `--scope-root`, `-x`, `-H*`/`--no-headers`, `--rate` default 5, `--force`, `--only`, `--yes`, `-q`, `-h`; no `--dry-run` — `--max-endpoints` is the guard):

| Flag | Default | Notes |
| --- | --- | --- |
| `--from <asset_dir>` | none | Reads `endpoints/endpoints_without_params.txt`, **produced by `09 --only merge`**; absent → exit 2 with that instruction. Mutually exclusive with `--input` |
| `--input <file>` | none | URL list; **requires** `--exact-scope` or `--scope-root` (no directory to infer scope from) |
| `--methods <list>` | `GET` | Comma list of `GET`, `POST`, `JSON`. `POST`/`JSON` additionally require `--confirm-post` because guessing parameters on state-changing methods can change state |
| `--confirm-post` | off | See above |
| `--max-endpoints <N>` | 200 | Refuse to run on more endpoints (exit 2); raise deliberately |
| `--exclude-path <pattern>` | none | Same semantics as 07, applied to the endpoint path |
| `--x8` | off | Enables `x8_pass` |

**Invocation (decided):** per endpoint and method, `arjun -u <url> -m <GET|POST|JSON> --stable -d <D> -oJ <tmp>` with `D = 0` if `--rate` ≥ 5 else `ceil(1/rate)`, plus an inter-endpoint `rate_sleep`. `--passive` is dropped (it queries archives and duplicates 04) and `-t` is dropped (`--stable` runs single-threaded, so `-t 10` would be inert). x8 via `run_x8 <url> <method> <delay_ms>` with `delay_ms = 1000/rate` and wordlist `$SECLISTS_DIR/Discovery/Web-Content/burp-parameter-names.txt`.

**Output:** `enumeration/params/hidden_parameters_found.txt`, lines `METHOD url?param1&param2`. **Safety:** each endpoint scope-checked first. **When NOT to use:** before `05`/`06`/`07` and `09 --only merge` have produced a parameter-free endpoint list. **Smoke test:** `./08-param-discovery.sh --input ./endpoints.txt --scope-root example.com -o /tmp/paramtest` on a short list completes and writes the output file.

---

### `09-attack-vector-builder.sh`

**Purpose:** consolidate every endpoint source into one testable list, keeping confirmed and unverified separate. **Group:** C. **Script id:** 09. **Confirms scope:** no (zero network calls; it still applies `host_in_scope` to filter lines).

**Phases:** `merge` → `vectors` → `variants` → `summary`. **Run order:** `09 --only merge` (writes `merged_endpoints.txt` and `endpoints_without_params.txt`) → `08` → full `09` (adds `params`).

**Flags** (common: `-o`, `--from` (**always required**), `--exact-scope`, `--scope-root`, `-x`, `--force`, `--only`, `--dry-run`, `-q`, `-h`, `--selftest`):

| Flag | Default | Notes |
| --- | --- | --- |
| `--burp-sitemap <xml>` | none | **Additional** to `--from` (both are read). Burp's exported items (`<url>`, `<method>`) parsed with `python3` stdlib `xml.etree`; scope-filtered |
| `--merge-unverified` | off | Folds unverified vectors into `FINAL_ATTACK_VECTORS.txt` |
| `--include-unconfirmed` | off | Folds method-variant candidates into `FINAL_ATTACK_VECTORS.txt` (label retained) |

**Inputs (`--from`, exact list; missing files are skipped and logged; `js/files/` and raw crawl files are never read):**

| File | Tag | Method |
| --- | --- | --- |
| `endpoints/har_requests.txt` | `har` | as recorded |
| `enumeration/crawl/all_crawl_urls.txt` | `[katana]`,`[katana-headless]` → `crawl`; `[golinkfinder]` → `js`; `[archive]` lines **ignored** (archive is read directly, preventing double counting) | GET |
| `enumeration/ffuf/ffuf_discovered_urls.txt` | `ffuf` | GET |
| `enumeration/params/hidden_parameters_found.txt` | `params` | as recorded; `url?a&b` → `[a, b]` on the bare URL |
| `endpoints/if_out_filtered.txt` | `js` | GET |
| `urls/archive_scoped.txt` | `archive` | GET |
| `--burp-sitemap` | `burp` | as recorded |
| `gf/gf_*.txt` | annotation only, not a source | — |

**Record format and merge (decided):** a vector line is `METHOD URL [p1, p2] | src=<tags> | gf=<patterns>` (brackets omitted if no params; `gf=` omitted if none; `|`-separated trailing fields keep tags distinct from the bracketed params). *Normalization:* lowercase scheme and host; drop default ports and fragment; sort query parameters by name. *Dedup key:* `(METHOD, normalized URL)`; lines sharing a key are merged with **union** of tags and params (this is what lets "archive-only" be decided). `sort -u` is applied to the merged result.

**Split rule:** confirmed sources = {`har`, `crawl`, `ffuf`, `params`, `burp`} (observed live). A vector with at least one confirmed tag → `FINAL_ATTACK_VECTORS.txt`. A vector whose tags are only `archive` and/or `js` → `attack_vectors_UNVERIFIED.txt`, unless `--merge-unverified`.

**gf annotation (decided):** for each `gf_<p>.txt`, take each URL's path (no scheme/host/query, trailing `/` stripped, each all-digit or UUID segment replaced by `{id}`); a vector gets `gf=<p>` iff its path, normalized identically, **equals** one of them (whole-path equality, not prefix). Best-effort heuristic only.

**Variants:** for a confirmed vector with method GET whose path matches `(^|/)api(/|$)` or `/v[0-9]+(/|$)` and for which no non-GET record with the same normalized URL exists, write POST, PUT, DELETE, PATCH candidates to `attack_vectors_API_UNCONFIRMED.txt`, each suffixed `| UNCONFIRMED — verify in Burp before testing; do not fuzz state-changing methods on an unconfirmed candidate`. Never in FINAL unless `--include-unconfirmed`.

**`endpoints_without_params.txt`:** URLs (no query string) of merged vectors that have a confirmed tag, method GET, and no params; sorted unique.

**Outputs:** `endpoints/merged_endpoints.txt` (all merged lines, pre-split), `endpoints_without_params.txt`, `FINAL_ATTACK_VECTORS.txt`, `attack_vectors_UNVERIFIED.txt`, `attack_vectors_API_UNCONFIRMED.txt`, `summaries/09.summary.txt` (confirmed / unverified / unconfirmed counts, never blended). **Safety:** zero network calls; never presents a variant as observed. **When NOT to use:** before at least one of 05/06/07/08 has produced output. **Smoke test:** `./09-attack-vector-builder.sh --from ./recon_target/example.com --dry-run`. `--selftest` covers URL normalization, dedup/tag union, split, gf matching, `url?a&b` parsing.

---

### `10-secret-key-validation.sh`

**Purpose:** validate candidate secrets against the **key's own third-party service**, never the bug bounty target. **Group:** D. **Script id:** 10. **Confirms scope:** n/a (never touches the target — E4 instead).

**Phases:** `classify` → per-type `confirm` + `check` → `report`.

**Flags** (common: `-o` default = dirname of `-i`, `--rate` default 2, `-q`, `-h`, `--selftest`; no `-x`/`-H*`/scope flags — never applicable):

| Flag | Default | Notes |
| --- | --- | --- |
| `-i <file>` | required | SecretFinder output (`secrets/sf_out.txt` format: `<js_url>\t<line>`) |
| `--only <types>` | all 7 | Comma subset of `aws,stripe,twilio,sendgrid,slack,github,google` |
| `--yes` | off | Skips the per-type y/N; still only checks selected types |
| `--program-policy-ack` | required before any check | You must pass this flag acknowledging the program's policy permits validating discovered credentials; absent → exit 2 before `classify` |

**Prerequisite:** `aws` CLI (configured with no profile needed — only `sts get-caller-identity` using the candidate's own key pair via `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` env vars set per-check, then unset) must be installed for the `aws` type; absent → that type is skipped with a warning, others proceed.

**Classification regexes** (applied to each SecretFinder line's value, case-sensitive unless noted):

| Type | Regex | Pairing |
| --- | --- | --- |
| AWS access key | `\bAKIA[0-9A-Z]{16}\b` | paired with the nearest AWS secret (next rule) appearing within 5 lines in the same `sf_out.txt`, by file order; label `best-effort pairing — CONFIRM MANUALLY` |
| AWS secret | `\b[A-Za-z0-9/+=]{40}\b` (only considered as a candidate when within 5 lines of an AKIA match; never classified alone — this pattern alone is too generic) | see above |
| Stripe | `\b(sk\|rk)_(live\|test)_[0-9A-Za-z]{24,99}\b` | none |
| Twilio SID | `\bAC[0-9a-f]{32}\b` | paired with the nearest Twilio auth token within 5 lines |
| Twilio token | `\b[0-9a-f]{32}\b` immediately preceded by a line/key containing `token` (case-insensitive), and within 5 lines of an `AC` SID | see above |
| SendGrid | `\bSG\.[0-9A-Za-z_-]{22}\.[0-9A-Za-z_-]{43}\b` | none |
| Slack | `\bxox[baprs]-[0-9A-Za-z-]{10,72}\b` | none |
| GitHub | `\bgh[pousr]_[0-9A-Za-z]{36}\b` | none |
| Google API key | `\bAIza[0-9A-Za-z_-]{35}\b` | none |

**Masking:** every key value is shown with only its last 4 characters (`****<last4>`) everywhere except `-i`'s own content, which is never modified.

**Confirmation:** one y/N prompt per detected type, stating the exact check it will make (e.g. "Check 3 candidate GitHub tokens against api.github.com/user?"); `--yes` skips the prompt but not `--program-policy-ack` and not per-`--only` type selection.

**Checks** (read-only, one call per candidate, 10 s timeout, `--rate` paced per type):

- AWS: `aws sts get-caller-identity --output json` with the pair as env creds → LIVE + account id, or DEAD on `AuthFailure`/`InvalidClientTokenId`/`SignatureDoesNotMatch`, else UNKNOWN.
- Stripe: `GET https://api.stripe.com/v1/balance -H "Authorization: Bearer <key>"` → 200 LIVE, 401 DEAD, else UNKNOWN.
- Twilio: `GET https://api.twilio.com/2010-04-01/Accounts/<sid>.json -u <sid>:<token>` → 200 LIVE, 401 DEAD, else UNKNOWN.
- SendGrid: `GET https://api.sendgrid.com/v3/scopes -H "Authorization: Bearer <key>"` → 200 LIVE (+ scope count), 401 DEAD, else UNKNOWN.
- Slack: `POST https://slack.com/api/auth.test -H "Authorization: Bearer <key>"` → body `ok:true` LIVE (+ team), `ok:false` DEAD, else UNKNOWN.
- GitHub: `GET https://api.github.com/user -H "Authorization: token <key>"` → 200 LIVE (+ login), 401 DEAD, else UNKNOWN.
- Google: `GET https://www.googleapis.com/discovery/v1/apis/customsearch/v1/rest?key=<key>` (a Discovery-document lookup with no quota cost or per-project side effects) → 200 LIVE, 400/403 with body `API_KEY_INVALID` DEAD, else UNKNOWN. **Confirms only that the key is a syntactically live Google API key accepted by this endpoint** — a key restricted to a different API by referrer/IP/API restrictions may show UNKNOWN here while still being live elsewhere; `key_status.txt`'s detail column states this caveat on every Google row.

**Output:** `secrets/key_status.txt`, TSV `type\tmasked_key\tstatus\tdetail`. **Safety:** never writes/deletes/sends/purchases; every check is a read-only GET or an auth-only call; never targets the bug bounty target (verified: every URL above has a fixed, hardcoded host, never derived from the finding's source). A LIVE result is where the script stops — reporting is your decision. Authenticating with a found key against its own service is itself accessing a third party's (possibly the target's) account; `--program-policy-ack` exists because this is not universally permitted by bounty program rules, correcting the previous "always safe to run" claim. **Exit codes:** §5.0.7. **Smoke test:** run against a file with one fake GitHub token; confirm at the prompt; expect `DEAD` (401), no error. `--selftest` covers all 9 classification regexes and the pairing window logic.

---

### `00-pipeline-runner.sh`

**Purpose:** loop `02` and `04` (and, opt-in, `03`, `07`) across every asset in a scope file, sequentially, with batch-level confirmation. **Group:** E. **Script id:** 00. **Confirms scope:** yes, once, for the whole batch (§5.0.4), before touching the first target.

**Flags** (common: `-o` default `./recon_target`, `-x`, `-H*`/`--no-headers`, `--rate`, `--force`, `--dry-run`, `--yes`, `-q`, `-h`, `--selftest`):

```
<scope_file>            (required positional)
--exact                 every target in scope_file is treated as a single exact
                        host (exact mode); default is regex mode (target = root domain)
-o <base_dir>
--include-cloud
--include-noisy
--keywords-map <file>
-k <keyword list>
--rate <N>
-x <pattern>            (repeatable)
-H1 / -HBB / -H / --no-headers
--no-ports / --no-screens / --no-nmap   (forwarded to 02 as -p / -s / -n)
--exclude-path <pattern>  (repeatable; forwarded to 07)
-fs <size>               (forwarded to 07)
--verify                 (forwarded to 04)
--dry-run
--force
--yes
-q
```

There is no `--include-group` flag (Group B's default members are fixed at `02` + `04`; no other grouping exists at orchestration level).

**Input contract:** `<scope_file>`, one target per line (`#`/blank ignored). Each line is either a bare hostname/root domain (regex mode per target, unless `--exact` makes the whole file one exact-mode scope shared by every target's `02`/`04` run — in `--exact` mode every line is instead folded into one shared `scope_exact.txt`, grouped by registrable root via `public_suffix_root`, and one `02`/`04` run happens per distinct root) or an IP/CIDR (02-only; 04 is skipped for it, logged, not a failure).

**`--include-cloud` keyword handling (decided):**

1. `--keywords-map <file>` (CSV `target,keyword1;keyword2`) wins if present for that target.
2. Else global `-k "keyword1,keyword2"` is used for every target.
3. Else **00 derives** one fallback keyword per domain target: `public_suffix_root(target)`, strip the public suffix, replace remaining `.`/`-` with nothing, lowercase — e.g. `shop.example.co.uk` → root `example.co.uk` → keyword `example`. A visible warning recommends an explicit `-k`/`--keywords-map`. This derivation happens only in `00`; `03` itself never derives keywords (no contradiction: 03's "never auto-derived" rule binds 03, not its caller).
4. An IP/CIDR target with no `-k`/`--keywords-map` entry covering it → exit 2 naming the target.

If `;` or `,` must appear inside a keyword itself, `--keywords-map` fields may be double-quoted CSV per RFC 4180; `00` parses with that rule.

**`--include-noisy` batch confirmation:** forwards `--confirm-noisy` to every `07` call. Before the batch starts, `00` prints `This batch will run ffuf against N targets.` and requires the user to type the literal number `N`; `--yes` does not skip this (per §5.0.4, typed confirmations are never skipped by `--yes`). Non-interactive stdin → exit 2 unless `--confirm-count N` is given and matches.

**Default behavior:** `02` then `04` per target, sequentially. `03` only with `--include-cloud`; `07` only with `--include-noisy`. `--no-ports`/`--no-screens`/`--no-nmap` forward to every `02` call (default: all three run, per §1's named default). `05`, `06`, `08`, `09`, `10` are never invoked by `00`.

**Per-target failure policy (decided):** `00` does not stop the batch on a child's non-zero exit; it logs the exit code to `batch_summary.txt` and proceeds to the next script/target. `--force`, `-q` are forwarded to every child; `--dry-run` is not forwarded — `00 --dry-run` prints the full per-target plan (every script, every flag, every estimated count from each child's own `--dry-run`) and invokes zero children.

**Outputs:** `<base_dir>/batch_summary.txt` (TSV `target\tscript\texit_code`), `<base_dir>/pipeline.log` (concatenated child `run.log`s for this batch), plus each child's normal target-root output under `<base_dir>/<slug>/`.

**Safety:** targets run strictly sequentially, never in parallel. Batch-level scope confirmation lists every target and the scripts that will run against it before any work begins. **Exit codes:** `0` = every child exit 0; `1` = any child exited 1 or 2 somewhere in the batch; `2` = aborted before running anything (bad args, missing/empty scope file, confirmation declined). **Smoke test:** `./00-pipeline-runner.sh --dry-run ./scope_exact.txt` lists every target and script that would run, no network calls. `--selftest` covers keyword derivation, CSV parsing, and exact-mode root grouping.

---

## 6. Cross-Cutting Conventions

**`--dry-run`:** present on `00`, `01`, `02`, `03`, `06`, `07`, `09` (§5.0.9). `04`, `05`, `08`, `10` do not have it: `04`'s default mode already sends nothing; `05`/`08`/`10` instead cap work with `--max-endpoints`/confirmation prompts, which serves the same "see before you commit" purpose without a separate mode.

**Exit codes:** defined once, §5.0.7. Do not restate per script beyond "§5.0.7."

**Tool versions pinned (explicit, no reference to code outside this document):** `amass v4.2.0` (flags in this document target v4; before using Amass v5, verify `-org`, `enum -d`, and `intel -org` still parse the same way — v5 changed its CLI), `katana v1.0+`, `httpx v1.3+`, `naabu v2.1+`, `subfinder v2.6+`, `dnsx v1.2+` (falls back to the two-pass wildcard method in 02 `brute` if `-wd` is absent), `ffuf v2.1+`, `arjun v2.2+`, `gotator v1.0+` (no built-in wordlist in any released version; §5, 02 sets the SecLists default unconditionally), `gowitness v3+`, `cewl v6+`, `js-beautify v1.14+`, LinkFinder (mishmashbangbang fork or `pip install linkfinder`), SecretFinder (`pip install secretfinder`), `gf v3+` with patterns installed to `~/.gf/`, `jq v1.6+`, `whois`, `openssl v3+`, `aws` CLI v2 (10 only). SecLists is installed to `$SECLISTS_DIR` (default `/opt/SecLists`; must be set or the default path must exist, checked at preflight by every script that references it). v0x is **not used anywhere** in this toolkit (replaced by CeWL in 02 `brute`, per §5).

**Install block:** the README's Prerequisites section (§7 item 2) contains the full install commands for every tool named above plus `ASNmap`, `Metabigor`, `subjs`, `GoLinkfinderEVO`, `waymore`, `x8`, `findomain`, `assetfinder`. This document does not defer that content elsewhere; it is written once, at build time, into the README, because it is installation detail rather than toolkit behavior — every *behavioral* default (rates, wordlists, regexes) is specified in this document and does not wait for the README.

**Migration — wrapper stubs** for the five renamed scripts, written at old locations:

```bash
#!/usr/bin/env bash
# recon.sh has been renamed to 02-subdomain-recon.sh as part of the
# toolkit's group reorganization. This stub forwards every argument
# to the new script so existing invocations keep working.
echo "[notice] recon.sh has been renamed to 02-subdomain-recon.sh — please update your scripts/aliases." >&2
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "$SCRIPT_DIR/02-subdomain-recon.sh" "$@"
```

Map: `recon.sh` → `02-subdomain-recon.sh`; `archive_recon.sh` → `04-archive-url-recon.sh`; `jsrecon.sh` → `05-har-js-endpoint-recon.sh`; `run_all.sh` → `00-pipeline-runner.sh`; `keycheck.sh` → `10-secret-key-validation.sh`.

**Testing strategy:** `reconlib.sh --selftest` plus the per-script `--selftest`s listed in §5.0.9 (00, 01, 09, 10) are the toolkit's automated tests, covering every pure function identified as safety-critical: scope matching, header parsing/redaction, CIDR math, `01`'s normalization/match rule, `09`'s normalization/dedup/split/gf-match, `00`'s keyword derivation and CSV parsing, `10`'s classification and pairing. Every other phase is validated by its script's documented smoke-test command. This is a smaller claim than "thin wrapping around external tools": the functions listed above are independently testable parsing/decision logic and are exactly where a bug would silently misclassify scope or ownership, so they get unit tests while the tool-invocation phases get smoke tests.

**Log rotation:** not built in (personal research tool, not a long-running service); `run.log` can grow across repeated `--force` reruns, especially 05's and 07's. Noted as a known limitation in the README, not fixed here.

---

## 7. README.md Outline

Eleven sections required, content written once each script exists (this outline is structure only):

1. **Overview** — §1's philosophy and its four named exceptions (E1–E4), restated for a reader with no prior context.
2. **Prerequisites** — the full install block (§6), the version-pin list (§6), every env var consumed anywhere (`SECURITYTRAILS_API_KEY`, `CENSYS_API_ID`, `CENSYS_API_SECRET`, `SHODAN_API_KEY`, `GITHUB_TOKEN`, `PSL_FILE`, `SECLISTS_DIR`), listed here explicitly and not only in `01`'s or `02`'s own section.
3. **Directory contract** — §3 in full, including the file registry (§3.2).
4. **Header/rate propagation** — §4 in full, the single source of truth; this section is never duplicated elsewhere in the README.
5. **Script reference table** — one row per script: name, group, script id, phases, `--from`/positional input, output directory, touches-target (yes/no/E1–E4), has `--dry-run` (yes/no), confirms-scope (yes/no), exit code meanings (cross-referencing §5.0.7, not restated).
6. **Outputs index** — §3.2's file registry, reproduced as the single "which script wrote this" lookup.
7. **"Start here" decision tree:** exact asset list → `02 --exact-scope`; true open wildcard → `02` with the domain; "Open Scope"/company name only → `01`, verify, feed `verified_candidates.txt` to `02`; new HAR for an existing asset → `05`; broader crawl beyond JS → `06` after `02`+`04`; policy allows brute-forcing → `07`, else skip; parameter-free endpoint list ready → `08` (after `09 --only merge`); ready to consolidate → `09`; candidate secrets found → `10` (requires `--program-policy-ack`); cloud bucket exposure, any point → `03` standalone; batch across many targets → `00`.
8. **Pipeline flow diagram** — ASCII diagram of Group A → B → C → D, **with Group E (orchestration) shown wrapping B** (00 invokes 02/04/03/07), matching §1 and §2.
9. **Per-script detailed usage** — twelve entries (`reconlib.sh` plus the eleven numbered scripts): purpose, "when NOT to use," its smoke-test command, a rough time-estimate note (e.g. "02 subs phase: \~2–5 min typical") explicitly marked as a non-rigorous expectation-setter, not a benchmark.
10. **Safety/ethics notes, consolidated** — the four named exceptions (E1–E4) and their gates, the §3 bucket filenames-only rule, the §5 09 unconfirmed-method-variant warning, the §5 10 per-type confirmation and `--program-policy-ack` requirement, the §4 header/rate conventions, and a reminder that PASS in `verify_owner` is a heuristic, not proof of ownership.
11. **Migration notes** — the old-name → new-name map (§6) and the stub-notice behavior.

---

## 8. Build Order

1. **Rename pass.** Rename the five scripts per §6's map; create the five wrapper stubs; verify each renamed script's own smoke test still passes post-rename. Implement `reconlib.sh`'s marker prefixing (`logs/<NN>.<phase>.done`, §5.0.2) and `SCRIPT_ID` plumbing now, since every later script depends on it. This establishes the directory contract (§3) that later scripts write into; no file is "moved" by this step — renamed scripts write directly to the §3 paths from their first post-rename run.
2. **Implement the renamed scripts' new feature work**, still within this step (not deferred): `02`'s `permute`/`brute`/`crawl_subs` phases, the three-round `probe` split, the exact-scope filename guard (§5.0.3), and the multi-source hard-fail rule (§5.0.7); `04`'s `--exact-scope` support and the `-o` = target-root change; `05`'s `--from`, `-t` scope fallback, and "regenerate `notes.md` only if absent" behavior; `00`'s `-o`, `--include-cloud`, `--keywords-map`, and the §4.3 forwarding table. Each gets its own smoke-test run before moving on.
3. **Build `01-company-asset-discovery.sh`**, implementing `verify_owner`'s normalization, match rule, and source algorithms exactly as specified in §5 from the first version — its output gates what can be fed into `02 --exact-scope`.
4. **Wire `00-pipeline-runner.sh`'s `--include-noisy` typed-count confirmation** (§5.0.4) now, even though `07` does not exist yet, establishing the confirmation pattern before anything depends on it.
5. **Build `03-cloud-asset-recon.sh`** using the `katana_cloud` design in §5 (no `-do`, local-response grep) — no pre-build verification gate is needed because the design is `-do`-independent by construction.
6. **Build `06`, `07`, `08`, `09`, in that order**, then **`10`**. Build `09`'s dedup/tag/split/gf-match/variant logic (§5) from its first version; build `08`'s `--from` consumption against `09 --only merge`'s output only after `09`'s `merge` phase exists (resolves the former build-order circularity: `09 --only merge` is built and smoke-tested before `08` is written).

---

## Revision log (informational)

This appendix tracks what changed, for reference only; the body above stands alone.

| Finding | Change |
| --- | --- |
| B1 | §5 02: phase order now `subs→probe_1→permute→brute→probe_2→crawl_subs→probe_3→screens→ports→nmap→summary`; each probe round has its own marker |
| B2 | §5.0.3 scope resolution rule added for every script; 08 `--input` requires `--scope-root`/`--exact-scope` |
| B3 | §4.3 rewritten as the single forwarding table, per actual child (02/04/03/07 only) |
| B4 | §5.0.1: `-o` is always the target root; 03/04/07 output locations fixed to subtrees under it |
| B5 | Unique `summaries/<NN>.summary.txt` filenames and `logs/<NN>.<phase>.done` markers for every script (§3.2, §5.0.2) |
| B6 | §5.0.3 "Unverified-candidates guard" is now the only guard; 01's old paragraph replaced to match it |
| B7 | 05 now writes `endpoints/har_requests.txt` (RF with methods/params); 09's source table (§5, 09) gives every source a tag, including `[archive]` double-count handling |
| B8 | 09 dedup key `(METHOD, normalized URL)` with tag/param union; trailing-field line format; gf match is whole-path equality; `--from` is always required |
| B9 | `09 --only merge` now produces `endpoints/endpoints_without_params.txt`; §8 step 6 fixes the build-order circularity |
| B10 | 06: `--rate` maps to `-rl`; crawl scope is an explicit `-cs` regex from `host_in_scope`, not `-fs rdn` |
| B11 | 00 gets a required positional `<scope_file>` and a `--exact` flag; 03 "never auto-derived" is scoped to 03 itself, 00's derivation stated separately |
| B12 | Single marker rule `logs/<NN>.<phase>.done` (§5.0.2), applied to every script including 03 and 06 |
| B13 | §8 step 2 explicitly schedules all renamed-script feature work and reconlib marker prefixing |
| B14 | File registry (§3.2) adds `custom_wordlist.txt`, `batch_summary.txt`, per-script summaries, 04's `all_raw.txt`/`archive_verified.txt`, `ATTACK_VECTOR_SUMMARY.txt`→renamed into per-script summary, `alive_urls.txt` format (BU) defined and consumed by 03/06/07 |
| B15 | §5.0.6 redaction rule now matches header **names**, not values |
| B16 | §1 "Named exceptions" table (E1–E4) added; 01's phase order moves `ip_recon` after `verify_owner`; ports enumerated (80/443/8080/8443) |
| M1 | §5.0.7: hard-fail = zero units succeeded; missing-tool is exit 2 at preflight, never a silent exit-0 skip |
| M2 | §5, 05 "Session model (decided)": accumulate HARs, reprocess all on rerun |
| M3 | §5.0.8: slug rule, IP/CIDR target kind handling, 04 exits 2 on IP/CIDR |
| M4 | §4.3 adds `--no-ports`/`--no-screens`/`--no-nmap`, `--exclude-path`, `-fs`, `--verify` forwarding; §5 00 "Per-target failure policy" decided |
| M5 | §5.0.4 defines scope confirmation and typed confirmation once |
| M6 | §4.2 states which phases send headers; `--no-headers` escape hatch (§5.0.6) |
| M7 | §5, 01 `verify_owner` fully specified (see C) |
| M8 | §5, 03: affix/separator permutation algorithm, per-provider probe table, `not-found` moved to `bucket_probe_all.tsv` only |
| M9 | §5, 08: `--passive` and `-t` dropped with reasoning; `--rate`→`-d`/delay mapping given |
| M10 | §5, 10: regexes, pairing window, real Google endpoint, `aws` CLI prerequisite, `--program-policy-ack` added |
| M11 | §5.0.3: `-x` token semantics fully defined (exact-string vs glob) |
| M12 | §5, 02: `--fast` rates in §4.1; exact-scope mode behavior; CeWL/dnsx invocations given |
| M13 | §5, 07: FUZZ placement, wordlists, `-fc` dropped, `--exclude-path` glob semantics |
| M14 | §5, 05: `-t` scope fallback rule; `.js.src`/`.js` defined; HAR chmod 600 note |
| M15 | §5, 06: archive URLs are merged, never fetched (decided) |
| C (self-claims) | §0 preface replaces "fully self-contained/no open questions" with a scoped, true guarantee statement |
| C (gotator gate) | §5, 02: SecLists top-5000 is the unconditional default, no verification gate |
| C (katana -do gate) | §5, 03 `katana_cloud`: design never passes `-do`; gate deleted |
| C (verify\_owner) | §5, 01: normalization order, iterative suffix strip, independence note, ASN file formats, PSL-based root extraction, `-servername` handling all specified |
| C (09) | see B7–B9 |
| C (02 brute) | §5, 02: CeWL+SecLists merge mechanics, `wordlists/` location in §3.2 |
| C (00 keywords) | §5, 00: `public_suffix_root`-based derivation, CSV quoting rule |
| D1–D10 | §7 item 6 says "twelve entries"; item 8 includes Group E; decision tree (item 7) covers 04/08/09/00; §6 testing strategy lists CIDR math; §4 rates for 07/08 corrected; tool-set lists reconciled in §5, 02 `subs`; gau's role stated as hostname harvest only; `har/` copy phrasing fixed in §3.2; `02` diff mechanism specified (`comm` against newest history snapshot); `alive_urls.txt`/`index.json`/`raw.txt`→`all_raw.txt`/`history/` all in §3.2; 07 dry-run needs no `--confirm-noisy`; 00's scope file name no longer collides (positional `<scope_file>`, distinct from per-target `scope_exact.txt`) |
| E1 | §5.0 created; cross-cutting rules each have one home with cross-references |
| E2 | §4 is now the single source of truth for rates/forwarding; §5 per-script tables only state script-specific flags |
| E3 | §2 behavior (probe rounds, tool lists, reuse rules) restated in §5 with "(per §2)" implied by cross-referencing the methodology table |
| E4 | §6 §8 state renamed scripts get full feature-build steps, not just a rename |
| E5 | Guard rules (02/01) unified in §5.0.3 instead of being patched into table cells |
| E6 | §6 testing-strategy claim narrowed to what is actually true (listed pure functions get unit tests) |
| E7 | §1 "Named exceptions" table names every absolute's exception in one place |
