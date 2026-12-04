# Recon Toolkit — Operation Guide (02 · 04 · reconlib)

> এই গাইডের প্রতিটি flag, env var, phase নাম ও path সরবরাহ করা সোর্স (`02-subdomain-recon.sh` v2.1.0, `04-archive-url-recon.sh` v2.0.0, `reconlib.sh` v2.0.0) থেকে নেওয়া। সোর্সে যা নেই, সেখানে `[সোর্স যাচাই করুন]` লেখা আছে এবং শেষে `## যাচাই বাকি` অংশে তালিকা আছে।
> শুধু যে program-এ আপনি অংশ নিয়েছেন এবং যে asset in-scope, তার ওপরেই চালান।

---

## ০. এক নজরে — Day-1 order

নতুন target-এ প্রথমবার: **04 (passive) আগে, তারপর 02 (active)**। নিচের ছয়টি ধাপ ওপর থেকে নিচে একটানা চালান। Target বদলালে `weekmate.in` আর `<OOS>` (out-of-scope pattern) বদলান।

```bash
# ধাপ ১ — working directory (প্রতিবার নতুন terminal-এ আগে এটা)
cd /run/media/rishan/D0/BUG-BOUNTY/EMON

# ধাপ ২ — output root-এর shortcut (সব inspect কমান্ড এই $R ব্যবহার করে)
export R=recon_target/wild.weekmate.in

# ধাপ ৩ — tmux session (terminal বন্ধ হলেও কাজ চলবে)
tmux new -s recon

# ধাপ ৪ — Script 04: passive archive (target-এ কোনো request যায় না)
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in -x 'blog.weekmate.in' weekmate.in

# ধাপ ৫ — Script 02, fast first pass: screenshots (-s) ও ports (-p) বাদ
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' -s -p '*.weekmate.in'

# ধাপ ৬ — Script 02, পুরো run: আগের phase resume হবে, শুধু screens/ports/nmap চলবে
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' '*.weekmate.in'
```

কোন লাইন বদলাবেন: `weekmate.in` → আপনার target; `wild.weekmate.in` → `wild.<target>`; `-x 'blog.weekmate.in'` → program-এর out-of-scope host (না থাকলে `-x ...` অংশ মুছে দিন)।

> **দুটো জিনিস মনে রাখুন:** (১) 02-এর target সবসময় quote-এ দিন (`'*.weekmate.in'`), নইলে shell `*` expand করে ফেলে। (২) 02 শুরুতে `Proceed? [y/N]` জিজ্ঞেস করবে; `y` লিখে Enter চাপুন (অথবা `--yes` দিন)।

tmux থেকে বেরোতে: `Ctrl+b` তারপর `d`। ফিরতে:

```bash
tmux attach -t recon
```

**"Done" দেখতে কেমন:** target-এর জন্য marker ফাইল থাকবে এবং summary পড়া যাবে।

```bash
for f in $R/logs/*.done; do echo $(basename $f) $(cat $f); done
cat $R/summaries/04.summary.txt
cat $R/summaries/02.summary.txt
```

```text
02.subs.done 2026-12-05 10:41:12
02.probe_1.done 2026-12-05 10:44:03
04.collect.done 2026-12-05 10:20:31
```

(তারিখ/সময় উদাহরণ। `02.summary.txt` পড়ার নিয়ম §৪.৮-এ।)

কিছু ভেঙে গেলে সরাসরি **§৭ (Failure recovery)** দেখুন। বেশিরভাগ ক্ষেত্রে উত্তর একটাই: **একই কমান্ড আবার চালান**।

---

## ১. Environment setup

### ১.১ Directory, `$R`, tmux

প্রতিটি নতুন terminal বা tmux window-তে এই দুই লাইন আগে চালাতে হবে।

```bash
cd /run/media/rishan/D0/BUG-BOUNTY/EMON
export R=recon_target/wild.weekmate.in
```

Target বদলালে শুধু `wild.weekmate.in` অংশ বদলান। `$R` একটি relative path, তাই `cd` ছাড়া কাজ করবে না।

| কাজ | কমান্ড |
| --- | --- |
| নতুন session | `tmux new -s recon` |
| detach (কাজ চলতে থাকবে) | `Ctrl+b` তারপর `d` |
| আবার attach | `tmux attach -t recon` |
| session তালিকা | `tmux ls` |
| নতুন window (একটা আটকে গেলে) | `Ctrl+b` তারপর `c` |

### ১.২ Drive health check

External drive (`/run/media/rishan/D0/`) run-এর মাঝে hang করতে বা eject হতে পারে। কোনো কিছু সন্দেহ হলে আগে এটা চালান:

```bash
timeout 5 ls $R >/dev/null && echo "drive OK" || echo "drive HUNG"
```

```text
drive OK
```

`drive HUNG` এলে: চলমান script-এ `Ctrl+C`, তারপর drive-এর বাইরে থেকে নিচের কমান্ড। (এগুলো Ubuntu-র সাধারণ কমান্ড, toolkit-এর অংশ নয়; `/dev/sdX1` নিজের device দিয়ে বদলান, `lsblk -f` দেখাবে।)

```bash
cd ~
findmnt /run/media/rishan/D0 || echo "not mounted"
lsblk -f
udisksctl mount -b /dev/sdX1
cd /run/media/rishan/D0/BUG-BOUNTY/EMON && export R=recon_target/wild.weekmate.in
```

Mount ফিরলে আগের script কমান্ডটাই আবার চালান; marker থাকা phase skip হবে (§৭)।

### ১.৩ Marker inspection

প্রতিটি শেষ হওয়া phase `logs/<NN>.<phase>.done` ফাইল রাখে; ভেতরে শেষ হওয়ার সময় লেখা থাকে।

```bash
for f in $R/logs/*.done; do echo $(basename $f) $(cat $f); done
```

```text
02.subs.done 2026-12-05 10:41:12
02.probe_1.done 2026-12-05 10:44:03
```

যে phase-এর marker নেই, সেটি এখনও শেষ হয়নি (বা skip হয়েছে)। লুকানো ফাইল `logs/.02.probe_sig` marker নয়; এটি probe-এর signature cache (§৪.৩)।

### ১.৪ Log দেখা

```bash
tail -n 20 $R/logs/02.run.log
grep -E '\[!\]|\[x\]' $R/logs/02.run.log | tail -20
```

04-এর জন্য `02` বদলে `04` লিখুন (`$R/logs/04.run.log`)। `[!]` মানে warning, `[x]` মানে error (§২.৫)।

```text
[10:44:03] probe_1: 42 alive URLs on 31 hosts
[10:44:03] # ---- Phase: permute ----
```

---

## ২. reconlib.sh — shared foundation

`reconlib.sh` এমন library যা 02 ও 04 `source` করে। সরাসরি চালানোর জিনিস নয়; একমাত্র ব্যতিক্রম নিজের test:

```bash
bash reconlib.sh --selftest
```

```text
reconlib.sh selftest: ALL PASS
```

`FAILURES ABOVE` এলে library-র কোনো logic ভেঙেছে; ওপরের `FAIL:` লাইনগুলো দেখুন।

### ২.১ Scope mode: exact / regex / CIDR

`SCOPE_MODE` তিনটির একটি হয়। কোনটি হবে তা script ঠিক করে:

| Mode | কখন নির্বাচিত হয় | কীভাবে membership ঠিক হয় |
| --- | --- | --- |
| `exact` | `--exact-scope <file>` দিলে, অথবা root-এ `scope_exact.txt` থাকলে (ফাইল আগে প্রাধান্য পায়, `warn` আসে) | host অবশ্যই ফাইলের তালিকায় থাকতে হবে (`EXACT_SCOPE_SET`) |
| `regex` | ফাইল নেই এবং target বৈধ hostname (সাধারণ ক্ষেত্র: `weekmate.in`) | `scope_setup_regex`: anchored ERE `^([a-z0-9_]...\.)*weekmate\.in$`; apex ও যেকোনো depth-এর subdomain মেলে; ঐচ্ছিক wildcard glob (`api-*.weekmate.in`) দিলে `WILDCARD_RE` দিয়ে আরও সংকুচিত হয় |
| `cidr` | শুধু 02, target IP বা CIDR হলে | host IPv4 হতে হবে এবং range-এর ভেতরে থাকতে হবে |

**`-x` exclusion:** যেকোনো mode-এ `host_in_scope` শেষে `exclude_match` চালায়। `-x` pattern তিন ধরনের: domain glob (`'*.internal.weekmate.in'`), literal host/IP, CIDR (শুধু IP host-এর বিরুদ্ধে)। মিললে host বাদ।

**Decision functions:** `host_in_scope <host>` একটি host-এর জন্য 0/1 দেয়; `scope_filter` hostname-এর stream ছাঁকে; `url_scope_filter` URL-এর stream ছাঁকে (URL থেকে host বের করে `host_in_scope` চালায়)।

কোনো script না চালিয়ে scope পরীক্ষা (cwd হতে হবে `EMON`; target বদলালে `weekmate.in` বদলান):

```bash
# demo: load reconlib into a shell, set regex scope, test a host
( . ./reconlib.sh; scope_setup_regex "weekmate.in"; host_in_scope "api.weekmate.in" && echo IN_SCOPE || echo OUT )
```

```text
IN_SCOPE
```

আরও কয়েকটি পরীক্ষা:

