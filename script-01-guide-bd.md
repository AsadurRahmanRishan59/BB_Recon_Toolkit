# `01-company-asset-discovery.sh` — Bangla Guidebook

**Version:** v1.2.0 · **Group:** A (entry point) · **Script id:** `01` · **Toolkit:** Bug Bounty Recon Toolkit (`reconlib.sh` v2.0.0)

> ⚠️ **শুধু authorized bug bounty testing-এর জন্য।** যে program-এ join করেছেন, তার scope মেনে চালান। অনুমতি ছাড়া scanning বেআইনি।

## এই গাইড কীভাবে পড়বেন

এটা একজন teammate-কে বোঝানোর ভঙ্গিতে লেখা: Bangla-য় ব্যাখ্যা, English-এ flag/file/phase/tool-এর নাম। প্রতিটা দাবির পাশে লেখা আছে কোন function বা flag সেটা implement করে — কোডে গিয়ে মিলিয়ে নিন।

| চিহ্ন | মানে |
| --- | --- |
| ✅ | করণীয় / কোড ও test অনুযায়ী প্রত্যাশিত |
| ⚠️ | সতর্কতা / সীমা / live data-নির্ভর |
| ❌ | করবেন না / script-এ নেই / spec-এর সাথে মেলে না |
| ℹ️ | অতিরিক্ত তথ্য |

**যাচাইয়ের অবস্থা (সৎ হিসাব):**

