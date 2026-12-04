# Script 01: `01-company-asset-discovery.sh`

**Purpose:** you give it a company name. It finds candidate root domains, ASNs and IP ranges, then guesses which ones really belong to the company. Its output is a list of verified candidates that you review by hand and then feed to script `02`.

> **PASS is a heuristic, not proof.** Always review manually before using anything as scope.

---

## 1. Flow, step by step

```
-k "Company"
   │
   ▼
[asn] ──► [free_sources] ──► [paid_sources] ──► [consolidate] ──► [verify_owner] ──► [ip_recon] ──► [summary]
 ASNs &     crt.sh +          SecurityTrails,     merge + reduce     WHOIS / TLS /      probe only       summary.txt
 CIDRs      manual dorks      Shodan, Censys,     to root domains    ASN checks         VERIFIED
                              GitHub                                                     ranges
```

| # | Phase | What it does | Output file |
|---|---|---|---|
| 1 | **asn** | Runs `amass intel -org`, `asnmap -org`, and `metabigor net --org` (only if the first two are missing) to find ASNs and CIDR ranges owned by the company | `asn_list.txt`, `network_ranges.txt` |
| 2 | **free_sources** | Queries crt.sh for the company name (3 retries with backoff). Also *prints* Google dorks and a reverse-WHOIS suggestion for you to run manually | `free_source_domains.txt` |
| 3 | **paid_sources** | Queries SecurityTrails, Shodan, Censys and GitHub, each skipped if its key is unset | `paid_source_domains.txt` |
| 4 | **consolidate** | Merges both lists plus `--from-file`, then reduces every hostname to its registrable root (e.g. `a.b.example.co.uk` → `example.co.uk`) | `candidate_root_domains.txt` |
| 5 | **verify_owner** | Runs 3 checks per candidate (below) | `verified_candidates.txt`, `unverified_candidates.txt`, `verification_report.tsv`, `verified_ranges.txt` |
| 6 | **ip_recon** | Probes IPs in the *verified* ranges only, after you type the IP count to confirm | `live_ips.txt`, `ip_http_metadata.json`, `ip_dns_metadata.json`, `domains_from_ips.txt` |
| 7 | **summary** | Writes the counts of everything | `summary.txt` |

### How verify_owner decides
For each candidate domain it runs three checks:
1. **whois:** the Registrant/Admin organization matches the company (privacy-protected values are ignored).
2. **tls:** the certificate's `O=` field matches (tries `domain`, then `www.domain`, on port 443).
3. **asn:** the domain's A record falls inside one of the company's CIDR ranges whose ASN org matches.

Verdicts:
- **2 or 3 hits → PASS**, written to `verified_candidates.txt`
- **1 hit → PARTIAL**, written to `unverified_candidates.txt`
- **0 hits → FAIL**, written to `unverified_candidates.txt`

### How "matches the company" works
- Names are lowercased, punctuation is removed, and trailing suffixes (`inc ltd llc corp holdings us usa group co ...`) are stripped.
- Two names match if they share a whole word of **4 or more letters** that isn't generic (`global`, `services`, `bank`, `technologies`, etc.).
- So "Example Corp" matches "Example Corp Holdings" but not "Global Services Ltd".

### ip_recon details (the only phase that touches IPs)
1. Counts the IPs in `verified_ranges.txt`.
2. If the count is above `--ip-max` (default 4096), it **hard-fails** (exit 1).
3. You must type the exact IP count to confirm.
4. It runs `nmap -sn` (ping sweep), then `naabu` on ports 80, 443, 8080 and 8443, then `httpx -tls-grab`, then `dnsx`.
5. Hostnames found are reduced to roots and appended to `unverified_candidates.txt` as `FROM_IP`. They are **never** auto-verified.

---

## 2. Quick usage

```bash
./01-company-asset-discovery.sh -k "Example Corp"
```

`-k` is the only required option. Quote company names that contain spaces.

---

## 3. Every option, with examples