```bash
# suffix-confusion: notweekmate.in অবশ্যই OUT হবে
( . ./reconlib.sh; scope_setup_regex "weekmate.in"; host_in_scope "notweekmate.in" && echo IN_SCOPE || echo OUT )

# -x exclusion কাজ করছে কি
( . ./reconlib.sh; scope_setup_regex "weekmate.in"; EXCLUDE_PATTERNS=("blog.weekmate.in"); host_in_scope "blog.weekmate.in" && echo IN_SCOPE || echo OUT )

# wildcard narrowing: শুধু api-* মিলবে
( . ./reconlib.sh; scope_setup_regex "weekmate.in" "api-*.weekmate.in"; host_in_scope "www.weekmate.in" && echo IN_SCOPE || echo OUT )

# URL তালিকা ছাঁকা
printf '%s\n' 'https://api.weekmate.in/v1' 'https://evil.com/x' | ( . ./reconlib.sh; scope_setup_regex "weekmate.in"; url_scope_filter )
```

```text
OUT
OUT
OUT
https://api.weekmate.in/v1
```

### ২.২ Marker ও resume

| Function | কাজ |
| --- | --- |
| `_marker <phase>` | marker path বানায়: `$LOG_DIR/<SCRIPT_ID>.<phase>.done` (যেমন `logs/02.subs.done`) |
| `resume_ok <phase> <output>` | `true` হয় যদি: `--force` নেই, `--only` নেই, marker আছে, এবং output ফাইল খালি নয় (directory হলে ভেতরে অন্তত একটি ফাইল)। `true` হলে log-এ `[=] resuming: <phase> (output exists)` |
| `begin_phase <phase>` | ওই phase-এর marker মোছে; **পূর্ণ run-এ (`--only` ছাড়া) পরের সব phase-এর marker-ও মোছে** |
| `mark_done <phase>` | marker-এ বর্তমান সময় লেখে (phase সফল শেষে) |
| `selected <phase>` | `--only` না থাকলে সবসময় true; থাকলে শুধু ওই একটি phase |

তিনটি নিয়ম যা মনে রাখলেই চলবে:

1. Resume হয় **phase-এর সীমানায়**, phase-এর মাঝখানে কখনও নয়। মাঝপথে থামলে ওই phase শুরু থেকে চলবে।
2. `--only <phase>` দিলে `resume_ok` সবসময় false: ওই phase জোর করে চলে।
3. Phase আবার চললে (পূর্ণ run-এ) তার পরের সব marker মুছে যায়, তাই পরের phase-ও চলবে। `--only` দিয়ে এই ক্যাসকেড এড়ানো যায়।

### ২.৩ Header

```bash
mkdir -p ~/.config/recon
cat > ~/.config/recon/headers.conf <<'EOF'
# Name: value  (প্রতি লাইনে একটি; # দিয়ে comment)
X-HackerOne-Research: your_h1_username
EOF
```

`your_h1_username` নিজের username দিয়ে বদলান।

| Flag | ফল |
| --- | --- |
| `-H "Name: value"` | কাস্টম header (repeatable) |
| `-H1 <user>` | `X-HackerOne-Research: <user>` |
| `-HBB <user>` | `X-Bug-Bounty: <user>` |
| `--no-headers` | config ও CLI সব header বন্ধ |

CLI header একই নামের config header-কে হারায়। Header শুধু target-এ যাওয়া phase-এ লাগে (02: httpx, katana, cewl, gowitness)। Third party (crt.sh, archive) কখনও header পায় না। 04-তে header শুধু `--verify` phase-এ প্রযোজ্য।

**Redaction (log-এ গোপন তথ্য ঢাকা):** header-এর **নাম** `REDACT_RE='(token|key|secret|auth|password|cookie)'`-এর সাথে মিললে `redact_header` মান `[REDACTED]` করে। `redact_text` log-এর টেক্সটে `Bearer <x>` এবং যেকোনো ৩২+ অক্ষরের `[A-Za-z0-9_-]` ধারাও `[REDACTED]` করে। তাই লম্বা path/token log-এ `[REDACTED]` দেখালে ভয় পাবেন না।

### ২.৪ ছোট helper

| Helper | কাজ |
| --- | --- |
| `rate_sleep <N>` | প্রতি request-এর পর `1/N` সেকেন্ড ঘুমায় (`bc` থাকলে; না থাকলে ১ সেকেন্ড) |
| `have <cmd>` | কমান্ড install করা আছে কি (`command -v`) |
| `count_lines <file>` | ফাইলের লাইন সংখ্যা; ফাইল না থাকলে `0` |
| `usort` | `LC_ALL=C sort -u` |

```bash
( . ./reconlib.sh; have gau && echo "gau ok" || echo "gau missing"; count_lines $R/urls/all_raw.txt )
```

### ২.৫ Logging

| Function | কাজ (এক লাইনে) |
| --- | --- |
| `log` | সবুজ রঙে console + log ফাইলে `[HH:MM:SS] বার্তা` |
| `say` | রঙ ছাড়া একই (সাধারণ তথ্য) |
| `warn` | হলুদ; বার্তা `[` দিয়ে শুরু না হলে `[!]` যোগ করে |
| `err` | লাল, stderr-এ, `[x]` prefix |
| `die [code] msg` | `err` দিয়ে বার্তা লিখে exit (code না দিলে `1`) |
| `cmdlog` | শুধু log ফাইলে `CMD: ...` লেখে (console-এ নয়) |

---

## ৩. Script 04 — Passive archive harvesting (04-archive-url-recon.sh)

**কী করে:** `gau`, `waybackurls`, `waymore` দিয়ে Wayback/Common Crawl/OTX/URLScan থেকে পুরনো URL জোগাড় করে, scope দিয়ে ছাঁকে, JS ও অন্য URL আলাদা করে। `collect`, `scope`, `split`, `summary` ধাপে **target-এ কোনো traffic যায় না**। শুধু `--verify` দিলে target-এ request যায়।

**সীমা:** 04 শুধু hostname বা root domain নেয়। IP, CIDR বা wildcard (`*.weekmate.in`) target দিলে বাতিল (exit 2)। 04 `*.` ছাড়া `weekmate.in` লিখুন।

### ৩.১ Phase ও output

Phase তালিকা (`PHASES=(collect scope split verify summary)`):

| Phase | কাজ | Marker | Output ফাইল |
| --- | --- | --- | --- |
| `collect` | তিন tool চালিয়ে URL সংগ্রহ | `logs/04.collect.done` | `urls/raw/gau.txt`, `urls/raw/waybackurls.txt`, `urls/raw/waymore.txt`, `urls/all_raw.txt` |
| `scope` | fragment (`#...`) কেটে scope-filter | `logs/04.scope.done` (output খালি হলে marker হয় না) | `urls/archive_scoped.txt`, `urls/archive_discarded.txt` |
| `split` | JS (`.js`/`.mjs`) ও বাকি আলাদা | `logs/04.split.done` | `urls/js_urls.txt`, `urls/other_urls.txt` |
| `verify` (opt-in) | `--verify` দিলে live probe | `logs/04.verify.done` | `urls/archive_verified.txt` (`<status>\t<URL>`) |
| `summary` | সারাংশ | **নেই**, প্রতিবার চলে | `summaries/04.summary.txt` |

### ৩.২ Canonical first run

```bash
cd /run/media/rishan/D0/BUG-BOUNTY/EMON
export R=recon_target/wild.weekmate.in
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in -x 'blog.weekmate.in' weekmate.in
```

`weekmate.in` ও `wild.weekmate.in` বদলান; `-x` out-of-scope host (না থাকলে বাদ)।

```text
[10:20:31] collected: 18234 unique raw URLs (pre-scope-filter)
[10:20:32] scope filter (regex mode): kept 17102 of 18234, discarded 1132
[10:20:33] split: 2210 JS URLs, 14892 other URLs
```

(সংখ্যা উদাহরণ।)

> **কীভাবে বুঝব সফল হয়েছে:** তিনটি লাইনই এসেছে, এবং `cat $R/summaries/04.summary.txt`-এ `Raw URLs` শূন্য নয়। শেষে `echo $?` চালালে `0`।

কোনো tool install না থাকলে `skipping gau (not installed) -> go install ...` ধরনের `[!]` লাইন আসে। একটি tool থাকলেই চলে; তিনটিই না থাকলে preflight-এ exit 2।

### ৩.৩ Rate limit (429) ও API key

**Rate limit:** archive provider (বিশেষত `gau`-র URLScan অংশ) limit মারলে সেই tool non-zero exit করতে পারে এবং log-এ `gau exited non-zero` warning আসে। সোর্সে `429 Rate limit reached` লেখা কোনো বার্তা নেই; ওটা tool-এর নিজের stderr, যা `logs/04.run.log`-এ জমে `[সোর্স যাচাই করুন]`। খুঁজতে:

```bash
grep -iE '429|rate limit|exited non-zero' $R/logs/04.run.log | tail
```

**পুনরুদ্ধার:** ৩০–৬০ মিনিট অপেক্ষা করুন। `collect` চললে `raw/*.txt` আবার লেখা হয় (ব্যর্থ tool-এর ফাইল খালি হয়ে যেতে পারে), তাই আগে `urls/` backup নিন, তারপর collect থেকে split পর্যন্ত আলাদা আলাদা চালান (`--only` একসাথে একটাই phase নেয়):

```bash
cp -r $R/urls $R/urls.bak.$(date +%F-%H%M)
for p in collect scope split; do
  ./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in -x 'blog.weekmate.in' --only $p weekmate.in
done
```