- ✅ কোড পড়ে লেখা: `01-company-asset-discovery.sh` v1.2.0, `reconlib.sh`, `README.md`। কোনো flag/phase/output বানানো হয়নি।
- ✅ Test: `--selftest` + ৩৪টা offline mock-harness check পাস করেছে।
- ⚠️ **Live-এ test হয়নি:** Team Cymru/RDAP/RIPEstat response, `amass` alias-search, Netlas/IntelX/Chaos/VT/Censys API format, crt.sh `O=` query।
- ⚠️ `02`, `03`, `04` script আমি দেখিনি — [§৯](#sec-9)-এর downstream অংশ শুধু README ও `01`-এর output format থেকে।
- ℹ️ নমুনা output: **REAL** চিহ্নিতগুলো আপনার আসল (v1.1.0) run থেকে; বাকি সব mock harness-এর BD scenario — structure ঠিক, মান illustrative।
- ℹ️ Anchor: প্রতিটা heading-এর আগে English-fallback `<a id="sec-..."></a>` আছে (Bangla slug-এর উপর নির্ভর করা হয়নি)। GitHub, VS Code preview, Obsidian-এ কাজ করে।

## সূচিপত্র

1. [Script 1 কী এবং কেন](#sec-1)
   - [এক লাইনে](#sec-1-1)
   - [কখন চালাবেন, কখন চালাবেন না](#sec-1-2)
   - [Script 1 যা করে / যা করে না](#sec-1-3)
2. [Design Philosophy](#sec-2)
   - [Scope-first — কেন প্রতিটা request scope-checked](#sec-2-1)
   - [E1/E2 gates — কোন phase-এ কী gate, কেন](#sec-2-2)
   - [2-of-3 heuristic — কেন ৩-এর মধ্যে ২](#sec-2-3)
   - [AND rule for matching — কেন সব non-generic token লাগে](#sec-2-4)
   - [Country as evidence-subtraction, not gate — কেন fail-open on missing data](#sec-2-5)
   - [Seed as human assertion, not verdict — কেন seed-derived root unverified থাকে](#sec-2-6)
   - [No auto-escalation — কেন কোনো candidate auto scope-এ promote হয় না](#sec-2-7)
   - [seed_ranges.tsv auto-promotion — একমাত্র exception, এবং কেন এটা safe](#sec-2-8)
   - [Rate limiting — rate_sleep কোথায় কোথায়, কেন centralized](#sec-2-9)
   - [--skip-ip-recon — কেন E2 scope safety-র জন্য এটা দরকার](#sec-2-10)
3. [Pipeline Overview](#sec-3)
   - [৯টা phase — flow diagram](#sec-3-1)
   - [কোন phase কী নেয়, কী দেয়](#sec-3-2)
   - [কোথায় network call হয়, কোথায় হয় না](#sec-3-3)
   - [Resume marker, `--only`, exit code](#sec-3-4)
4. [প্রতি Phase-এর বিস্তারিত](#sec-4)
   - [`asn`](#sec-4-1)
   - [`free_sources`](#sec-4-2)
   - [`paid_sources`](#sec-4-3)
   - [`seed_pivot`](#sec-4-4)
   - [`consolidate`](#sec-4-5)
   - [`verify_owner`](#sec-4-6)
   - [`ip_recon`](#sec-4-7)
   - [`dns_enrich`](#sec-4-8)
   - [`summary`](#sec-4-9)
5. [সব Flags — Complete Reference](#sec-5)
   - [Required](#sec-5-1)
   - [Matching / Identity](#sec-5-2)
   - [Output control](#sec-5-3)
   - [Verification tuning](#sec-5-4)
   - [ip_recon tuning](#sec-5-5)
   - [Headers](#sec-5-6)
   - [Control](#sec-5-7)
   - [Flag নিয়ে আরও সাধারণ ভুল](#sec-5-8)
6. [Environment Variables](#sec-6)
   - [তালিকা](#sec-6-1)
   - [কীভাবে সেট করবেন](#sec-6-2)
7. [Output Files — Complete Registry](#sec-7)
   - [Registry table](#sec-7-1)
   - [নমুনা — Core files (যেগুলো আগে দেখানো হয়নি)](#sec-7-2)
   - [নমুনা — v1.2.0 additions (যেগুলো আগে দেখানো হয়নি)](#sec-7-3)
8. [Common Usage Recipes](#sec-8)
   - [Minimum safe run — শুধু `--dry-run`](#sec-8-1)
   - [Open scope, no known domain — শুধু `-k` + `--alias`](#sec-8-2)
   - [Name collision case — `-k "United Group" --alias "United Enterprises" --country BD`](#sec-8-3)
   - [Known seed domain — `--seed united.com.bd --rir-verify`](#sec-8-4)
   - [Cloud footprint discovery — `--enrich-dns`](#sec-8-5)
   - [Manual verified ranges — `--verified-ranges-file`](#sec-8-6)
   - [Phase-by-phase resume — `--only <phase> --force`](#sec-8-7)
   - [Full production run — সব flag একসাথে, `--skip-ip-recon` দিয়ে শুরু](#sec-8-8)
   - [Scope-restricted environment — E2 disabled (এবং E1 পুরোপুরি বাদ দিতে চাইলে)](#sec-8-9)
9. [Consumer Workflows — Downstream Integration](#sec-9)
   - [01 → 02 (subdomain recon)](#sec-9-1)
   - [01 → 03 (cloud asset recon)](#sec-9-2)
   - [01 → 04 (archive URL)](#sec-9-3)
   - [01 → manual (human review)](#sec-9-4)
   - [01 → ip_recon (01-এর ভেতরেই)](#sec-9-5)
10. [Real-World Example — United Group BD](#sec-10)
   - [Setup](#sec-10-1)
   - [Run](#sec-10-2)
   - [Phase-by-phase walkthrough](#sec-10-3)
   - [Expected outputs — এবং আপনার spec-এর সাথে পার্থক্য](#sec-10-4)
   - [কেন এমন হলো — যুক্তি](#sec-10-5)
11. [Troubleshooting](#sec-11)
12. [Best Practices](#sec-12)
13. [Cheat Sheet](#sec-13)
   - [Minimum command](#sec-13-1)
   - [Common flag combos](#sec-13-2)
   - [Run-এর পর কোন file দেখবেন](#sec-13-3)
   - [Decision tree](#sec-13-4)

---

<a id="sec-1"></a>
## ১. Script 1 কী এবং কেন

<a id="sec-1-1"></a>
### ১.১ এক লাইনে

`01-company-asset-discovery.sh` (v1.2.0) হলো toolkit-এর **Group A** entry-point script: program যখন শুধু একটা **company name** দেয় (কোনো domain list, কোনো wildcard নেই), তখন এই script সেই নাম থেকে **candidate root domain, ASN, IP range** খুঁজে বের করে এবং একটা **heuristic** দিয়ে বোঝার চেষ্টা করে কোনগুলো সম্ভবত ওই company-র। Output হলো *proposal* — মানুষ হাতে verify করে তারপর `02` ইত্যাদি downstream script-এ দেয়।

> ⚠️ **PASS is a heuristic, not proof of ownership.** script নিজেই প্রতিবার run-এর শেষে এই কথাটা print করে। `verified_candidates.txt` মানে "সম্ভবত", "নিশ্চিত" না।

<a id="sec-1-2"></a>
### ১.২ কখন চালাবেন, কখন চালাবেন না

| Situation | 01 চালাবেন? | কী করবেন |
| --- | --- | --- |
| Program exact asset list দিয়েছে | ❌ না | `02 --exact-scope <file>` (README-র decision tree) |
| True open wildcard (`*.example.com`) | ❌ না | `02 example.com` |
| শুধু company name, "Open Scope" | ✅ হ্যাঁ | `01 -k "Company"`, তারপর হাতে verify, তারপর `02 --exact-scope` |
| Company name-এ কোনো distinctive শব্দ নেই (যেমন `United Group`) | ✅ হ্যাঁ, কিন্তু **`--alias` ছাড়া না** | `--alias "United Enterprises"` — না দিলে `verify_owner` E1 probe skip করে |
| একই নামের একাধিক company (AU/BD collision) | ✅ হ্যাঁ | `--country BD` + `--alias` |
| একটা confirmed domain হাতে আছে | ✅ হ্যাঁ | `--seed <domain>` (সবচেয়ে শক্তিশালী anchor) |
| Program scope-এ IP range probe করা allowed কিনা জানেন না | ✅ হ্যাঁ | সবসময় `--skip-ip-recon` দিয়ে |
| Program company-র নাম দেয়নি, শুধু একটা domain দিয়েছে | ⚠️ সাধারণত দরকার নেই | `02`/`04` সরাসরি, দরকারে `01 --seed` |

<a id="sec-1-3"></a>
### ১.৩ Script 1 যা করে / যা করে না

**যা করে (code-এ আছে):**

- Company name (এবং প্রতিটা `--alias`/`--legal-name`) দিয়ে `amass`/`asnmap`/`metabigor` চালিয়ে ASN ও CIDR collect করে (`phase_asn`)।
- `crt.sh` identity search আর (key থাকলে) SecurityTrails, Shodan, Censys, GitHub, Netlas থেকে candidate name collect করে।
- `--seed` দিলে seed domain-এর নিজের DNS (A, SPF `ip4:`, নিজের MX/NS) থেকে IP বের করে **Team Cymru** দিয়ে ASN map করে।
- `--rir-verify` দিলে RDAP + RIPEstat দিয়ে ASN-এর holder/country/prefix আনে, আর seed-এর IP-র registry block "registrant match" হলে `seed_ranges.tsv`-এ তোলে।
- Candidate root প্রতিটাকে WHOIS, TLS cert আর ASN — এই তিনটা leg দিয়ে মেপে PASS / PARTIAL / FAIL দেয়।
- (E2, শুধু verified range-এ, typed confirmation সহ) ping/port/HTTP/DNS probe করে।
- Downstream-এর জন্য `keywords.txt`, `third_party_hosted.txt`, `candidate_fqdns.tsv`, `pivots.md` ইত্যাদি বানায়।

**যা করে না (সত্যি সত্যি নেই):**

- ❌ **Scope confirm করে না** — README-র table-এ `01`-এর "confirms scope" = `no`। কারণ এটা scope খোঁজার script, scope জানার পর না।
- ❌ কোনো candidate-কে auto scope-এ তোলে না। `verified_candidates.txt`-ও scope না।
- ❌ Vulnerability scan করে না, directory brute-force করে না, subdomain enumeration করে না (সেটা `02`)।
- ❌ IPv6 range probe করে না (`ip_recon` শুধু IPv4; IPv6 ignore + warning)।
- ❌ `--yes` flag নেই। (`reconlib.sh`-এর `confirm_typed` কোনো অবস্থাতেই `--yes` দিয়ে skip হয় না, আর `01`-এর `parse_args`-এ `--yes` define-ই করা নেই।)
- ❌ `~/.config/recon/api_keys.env` **নিজে পড়ে না** — script-এ বা `reconlib.sh`-এ এই path নেই। key গুলো আপনার shell-এ `export` করা থাকতে হবে ([৬.২](#sec-6-2))। শুধু `~/.config/recon/headers.conf` পড়ে (`build_headers`)।
- ❌ Cloud provider-এর IP-range file (AWS `ip-ranges.json` ইত্যাদি) download করে না। শুধু একটা ছোট **ASN table** (`asn_provider`) আছে: AWS, Azure, GCP, Oracle, Alibaba, Tencent, Cloudflare, Fastly, Akamai, DigitalOcean, Linode, Vultr, OVH, Hetzner।
- ❌ কোনো tool missing হলে abort করে না — `have` check করে ওই অংশ skip করে (warning দেয়)। `reconlib.sh`-এর `need_tools` preflight `01` ব্যবহার করে না।

---

<a id="sec-2"></a>
## ২. Design Philosophy

এই section-এর প্রতিটা সিদ্ধান্তের পাশে লেখা আছে কোন function/flag সেটা implement করে — যাতে আপনি code-এ গিয়ে মিলিয়ে নিতে পারেন।

<a id="sec-2-1"></a>
### ২.১ Scope-first — কেন প্রতিটা request scope-checked

পুরো toolkit-এর নিয়ম: target-এর (বা target হতে পারে এমন) কোনো host-এ request যাওয়ার আগে `host_in_scope` check। `reconlib.sh`-এর `fetch_url` তাই default-এ host scope-check করে, শুধু `--third-party` দিলে করে না (আর তখন research header-ও attach হয় না)।

`01` এখানে বিশেষ কেস: এটা এমন স্তরে কাজ করে যেখানে **scope এখনো জানা নেই** (company name থেকে শুরু)। তাই `01`-এ `host_in_scope` নেই; তার বদলে আছে চারটা named exception-এর দুটো — **E1** আর **E2** — প্রতিটা আলাদা gate সহ। `01`-এর সব `fetch_url` call (`rir_enrich_step`-এ RDAP/RIPEstat, `seed_range_for_ip`-এ RDAP) `--third-party` দিয়ে — মানে target-এর কাছে যায় না এবং header পায় না।

<a id="sec-2-2"></a>
### ২.২ E1/E2 gates — কোন phase-এ কী gate, কেন

| Gate | কোন phase | কী ঘটে | Gate কী |
| --- | --- | --- | --- |
| **E1** | `verify_owner`, `seed_pivot`, `dns_enrich` | candidate/seed domain-এ WHOIS + DNS + TLS:443 handshake (cert read only) | read-only; `dns_enrich` opt-in (`--enrich-dns`) এবং `--enrich-max`-এর বেশি হলে typed confirm |
| **E2** | `ip_recon` | verified range-এর IP-তে ping, 4-port scan, HTTP GET, DNS | **typed IP-count confirmation** + `--ip-max` hard limit |

E3 (`03 bucket_perm`) আর E4 (`10`) অন্য script-এর, `01`-এ নেই।

**কেন এই ভাগ:** E1 শুধু "এই domain-টা কার?" প্রশ্নের উত্তর খোঁজে — cert পড়ে, registry-তে WHOIS করে, DNS resolve করে; কোনো HTTP request যায় না। E2 হলো আসল active probing (IP range-এ scan), তাই সেখানে আপনাকে নিজের হাতে IP সংখ্যাটা type করতে হয়। এটা ইচ্ছাকৃতভাবে "অটো চলে যাবে না" ধরনের speed bump।

<a id="sec-2-3"></a>
### ২.৩ 2-of-3 heuristic — কেন ৩-এর মধ্যে ২

`phase_verify_owner` প্রতিটা candidate root-এ তিনটা leg চালায়:

```text
n = 0
vo_asn   → candidate-এর A record কোনো "company range"-এ পড়ে?  (yes → n++)
vo_whois → WHOIS Registrant/Admin Organization match করে?     (yes → n++)
vo_tls   → TLS cert-এর O= match করে? (শুধু দরকার হলে)         (yes → n++)

n ≥ 2 → PASS      n == 1 → PARTIAL      n == 0 → FAIL
```

**কেন ২:** একটা signal দিয়ে homonym (একই নামের অন্য company) ধরা যায় না। দুটো আলাদা channel (DNS/ASN, registry WHOIS, certificate) একমত হলে false positive কমে।

**কেন তবুও PASS মানে proof না — code অনুযায়ী সৎ কথা:**

- `vo_whois` আর `vo_tls` দুটোই একই `org_matches_company` function ব্যবহার করে (নাম মেলানো)। তাই এরা সম্পূর্ণ independent না।
- `vo_asn`-এর প্রথম path (`network_ranges.txt`) আসে name-search করা ASN থেকে, তারপর আবার ওই ASN-এর org নাম `org_matches_company` দিয়ে মেলানো হয় — আংশিক circular। দ্বিতীয় path (`seed_ranges.tsv`) আলাদা, কারণ সেটা seed-এর নিজের IP থেকে এসেছে।
- WHOIS-এ GDPR redaction, `.bd`-র মতো ccTLD-র format, আর DV certificate (`O=` থাকে না) — এই তিন কারণে real target-এ দুটো leg প্রায়ই খালি থাকে। এটা আপনার আসল run-এও দেখা গেছে (`united.com.bd`-এর `whois_org` = `-`, `tls_org` = `-`)।

**TLS leg-এর cost optimization:** `t=skip` হয় (ক) batched resolve বলছে domain resolve হয়নি, অথবা (খ) `n + 1 < 2` অর্থাৎ TLS দিয়েও আর 2-of-3 পৌঁছানো যাবে না। এতে verdict বদলায় না, শুধু অকারণ handshake কমে।

<a id="sec-2-4"></a>
### ২.৪ AND rule for matching — কেন সব non-generic token লাগে

v1.1.0 পর্যন্ত নিয়ম ছিল "যেকোনো একটা shared token", যাতে `Acme Widgets` ↔ `Acme Bank` match করে যেত। v1.2.0-এ `name_matches` **AND** rule:

```text
required_tokens(name)  = norm_tokens(name) থেকে GENERIC_SET বাদ দিয়ে যা থাকে (যেকোনো length)
distinctive_tokens(name) = required_tokens-এর মধ্যে length ≥ 4
name_matches = distinctive_tokens খালি না  AND  প্রতিটা required token org-এ আছে
```

- `norm_tokens` শেষ থেকে `SUFFIX_SET` (`inc ltd llc corp corporation co us usa group holdings`) কেটে ফেলে। তাই `United Group` → `united`; আর `united` হলো `GENERIC_SET`-এর সদস্য → distinctive token শূন্য → **নামটা unmatchable**।
- `org_matches_company` `-k` আর **প্রতিটা** `--alias`/`--legal-name`-এর বিপরীতে চেক করে; যেকোনো একটা নাম AND rule পূরণ করলেই match (নামগুলোর মধ্যে OR)।
- `names_are_matchable` সব নামে distinctive token খোঁজে; না পেলে `verify_owner` E1 probe skip করে (কারণ কিছুই PASS করতে পারত না — ব্যর্থ probe করে লাভ নেই)।
- `selftest`-এ locked উদাহরণ: `United Enterprises & CO Ltd.` ← alias `United Enterprises` **match**; `United Group Limited` **no match**; `Acme Bank` ← `Acme Widgets` **no match**; `Royal Caribbean Cruises` ← `Royal Dutch Shell` **no match**।

<a id="sec-2-5"></a>
### ২.৫ Country as evidence-subtraction, not gate — কেন fail-open on missing data

`country_conflict <cc>` শুধু তখনই `true` যখন (১) `--country` দেওয়া আছে, (২) `<cc>` একটা পরিচিত ২-অক্ষরের code, এবং (৩) সেটা `--country`-র থেকে আলাদা। খালি, অজানা বা `Bangladesh`-এর মতো ২-অক্ষর না এমন value **conflict ধরা হয় না**।

এটা কোথায় apply হয়: `vo_whois` (`Registrant Country`), `vo_tls` (cert `C=`), `verified_ranges` তৈরির সময় (`asn_enriched.tsv`-র cc), আর `rir_enrich_step`-এর `reason` column।

**কেন gate না, subtraction:** বেশিরভাগ WHOIS-এ country redacted থাকে। যদি "country না পেলে reject" করা হতো, তাহলে real company-র সব domain বাদ পড়ত। তাই নিয়মটা: *জানা mismatch থাকলে evidence গোনা হয় না; না জানলে কিছু বদলায় না*।

**একটাই ব্যতিক্রম:** `seed_range_for_ip` (range auto-promotion) — সেখানে `--country` দেওয়া থাকলে RDAP-র country **অবশ্যই equal** হতে হবে (unknown হলেও promote হয় না)। কারণ সেটা ip_recon-এর target বানায়, তাই কড়াকড়ি বেশি ([২.৮](#sec-2-8))।

<a id="sec-2-6"></a>
### ২.৬ Seed as human assertion, not verdict — কেন seed-derived root unverified থাকে

`--seed` মানে "আমি (মানুষ) বলছি এই domain-টা company-র"। Script এটাকে **anchor** হিসেবে ব্যবহার করে (fingerprint, IP pivot) কিন্তু seed নিজেও `verify_owner`-এ অন্য candidate-এর মতোই মাপা হয়। আপনার real run-এ তাই দেখা গেছে:

```text
united.com.bd   no   skip   no   FAIL   seed;
```

`seed;` শুধু evidence tag; verdict বদলায়নি। `verify_order` seed-কে আগে verify করে (+5 score), এই পর্যন্তই।

Seed থেকে যা derive হয় (SAN, whois-email domain, SPF `include:` root) সেগুলো `seed_related_roots.txt`-এ যায় এবং `consolidate`-এ source `seed-pivot` হিসেবে pool-এ ঢোকে — তারপর অন্য সবার মতো heuristic পার হতে হয়। ns/mx provider root (`sambd.net`-এর মতো) pool-এ **ঢোকেই না**, যায় `seed_providers.txt`-এ — কারণ আপনার DNS hosting provider আপনার company না।

`seed_fingerprints.json`-এর `suggested_aliases` (cert `O` আর WHOIS org) শুধু print হয়, **কখনো auto-apply হয় না**।

<a id="sec-2-7"></a>
### ২.৭ No auto-escalation — কেন কোনো candidate auto scope-এ promote হয় না

README-র নিয়ম: "Scripts propose; humans confirm." Code-এ এর প্রমাণ:

| জায়গা | কী হয় |
| --- | --- |
| `verify_owner` PASS | শুধু `verified_candidates.txt`-এ লেখা হয়; scope file বানায় না |
| `ip_recon`-এ পাওয়া নতুন root | `unverified_candidates.txt`-এ `<root>\tFROM_IP` হিসেবে — কখনো verify হয় না |
| `asn_prefixes.tsv` | আলাদা file; `network_ranges.txt`-এ **merge হয় না** |
| `third_party_hosted.txt` | শুধু `03`-এর lead |
| `seed_corroboration.tsv` | শুধু tag; verdict বদলায় না |
| `suggested_aliases` | print only |
| `seed_ranges.tsv` | একমাত্র auto-promotion — [২.৮](#sec-2-8) |

<a id="sec-2-8"></a>
### ২.৮ seed_ranges.tsv auto-promotion — একমাত্র exception, এবং কেন এটা safe

`seed_range_for_ip <ip> <asn>` (শুধু `--rir-verify` থাকলে চলে) একটা IP-র চারপাশের RDAP registry block `seed_ranges.tsv`-এ তোলে — এবং সেখান থেকে `verified_ranges.txt`-এ। শর্ত **সবগুলো** পূরণ হতে হবে:

1. **IP-টা seed-এর নিজের infrastructure থেকে এসেছে**: seed-এর A record, তার SPF `ip4:`, বা তার নিজের root-এর অধীন MX/NS host-এর A।
2. **Team Cymru** বলছে IP-র ASN একটা `asn_provider` table-এর cloud/CDN/hosting ASN না (Linode, AWS ইত্যাদি বাদ)।
3. RDAP `rdap.org/ip/<ip>` response-এর **registrant** entity-র `fn` (`roles` এ `registrant`) `org_matches_company "$holder"` পাস করে — অর্থাৎ AND rule-এ `-k`/alias/legal-name-এর সাথে মেলে।
4. `--country` দেওয়া থাকলে RDAP `country` **ঠিক সমান** (`cc_norm "$cc" == $COUNTRY`)।
5. CIDR prefix **`/16` বা তার ছোট block** (`bits -lt 16` হলে "larger than /16 -> NOT promoted")।

**কেন এটা safe (যতটা heuristic-এ সম্ভব):**

- Anchor আপনার হাতে দেওয়া seed, নাম-search না — তাই AU/BD collision এখানে আসে না।
- যাচাইয়ের channel আলাদা: RIR-এর নিজের registry record (RDAP), কোনো third-party aggregator না।
- Block পুরো ASN না, শুধু seed-এর IP যে inetnum-এ পড়ে সেটুকু; `range_to_cidrs` দিয়ে CIDR-এ ভাঙা হয় (`103.150.48.0 - 103.150.49.255` → `103.150.48.0/23`)।
- Promoted হলেও এটা শুধু **probe target**: `ip_recon` চললে typed IP-count confirmation আর `--ip-max` এখনো আছে। আর scope হয় না।

> ⚠️ **সীমা:** `--country` না দিলে country check হয় না, আর registrant name-match-এ homonym (যেমন US-এর `United Enterprises Inc`) ঢুকে যেতে পারে। তাই name collision সম্ভব হলে `--country` সবসময় দিন।

<a id="sec-2-9"></a>
### ২.৯ Rate limiting — rate_sleep কোথায় কোথায়, কেন centralized

`rate_sleep <req/sec>` `reconlib.sh`-এ একটাই জায়গায় define করা (decimal চলে: `0.5` = ২ সেকেন্ডে ১ request; invalid বা শূন্য হলে `1`-এ নামে)। কেন centralized: ১১টা script-এ আলাদা আলাদা sleep logic থাকলে rate-এর মান আর `--rate` mapping বিভিন্ন জায়গায় বিভিন্ন হয়ে যেত।

`01`-এ `RATE` (default `2`/sec) কোথায় কাজ করে:

| জায়গা | Rate কীভাবে লাগে |
| --- | --- |
| `free_sources` | প্রতিটা crt.sh query-র পর `rate_sleep` |
| `paid_sources` | প্রতিটা API call-এর পর `rate_sleep` |
| `seed_pivot` | প্রতিটা seed-এর পর, আর VT/Chaos/IntelX call-এর পর `rate_sleep`; RDAP call `fetch_url ... $RATE` |
| `verify_owner` | প্রতিটা domain-এর পর `rate_sleep`; batched `dnsx -rl` (`RATE` পূর্ণসংখ্যা, কমপক্ষে ১) |
| `rir_enrich_step` | `fetch_url --third-party ... $RATE` |
| `dns_enrich` | `dnsx -rl` |
| `ip_recon` | **আলাদা** `--ip-rate` (default 50) — `nmap --max-rate`, `naabu -rate`, `httpx -rl`; `rate_sleep` নেই |

`fetch_url --third-party` নিজেও সফল call-এর পর `rate_sleep` করে এবং 429/5xx/timeout-এ exponential backoff (4 try; 10s, 20s, 40s) দেয়।

<a id="sec-2-10"></a>
### ২.১০ --skip-ip-recon — কেন E2 scope safety-র জন্য এটা দরকার

`verified_ranges.txt` একবার non-empty হলে full run অবশ্যই `ip_recon`-এ পৌঁছায়, আর সেখানে `confirm_typed` দাঁড়ায়। TTY থাকলে আপনি ভুল উত্তর দিয়ে skip করতে পারেন; কিন্তু non-TTY (script/cron/pipe) হলে `confirm_typed` `die 2` করে — **পুরো run মাঝপথে মরে যায়**, `dns_enrich` আর `summary` (`keywords.txt`, `pivots.md`) আর হয় না।

`--skip-ip-recon` phase-টা পুরোপুরি এড়ায়, `verified_ranges.txt` রেখে দেয় ("kept for later"), আর বাকি pipeline শেষ করে। Program scope-এ IP range probe allowed কিনা না জানা পর্যন্ত এটাই নিরাপদ default।


---

<a id="sec-3"></a>
## ৩. Pipeline Overview

<a id="sec-3-1"></a>
### ৩.১ ৯টা phase — flow diagram

`main()` নিচের ক্রমে phase চালায় (`PHASES` array-ও এই ক্রম):

```text
 -k / --alias / --legal-name                          --seed <domain>
          │                                                  │
          ▼                                                  │
   ┌─────────────┐   ┌──────────────┐   ┌──────────────┐     ▼
   │  1. asn     │──▶│ 2. free_     │──▶│ 3. paid_     │──▶ ┌──────────────┐
   │             │   │    sources   │   │    sources   │    │ 4. seed_pivot│  (no-op যদি --seed না থাকে)
   └─────────────┘   └──────────────┘   └──────────────┘    └──────┬───────┘
                                                                   ▼
                    ┌──────────────┐   ┌──────────────┐   ┌──────────────┐
                    │ 7. ip_recon  │◀──│ 6. verify_   │◀──│ 5. consolidate│
                    │  (E2)        │   │    owner (E1)│   │              │
                    └──────┬───────┘   └──────────────┘   └──────────────┘
                           ▼
                    ┌──────────────┐   ┌──────────────┐
                    │ 8. dns_enrich│──▶│ 9. summary   │   (summary সবসময় চলে, --only থাকলেও)
                    │ (--enrich-dns)│  │              │
                    └──────────────┘   └──────────────┘
```

`ip_recon` ইচ্ছাকৃতভাবে `verify_owner`-এর **পরে**: যাতে শুধু verified range probe হয়।

<a id="sec-3-2"></a>
### ৩.২ কোন phase কী নেয়, কী দেয়

| # | Phase | Input | মূল Output | Resume marker-এর output |
| --- | --- | --- | --- | --- |
| 1 | `asn` | `-k`, `--alias`, `--legal-name` | `asn_list.txt`, `network_ranges.txt`, `raw/asn_by_name.tsv` | `asn_list.txt` |
| 2 | `free_sources` | `-k`, `--legal-name` | `raw/crtsh.tsv`, `free_source_domains.txt` | `free_source_domains.txt` |
| 3 | `paid_sources` | `-k` + API key | `raw/*.txt`, `raw/shodan_hosts.tsv`, `paid_source_domains.txt`, `ip_inventory.tsv` | `paid_source_domains.txt` |
| 4 | `seed_pivot` | `--seed` | `seeds.txt`, `seed_*.{txt,tsv,json}`, `raw/seed*.txt`, `raw/pivot_*.txt` | `seed_fingerprints.json` |
| 5 | `consolidate` | উপরের সব + `--from-file` | `candidate_root_domains.txt`, `candidate_fqdns.tsv`, `candidates_scored.tsv`, `rejected_candidates.tsv`, `third_party_hosted.txt` | `candidate_root_domains.txt` |
| 6 | `verify_owner` | `candidate_root_domains.txt`, `network_ranges.txt`, `seed_ranges.tsv` | `verified_candidates.txt`, `unverified_candidates.txt`, `verification_report.tsv`, `verification_evidence.tsv`, `verified_ranges.txt`, `seed_corroboration.tsv`, (`asn_enriched.tsv`, `asn_prefixes.tsv`) | `verification_report.tsv` |
| 7 | `ip_recon` | `verified_ranges.txt` (+ `--verified-ranges-file`) | `live_ips.txt`, `ip_http_metadata.json`, `ip_dns_metadata.json`, `domains_from_ips.{txt,tsv}` | `live_ips.txt` |
| 8 | `dns_enrich` | `verified_candidates.txt` + `seeds.txt` | `dns_footprint.tsv` | `dns_footprint.tsv` |
| 9 | `summary` | সবকিছু | `summary.txt`, `keywords.txt`, `pivots.md` | — (সবসময় চলে) |

<a id="sec-3-3"></a>
### ৩.৩ কোথায় network call হয়, কোথায় হয় না

| Phase | Network? | কার কাছে |
| --- | --- | --- |
| `asn` | হ্যাঁ | `amass`/`asnmap`/`metabigor`-এর নিজস্ব data source (target host-এ request নেই; কোন source ব্যবহার হবে সেটা tool ঠিক করে) |
| `free_sources` | হ্যাঁ | **crt.sh** (third party) |
| `paid_sources` | হ্যাঁ (key থাকলে) | SecurityTrails, Shodan, Censys, GitHub, Netlas (third party) |
| `seed_pivot` | হ্যাঁ | **E1:** seed domain-এ DNS/TLS:443/WHOIS। **Third party:** Team Cymru DNS, RDAP (`rdap.org`), VirusTotal, Chaos, IntelX |
| `consolidate` | ❌ না | পুরোপুরি local |
| `verify_owner` | হ্যাঁ | **E1:** candidate-এ DNS (batched `dnsx`), WHOIS, TLS:443। **Third party:** RDAP + RIPEstat (`--rir-verify`) |
| `ip_recon` | হ্যাঁ | **E2:** verified range-এর IP-তে সরাসরি |
| `dns_enrich` | হ্যাঁ (`--enrich-dns`) | **E1 extension:** PASS + seed domain-এর NS/MX/TXT/CNAME |
| `summary` | ❌ না | local |

<a id="sec-3-4"></a>
### ৩.৪ Resume marker, `--only`, exit code

- প্রতিটা phase শেষে `logs/01.<phase>.done` marker লেখে (`mark_done`)। পরের run-এ `resume_ok` marker **এবং non-empty output** দুটোই দেখে; থাকলে `[=] resuming: <phase> (output exists)` log করে skip করে।
- ⚠️ **Output খালি হলে marker থাকলেও resume হয় না।** যেমন key ছাড়া `paid_sources`-এর `paid_source_domains.txt` খালি → প্রতিবার phase আবার চলে (সস্তা, কারণ সব source skip হয়)।
- `--force` resume বন্ধ করে। `--only <phase>`-ও **নিজে থেকেই** resume বন্ধ করে (`resume_ok` `ONLY` সেট থাকলে `1` ফেরত দেয়) — তাই `--only X --force` এর `--force` অংশ বাড়তি।
- `begin_phase` full run-এ ওই phase আর তার **পরের** সব marker মুছে দেয়; `--only` চললে পরের marker মোছে না।
- `summary` শেষে সবসময় চলে (`main` সাময়িকভাবে `ONLY` খালি করে)।
- **Exit code:** `0` সব ঠিক; `1` `--ip-max` ছাড়ালে (`HARD_FAIL`, কিন্তু বাকি phase তবু চলে); `2` কাজ শুরুর আগেই abort (bad args, `--country` ভুল, `--confirm-count` mismatch/অনুপস্থিত, output dir বানানো যায়নি)।

---

<a id="sec-4"></a>
## ৪. প্রতি Phase-এর বিস্তারিত

নমুনা output-গুলোর নিয়ম: **real run (আপনার paste) থেকে নেওয়া** সারি আলাদা চিহ্নিত; বাকি সব **mock test harness**-এর BD scenario থেকে — structure ঠিক, মান illustrative।

<a id="sec-4-1"></a>
### ৪.১ `asn`

**কী করে:** `-k` এবং প্রতিটা `--alias`/`--legal-name` (squash করে duplicate বাদ দিয়ে) নাম ধরে `run_asn_org` চালায়; প্রতিটা নামের result একসাথে merge হয়।

**কীভাবে:**
- `amass intel -org "<name>"` — v4 format `ASN: 14907 - ORG - Name` আর v3 format `AS14907, Name` দুটোই parse করে; CIDR line ধরে।
- `asnmap -org "<name>" -json -silent` + `jq` (`as_number`, `as_name`, `as_range[]`)। JSON খালি এলে plain `asnmap -org` (শুধু CIDR) — তখন ASN number না থাকায় `AS0` হিসেবে রাখা হয় এবং `asn_list.txt` থেকে বাদ যায়।
- `metabigor net --org` শুধু তখনই, যখন `amass` আর `asnmap` কোনোটাই installed না।

**কেন:** company name থেকে শুরু করার সবচেয়ে সরাসরি উপায়। কিন্তু org-name search substring/fuzzy ধরনের — তাই `United Group` AU-র ASN আনে। ASN এখানে শুধু *candidate*; মালিকানা যাচাই পরে `verify_owner`-এ।

| | |
| --- | --- |
| **Input** | `-k`, `--alias`, `--legal-name` |
| **Output** | `asn_list.txt` (`AS<n>\t<org>`), `network_ranges.txt` (`<cidr>\tAS<n>`), `raw/asn_by_name.tsv` (কোন নাম কোন ASN আনল) |
| **Rate limiting** | `rate_sleep` নেই (tool নিজে সামলায়) |
| **Safety gate** | নেই — target host-এ request যায় না |
| **Edge cases** | নামে distinctive token না থাকলে warning (`asn: '<name>' has no distinctive token ...`); tool না থাকলে চুপচাপ skip; amass v5 CLI আলাদা (README-তে v4.2.0 pin); সব tool না থাকলে খালি file + `mark_done` (কিন্তু খালি output তাই resume হবে না) |

```text
# asn_list.txt
AS134178	UGL-AS-AP - United Group Limited
AS140546	UEC-BD - United Enterprises & CO Ltd.

# network_ranges.txt
198.51.100.0/24	AS134178
103.150.48.0/23	AS140546

# raw/asn_by_name.tsv
searched_name	asn	org	cidr
United Group	AS134178	UGL-AS-AP - United Group Limited	198.51.100.0/24
United Enterprises	AS140546	UEC-BD - United Enterprises & CO Ltd.	103.150.48.0/23
```

> ℹ️ উপরের দ্বিতীয় সারি তখনই আসে যখন `amass` সত্যিই alias নামে BD ASN ফেরত দেয় — এটা mock-এ test হয়েছে, real `amass` data source-এ নিশ্চিত না। আপনার আসল run-এ `-k "United Group"` শুধু AU ASN (`AS134178`) এনেছিল।

<a id="sec-4-2"></a>
### ৪.২ `free_sources`

**কী করে:** `crt.sh` Certificate Transparency থেকে নাম সংগ্রহ করে।

**কীভাবে:** `https://crt.sh/?q=<name>&output=json` (`crt_fetch`: সর্বোচ্চ ৩ বার, মাঝে ১০s/২০s sleep, `jq -e .` দিয়ে valid JSON যাচাই)। `crt_to_tsv` প্রতিটা cert-এর `common_name` + `name_value` (SAN) ভেঙে প্রতি নামে এক সারি বানায়: lowercase, `*.` বাদ, hostname regex। `--legal-name` দিলে **একটা বাড়তি** `?O=<legal name>` query (১ বার চেষ্টা, fail করলে non-fatal)। শেষে Google dork আর reverse-WHOIS suggestion **print** করে — fetch করে না।

**কেন:** CT log passive, target-এ যায় না। কিন্তু `q=` একটা global identity search — তাই `United Group` পাঁচ দেশের company আনে (আপনার run-এ ৫১১টা)। `not_before`/`not_after`/issuer রেখে দেওয়া হয় যাতে পরে `stale` tag বসানো যায়।

| | |
| --- | --- |
| **Input** | `-k`, `--legal-name` |
| **Output** | `raw/crtsh.tsv` (`fqdn\tnot_before\tnot_after\tissuer`), `free_source_domains.txt` (unique নাম — **FQDN level**, root না) |
| **Rate limiting** | প্রতিটা query-র পর `rate_sleep "$RATE"` |
| **Safety gate** | নেই (third party) |
| **Edge cases** | `curl`/`jq` না থাকলে `crt.sh skipped (needs curl + jq)`; crt.sh fail করলে `crt.sh unavailable: 0 domains here does NOT mean none exist. Phase NOT marked done` — marker পড়ে না, তাই পরে আবার চালানো যায় |

```text
# raw/crtsh.tsv  (illustrative)
vpn.united-ent.com.bd	2026-01-01T00:00:00	2027-01-01T00:00:00	C=US, O=DigiCert Inc

# free_source_domains.txt
united-ent.com.bd
unitedgroup.com.au
```

<a id="sec-4-3"></a>
### ৪.৩ `paid_sources`

**কী করে:** key থাকা source গুলো থেকে candidate name আর (Shodan-এ) IP metadata আনে। প্রতিটা source আলাদা `raw/<source>.txt`-এ যায়।

**কীভাবে (প্রতিটা শুধু `-k` নাম দিয়ে — alias না):**

| Source | Query |
| --- | --- |
| SecurityTrails | `POST /v1/domains/list` — `filter.whois_organization` |
| Shodan | `org:"<name>"` আর `ssl:"<name>"` |
| Censys | `services.tls.certificates.leaf_data.subject.organization:"<name>"` |
| GitHub | code search, **quoted phrase**, `text_matches` fragment থেকে hostname, `per_page=100` (এক page) |
| Netlas | `certificate.subject.organization:"<name>"` (`NETLAS_QUERY` দিয়ে override) |

> ⚠️ **গুরুত্বপূর্ণ সীমা:** `paid_sources` (এবং `crt.sh` `q=`) alias দিয়ে search করে না — শুধু `-k`। `-k "United Group"` হলে Shodan/GitHub AU company-র result আনবে। BD company-র জন্য আলাদা output dir-এ `-k "United Enterprises"` দিয়ে চালানো বা `--seed` ব্যবহার করাই কার্যকর।

**GitHub filter:** `github_host_ok` (real TLD, filename/Java package/code identifier বাদ) এবং `github_gated` (hostname-এ company token থাকতে হবে **অথবা** `--seed` root-এর অধীন হতে হবে)। এতে `bloomberg.com`, `cnn.com`-এর মতো noise ঝরে যায়।

| | |
| --- | --- |
| **Input** | `-k`, env key (§৬) |
| **Output** | `raw/{securitytrails,shodan,censys,github,netlas}.txt`, `raw/shodan_hosts.tsv`, `paid_source_domains.txt`, `ip_inventory.tsv` (Shodan সারি) |
| **Rate limiting** | প্রতিটা API call-এর পর `rate_sleep` |
| **Safety gate** | নেই (third party) |
| **Edge cases** | key না থাকলে `<Source> skipped (... unset ...)`; `jq` না থাকলে skip; সব খালি হলে `paid_source_domains.txt` খালি → resume হয় না |

```text
# raw/shodan_hosts.tsv   ip  asn  cc  port  org  hostnames  cert_cn
203.0.113.10	AS151638	BD	443	United Enterprises & Co. Ltd.	portal.united-ent.com.bd	portal.united-ent.com.bd

# ip_inventory.tsv
ip	asn	cc	class	ports	org	source
203.0.113.10	AS151638	BD	name-match	443,8443	United Enterprises & Co. Ltd.	shodan
52.1.2.3	AS16509	US	cloud:aws	443	Amazon.com, Inc.	shodan
```

`class` মান: `cloud:*`/`cdn:*`/`hosting:*` (ASN table থেকে), `name-match` (Shodan org আপনার নামের সাথে মেলে), `unknown`।

<a id="sec-4-4"></a>
### ৪.৪ `seed_pivot`

**কী করে:** `--seed` না থাকলে **no-op** (কিছু log-ও করে না)। থাকলে seed-কে anchor ধরে company-র *নিজের* infrastructure খোঁজে।

**কীভাবে (ক্রমানুসারে):**

1. Seed normalize করে root বানায় → `seeds.txt` ও `raw/seed.txt`।
2. `dnsx` batch-এ seed root-এর A/CNAME/NS/MX/TXT আনে।
3. প্রতিটা seed-এ: `whois_fields` (org/country/email), `tls_fields` (root, না হলে `www.<root>`), cert SAN → `raw/seed_tls.txt` + `related_add`।
4. **Seed-এর নিজের infrastructure IP** collect: (ক) A record, (খ) SPF `ip4:` (qualifier `+ - ~ ?` বাদ দিয়ে parse; `/24` থাকলে base address), (গ) নিজের root-এর অধীন MX/NS host (আলাদা `dnsx -a` batch-এ resolve)।
5. প্রতিটা distinct IP → **Team Cymru DNS** (`origin.asn.cymru.com` TXT, `dig` লাগে) → ASN, prefix, cc। `asn_provider` table-এ থাকলে class `cloud:*`/`hosting:*`/`cdn:*` (এবং ignore); না থাকলে class `other` → ASN `seed_asns.txt`-এ। Cymru lookup ব্যর্থ হলে class `unmapped`, ASN `-`।
6. `--rir-verify` থাকলে `other` IP-র জন্য `seed_range_for_ip` (RDAP) — আগেই promoted range-এর ভেতরের IP-তে আবার lookup করে না।
7. VT/Chaos/IntelX-এ (key থাকলে) seed root-এর subdomain → `raw/pivot_{vt,chaos,intelx}.txt`।
8. `seed_fingerprints.json` লেখে; `suggested_aliases` শুধু print।

**কেন:** নাম দিয়ে যে company খুঁজে পাওয়া যায় না (legal name ≠ brand), তার infrastructure seed-এর নিজের DNS থেকেই বেরোয়। এটাই v1.2.0-এর মূল আইডিয়া।

| | |
| --- | --- |
| **Input** | `--seed` (repeatable), `--rir-verify`, `--country`, `-k`/alias (name match-এর জন্য), env key |
| **Output** | `seeds.txt`, `seed_fingerprints.json`, `seed_related_roots.txt`, `seed_providers.txt`, `seed_asns.txt`, `seed_ips.tsv`, `seed_ranges.tsv`, `raw/seed.txt`, `raw/seed_tls.txt`, `raw/pivot_*.txt` |
| **Rate limiting** | প্রতি seed-এর পর `rate_sleep`; VT/Chaos/IntelX call-এর পর `rate_sleep`; RDAP `fetch_url ... $RATE` |
| **Safety gate** | **E1** (seed-এ DNS/TLS/WHOIS)। বাকি call third party |
| **Edge cases** | `dig` না থাকলে `Team Cymru ASN lookups need dig; seed IPs will not be mapped to ASNs`; `dnsx` না থাকলে `seed DNS records skipped`; seed hostname না হলে ignore; RDAP fail → `seed range: RDAP lookup failed for <ip>`; `--rir-verify` ছাড়া `seed_ranges.tsv` খালিই থাকে |

```text
# seed_ips.tsv
ip	source	host	asn	prefix	cc	class
172.104.35.212	a	united.com.bd	AS63949	172.104.32.0/21	US	hosting:linode
103.150.48.77	spf,own-host	spf:103.150.48.77	AS140546	103.150.48.0/23	BD	other
103.150.48.4	spf	spf:103.150.48.4	AS140546	103.150.48.0/23	BD	other

# seed_asns.txt        (asn  seed  cc)
AS140546	united.com.bd	BD

# seed_ranges.tsv      (cidr asn ip registrant cc basis) — header নেই
103.150.48.0/23	AS140546	103.150.48.77	United Enterprises & CO Ltd.	BD	rdap-ip:registrant-match

# seed_providers.txt
sambd.net	seed=united.com.bd;via=ns-mx
```

`seed_fingerprints.json` (v1.2.0 shape — **real data** আপনার paste থেকে, ASN field গুলো এখন `seed_ips.tsv`-এ):

```json
{
  "company": "United Group",
  "seeds": [{
    "root": "united.com.bd",
    "whois": { "org": "", "country": "", "email": "" },
    "tls":   { "org": "", "c": "", "cn": "united.com.bd", "sans": ["united.com.bd", "www.united.com.bd"] },
    "ip": "172.104.35.212",
    "dns": { "a": ["172.104.35.212"], "mx": ["filter.united.com.bd"],
             "ns": ["dns1.sambd.net", "dns2.sambd.net"],
             "txt": ["v=spf1 +mx +ip4:103.150.48.77 +ip4:103.150.48.4 +ip4:103.150.48.93 +ip4:103.150.48.11 ~all"] }
  }],
  "suggested_aliases": []
}
```

<a id="sec-4-5"></a>
### ৪.৫ `consolidate`

**কী করে:** সব source একটা pool-এ মিলিয়ে normalize, শ্রেণিবিন্যাস, root-এ collapse আর scoring করে। **কোনো network নেই।**

**কীভাবে:**
- Pool-এর উৎস: `raw/crtsh.tsv` (source `crt.sh`; না থাকলে পুরোনো `free_source_domains.txt`), `raw/*.txt` (ফাইলের নামই source: `shodan`, `github`, `seed`, `pivot_vt` ...), `seed_related_roots.txt` (source `seed-pivot`), `--from-file` (source `from-file`; `#`/blank বাদ, CR বাদ)।
- Normalize: lowercase; scheme, path, port, `*.`, trailing dot বাদ। Hostname না হলে (যেমন IP literal) `rejected_candidates.tsv`-এ `invalid_host`।
- `shared_platform_of`: নামটা `azurewebsites.net`, `amazonaws.com`, `herokuapp.com`, `hosted.app` ইত্যাদির মতো shared platform-এ হলে — নামে company token থাকলে **বা** source `from-file`/`seed` হলে `third_party_hosted.txt`-এ (`03`-এর lead); নইলে `rejected_candidates.tsv`-এ `shared_platform:<provider>`। এদের root candidate হয় না (কারণ `azurewebsites.net`-এর মালিক Microsoft)।
- বাকিদের `public_suffix_root` দিয়ে root। PSL file না থাকলে heuristic।
- `candidates_scored.tsv`: প্রতি root-এ sources, name সংখ্যা, `last_seen`, `stale`, `token_in_label`, `cc_tld`, `cc_match`।

**`stale` নিয়ম:** শুধু `crt.sh`/`github` source, আর `last_seen` (cert `not_after`) `--stale-months` (default ২৪) আগের — তখন `stale=yes`। অন্য কোনো source (Shodan, seed, from-file ...) থাকলে stale না। ⚠️ stale **শুধু tag ও verify-order নামানো** — candidate বাদ যায় না।

**কেন:** recall নষ্ট না করে noise কমানো: কিছু drop হয় না (শুধু shared platform root আর invalid host), বাকি সব tag ও reorder।

| | |
| --- | --- |
| **Input** | `raw/`, `free_source_domains.txt`, `paid_source_domains.txt`, `seed_related_roots.txt`, `--from-file` |
| **Output** | `candidate_root_domains.txt`, `candidate_fqdns.tsv`, `candidates_scored.tsv`, `rejected_candidates.tsv`, `third_party_hosted.txt` |
| **Rate limiting** | নেই (local) |
| **Safety gate** | নেই |
| **Edge cases** | সব খালি হলে `candidate_root_domains.txt` খালি → `verify_owner` "no candidate roots to verify" |

```text
# candidates_scored.tsv   (REAL rows from your run)
root	sources	n_names	last_seen	stale	token_in_label	cc_tld	cc_match
10010.com	crt.sh	2	2015-05-23T23:59:59	yes	no	-	-
2008.by	github	1	-	no	no	BY	no
brandsunitedgroup.com.au	crt.sh	1	2013-03-14T10:10:59	yes	yes	AU	no

# candidate_fqdns.tsv   ('#' header — list reader-রা ignore করে)
# fqdn	sources	first_seen	last_seen	(UNVERIFIED candidates: scope-filter before use)
portal.united-ent.com.bd	github,shodan	-	-

# third_party_hosted.txt
# fqdn	provider	sources	(...)
unitedgroup-prod.azurewebsites.net	azure	crt.sh

# rejected_candidates.tsv
item	reason
random-shop.azurewebsites.net	shared_platform:azure
10.1.1.1	invalid_host
```

<a id="sec-4-6"></a>
### ৪.৬ `verify_owner`

**কী করে:** প্রতিটা candidate root-কে তিন leg দিয়ে মেপে PASS/PARTIAL/FAIL দেয়, `verified_ranges.txt` বানায়, আর seed-corroboration tag লেখে।

**কীভাবে (ক্রম):**

1. Guard: candidate খালি হলে বা `names_are_matchable` ব্যর্থ হলে skip (দ্বিতীয় ক্ষেত্রে `rir_enrich_step` তবু চলে)।
2. `verify_order`: score = `token_in_label` +৪, `cc_match=yes` +২, `cc_match=no` −২, `stale` −৩, source-এ `seed` থাকলে +৫। শুধু ক্রম, কিছু বাদ না। `--verify-limit N` হলে সেরা N-টা।
3. `build_resolve_map`: একটা batched `dnsx -a -json` (আগে প্রতি domain-এ আলাদা spawn ছিল)। Map খালি এবং domain ৫-এর বেশি হলে map-কে বিশ্বাস করে না (TLS skip করে না)।
4. প্রতি domain: `vo_asn` → `vo_whois` → (দরকার হলে) `vo_tls`; evidence tag (`seed;`, `whois;`, `tls;`, `asn;`); verdict; `rate_sleep`।
5. `rir_enrich_step` (`--rir-verify` হলে) — নিচে।
6. `verified_ranges.txt` = (ক) `network_ranges.txt`-এর যেসব ASN-এর org নাম match করে আর (`asn_enriched.tsv` থাকলে) country conflict নেই + (খ) `seed_ranges.tsv`-এর সব সারি।
7. `write_seed_corroboration`।

**`rir_enrich_step` (`--rir-verify`):** `asn_list.txt` + `seed_asns.txt`-এর প্রতি ASN-এ `rdap.org/autnum/<n>` (holder = **registrant** role-এর `fn`; না থাকলে `.name`; country; `port43`; org handle; contact email-এর root) আর RIPEstat `announced-prefixes`। `reason` column: `name=yes|no;country=ok|MISMATCH(AU!=BD)|unknown|n/a;email_in_verified=yes|no|n/a`। নাম+country+email সব মিললে একটা hint print হয়, কিন্তু prefix কোথাও auto merge হয় না।

| | |
| --- | --- |
| **Input** | `candidate_root_domains.txt`, `candidates_scored.tsv`, `network_ranges.txt`, `asn_list.txt`, `seed_ranges.tsv`, `seeds.txt` |
| **Output** | নিচের নমুনা |
| **Rate limiting** | প্রতি domain-এর পর `rate_sleep`; batched `dnsx -rl`; RDAP/RIPEstat `fetch_url ... $RATE` |
| **Safety gate** | **E1** |
| **Edge cases** | নিচের "সাধারণ কারণ" |

**০ PASS হওয়ার সাধারণ কারণ:** WHOIS redacted/`.bd` format; DV cert-এ `O=` নেই; domain cloud-এ (ASN leg ব্যর্থ)। আপনার run-এ প্রায় সব সারিতে `tls=skip` — এটা bug না, ডিজাইন: `n=0` হলে TLS চালানো অর্থহীন।

```text
# verification_report.tsv   (REAL rows)
domain	whois	tls	asn	verdict	evidence
united.com.bd	no	skip	no	FAIL	seed;
sambd.net	no	skip	no	FAIL	none

# verification_evidence.tsv  (v1.2.0: শেষে asn_leg, range যোগ — real row-এ দুটো যোগ করা)
domain	whois_org	whois_cc	whois_email	tls_org	tls_c	ip	cc_tld	asn_leg	range
united.com.bd	-	-	-	-	-	172.104.35.212	BD	no	-
sambd.net	Samonline	BD	mizan@sambd.com	-	-	103.55.144.140	-	no	-
unitedent-mail.com.bd	-	-	-	-	-	103.150.48.20	BD	yes	103.150.48.0/23     # illustrative

# verification_report.tsv — ASN leg একা = PARTIAL (illustrative)
unitedent-mail.com.bd	no	no	yes	PARTIAL	asn;

# unverified_candidates.txt
united.com.bd	FAIL
unitedent-mail.com.bd	PARTIAL

# verified_ranges.txt
103.150.48.0/23	AS140546

# seed_corroboration.tsv   (শুধু tag, verdict বদলায় না; অন্তত একটা "yes" থাকলে সারি আসে)
domain	ip	shares_ip_with_seed	ip_in_seed_or_verified_range	in_seed_tls_sans	whois_email_is_seed_domain
unitedpowerbd.com	172.104.35.212	yes	no	no	no

# asn_enriched.tsv
asn	holder	cc	registry	org_handle	contact_email_domains	prefixes	provider	reason
AS134178	United Group Limited	AU	whois.apnic.net	ORG-UGL1-AP	ugllimited.com	1	-	name=no;country=MISMATCH(AU!=BD);email_in_verified=no
AS140546	United Enterprises & CO Ltd.	BD	whois.apnic.net	ORG-UEC2-AP	united.com.bd	1	-	name=yes;country=ok;email_in_verified=yes

# asn_prefixes.tsv
prefix	asn
103.150.48.0/23	AS140546
```

<a id="sec-4-7"></a>
### ৪.৭ `ip_recon`

**কী করে:** verified range-এ **active probing** (E2)। `--skip-ip-recon` থাকলে পুরো phase এড়ায়।

**কীভাবে:**
1. `ingest_ranges_file`: `--verified-ranges-file`-এর বৈধ IPv4 CIDR `verified_ranges.txt`-এ যোগ (`<cidr>\tuser`); `#` comment ও ভুল CIDR বাদ (warning)।
2. `verified_ranges.txt` খালি → `no verified ranges; skipping ip_recon`।
3. IPv6 বাদ; `dedupe_cidrs` দিয়ে nested/duplicate collapse; মোট unique IPv4 গোনা।
4. মোট `> --ip-max` → `HARD_FAIL=1` (exit 1), probe হয় না।
5. `confirm_typed <total>`: TTY-তে সংখ্যাটা type; non-TTY-তে `--confirm-count` সমান হতে হবে, নইলে `die 2`।
6. `nmap -sn -n -PE -PP --max-rate <ip-rate>` (শুধু ICMP ping sweep) → `live_ips.txt`।
7. `naabu -p 80,443,8080,8443` → live IP-তে; `httpx -tls-grab -json` (`-H` header এখানেই একমাত্র attach হয়); `dnsx -ptr -a -aaaa -cname -ns -mx -txt -json`।
8. Hostname বের করে (`domains_from_ips.txt` + provenance সহ `.tsv`), নতুন root `unverified_candidates.txt`-এ `<root>\tFROM_IP`, আর live IP `ip_inventory.tsv`-এ (`class=verified-range`)।

> ⚠️ **সীমা:** `nmap -sn` শুধু ICMP; যে host ping block করে অথচ 443 খোলা রাখে সে miss হয় (কারণ `naabu` শুধু live IP-তে চলে)।

| | |
| --- | --- |
| **Rate limiting** | `--ip-rate` (default 50) → `nmap --max-rate`, `naabu -rate`, `httpx -rl` |
| **Safety gate** | **E2:** typed IP-count + `--ip-max` + `--skip-ip-recon` |
| **Edge cases** | tool না থাকলে `nmap missing; ...` ইত্যাদি; ভুল count → `ip_recon not confirmed; skipping`; আগের run-এর marker + non-empty `live_ips.txt` থাকলে `resuming` (নতুন range probe হবে না — [§১১](#sec-11)) |

```text
# live_ips.txt
103.150.48.77

# domains_from_ips.tsv
# name	ip	cidr	source
gw.united-ent.com.bd	103.150.48.77	103.150.48.0/23	tls_cn

# ip_inventory.tsv (ip_recon-এর append)
103.150.48.77	AS140546	-	verified-range	443	-	ip_recon
```

<a id="sec-4-8"></a>
### ৪.৮ `dns_enrich`

**কী করে:** `--enrich-dns` থাকলে `verified_candidates.txt` ∪ `seeds.txt`-এর domain-এ NS/MX/SPF/TXT/CNAME footprint বের করে। না থাকলে no-op।

**কীভাবে:** একটা `dnsx -a -cname -ns -mx -txt -json` batch; `footprint_rows` প্রতি হোস্টকে classify করে — NS/MX/SPF-include/CNAME: `infra_provider_of` (google, microsoft365, proofpoint...) বা `shared_platform_of` বা `self` (একই root) বা `other:<root>`। SPF `ip4:/ip6:` আলাদা column। TXT থেকে শুধু **verification token-এর ধরন** (`google-site-verification`, `MS` ...) — মান না।

**কেন:** `03` (cloud recon) আর আপনার নিজের জন্য — company কোন mail/DNS/SaaS provider ব্যবহার করে, নিজের কোন IP SPF-এ ঘোষণা করে।

| | |
| --- | --- |
| **Rate limiting** | `dnsx -rl` (`RATE`) |
| **Safety gate** | **E1 extension:** opt-in; domain সংখ্যা `--enrich-max` (default 50) ছাড়ালে TTY-তে typed confirm; **non-TTY হলে skip** (die না) |
| **Edge cases** | `dnsx`/`jq` না থাকলে skip; target তালিকা খালি হলে `no PASS or seed domains to enrich` |

```text
# dns_footprint.tsv   (REAL data থেকে পাওয়া মান)
domain	ns	mx	spf_includes	spf_ip	txt_tokens	cname_classes
united.com.bd	other:sambd.net	self	-	103.150.48.77,103.150.48.4,103.150.48.93,103.150.48.11	-	-
```

⚠️ আপনার আগের run-এর `spf_ip` খালি এসেছিল দুটো bug-এ (SPF `+ip4:` qualifier parse হয়নি + শেষ TXT record হারিয়ে যেত)। v1.2.0-এ দুটোই ঠিক এবং selftest-এ locked।

<a id="sec-4-9"></a>
### ৪.৯ `summary`

**কী করে:** `summary.txt`, `keywords.txt` আর `pivots.md` লেখে। সবসময় চলে।

- **`keywords.txt`**: `-k`/alias-এর squash করা রূপ ও distinctive token, PASS + seed root-এর first label, evidence-র org (শুধু PASS/seed domain-এর — non-PASS homonym-এর না), `suggested_aliases`; তারপর `GENERIC_SET`-এর শব্দ বাদ (যাতে `03` অন্য company-র bucket guess না করে)।
- **`pivots.md`**: Shodan/Netlas/Censys query, reverse-WHOIS email/org, IntelX/VT/Chaos root — **শুধু print করা, কখনো execute হয় না**। generic `-k` নাম (distinctive token ছাড়া) org-query list-এ আসে না।

```text
# summary.txt
Company:              United Group
ASNs:                 2
Candidate roots:      271
Verified (PASS):      0
Seed ASNs / ranges:   1 / 1
Keywords:             4

PASS is a heuristic, not proof of ownership. Review by hand.
```


---

<a id="sec-5"></a>
## ৫. সব Flags — Complete Reference

`parse_args`-এ যা আছে হুবহু তাই এখানে। অজানা argument দিলে `unexpected argument: ...` + usage, exit `2`।

<a id="sec-5-1"></a>
### ৫.১ Required

| Flag | Type | Default | কী করে | কখন | Example |
| --- | --- | --- | --- | --- | --- |
| `-k "<name>"` | string | **নেই — বাধ্যতামূলক** | Company name। `asn`, `crt.sh`, paid source, name-match সবকিছুর ভিত্তি | সবসময়; multi-word হলে quote | `-k "United Group"` |

না দিলে: `missing required -k <company name>` + usage, exit `2`।

<a id="sec-5-2"></a>
### ৫.২ Matching / Identity

| Flag | Type | Default | কী করে | কখন | Example |
| --- | --- | --- | --- | --- | --- |
| `--alias "<name>"` | string, **repeatable** | নেই | Ownership matching-এর অতিরিক্ত নাম; `asn` phase-এও search হয় | `-k`-তে distinctive token না থাকলে (বাধ্যতামূলক), বা legal name ≠ brand | `--alias "United Enterprises"` |
| `--legal-name "<name>"` | string | নেই | `--alias`-এর মতোই match করে (ALIASES-এ যোগ হয়) **এবং** crt.sh-এ একটা বাড়তি `?O=` query চালায় | Registry-তে confirmed legal entity জানলে | `--legal-name "United Enterprises & Co. Ltd."` |
| `--country <CC>` | ISO alpha-2 | নেই (check বন্ধ) | জানা mismatch হলে WHOIS/cert/RIR country evidence হিসেবে গোনা হয় না; mismatch ASN `verified_ranges` থেকে বাদ; `seed_ranges` promotion-এ strict equality | Name collision সম্ভব হলে | `--country BD` |
| `--seed <domain>` | hostname/URL, **repeatable** | নেই | `seed_pivot` চালু করে: E1 fingerprint + infrastructure IP → ASN pivot + VT/Chaos/IntelX | আপনার হাতে একটা confirmed domain থাকলে | `--seed united.com.bd` |

**Effect কোন phase-এ:** `--alias`/`--legal-name` → `asn`, `verify_owner`, `seed_pivot`, `consolidate` (scoring tokens), `summary`। `--country` → `verify_owner`, `seed_pivot`, `rir_enrich_step`, `consolidate` (`cc_match`)। `--seed` → `paid_sources` (GitHub gate), `seed_pivot`, `consolidate`, `verify_owner`, `dns_enrich`।

**Common mistake:**
- ❌ `--country Bangladesh` — ২-অক্ষরের code না হওয়ায় `--country must be an ISO alpha-2 code`, exit `2`। ✅ `--country BD`। (`UK` দিলে ভেতরে `GB` হয়ে যায়।)
- ❌ `-k "United Group"` একা — unmatchable; `verify_owner` skip। ✅ সঙ্গে `--alias`।
- ❌ `--seed` দিয়ে ভাবা seed PASS হবে — না; seed-ও অন্য সবার মতো মাপা হয় ([২.৬](#sec-2-6))।

<a id="sec-5-3"></a>
### ৫.৩ Output control

| Flag | Type | Default | কী করে | কখন | Example |
| --- | --- | --- | --- | --- | --- |
| `-o <dir>` | path | `./company-discovery-<slug>` (`<slug>` = `-k`-কে lowercase, non-alnum → `-`) | Output directory। শেষে absolute path-এ রূপান্তরিত | একাধিক target/প্রচেষ্টা আলাদা রাখতে | `-o ./out-ue` |
| `--from-file <file>` | path | নেই | প্রতি লাইনে একটা domain/URL, `consolidate`-এর pool-এ source `from-file` হিসেবে ঢোকে (verify bypass হয় না) | আগে হাতে পাওয়া domain যোগ করতে | `--from-file known.txt` |
| `--verified-ranges-file <f>` | path | নেই | **আপনার confirm করা** IPv4 CIDR (প্রতি লাইনে একটা, `#` comment চলে) `verified_ranges.txt`-এ যোগ হয় (`<cidr>\tuser`); `ip_recon` শুরুতে ingest করে | `asn_prefixes.tsv` থেকে বেছে নেওয়া range probe করতে | `--verified-ranges-file ranges.txt` |

**Common mistake:** ❌ `--verified-ranges-file`-এ IPv6 বা `/` ছাড়া IP দেওয়া — `ignoring '<x>' (not an IPv4 CIDR)`। ❌ ভাবা এই file ফের পড়ে পুরোনো range সরিয়ে দেবে — ingest শুধু **যোগ করে**, কখনো মোছে না।

<a id="sec-5-4"></a>
### ৫.৪ Verification tuning

| Flag | Type | Default | কী করে | কখন | Example |
| --- | --- | --- | --- | --- | --- |
| `--rate <N>` | সংখ্যা (decimal চলে) | `2` | Third-party call ও প্রতি verify-domain-এর মাঝে req/sec; `dnsx -rl` | API throttle/WHOIS reset হলে কমান | `--rate 0.5` |
| `--verify-limit <N>` | পূর্ণসংখ্যা | `0` (সব) | শুধু সেরা-score-এর N-টা candidate verify | ২৭১টার মতো বড় pool-এ সময় বাঁচাতে | `--verify-limit 40` |
| `--stale-months <N>` | পূর্ণসংখ্যা | `24` | শুধু crt.sh/github-source candidate-এ `stale` tag-এর সীমা | পুরোনো cert-এর noise কমাতে | `--stale-months 12` |
| `--rir-verify` | switch | বন্ধ | RDAP + RIPEstat (`asn_enriched.tsv`, `asn_prefixes.tsv`) এবং seed range promotion চালু | Seed থেকে range auto-promotion চাইলে | `--rir-verify` |
| `--enrich-dns` | switch | বন্ধ | `dns_enrich` phase চালু | Cloud/mail footprint দেখতে | `--enrich-dns` |
| `--enrich-max <N>` | পূর্ণসংখ্যা | `50` | এর বেশি domain হলে typed confirm (TTY) / skip (non-TTY) | বড় PASS list-এ | `--enrich-max 20` |

`--enrich-max`, `--stale-months`, `--verify-limit` অ-সংখ্যা হলে: `--enrich-max/--stale-months/--verify-limit take whole numbers`, exit `2`।

**Common mistake:** ❌ `--rir-verify` ছাড়া `seed_ranges.tsv` আশা করা — খালিই থাকবে। ❌ `--verify-limit` ছোট রেখে ভাবা বাকি candidate FAIL হয়েছে — তারা শুধু verify হয়নি।

<a id="sec-5-5"></a>
### ৫.৫ ip_recon tuning

| Flag | Type | Default | কী করে | কখন | Example |
| --- | --- | --- | --- | --- | --- |
| `--skip-ip-recon` | switch | বন্ধ | `ip_recon` (E2) পুরোপুরি এড়ায়; `verified_ranges.txt` থাকে | Scope-এ IP range allowed কিনা না জানলে | `--skip-ip-recon` |
| `--ip-rate <N>` | সংখ্যা | `50` | `nmap --max-rate`, `naabu -rate`, `httpx -rl` | Program rate সীমা দিলে | `--ip-rate 10` |
| `--ip-max <N>` | সংখ্যা | `4096` | Verified range-এর unique IPv4 এর ছাড়ালে phase hard-fail (probe নেই, শেষে exit 1) | Range ছোট রেখে নিরাপদ থাকতে | `--ip-max 1024` |
| `--confirm-count <N>` | সংখ্যা | নেই | **Non-TTY** run-এ typed confirmation-এর উত্তর; IP count-এর সমান হতে হবে | Script/pipe-এ ip_recon চালালে | `--confirm-count 512` |

**Common mistake:** ❌ `--ip-max` অন্ধভাবে বাড়ানো ([১২](#sec-12))। ❌ `--confirm-count` ভুল সংখ্যা: `--confirm-count 'X' does not match the required answer 'N'`, exit `2`। ❌ `--confirm-count` না দিয়ে non-TTY: `non-interactive stdin: typed confirmation required ...`, exit `2`।

<a id="sec-5-6"></a>
### ৫.৬ Headers

| Flag | Type | Default | কী করে | Example |
| --- | --- | --- | --- | --- |
| `-H "Name: value"` | string, repeatable | নেই | Custom research header | `-H "X-Program: acme"` |
| `-H1 <user>` | username | নেই | `X-HackerOne-Research` header | `-H1 rishan` |
| `-HBB <user>` | username | নেই | `X-Bug-Bounty` header | `-HBB rishan` |
| `--no-headers` | switch | বন্ধ | সব header বন্ধ | `--no-headers` |

`~/.config/recon/headers.conf` (প্রতি লাইনে `Name: value`) থাকলে `build_headers` সেটাও পড়ে; CLI আর config-এর নাম মিললে CLI জেতে। `-H` ভুল format হলে exit `2`।

> ℹ️ `01`-এ header **শুধু `ip_recon`-এর `httpx`-এ** attach হয় (`HEADERS_ALLOWED=1` সেখানেই সেট)। crt.sh, RDAP, WHOIS, `openssl`, `dnsx`, API call — কোনোটায় যায় না। `01` `require_headers_or_warn` ডাকে না, তাই header না দিলে "no research header" warning আসবে না।

<a id="sec-5-7"></a>
### ৫.৭ Control

| Flag | Type | Default | কী করে | Example |
| --- | --- | --- | --- | --- |
| `--force` | switch | বন্ধ | Resume marker উপেক্ষা (full run-এ সব phase আবার) | `--force` |
| `--only <phase>` | phase নাম | নেই | শুধু ওই phase (+ সবসময় `summary`)। বৈধ: `asn free_sources paid_sources seed_pivot consolidate verify_owner ip_recon dns_enrich summary`। resume নিজেই বন্ধ করে | `--only seed_pivot` |
| `--dry-run` | switch | বন্ধ | প্রতিটা phase/tool/API-র plan print; **zero network, কোনো file/dir বানায় না** | `--dry-run` |
| `-q` | switch | বন্ধ | Console output চুপ; log file (`logs/01.run.log`) তবু লেখা হয়, error stderr-এ যায় | `-q` |
| `-h` / `--help` | switch | — | Usage print, exit `0` | `-h` |
| `--selftest` | switch | — | pure function (matching, filters, classifier, CIDR/PSL, SPF, range) assert করে, exit `0/1` | `--selftest` |

`--only` ভুল নাম দিলে: `invalid --only phase '<x>'`, exit `2`।

<a id="sec-5-8"></a>
### ৫.৮ Flag নিয়ে আরও সাধারণ ভুল

| ভুল | কী ঘটে | ঠিক কী |
| --- | --- | --- |
| `--only verify_owner` চালানো `consolidate` ছাড়া নতুন dir-এ | `no candidate roots to verify` | আগে `consolidate` (বা full run) |
| `--only ip_recon --skip-ip-recon` | skip জেতে | একটা বাদ দিন |
| `--seed` সহ `--only consolidate` | seed data আগের `seed_pivot` run-এর output থেকে আসে | আগে `--only seed_pivot` |
| `--dry-run`-এ output file খুঁজা | কিছু লেখা হয় না | স্বাভাবিক |

---

<a id="sec-6"></a>
## ৬. Environment Variables

<a id="sec-6-1"></a>
### ৬.১ তালিকা

| Variable | কোন phase | না থাকলে | মন্তব্য |
| --- | --- | --- | --- |
| `SECURITYTRAILS_API_KEY` | `paid_sources` | `SecurityTrails skipped (...)` | `whois_organization` filter |
| `SHODAN_API_KEY` | `paid_sources` | `Shodan skipped (...)` | `org:`/`ssl:` query; `raw/shodan_hosts.tsv` ও `ip_inventory.tsv`-এর উৎস |
| `CENSYS_API_ID` + `CENSYS_API_SECRET` | `paid_sources` | `Censys skipped (...)` | দুটোই লাগে (`curl -u`); endpoint এখনো চলছে কিনা নিজে দেখুন |
| `GITHUB_TOKEN` | `paid_sources` | `GitHub skipped (...)` | code search; `jq` লাগে |
| `NETLAS_API_KEY` | `paid_sources` | `Netlas skipped (...)` | `NETLAS_QUERY` দিয়ে পুরো query override |
| `NETLAS_QUERY` | `paid_sources` | default: `certificate.subject.organization:"<-k>"` | field নাম schema/plan অনুযায়ী বদলাতে পারে |
| `VT_API_KEY` বা `VIRUSTOTAL_API_KEY` | `seed_pivot` | `VirusTotal pivot skipped (VT_API_KEY unset)` | **শুধু `--seed` root-এ**; `/domains/<root>/subdomains?limit=40` (এক page) |
| `CHAOS_KEY` | `seed_pivot` | `Chaos pivot skipped (CHAOS_KEY unset)` | শুধু `--seed` root |
| `INTELX_API_KEY` | `seed_pivot` | `IntelX pivot skipped (INTELX_API_KEY unset)` | phonebook search; শুধু `--seed` root |
| `INTELX_HOST` | `seed_pivot` | default `2.intelx.io` | free key হলে host আলাদা হতে পারে |
| `PSL_FILE` | `consolidate`, `seed_pivot`, GitHub filter | `/usr/share/publicsuffix/public_suffix_list.dat` না থাকলে heuristic root | `sudo apt install publicsuffix` |

VT, Chaos, IntelX **domain-keyed** — তারা company name নিয়ে কাজ করে না, তাই শুধু `--seed` root-এ চলে। `--from-file`-এর unverified candidate-এ চলে না (যাতে unverified থেকে chain করে pool না ফুলে ওঠে)।

<a id="sec-6-2"></a>
### ৬.২ কীভাবে সেট করবেন

Script কোনো `api_keys.env` নিজে পড়ে না (code-এ নেই)। তাই কনভেনশন: key গুলো একটা ফাইলে রেখে shell-এ `source` করুন।

```bash
mkdir -p ~/.config/recon
cat > ~/.config/recon/api_keys.env <<'ENV'
export SHODAN_API_KEY="..."
export GITHUB_TOKEN="..."
export VT_API_KEY="..."
export CHAOS_KEY="..."
export INTELX_API_KEY="..."
export NETLAS_API_KEY="..."
ENV
chmod 600 ~/.config/recon/api_keys.env

# প্রতিটা session-এ (tmux-এও):
set -a; source ~/.config/recon/api_keys.env; set +a
./01-company-asset-discovery.sh -k "United Group" ... 
```

⚠️ `export` না থাকলে child process (script) পাবে না। ⚠️ `chmod 600` দরকার — key গুলো secret। ✅ Log-এ key redaction আছে header-এর ক্ষেত্রে (`redact_header`), কিন্তু API key query string-এ থাকে এমন URL (যেমন Shodan `?key=`) shell history/`ps`-এ দেখা যেতে পারে — সেটা মাথায় রাখুন।

---

<a id="sec-7"></a>
## ৭. Output Files — Complete Registry

Output dir-এর ভেতরে সব (`-o` বা `./company-discovery-<slug>/`)।

<a id="sec-7-1"></a>
### ৭.১ Registry table

Format কোড: **TSV** = tab-separated; **HL** = প্রতি লাইনে একটা host/domain (README-র কোড); `#`-header লাইন list reader-রা ignore করে।

**Core (v1.1.0 থেকে format অপরিবর্তিত):**

| File | Producer | Format | Purpose | Downstream | Notes |
| --- | --- | --- | --- | --- | --- |
| `asn_list.txt` | `asn` | TSV `AS<n>\t<org>` | Name-search-এ পাওয়া ASN | `verify_owner`, `rir_enrich_step` | `AS0` সারি বাদ |
| `network_ranges.txt` | `asn` | TSV `<cidr>\tAS<n>` | ASN-এর range | `vo_asn`, `verified_ranges` | IPv6 থাকতে পারে |
| `free_source_domains.txt` | `free_sources` | HL | crt.sh-এর unique নাম | `consolidate` (fallback) | FQDN level |
| `paid_source_domains.txt` | `paid_sources` | HL | paid source-এর নাম | `consolidate` (fallback) | খালি থাকলে resume হয় না |
| `candidate_root_domains.txt` | `consolidate` | HL (root) | Verify-র candidate | `verify_owner`, `dns_enrich`... | shared platform root বাদ |
| `verified_candidates.txt` | `verify_owner` | HL | PASS domain | **আপনি** → `02 --exact-scope` (README) | heuristic! |
| `unverified_candidates.txt` | `verify_owner`, `ip_recon` | TSV `<root>\tPARTIAL\|FAIL\|FROM_IP` | বাকি সব | আপনি | FROM_IP কখনো verify হয় না |
| `verification_report.tsv` | `verify_owner` | TSV header সহ | প্রতি domain-এর leg ও verdict | আপনি, resume marker | `tls` মান `yes/no/skip` |
| `verification_evidence.tsv` | `verify_owner` | TSV header সহ | WHOIS/TLS/IP-র আসল মান | আপনি | v1.2.0: `asn_leg`, `range` যোগ |
| `verified_ranges.txt` | `verify_owner` (+`ip_recon` ingest) | TSV `<cidr>\t<AS or user>` | Probe-যোগ্য range | `ip_recon` | probe করা E2-gated (typed confirm + `--ip-max`) |
| `live_ips.txt` | `ip_recon` | HL (IPv4) | ping-এ সাড়া দেওয়া IP | `ip_recon`-এর ভেতরে | resume marker-এর output |
| `ip_http_metadata.json` | `ip_recon` | httpx JSONL | HTTP/TLS metadata | আপনি | `-tls-grab` |
| `ip_dns_metadata.json` | `ip_recon` | dnsx JSONL | PTR/DNS | আপনি | |
| `domains_from_ips.txt` | `ip_recon` | HL | IP-তে পাওয়া hostname | আপনি | format অপরিবর্তিত |
| `domains_from_ips.tsv` | `ip_recon` | TSV `#name\tip\tcidr\tsource` | একই নাম + provenance | আপনি | `source` = `tls_cn`/`tls_san`/`ptr` |
| `summary.txt` | `summary` | text | সংখ্যা সারাংশ | আপনি | |

**v1.2.0 additions:**

| File | Producer | Format | Purpose | Downstream | Notes |
| --- | --- | --- | --- | --- | --- |
| `candidate_fqdns.tsv` | `consolidate` | TSV `#`-header: `fqdn\tsources\tfirst_seen\tlast_seen` | কোনো তথ্য না হারানো, provenance সহ সব নাম | আপনি; `02` seed (হাতে scope-filter করে) | unverified! |
| `candidates_scored.tsv` | `consolidate` | TSV header সহ | review order + tag | `verify_owner` (order) | নিজে কিছু বাদ দেয় না |
| `rejected_candidates.tsv` | `consolidate` | TSV `item\treason` | Audit trail | আপনি | `invalid_host`, `shared_platform:*` |
| `third_party_hosted.txt` | `consolidate` | TSV `#`-header: `fqdn\tprovider\tsources` | Shared platform-এ থাকা কিন্তু company-র হতে পারে এমন নাম | `03` (lead) | v1.2.0-এ **hostname suffix** ভিত্তিক |
| `ip_inventory.tsv` | `paid_sources`, `ip_recon` | TSV header সহ | IP + ASN + class + port | `02`/`03` (হাতে) | class: `cloud:*`, `cdn:*`, `hosting:*`, `name-match`, `verified-range`, `unknown` |
| `asn_enriched.tsv` | `rir_enrich_step` | TSV header সহ | ASN-এর holder/cc/org-handle/email/reason | আপনি; `verified_ranges` (country) | `--rir-verify` |
| `asn_prefixes.tsv` | `rir_enrich_step` | TSV `prefix\tasn` | RIPEstat-এর announced prefix | আপনি → `--verified-ranges-file` | **auto merge হয় না** |
| `seeds.txt` | `seed_pivot` | HL (root) | Normalized seed | `verify_owner`, `dns_enrich` | |
| `seed_fingerprints.json` | `seed_pivot` | JSON | whois/tls/dns + `suggested_aliases` | আপনি | resume marker-এর output |
| `seed_related_roots.txt` | `seed_pivot` | TSV `<root>\tseed=..;via=..` | Seed-derived candidate root | `consolidate` | unverified |
| `seed_asns.txt` | `seed_pivot` | TSV `AS<n>\t<seed>\t<cc>` | Seed IP-র non-cloud ASN | `rir_enrich_step` | |
| `seed_ips.tsv` | `seed_pivot` | TSV header সহ | Seed-declared IP + ASN + class | `seed_corroboration` | |
| `seed_ranges.tsv` | `seed_pivot` | TSV **header নেই**: `cidr\tasn\tip\tregistrant\tcc\tbasis` | Auto-promoted registry block | `verified_ranges.txt`, `vo_asn` | শুধু `--rir-verify` |
| `seed_providers.txt` | `seed_pivot` | TSV `<root>\tseed=..;via=ns-mx` | Seed-এর DNS/mail provider (candidate না) | আপনি | |
| `seed_corroboration.tsv` | `verify_owner` | TSV header সহ | Seed-এর সাথে shared IP/range/SAN/email tag | আপনি | verdict বদলায় না |
| `dns_footprint.tsv` | `dns_enrich` | TSV header সহ | NS/MX/SPF/TXT/CNAME footprint | `03` (cloud provider map, হাতে) | `--enrich-dns` |
| `keywords.txt` | `summary` | HL | brand/label keyword | `03 -k` (README) | generic শব্দ বাদ |
| `pivots.md` | `summary` | Markdown | হাতে চালানোর query | আপনি | কখনো execute হয় না |
| `raw/crtsh.tsv` | `free_sources` | TSV `fqdn\tnb\tna\tissuer` | কাঁচা CT সারি | `consolidate` | |
| `raw/shodan_hosts.tsv` | `paid_sources` | TSV (header নেই) | Shodan IP metadata | `ip_inventory.tsv` | 7 column |
| `raw/asn_by_name.tsv` | `asn` | TSV header সহ | কোন নাম কোন ASN আনল | আপনি | |
| `raw/*.txt` | `paid_sources`, `seed_pivot` | HL | source-ভিত্তিক কাঁচা নাম | `consolidate` (ফাইলের নাম = source) | `securitytrails shodan censys github netlas seed seed_tls pivot_vt pivot_chaos pivot_intelx` |
| `logs/01.run.log` | সব | text | সব log + CMD | আপনি | সব সময় লেখা হয় (`-q` হলেও) |
| `logs/01.<phase>.done` | সব | timestamp | Resume marker | `resume_ok` | |

<a id="sec-7-2"></a>
### ৭.২ নমুনা — Core files (যেগুলো আগে দেখানো হয়নি)

```text
# free_source_domains.txt
united-ent.com.bd
unitedgroup.com.au
vpn.united-ent.com.bd

# paid_source_domains.txt
portal.united-ent.com.bd
unitedgroup.rs

# candidate_root_domains.txt
united-ent.com.bd
united.com.bd
unitedgroup.com.au

# verified_candidates.txt
united-ent.com.bd

# ip_http_metadata.json   (httpx JSONL, ছাঁটা)
{"host":"103.150.48.77","input":"103.150.48.77:443","tls":{"subject_cn":"gw.united-ent.com.bd","subject_an":["erp.united-ent.com.bd"]}}

# ip_dns_metadata.json    (dnsx JSONL, ছাঁটা)
{"host":"103.150.48.77","ptr":["gw-103-150-48-77.united-ent.com.bd"]}

# domains_from_ips.txt
erp.united-ent.com.bd
gw.united-ent.com.bd
```

<a id="sec-7-3"></a>
### ৭.৩ নমুনা — v1.2.0 additions (যেগুলো আগে দেখানো হয়নি)

`candidate_fqdns.tsv`, `candidates_scored.tsv`, `rejected_candidates.tsv`, `third_party_hosted.txt`, `ip_inventory.tsv`, `asn_enriched.tsv`, `asn_prefixes.tsv`, `seed_*`, `dns_footprint.tsv`, `seed_corroboration.tsv`, `raw/shodan_hosts.tsv`, `raw/asn_by_name.tsv`, `raw/crtsh.tsv` — এগুলোর নমুনা [§৪](#sec-4)-এর সংশ্লিষ্ট phase-এ আছে। বাকিগুলো:

```text
# seeds.txt
united.com.bd

# seed_related_roots.txt     (SAN / whois-email / SPF include থেকে)
partner-ent.com.bd	seed=united-ent.com.bd;via=san

# raw/seed_tls.txt           (seed cert-এর SAN)
united.com.bd
www.united.com.bd

# raw/github.txt             (gated hostname)
portal.united-ent.com.bd

# raw/pivot_vt.txt
intranet.united-ent.com.bd
erp.united-ent.com.bd

# keywords.txt
enterprises
united-ent
unitedenterprises
unitedgroup
```

```markdown
<!-- pivots.md (ছাঁটা) -->
# Pivots for: United Group
Generated by 01 1.2.0 ... **Nothing here is verified scope.** Run by hand ...

## Shodan
- `hostname:"united-ent.com.bd"`
- `ssl:"United Enterprises & Co. Ltd."`
- `asn:AS140546`  (United Enterprises & CO Ltd., BD; name=yes;country=ok;email_in_verified=yes)

## Reverse WHOIS (manual; registrant emails / orgs seen)
- org: United Enterprises & Co. Ltd.
```


---

<a id="sec-8"></a>
## ৮. Common Usage Recipes

সব recipe-তে একই `-o` (বা একই `-k`) ব্যবহার করুন — নইলে script নতুন dir বানাবে (`./company-discovery-<slug>`) এবং আগের output খুঁজে পাবে না।

<a id="sec-8-1"></a>
### ৮.১ Minimum safe run — শুধু `--dry-run`

**কখন:** নতুন target, কিছু চালানোর আগে plan দেখতে।

```bash
./01-company-asset-discovery.sh -k "United Group" --alias "United Enterprises" \
  --country BD --seed united.com.bd --rir-verify --dry-run
```

**কী হবে:** প্রতিটা phase-এর plan print: কোন tool, কোন API (key set/unset), কোন gate। `names_are_matchable` ব্যর্থ হলে `WARNING: ... has no distinctive token`। **Zero network, কোনো dir/file তৈরি হয় না**, exit `0`।

**Caveat:** API key কোনটা set আছে সেটাও এখানে দেখা যায় (`(key set)` / `(skip:no key)`) — key-র মান না।

<a id="sec-8-2"></a>
### ৮.২ Open scope, no known domain — শুধু `-k` + `--alias`

**কখন:** Program শুধু company নাম দিয়েছে, আপনার কাছে কোনো domain নেই।

```bash
./01-company-asset-discovery.sh -k "Example Corp" --alias "Example Technologies Ltd" --skip-ip-recon
```

**কী হবে:** `asn` → `free_sources` (crt.sh) → `paid_sources` (key থাকলে) → `consolidate` → `verify_owner` (WHOIS + TLS + ASN) → `dns_enrich` skip → `summary`। `verified_candidates.txt`-এ সম্ভাব্য PASS।

**Caveat:** ⚠️ `seed_pivot` চলে না — infrastructure pivot হবে না; নাম-search-এর সীমা ([৪.১](#sec-4-1))। ⚠️ `--skip-ip-recon` দিয়ে শুরু করুন।

<a id="sec-8-3"></a>
### ৮.৩ Name collision case — `-k "United Group" --alias "United Enterprises" --country BD`

**কখন:** একই নামে একাধিক দেশে company (AU/BD), বা `-k`-তে generic শব্দ।

```bash
./01-company-asset-discovery.sh -k "United Group" \
  --alias "United Enterprises" --legal-name "United Enterprises & Co. Ltd." \
  --country BD --skip-ip-recon -o ./out-ub
```

**কী হবে:** `asn` তিনটা নামে search; crt.sh-এ `q=` + `O=`; `verify_owner` **চলে** (alias থাকায় matchable); `--country BD` হওয়ায় WHOIS/cert-এ `AU` দেখলে leg গোনা হয় না।

**Caveat:** ⚠️ `paid_sources` তবু শুধু `-k "United Group"` দিয়ে search করে (alias না)। ⚠️ `--alias` ছাড়া এই command-এ `verify_owner` skip হতো।

<a id="sec-8-4"></a>
### ৮.৪ Known seed domain — `--seed united.com.bd --rir-verify`

**কখন:** একটা confirmed domain আছে — সবচেয়ে কার্যকর mode।

```bash
./01-company-asset-discovery.sh -k "United Group" --alias "United Enterprises" \
  --country BD --seed united.com.bd --rir-verify --skip-ip-recon -o ./out-ub
```

**কী হবে:** `seed_pivot` seed-এর A/SPF `ip4:`/own MX-NS IP বের করে → Cymru → non-cloud ASN (`seed_asns.txt`) → RDAP block → registrant ও country মিললে `seed_ranges.tsv` → `verified_ranges.txt`। Linode-এর মতো hosting ASN ignore।

**Caveat:** ⚠️ `dig`, `dnsx`, `jq`, `curl` লাগে। ⚠️ Live RDAP/Cymru format mock-এ test হয়েছে, live-এ না — না মিললে log-এ `seed range: ... NOT promoted` / `RDAP lookup failed` দেখুন ([§১১](#sec-11))।

<a id="sec-8-5"></a>
### ৮.৫ Cloud footprint discovery — `--enrich-dns`

**কখন:** Company কোন mail/DNS/SaaS provider আর কোন নিজস্ব IP ব্যবহার করে জানতে।

```bash
./01-company-asset-discovery.sh -k "United Group" --alias "United Enterprises" \
  --seed united.com.bd --enrich-dns --enrich-max 20 --skip-ip-recon -o ./out-ub
```

**কী হবে:** PASS domain ও seed-এর জন্য `dns_footprint.tsv` (`ns`, `mx`, `spf_includes`, `spf_ip`, `txt_tokens`, `cname_classes`)।

**Caveat:** ⚠️ শুধু **PASS + seed** — বাকি candidate-এ চলে না। ⚠️ Domain সংখ্যা `--enrich-max` ছাড়ালে TTY-তে typed confirm; non-TTY-তে **skip**। ⚠️ A record-এর IP cloud কিনা এখানে classify হয় না ([৪.৮](#sec-4-8)); সেটা `seed_ips.tsv`-এ।

<a id="sec-8-6"></a>
### ৮.৬ Manual verified ranges — `--verified-ranges-file`

**কখন:** `asn_prefixes.tsv`/`seed_ranges.tsv` review করে নিজে range বেছেছেন, এবং **program scope-এ IP range probe confirmed**।

```bash
# ১) বাছাই করা CIDR (প্রতি লাইনে একটা)
cat > ranges.txt <<'EOF'
# AS140546 — APNIC inetnum, registrant matched
103.150.48.0/23
EOF

# ২) /23 = 512 IP; non-TTY-তে --confirm-count সেই সংখ্যাই
./01-company-asset-discovery.sh -k "United Group" --alias "United Enterprises" \
  --verified-ranges-file ranges.txt --only ip_recon --confirm-count 512 -o ./out-ub
```

**কী হবে:** `ranges.txt` → `verified_ranges.txt` (`<cidr>\tuser`) → typed confirm → `nmap`/`naabu`/`httpx`/`dnsx`।

**Caveat:** ⚠️ **TTY-তে** `--confirm-count` লাগে না — prompt-এ সংখ্যা type করবেন। ⚠️ পুরোনো `ip_recon` marker + non-empty `live_ips.txt` থাকলে `--only` ছাড়া resume হয়ে probe হবে না ([§১১](#sec-11))। ⚠️ ingest শুধু যোগ করে।

<a id="sec-8-7"></a>
### ৮.৭ Phase-by-phase resume — `--only <phase> --force`

**কখন:** একটা phase বদলে আবার চালাতে (যেমন নতুন `--alias` পেলেন)।

```bash
O=./out-ub
./01-company-asset-discovery.sh -k "United Group" --only seed_pivot  --seed united.com.bd --rir-verify -o $O
./01-company-asset-discovery.sh -k "United Group" --only consolidate -o $O
./01-company-asset-discovery.sh -k "United Group" --alias "United Enterprises" --country BD \
  --only verify_owner --verify-limit 40 --rir-verify -o $O
```

**কী হবে:** প্রতিটা run শুধু ওই phase + `summary`। আগের phase-এর output file থেকে input নেয়।

**Caveat:** ⚠️ `--only` নিজেই resume বন্ধ করে — `--force` যোগ না করলেও চলে। ⚠️ `--only X` পরের phase আবার চালায় না; নিজে ক্রমে চালান। ⚠️ `verify_owner` আগে `consolidate`-এর output ছাড়া অর্থহীন। ⚠️ Full run-এ `--force` সব phase আবার চালায়।

<a id="sec-8-8"></a>
### ৮.৮ Full production run — সব flag একসাথে, `--skip-ip-recon` দিয়ে শুরু

```bash
set -a; source ~/.config/recon/api_keys.env; set +a
tmux new -s ub
./01-company-asset-discovery.sh \
  -k "United Group" \
  --alias "United Enterprises" \
  --legal-name "United Enterprises & Co. Ltd." \
  --country BD \
  --seed united.com.bd \
  --rir-verify \
  --enrich-dns --enrich-max 20 \
  --from-file known_domains.txt \
  --rate 3 \
  --verify-limit 60 \
  --skip-ip-recon \
  -o ./company-discovery-united-group-bd
```

**কী হবে:** ৯টা phase-এর ৮টা (ip_recon বাদে) পুরো চলে; `summary.txt`, `keywords.txt`, `pivots.md` আসে।

**Caveat:** ⚠️ `--verify-limit 60` মানে শুধু সেরা ৬০ verify — বাকিরা অ-verified (FAIL না)। ⚠️ ip_recon পরে আলাদা: [৮.৬](#sec-8-6)।

<a id="sec-8-9"></a>
### ৮.৯ Scope-restricted environment — E2 disabled (এবং E1 পুরোপুরি বাদ দিতে চাইলে)

**ক) শুধু E2 বন্ধ:**

```bash
./01-company-asset-discovery.sh -k "Example Corp" --alias "Example Technologies" --skip-ip-recon
```

E1 (candidate-এ WHOIS/DNS/TLS) তবু চলবে।

**খ) Program candidate-এও request চায় না — শুধু passive phase:**

```bash
O=./out-passive
for p in asn free_sources paid_sources consolidate; do
  ./01-company-asset-discovery.sh -k "Example Corp" --alias "Example Technologies" --only $p -o $O
done
```

`verify_owner`, `seed_pivot`, `dns_enrich` (E1) আর `ip_recon` (E2) বাদ। এ ক্ষেত্রে কোনো candidate verify হয় না — `candidate_root_domains.txt` পুরোটাই unverified।

---

<a id="sec-9"></a>
## ৯. Consumer Workflows — Downstream Integration

> ⚠️ **সৎ সীমা:** `02`, `03`, `04`-এর script আমি দেখিনি; নিচে downstream-এর আচরণ শুধু **README ও `01`-এর output format** থেকে। প্রতিটা command আগে `--dry-run`/`--help` দিয়ে মিলিয়ে নিন।

<a id="sec-9-1"></a>
### ৯.১ 01 → 02 (subdomain recon)

README-র decision tree: *"Open Scope / company name only → `01 -k`, verify by hand, feed `verified_candidates.txt` to `02 --exact-scope`"*। `scope_exact.txt`-এর format: প্রতি লাইনে একটা host বা IP।

```bash
# ১) 01-এর verified_candidates.txt হাতে review করে নিজের list বানান
#    (01 কোনো file-ই "in_scope_domains.txt" নামে বানায় না — এটা আপনার তৈরি)
cp company-discovery-united-group-bd/verified_candidates.txt in_scope_domains.txt
$EDITOR in_scope_domains.txt          # ভুল/অনিশ্চিত domain বাদ দিন

# ২) 02-তে exact scope হিসেবে
./02-subdomain-recon.sh --exact-scope in_scope_domains.txt --dry-run
```

**candidate_fqdns.tsv → manual seed:** একটা verified root-এর অধীন সব দেখা-নাম বের করতে:

```bash
grep -v '^#' candidate_fqdns.tsv | cut -f1 \
  | grep -E '(^|\.)united-ent\.com\.bd$' >> in_scope_domains.txt
```

এরপর হাতে review। `subfinder -dL <domain-list>` ব্যবহার করতে চাইলে সেটা **subfinder-এর নিজস্ব flag** (toolkit-এর অংশ না; README-তে subfinder install করার কথা আছে) — passive, কিন্তু scope review ছাড়া চালাবেন না।

**কী পাবেন:** README অনুযায়ী `02` `recon_target/<slug>/` (`subdomains/unique.txt`, `alive_hosts.txt`, `alive_urls.txt` ...)।

**কখন fail/সমস্যা করবে:**
- `--exact-scope` file-এ root domain দিলে সম্ভবত শুধু ওই exact host (apex) scope-এ; subdomain চাইলে সেগুলোও আলাদা লাইনে লাগতে পারে — `02 --help`-এ confirm করুন।
- ⚠️ `verified_candidates.txt` খালি হলে (আপনার run-এর মতো) `02`-কে কিছুই দেওয়ার নেই — হাতে-confirmed domain দিয়ে `--seed` ব্যবহার করুন, তারপর নিজের list বানান।
- ❌ কখনো `candidate_root_domains.txt` বা `unverified_candidates.txt` সরাসরি `02`-তে দেবেন না।

<a id="sec-9-2"></a>
### ৯.২ 01 → 03 (cloud asset recon)

README: `03 -k <keyword>` (standalone) এবং `00`-এর `-k`/`--keywords-map` forward। E3 gate (`bucket_perm`): অনুমানকৃত bucket নামে anonymous list-only GET, y/N confirmation।

```bash
# keywords.txt হাতে ছেঁটে নিন (generic/homonym শব্দ বাদ), তারপর:
while IFS= read -r k; do
  ./03-cloud-asset-recon.sh -k "$k" --dry-run
done < keywords.txt
```

- **`keywords.txt` → `03 -k`:** ⚠️ ফাইলে `-k` থেকে আসা `unitedgroup`-এর মতো শব্দ থাকতে পারে যা **অন্য company-র** (AU) bucket নামেও মিলবে — E3 যেহেতু third-party-তে যায়, আগে হাতে ছাঁটুন।
- **`third_party_hosted.txt` → cloud lead:** `03`-এ সরাসরি plug হওয়ার কোনো input hook README-তে নেই; এটা আপনার পড়ার তালিকা (`unitedgroup-prod.azurewebsites.net` ধরনের নাম কোন provider-এ)।
- **`dns_footprint.tsv` → provider map:** `ns`/`mx`/`spf_includes` দেখে বুঝুন company Google/Microsoft365/Proofpoint ইত্যাদি কী ব্যবহার করে; `spf_ip` কলাম সম্ভাব্য নিজস্ব netblock — **review করে** [৮.৬](#sec-8-6)-এর `ranges.txt`-এ নিতে পারেন।

**কখন fail:** keyword খালি/অতি generic হলে `03` অর্থহীন; `03`-এর নিজস্ব preflight tool না থাকলে।

<a id="sec-9-3"></a>
### ৯.৩ 01 → 04 (archive URL)

README: `04` default mode-এ **target-এ কোনো request করে না** (`04 example.com`, "zero target requests"); `--verify` দিলে target traffic।

```bash
./04-archive-url-recon.sh united-ent.com.bd        # verified_candidates.txt-এর একটা domain
```

- **`verified_candidates.txt` → `04 <domain>`:** প্রতিটা domain-এ আলাদা run।
- **`seed_related_roots.txt` → domain list বাড়ান:** এগুলো **unverified**; archive mining passive হলেও আগে হাতে দেখুন কোনটা সত্যিই company-র।

**কখন fail:** archive-এ domain-এর history না থাকলে খালি; `--verify` যোগ করলে scope-confirm লাগবে (README table)।

<a id="sec-9-4"></a>
### ৯.৪ 01 → manual (human review)

| File | কী করবেন |
| --- | --- |
| `pivots.md` | Shodan/Netlas/Censys query নিজে চালান; ফলাফল **নতুন seed/alias** হিসেবে আবার `01`-এ দিন। কখনো script execute করে না |
| `verification_evidence.tsv` | PASS/PARTIAL-এর পেছনের আসল মান: `whois_org`, `tls_org`, `ip`, `asn_leg`, `range` — "কেন এই verdict" এখানে |
| `seed_corroboration.tsv` | Seed-এর সাথে shared IP/range/SAN/email-এর tag; shared Linode IP-র মতো সংযোগ **proof না**, lead |
| `asn_enriched.tsv` | `reason` column: `name`, `country`, `email_in_verified` |
| `rejected_candidates.tsv` | কী কেন বাদ গেছে (false negative অডিট) |

<a id="sec-9-5"></a>
### ৯.৫ 01 → ip_recon (01-এর ভেতরেই)

```text
seed_pivot ──(RDAP registrant + country match)──▶ seed_ranges.tsv ─┐
asn + verify_owner (ASN org match) ──────────────▶ network_ranges ──┼─▶ verified_ranges.txt ─▶ ip_recon (E2)
--verified-ranges-file (আপনার confirm করা) ─────────────────────────┘      typed confirm + --ip-max
```

- Override: `--verified-ranges-file` ([৮.৬](#sec-8-6))।
- Block করা: `--skip-ip-recon`।
- **Edge:** IPv6 বাদ; মোট IP > `--ip-max` → hard-fail; ICMP block করা host miss।

---

<a id="sec-10"></a>
## ১০. Real-World Example — United Group BD

> ⚠️ **কী যাচাই হয়েছে, কী না:** আপনার আসল run **v1.1.0**-এ হয়েছিল (৫১১ নাম, ২৭১ root, ০ PASS)। v1.2.0-এর behavior নিচে mock harness-এ test হয়েছে; live Cymru/RDAP/amass response আলাদা হতে পারে। প্রতিটা expected output-এ চিহ্ন: ✅ কোড ও test অনুযায়ী প্রত্যাশিত, ⚠️ live data-নির্ভর, ❌ আপনার spec-এর সাথে মেলে না।

<a id="sec-10-1"></a>
### ১০.১ Setup

| Item | মান | সূত্র |
| --- | --- | --- |
| Legal entity | United Enterprises & Co. Ltd. | আপনার APNIC WHOIS findings |
| Brand/`-k` | `United Group` (generic-only → `--alias` বাধ্যতামূলক) | `GENERIC_SET`-এ `united` |
| ASN (BD) | AS140546 | আপনার APNIC WHOIS (origin) |
| Range | 103.150.48.0/23 (inetnum 103.150.48.0 – 103.150.49.255) | APNIC WHOIS |
| Website | `united.com.bd` → 172.104.35.212, Linode **AS63949** | real run-এর `seed_fingerprints.json` |
| Website TLS | DV cert (CN মাত্র, `O=` নেই) | real run |
| DNS host | NS `dns1/2.sambd.net` (WHOIS org: Samonline) | real run |
| SPF | `v=spf1 +mx +ip4:103.150.48.77 +ip4:103.150.48.4 +ip4:103.150.48.93 +ip4:103.150.48.11 ~all` | real run |
| MX | `filter.united.com.bd` | real run |

<a id="sec-10-2"></a>
### ১০.২ Run

```bash
./01-company-asset-discovery.sh \
  -k "United Group" \
  --alias "United Enterprises" \
  --legal-name "United Enterprises & Co. Ltd." \
  --country BD \
  --seed united.com.bd \
  --rir-verify \
  --enrich-dns \
  --skip-ip-recon
```

<a id="sec-10-3"></a>
### ১০.৩ Phase-by-phase walkthrough

1. **`asn`:** তিনটা নামে (`United Group`, `United Enterprises`, `United Enterprises & Co. Ltd.`) search। আপনার real run-এ (`-k` একা) শুধু `AS134178` (AU) এসেছিল। alias-নামে `amass` BD ASN আনবে কিনা live না দেখে বলা যায় না — **এটার ওপর নির্ভর করবেন না**; আসল ভরসা `seed_pivot`।
2. **`free_sources`:** `q=United Group` + `O=United Enterprises & Co. Ltd.`। Real run-এ ৫১১ নাম (পাঁচ দেশের)। `O=` কিছু যোগ করল কিনা `logs/01.run.log`-এ দেখুন (`crt.sh organisation query ... merged` বা `returned nothing usable`)।
3. **`paid_sources`:** শুধু `-k "United Group"` দিয়ে। Real run-এ ১৬ domain, তার মধ্যে GitHub থেকে আসা noise (`bloomberg.com`, `cnn.com`...)। v1.2.0-এ GitHub gate এগুলো ফেলবে।
4. **`seed_pivot` (মূল ধাপ):**
   - Seed `united.com.bd` → DNS, WHOIS (খালি — `.bd`/redacted), TLS (DV, SAN `united.com.bd`, `www.united.com.bd`)।
   - Infrastructure IP: A → `172.104.35.212`; SPF → `103.150.48.77/.4/.93/.11`; own MX `filter.united.com.bd` → resolve।
   - Cymru: `172.104.35.212` → AS63949 → `asn_provider` table-এ Linode → **class `hosting:linode`, ignore**। `103.150.48.x` → AS140546 → table-এ নেই → class `other` → `seed_asns.txt`।
   - `--rir-verify`: `103.150.48.77`-এর জন্য RDAP → block `103.150.48.0 – 103.150.49.255` → registrant `United Enterprises & CO Ltd.` → AND rule-এ alias `United Enterprises` মেলে ✅ → country `BD` = `--country BD` ✅ → `/23` ≥ `/16` সীমা ✅ → **promoted**। বাকি তিন SPF IP ওই block-এর ভেতরে, তাই আর RDAP lookup হয় না।
   - `sambd.net` (NS provider) → `seed_providers.txt`, candidate না।
5. **`consolidate`:** ~২৭১ root। `united.com.bd` seed হিসেবে pool-এ।
6. **`verify_owner`:** seed-সহ সবাই মাপা। `united.com.bd`: WHOIS blank, DV cert, Linode → **FAIL** (real run-ও তাই)। `rir_enrich_step`: `AS134178` → `country=MISMATCH(AU!=BD)`; `AS140546` → `name=yes;country=ok` (live RDAP সঠিক হলে)। `verified_ranges.txt` = seed range।
7. **`ip_recon`:** skipped (`--skip-ip-recon`)।
8. **`dns_enrich`:** `united.com.bd`-এর footprint।
9. **`summary`:** `summary.txt`, `keywords.txt`, `pivots.md`।

<a id="sec-10-4"></a>
### ১০.৪ Expected outputs — এবং আপনার spec-এর সাথে পার্থক্য

**✅ `seed_asns.txt`**

```text
AS140546	united.com.bd	BD
```

**⚠️ `seed_ranges.tsv`** (live RDAP registrant `fn` ঠিক থাকলে; `ip` column প্রথম lookup-হওয়া SPF IP)

```text
103.150.48.0/23	AS140546	103.150.48.77	United Enterprises & CO Ltd.	BD	rdap-ip:registrant-match
```

> আপনার findings এসেছিল APNIC **WHOIS** থেকে। Script ব্যবহার করে **RDAP** (`rdap.org/ip/...`) — registrant entity-র কাঠামো আলাদা হতে পারে। না মিললে log-এ `registrant does not match -> NOT promoted` বা `RDAP for <ip> had no address range`।

**✅/⚠️ `verified_ranges.txt`** (উপরেরটা promote হলে)

```text
103.150.48.0/23	AS140546
```

**❌ `verified_candidates.txt` — spec-এর `unitedpowerbd.com`, `uiu.ac.bd` প্রত্যাশা মেলে না**

- `unitedpowerbd.com`: real evidence অনুযায়ী IP `172.104.35.212` — seed-এর **Linode IP, `/23`-এ না** → ASN leg `no`; WHOIS-এ org নেই (শুধু country BD, email gmail) → **FAIL**। তবে `seed_corroboration.tsv`-এ `shares_ip_with_seed=yes` সারি আসবে — **review-এর lead**, PASS না।
- `uiu.ac.bd`: `.bd` ccTLD ছাড়া company-র সাথে কোনো evidence নেই (সম্ভবত অন্য প্রতিষ্ঠান) → FAIL। হাতে যাচাই ছাড়া ধরে নেবেন না।
- বাস্তবে `verified_candidates.txt` **খালি বা খুব ছোট** হওয়াই স্বাভাবিক: PASS-এ দুটো leg লাগে, আর এই company-র domain-এ WHOIS ও cert দুটোই প্রায়ই খালি। যদি কোনো candidate `/23`-এ resolve করে তবে সে **PARTIAL** (`asn;`) হবে এবং `unverified_candidates.txt`-এ থাকবে।

**❌ `dns_footprint.tsv` — spec-এর "cloudflare google ..." real data-র সাথে মেলে না।** Real data অনুযায়ী:

```text
domain	ns	mx	spf_includes	spf_ip	txt_tokens	cname_classes
united.com.bd	other:sambd.net	self	-	103.150.48.77,103.150.48.4,103.150.48.93,103.150.48.11	-	-
```

NS বাইরের (`other:sambd.net`), MX নিজের (`self`), SPF-এ কোনো `include:` নেই — শুধু চারটা নিজস্ব `ip4:`। এটাই "on-prem mail gateway" এর শক্ত ইঙ্গিত।

<a id="sec-10-5"></a>
### ১০.৫ কেন এমন হলো — যুক্তি

| প্রশ্ন | উত্তর (code-ভিত্তিক) |
| --- | --- |
| **কেন AS134178 (AU) reject?** | নাম-search থেকে এসেছিল। RDAP holder `United Group Limited`, country `AU` ≠ `--country BD` → `country=MISMATCH(AU!=BD)`; `verified_ranges` তৈরির সময় `country_conflict` তাকে বাদ দেয় (`verified_ranges: ... excluded: RIR country AU != BD`)। তাছাড়া `-k` generic-only বলে `org_matches_company` নিজেই false |
| **কেন AS140546 (BD) promote?** | নাম-search-এ না, **seed-এর নিজের SPF IP** থেকে এসেছে (human anchor); আলাদা channel (RIR-এর RDAP) বলছে registrant মেলে; country সমান; block `/16`-এর ছোট। চারটা শর্ত একসাথে ([২.৮](#sec-2-8)) |
| **কেন `united.com.bd` (Linode) `third_party_hosted.txt`-এ নেই?** | ঐ file hostname-**suffix** ভিত্তিক (`shared_platform_of`: `azurewebsites.net`, `herokuapp.com`...) — `united.com.bd` এমন suffix-এ না। "IP-to-cloud classifier নেই" কথাটা পুরো ঠিক না: একটা ছোট **ASN table** (`asn_provider`) আছে এবং সেটাই `seed_ips.tsv`-এ `hosting:linode` লেখে; কিন্তু সেই class `third_party_hosted.txt`-এ **feed হয় না**। অর্থাৎ Linode-তে থাকা তথ্য আছে — শুধু `seed_ips.tsv`-এ |
| **কেন seed নিজেই FAIL?** | WHOIS `.bd`-তে blank, cert DV (`O=` নেই), IP Linode — তিন leg-ই শূন্য; seed শুধু anchor, verdict-এ ছাড় নেই |


---

<a id="sec-11"></a>
## ১১. Troubleshooting

সব log line `logs/01.run.log`-এ থাকে (`-q` দিলেও)। খুঁজতে: `grep -nE 'WARN|\[!\]|skipping|NOT promoted' logs/01.run.log`। (Console-এ `[!]` prefix হলো `warn`।)

| # | Symptom | Log line (যা খুঁজবেন) | Root cause | Fix | Verification |
| --- | --- | --- | --- | --- | --- |
| 1 | **০ PASS / `verified_candidates.txt` খালি** | `verify_owner: 0 PASS, 271 unverified, 0 verified ranges` | তিন leg-ই শূন্য: WHOIS org redacted/`.bd` format; cert DV (`O=` নেই); domain cloud-এ (ASN leg ব্যর্থ)। অথবা নাম unmatchable (#3)। `--country` জানা mismatch evidence বাদ দেয় | `verification_evidence.tsv` পড়ুন; `--alias`/`--legal-name`; `--seed ... --rir-verify` (range → ASN leg); PARTIAL গুলো `seed_corroboration.tsv` দিয়ে হাতে দেখুন। **PASS-এর threshold কমানোর কোনো flag নেই** (2-of-3 কোডে fixed) | `awk -F'\t' 'NR>1 && ($2!="-"\|\|$5!="-")' verification_evidence.tsv`; `grep -c PARTIAL unverified_candidates.txt` |
| 2 | `ip_recon` skip: no verified ranges | `no verified ranges; skipping ip_recon` | `verified_ranges.txt` খালি: ASN org alias-এর সাথে মেলেনি; `seed_ranges.tsv` খালি; country conflict-এ ASN বাদ; `verify_owner` skip | `--seed <domain> --rir-verify`; বা `asn_prefixes.tsv` থেকে বেছে `--verified-ranges-file` | `wc -l verified_ranges.txt seed_ranges.tsv` |
| 3 | **Generic-only name** — `verify_owner` skip | `verify_owner: 'United Group' has no distinctive token (all tokens generic/short), so no WHOIS/TLS/ASN match is possible; skipping E1 probes. Re-run with --alias ...` (আর `asn: ... has no distinctive token ...`) | `norm_tokens` suffix `group` কাটে → `united` ∈ `GENERIC_SET` → distinctive token শূন্য। ⚠️ এই branch `verified_candidates.txt` ও `unverified_candidates.txt` **খালি করে দেয়** | `--alias "United Enterprises"` (বা `--legal-name`); আগের ফল রাখতে চাইলে আগে file backup | `./01-... -k "United Group" --dry-run` → `WARNING: ... no distinctive token`; `--selftest` |
| 4 | crt.sh down / retry | `crt.sh attempt 1/3 failed (HTTP 502)` … `crt.sh unavailable: 0 domains here does NOT mean none exist. Phase NOT marked done; re-run later.` | crt.sh timeout/rate/5xx; ৩ বার চেষ্টা (১০s, ২০s sleep) | কিছুক্ষণ পরে `--only free_sources`, তারপর `--only consolidate` ও পরের phase | `wc -l raw/crtsh.tsv`; `ls logs/01.free_sources.done` (সফল হলে থাকবে) |
| 5 | API key set নেই | `Shodan skipped (SHODAN_API_KEY unset or curl/jq missing)` (সংশ্লিষ্ট source-এর নামে) | env variable `export` করা নেই, বা `curl`/`jq` নেই | `set -a; source ~/.config/recon/api_keys.env; set +a` | `[ -n "$SHODAN_API_KEY" ] && echo set`; `--dry-run`-এ `(key set)` |
| 6 | `--ip-max` exceeded | `ip_recon: 65536 IPs exceeds --ip-max 4096; raise --ip-max or narrow ranges (phase hard-fails)` — শেষে **exit 1** | Verified range-এর unique IPv4 সীমার বেশি (যেমন পুরো `/16`) | Range ছোট করুন: `verified_ranges.txt` সম্পাদনা (ingest কখনো মোছে না), তারপর `--only ip_recon`। অন্ধভাবে `--ip-max` বাড়াবেন না | log: `verified ranges cover N unique IPv4 address(es)` |
| 7 | Typed confirmation fail | non-TTY: `non-interactive stdin: typed confirmation required (expected '512'); pass --confirm-count` (exit 2); ভুল সংখ্যা: `--confirm-count '500' does not match the required answer '512'`; TTY ভুল: `ip_recon not confirmed; skipping` | `confirm_typed` ঠিক সংখ্যা চায়, `--yes` কখনো skip করে না | log-এর `verified ranges cover 512 ...` থেকে হুবহু সংখ্যা দিন | পুনরায় `--only ip_recon --confirm-count 512` |
| 8 | `seed_ranges.tsv` খালি | `seed range: <ip> sits in <start>-<end> held by '<x>' (<cc>); registrant does not match -> NOT promoted` / `seed range: <ip> block country '<cc>' != BD -> NOT promoted` / `seed range: <cidr> is larger than /16 -> NOT promoted` / `seed range: RDAP lookup failed for <ip>` / `seed range: RDAP for <ip> had no address range` | `--rir-verify` ভুলে গেছেন; বা IP cloud class (lookup হয় না); registrant নাম alias-এর সাথে না মেলা; country অমিল; block `/16`-এর বড়; RDAP কাঠামো আলাদা; `dig` নেই | কারণ অনুযায়ী: flag যোগ, `--alias` ঠিক করুন, RDAP হাতে দেখুন | `cat seed_ips.tsv` (class); `curl -sL https://rdap.org/ip/<ip> \| jq '.startAddress,.endAddress,.country,(.entities[]\|select(.roles[]?=="registrant")\|.vcardArray[1][]\|select(.[0]=="fn")\|.[3])'` |
| 9 | RIR mismatch → ASN rejected | `verified_ranges: <cidr> (<AS>) excluded: RIR country AU != BD`; `asn_enriched.tsv`-এ `country=MISMATCH(AU!=BD)` | `--country` ও RDAP country আলাদা — AU company-র ASN (এটাই উদ্দেশ্য) | আপনার `--country` ভুল না হলে কিছু করার নেই। ভুল হলে ঠিক করে `--only verify_owner --rir-verify` | `awk -F'\t' '{print $1,$3,$9}' asn_enriched.tsv` |
| 10 | External API format mismatch | কোনো error নেই — `raw/netlas.txt`, `raw/pivot_*.txt` খালি অথচ key set | Endpoint/field নাম বদলেছে (Netlas schema, IntelX flow, Chaos format, crt.sh `O=`, Censys legacy API)। raw `curl` stderr ছাড়া আলাদা log নেই; এই অংশগুলো "best effort", live-এ test হয়নি | হাতে `curl` চালিয়ে JSON দেখুন; `NETLAS_QUERY` override; দরকারে `jq` filter বদলান | `curl -s -H "X-API-Key: $NETLAS_API_KEY" "https://app.netlas.io/api/responses/?q=...&start=0" \| jq 'keys'` |
| 11 | `--verified-ranges-file` + resume | `[=] resuming: ip_recon (output exists)` অথচ নতুন range probe হয়নি | Ingest resume-check-এর **আগে** চলে (range `verified_ranges.txt`-এ ঢোকে), কিন্তু marker + non-empty `live_ips.txt` থাকায় phase early-return | `--only ip_recon` (বা `--force`) দিন; বা `rm logs/01.ip_recon.done` | log-এ `verified ranges cover N unique IPv4` আসবে |
| 12 | প্রায় সব সারিতে `tls=skip` | `verification_report.tsv`-এর `tls` column | **Bug না:** `n=0` হলে বা domain resolve না হলে TLS handshake অর্থহীন, তাই skip (target-facing request কমে) | কিছু করার নেই; TLS evidence চাইলে নির্দিষ্ট domain হাতে `openssl s_client` | `awk -F'\t' '{c[$3]++} END{for(k in c)print k,c[k]}' verification_report.tsv` |
| 13 | WHOIS noise: `fgets: Connection reset by peer`, `Timeout.` | `logs/01.run.log`-এর stderr অংশে | Registry WHOIS server throttle করছে; fail হলে ওই leg `no` | `--rate` কমান; `--verify-limit` দিয়ে সংখ্যা কমান | `grep -c 'Connection reset' logs/01.run.log` |
| 14 | `dns_enrich` skip | `dns_enrich: 61 domains > --enrich-max 50 and no TTY for confirmation; skipping (raise --enrich-max)` | non-TTY-তে typed confirm সম্ভব না (এখানে die করে না, শুধু skip) | `--enrich-max` প্রয়োজনমতো বাড়ান (domain সংখ্যা জেনে) | `wc -l dns_footprint.tsv` |
| 15 | Tool অনুপস্থিত | `nmap missing; cannot ping-sweep verified ranges` / `Team Cymru ASN lookups need dig; seed IPs will not be mapped to ASNs` / `seed DNS records skipped (dnsx missing or failed)` / `dns_enrich needs dnsx + jq` | `have` check ব্যর্থ — script abort করে না, ওই অংশ skip | tool install (README §2-এর install block: `sudo apt install jq whois openssl curl` আর `go install ...`) | `command -v dnsx dig nmap naabu httpx jq` |
| 16 | `paid_sources` প্রতিবার আবার চলে | `resuming` লাইন আসে না | `paid_source_domains.txt` খালি (key নেই) → `resume_ok` non-empty output চায় | key দিন, বা উপেক্ষা করুন (সব skip হয়, সস্তা) | `wc -c paid_source_domains.txt` |

---

<a id="sec-12"></a>
## ১২. Best Practices

**✅ করুন:**

- ✅ **নতুন target-এ সবসময় `--dry-run` আগে।** Plan, key status, `no distinctive token` warning — সব zero network-এ দেখা যায়।
- ✅ **নামে distinctive token না থাকলে `--alias`।** নইলে `verify_owner` skip হবে এবং আগের verified file খালি হয়ে যেতে পারে ([§১১ #3](#sec-11))।
- ✅ **Name collision সম্ভব হলে `--country`।** আর `--country BD`, `Bangladesh` না।
- ✅ **হাতে confirmed domain থাকলে `--seed`।** নাম-search যেটা খুঁজে পায় না, seed-এর DNS সেটা দেয় (SPF `ip4:` → ASN)।
- ✅ **`seed_ranges.tsv` auto-promotion চাইলে `--rir-verify`** — নইলে ফাইল খালি থাকবে।
- ✅ **Program scope IP range probe করতে দেয় নিশ্চিত না হওয়া পর্যন্ত `--skip-ip-recon`।**
- ✅ **Downstream-এ দেওয়ার আগে `verification_evidence.tsv` আর `seed_corroboration.tsv` হাতে পড়ুন।**
- ✅ **API key `~/.config/recon/api_keys.env`-এ, `chmod 600`**, আর `set -a; source ...; set +a`।
- ✅ একই `-o` ব্যবহার করুন — resume marker ও `--only` ওই dir-এর উপর নির্ভর করে।
- ✅ `--rate` conservative রাখুন (default `2`); WHOIS reset দেখলে কমান।

**❌ করবেন না:**

- ❌ **`verified_candidates.txt` অন্ধভাবে বিশ্বাস করা** — "PASS is heuristic"। দুটো leg একই নাম-মেলানো function ব্যবহার করে।
- ❌ **Program scope check ছাড়া `ip_recon` চালানো** — এটা E2, আসল active probing।
- ❌ **নতুন target-এ `--dry-run` বাদ দেওয়া।**
- ❌ **Range না কমিয়ে `--ip-max` বাড়ানো।** আগে `verified_ranges.txt` ছাঁটুন।
- ❌ **`candidate_root_domains.txt` / `unverified_candidates.txt`-কে scope বানানো** — এগুলো noisy pool।
- ❌ **`keywords.txt` না ছেঁটে `03`-এ দেওয়া** — `unitedgroup`-এর মতো শব্দ অন্য company-র bucket-ও মিলিয়ে ফেলবে।
- ❌ **`seed_related_roots.txt`-কে verified ভাবা** — তারা সবসময় unverified।

---

<a id="sec-13"></a>
## ১৩. Cheat Sheet

<a id="sec-13-1"></a>
### ১৩.১ Minimum command

```bash
./01-company-asset-discovery.sh -k "<Company>" --alias "<Legal/Brand name>" --dry-run   # আগে
./01-company-asset-discovery.sh -k "<Company>" --alias "<Legal/Brand name>" --skip-ip-recon
```

<a id="sec-13-2"></a>
### ১৩.২ Common flag combos

| লক্ষ্য | Flags |
| --- | --- |
| Plan দেখা | `--dry-run` |
| Open scope, নামই সব | `-k "X" --alias "Y" --skip-ip-recon` |
| Name collision | `-k "X" --alias "Y" --country BD --skip-ip-recon` |
| Seed থেকে infrastructure | `--seed domain.tld --rir-verify --skip-ip-recon` |
| Cloud/mail footprint | `--seed domain.tld --enrich-dns --enrich-max 20` |
| Review-করা range probe | `--verified-ranges-file ranges.txt --only ip_recon [--confirm-count N]` |
| Passive only (E1/E2 নেই) | `--only asn`, `--only free_sources`, `--only paid_sources`, `--only consolidate` |
| বড় pool দ্রুত | `--verify-limit 40 --rate 3` |
| Resume | `--only <phase>` (full run-এ `--force`) |

<a id="sec-13-3"></a>
### ১৩.৩ Run-এর পর কোন file দেখবেন

| ক্রম | File | কী দেখবেন |
| --- | --- | --- |
| ১ | `summary.txt` | মোট সংখ্যা |
| ২ | `logs/01.run.log` | warning/skip কারণ |
| ৩ | `seed_asns.txt`, `seed_ips.tsv` | non-cloud ASN আর IP class |
| ৪ | `seed_ranges.tsv`, `verified_ranges.txt` | promoted range |
| ৫ | `asn_enriched.tsv` | `reason` (`name`, `country`, `email`) |
| ৬ | `verification_report.tsv` + `verification_evidence.tsv` | কেন PASS/PARTIAL/FAIL |
| ৭ | `seed_corroboration.tsv` | shared IP/range/SAN/email lead |
| ৮ | `verified_candidates.txt`, `unverified_candidates.txt` | heuristic ফল (PARTIAL আগে) |
| ৯ | `rejected_candidates.tsv`, `third_party_hosted.txt` | কী বাদ গেল, cloud lead |
| ১০ | `dns_footprint.tsv`, `keywords.txt`, `pivots.md` | downstream input |

<a id="sec-13-4"></a>
### ১৩.৪ Decision tree

```text
নতুন target
   │
   ▼
--dry-run ──▶ "no distinctive token" warning?
   │              ├─ হ্যাঁ ──▶ --alias / --legal-name যোগ করে আবার --dry-run
   │              └─ না
   ▼
হাতে confirmed domain আছে?
   ├─ হ্যাঁ ──▶ --only seed_pivot --seed X --rir-verify --country CC --skip-ip-recon
   │              │
   │              ▼
   │          seed_asns.txt-এ non-cloud ASN আছে?
   │              ├─ না ──▶ seed_ips.tsv-এর class দেখুন (সব cloud?) / dig,dnsx আছে? / log-এ "NOT promoted"
   │              └─ হ্যাঁ ──▶ seed_ranges.tsv ও verified_ranges.txt দেখুন
   └─ না ──▶ (শুধু নাম-search; সীমা মেনে নিন)
   ▼
Full run (--skip-ip-recon সহ)
   │
   ▼
review: verification_evidence.tsv, seed_corroboration.tsv, asn_enriched.tsv
   │
   ▼
IP range probe-এর scope confirmed?
   ├─ না ──▶ --skip-ip-recon রাখুন
   └─ হ্যাঁ ──▶ ranges.txt বানিয়ে --verified-ranges-file ... --only ip_recon (typed confirm)
   │
   ▼
হাতে confirmed list ──▶ 02 --exact-scope │ 04 <domain> │ 03 -k <ছাঁটা keyword> │ pivots.md নিজে চালান
```