# Recon Toolkit — Operation Guide (02 · 04 · reconlib)

> এই গাইডের সব flag, env var, phase নাম, path আর log লাইন সোর্স ফাইল (`02-subdomain-recon.sh` v2.1.0 আপডেট করা সংস্করণ, `04-archive-url-recon.sh` v2.0.0, `reconlib.sh` v2.0.0) থেকে নেওয়া।
> সোর্সে যেটা নেই, সেখানে `[সোর্স যাচাই করুন]` লেখা আছে। সেগুলোর তালিকা শেষে `## যাচাই বাকি` অংশে।
> শুধু সেই program-এ চালান যেখানে আপনি join করেছেন এবং asset in-scope।

---

## ০. এক নজরে — Day-1 order

নতুন target-এ প্রথমবার নিয়ম একটাই: **আগে 04 (passive), তারপর 02 (active)**।

নিচের ছয় ধাপ ওপর থেকে নিচে চালান। নিজের target হলে `weekmate.in` আর `blog.weekmate.in` (out-of-scope host) বদলে নিন।

```bash
# ধাপ ১ — working directory (নতুন terminal খুললেই আগে এটা)
cd /run/media/rishan/D0/BUG-BOUNTY/EMON

# ধাপ ২ — output folder-এর shortcut ($R)
export R=recon_target/wild.weekmate.in

# ধাপ ৩ — tmux session শুরু (terminal বন্ধ হলেও কাজ চলবে)
tmux new -s recon

# ধাপ ৪ — Script 04: passive archive (target-এ কোনো request যায় না)
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in -x 'blog.weekmate.in' weekmate.in

# ধাপ ৫ — Script 02 প্রথম pass: screenshot (-s) আর port scan (-p) বাদ
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' -s -p '*.weekmate.in'

# ধাপ ৬ — Script 02 পুরো run: আগের phase skip হবে, শুধু screens/ports/nmap চলবে
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' '*.weekmate.in'
```

বদলানোর জায়গা:

- `weekmate.in` → আপনার target
- `wild.weekmate.in` → `wild.<আপনার target>`
- `-x 'blog.weekmate.in'` → program-এর out-of-scope host (না থাকলে পুরো `-x ...` অংশ মুছে দিন)

> **মনে রাখুন:**
> 1. 02-এর target সবসময় quote-এ দিন: `'*.weekmate.in'`। Quote না দিলে shell `*` নিজে expand করে ফেলে।
> 2. 02 শুরুতে `Proceed? [y/N]` জিজ্ঞেস করবে। `y` লিখে Enter দিন (অথবা `--yes` দিন)।

tmux থেকে বের হতে: `Ctrl+b` চেপে ছেড়ে দিয়ে `d` চাপুন। আবার ঢুকতে:

```bash
tmux attach -t recon
```

**কাজ শেষ হয়েছে কীভাবে বুঝবেন:** `logs/` folder-এ `.done` marker ফাইল থাকবে আর summary পড়া যাবে।

```bash
for f in $R/logs/*.done; do echo $(basename $f) $(cat $f); done
cat $R/summaries/04.summary.txt
cat $R/summaries/02.summary.txt
```

```text
04.collect.done 2026-12-05 10:20:31
02.subs.done 2026-12-05 10:41:12
02.probe_1.done 2026-12-05 10:44:03
```

(তারিখ ও সময় উদাহরণ। `02.summary.txt` পড়ার নিয়ম §৪.৮-এ।)

কিছু ভেঙে গেলে **§৭ (Failure recovery)** দেখুন। বেশিরভাগ সময় সমাধান একটাই: **একই কমান্ড আবার চালান**।

---

## ১. Environment setup

### ১.১ Directory, `$R` আর tmux

প্রতিবার নতুন terminal বা tmux window খুললে এই দুই লাইন আগে চালান:

```bash
cd /run/media/rishan/D0/BUG-BOUNTY/EMON
export R=recon_target/wild.weekmate.in
```

Target বদলালে শুধু `wild.weekmate.in` অংশ বদলান। `$R` একটা relative path, তাই `cd` না করলে কাজ করবে না।

| কাজ | কমান্ড |
| --- | --- |
| নতুন session | `tmux new -s recon` |
| detach (কাজ চলতে থাকবে) | `Ctrl+b` তারপর `d` |
| আবার attach | `tmux attach -t recon` |
| session-এর তালিকা | `tmux ls` |
| নতুন window (একটা আটকে গেলে) | `Ctrl+b` তারপর `c` |

### ১.২ Drive ঠিক আছে কি না দেখা

External drive (`/run/media/rishan/D0/`) run-এর মাঝে hang করতে পারে বা খুলে যেতে পারে। সন্দেহ হলে আগে এটা চালান:

```bash
timeout 5 ls $R >/dev/null && echo "drive OK" || echo "drive HUNG"
```

```text
drive OK
```

`drive HUNG` এলে এই ধাপগুলো করুন:

1. চলতে থাকা script-এ `Ctrl+C` দিন।
2. Drive-এর বাইরে চলে যান (`cd ~`)।
3. Drive mount আছে কি না দেখুন, না থাকলে আবার mount করুন।
4. আবার `cd` করে আগের কমান্ডটাই চালান। যে phase শেষ হয়েছিল সেটা skip হবে।

```bash
cd ~
findmnt /run/media/rishan/D0 || echo "not mounted"
lsblk -f
udisksctl mount -b /dev/sdX1
cd /run/media/rishan/D0/BUG-BOUNTY/EMON && export R=recon_target/wild.weekmate.in
```

এগুলো Ubuntu-র সাধারণ কমান্ড, toolkit-এর অংশ না। `/dev/sdX1` জায়গায় আপনার drive-এর নাম বসান (`lsblk -f` দেখালে পাবেন)।

### ১.৩ Marker দেখা

একটা phase সফলভাবে শেষ হলে `logs/<NN>.<phase>.done` ফাইল তৈরি হয়। ফাইলের ভেতরে শেষ হওয়ার সময় লেখা থাকে।

```bash
for f in $R/logs/*.done; do echo $(basename $f) $(cat $f); done
```

```text
02.subs.done 2026-12-05 10:41:12
02.probe_1.done 2026-12-05 10:44:03
```

যে phase-এর marker নেই, সেটা এখনও শেষ হয়নি, অথবা skip হয়েছে। `logs/.02.probe_sig` নামে একটা লুকানো ফাইলও থাকে। এটা marker না, httpx-এর cache (§৪.৩)।

### ১.৪ Log দেখা

```bash
tail -n 20 $R/logs/02.run.log
grep -E '\[!\]|\[x\]' $R/logs/02.run.log | tail -20
```

04-এর log দেখতে `02` বদলে `04` লিখুন (`$R/logs/04.run.log`)। `[!]` মানে warning, `[x]` মানে error।

```text
[10:44:03] probe_1: 42 alive URLs on 31 hosts
[10:44:03] # ---- Phase: permute ----
```

---

## ২. reconlib.sh — shared foundation

`reconlib.sh` একটা library। 02 আর 04 দুটোই এটাকে `source` করে। এটা সরাসরি চালানোর জিনিস না। শুধু নিজের test চালানো যায়:

```bash
bash reconlib.sh --selftest
```

```text
reconlib.sh selftest: ALL PASS
```

`FAILURES ABOVE` এলে ওপরের `FAIL:` লাইনগুলো পড়ুন।

### ২.১ Scope mode: exact / regex / CIDR

Script নিজেই ঠিক করে কোন mode চলবে:

| Mode | কখন হয় | Host in-scope কীভাবে ঠিক হয় |
| --- | --- | --- |
| `exact` | `--exact-scope <file>` দিলে, অথবা output folder-এ `scope_exact.txt` থাকলে (এই ফাইল থাকলে আগে এটাই ধরা হয়, সাথে warning আসে) | Host অবশ্যই ফাইলের তালিকায় থাকতে হবে |
| `regex` | ফাইল নেই এবং target একটা ঠিকঠাক hostname (সাধারণ ক্ষেত্র: `weekmate.in`) | `scope_setup_regex` একটা anchored ERE বানায়। Apex আর যেকোনো depth-এর subdomain মেলে। চাইলে wildcard glob (`api-*.weekmate.in`) দিয়ে আরও ছোট করা যায় |
| `cidr` | শুধু 02, target IP বা CIDR হলে | Host IPv4 হতে হবে আর range-এর ভেতরে থাকতে হবে |

**`-x` দিয়ে বাদ দেওয়া:** যেকোনো mode-এ `host_in_scope` শেষে `exclude_match` চালায়। `-x` তিন রকম হতে পারে:

- domain glob: `'*.internal.weekmate.in'`
- একটা নির্দিষ্ট host বা IP: `'blog.weekmate.in'`
- CIDR (শুধু IP host-এর জন্য)

মিলে গেলে host বাদ।

**তিনটা function যা সিদ্ধান্ত নেয়:**

- `host_in_scope <host>`: একটা host in-scope হলে 0, না হলে 1 দেয়।
- `scope_filter`: hostname-এর তালিকা থেকে শুধু in-scope গুলো রাখে।
- `url_scope_filter`: URL-এর তালিকা থেকে শুধু in-scope host-এর URL রাখে।

কোনো script না চালিয়েই scope পরীক্ষা করা যায় (`EMON` folder-এ থাকতে হবে, `weekmate.in` বদলে নিন):

```bash
# demo: load reconlib into a shell, set regex scope, test a host
( . ./reconlib.sh; scope_setup_regex "weekmate.in"; host_in_scope "api.weekmate.in" && echo IN_SCOPE || echo OUT )
```

```text
IN_SCOPE
```

আরও কয়েকটা পরীক্ষা:

```bash
# notweekmate.in অবশ্যই OUT হবে (নামের শেষ মিললেই in-scope না)
( . ./reconlib.sh; scope_setup_regex "weekmate.in"; host_in_scope "notweekmate.in" && echo IN_SCOPE || echo OUT )

# -x দিয়ে বাদ দেওয়া host OUT হবে
( . ./reconlib.sh; scope_setup_regex "weekmate.in"; EXCLUDE_PATTERNS=("blog.weekmate.in"); host_in_scope "blog.weekmate.in" && echo IN_SCOPE || echo OUT )

# wildcard দিয়ে ছোট করা: শুধু api-* মিলবে, www মিলবে না
( . ./reconlib.sh; scope_setup_regex "weekmate.in" "api-*.weekmate.in"; host_in_scope "www.weekmate.in" && echo IN_SCOPE || echo OUT )

# URL-এর তালিকা ছাঁকা
printf '%s\n' 'https://api.weekmate.in/v1' 'https://evil.com/x' | ( . ./reconlib.sh; scope_setup_regex "weekmate.in"; url_scope_filter )
```

```text
OUT
OUT
OUT
https://api.weekmate.in/v1
```

### ২.২ Marker আর resume

| Function | কী করে |
| --- | --- |
| `_marker <phase>` | Marker-এর path বানায়: `$LOG_DIR/<SCRIPT_ID>.<phase>.done` (যেমন `logs/02.subs.done`) |
| `resume_ok <phase> <output>` | এই চারটা শর্ত সব মিললে true: `--force` নেই, `--only` নেই, marker আছে, output ফাইল খালি না। True হলে log-এ `[=] resuming: <phase> (output exists)` লেখে এবং phase skip হয় |
| `begin_phase <phase>` | ওই phase-এর marker মুছে দেয়। `--only` ছাড়া পুরো run-এ **পরের সব phase-এর marker-ও মুছে দেয়** |
| `mark_done <phase>` | Phase শেষে marker-এ এখনকার সময় লেখে |
| `selected <phase>` | `--only` না থাকলে সব phase true। থাকলে শুধু ওই একটা phase true |

তিনটা নিয়ম মনে রাখলেই হবে:

1. Resume হয় phase শেষ হওয়ার পর। Phase-এর মাঝখানে থামলে ওই phase আবার শুরু থেকে চলবে।
2. `--only <phase>` দিলে ওই phase সবসময় জোর করে চলে (marker দেখে না)।
3. পুরো run-এ একটা phase আবার চললে তার পরের সব phase-এর marker মুছে যায়, তাই পরের phase-গুলোও আবার চলবে। এটা এড়াতে `--only` ব্যবহার করুন।

### ২.৩ Header

`~/.config/recon/headers.conf` ফাইলে header রাখলে script নিজে পড়ে নেয়:

```bash
mkdir -p ~/.config/recon
cat > ~/.config/recon/headers.conf <<'EOF'
# প্রতি লাইনে একটা header। ফরম্যাট: Name: value
X-HackerOne-Research: your_h1_username
EOF
```

`your_h1_username` জায়গায় নিজের username দিন।

| Flag | কী হয় |
| --- | --- |
| `-H "Name: value"` | নিজের header (একাধিকবার দেওয়া যায়) |
| `-H1 <user>` | `X-HackerOne-Research: <user>` header |
| `-HBB <user>` | `X-Bug-Bounty: <user>` header |
| `--no-headers` | সব header বন্ধ (config আর CLI দুটোই) |