**`URLSCAN_API_KEY`:** এই নামের কোনো env var সরবরাহ করা সোর্সে নেই। `gau` কমান্ডে `urlscan` provider দেওয়া আছে, কিন্তু key-র ব্যবহার gau-র নিজস্ব config-এর ব্যাপার `[সোর্স যাচাই করুন]`। Key না থাকলে 04 ভাঙে না; URLScan থেকে কম বা কোনো ফল না-ও আসতে পারে এবং বাকি provider ও tool চলে।

### ৩.४ Output পড়া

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
| `urls/raw/*.txt` | প্রতিটি tool-এর কাঁচা ফল |
| `urls/all_raw.txt` | সব tool-এর union (scope-এর আগে; 02 এখান থেকে hostname নেয়) |
| `urls/archive_scoped.txt` | in-scope URL |
| `urls/archive_discarded.txt` | বাদ পড়া URL (audit-এর জন্য) |
| `urls/js_urls.txt` | path `.js`/`.mjs`-এ শেষ হওয়া URL |
| `urls/other_urls.txt` | বাকি সব |

আকর্ষণীয় path খোঁজা:

```bash
grep -iE 'admin|login|api|swagger|graphql|config|backup|debug|internal|upload|token|redirect' $R/urls/other_urls.txt | head -50
```

### ৩.৫ কেন 04 subdomain discovery-তে সবচেয়ে মূল্যবান

Transactional email-এর tracking link প্রায়ই এমন URL হয়: `https://email.weekmate.in/latest/index.php/...`। Archive-এ এসব URL জমে থাকে, এবং এগুলোর hostname (`dev-*`, `staging-*`, `superadmin` ইত্যাদি) পাবলিক subdomain source-এ আসে না। 04 এই URL-গুলো `urls/all_raw.txt`-এ রাখে; 02-এর `subs` phase সেখান থেকে hostname বের করে scope-filter-এর পর `unique.txt`-এ ঢোকায় (log: `harvested hostnames from urls/all_raw.txt`)।

> উপরের URL একটি **চিত্রিত নমুনা**; আপনার নিজের run-এর আসল উদাহরণ সোর্সে নেই `[সোর্স যাচাই করুন]`। নিজের data থেকে বের করুন:

```bash
sed -E 's#^[a-zA-Z]+://##; s#[/?\#:].*$##' $R/urls/archive_scoped.txt | LC_ALL=C sort -u | grep -iE '^(dev|stag|stg|test|qa|uat|admin|superadmin|internal)' | head -30
```

### ৩.৬ `--verify` সতর্কতা

> **সতর্কতা:** `--verify` **target-এ live request পাঠায়** (প্রতি URL-এ একটি `curl`, default `--rate 5`, ১০ সেকেন্ড timeout), একটার পর একটা, তাই হাজার হাজার URL-এ **কয়েক ঘণ্টা** লাগতে পারে। **কোনো checkpoint নেই:** মাঝপথে থামলে phase শুরু থেকে চলে (ফাইল কেটে নতুন করে লেখা হয়)। শুধু বাছাই করা ছোট subset-এ চালান।

Marker-এর হিসাব: `2xx`, `3xx`, `401`, `403`, `405` status পেলে `archive_verified.txt`-এ `<status>\t<URL>` লেখা হয়।

সোর্স অনুযায়ী `verify` পুরো `archive_scoped.txt` পড়ে; আলাদা subset চালানোর কোনো flag নেই। কোড পড়ে বের করা একটি workaround (প্রথমে ১০টি URL দিয়ে পরীক্ষা করুন) `[সোর্স যাচাই করুন]`:

```bash
mkdir -p recon_target/wild.weekmate.in.verify/urls
grep -iE 'admin|api|swagger|graphql' $R/urls/other_urls.txt | head -200 > recon_target/wild.weekmate.in.verify/urls/archive_scoped.txt
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in.verify -x 'blog.weekmate.in' -H1 your_h1_username --rate 2 --verify --only verify weekmate.in
```

`your_h1_username` নিজের দিয়ে বদলান। `y/N` confirmation আসবে; `--yes` দিলে এটি বাদ যায়।

```text
[11:02:10] verify: 37 URLs returned a recorded status (of 200 probed)
```

### ৩.৭ 04 Flags

| Flag | কাজ | উদাহরণ |
| --- | --- | --- |
| `-o <dir>` | target root | `-o ./recon_target/wild.weekmate.in` |
| `--exact-scope <file>` | exact hostname তালিকা | `--exact-scope ./verified_candidates.txt` |
| `-x <pattern>` / `--exclude` | exclude (repeatable) | `-x 'blog.weekmate.in'` |
| `-H`, `-H1`, `-HBB`, `--no-headers` | header (verify-এ) | `-H1 myuser` |
| `--rate <N>` | verify-এর req/sec (default 5) | `--rate 2` |
| `--verify` | live probe চালু | `--verify` |
| `--force` | সব marker উপেক্ষা | `--force` |
| `--only <phase>` | একটি phase: `collect\|scope\|split\|verify\|summary` | `--only split` |
| `--yes` | y/N confirmation বাদ (শুধু verify) | `--yes` |
| `-q`, `-h` | quiet, help | `-h` |

04-তে কোনো environment variable পড়া হয় না (`RATE` ভেতরের চলক, `--rate` দিয়ে বদলায়)।

---

## ৪. Script 02 — Subdomain recon (02-subdomain-recon.sh)

### ৪.১ Phase order ও marker table

ক্রম: `subs → probe_1 → permute → brute → probe_2 → crawl_subs → probe_3 → screens → ports → nmap → summary`

| Phase | কাজ | Marker (`logs/`) | Primary output | নির্ভরতা |
| --- | --- | --- | --- | --- |
| `subs` | passive source + `urls/all_raw.txt` harvest | `02.subs.done` | `subdomains/unique.txt`, `subdomains/raw/amass_raw.txt` | (04-এর `all_raw.txt` ঐচ্ছিক) |
| `probe_1` | httpx | `02.probe_1.done` | `subdomains/alive_urls.txt`, `alive_hosts.txt`, `index.json` | `unique.txt` |
| `permute` (opt-in) | gotator | `02.permute.done` | `unique.txt`-এ যোগ | `unique.txt`, gotator, wordlist |
| `brute` (opt-in) | CeWL + dnsx | `02.brute.done` | `unique.txt`-এ যোগ, `wordlists/custom_wordlist.txt` | `alive_urls.txt` (CeWL), dnsx |
| `probe_2` | httpx আবার | `02.probe_2.done` | alive ফাইল হালনাগাদ | `unique.txt` |
| `crawl_subs` | katana + subjs + GoLinkFinder | `02.crawl_subs.done` | `urls/crawl_subs/*`, `unique.txt`-এ যোগ | `alive_urls.txt` |
| `probe_3` | httpx আবার (`--only probe` = এটি) | `02.probe_3.done` | alive ফাইল হালনাগাদ | `unique.txt` |
| `screens` | gowitness | `02.screens.done` | `screenshots/` | `alive_urls.txt` |
| `ports` | দুই-ধাপ naabu | `02.ports.done` | `ports/naabu.txt`, `hosts_open.txt`, `hosts_clean.txt`, `waf_suspicion.txt` | `alive_hosts.txt` |
| `nmap` | nmap -sV | `02.nmap.done` | `scans/nmap.txt` | `ports/naabu.txt`, `hosts_open.txt` |
| `summary` | diff + snapshot + সারাংশ | **নেই; প্রতি invocation-এ চলে** | `summaries/02.summary.txt`, `subdomains/diff.txt`, `subdomains/history/unique.<UTC>.txt` | — |

বিশেষ নিয়ম: `probe_N` ও `screens`, `ports`, `nmap`-এর marker শুধু output খালি না হলে লেখা হয়। Exact/IP/CIDR mode-এ `subs` শুধু scope host তালিকা বসায় এবং `permute`, `brute`, `crawl_subs` skip হয়।

Marker-এ সব phase আছে কি দেখতে §১.৩-এর loop ব্যবহার করুন।

### ৪.২ First run — dry-run, তারপর fast mode

**ধাপ ১: dry-run (network নেই, শুধু log লেখা হয়)**

```bash
cd /run/media/rishan/D0/BUG-BOUNTY/EMON
export R=recon_target/wild.weekmate.in
./02-subdomain-recon.sh --dry-run -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' '*.weekmate.in'
```

`weekmate.in`, `-x` বদলান। কোনো prompt আসে না।

```text
[10:30:01] DRY RUN -- no network, no writes (except logs). Plan:
[10:30:01]   scope mode: regex  root/file: weekmate.in  exclusions: 1
[10:30:01]   phase permute: skipped (opt-in / mode)
```

কী পড়বেন: `scope mode` ও `root/file` ঠিক আছে কি; প্রতিটি `phase X:` লাইনে `will run` বা `skipped (...)`; শেষে `rates:` লাইনে কোন রেট প্রযোজ্য; `current unique.txt` লাইনে আগের run-এর সংখ্যা বা `n/a (first run)`।

**ধাপ ২: fast two-stage first run**

```bash
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' -s -p '*.weekmate.in'
```