| Option | Meaning | Example |
|---|---|---|
| `-k "<name>"` | **Required.** Company name | `./01-company-asset-discovery.sh -k "Example Corp"` |
| `-o <dir>` | Output directory (default `./company-discovery-<slug>`) | `./01-company-asset-discovery.sh -k "Example Corp" -o ./out/example` |
| `--from-file <file>` | Add your own domains (one per line) to the candidate pool. They still go through verify_owner | `./01-company-asset-discovery.sh -k "Example Corp" --from-file manual_domains.txt` |
| `--rate <N>` | Requests per second to third parties and between verified domains (default 2) | `./01-company-asset-discovery.sh -k "Example Corp" --rate 1` |
| `--ip-rate <N>` | Packet/request rate in ip_recon (default 50) | `./01-company-asset-discovery.sh -k "Example Corp" --ip-rate 20` |
| `--ip-max <N>` | Refuse ip_recon if verified ranges hold more than N IPs (default 4096) | `./01-company-asset-discovery.sh -k "Example Corp" --ip-max 1024` |
| `--confirm-count <N>` | Pre-supply the typed IP count for non-interactive runs (must equal the real count) | `./01-company-asset-discovery.sh -k "Example Corp" --confirm-count 512` |
| `-H "Name: value"` | Custom header, repeatable (ip_recon httpx only) | `... -H "X-Research: me" -H "X-Foo: bar"` |
| `-H1 <user>` | Adds `X-HackerOne-Research: <user>` | `... -H1 myh1name` |
| `-HBB <user>` | Adds `X-Bug-Bounty: <user>` | `... -HBB mybugcrowdname` |
| `--no-headers` | Suppress all headers | `... --no-headers` |
| `--force` | Ignore resume markers and re-run all phases | `... --force` |
| `--only <phase>` | Run a single phase | `... --only verify_owner` |
| `--dry-run` | Print the plan, with zero network calls | `./01-company-asset-discovery.sh -k "Example Corp" --dry-run` |
| `-q` | Quiet console output (the log file still gets everything) | `... -q` |
| `-h` / `--help` | Show help | `./01-company-asset-discovery.sh -h` |
| `--selftest` | Run internal logic tests (no `-k` needed) | `./01-company-asset-discovery.sh --selftest` |

`--only` accepts: `asn`, `free_sources`, `paid_sources`, `consolidate`, `verify_owner`, `ip_recon`, `summary`.

---

## 4. Environment variables (paid sources)

```bash
export SECURITYTRAILS_API_KEY="..."
export SHODAN_API_KEY="..."
export CENSYS_API_ID="..."
export CENSYS_API_SECRET="..."
export GITHUB_TOKEN="..."
export PSL_FILE=/usr/share/publicsuffix/public_suffix_list.dat   # optional
```

Any source whose variable is unset is skipped with a warning. Nothing breaks.

---

## 5. Copy-paste workflows

**A. Safe first look (no network):**
```bash
./01-company-asset-discovery.sh -k "Example Corp" --dry-run
```

**B. Full run, non-interactive, with a header:**
```bash
./01-company-asset-discovery.sh -k "Example Corp" -H1 myuser --confirm-count 256 -q
```
You need to know the IP count in advance. The simpler path is to run it interactively and type the number when prompted.

**C. Passive only (skip IP probing):** run everything up to verification.
```bash
for p in asn free_sources paid_sources consolidate verify_owner summary; do
  ./01-company-asset-discovery.sh -k "Example Corp" --only $p
done
```

**D. Add domains you found by Google dorks, then re-verify:**
```bash
./01-company-asset-discovery.sh -k "Example Corp" --from-file my_domains.txt --only consolidate
./01-company-asset-discovery.sh -k "Example Corp" --only verify_owner
```
Use `--only` with the same `-k` (or the same `-o`) so it finds the earlier files.

**E. Re-run only IP probing with a smaller rate:**
```bash
./01-company-asset-discovery.sh -k "Example Corp" --only ip_recon --ip-rate 10 --force
```