CLI-তে দেওয়া header আর config-এর header-এর নাম একই হলে CLI-র টা জেতে।

Header শুধু target-এ যায়, এমন tool-এ লাগে (02-তে httpx, katana, cewl, gowitness)। Third party (crt.sh, archive site) কখনও header পায় না। 04-এ header শুধু `--verify` phase-এ লাগে।

**Redaction (log-এ গোপন তথ্য ঢেকে দেওয়া):**

- Header-এর **নামে** `token`, `key`, `secret`, `auth`, `password` বা `cookie` থাকলে (`REDACT_RE`) `redact_header` তার মান `[REDACTED]` করে দেয়।
- `redact_text` log-এর লেখায় `Bearer <কিছু>` আর ৩২ বা তার বেশি অক্ষরের লম্বা `[A-Za-z0-9_-]` অংশও `[REDACTED]` করে। তাই লম্বা path log-এ `[REDACTED]` দেখালে চিন্তা করবেন না।

### ২.৪ ছোট helper

| Helper | কী করে |
| --- | --- |
| `rate_sleep <N>` | প্রতি request-এর পর `1/N` সেকেন্ড অপেক্ষা করে (`bc` থাকলে। না থাকলে ১ সেকেন্ড) |
| `have <cmd>` | কমান্ডটা install করা আছে কি না দেখে |
| `count_lines <file>` | ফাইলের লাইন সংখ্যা দেয়। ফাইল না থাকলে `0` |
| `usort` | `LC_ALL=C sort -u` (sort করে duplicate বাদ দেয়) |

```bash
( . ./reconlib.sh; have gau && echo "gau ok" || echo "gau missing"; count_lines $R/urls/all_raw.txt )
```

### ২.৫ Logging

| Function | কী করে |
| --- | --- |
| `log` | সবুজ রঙে console-এ দেখায় আর log ফাইলে `[HH:MM:SS] বার্তা` লেখে |
| `say` | `log`-এর মতোই, রঙ নেই |
| `warn` | হলুদ রঙ। বার্তা `[` দিয়ে শুরু না হলে আগে `[!]` বসায় |
| `err` | লাল রঙ, stderr-এ যায়, আগে `[x]` বসায় |
| `die [code] বার্তা` | `err` দিয়ে বার্তা লিখে script বন্ধ করে (code না দিলে `1`) |
| `cmdlog` | শুধু log ফাইলে `CMD: ...` লেখে, console-এ দেখায় না |

---

## ৩. Script 04 — Passive archive harvesting (04-archive-url-recon.sh)

**কী করে:** `gau`, `waybackurls`, `waymore` দিয়ে Wayback, Common Crawl, OTX, URLScan থেকে পুরনো URL জোগাড় করে। তারপর scope দিয়ে ছাঁকে, আর JS ও অন্য URL আলাদা করে।

`collect`, `scope`, `split`, `summary` ধাপে **target-এ কোনো request যায় না**। শুধু `--verify` দিলে target-এ request যায়।

**সীমা:** 04 শুধু একটা hostname বা root domain নেয়। IP, CIDR বা wildcard (`*.weekmate.in`) দিলে বন্ধ হয়ে যায় (exit 2)। তাই 04-তে লিখুন `weekmate.in`, `*.` ছাড়া।

### ৩.১ Phase আর output

Phase তালিকা (`PHASES=(collect scope split verify summary)`):

| Phase | কাজ | Marker | Output ফাইল |
| --- | --- | --- | --- |
| `collect` | তিনটা tool চালিয়ে URL জোগাড় | `logs/04.collect.done` | `urls/raw/gau.txt`, `urls/raw/waybackurls.txt`, `urls/raw/waymore.txt`, `urls/all_raw.txt` |
| `scope` | `#` fragment কেটে scope দিয়ে ছাঁকা | `logs/04.scope.done` (output খালি হলে marker হয় না) | `urls/archive_scoped.txt`, `urls/archive_discarded.txt` |
| `split` | JS (`.js`/`.mjs`) আর বাকি URL আলাদা করা | `logs/04.split.done` | `urls/js_urls.txt`, `urls/other_urls.txt` |
| `verify` (ঐচ্ছিক) | `--verify` দিলে URL live আছে কি না দেখা | `logs/04.verify.done` | `urls/archive_verified.txt` (`<status>` ট্যাব `<URL>`) |
| `summary` | সারাংশ লেখা | **নেই**, প্রতিবার চলে | `summaries/04.summary.txt` |

### ৩.২ প্রথম run

```bash
cd /run/media/rishan/D0/BUG-BOUNTY/EMON
export R=recon_target/wild.weekmate.in
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in -x 'blog.weekmate.in' weekmate.in
```

`weekmate.in` আর `wild.weekmate.in` আপনার target দিয়ে বদলান। `-x` হলো out-of-scope host (না থাকলে বাদ দিন)।

```text
[10:20:31] collected: 18234 unique raw URLs (pre-scope-filter)
[10:20:32] scope filter (regex mode): kept 17102 of 18234, discarded 1132
[10:20:33] split: 2210 JS URLs, 14892 other URLs
```

(সংখ্যা উদাহরণ।)

> **কীভাবে বুঝব সফল হয়েছে:**
> - তিনটা লাইনই এসেছে।
> - `cat $R/summaries/04.summary.txt` চালালে `Raw URLs` শূন্য না।
> - `echo $?` চালালে `0` আসে।

কোনো tool install না থাকলে `skipping gau (not installed) -> go install ...` ধরনের `[!]` লাইন আসে। তিনটার মধ্যে একটা থাকলেই চলে। তিনটাই না থাকলে script শুরুতেই exit 2 দিয়ে বন্ধ হয়।

### ৩.৩ Rate limit (429) আর API key

**Rate limit:** Archive provider (বিশেষ করে `gau`-র URLScan অংশ) limit ধরলে tool non-zero exit করতে পারে। তখন log-এ `gau exited non-zero` warning আসে।

`429 Rate limit reached` লেখাটা সোর্স ফাইলে নেই। এটা tool-এর নিজের stderr বার্তা, যা `logs/04.run.log`-এ জমা হয় `[সোর্স যাচাই করুন]`। খুঁজতে:

```bash
grep -iE '429|rate limit|exited non-zero' $R/logs/04.run.log | tail
```

**ঠিক করার উপায়:**

1. ৩০–৬০ মিনিট অপেক্ষা করুন।
2. `urls/` folder backup নিন (collect আবার চললে `raw/*.txt` ফাইল নতুন করে লেখা হয়, আর ব্যর্থ tool-এর ফাইল খালি হয়ে যেতে পারে)।
3. `collect`, `scope`, `split` একটা একটা করে চালান (`--only` একবারে একটাই phase নেয়)।

```bash
cp -r $R/urls $R/urls.bak.$(date +%F-%H%M)
for p in collect scope split; do
  ./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in -x 'blog.weekmate.in' --only $p weekmate.in
done
```

**`URLSCAN_API_KEY`:** এই নামের কোনো env var সরবরাহ করা সোর্সে নেই। `gau` কমান্ডে `urlscan` provider দেওয়া আছে, কিন্তু key কোথায় বসাতে হয় সেটা gau-র নিজের config-এর ব্যাপার `[সোর্স যাচাই করুন]`। Key না থাকলে 04 ভেঙে যায় না। URLScan থেকে কম ফল আসতে পারে, বাকি provider ঠিকমতো চলে।

### ৩.৪ Output পড়া

```bash
cat $R/summaries/04.summary.txt
wc -l $R/urls/raw/*.txt
wc -l $R/urls/archive_scoped.txt $R/urls/js_urls.txt $R/urls/other_urls.txt
head -20 $R/urls/archive_discarded.txt
```

```text
Target:           weekmate.in
Scope mode:       regex
Raw URLs:         18234
Scoped URLs:      17102
```

| ফাইল | কী আছে |
| --- | --- |
| `urls/raw/*.txt` | প্রতিটা tool-এর আলাদা কাঁচা ফল |
| `urls/all_raw.txt` | সব tool-এর ফল একসাথে (scope ছাঁকার আগে)। 02 এখান থেকে hostname নেয় |
| `urls/archive_scoped.txt` | In-scope URL |
| `urls/archive_discarded.txt` | Scope-এর বাইরে বলে বাদ পড়া URL (যাচাইয়ের জন্য রাখা) |
| `urls/js_urls.txt` | যেসব URL-এর path `.js` বা `.mjs` দিয়ে শেষ |
| `urls/other_urls.txt` | বাকি সব URL |

আকর্ষণীয় path খোঁজার জন্য:

```bash
grep -iE 'admin|login|api|swagger|graphql|config|backup|debug|internal|upload|token|redirect' $R/urls/other_urls.txt | head -50
```

### ৩.৫ Subdomain খোঁজায় 04 কেন সবচেয়ে কাজের

Transactional email-এর tracking link প্রায়ই এরকম দেখতে হয়: `https://email.weekmate.in/latest/index.php/...`। এই ধরনের URL archive-এ জমে থাকে। এই URL-এর ভেতরে এমন hostname থাকে (`dev-*`, `staging-*`, `superadmin` ইত্যাদি) যেগুলো সাধারণ subdomain source-এ আসে না।

04 এসব URL `urls/all_raw.txt`-এ রাখে। 02-এর `subs` phase ওই ফাইল থেকে hostname বের করে, scope দিয়ে ছেঁকে `unique.txt`-এ যোগ করে। Log-এ দেখা যায়: `harvested hostnames from urls/all_raw.txt`।

> উপরের URL শুধু বোঝানোর জন্য একটা নমুনা, আপনার আসল run-এর output না। আসল উদাহরণ সোর্সে নেই `[সোর্স যাচাই করুন]`। নিজের data থেকে বের করুন:

```bash
awk -F/ '{print $3}' $R/urls/archive_scoped.txt | cut -d: -f1 | LC_ALL=C sort -u | grep -iE '^(dev|stag|stg|test|qa|uat|admin|superadmin|internal)' | head -30
```

### ৩.৬ `--verify` সতর্কতা

> **সতর্কতা:**
> - `--verify` **target-এ সত্যিকারের request পাঠায়**। প্রতিটা URL-এর জন্য একটা `curl` চলে (default `--rate 5`, timeout ১০ সেকেন্ড)।
> - URL একটার পর একটা চেক হয়। হাজার হাজার URL থাকলে **কয়েক ঘণ্টা** লাগতে পারে।
> - **Checkpoint নেই।** মাঝখানে থামালে phase শুরু থেকে আবার চলে।
> - তাই শুধু বেছে নেওয়া ছোট একটা তালিকায় চালান।

কোন status পেলে URL রাখা হয়: `2xx`, `3xx`, `401`, `403`, `405`। ফাইলে লাইন হয় `<status>` ট্যাব `<URL>`।

সোর্স অনুযায়ী `verify` পুরো `archive_scoped.txt` পড়ে। আলাদা করে ছোট তালিকা দেওয়ার কোনো flag নেই। কোড পড়ে বের করা একটা workaround নিচে দিলাম। প্রথমে ১০টা URL দিয়ে পরীক্ষা করে নিন `[সোর্স যাচাই করুন]`:

```bash
mkdir -p recon_target/wild.weekmate.in.verify/urls
grep -iE 'admin|api|swagger|graphql' $R/urls/other_urls.txt | head -200 > recon_target/wild.weekmate.in.verify/urls/archive_scoped.txt
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in.verify -x 'blog.weekmate.in' -H1 your_h1_username --rate 2 --verify --only verify weekmate.in
```

`your_h1_username` নিজের দিয়ে বদলান। `y/N` প্রশ্ন আসবে। `--yes` দিলে প্রশ্ন আসে না।

```text
[11:02:10] verify: 37 URLs returned a recorded status (of 200 probed)
```

### ৩.৭ 04 Flags

| Flag | কী করে | উদাহরণ |
| --- | --- | --- |
| `-o <dir>` | Output folder | `-o ./recon_target/wild.weekmate.in` |
| `--exact-scope <file>` | Exact hostname তালিকা | `--exact-scope ./verified_candidates.txt` |
| `-x <pattern>` / `--exclude` | বাদ দেওয়া host (একাধিকবার দেওয়া যায়) | `-x 'blog.weekmate.in'` |
| `-H`, `-H1`, `-HBB`, `--no-headers` | Header (শুধু verify-এ কাজে লাগে) | `-H1 myuser` |
| `--rate <N>` | Verify-এর request/sec (default 5) | `--rate 2` |
| `--verify` | Live check চালু | `--verify` |
| `--force` | সব marker উপেক্ষা করে সব phase আবার চালায় | `--force` |
| `--only <phase>` | একটা phase: `collect`, `scope`, `split`, `verify`, `summary` | `--only split` |
| `--yes` | y/N প্রশ্ন বাদ (শুধু verify-এর সময় প্রশ্ন আসে) | `--yes` |
| `-q`, `-h` | চুপচাপ mode, help | `-h` |