কেন এভাবে: `-s` (screenshot বাদ) ও `-p` (naabu+nmap বাদ) দিলে সবচেয়ে ধীর ও noisy অংশ বাদ যায়; ২০–৩০ মিনিটের মধ্যে আপনি আগে hostname ও alive তালিকা পাবেন এবং সেগুলো দেখে সিদ্ধান্ত নিতে পারবেন কী চালাবেন। Skip হওয়া phase-এর marker লেখা হয় না, তাই পরে `-s -p` ছাড়া একই কমান্ড চালালে কেবল screens/ports/nmap চলবে।

```text
[10:41:12] subs: 640 raw, 112 in-scope unique
[10:44:03] probe_1: 42 alive URLs on 31 hosts
```

> **কীভাবে বুঝব সফল হয়েছে:** `subs:` ও `probe_N:` লাইন এসেছে; `ls $R/logs/*.done`-এ `02.subs.done`, `02.probe_1.done`, `02.probe_3.done` আছে; `echo $?` = `0`। `1` এলে §৭-এর exit code অংশ দেখুন।

**এরপর পড়ুন:**

```bash
wc -l $R/subdomains/unique.txt $R/subdomains/alive_hosts.txt $R/subdomains/alive_urls.txt
cat $R/summaries/02.summary.txt
head -30 $R/subdomains/alive_urls.txt
```

| ফাইল | কী |
| --- | --- |
| `subdomains/unique.txt` | scope-filtered সব candidate host (apex সহ) |
| `subdomains/alive_hosts.txt` | httpx-এ সাড়া দেওয়া host |
| `subdomains/alive_urls.txt` | সাড়া দেওয়া URL |
| `summaries/02.summary.txt` | সারাংশ (§৪.৮) |

### ৪.৩ Phase-by-phase walkthrough

শুরুতে একটি তথ্য: প্রতিটি phase `# ---- Phase: <নাম> ----` লাইন লেখে। তাই কোন phase কত সময় নিল তা বের করা যায়:

```bash
grep 'Phase:' $R/logs/02.run.log | tail -15
```

**`subs`:** `findomain`, `assetfinder`, `subfinder` (`-rl 5`), `amass enum`, crt.sh (`curl` ও `jq` লাগে) চালায়। 04 আগে চললে `urls/all_raw.txt` থেকে hostname নেয়। সব কাঁচা hostname যায় `subdomains/raw/amass_raw.txt`-এ (ছাঁকা হয়নি), scope-filter করে apex সহ `unique.txt`-এ।

```text
[10:41:12] harvested hostnames from urls/all_raw.txt
[10:41:12] subs: 640 raw, 112 in-scope unique
```

পুনরুদ্ধার: কিছু tool না থাকলে শুধু `skipping X (not installed)` আসে এবং marker তবু লেখা হয়; ফলে tool install করে পুনরায় নিতে `--only subs` দিন (সতর্কতা: `unique.txt` নতুন করে বানায়, §৯)। সব source ব্যর্থ হলে §৭।

**`probe_1`, `probe_2`, `probe_3` (httpx):** `httpx -l unique.txt -rl 10 -threads 10 -timeout 10 -retries 1 -json -title -tech-detect -status-code -cdn -silent`। Binary হিসেবে `httpx` বা `httpx-toolkit` চলে।

**Signature-based skip:** `probe_2` ও `probe_3` আগে `unique.txt`-এর SHA1 `logs/.02.probe_sig`-এর সাথে মেলায়। না বদলালে httpx আবার চলে না:

```text
[10:50:20] [=] probe_2: unique.txt unchanged since last probe; reusing results
```

`probe_1`-এ এই skip নেই (`--only probe_1` সবসময় আবার probe করে)। `probe_2/3` জোর করতে:

```bash
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' --force --only probe_3 '*.weekmate.in'
```

```text
[10:55:02] probe_3: 44 alive URLs on 33 hosts
```

পুনরুদ্ধার: `httpx produced no output` এলে §৭ দেখুন। httpx না থাকলে preflight `core: httpx` বলে exit 2 দেয়।

**`permute`** (opt-in) — বিস্তারিত §৪.৪। **`brute`** (opt-in) — বিস্তারিত §৪.৫।

**`crawl_subs`:** Alive URL-এ `katana` (`-jc -kf robotstxt -d 3 -ct 5m -rl 3 -c 2`, scope regex সহ), `subjs`, এবং সীমাবদ্ধ `GoLinkFinder` চালায়। `-kf all` ব্যবহার হয় না (sitemap-এর অনিয়ন্ত্রিত বিস্তার এড়াতে); `-kf robotstxt` রাখা হয়েছে।

GoLinkFinder-এর নিয়ন্ত্রণ (environment থেকে পড়া হয়):

| Variable | Default | মানে |
| --- | --- | --- |
| `GLF_MAX` | `200` | সর্বোচ্চ কতটি JS ফাইল (অগ্রাধিকার অনুযায়ী) |
| `GLF_TIMEOUT` | `15` | প্রতি ফাইলে সর্বোচ্চ সেকেন্ড |
| `GLF_PAR` | `4` | সমান্তরাল worker |
| `GLF_DELAY` | `1` | প্রতি worker-এর প্রতিটি request-এর পর বিরতি (সেকেন্ড) |
| `GLF_TOTAL` | `300` | পুরো GoLinkFinder ধাপের মোট সেকেন্ড বাজেট |

**Effective rate সূত্র:** `GLF_PAR / GLF_DELAY` req/s (সর্বোচ্চ টেকসই হার)। Default `4 / 1 = 4` req/s। (সোর্সের comment-এ `GLF_PAR=2 GLF_DELAY=1` কে `~0.8 req/s` বলা আছে, সূত্রে ২ আসে; পার্থক্য `## যাচাই বাকি`-তে।)

```bash
GLF_PAR=2 GLF_DELAY=1 ./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' --only crawl_subs '*.weekmate.in'
```

মান অবশ্যই ধনাত্মক পূর্ণসংখ্যা (`GLF_DELAY` দশমিক হতে পারে)। ভুল মান হলে `invalid GLF limit; skipping GoLinkFinder`।

```text
[11:05:10] GoLinkFinder: 87 prioritized JS files; workers=4 delay=1s per-file=15s total=300s
[11:09:48] GoLinkFinder: completed=80 timed_out=5 failed=2 endpoint_hosts=0
[11:09:49] crawl_subs: unique.txt 112 -> 112 (+0)
```

**GoLinkFinder-এর ফল hostname তালিকা নয়, endpoint evidence।** তাই `endpoint_hosts=0` বা `(+0)` একটি **বৈধ উত্তর**, ব্যর্থতা নয়। Evidence দেখতে:

```bash
ls $R/urls/crawl_subs/
wc -l $R/urls/crawl_subs/glf/completed.txt $R/urls/crawl_subs/glf/timed_out.txt $R/urls/crawl_subs/glf/failed.txt
head $R/urls/crawl_subs/endpoint_host_evidence.tsv
```

Hostname candidate `probe_3` পর্যন্ত HTTP-confirmed নয়।

**Cloudflare challenge আচরণ:** কিছু site-এ crawler Cloudflare challenge-এ আটকে যায়। আপনার দেওয়া বার্তাটি (`blocked by Cloudflare challenge, try -headless`) সরবরাহ করা 02 সোর্সে **কোথাও লেখা নেই** `[সোর্স যাচাই করুন]`; katana-র stderr `logs/02.run.log`-এ যায়, তাই সেখানে খুঁজুন:

```bash
grep -i 'cloudflare' $R/logs/02.run.log | tail
```

তিনটি পথ: (১) কয়েক ঘণ্টা পরে `--only crawl_subs` আবার চালানো; (২) headless Chromium সহ crawl। 02 নিজে katana-কে `-headless` দেয় না, তাই এটি script সম্পাদনা (বা 06-এর `--headless`) দাবি করে `[সোর্স যাচাই করুন]`; (৩) যা পেয়েছেন তাকেই evidence ধরে 05/06-এ যাওয়া (এই গাইডের বাইরে; §৮)।

পুনরুদ্ধার: crawl অতি ধীর হলে `Ctrl+C` দিয়ে §৫-এর "crawl বাদ" recipe চালান। কোনো discovery source সফল না হলে `crawl_subs failed: ...` এবং exit code ১।

**`screens` (gowitness):** `gowitness scan file -f alive_urls.txt --threads 2 --delay 3`। গোনা হয় `.png`, `.jpg`, `.jpeg`, `.webp`। Custom header দিলে এবং gowitness-এ `--header` না থাকলে phase skip হয় (header ছাড়া traffic এড়াতে)।

```text
[11:30:44] screens: 31 screenshots
```

পুনরুদ্ধার: gowitness না থাকলে `skipping screens: gowitness not installed`; install করে একই কমান্ড আবার (marker নেই বলে চলবে)।

**`ports`:** দুই-ধাপ naabu (§৪.৬)। **`nmap`:** শুধু naabu-র `ports/hosts_open.txt`-এর host-এ `nmap -sV --version-light -Pn -T3 --max-rate 50 -p <ports> <host>` চালায়। tarpit/WAF host আগেই বাদ পড়ায় এটি কার্যত clean host-এর জন্য। কিছু skip হলে (`-n`, `-p`, nmap না থাকা, open port না থাকা) **`nmap.done` লেখা হয় না**, তাই পরে আবার চালালে আবার চেষ্টা হয় (ইচ্ছাকৃত)।

**`summary`:** §৪.৮।

### ৪.৪ `--permute` — কীভাবে কাজ করে, কখন নিরাপদ