**F. After the run, hand the result to script 02:**
```bash
cat company-discovery-example-corp/verified_candidates.txt   # review by hand first!
./02-subdomain-recon.sh --exact-scope company-discovery-example-corp/verified_candidates.txt
```

---

## 6. Output folder layout

```
company-discovery-example-corp/
├── asn_list.txt              AS<n> <tab> org
├── network_ranges.txt        cidr <tab> AS<n>
├── free_source_domains.txt
├── paid_source_domains.txt
├── candidate_root_domains.txt
├── verification_report.tsv   domain / whois / tls / asn / verdict / evidence
├── verified_candidates.txt   PASS domains
├── unverified_candidates.txt PARTIAL / FAIL / FROM_IP
├── verified_ranges.txt
├── live_ips.txt, ip_http_metadata.json, ip_dns_metadata.json, domains_from_ips.txt
├── summary.txt
└── logs/01.run.log, logs/01.<phase>.done
```

Start with `verification_report.tsv`. The `evidence` column shows which checks passed.

---

## 7. Things to know

- **Exit codes:** `0` = ok, `1` = ip_recon refused because the IP count exceeded `--ip-max`, `2` = aborted early (bad args, or confirmation missing or wrong).
- **Resume:** each finished phase writes `logs/01.<phase>.done`. Re-running skips finished phases unless you use `--force` or `--only`.
- **crt.sh failure:** if it fails, free_sources is *not* marked done. Zero results there does not mean zero domains exist, so re-run later.
- **`--only` and summary:** `summary` always runs at the end, even with `--only`.
- **Non-interactive ip_recon:** without a terminal and without `--confirm-count`, the script exits with code 2.
- **Likely bug in asn handling:** `asnmap` rows get a placeholder `AS0` with no org. They are dropped from `asn_list.txt` and can never become `verified_ranges`. If the company's ranges came only from `asnmap` (no `amass`), ip_recon will skip with "no verified ranges". Having `amass` installed avoids this.
- **Tools needed:** `curl jq whois openssl dnsx` for verification, `amass` and/or `asnmap` for ASNs, and `nmap naabu httpx` for ip_recon. Missing tools just cause that step to be skipped with a warning.
- **Authorization:** WHOIS/DNS/TLS lookups on candidates (E1) and probes of ranges (E2) are the script's only direct contact. Only run it on companies whose program you've joined.

I can also put this into a one-page cheat sheet file (Markdown or PDF) if you'd like.


If you aren't sure you want to probe IPs, skip it. Phases 1 to 5 and the summary give you the domain candidates without sending any packets to IP ranges:

bash
for p in asn free_sources paid_sources consolidate verify_owner summary; do
  ./01-company-asset-discovery.sh -k "Example Corp" --only $p
done


./01-company-asset-discovery.sh -k "Wikimedia Foundation" --only verify_owner -o ./wikimedia-test
cat wikimedia-test/verification_report.tsv


3. Run only ip_recon:

bash
./01-company-asset-discovery.sh -k "Lab Test" --only ip_recon --ip-rate 20 -o ./lab-test


API key কোথায় রাখবেন

Script কোনো ফাইল থেকে key পড়ে না। সে শুধু environment variable দেখে (SHODAN_API_KEY ইত্যাদি)। তাই terminal-এ variable সেট করা থাকতে হবে।

সবচেয়ে নিরাপদ উপায়: আলাদা ফাইল
bash
mkdir -p ~/.config/recon
nano ~/.config/recon/keys.env

ভেতরে লিখুন (শুধু যেগুলোর key আছে):

bash
export SECURITYTRAILS_API_KEY="আপনার_key"
export SHODAN_API_KEY="আপনার_key"
export CENSYS_API_ID="আপনার_id"
export CENSYS_API_SECRET="আপনার_secret"
export GITHUB_TOKEN="আপনার_token"

তারপর ফাইলটা শুধু আপনি পড়তে পারবেন এমন করুন:

bash
chmod 600 ~/.config/recon/keys.env

প্রতিবার script চালানোর আগে terminal-এ লোড করুন:

bash
source ~/.config/recon/keys.env