04 কোনো environment variable পড়ে না। Rate বদলাতে `--rate <N>` flag ব্যবহার করুন (শুধু `--verify`-এর সময় কাজ করে)।

---

## ৪. Script 02 — Subdomain recon (02-subdomain-recon.sh)

এটা সবচেয়ে বড় chapter।

### ৪.১ Phase order আর marker table

ক্রম:

`subs → probe_1 → permute → brute → probe_2 → crawl_subs → probe_3 → screens → ports → nmap → summary`

| Phase | কাজ | Marker (`logs/`) | মূল output | কী লাগে |
| --- | --- | --- | --- | --- |
| `subs` | Passive source থেকে subdomain জোগাড় + 04-এর `urls/all_raw.txt` থেকে hostname নেওয়া | `02.subs.done` | `subdomains/unique.txt`, `subdomains/raw/amass_raw.txt` | কিছু না (04-এর `all_raw.txt` থাকলে ভালো) |
| `probe_1` | httpx দিয়ে কোন host live দেখা | `02.probe_1.done` | `subdomains/alive_urls.txt`, `alive_hosts.txt`, `index.json` | `unique.txt` |
| `permute` (ঐচ্ছিক) | gotator দিয়ে নতুন নাম বানিয়ে dnsx দিয়ে যাচাই | `02.permute.done` | `unique.txt`-এ নতুন host যোগ | `unique.txt`, gotator, dnsx, wordlist |
| `brute` (ঐচ্ছিক) | CeWL + wordlist দিয়ে নাম বানিয়ে dnsx দিয়ে যাচাই | `02.brute.done` | `unique.txt`-এ নতুন host যোগ, `wordlists/custom_wordlist.txt` | `alive_urls.txt` (CeWL-এর জন্য), dnsx |
| `probe_2` | httpx আবার | `02.probe_2.done` | alive ফাইলগুলো নতুন হয় | `unique.txt` |
| `crawl_subs` | katana + subjs + GoLinkFinder | `02.crawl_subs.done` | `urls/crawl_subs/*`, `unique.txt`-এ নতুন host যোগ | `alive_urls.txt` |
| `probe_3` | httpx আবার (`--only probe` মানে এটাই) | `02.probe_3.done` | alive ফাইলগুলো নতুন হয় | `unique.txt` |
| `screens` | gowitness দিয়ে screenshot | `02.screens.done` | `screenshots/` | `alive_urls.txt` |
| `ports` | দুই ধাপে naabu | `02.ports.done` | `ports/naabu.txt`, `hosts_open.txt`, `hosts_clean.txt`, `waf_suspicion.txt` | `alive_hosts.txt` |
| `nmap` | nmap -sV | `02.nmap.done` | `scans/nmap.txt` | `ports/naabu.txt`, `ports/hosts_open.txt` |
| `summary` | diff, snapshot আর সারাংশ | **marker নেই। প্রতিবার চলে** | `summaries/02.summary.txt`, `subdomains/diff.txt`, `subdomains/history/unique.<UTC>.txt` | কিছু না |

কিছু নিয়ম:

- `probe_N`, `screens`, `ports`, `nmap`-এর marker শুধু তখনই লেখা হয় যখন output খালি না।
- Exact, IP বা CIDR mode-এ `subs` শুধু scope-এর host তালিকা বসিয়ে দেয়। `permute`, `brute`, `crawl_subs` তখন skip হয়।
- `summary`-র marker নেই, আর `--only` দিলেও এটা চলে।

### ৪.২ প্রথম run — আগে dry-run, তারপর fast mode

**ধাপ ১: dry-run** (network ব্যবহার হয় না, শুধু log লেখা হয়)

```bash
cd /run/media/rishan/D0/BUG-BOUNTY/EMON
export R=recon_target/wild.weekmate.in
./02-subdomain-recon.sh --dry-run -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' '*.weekmate.in'
```

`weekmate.in` আর `-x` আপনার মতো বদলান। কোনো প্রশ্ন আসে না।

```text
[10:30:01] DRY RUN -- no network, no writes (except logs). Plan:
[10:30:01]   scope mode: regex  root/file: weekmate.in  exclusions: 1
[10:30:01]   phase permute: skipped (opt-in / mode)
```

Output-এ কী দেখবেন:

- `scope mode` আর `root/file` ঠিক আছে কি না।
- প্রতিটা `phase X:` লাইনে `will run` নাকি `skipped (...)` লেখা।
- `rates:` লাইনে কোন speed ব্যবহার হবে।
- `current unique.txt` লাইনে আগের run-এর host সংখ্যা, অথবা `n/a (first run)`।

**ধাপ ২: fast first run**

```bash
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' -s -p '*.weekmate.in'
```

কেন এভাবে: `-s` screenshot বাদ দেয়, `-p` naabu আর nmap বাদ দেয়। এই দুটোই সবচেয়ে ধীর। তাই কম সময়ে আগে hostname আর alive তালিকা পেয়ে যান।

Skip হওয়া phase-এর marker লেখা হয় না। তাই পরে `-s -p` ছাড়া একই কমান্ড আবার চালালে শুধু screens, ports আর nmap চলে।

```text
[10:41:12] subs: 640 raw, 112 in-scope unique
[10:44:03] probe_1: 42 alive URLs on 31 hosts
```

> **কীভাবে বুঝব সফল হয়েছে:**
> - `subs:` আর `probe_N:` লাইন এসেছে।
> - `ls $R/logs/*.done` চালালে `02.subs.done`, `02.probe_1.done`, `02.probe_3.done` আছে।
> - `echo $?` চালালে `0` আসে। `1` এলে §৭-এর exit code অংশ দেখুন।

**এরপর এগুলো পড়ুন:**

```bash
wc -l $R/subdomains/unique.txt $R/subdomains/alive_hosts.txt $R/subdomains/alive_urls.txt
cat $R/summaries/02.summary.txt
head -30 $R/subdomains/alive_urls.txt
```

| ফাইল | কী আছে |
| --- | --- |
| `subdomains/unique.txt` | Scope-এর ভেতরের সব candidate host (apex সহ) |
| `subdomains/alive_hosts.txt` | httpx-এ সাড়া দেওয়া host |
| `subdomains/alive_urls.txt` | httpx-এ সাড়া দেওয়া URL |
| `summaries/02.summary.txt` | সারাংশ (§৪.৮) |

### ৪.৩ Phase-by-phase walkthrough

প্রতিটা phase শুরুর সময় log-এ `# ---- Phase: <নাম> ----` লাইন লেখে, সাথে সময়। এটা দেখলে বোঝা যায় কোন phase কতক্ষণ নিল:

```bash
grep 'Phase:' $R/logs/02.run.log | tail -15
```

#### `subs`

যা চলে: `findomain`, `assetfinder`, `subfinder` (`-rl 5`), `amass enum`, আর crt.sh (এর জন্য `curl` আর `jq` লাগে)। 04 আগে চালানো থাকলে `urls/all_raw.txt` থেকেও hostname নেয়।

- সব কাঁচা hostname যায় `subdomains/raw/amass_raw.txt`-এ (scope দিয়ে ছাঁকা হয়নি)।
- Scope দিয়ে ছেঁকে apex সহ `unique.txt`-এ যায়।

```text
[10:41:12] harvested hostnames from urls/all_raw.txt
[10:41:12] subs: 640 raw, 112 in-scope unique
```

ব্যর্থ হলে: কিছু tool না থাকলে শুধু `skipping X (not installed)` আসে, কিন্তু অন্য source চললে marker তবু লেখা হয়। তাই tool install করে আবার নিতে হলে `--only subs` দিন (সাবধান: `unique.txt` নতুন করে বানায়, §৯ দেখুন)। সব source ব্যর্থ হলে §৭ দেখুন।

#### `probe_1`, `probe_2`, `probe_3` (httpx)

যে কমান্ড চলে: `httpx -l unique.txt -rl 10 -threads 10 -timeout 10 -retries 1 -json -title -tech-detect -status-code -cdn -silent`। Binary `httpx` বা `httpx-toolkit` যেকোনোটা হতে পারে।

**Signature skip (একই কাজ দুবার না করা):** `probe_2` আর `probe_3` শুরুতে `unique.txt`-এর SHA1 `logs/.02.probe_sig` ফাইলের সাথে মেলায়। `unique.txt` না বদলালে httpx আর চলে না, আগের ফল ব্যবহার হয়:

```text
[10:50:20] [=] probe_2: unique.txt unchanged since last probe; reusing results
```

`probe_1`-এ এই skip নেই। `--only probe_1` সবসময় আবার probe করে।

জোর করে আবার probe করতে `--force --only probe_3` দিন:

```bash
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' --force --only probe_3 '*.weekmate.in'
```

```text
[10:55:02] probe_3: 44 alive URLs on 33 hosts
```

ব্যর্থ হলে: httpx না থাকলে শুরুতেই `preflight: httpx (core for probing) is missing` বলে exit 2 দেয়। `httpx produced no output` এলে §৭ দেখুন।

#### `permute` (ঐচ্ছিক)

বিস্তারিত §৪.৪-এ।

#### `brute` (ঐচ্ছিক)

বিস্তারিত §৪.৫-এ।

#### `crawl_subs`

যা চলে: Alive URL-এর ওপর `katana` (`-jc -kf robotstxt -d 3 -ct 5m -rl 3 -c 2`, scope regex সহ), `subjs`, আর সীমা বাঁধা `GoLinkFinder`।

`-kf all` ব্যবহার হয় না, কারণ এটা sitemap থেকে অনেক বেশি URL টেনে আনে। `-kf robotstxt` রাখা হয়েছে।

GoLinkFinder-এর সীমা এই environment variable দিয়ে ঠিক হয় (command-এর সামনে লিখে দিতে পারেন):

| Variable | Default | মানে |
| --- | --- | --- |
| `GLF_MAX` | `200` | সর্বোচ্চ কয়টা JS ফাইল দেখবে |
| `GLF_TIMEOUT` | `15` | প্রতিটা JS ফাইলে সর্বোচ্চ কত সেকেন্ড |
| `GLF_PAR` | `4` | একসাথে কয়টা worker চলবে |
| `GLF_DELAY` | `1` | প্রতিটা worker প্রতি request-এর পর কত সেকেন্ড থামবে |
| `GLF_TOTAL` | `300` | GoLinkFinder ধাপের মোট সময়সীমা (সেকেন্ড) |

**Rate-এর হিসাব:** সর্বোচ্চ গতি ≈ `GLF_PAR / GLF_DELAY` request প্রতি সেকেন্ড। Default মানে `4 / 1 = 4` req/s। (সোর্সের comment-এ `GLF_PAR=2 GLF_DELAY=1` কে `~0.8 req/s` লেখা আছে, কিন্তু এই হিসাবে ২ হয়। পার্থক্যটা `## যাচাই বাকি`-তে আছে।)

```bash
GLF_PAR=2 GLF_DELAY=1 ./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' --only crawl_subs '*.weekmate.in'
```

মান অবশ্যই ০-র বেশি পূর্ণসংখ্যা হতে হবে (`GLF_DELAY` দশমিক হতে পারে)। ভুল দিলে `invalid GLF limit; skipping GoLinkFinder` আসে।

```text
[11:05:10] GoLinkFinder: 87 prioritized JS files; workers=4 delay=1s per-file=15s total=300s
[11:09:48] GoLinkFinder: completed=80 timed_out=5 failed=2 endpoint_hosts=0
[11:09:49] crawl_subs: unique.txt 112 -> 112 (+0)
```

**`endpoint_hosts=0` বা `(+0)` ব্যর্থতা না।** GoLinkFinder-এর output হলো endpoint-এর প্রমাণ (evidence), hostname-এর তালিকা না। নতুন hostname না পেলে `0` আসাটাই স্বাভাবিক। Evidence দেখতে:

```bash
ls $R/urls/crawl_subs/
wc -l $R/urls/crawl_subs/glf/completed.txt $R/urls/crawl_subs/glf/timed_out.txt $R/urls/crawl_subs/glf/failed.txt
head $R/urls/crawl_subs/endpoint_host_evidence.tsv
```

এই phase-এ পাওয়া hostname `probe_3` চালানো পর্যন্ত HTTP দিয়ে confirm হয় না।

**Cloudflare challenge:** কিছু site-এ crawler Cloudflare challenge-এ আটকে যায়। আপনি যে লাইনটা বলেছেন (`blocked by Cloudflare challenge, try -headless`) সেটা সরবরাহ করা 02 সোর্সে **কোথাও লেখা নেই** `[সোর্স যাচাই করুন]`। Katana-র stderr `logs/02.run.log`-এ যায়, তাই ওখানে খুঁজুন:

```bash
grep -i 'cloudflare' $R/logs/02.run.log | tail
```

তিনটা উপায়:

1. কয়েক ঘণ্টা পরে `--only crawl_subs` আবার চালান।
2. Headless Chromium দিয়ে crawl করুন। 02 নিজে katana-কে `-headless` দেয় না, তাই script বদলাতে হবে (অথবা 06-এর `--headless` ব্যবহার করুন) `[সোর্স যাচাই করুন]`।
3. যা পেয়েছেন সেটাকেই evidence ধরে 05/06 script-এ চলে যান (এই গাইডের বাইরে, §৮ দেখুন)।

ব্যর্থ হলে: crawl খুব ধীর হলে `Ctrl+C` দিয়ে §৫-এর "crawl_subs বাদ দিয়ে বাকিটা" recipe চালান। কোনো source-ই সফল না হলে `crawl_subs failed: ...` আসে এবং exit code হয় `1`।

#### `screens` (gowitness)

কমান্ড: `gowitness scan file -f alive_urls.txt --threads 2 --delay 3`। Screenshot গোনার সময় `.png`, `.jpg`, `.jpeg`, `.webp` ধরা হয়।

Custom header দিলে আর gowitness-এ `--header` flag না থাকলে phase skip হয়, যাতে header ছাড়া traffic না যায়।

```text
[11:30:44] screens: 31 screenshots
```

ব্যর্থ হলে: gowitness না থাকলে `skipping screens: gowitness not installed` আসে। Install করে একই কমান্ড আবার চালান (marker নেই বলে phase চলবে)।

#### `ports`

দুই ধাপে naabu। বিস্তারিত §৪.৬-এ।

#### `nmap`

`ports/hosts_open.txt`-এর host-গুলোতে এই কমান্ড চলে: `nmap -sV --version-light -Pn -T3 --max-rate 50 -p <ports> <host>`। WAF আর tarpit host আগেই ports phase-এ বাদ পড়ে যায়, তাই nmap কার্যত শুধু clean host-এ চলে।

কিছু কারণে nmap skip হলে (`-n`, `-p`, nmap install নেই, open port নেই) **`nmap.done` লেখা হয় না**। এটা ইচ্ছা করেই এমন, যাতে পরে আবার চালালে আবার চেষ্টা করে।

#### `summary`

§৪.৮ দেখুন।

### ৪.৪ `--permute` — কীভাবে কাজ করে, কখন চালাবেন

**আগের সংস্করণে** permute dnsx ছাড়াই candidate সরাসরি `unique.txt`-এ ঢোকাত। **এখনকার সংস্করণে** dnsx দিয়ে যাচাই করে তারপর ঢোকায়, ঠিক brute-এর মতো। এই গাইড এখনকার নিয়ম অনুযায়ী লেখা।

**ধাপে ধাপে কী হয়:**

1. gotator চলে: `gotator -sub unique.txt -perm <wordlist> -depth 1 -numbers 3 -mindup -adv -md -silent`। অর্থাৎ আপনার বিদ্যমান subdomain × wordlist × (`-adv`, `-md`, `-numbers 3`) সব মিলিয়ে অনেক নাম বানায়।
2. Candidate ২৫০,০০০-এর বেশি হলে এখানেই থেমে যায় (নিচে দেখুন)।
3. dnsx না থাকলে থামে (নিচে দেখুন)।
4. `dnsx -wd` দিয়ে resolve হয়। যেগুলো সত্যিই resolve হয় শুধু সেগুলো scope দিয়ে ছেঁকে `unique.txt`-এ যোগ হয়।

Default wordlist: `$SECLISTS_DIR/Discovery/DNS/subdomains-top1million-5000.txt` (`SECLISTS_DIR` না দিলে `/opt/SecLists`)।

**২,৫০,০০০ সীমা:** Candidate ২৫০,০০০-এর বেশি হলে permute **একটা host-ও যোগ করে না** এবং script শেষে exit code `1` দেয় (`HARD_FAIL`)। Default SecLists-5000 বেশিরভাগ target-এ এই সীমা পার করে ফেলবে।

```text
[11:40:12] [!] permute produced 1312400 candidates (>250000); pass a smaller --permute-wordlist
```

**dnsx না থাকলে:** permute কিছু যোগ না করেই বন্ধ হয়, কোনো marker লেখে না:

```text
[11:40:12] [!] skipping permute resolution: dnsx not installed (install it or remove --permute)
```

ঠিক করতে: dnsx install করে `--only permute` আবার চালান (§৭ দেখুন)।

**Wildcard DNS নিয়ে সাবধানতা:** Wildcard DNS থাকলে যেকোনো নাম resolve হয়, তাই ভুয়া host দিয়ে `unique.txt` ভরে যেতে পারে। `dnsx -wd` এটা আটকায়। তবে এটা কাজ করে শুধু যদি আপনার dnsx-এ `-wd` option থাকে। চালানোর আগে দুটো জিনিস দেখে নিন:

```bash
dnsx -h 2>&1 | grep -- '-wd'
dig +short test-$(date +%s)-zzz.weekmate.in
```

- প্রথম কমান্ডে `-wd` সহ লাইন এলে ঠিক আছে। কিছু না এলে সাবধান: dnsx-এ `-wd` না থাকলে script-এর fallback কোড wildcard উত্তর জমায় কিন্তু candidate ছাঁকতে ব্যবহার করে না (`## যাচাই বাকি` দেখুন)। এই অবস্থায় wildcard DNS থাকলে permute চালাবেন না।
- দ্বিতীয় কমান্ডে (`dig`) কিছু না ছাপলে wildcard নেই। কিছু ছাপলে এই target-এ wildcard DNS আছে, বাড়তি সতর্ক থাকুন। (`dig` না থাকলে: `sudo apt install -y dnsutils`।)

**প্রস্তাবিত wordlist (২০টা env শব্দ):**

```bash
cat > ~/permute-env.txt <<'EOF'
dev
develop
development
stg
stage
staging
test
testing
qa
uat
preprod
prod
sandbox
demo
beta
alpha
internal
int
preview
canary
EOF
```

ছোট wordlist দিলে candidate ২৫০,০০০-এর নিচে থাকে।

**চালানো:** `--only permute` দিন। এতে পরের phase-এর marker মুছে যায় না।

```bash
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' --permute --permute-wordlist ~/permute-env.txt --only permute '*.weekmate.in'
```

```text
[11:45:30] permute: 4200 candidates → 35 resolve (dnsx -wd)
[11:45:30] permute: unique.txt 112 -> 143 (+31)
```

(সংখ্যা উদাহরণ। প্রথম লাইনে `→` চিহ্ন আছে, এটা সোর্সে যেমন আছে তেমনই।)

তারপর নতুন host যাচাই করতে `--only probe_2` চালান। `unique.txt` বদলে গেছে, তাই httpx আবার চলবে।

**Env word আর role word আলাদা কেন:**

- Env word (`staging`, `dev`) permute-এ ভালো কাজ করে, কারণ এগুলো বিদ্যমান নামের সাথে জোড়া লাগে (`api` থেকে `api-staging`)।
- Role word (`jenkins`, `gitlab`) আলাদা নাম (`jenkins.weekmate.in`), তাই এগুলো brute-এ ভালো।

**সাবধান:** পুরো run-এ (`--only` ছাড়া) `--permute` দিলে পরের সব phase-এর marker মুছে যায়, ফলে screens, ports, nmap আবার চলবে। তাই `--only permute` ব্যবহার করুন।

### ৪.৫ `--brute` — কীভাবে কাজ করে, কী পাওয়া যায়

**ধাপে ধাপে কী হয়:**

1. প্রথম ২০টা alive URL-এর ওপর `cewl -d 1 -m 4 --lowercase` চলে। ফল যায় `wordlists/custom_wordlist.txt`-এ।
2. CeWL-এর শব্দ, SecLists-5000 আর (দিলে) `--brute-wordlist <f>` মিলিয়ে একটা তালিকা হয়।
3. প্রতিটা শব্দ থেকে `<word>.weekmate.in` বানিয়ে `dnsx` দিয়ে resolve করা হয়, আর পাওয়া host `unique.txt`-এ যোগ হয়।

**Wildcard-এ নিরাপদ:** `dnsx -wd weekmate.in` wildcard উত্তর ফেলে দেয়। (আপনার dnsx-এ `-wd` না থাকলে ওপরের permute অংশের সতর্কতা এখানেও খাটে।)

**সাধারণ ফল:** সাধারণত ৩–১৫টা host, সময় ৪–৬ মিনিট। এটা আপনার আগের অভিজ্ঞতা, সোর্সে নেই `[সোর্স যাচাই করুন]`।

**প্রস্তাবিত wordlist (১১টা role শব্দ):**

```bash
cat > ~/brute-roles.txt <<'EOF'
admin
superadmin
jenkins
gitlab
grafana
kibana
jira
vpn
sso
portal
api
EOF
```

```bash
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' --brute --brute-wordlist ~/brute-roles.txt --only brute '*.weekmate.in'
```

```text
[11:52:41] cewl: 214 custom words
[11:55:09] brute: unique.txt 143 -> 151 (+8)
```

**`unique.txt A -> B (+N)` লাইন পড়ার নিয়ম:** `A` হলো আগে কয়টা host ছিল, `B` এখন কয়টা, `N` কয়টা নতুন যোগ হলো। `+0` মানে নতুন কিছু পাওয়া যায়নি। এটা ব্যর্থতা না।

> **কীভাবে বুঝব সফল হয়েছে:**
> - `brute:` লাইন এসেছে।
> - `ls $R/logs/02.brute.done` ফাইলটা আছে।
> - `skipping brute resolution: dnsx not installed` এলে marker নেই। dnsx install করে আবার চালান।
> - Brute শেষে `--only probe_2` চালিয়ে নতুন host যাচাই করুন।

### ৪.৬ দুই ধাপে port scan (WAF বনাম partial-tarpit বনাম আসল host)

কিছু host (WAF বা tarpit) প্রায় সব port "open" দেখায়। তখন nmap বানানো port-এ সময় নষ্ট করে। তাই 02 দুই ধাপে ছেঁকে নেয়।

| ধাপ | কী চলে | সিদ্ধান্ত |
| --- | --- | --- |
| Stage 1 | সব alive host-এ `naabu -top-ports 100` (`NAABU_FAST_PORTS`) | Open port সংখ্যা ২০ বা বেশি (`NMAP_WAF_MIN_PORTS`) **এবং** অনুপাত ৫০% বা বেশি (`NMAP_WAF_RATIO=0.50`) হলে host **WAF suspicious**। তাকে `ports/waf_suspicion.txt`-এ রাখা হয় আর পরের scan ও nmap থেকে বাদ দেওয়া হয় |
| Stage 2 | শুধু clean host-এ `naabu -top-ports 1000` (`NAABU_FULL_TOP_PORTS`)। `--deep` দিলে `-p 1-10000` | ফল যায় `ports/naabu.txt`-এ (`host:port` ফরম্যাট) |
| Stage 2 recheck | Clean host-এর open port সংখ্যা ২০ বা বেশি **এবং** scan করা port-এর ১৫% বা বেশি | Host-টা **partial tarpit**। তার port `naabu.txt` থেকে মুছে যায় আর `waf_suspicion.txt`-এর "Stage-2 partial tarpits" অংশে নাম লেখা হয় |

**সংখ্যার হিসাব (১০০০ port scan-এ):**

- আসল host-এ সাধারণত ৫%-এর কম (২–৫%)।
- Partial tarpit প্রায় ১৫%।
- আক্রমণাত্মক WAF stage 1-এই ৫০%-এর বেশি (আপনার দেখা একটা উদাহরণে ৭৮%)।

১৫% আর ২০ — এই দুটো সংখ্যা script-এর ভেতরে লেখা আছে, env দিয়ে বদলায় না।

আপনার আগের run-এর একটা উদাহরণ: `dev-solar.weekmate.in` stage 2-এ ১০০০-এর মধ্যে ১৫৮টা port-এ সাড়া দিয়েছিল (১৫.৮%)। ধরা না পড়লে nmap আনুমানিক ২৫৮ সেকেন্ড বানানো port-এ নষ্ট করত। এই সংখ্যাগুলো সোর্সে নেই `[সোর্স যাচাই করুন]`।

```text
[12:10:02] ports classify: 28 clean, 3 WAF-suspicious (of 31 hosts)
[12:14:40] [!] ports: 1 host(s) flagged as partial tarpit at stage 2; nmap will skip them
[12:14:41] ports: 64 open on 21 hosts
```

পরীক্ষার কমান্ড:

```bash
cat $R/ports/waf_suspicion.txt
wc -l $R/ports/naabu.txt $R/ports/hosts_open.txt $R/ports/hosts_clean.txt
head $R/ports/naabu.txt
```

**Env variable** (কারণ ছাড়া বদলাবেন না, default ঠিক করে রাখা আছে):

| Variable | Default | কী করে |
| --- | --- | --- |
| `NAABU_FAST_PORTS` | `100` | Stage 1-এ কয়টা port দেখবে |
| `NAABU_FULL_TOP_PORTS` | `1000` | Stage 2-এ top কয়টা port দেখবে |
| `NMAP_WAF_RATIO` | `0.50` | কত অনুপাত হলে WAF ধরা হবে |
| `NMAP_WAF_MIN_PORTS` | `20` | WAF ধরতে কমপক্ষে কয়টা open port লাগবে |