**কাজ:** `gotator -sub unique.txt -perm <wordlist> -depth 1 -numbers 3 -mindup -adv -md -silent`। অর্থাৎ বিদ্যমান subdomain × wordlist × (`-adv`, `-md`, `-numbers 3`) গুণিতক। Wordlist default: `$SECLISTS_DIR/Discovery/DNS/subdomains-top1million-5000.txt` (`SECLISTS_DIR` না থাকলে `/opt/SecLists`)।

**২,৫০,০০০ সীমা:** candidate ২৫০,০০০-এর বেশি হলে permute **একটি host-ও যোগ করে না**, এবং script শেষে exit code **১** (`HARD_FAIL`) দেয়। Default SecLists-5000 বেশিরভাগ target-এ এটি ছাড়িয়ে যাবে।

```text
[11:40:12] [!] permute produced 1312400 candidates (>250000); pass a smaller --permute-wordlist
```

> **Wildcard-DNS সতর্কতা (সবচেয়ে গুরুত্বপূর্ণ):** `permute` candidate-গুলো `dnsx` দিয়ে **resolve করে না**। Candidate সরাসরি scope-filter হয়ে `unique.txt`-এ ঢোকে। Target-এ wildcard DNS থাকলে (যেকোনো নাম resolve হয়) `unique.txt` ভুয়া host-এ ভরে যাবে এবং পরের httpx/naabu/nmap সব নষ্ট। **চালানোর আগে অবশ্যই পরীক্ষা করুন:**

```bash
dig +short test-$(date +%s)-zzz.weekmate.in
```

**ফাঁকা (কিছুই না ছাপলে) = নিরাপদ। কিছু ছাপলে = এই target-এ `--permute` চালাবেন না।** (`dig` না থাকলে: `sudo apt install -y dnsutils`।)

**প্রস্তাবিত wordlist (২০টি env শব্দ):**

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

চালানো (`--only permute` দিলে পরের phase-এর marker মোছে না):

```bash
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' --permute --permute-wordlist ~/permute-env.txt --only permute '*.weekmate.in'
```

```text
[11:45:30] permute: unique.txt 112 -> 143 (+31)
```

এরপর নতুন host যাচাই করতে `--only probe_2` (signature বদলেছে, তাই আবার probe হবে)।

কেন env শব্দ permute-এ, role শব্দ brute-এ: permute বিদ্যমান নামের সাথে জোড়া লাগে (`api` → `api-staging`), তাই env শব্দ মানায়। `jenkins`-এর মতো role শব্দ আলাদা নাম (`jenkins.weekmate.in`), তাই brute-এ যায়।

`--permute` পূর্ণ run-এ (without `--only`) দিলে পরের সব marker মুছে `screens/ports/nmap` আবার চলবে; তাই `--only permute` ভালো।

### ৪.৫ `--brute` — কীভাবে কাজ করে, কী পাওয়া যায়

**কাজ:** (ক) প্রথম ২০টি alive URL-এ `cewl -d 1 -m 4 --lowercase` → `wordlists/custom_wordlist.txt`; (খ) CeWL শব্দ + SecLists-5000 + ঐচ্ছিক `--brute-wordlist <f>` মিলিয়ে; (গ) `<word>.weekmate.in` বানিয়ে `dnsx` দিয়ে resolve করে `unique.txt`-এ মেশানো।

**Wildcard-নিরাপদ:** `dnsx -wd weekmate.in` wildcard উত্তর ছেঁটে ফেলে (dnsx-এ `-wd` না থাকলে ফলব্যাক হিসেবে দুই-pass ব্যবস্থা)। তাই wildcard DNS target-এও brute নিরাপদ। (permute-এর সাথে এটাই পার্থক্য।)

**সাধারণ ফল:** সাধারণত ৩–১৫টি host, সময় ৪–৬ মিনিট। এটি আপনার আগের অভিজ্ঞতা; সোর্সে নেই `[সোর্স যাচাই করুন]`।

**প্রস্তাবিত wordlist (১১টি role শব্দ):**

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

**`unique.txt A -> B (+N)` পড়া:** `A` আগের host সংখ্যা, `B` এখনকার, `N` নতুন যোগ হওয়া। `+0` মানে নতুন কিছু পাওয়া যায়নি (ব্যর্থতা নয়)।

> **কীভাবে বুঝব সফল হয়েছে:** `brute:` লাইন এসেছে এবং `ls $R/logs/02.brute.done` আছে। `skipping brute resolution: dnsx not installed` এলে marker নেই; dnsx install করে আবার চালান। Brute-এর পর `--only probe_2` চালিয়ে নতুন host যাচাই করুন।

### ৪.৬ দুই-ধাপ port scan (WAF বনাম partial-tarpit বনাম আসল)

কিছু host (WAF/tarpit) প্রায় সব port-এ "open" বলে; nmap তখন বানানো port-এ সময় নষ্ট করে। 02 তাই দুই ধাপে ছাঁকে।

| ধাপ | কী চলে | সিদ্ধান্ত |
| --- | --- | --- |
| Stage 1 | সব alive host-এ `naabu -top-ports 100` (`NAABU_FAST_PORTS`) | host-এর open সংখ্যা ≥ `NMAP_WAF_MIN_PORTS` (২০) **এবং** অনুপাত ≥ `NMAP_WAF_RATIO` (০.৫০) হলে **WAF suspicious**: `ports/waf_suspicion.txt`-এ, পরের scan/nmap থেকে বাদ |
| Stage 2 | শুধু clean host-এ `naabu -top-ports 1000` (`NAABU_FULL_TOP_PORTS`); `--deep` দিলে `-p 1-10000` | `ports/naabu.txt` (`host:port`) |
| Stage 2 recheck | clean host-এর open সংখ্যা ≥ ২০ **এবং** open/scanned ≥ ১৫% | **partial tarpit**: `naabu.txt` থেকে মুছে, `waf_suspicion.txt`-এ "Stage-2 partial tarpits" অংশে |

**অঙ্ক:** ১০০০ port-এ আসল host সাধারণত ৫%-এর নিচে (২–৫%); partial tarpit ≈ ১৫%; আক্রমণাত্মক WAF stage 1-এই ৫০%+ (আপনার মাপা উদাহরণ ৭৮%)। ১৫% ও ২০ সীমা script-এর ভেতরে স্থির (env দিয়ে বদলায় না)। আপনার আগের run-এর উদাহরণ: `dev-solar.weekmate.in` stage 2-এ ১০০০-এর মধ্যে ১৫৮ সাড়া দিয়েছিল (১৫.৮%); ধরা না পড়লে nmap আনুমানিক ২৫৮ সেকেন্ড বানানো port-এ খরচ করত। এই সংখ্যাগুলো সোর্সে নেই `[সোর্স যাচাই করুন]`।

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

**Env variable (শুধু কারণ থাকলে বদলান, default ঠিক করা আছে):**

```bash
NMAP_WAF_RATIO=0.40 ./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' --only ports '*.weekmate.in'
```

| Variable | Default | প্রভাব |
| --- | --- | --- |
| `NAABU_FAST_PORTS` | `100` | stage 1 classifier port সংখ্যা |
| `NAABU_FULL_TOP_PORTS` | `1000` | stage 2 top-ports সংখ্যা |
| `NMAP_WAF_RATIO` | `0.50` | WAF শ্রেণিবিভাগের অনুপাত |
| `NMAP_WAF_MIN_PORTS` | `20` | WAF হতে ন্যূনতম open port |

অবৈধ মান দিলে script নীরবে default-এ ফেরে।

**`nmap.done` কেন skip-এ লেখা হয় না:** `nmap` skip হলে (`-n`, `-p`, nmap নেই, `no open ports`) marker তৈরি হয় না। ফলে পরে অন্য threshold বা tool নিয়ে `--only ports` ও `--only nmap` চালালে phase আবার চেষ্টা করে।

> **কীভাবে বুঝব সফল হয়েছে:** `ports: N open on M hosts` লাইন আসে এবং `02.ports.done` থাকে। `ports: no clean hosts survived ...` এলে সব host WAF/tarpit ছিল; `waf_suspicion.txt` দেখুন।

### ৪.৭ Flags reference (02)