ভুল মান দিলে script চুপচাপ default মান নিয়ে নেয়।

```bash
NMAP_WAF_RATIO=0.40 ./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' --only ports '*.weekmate.in'
```

**`nmap.done` skip হলে কেন লেখা হয় না:** Skip হলে marker তৈরি হয় না। তাই পরে অন্য threshold দিয়ে `--only ports` আর `--only nmap` চালালে phase আবার চেষ্টা করে।

> **কীভাবে বুঝব সফল হয়েছে:**
> - `ports: N open on M hosts` লাইন এসেছে।
> - `02.ports.done` ফাইল আছে।
> - `ports: no clean hosts survived ...` এলে সব host WAF বা tarpit ছিল। `waf_suspicion.txt` দেখুন।

### ৪.৭ Flags reference (02)

| Flag | কী করে | উদাহরণ |
| --- | --- | --- |
| **Target দেওয়ার উপায়** | | |
| `<target>` | `example.com`, `'*.example.com'`, `'api-*.example.com'`, IP, বা CIDR (১০২৪ ঠিকানা পর্যন্ত) | `'*.weekmate.in'` |
| `--exact-scope <file>` | Exact hostname তালিকা (`scope_exact.txt`-এ কপি হয়) | `--exact-scope ./scope.txt` |
| `-o <dir>` | Output folder | `-o ./recon_target/wild.weekmate.in` |
| **Scope নিয়ন্ত্রণ** | | |
| `-x <pattern>` / `--exclude` | Host বাদ দেওয়া (glob, IP, CIDR। একাধিকবার দেওয়া যায়) | `-x '*.internal.weekmate.in'` |
| **Header** | | |
| `-H "Name: value"` | নিজের header | `-H "X-Test: 1"` |
| `-H1 <user>` | `X-HackerOne-Research` header | `-H1 myuser` |
| `-HBB <user>` | `X-Bug-Bounty` header | `-HBB myuser` |
| `--no-headers` | সব header বন্ধ | `--no-headers` |
| **ঐচ্ছিক noisy phase** | | |
| `--permute` | gotator + dnsx (শুধু regex mode-এ) | `--permute` |
| `--permute-wordlist <f>` | permute-এর wordlist | `--permute-wordlist ~/permute-env.txt` |
| `--brute` | CeWL + SecLists + dnsx brute | `--brute` |
| `--brute-wordlist <f>` | Default দুটোর ওপর বাড়তি wordlist | `--brute-wordlist ~/brute-roles.txt` |
| `--fast` | Rate বাড়ায় (`FAST` টাইপ করে নিশ্চিত করতে হয়) | `--fast` |
| **Skip করা** | | |
| `-s` | Screenshot বাদ | `-s` |
| `-n` | nmap বাদ (naabu চলে) | `-n` |
| `-p` | naabu আর nmap দুটোই বাদ | `-p` |
| `-d`, `--deep` | Stage 2-এ `naabu -p 1-10000` | `-d` |
| **Resume নিয়ন্ত্রণ** | | |
| `--force` | সব marker উপেক্ষা করে সব phase আবার চালায় | `--force` |
| **Phase বেছে নেওয়া** | | |
| `--only <phase>` | একটা phase: `subs`, `probe_1`, `permute`, `brute`, `probe_2`, `crawl_subs`, `probe_3`, `screens`, `ports`, `nmap`, `summary`। `probe` লিখলে `probe_3` | `--only ports` বা `--only=ports` |
| **নিরাপত্তা আর output** | | |
| `--dry-run` | শুধু plan দেখায়, network ব্যবহার করে না | `--dry-run` |
| `--yes` | `y/N` প্রশ্ন বাদ (`--fast`-এর `FAST` টাইপ বাদ যায় না) | `--yes` |
| `-q` | চুপচাপ mode | `-q` |
| `-h`, `--help` | Help দেখায় | `-h` |

### ৪.৮ `02.summary.txt` পড়া

```bash
cat $R/summaries/02.summary.txt
```

```text
Target:         weekmate.in
Scope mode:     regex
Unique hosts:   151
Alive URLs:     44
Alive hosts:    33
Screenshots:    33
Open ports:     64
Diff new/gone:  151/0
Target root:    /run/media/rishan/D0/BUG-BOUNTY/EMON/recon_target/wild.weekmate.in
```

| লাইন | মানে |
| --- | --- |
| `Target` | Root domain (বা exact-scope ফাইলের নাম) |
| `Scope mode` | `regex`, `exact` বা `cidr` |
| `Unique hosts` | `unique.txt`-এর লাইন সংখ্যা |
| `Alive URLs` / `Alive hosts` | `alive_urls.txt` / `alive_hosts.txt`-এর লাইন সংখ্যা |
| `Screenshots` | `screenshots/` folder-এ ছবির সংখ্যা। `-s` দিলে `0` স্বাভাবিক |
| `Open ports` | `ports/naabu.txt`-এর লাইন সংখ্যা। অর্থাৎ `host:port` জোড়ার সংখ্যা, host সংখ্যা না। `-p` দিলে `0` |
| `Diff new/gone` | `নতুন/হারানো`। `diff.txt`-এ `+` আর `-` লাইনের সংখ্যা। প্রথম run-এ সব host `+` হয় |
| `Target root` | Output folder-এর পুরো path |

**Diff-এ `0/0` মানে:** আগের snapshot থেকে কিছু বদলায়নি। এটা স্বাভাবিক।

**একটা ফাঁদ:** প্রতিটা run-এর শেষে (এমনকি `--only` দিয়ে চালালেও) summary চলে। সে `diff.txt` নতুন করে লেখে আর নতুন snapshot রাখে। তাই পরপর দুইবার চালালে দ্বিতীয়বার সবসময় `0/0` আসবে। কয়েক সপ্তাহ পরের run-এর পর `diff.txt` সাথে সাথে পড়ুন। মাঝে আর কিছু চালাবেন না।

---

## ৫. `--only` — আলাদা আলাদা phase চালানো

**খুব জরুরি:** `--only` একবারে **একটাই** phase নেয়। একাধিকবার লিখলে শুধু শেষেরটা কাজ করে। একাধিক phase চালাতে হলে loop ব্যবহার করুন।

Phase-এর নাম:

| Script | Phase নাম |
| --- | --- |
| 02 | `subs`, `probe_1`, `permute`, `brute`, `probe_2`, `crawl_subs`, `probe_3` (`probe` লিখলেও চলে), `screens`, `ports`, `nmap`, `summary` |
| 04 | `collect`, `scope`, `split`, `verify`, `summary` |

**`S` array — বারবার একই flag না লেখার উপায়:**

```bash
cd /run/media/rishan/D0/BUG-BOUNTY/EMON
export R=recon_target/wild.weekmate.in
S=(./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in')
"${S[@]}" --only probe_1 '*.weekmate.in'
```

`-o` আর `-x` আপনার মতো বদলান। Program-এ header লাগলে `--no-headers` সরিয়ে `-H1 <user>` দিন। `S` শুধু ওই terminal-এ থাকে। নতুন tmux window খুললে আবার সেট করতে হবে।

**কোন phase-এর আগে কী থাকতে হবে:**

| Phase | যা আগে থাকতে হবে |
| --- | --- |
| 02 `subs` | কিছু না (04-এর `urls/all_raw.txt` থাকলে বাড়তি hostname পাবে) |
| 02 `probe_1/2/3` | `subdomains/unique.txt` |
| 02 `permute` | `unique.txt` + gotator + dnsx + wordlist |
| 02 `brute` | `alive_urls.txt` (CeWL-এর জন্য) + dnsx |
| 02 `crawl_subs` | `subdomains/alive_urls.txt` |
| 02 `screens` | `alive_urls.txt` |
| 02 `ports` | `subdomains/alive_hosts.txt` |
| 02 `nmap` | `ports/naabu.txt` + `ports/hosts_open.txt` |
| 04 `scope` | `urls/all_raw.txt` |
| 04 `split`, `verify` | `urls/archive_scoped.txt` |
| `summary` (দুটোতেই) | কিছু না |

**Probe skip সতর্কতা:** `--only probe_2` বা `--only probe_3` দিলে `unique.txt` না বদলালে আগের ফল ব্যবহার হয় (httpx চলে না)। জোর করতে `--force --only probe_3`:

```bash
"${S[@]}" --force --only probe_3 '*.weekmate.in'
```

**সাধারণ recipe:**

```bash
# (ক) Screenshot বাদ দিয়ে পুরো run
"${S[@]}" -s '*.weekmate.in'

# (খ) nmap বাদ, কিন্তু ports চলুক
"${S[@]}" -n '*.weekmate.in'

# (গ) crawl_subs বাদ দিয়ে বাকিটা: একটা একটা করে চালান
for p in screens ports nmap; do "${S[@]}" --yes --only $p '*.weekmate.in'; done

# (ঘ) crawl_subs থেকে শেষ পর্যন্ত জোর করে চালান
for p in crawl_subs probe_3 screens ports nmap; do "${S[@]}" --yes --only $p '*.weekmate.in'; done

# (ঙ) শুধু summary নতুন করে
"${S[@]}" --only summary '*.weekmate.in'
```

(ক) আর (খ)-তে আগের শেষ হওয়া phase আপনা থেকেই skip হয়। যে phase আবার চালাতে চান সেটার জন্য `--only` ব্যবহার করুন।

---

## ৬. Environment variables আর tunables

### ৬.১ Environment থেকে পড়া হয় (command-এর সামনে লিখলে কাজ করে)

| Variable | Default | কী করে | কখন বদলাবেন |
| --- | --- | --- | --- |
| `GLF_MAX` | `200` | GoLinkFinder কয়টা JS ফাইল দেখবে | JS বেশি এমন target-এ |
| `GLF_TIMEOUT` | `15` | প্রতি JS-এ কত সেকেন্ড | Server ধীর হলে |
| `GLF_PAR` | `4` | কয়টা worker একসাথে চলবে | TLS-sensitive target-এ কমান |
| `GLF_DELAY` | `1` | Worker-এর বিরতি (সেকেন্ড) | Speed কমাতে চাইলে বাড়ান |
| `GLF_TOTAL` | `300` | মোট সময়সীমা (সেকেন্ড) | বড় crawl-এ বাড়ান |
| `NAABU_FAST_PORTS` | `100` | Stage 1-এ port সংখ্যা | সাধারণত বদলানোর দরকার নেই |
| `NAABU_FULL_TOP_PORTS` | `1000` | Stage 2-এ top port সংখ্যা | আরও গভীরে scan চাইলে |
| `NMAP_WAF_RATIO` | `0.50` | WAF ধরার অনুপাত | সীমারেখার host ভুল দলে পড়লে |
| `NMAP_WAF_MIN_PORTS` | `20` | WAF ধরতে ন্যূনতম open port | ওপরের মতোই |
| `SECLISTS_DIR` | `/opt/SecLists` | SecLists কোথায় আছে (permute আর brute-এর default wordlist) | অন্য জায়গায় থাকলে |
| `PSL_FILE` | `/usr/share/publicsuffix/public_suffix_list.dat` | Public Suffix List (শুধু reconlib-এর `public_suffix_root` পড়ে। 02 আর 04 এটা ব্যবহার করে না) | সাধারণত কখনও না |

### ৬.২ Script-এর ভেতরে ঠিক করা (env দিয়ে বদলায় না)

নিচের মানগুলো script-এর শুরুতে সরাসরি লেখা (`NAME=মান`)। তাই `export` করলেও কাজ হয় না। এগুলো বদলায় শুধু `--fast` দিলে, অথবা script ফাইল নিজে edit করলে `[সোর্স যাচাই করুন]`।

| Variable | Default | `--fast` দিলে | কী করে |
| --- | --- | --- | --- |
| `SUBFINDER_RL` | `5` | `20` | subfinder rate limit |
| `HTTPX_RL` | `10` | `50` | httpx rate limit |
| `HTTPX_THREADS` | `10` | `50` | httpx thread |
| `NAABU_RATE` | `100` | `500` | naabu packet rate |
| `NAABU_C` | `10` | `25` | naabu concurrency |
| `GOW_THREADS` | `2` | `5` | gowitness thread |
| `GOW_DELAY` | `3` | `1` | gowitness বিরতি |
| `NMAP_MAXRATE` | `50` | `200` | nmap `--max-rate` |
| `DNSX_RL` | `50` | `200` | dnsx rate limit |
| `DNSX_T` | `20` | বদলায় না | dnsx thread |
| `KATANA_RL` | `3` | `30` | katana rate limit |
| `KATANA_C` | `2` | বদলায় না | katana concurrency |

**04:** কোনো env var পড়ে না। Rate শুধু `--rate <N>` দিয়ে বদলায়।

### ৬.৩ তিনটা preset