| Flag | কাজ | উদাহরণ |
| --- | --- | --- |
| **Target input** | | |
| `<target>` | `example.com`, `'*.example.com'`, `'api-*.example.com'`, IP, CIDR (≤১০২৪ ঠিকানা) | `'*.weekmate.in'` |
| `--exact-scope <file>` | literal hostname তালিকা (`scope_exact.txt`-এ কপি হয়) | `--exact-scope ./verified_candidates.txt` |
| `-o <dir>` | target root | `-o ./recon_target/wild.weekmate.in` |
| **Scope control** | | |
| `-x <pattern>` / `--exclude` | বাদ দেওয়া host (glob/IP/CIDR, repeatable) | `-x '*.internal.weekmate.in'` |
| **Headers** | | |
| `-H "Name: value"` | কাস্টম header | `-H "X-Test: 1"` |
| `-H1 <user>` | `X-HackerOne-Research` | `-H1 myuser` |
| `-HBB <user>` | `X-Bug-Bounty` | `-HBB myuser` |
| `--no-headers` | সব header বন্ধ | `--no-headers` |
| **Opt-in noisy** | | |
| `--permute` | gotator (regex mode-এ) | `--permute` |
| `--permute-wordlist <f>` | permute wordlist | `--permute-wordlist ~/permute-env.txt` |
| `--brute` | CeWL + SecLists brute | `--brute` |
| `--brute-wordlist <f>` | default দুটির ওপর বাড়তি | `--brute-wordlist ~/brute-roles.txt` |
| `--fast` | রেট বাড়ায় (টাইপ করে `FAST` নিশ্চিত করতে হয়) | `--fast` (§৬) |
| **Skip controls** | | |
| `-s` | screenshot বাদ | `-s` |
| `-n` | nmap বাদ (naabu চলে) | `-n` |
| `-p` | naabu ও nmap দুটোই বাদ | `-p` |
| `-d`, `--deep` | stage 2-এ `naabu -p 1-10000` | `-d` |
| **Resume control** | | |
| `--force` | সব marker উপেক্ষা | `--force` |
| **Phase selection** | | |
| `--only <phase>` | একটি phase: `subs\|probe_1\|permute\|brute\|probe_2\|crawl_subs\|probe_3\|screens\|ports\|nmap\|summary`; `probe` = `probe_3` | `--only ports` |
| **Safety / output** | | |
| `--dry-run` | পরিকল্পনা ছাপে; network নেই | `--dry-run` |
| `--yes` | y/N scope confirmation বাদ (`FAST`-এর টাইপ নিশ্চিতকরণ নয়) | `--yes` |
| `-q` | quiet | `-q` |
| `-h`, `--help` | help | `-h` |

### ৪.৮ `02.summary.txt` ব্যাখ্যা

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
| `Target` | root domain (বা exact-scope ফাইল) |
| `Scope mode` | `regex` / `exact` / `cidr` |
| `Unique hosts` | `unique.txt`-এর লাইন |
| `Alive URLs` / `Alive hosts` | `alive_urls.txt` / `alive_hosts.txt`-এর লাইন |
| `Screenshots` | `screenshots/`-এ `.png/.jpg/.jpeg/.webp` সংখ্যা; `-s` দিলে `0` স্বাভাবিক |
| `Open ports` | `ports/naabu.txt`-এর লাইন, অর্থাৎ `host:port` জোড়ার সংখ্যা (host সংখ্যা নয়); `-p` দিলে `0` |
| `Diff new/gone` | `নতুন/অদৃশ্য` (`diff.txt`-এ `+` ও `-` লাইনের সংখ্যা); প্রথম run-এ সব host `+` |
| `Target root` | output-এর পূর্ণ path |

**`+0` মানে:** diff-এ `0/0` স্বাভাবিক যদি আগের snapshot থেকে কিছু না বদলায়। **ফাঁদ:** প্রতিটি invocation (এমনকি `--only`-ও) শেষে summary চালিয়ে `diff.txt` নতুন করে লেখে ও নতুন snapshot রাখে। তাই পরপর দুবার চালালে দ্বিতীয়বার সবসময় `0/0` আসবে। কয়েক সপ্তাহ পরের re-run-এ `diff.txt` সঙ্গে সঙ্গে পড়ুন, মাঝে অন্য কিছু না চালিয়ে।

---

## ৫. `--only` — আলাদা আলাদা phase চালানো

**গুরুত্বপূর্ণ:** `--only` একবারে **একটি** phase নেয় (একাধিকবার দিলে শেষেরটি জেতে)। একাধিক phase চালাতে loop ব্যবহার করুন।

Phase নাম:

| Script | নাম |
| --- | --- |
| 02 | `subs`, `probe_1`, `permute`, `brute`, `probe_2`, `crawl_subs`, `probe_3` (`probe` দিলে `probe_3`), `screens`, `ports`, `nmap`, `summary` |
| 04 | `collect`, `scope`, `split`, `verify`, `summary` |

**`S` array pattern (বারবার flag না লিখতে):**

```bash
cd /run/media/rishan/D0/BUG-BOUNTY/EMON
export R=recon_target/wild.weekmate.in
S=(./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in')
"${S[@]}" --only probe_1 '*.weekmate.in'
```

`-x` ও `-o` এখানে বদলান। Program-এ header লাগলে `--no-headers` বদলে `-H1 <user>` দিন। `S` array শুধু ওই terminal session-এ থাকে; নতুন tmux window-তে আবার সেট করতে হবে।

**নির্ভরতা (কোন phase-এর আগে কী থাকতে হবে):**

| Phase | দরকার |
| --- | --- |
| 02 `subs` | কিছু না (04-এর `urls/all_raw.txt` থাকলে বাড়তি hostname) |
| 02 `probe_1/2/3` | `subdomains/unique.txt` |
| 02 `permute` | `unique.txt` + gotator + wordlist |
| 02 `brute` | `alive_urls.txt` (CeWL-এর জন্য) + dnsx |
| 02 `crawl_subs` | `subdomains/alive_urls.txt` |
| 02 `screens` | `alive_urls.txt` |
| 02 `ports` | `subdomains/alive_hosts.txt` |
| 02 `nmap` | `ports/naabu.txt` + `ports/hosts_open.txt` |
| 04 `scope` | `urls/all_raw.txt` |
| 04 `split` / `verify` | `urls/archive_scoped.txt` |
| `summary` (দুটোতেই) | কিছু না |

**Probe skip সতর্কতা:** `--only probe_2` বা `--only probe_3` `unique.txt` না বদলালে cache ব্যবহার করে (httpx চলে না)। জোর করতে `--force --only probe_3`:

```bash
"${S[@]}" --force --only probe_3 '*.weekmate.in'
```

**সাধারণ recipe:**

```bash
# (ক) screenshot বাদ দিয়ে পূর্ণ run: flag-ই যথেষ্ট
"${S[@]}" -s '*.weekmate.in'

# (খ) nmap বাদ, ports থাক
"${S[@]}" -n '*.weekmate.in'

# (গ) crawl_subs সম্পূর্ণ বাদ দিয়ে বাকি phase (একটা একটা করে)
for p in screens ports nmap; do "${S[@]}" --yes --only $p '*.weekmate.in'; done

# (ঘ) একটি নির্দিষ্ট phase থেকে "resume": সেই phase ও পরেরগুলো আলাদা করে চালান
for p in crawl_subs probe_3 screens ports nmap; do "${S[@]}" --yes --only $p '*.weekmate.in'; done

# (ঙ) শুধু summary নতুন করে
"${S[@]}" --only summary '*.weekmate.in'
```

(ঘ)-এ প্রথম phase-এর আগের phase-এর marker অক্ষত থাকায় পূর্ণ run-এও একই ফল হয়: যে phase-এর marker আছে সেটি skip হবে। কোনো phase জোর করে আবার চালাতে `--only` ব্যবহার করুন।

---

## ৬. Environment variables ও tunables

### ৬.১ Environment থেকে পড়া হয় (override কাজ করে)

| Variable | Default | প্রভাব | কখন বদলাবেন |
| --- | --- | --- | --- |
| `GLF_MAX` | `200` | GoLinkFinder-এর JS ফাইল সংখ্যা | বড় JS-ভারী target |
| `GLF_TIMEOUT` | `15` | প্রতি JS-এ সেকেন্ড | ধীর server |
| `GLF_PAR` | `4` | worker সংখ্যা | TLS-sensitive target-এ কমান |
| `GLF_DELAY` | `1` | worker-এর বিরতি (s) | rate কমাতে বাড়ান |
| `GLF_TOTAL` | `300` | মোট বাজেট (s) | বড় crawl |
| `NAABU_FAST_PORTS` | `100` | stage 1 port সংখ্যা | খুব কম কারণই আছে |
| `NAABU_FULL_TOP_PORTS` | `1000` | stage 2 top-ports | গভীর scan দরকার হলে |
| `NMAP_WAF_RATIO` | `0.50` | WAF অনুপাত | সীমারেখার host ভুল শ্রেণিতে পড়লে |
| `NMAP_WAF_MIN_PORTS` | `20` | WAF-এর ন্যূনতম open port | তাই |
| `SECLISTS_DIR` | `/opt/SecLists` | SecLists-এর অবস্থান (permute/brute default wordlist) | অন্য জায়গায় থাকলে |
| `PSL_FILE` | `/usr/share/publicsuffix/public_suffix_list.dat` | Public Suffix List (reconlib-এর `public_suffix_root`; 02/04 সরাসরি ডাকে না, অন্য script-এ লাগে) | সাধারণত কখনও না |

### ৬.২ Script-এর ভেতরে স্থির (env দিয়ে বদলায় না)

নিচেরগুলো script-এর শুরুতে সরাসরি `NAME=মান` লেখা, তাই `export` করলেও কাজ হয় না। বদলায় কেবল `--fast` দিলে অথবা script সম্পাদনা করলে `[সোর্স যাচাই করুন]`।

| Variable | Default | `--fast`-এ | প্রভাব |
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
| `DNSX_T` | `20` | (বদলায় না) | dnsx thread |
| `KATANA_RL` | `3` | `30` | katana rate limit |
| `KATANA_C` | `2` | (বদলায় না) | katana concurrency |

**04:** কোনো env var পড়ে না। রেট `--rate <N>` flag দিয়ে (শুধু `--verify`)।

### ৬.৩ তিনটি preset

```bash
# ১) Conservative (default): কিছুই লাগে না
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers '*.weekmate.in'

# ২) TLS-sensitive: কম parallel
GLF_PAR=2 GLF_DELAY=1 ./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers '*.weekmate.in'

# ৩) Large-crawl: বেশি JS, বেশি সময়
GLF_MAX=400 GLF_TOTAL=600 ./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers '*.weekmate.in'
```