```bash
# ১) Conservative (default): আলাদা কিছু লাগে না
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers '*.weekmate.in'

# ২) TLS-sensitive target: কম parallel
GLF_PAR=2 GLF_DELAY=1 ./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers '*.weekmate.in'

# ৩) Large crawl: বেশি JS, বেশি সময়
GLF_MAX=400 GLF_TOTAL=600 ./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers '*.weekmate.in'
```

> **সতর্কতা:** Program-এর নিয়মে স্পষ্ট অনুমতি না থাকলে **`--fast` ব্যবহার করবেন না**। এটা সব rate বাড়িয়ে দেয়। চালানোর সময় আপনাকে `FAST` টাইপ করে নিশ্চিত করতে হয় (`--yes` দিলেও এটা বাদ যায় না)।

---

## ৭. Failure recovery — কী দেখছেন → কী করবেন

সাধারণ নিয়ম: Script মাঝপথে থেমে গেলে **একই কমান্ড আবার চালান**। শেষ হওয়া phase `[=] resuming: ...` বলে skip হয়। যেটা শেষ হয়নি সেটা শুরু থেকে চলে।

Log থেকে error খুঁজতে (নিচের table-এ বারবার এটা লাগে):

```bash
grep -E '\[!\]|\[x\]' $R/logs/02.run.log | tail -20
```

| কী দেখছেন | মানে কী | কী করতে হবে |
| --- | --- | --- |
| `Ctrl+C`, terminal বন্ধ, power চলে গেছে, drive খুলে গেছে | চলতে থাকা phase-এর marker নেই। শেষ হওয়া phase ঠিক আছে | Drive ফিরিয়ে আনুন (§১.২), তারপর **একই কমান্ড আবার** চালান |
| `drive HUNG` | `ls` ৫ সেকেন্ডে সাড়া দেয়নি | `Ctrl+C`, `cd ~`, remount (§১.২-এর ধাপ), তারপর `cd` করে একই কমান্ড |
| `skipping X (not installed)` (02-র screens, ports, nmap, crawl_subs) | Tool নেই। Marker লেখা হয়নি | Tool install করে **একই কমান্ড আবার** |
| `skipping findomain/assetfinder/... (not installed)` (02 `subs`) | অন্য source চলেছে, তাই `subs` marker লেখা হয়ে গেছে | Tool install করে `--only subs` (সাবধান: §৯) |
| `skipping gau/waybackurls/waymore (not installed)` (04) | ওই source বাদ পড়েছে। একটা থাকলেই চলে | Install করুন (নিচের কমান্ড), তারপর `--only collect` (আগে `urls/` backup নিন) |
| `every subs source failed -> subs hard-fails` | সব source ব্যর্থ, কিন্তু marker তবু লেখা হয়েছে (শুধু apex আছে) | Internet দেখুন, `rm $R/logs/02.subs.done` চালান, একই কমান্ড আবার দিন |
| `httpx produced no output` | Network বা WAF সমস্যা। Alive ফাইল খালি, marker নেই | Log দেখুন (ওপরের grep), ঠিক হলে `"${S[@]}" --only probe_1 '*.weekmate.in'` |
| `crawl_subs` খুব ধীর | Katana `-ct 5m` আর `GLF_TOTAL` দিয়ে সীমা বাঁধা, তবু দেরি হচ্ছে | `Ctrl+C` দিন, তারপর §৫-এর recipe (গ) চালান |
| 04: `429`, `Rate limit reached` বা `gau exited non-zero` | Provider limit ধরেছে | ৩০–৬০ মিনিট অপেক্ষা করুন, `urls/` backup নিন, §৩.৩-এর loop চালান |
| `skipping permute resolution: dnsx not installed` | Permute-এ dnsx লাগে। কিছু যোগ হয়নি, marker নেই | `dnsx` install করে `--permute ... --only permute` আবার চালান |
| `permute produced N candidates (>250000)` | Wordlist বড়। Permute কোনো host যোগ করেনি, exit code `1` | `~/permute-env.txt` (২০ শব্দ) ব্যবহার করুন, SecLists-5000 না (§৪.৪) |
| `scope not confirmed` (exit 2) | Prompt-এ `y` দেননি | আবার চালিয়ে `y` দিন, বা `--yes` যোগ করুন |
| `non-interactive stdin and no --yes` | Terminal ছাড়া চালিয়েছেন আর `--yes` দেননি | `--yes` যোগ করুন |
| `a different scope_exact.txt already exists in ...` | Output folder-এ অন্য একটা scope ফাইল আছে | নতুন `-o` folder দিন, অথবা `rm $R/scope_exact.txt` (সোর্সের বার্তায় `--force-scope` লেখা, কিন্তু ওই flag নেই) |
| `using exact mode from .../scope_exact.txt` (warning) | Folder-এ `scope_exact.txt` আছে, তাই regex না, exact mode চলছে | Regex চাইলে `rm $R/scope_exact.txt` |
| ভুল target-এ চালিয়ে ফেলেছেন | ভুল folder-এ output আর marker তৈরি হয়েছে | `rm -r recon_target/<ভুল-folder>`, তারপর ঠিক target-এ আবার |
| `ports: N host(s) classified as WAF/tarpit` বা `nmap skipped ... WAF/tarpit` | এটা প্রত্যাশিত আচরণ | `cat $R/ports/waf_suspicion.txt` (§৪.৬) |
| `ports: no clean hosts survived stage 1 classification` | সব host WAF-এর মতো দেখাচ্ছে | `waf_suspicion.txt` দেখুন, দরকারে `NMAP_WAF_RATIO` বদলে `--only ports` |
| `invalid GLF limit; skipping GoLinkFinder` | `GLF_*` মান ০-র বেশি পূর্ণসংখ্যা না | ঠিক মান দিয়ে `--only crawl_subs` |
| `crawl_subs failed: no hostname-discovery source completed successfully` | Katana আর subjs কোনোটাই সফল হয়নি | Tool ঠিক করে `--only crawl_subs` |
| `preflight: httpx (core for probing) is missing` (exit 2) | httpx নেই | Install করে আবার চালান |
| `unknown option` বা `invalid --only phase` (exit 2) | Flag বা phase-এর নামে ভুল | `./02-subdomain-recon.sh -h` দেখুন |

Tool install-এর কমান্ড (সোর্স আর README থেকে):

```bash
go install github.com/lc/gau/v2/cmd/gau@latest
go install github.com/tomnomnom/waybackurls@latest
pip install --break-system-packages waymore
go install -v github.com/projectdiscovery/httpx/cmd/httpx@latest
go install -v github.com/projectdiscovery/dnsx/cmd/dnsx@latest
```

**Exit code:**

| Code | মানে |
| --- | --- |
| `0` | যে phase চলেছে সবগুলো ঠিকঠাক শেষ হয়েছে |
| `1` | অন্তত একটা phase hard-fail করেছে (কাজ চেষ্টা করা হয়েছে, কিন্তু একটাও সফল হয়নি)। যেমন: সব subs source ব্যর্থ, permute-এ ২৫০,০০০ ছাড়ানো, crawl_subs ব্যর্থ, 04-এর সব source ব্যর্থ |
| `2` | কাজ শুরুর আগেই বন্ধ হয়েছে (ভুল argument, preflight ব্যর্থ, scope confirm হয়নি, scope ফাইলে সমস্যা) |

শেষ কমান্ডের exit code দেখতে:

```bash
echo $?
```

---

## ৮. 04 → 02 একসাথে চালানো (পুরো target)

**Day-1 ক্রম:**

| # | কী করবেন | সময় |
| --- | --- | --- |
| 1 | §০-এর ধাপ ১–৩ (`cd`, `export R`, `tmux new -s recon`) | তাৎক্ষণিক |
| 2 | 04 প্রথম run (§৩.২) | নিজের log থেকে মাপুন |
| 3 | 02 `--dry-run` (§৪.২) | তাৎক্ষণিক |
| 4 | 02 `-s -p` (fast pass) | README অনুযায়ী `subs` সাধারণত ২–৫ মিনিট। বাকিটা নিজে মাপুন |
| 5 | ফল পড়া (`unique.txt`, `alive_*`, summary) | — |
| 6 | 02 পুরো run (screens, ports, nmap) | নিজে মাপুন |
| 7 | ঐচ্ছিক: `--only permute`, `--only brute`, তারপর `--only probe_2` | §৪.৪, §৪.৫ |

সময় মাপতে: `grep 'Phase:' $R/logs/02.run.log` (প্রতি লাইনে সময় আছে)। নির্দিষ্ট সময়ের হিসাব সোর্সে নেই `[সোর্স যাচাই করুন]`।

**04 কীভাবে 02-কে সাহায্য করে:** 04 `urls/all_raw.txt` লেখে। 02-এর `subs` phase শুরুতে দেখে ফাইলটা আছে কি না। থাকলে সেখান থেকে hostname তুলে scope দিয়ে ছেঁকে `unique.txt`-এ যোগ করে।

**শর্ত:** দুটো script-ই একই `$R` folder-এ চলতে হবে (অর্থাৎ একই `-o`)।

তাই 04 আগে চালানো ভালো। তাহলে 02-এর `subs` phase আরও বেশি hostname পায়।

যদি 02-এর `subs` শেষ হওয়ার পরে 04 চালান, তাহলে hostname নিতে `subs` আবার চালাতে হবে। আগে backup নিন (কারণ §৯ দেখুন):

```bash
mkdir -p $R/backup && cp $R/subdomains/unique.txt $R/backup/unique.$(date +%F).txt
"${S[@]}" --only subs '*.weekmate.in'
```

**কয়েক সপ্তাহ পরে নতুন subdomain ধরতে:**

```bash
mkdir -p $R/backup && cp $R/subdomains/unique.txt $R/backup/unique.$(date +%F).txt
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' --force '*.weekmate.in'
cat $R/subdomains/diff.txt
```

```text
+ dev-new.weekmate.in
- old.weekmate.in
```

`+` মানে নতুন host, `-` মানে যেটা আর নেই।

বাকি script (00, 01, 03, 05–10) এই গাইডের বাইরে। পরের ধাপের জন্য toolkit-এর `README.md` দেখুন।

---

## ৯. Edge case আর সীমাবদ্ধতা

- Phase-এর মাঝখানে থামলে ওই phase শুরু থেকে আবার চলে। Resume শুধু phase শেষ হওয়ার পর কাজ করে।
- `--force` সব marker উপেক্ষা করে এবং `subs` আবার চালায়। এতে `unique.txt` নতুন করে বানানো হয়, আর permute, brute, crawl_subs যে host যোগ করেছিল সেগুলো হারিয়ে যায়। `--only subs` দিলেও একই হয়। তাই আগে backup নিন:

```bash
mkdir -p $R/backup && cp $R/subdomains/unique.txt $R/backup/unique.$(date +%F).txt
```

- `permute`, `brute`, `crawl_subs` শুধু regex mode-এ (domain target) চলে। Exact, IP বা CIDR mode-এ skip হয়।
- 04 IP, CIDR আর wildcard (`*.`) target নেয় না।
- একই folder-এ একসাথে দুটো run চালাবেন না। Marker গুলিয়ে যেতে পারে। সোর্সে কোনো lock নেই `[সোর্স যাচাই করুন]`।
- `subdomains/history/` folder প্রতি run-এ বড় হয়। বড় campaign-এর আগে size দেখে নিন:

```bash
du -sh $R
ls $R/subdomains/history | wc -l
```

- `nmap` skip হলে `nmap.done` লেখা হয় না। এটা ইচ্ছাকৃত (§৪.৬)।
- `permute` আর `brute` দুটোই এখন `dnsx -wd` দিয়ে wildcard ছাঁকে। কিন্তু আপনার dnsx-এ `-wd` না থাকলে দুটোতেই ছাঁকা কাজ করে না। চেক করতে: `dnsx -h 2>&1 | grep -- '-wd'`।
- নতুন `-x` দিলে আগে তৈরি ফাইলে সেটা নিজে থেকে প্রযোজ্য হয় না (শেষ হওয়া phase skip হয়)। প্রয়োগ করতে সংশ্লিষ্ট phase `--only` বা `--force` দিয়ে আবার চালান।
- প্রতিবার একই `-x`, `--no-headers` আর `-o` দিন। §৫-এর `S` array এটা সহজ করে।
- 02-র header httpx, katana, cewl আর gowitness-এ যায়। naabu, nmap, dnsx-এ যায় না।

---

## ১০. Cheat sheet

প্রতিটা কমান্ডের ওপরে এক লাইনে বলা আছে কমান্ডটা কী করে। সব কমান্ড `EMON` folder থেকে চলবে। Target বদলালে `weekmate.in`, `wild.weekmate.in` আর `-x` বদলান।

### ১০.১ প্রতিবার শুরুতে