> **সতর্কতা:** program-এর নিয়মে স্পষ্ট অনুমতি না থাকলে **`--fast` ব্যবহার করবেন না**। এটি সব রেট বাড়ায় এবং আপনাকে `FAST` টাইপ করে নিশ্চিত করতে হয় (`--yes` এটি বাদ দেয় না)। `--fast` 00 runner-এ পৌঁছায় না।

---

## ৭. Failure recovery — symptom → command

সাধারণ নিয়ম: Script মাঝপথে থামলে **একই কমান্ড আবার চালান**। শেষ হওয়া phase `[=] resuming: ...` বলে skip হয়, অসম্পূর্ণটি শুরু থেকে চলে।

| কী দেখছেন | মানে কী | কী করতে হবে |
| --- | --- | --- |
| `Ctrl+C`, terminal বন্ধ, power গেছে, drive খুলে গেছে | চলমান phase-এর marker নেই; শেষ হওয়াগুলো অক্ষত | drive ফেরান (§১.২), তারপর **একই কমান্ড আবার** |
| `drive HUNG` | `ls` ৫ সেকেন্ডে সাড়া দেয়নি | `timeout 5 ls $R >/dev/null && echo "drive OK" \|\| echo "drive HUNG"`; `Ctrl+C`; `cd ~`; `findmnt /run/media/rishan/D0`; remount (§১.২); আবার `cd .../EMON` ও একই কমান্ড |
| `skipping X (not installed)` (02: screens/ports/nmap/crawl) | tool নেই, marker লেখা হয়নি | tool install করে **একই কমান্ড আবার** |
| `skipping findomain/assetfinder/... (not installed)` (02 `subs`) | অন্য source চলেছে, তাই `subs` marker লেখা হয়েছে | install করে `--only subs` (সতর্কতা §৯: `unique.txt` নতুন হয়) |
| `skipping gau/waybackurls/waymore (not installed)` (04) | ওই source বাদ; একটি থাকলেই চলে | `go install github.com/lc/gau/v2/cmd/gau@latest`, `go install github.com/tomnomnom/waybackurls@latest`, `pip install --break-system-packages waymore`; তারপর `--only collect` (আগে `urls/` backup) |
| `every subs source failed -> subs hard-fails` | সব source ব্যর্থ, কিন্তু marker তবু লেখা (শুধু apex আছে) | `ping -c 2 crt.sh` দিয়ে internet দেখুন; `rm $R/logs/02.subs.done`; একই কমান্ড আবার |
| `httpx produced no output` | network/WAF/block; alive ফাইল খালি, marker নেই | `grep -E '\[!\]\|\[x\]' $R/logs/02.run.log \| tail -20` দেখুন; ঠিক হলে `"${S[@]}" --only probe_1 '*.weekmate.in'` |
| `crawl_subs` অতি ধীর | katana `-ct 5m` ও GLF `GLF_TOTAL` দিয়ে সীমিত, তবু দেরি হলে | `Ctrl+C`; তারপর `for p in screens ports nmap; do "${S[@]}" --yes --only $p '*.weekmate.in'; done` (crawl বাদ) |
| 04: `429`/`Rate limit reached`/`gau exited non-zero` | provider limit | ৩০–৬০ মিনিট অপেক্ষা; `cp -r $R/urls $R/urls.bak.$(date +%F-%H%M)`; তারপর §৩.৩-এর `--only collect/scope/split` loop |
| `scope not confirmed` (exit 2) | prompt-এ `y` দেননি | আবার চালিয়ে `y`; বা `--yes`; non-TTY হলে `--yes` ছাড়া `non-interactive stdin and no --yes` |
| `a different scope_exact.txt already exists in ...` | `-o` dir-এ আলাদা scope ফাইল আছে | নতুন `-o` dir দিন, বা `rm $R/scope_exact.txt` (সোর্স-বার্তায় `--force-scope` বলা, কিন্তু সেই flag নেই) |
| `using exact mode from .../scope_exact.txt` | root-এ `scope_exact.txt` থাকায় regex নয়, exact mode | regex চাইলে `rm $R/scope_exact.txt` |
| ভুল target-এ চালিয়েছেন | ভুল folder-এ output/marker | `rm -r recon_target/<wrong-folder>`; ঠিক target-এ আবার |
| `permute produced N candidates (>250000)` | wordlist বড়; permute শূন্য host দেয়, exit ১ | `~/permute-env.txt` (২০ শব্দ) ব্যবহার করুন (§৪.৪), SecLists-5000 নয় |
| `ports: N host(s) classified as WAF/tarpit` / `nmap skipped: ... WAF/tarpit` | প্রত্যাশিত আচরণ | `cat $R/ports/waf_suspicion.txt` (§৪.৬) |
| `ports: no clean hosts survived stage 1 classification` | সব host WAF-সদৃশ | `waf_suspicion.txt` দেখুন; `NMAP_WAF_RATIO` বদলে `--only ports` |
| `invalid GLF limit; skipping GoLinkFinder` | `GLF_*` মান ধনাত্মক পূর্ণসংখ্যা নয় | সঠিক মান দিয়ে `--only crawl_subs` |
| `preflight: httpx (core for probing) is missing` (exit 2) | httpx নেই | `go install -v github.com/projectdiscovery/httpx/cmd/httpx@latest`; আবার |
| `unknown option` / `invalid --only phase` (exit 2) | flag বা phase নামে ভুল | `./02-subdomain-recon.sh -h` |
| `crawl_subs failed: no hostname-discovery source completed successfully` | katana/subjs কোনোটিই সফল নয় | install ও `--only crawl_subs` |

**Exit code:**

| Code | মানে |
| --- | --- |
| `0` | যে phase চলেছে সবই সম্পূর্ণ |
| `1` | অন্তত একটি phase hard-fail (চেষ্টা হয়েছে, একটিও সফল হয়নি; যেমন সব subs source ব্যর্থ, permute ২৫০,০০০ ছাড়ানো, crawl_subs ব্যর্থ, 04 সব source/verify ব্যর্থ) |
| `2` | কাজ শুরুর আগেই বন্ধ (ভুল argument, preflight, scope নিশ্চিত হয়নি, scope ফাইল সমস্যা, guard) |

```bash
echo $?
```

---

## ৮. Chaining 04 → 02 পূর্ণ target run

**Day-1 ক্রম (ওপর থেকে নিচে):**

| # | কমান্ড | সময় |
| --- | --- | --- |
| 1 | §০-এর ধাপ ১–৩ (`cd`, `export R`, `tmux new -s recon`) | তাৎক্ষণিক |
| 2 | 04 canonical run (§৩.২) | নিজের log থেকে মাপুন |
| 3 | 02 `--dry-run` (§৪.২) | তাৎক্ষণিক |
| 4 | 02 `-s -p` (fast pass) | README অনুযায়ী `subs` সাধারণত ২–৫ মিনিট; বাকিটা নিজে মাপুন |
| 5 | ফল পড়া (`unique.txt`, `alive_*`, summary) | — |
| 6 | 02 পূর্ণ run (screens/ports/nmap) | নিজে মাপুন |
| 7 | ঐচ্ছিক: wildcard-DNS পরীক্ষার পর `--only permute`; `--only brute`; তারপর `--only probe_2` | §৪.৪, §৪.৫ |

সময় মাপতে: `grep 'Phase:' $R/logs/02.run.log` (প্রতি লাইনে সময় আছে)। সঠিক সময়সীমা সোর্সে নেই `[সোর্স যাচাই করুন]`।

**04 কীভাবে 02-কে খাওয়ায়:** 04 `urls/all_raw.txt` লেখে। 02-এর `subs` phase শুরুতে দেখে ওই ফাইল আছে কি; থাকলে hostname তুলে `unique.txt`-এ scope-filter সহ মেশায়। **শর্ত:** দুটোই একই `$R`-এ (`-o` একই) চলতে হবে। তাই 04 আগে চালানো উচিত: 02-এর `subs` তখন আরও সমৃদ্ধ হয়।

04 যদি 02-এর `subs` শেষ হওয়ার পরে চালান, hostname তুলতে `subs` আবার চালাতে হবে (§৯-এর সতর্কতা অনুসারে আগে backup নিন):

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

`+` নতুন, `-` অদৃশ্য। অন্য script (00, 01, 03, 05–10) এই গাইডের বাইরে; পরের ধাপের জন্য toolkit-এর `README.md` দেখুন।

---

## ৯. Edge cases ও known limits

- Phase resume হয় সীমানায়, মাঝপথে নয়: ব্যাঘাত হলে ওই phase শুরু থেকে চলে।
- `--force` সব marker উপেক্ষা করে ও `subs` আবার চালায়, ফলে `unique.txt` নতুন করে বানায় এবং permute/brute/crawl-এর যোগ করা host হারায়। (`--only subs`-ও একই।) আগে backup:

```bash
mkdir -p $R/backup && cp $R/subdomains/unique.txt $R/backup/unique.$(date +%F).txt
```

- `permute`, `brute`, `crawl_subs` শুধু regex mode-এ (domain target) চলে; exact/IP/CIDR mode-এ skip।
- 04 IP, CIDR ও wildcard (`*.`) target প্রত্যাখ্যান করে।
- একই folder-এ দুটি run একসাথে চালালে marker ও ফাইল ওলটপালট হবে; সোর্সে কোনো lock নেই `[সোর্স যাচাই করুন]`।
- `subdomains/history/` snapshot প্রতি invocation-এ বাড়ে; দীর্ঘ campaign-এর আগে দেখুন:

```bash
du -sh $R
ls $R/subdomains/history | wc -l
```

- `nmap.done` skip হলে লেখা হয় না; এটি ইচ্ছাকৃত (§৪.৬)।
- `permute`-এ wildcard-DNS সুরক্ষা **নেই**; `brute`-এ আছে (`dnsx -wd`)।
- নতুন `-x` আগে তৈরি ফাইলে স্বয়ংক্রিয়ভাবে প্রযোজ্য হয় না (শেষ হওয়া phase resume হয়); প্রয়োগ করতে সংশ্লিষ্ট phase `--only` বা `--force` দিয়ে আবার চালান।
- `-x`, `--no-headers`, `-o` প্রতিটি invocation-এ একই দিন: §৫-এর `S` array সেটাই নিশ্চিত করে।
- 02-র `-H*` header httpx, katana, cewl ও gowitness-এ যায়; naabu/nmap/dnsx-এ নয়।

---

## ১০. Cheat sheet

### ১০.১ কাজ অনুযায়ী কমান্ড

```bash
# --- প্রতিবার শুরুতে ---
cd /run/media/rishan/D0/BUG-BOUNTY/EMON
export R=recon_target/wild.weekmate.in
tmux new -s recon            # বা: tmux attach -t recon

# --- প্রথম দিন ---
./04-archive-url-recon.sh -o ./recon_target/wild.weekmate.in -x 'blog.weekmate.in' weekmate.in
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' -s -p '*.weekmate.in'
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' '*.weekmate.in'

# --- re-run (সপ্তাহ পরে) ---
mkdir -p $R/backup && cp $R/subdomains/unique.txt $R/backup/unique.$(date +%F).txt
./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in' --force '*.weekmate.in'
cat $R/subdomains/diff.txt

# --- output পড়া ---
cat $R/summaries/04.summary.txt
cat $R/summaries/02.summary.txt
head -30 $R/subdomains/alive_urls.txt
grep -iE 'admin|login|api|swagger|graphql|config|backup|debug|internal|upload|token|redirect' $R/urls/other_urls.txt | head -50

# --- একটি phase জোর করে ---
S=(./02-subdomain-recon.sh -o ./recon_target/wild.weekmate.in --no-headers -x 'blog.weekmate.in')
"${S[@]}" --force --only probe_3 '*.weekmate.in'

# --- marker ও log ---
for f in $R/logs/*.done; do echo $(basename $f) $(cat $f); done
tail -n 20 $R/logs/02.run.log
grep -E '\[!\]|\[x\]' $R/logs/02.run.log | tail -20
timeout 5 ls $R >/dev/null && echo "drive OK" || echo "drive HUNG"

# --- evidence ---
cat $R/ports/waf_suspicion.txt
ls $R/urls/crawl_subs/
head $R/urls/crawl_subs/endpoint_host_evidence.tsv
```

### ১০.২ প্রতিটি 02 flag এক লাইনে

| Flag | এক লাইন |
| --- | --- |
| `-o <dir>` | output root |
| `-x <pattern>` | host বাদ (glob/IP/CIDR) |
| `--exact-scope <file>` | literal host তালিকা |
| `-H` / `-H1` / `-HBB` / `--no-headers` | research header |
| `--permute` / `--permute-wordlist <f>` | gotator (wildcard-DNS হলে নয়) |
| `--brute` / `--brute-wordlist <f>` | CeWL + dnsx brute |
| `-s` / `-n` / `-p` | screenshot / nmap / সব port scan বাদ |
| `-d`, `--deep` | stage 2-এ `-p 1-10000` |
| `--fast` | রেট বাড়ায় (`FAST` টাইপ) |
| `--force` | সব marker উপেক্ষা |
| `--only <phase>` | একটি phase |
| `--dry-run` | পরিকল্পনা মাত্র |
| `--yes` | y/N বাদ |
| `-q`, `-h` | quiet, help |

04 flags: `-o`, `--exact-scope`, `-x`, `-H/-H1/-HBB/--no-headers`, `--rate`, `--verify`, `--force`, `--only`, `--yes`, `-q`, `-h`।

### ১০.৩ Wordlist তৈরি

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

সোর্স পড়ে যা মেলেনি বা অনুমান-নির্ভর; এগুলো নিজে যাচাই করুন।

1. **Cloudflare বার্তা:** `blocked by Cloudflare challenge, try -headless` লাইনটি `02-subdomain-recon.sh`-এ নেই (`grep -i cloudflare` ফাঁকা)। katana-র stderr `logs/02.run.log`-এ যায়, তাই সেখানে এসে থাকতে পারে। `-headless` katana-কে script নিজে দেয় না; তাই "`-headless` যোগ" মানে script সম্পাদনা।
2. **`--only` একক মান:** `--only` শুধু একটি phase ধরে (`ONLY` একটি চলক; পরেরটি আগেরটিকে মুছে দেয়) এবং `selected` একটিই মেলায়। তাই "একাধিক `--only` flag" ধরনের recipe কাজ করবে না; গাইডে loop দেওয়া হয়েছে।
3. **রেট চলক env দিয়ে বদলায় না:** `SUBFINDER_RL`, `HTTPX_RL`, `HTTPX_THREADS`, `NAABU_RATE`, `NAABU_C`, `GOW_THREADS`, `GOW_DELAY`, `NMAP_MAXRATE`, `DNSX_RL`, `DNSX_T`, `KATANA_RL`, `KATANA_C` script-এ সরাসরি অ্যাসাইন করা। শুধু `GLF_*`, `NAABU_FAST_PORTS`, `NAABU_FULL_TOP_PORTS`, `NMAP_WAF_RATIO`, `NMAP_WAF_MIN_PORTS`, `SECLISTS_DIR`, `PSL_FILE` env থেকে পড়ে।
4. **GLF রেট comment:** সোর্সের comment `GLF_PAR=2 GLF_DELAY=1` কে `~0.8 req/s` বলে, কিন্তু সূত্র `GLF_PAR / GLF_DELAY` ২ দেয় (request-এর নিজস্ব সময় যোগ হলে কিছুটা কম হতে পারে)।
5. **`--force-scope`:** `copy_exact_scope`-এর error বার্তা `--force-scope` উল্লেখ করে, কিন্তু parser-এ সেই flag নেই। গাইডে "নতুন `-o` dir বা `scope_exact.txt` মোছা" লেখা।
6. **04-এর `URLSCAN_API_KEY` ও `429 Rate limit reached`:** সোর্সে কোনোটিই নেই। `urlscan` শুধু `gau --providers`-এর তালিকায়। 429-এর সঠিক বার্তা tool-এর stderr-এ `logs/04.run.log`-এ থাকার কথা; যাচাই করুন।
7. **আপনার দেওয়া বাস্তব সংখ্যা সোর্সে নেই:** `dev-solar.weekmate.in` ১৫৮/১০০০, ২৫৮ সেকেন্ড, WAF ৭৮%, brute-এ ৩–১৫ host ও ৪–৬ মিনিট। এগুলো আপনার বিবরণ থেকে নেওয়া। সোর্সের comment শুধু "আসল ≤ ৫%, partial tarpit ≈ ১৫%" বলে।
8. **Transactional-email উদাহরণ:** `email.weekmate.in/latest/index.php/...` চিত্রিত নমুনা, বাস্তব 04 run-এর আউটপুট নয়। বাস্তব উদাহরণ §৩.৫-এর কমান্ড দিয়ে নিজের data থেকে বের করুন।
9. **Wordlist দুটি:** `~/permute-env.txt` (২০) ও `~/brute-roles.txt` (১১)-এর শব্দ সোর্সে বা বিবরণে ছিল না; গাইড-লেখক প্রস্তাব করেছে। পছন্দমতো বদলান।
10. **04 `--verify` subset workaround** (§৩.৬): কোড পড়ে বের করা; flag দিয়ে সমর্থিত নয়। ১০টি URL দিয়ে আগে পরীক্ষা করুন।
11. **`nmap` শুধু clean host-এ:** কোড `ports/hosts_open.txt`-এর host-এ চালায় (tarpit host `naabu.txt` থেকে মোছা হয়), অর্থাৎ ফল একই, কিন্তু আলাদা "clean list" থেকে নয়।
12. **Stage-2 সীমা স্থির:** recheck-এ `২০` ও `০.১৫` script-এ hard-coded; `NMAP_WAF_*` সেগুলো নিয়ন্ত্রণ করে না।
13. **Duration:** সোর্সের বাইরে একমাত্র তথ্য README-র "subs ~2–5 min typical"। বাকি সময় নিজের log থেকে মাপুন।
14. **`PSL_FILE`:** শুধু `reconlib.sh`-এর `public_suffix_root` পড়ে; 02/04 সেটি ডাকে না।
15. **Concurrent run:** একই folder-এ দুই run-এ marker "corrupt" হওয়ার কোনো lock/guard সোর্সে নেই; এটি `begin_phase`-এর আচরণ থেকে যুক্তি-নির্ভর অনুমান।
16. **Drive recovery কমান্ড** (`findmnt`, `lsblk`, `udisksctl`) Ubuntu-র সাধারণ কমান্ড; toolkit সোর্সের অংশ নয়।