```bash
# Working folder-এ যান
cd /run/media/rishan/D0/BUG-BOUNTY/EMON

# Output folder-এর shortcut ঠিক করুন
export R=recon_target/wild.weekmate.in

# নতুন tmux session খুলুন
tmux new -s recon

# আগের tmux session-এ ফিরে যান
tmux attach -t recon

# চলতে থাকা tmux session-এর তালিকা
tmux ls

# Drive ঠিক আছে কি না দেখুন
timeout 5 ls $R >/dev/null && echo "drive OK" || echo "drive HUNG"

# 02-র flag একবারে ঠিক করে রাখুন (পরে "${S[@]}" দিয়ে ব্যবহার করুন)
S=(./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in')
```

### ১০.২ Script 04 — সব উপায়ে চালানো

```bash
# Help দেখুন
./04-archive-url-recon.sh -h

# সাধারণ run (regex mode, শুধু passive)
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in weekmate.in

# একটা host বাদ দিয়ে
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in -x 'blog.weekmate.in' weekmate.in

# একাধিক host বা pattern বাদ দিয়ে (-x বারবার দিন)
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in -x 'blog.weekmate.in' -x '*.internal.weekmate.in' weekmate.in

# একটা নির্দিষ্ট subdomain-কে target করে
./04-archive-url-recon.sh -o ./recon_target/app.weekmate.in app.weekmate.in

# Output folder না দিলে default folder (recon_target/weekmate.in) ব্যবহার হয়
./04-archive-url-recon.sh weekmate.in

# Exact scope ফাইল দিয়ে (শুধু ফাইলে লেখা host in-scope)
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in --exact-scope ./scope.txt weekmate.in

# চুপচাপ mode (console-এ কম লেখা)
./04-archive-url-recon.sh -q -o ./recon_target/wild.weekmate.in weekmate.in

# সব marker উপেক্ষা করে সব phase আবার চালান
./04-archive-url-recon.sh --force -o ./recon_target/wild.weekmate.in weekmate.in

# শুধু এক একটা phase চালান
./04-archive-url-recon.sh --only collect -o ./recon_target/wild.weekmate.in weekmate.in
./04-archive-url-recon.sh --only scope -o ./recon_target/wild.weekmate.in weekmate.in
./04-archive-url-recon.sh --only split -o ./recon_target/wild.weekmate.in weekmate.in
./04-archive-url-recon.sh --only summary -o ./recon_target/wild.weekmate.in weekmate.in

# collect থেকে split পর্যন্ত একটা একটা করে চালান (rate limit-এর পর)
for p in collect scope split; do ./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in --only $p weekmate.in; done

# Live verify (target-এ request যায়!) — Header সহ, rate কম
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in -H1 your_h1_username --rate 2 --verify weekmate.in

# Verify, HackerOne-এর বদলে Bug-Bounty header দিয়ে
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in -HBB your_username --rate 2 --verify weekmate.in

# Verify, নিজের তৈরি header দিয়ে
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in -H "X-Test: 1" --rate 2 --verify weekmate.in

# Verify, header ছাড়া (program অনুমতি দিলে)
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in --no-headers --rate 2 --verify weekmate.in

# Verify, y/N প্রশ্ন ছাড়া
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in -H1 your_h1_username --verify --yes weekmate.in

# শুধু verify phase আবার চালান
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in -H1 your_h1_username --rate 2 --verify --only verify weekmate.in

# collect আবার চালানোর আগে urls/ backup
cp -r $R/urls $R/urls.bak.$(date +%F-%H%M)
```

### ১০.৩ Script 02 — সব উপায়ে চালানো

**Target-এর ধরন:**

```bash
# Help দেখুন
./02-subdomain-recon.sh -h

# পুরো domain (apex + সব subdomain)। Quote ব্যবহার করুন
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers '*.weekmate.in'

# Plain domain দিয়েও একই (www. থাকলে script কেটে দেয়)
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers weekmate.in

# শুধু api-* ধরনের subdomain-এর মধ্যে সীমাবদ্ধ (wildcard narrowing)
./02-subdomain-recon.sh -o ./recon_target/api.weekmate.in --no-headers 'api-*.weekmate.in'

# একটা IP
./02-subdomain-recon.sh -o ./recon_target/ip-203.0.113.10 --no-headers 203.0.113.10

# একটা CIDR (১০২৪ ঠিকানার বেশি হলে চলে না)
./02-subdomain-recon.sh -o ./recon_target/cidr-203.0.113.0_24 --no-headers 203.0.113.0/24

# Exact hostname তালিকা দিয়ে (আগে scope.txt বানিয়ে নিন)
printf '%s\n' 'app.weekmate.in' 'api.weekmate.in' > ./scope.txt
./02-subdomain-recon.sh -o ./recon_target/weekmate-exact --no-headers --exact-scope ./scope.txt

# Exact scope + একটা নাম (শুধু output folder-এর নামে কাজে লাগে)
./02-subdomain-recon.sh -o ./recon_target/weekmate-exact --no-headers --exact-scope ./scope.txt weekmate.in
```

(IP, CIDR আর exact mode-এ `subs` শুধু scope-এর host তালিকা বসায়। `permute`, `brute`, `crawl_subs` skip হয়।)

**সাধারণ run:**

```bash
# শুধু plan দেখুন, কিছু চালাবেন না
./02-subdomain-recon.sh --dry-run -o ./recon_target/wild.weekmate.in --no-headers '*.weekmate.in'

# Fast first pass: screenshot আর port scan বাদ
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -s -p '*.weekmate.in'

# পুরো run (সব default phase)
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers '*.weekmate.in'

# y/N প্রশ্ন ছাড়া চালান
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers --yes '*.weekmate.in'

# চুপচাপ mode
./02-subdomain-recon.sh -q -o ./recon_target/wild.weekmate.in --no-headers '*.weekmate.in'

# সব marker উপেক্ষা করে সব phase আবার চালান (আগে unique.txt backup নিন)
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers --force '*.weekmate.in'
```

**Header আর scope:**

```bash
# HackerOne header সহ
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in -H1 your_h1_username '*.weekmate.in'

# Bug-Bounty header সহ
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in -HBB your_username '*.weekmate.in'

# নিজের header সহ
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in -H "X-Test: 1" '*.weekmate.in'

# কোনো header না (config ফাইল থাকলেও পাঠাবে না)
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers '*.weekmate.in'

# একটা host বাদ দিয়ে
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' '*.weekmate.in'

# একাধিক pattern বাদ দিয়ে (host, glob, IP, CIDR)
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' -x '*.internal.weekmate.in' -x '10.0.0.0/8' '*.weekmate.in'
```

**Skip আর port scan:**

```bash
# Screenshot বাদ
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -s '*.weekmate.in'

# nmap বাদ (naabu চলবে)
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -n '*.weekmate.in'

# naabu আর nmap দুটোই বাদ
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -p '*.weekmate.in'

# সব বাদ: screenshot আর port
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -s -p '*.weekmate.in'

# গভীর port scan (stage 2-এ 1-10000)
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers --deep '*.weekmate.in'
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -d '*.weekmate.in'
```

**Permute আর brute:**

```bash
# Permute (default SecLists wordlist। বেশিরভাগ target-এ ২৫০,০০০ সীমা ছাড়াবে, তাই ছোট wordlist ভালো)
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers --permute '*.weekmate.in'

# Permute, ছোট নিজের wordlist দিয়ে (প্রস্তাবিত)
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers --permute --permute-wordlist ~/permute-env.txt '*.weekmate.in'

# শুধু permute phase আবার চালান
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers --permute --permute-wordlist ~/permute-env.txt --only permute '*.weekmate.in'

# Brute (CeWL + SecLists-5000)
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers --brute '*.weekmate.in'

# Brute, বাড়তি role wordlist সহ
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers --brute --brute-wordlist ~/brute-roles.txt '*.weekmate.in'

# শুধু brute phase আবার চালান
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers --brute --brute-wordlist ~/brute-roles.txt --only brute '*.weekmate.in'

# Permute আর brute একসাথে
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers --permute --permute-wordlist ~/permute-env.txt --brute --brute-wordlist ~/brute-roles.txt '*.weekmate.in'
```

**Fast mode (program অনুমতি দিলে তবেই):**

```bash
# Rate বাড়ায়। চালালে প্রশ্ন আসবে, FAST টাইপ করে নিশ্চিত করতে হবে
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers --fast '*.weekmate.in'
```

**এক একটা phase চালানো (`--only`):**

```bash
# subs: subdomain জোগাড় (unique.txt নতুন করে বানায়)
"${S[@]}" --only subs '*.weekmate.in'

# probe_1: httpx দিয়ে alive চেক (সবসময় আবার চলে)
"${S[@]}" --only probe_1 '*.weekmate.in'

# permute: gotator + dnsx
"${S[@]}" --permute --permute-wordlist ~/permute-env.txt --only permute '*.weekmate.in'

# brute: CeWL + dnsx
"${S[@]}" --brute --brute-wordlist ~/brute-roles.txt --only brute '*.weekmate.in'

# probe_2: httpx আবার (unique.txt না বদলালে আগের ফল ব্যবহার করে)
"${S[@]}" --only probe_2 '*.weekmate.in'

# crawl_subs: katana + subjs + GoLinkFinder
"${S[@]}" --only crawl_subs '*.weekmate.in'

# probe_3: httpx আবার (probe লিখলেও একই)
"${S[@]}" --only probe_3 '*.weekmate.in'
"${S[@]}" --only probe '*.weekmate.in'

# probe জোর করে আবার চালান (cache উপেক্ষা)
"${S[@]}" --force --only probe_3 '*.weekmate.in'

# screens: gowitness screenshot
"${S[@]}" --only screens '*.weekmate.in'

# ports: দুই ধাপে naabu
"${S[@]}" --only ports '*.weekmate.in'

# ports, গভীর scan সহ
"${S[@]}" --deep --only ports '*.weekmate.in'

# nmap: খোলা port-এ service scan
"${S[@]}" --only nmap '*.weekmate.in'

# summary: সারাংশ, diff আর snapshot নতুন করে
"${S[@]}" --only summary '*.weekmate.in'

# --only=নাম আকারেও লেখা যায়
"${S[@]}" --only=probe_1 '*.weekmate.in'
```

**একাধিক phase একটা একটা করে (loop):**

```bash
# crawl_subs বাদ দিয়ে শুধু screens, ports, nmap
for p in screens ports nmap; do "${S[@]}" --yes --only $p '*.weekmate.in'; done

# crawl_subs থেকে শেষ পর্যন্ত
for p in crawl_subs probe_3 screens ports nmap; do "${S[@]}" --yes --only $p '*.weekmate.in'; done

# subs থেকে probe_3 পর্যন্ত (screens, ports, nmap ছাড়া)
for p in subs probe_1 probe_2 crawl_subs probe_3; do "${S[@]}" --yes --only $p '*.weekmate.in'; done
```

### ১০.৪ Environment variable দিয়ে চালানো

```bash
# TLS-sensitive target: কম parallel (প্রায় ২ req/s সর্বোচ্চ)
GLF_PAR=2 GLF_DELAY=1 "${S[@]}" --only crawl_subs '*.weekmate.in'

# আরও ধীর: ১ worker, ২ সেকেন্ড বিরতি (সর্বোচ্চ ০.৫ req/s)
GLF_PAR=1 GLF_DELAY=2 "${S[@]}" --only crawl_subs '*.weekmate.in'

# বড় crawl: বেশি JS, বেশি সময়
GLF_MAX=400 GLF_TOTAL=600 "${S[@]}" --only crawl_subs '*.weekmate.in'

# প্রতি JS-এ বেশি সময় দিন
GLF_TIMEOUT=30 "${S[@]}" --only crawl_subs '*.weekmate.in'

# WAF ধরার অনুপাত কমান
NMAP_WAF_RATIO=0.40 "${S[@]}" --only ports '*.weekmate.in'

# WAF ধরতে ন্যূনতম open port বাড়ান
NMAP_WAF_MIN_PORTS=30 "${S[@]}" --only ports '*.weekmate.in'

# Stage 1-এ ২০০ port, stage 2-এ ২০০০ port
NAABU_FAST_PORTS=200 NAABU_FULL_TOP_PORTS=2000 "${S[@]}" --only ports '*.weekmate.in'

# SecLists অন্য জায়গায় থাকলে
SECLISTS_DIR=/home/rishan/SecLists "${S[@]}" --permute --only permute '*.weekmate.in'
```

### ১০.৫ reconlib.sh দিয়ে সরাসরি পরীক্ষা

```bash
# reconlib-এর নিজের test
bash reconlib.sh --selftest

# একটা host in-scope কি না
( . ./reconlib.sh; scope_setup_regex "weekmate.in"; host_in_scope "api.weekmate.in" && echo IN_SCOPE || echo OUT )

# -x দিয়ে বাদ দেওয়া host পরীক্ষা
( . ./reconlib.sh; scope_setup_regex "weekmate.in"; EXCLUDE_PATTERNS=("blog.weekmate.in"); host_in_scope "blog.weekmate.in" && echo IN_SCOPE || echo OUT )

# Wildcard narrowing পরীক্ষা
( . ./reconlib.sh; scope_setup_regex "weekmate.in" "api-*.weekmate.in"; host_in_scope "api-prod.weekmate.in" && echo IN_SCOPE || echo OUT )

# CIDR scope পরীক্ষা
( . ./reconlib.sh; scope_setup_cidr "203.0.113.0/24"; host_in_scope "203.0.113.5" && echo IN_SCOPE || echo OUT )

# URL-এর তালিকা scope দিয়ে ছাঁকা
printf '%s\n' 'https://api.weekmate.in/v1' 'https://evil.com/x' | ( . ./reconlib.sh; scope_setup_regex "weekmate.in"; url_scope_filter )

# Folder-এর নাম (slug) কেমন হবে দেখুন
( . ./reconlib.sh; slug '*.weekmate.in' )

# একটা নাম বৈধ hostname কি না
( . ./reconlib.sh; is_hostname "api.weekmate.in" && echo valid || echo invalid )

# একটা tool install আছে কি না
( . ./reconlib.sh; have dnsx && echo "dnsx ok" || echo "dnsx missing" )
```

### ১০.৬ Output আর log দেখা

```bash
# সব marker আর শেষ হওয়ার সময়
for f in $R/logs/*.done; do echo $(basename $f) $(cat $f); done

# Log-এর শেষ ২০ লাইন
tail -n 20 $R/logs/02.run.log

# শুধু warning আর error
grep -E '\[!\]|\[x\]' $R/logs/02.run.log | tail -20

# কোন phase কখন শুরু হয়েছে (সময় মাপার জন্য)
grep 'Phase:' $R/logs/02.run.log | tail -15

# 04-এর log
tail -n 20 $R/logs/04.run.log

# Summary পড়া
cat $R/summaries/04.summary.txt
cat $R/summaries/02.summary.txt

# Host আর URL সংখ্যা
wc -l $R/subdomains/unique.txt $R/subdomains/alive_hosts.txt $R/subdomains/alive_urls.txt

# Alive URL-এর প্রথম ৩০টা
head -30 $R/subdomains/alive_urls.txt

# নতুন আর হারানো host (summary চালানোর পর সাথে সাথে পড়ুন)
cat $R/subdomains/diff.txt

# 04 URL-এর সংখ্যা
wc -l $R/urls/archive_scoped.txt $R/urls/js_urls.txt $R/urls/other_urls.txt

# আকর্ষণীয় path খোঁজা
grep -iE 'admin|login|api|swagger|graphql|config|backup|debug|internal|upload|token|redirect' $R/urls/other_urls.txt | head -50

# 04-এর URL থেকে hostname বের করে dev/staging ধরনের নাম খোঁজা
awk -F/ '{print $3}' $R/urls/archive_scoped.txt | cut -d: -f1 | LC_ALL=C sort -u | grep -iE '^(dev|stag|stg|test|qa|uat|admin|superadmin|internal)' | head -30

# WAF আর tarpit host-এর তালিকা
cat $R/ports/waf_suspicion.txt

# খোলা port
head $R/ports/naabu.txt

# nmap-এর ফল
head -50 $R/scans/nmap.txt

# crawl_subs-এর evidence
ls $R/urls/crawl_subs/
head $R/urls/crawl_subs/endpoint_host_evidence.tsv
wc -l $R/urls/crawl_subs/glf/completed.txt $R/urls/crawl_subs/glf/timed_out.txt $R/urls/crawl_subs/glf/failed.txt

# Cloudflare সংক্রান্ত log
grep -i 'cloudflare' $R/logs/02.run.log | tail

# 04-এর rate limit সংক্রান্ত log
grep -iE '429|rate limit|exited non-zero' $R/logs/04.run.log | tail

# Folder কত বড়, আর snapshot কয়টা
du -sh $R
ls $R/subdomains/history | wc -l

# শেষ কমান্ডের exit code
echo $?
```

### ১০.৭ Backup আর recovery

```bash
# unique.txt backup (--force বা --only subs চালানোর আগে অবশ্যই)
mkdir -p $R/backup && cp $R/subdomains/unique.txt $R/backup/unique.$(date +%F).txt

# Backup থেকে unique.txt ফিরিয়ে আনুন (তারিখ বদলে নিন)
cp $R/backup/unique.2026-12-05.txt $R/subdomains/unique.txt

# 04-এর urls/ folder backup
cp -r $R/urls $R/urls.bak.$(date +%F-%H%M)

# একটা phase-এর marker মুছুন (যাতে সেটা আবার চলে। subs-এর উদাহরণ)
rm $R/logs/02.subs.done

# Exact scope ফাইলের সমস্যা মেটান (regex mode-এ ফিরতে)
rm $R/scope_exact.txt

# ভুল target-এর folder মুছুন
rm -r recon_target/wrong-folder

# Drive hang-এর পর
cd ~
findmnt /run/media/rishan/D0 || echo "not mounted"
lsblk -f
udisksctl mount -b /dev/sdX1
cd /run/media/rishan/D0/BUG-BOUNTY/EMON && export R=recon_target/wild.weekmate.in
```

### ১০.৮ Flag এক লাইনে

**02:**

| Flag | এক লাইনে |
| --- | --- |
| `-o <dir>` | Output folder |
| `-x <pattern>` | Host বাদ (glob, IP, CIDR। একাধিকবার দেওয়া যায়) |
| `--exact-scope <file>` | শুধু ফাইলের host in-scope |
| `-H`, `-H1`, `-HBB`, `--no-headers` | Research header |
| `--permute`, `--permute-wordlist <f>` | gotator + dnsx |
| `--brute`, `--brute-wordlist <f>` | CeWL + dnsx |
| `-s`, `-n`, `-p` | Screenshot / nmap / সব port scan বাদ |
| `-d`, `--deep` | Stage 2-এ `-p 1-10000` |
| `--fast` | Rate বাড়ায় (`FAST` টাইপ লাগে) |
| `--force` | সব marker উপেক্ষা |
| `--only <phase>` | একটা phase (`--only=<phase>`ও চলে) |
| `--dry-run` | শুধু plan |
| `--yes` | y/N বাদ |
| `-q`, `-h` | চুপচাপ, help |

**04:** `-o`, `--exact-scope`, `-x`, `-H` / `-H1` / `-HBB` / `--no-headers`, `--rate`, `--verify`, `--force`, `--only`, `--yes`, `-q`, `-h`। অর্থ §৩.৭-এর table-এ।

### ১০.৯ Wordlist তৈরি

```bash
# Permute-এর জন্য ২০টা env শব্দ
cat > ~/permute-env.txt <<'EOF'
dev
develop
development
stg
stage
staging
test
testing
qa
uat
preprod
prod
sandbox
demo
beta
alpha
internal
int
preview
canary
EOF

# Brute-এর জন্য ১১টা role শব্দ
cat > ~/brute-roles.txt <<'EOF'
admin
superadmin
jenkins
gitlab
grafana
kibana
jira
vpn
sso
portal
api
EOF
```

---

## যাচাই বাকি

সোর্স পড়ে যেগুলো মেলেনি বা যেখানে অনুমান করতে হয়েছে। এগুলো নিজে একবার দেখে নিন।

1. **Permute বদলেছে:** আপনার দেওয়া নতুন 02 সংস্করণে permute এখন dnsx দিয়ে resolve করে। এই গাইড সেই নতুন সংস্করণ অনুযায়ী লেখা। আগের সংস্করণ চালালে §৪.৪ মিলবে না।
2. **dnsx-এ `-wd` না থাকলে:** `_dnsx_resolve`-এর fallback অংশ wildcard উত্তর `wildcard_ans.txt`-এ জমায়, কিন্তু candidate ছাঁকতে সেই ফাইল ব্যবহার করে না। তাই এই অবস্থায় permute আর brute দুটোতেই wildcard ছাঁকা কাজ করে না। আপনার dnsx-এ `-wd` আছে কি না নিজে দেখে নিন।
3. **Cloudflare বার্তা:** `blocked by Cloudflare challenge, try -headless` লাইনটা `02-subdomain-recon.sh`-এ নেই (`grep -i cloudflare` কিছু দেয় না)। Katana-র stderr `logs/02.run.log`-এ যায়, তাই সেখানে থাকতে পারে। Script নিজে katana-কে `-headless` দেয় না, তাই `-headless` যোগ করা মানে script edit।
4. **`--only` শুধু একটা phase নেয়:** `ONLY` একটাই চলক, পরের `--only` আগেরটাকে মুছে দেয়। তাই একাধিক `--only` flag দিয়ে লেখা recipe কাজ করবে না। এই গাইডে loop দেওয়া আছে।
5. **Rate চলক env দিয়ে বদলায় না:** `SUBFINDER_RL`, `HTTPX_RL`, `HTTPX_THREADS`, `NAABU_RATE`, `NAABU_C`, `GOW_THREADS`, `GOW_DELAY`, `NMAP_MAXRATE`, `DNSX_RL`, `DNSX_T`, `KATANA_RL`, `KATANA_C` script-এ সরাসরি অ্যাসাইন করা। শুধু `GLF_*`, `NAABU_FAST_PORTS`, `NAABU_FULL_TOP_PORTS`, `NMAP_WAF_RATIO`, `NMAP_WAF_MIN_PORTS`, `SECLISTS_DIR`, `PSL_FILE` env থেকে পড়ে।
6. **GLF rate comment:** সোর্সের comment `GLF_PAR=2 GLF_DELAY=1` কে `~0.8 req/s` বলে। কিন্তু সূত্র `GLF_PAR / GLF_DELAY` অনুযায়ী ২ হয় (request-এর নিজের সময় যোগ হলে একটু কম হতে পারে)।
7. **`--force-scope`:** `copy_exact_scope`-এর error বার্তায় `--force-scope` লেখা, কিন্তু parser-এ এই flag নেই। গাইডে "নতুন `-o` folder দিন বা `scope_exact.txt` মুছুন" লেখা আছে।
8. **04-এর `URLSCAN_API_KEY` আর `429 Rate limit reached`:** সোর্সে কোনোটাই নেই। `urlscan` শুধু `gau --providers` তালিকায় আছে। 429 বার্তা tool-এর নিজের stderr-এ `logs/04.run.log`-এ থাকার কথা। নিজে দেখে নিন।
9. **আপনার দেওয়া আসল run-এর সংখ্যা সোর্সে নেই:** `dev-solar.weekmate.in`-এর ১৫৮/১০০০, ২৫৮ সেকেন্ড, WAF-এর ৭৮%, brute-এ ৩–১৫ host আর ৪–৬ মিনিট। এগুলো আপনার বিবরণ থেকে নেওয়া। সোর্সের comment শুধু বলে "আসল host প্রায় ৫% পর্যন্ত, partial tarpit প্রায় ১৫%"।
10. **Email tracking উদাহরণ:** `email.weekmate.in/latest/index.php/...` শুধু বোঝানোর নমুনা, আসল 04 run-এর output না। আসল উদাহরণ §৩.৫-এর কমান্ড দিয়ে নিজের data থেকে বের করুন।
11. **Wordlist দুটো:** `~/permute-env.txt` (২০ শব্দ) আর `~/brute-roles.txt` (১১ শব্দ) — শব্দগুলো আপনার বিবরণে ছিল না, গাইড-লেখক প্রস্তাব করেছে। নিজের মতো বদলান।
12. **04 `--verify` subset workaround** (§৩.৬): কোড পড়ে বের করা। কোনো flag এটা সরাসরি সমর্থন করে না। আগে ১০টা URL দিয়ে পরীক্ষা করুন।
13. **nmap শুধু clean host-এ:** কোড `ports/hosts_open.txt`-এর host-এ চালায় (tarpit host `naabu.txt` থেকে আগেই মুছে যায়)। ফল একই দাঁড়ায়, কিন্তু আলাদা "clean list" ধরে চলে না।
14. **Stage 2 recheck-এর সীমা স্থির:** ২০ আর ০.১৫ script-এর ভেতরে লেখা। `NMAP_WAF_*` এগুলো নিয়ন্ত্রণ করে না।
15. **সময়ের হিসাব:** সোর্সের বাইরে একমাত্র তথ্য README-র "subs ~2–5 min typical"। বাকি সময় নিজের log থেকে মাপুন।
16. **`PSL_FILE`:** শুধু `reconlib.sh`-এর `public_suffix_root` পড়ে। 02 বা 04 এটা ডাকে না।
17. **একসাথে দুটো run:** একই folder-এ দুই run-এ marker গুলিয়ে যাওয়ার কোনো lock বা guard সোর্সে নেই। এটা `begin_phase`-এর আচরণ দেখে করা অনুমান।
18. **Drive recovery কমান্ড** (`findmnt`, `lsblk`, `udisksctl`): Ubuntu-র সাধারণ কমান্ড, toolkit সোর্সের অংশ না।
19. **Cheat sheet-এর IP/CIDR/exact-scope উদাহরণ:** কোড পড়ে লেখা। এগুলো আসল run করে দেখা হয়নি। প্রথমে `--dry-run` দিয়ে দেখে নিন।
