# Script 04 Guidebook — `04-archive-url-recon.sh` (v2.1.0)

> এই গাইডবুকটি `04-archive-url-recon.sh` (v2.1.0) এবং `reconlib.sh`-এর সোর্স কোড অনুযায়ী লেখা। শুধুমাত্র authorized bug bounty program-এর in-scope asset-এ ব্যবহার করুন।

---

## ১. পরিচিতি (Overview)

`04-archive-url-recon.sh` হলো **passive historical URL mining** ও **targeted Wayback snapshot + cloud-hosting extraction** স্ক্রিপ্ট (Group B, Script ID: `04`)।

এর মূল কাজ:

1. Third-party archive (`gau`, `waybackurls`, `waymore`) থেকে কোনো target domain-এর পুরোনো ও ঐতিহাসিক URL সংগ্রহ করা।
2. Scope অনুযায়ী পরিষ্কার করে JS (`.js` / `.mjs`) ও অন্যান্য URL আলাদা করা।
3. (Opt-in) Live target-এ URL-গুলো যাচাই (`--verify`) করা।
4. (Opt-in) High-signal dead/404 ফাইল (যেমন `config*.js`, `admin*.js`, `.js.map`, `.json`, `.yml`, `swagger`, `graphql`, `.sql`, `.bak`) ফিল্টার করে **Wayback Machine** থেকে raw snapshot ডাউনলোড করা (`--fetch-archive`)।
5. (Opt-in / Zero-network) Archive URL ও ডাউনলোড করা ফাইল থেকে **Cloud hosting / Storage bucket / PaaS / CDN** রেফারেন্স খুঁজে বের করা (`--cloud-archive` বা `--fetch-archive`)।

গুরুত্বপূর্ণ নিয়ম:

- Default mode-এ `04` কখনোই target-এ কোনো request পাঠায় না (১০০% passive)।
- IP বা CIDR (যেমন `10.0.0.1` বা `10.0.0.0/24`) target হিসেবে নেয় না, কারণ archive-গুলো domain-keyed।

---

## ২. স্ক্রিপ্ট কীভাবে কাজ করে — প্রতিটি Phase ও Resume Marker

`04`-এর পূর্ণ phase pipeline হলো:

```
collect -> scope -> split -> verify -> archive_filter -> archive_dead -> archive_fetch -> archive_cloud -> summary
```

প্রতিটি phase সফলভাবে শেষ হলে `logs/` ফোল্ডারে একটি করে **resume marker** তৈরি হয় (`logs/04.<phase>.done`)। পরের বার স্ক্রিপ্ট চালালে (যদি `--force` বা `--only` না দেন এবং output ফাইলটি খালি না থাকে), সেই phase-টি `[=] resuming` দেখিয়ে skip হয়।

| ক্রম | Phase | Network / Target Traffic | কাজ কী করে | Output ফাইল | Resume Marker |
| :--- | :--- | :--- | :--- | :--- | :--- |
| ১ | `collect` | Third-party only (Zero target traffic) | `gau` (wayback, commoncrawl, otx, urlscan), `waybackurls`, এবং `waymore -mode U` চালিয়ে সব raw URL একত্র করে ও sort/dedup করে। | `urls/raw/*.txt`, `urls/all_raw.txt` | `logs/04.collect.done` |
| ২ | `scope` | Zero network | URL fragment (`#...`) বাদ দেয়, `url_scope_filter` দিয়ে in-scope রাখে, এবং বাদ পড়া URL আলাদা করে। | `urls/archive_scoped.txt`, `urls/archive_discarded.txt` | `logs/04.scope.done` |
| ৩ | `split` | Zero network | `archive_scoped.txt` থেকে path-এর শেষে `.js`/`.mjs` আছে এমন URL ও বাকি URL আলাদা করে। | `urls/js_urls.txt`, `urls/other_urls.txt` | `logs/04.split.done` |
| ৪ | `verify` | **Target-touching** (শুধু `--verify` দিলে) | Scope confirm (`y/N`) নিয়ে research header সহ প্রতিটি scoped URL `curl` করে live status (`2xx`, `3xx`, `401`, `403`, `405`) নোট করে। | `urls/archive_verified.txt` | `logs/04.verify.done` |
| ৫ | `archive_filter` | Zero network (শুধু `--fetch-archive` বা `--only`) | `js_urls.txt` ও `other_urls.txt` থেকে high-signal JS, `.js.map`, API spec, config, ও backup URL ফিল্টার করে। | `urls/archive_candidates.txt` | `logs/04.archive_filter.done` |
| ৬ | `archive_dead` | **Target-touching** (যদি `archive_verified.txt` না থাকে) | `archive_verified.txt` থাকলে তা থেকেই dead বের করে (target hit না করে)। না থাকলে শুধু `archive_candidates.txt`-এ `HEAD`/`GET` পাঠিয়ে `404`/`410`/`000` (অথবা `--include-live` হলে সব) বেছে নেয়। | `urls/archive_dead_candidates.txt` | `logs/04.archive_dead.done` |
| ৭ | `archive_fetch` | Third-party only (`web.archive.org`) | Wayback CDX API থেকে সর্বশেষ `200 OK` snapshot-এর timestamp নেয় (`collapse=digest`), এবং `https://web.archive.org/web/<ts>id_/<url>` দিয়ে raw ফাইল ডাউনলোড করে (৫ MB cap)। Response 302/3xx/4xx (408/429 বাদে) হলে checkpoint করে skip (retry না); 408/429/5xx/network reset হলে `--wb-retries` বার backoff সহ retry, exhausted হলে `.fetch_failed`-এ যায়। | `urls/archive_files/<hash12>.<ext>`, `urls/archive_files/manifest.tsv`, `urls/archive_files/.cdx_checked`, `urls/archive_files/.fetch_failed` | `logs/04.archive_fetch.done` (শুধু `failed=0` হলে) |
| ৮ | `archive_cloud` | Zero network (শুধু `--fetch-archive`, `--cloud-archive` বা `--only`) | `urls/all_raw.txt` ও `urls/archive_files/*` স্ক্যান করে Cloud storage (S3, GCS, Azure, DO, Wasabi, Firebase, B2, R2), PaaS/CDN (`cloudfront`, `execute-api`, `run.app`, `azurewebsites`, `workers.dev`, ইত্যাদি), ও config bucket key বের করে। | `urls/archive_files/cloud_refs.tsv` | `logs/04.archive_cloud.done` |
| ৯ | `summary` | Zero network | সব phase-এর সংখ্যা ও target root summary লিখে screen + ফাইলে দেখায়। | `summaries/04.summary.txt` | (সবসময় চলে) |

### Scope কীভাবে নির্ধারিত হয়?

1. `--exact-scope <file>` দিলে exact-match mode চালু হয় (ওই ফাইলের প্রতিটি host-ই কেবল allowed)।
   - নিরাপত্তা গার্ড: `01`-এর output ডিরেক্টরি থেকে দিলে ফাইলের নাম অবশ্যই `verified_candidates.txt` হতে হবে (`unverified_candidates.txt` থাকলে script থেমে যাবে)।
2. না দিলে output root-এ `scope_exact.txt` থাকলে সেটি নেয়।
3. তাও না থাকলে `<target>` hostname ধরে wildcard regex mode (`*.<target>`) ব্যবহার করে।
4. `-x <pattern>` দিয়ে যেকোনো out-of-scope subdomain, IP বা CIDR বাদ দেওয়া যায়।

---

## ৩. সব CLI Flag এবং সম্ভাব্য সব Usage

### সব Flag-এর তালিকা

| Flag | কাজ | Default |
| :--- | :--- | :--- |
| `-o <dir>` | Output root ডিরেক্টরি সেট করা | `./recon_target/<slug>` |
| `--exact-scope <file>` | Exact-match scope ফাইল (প্রতি লাইনে একটি hostname) | Wildcard regex mode |
| `-x`, `--exclude <pat>` | Out-of-scope host/IP/CIDR বাদ দেওয়া (একাধিকবার দেওয়া যায়) | নেই |
| `-H "Name: val"` | Custom header যোগ করা (শুধু target-touching phase-এ) | নেই |
| `-H1 <user>` | `X-HackerOne-Research: <user>` header শর্টকাট | নেই |
| `-HBB <user>` | `X-Bug-Bounty: <user>` header শর্টকাট | নেই |
| `--no-headers` | সব custom ও config header বন্ধ করা | Off |
| `--rate <N>` | Target-এ request/sec (`verify` এবং `archive_dead`-এর জন্য) | `5` |
| `--verify` | Scoped URL-গুলো live target-এ probe করা | Off |
| `--fetch-archive` | `archive_filter -> archive_dead -> archive_fetch -> archive_cloud` চালানো | Off |
| `--cloud-archive` | শুধু `archive_cloud` চালানো (zero network) | Off |
| `--include-live` | `archive_dead`-এ dead ছাড়াও live candidate রাখা (Wayback diff-এর জন্য) | Off |
| `--wb-rate <N>` | Wayback Machine-এ request/sec, decimals allowed (`0.5` = 1 req / 2s) | `0.5` |
| `--wb-retries <N>` | Wayback per-request retry on reset/429/5xx, positive integer | `4` |
| `--wb-backoff <S>` | First retry wait in seconds, doubles each try | `10` |
| `--versions <N>` | প্রতি URL-এ কয়টি distinct Wayback digest ডাউনলোড হবে | `1` |
| `--pattern <regex>` | `archive_filter`-এ বাড়তি custom regex যোগ করা (একাধিকবার দেওয়া যায়) | নেই |
| `--force` | পুরোনো resume marker উপেক্ষা করে সব phase নতুন করে চালানো | Off |
| `--only <phase>` | নির্দিষ্ট শুধু একটি phase চালানো | সব selected phase |
| `--yes` | `verify` / `archive_dead`-এর `y/N` confirmation অটো-accept করা | Off |
| `-q` | Quiet mode (স্ক্রিনে কম log দেখাবে) | Off |
| `-h`, `--help` | Help টেক্সট দেখানো | — |

### ব্যবহারের সব বাস্তব Scenario (Usage Examples)

#### Scenario 1: Day-1 Default Passive Run (Zero target traffic)

নতুন target-এ প্রথমবার চালানোর স্ট্যান্ডার্ড নিয়ম:

```
./04-archive-url-recon.sh -o ./recon_target/wild.example.com -x 'blog.example.com' example.com
```

#### Scenario 2: Exact Scope File দিয়ে Run

যেসব program-এ wildcard নেই, শুধু নির্দিষ্ট কিছু subdomain in-scope:

```
./04-archive-url-recon.sh -o ./recon_target/example --exact-scope ./scope.txt app.example.com
```

#### Scenario 3: Live Verification (`--verify`) সহ Run

Archive URL-গুলোর কোনটা এখনো live আছে তা দেখতে (research header সহ):

```
./04-archive-url-recon.sh -o ./recon_target/wild.example.com -H1 myuser --rate 5 --verify example.com
```

#### Scenario 4: Targeted Wayback Snapshot Download (`--fetch-archive`)

High-signal dead ফাইল (`.js.map`, `config*.js`, `admin*.js`, `.json`, `.yml`, `swagger`, `.sql`, `.bak` ইত্যাদি) ফিল্টার করে Wayback থেকে নামানো এবং সাথে সাথে cloud reference বের করা:

```
./04-archive-url-recon.sh -o ./recon_target/wild.example.com -H1 myuser --fetch-archive example.com
```

দ্রষ্টব্য: আগেই `--verify` চালানো থাকলে `archive_dead` আর target-এ probe না করেই `archive_verified.txt` থেকে dead list তৈরি করে নেবে।

#### Scenario 5: শুধু Cloud Hosting খোঁজা — Zero Network (`--cloud-archive`)

আগে `04` চালানো থাকলে কোনো network request না পাঠিয়েই `all_raw.txt` ও ডাউনলোড করা ফাইল থেকে cloud bucket/PaaS/CDN বের করা:

```
./04-archive-url-recon.sh -o ./recon_target/wild.example.com --cloud-archive example.com
```

#### Scenario 6: Custom Pattern + Multiple Versions + Live Diff

ধরুন আপনি `internal` বা `v1/auth` যুক্ত ফাইলও ধরতে চান, প্রতিটি ফাইলের সর্বশেষ ৩টি version চান, এবং live ফাইলেরও পুরোনো snapshot চান:

```
./04-archive-url-recon.sh -o ./recon_target/wild.example.com \
  --fetch-archive --include-live --versions 3 --wb-rate 2 \
  --pattern 'internal|v1/auth|firebase' example.com
```

#### Scenario 7: নির্দিষ্ট কোনো Phase আলাদাভাবে চালানো (`--only`) বা Rerun (`--force`)

```
# শুধু filter phase চালানো (কী কী candidate পেল দেখতে)
./04-archive-url-recon.sh -o ./recon_target/wild.example.com --only archive_filter example.com

# শুধু Wayback download phase আবার চালানো
./04-archive-url-recon.sh -o ./recon_target/wild.example.com --only archive_fetch example.com

# সব marker মুছে পুরোটা নতুন করে চালানো
./04-archive-url-recon.sh -o ./recon_target/wild.example.com --force --fetch-archive example.com
```

#### Scenario 8: Batch Pipeline (`00-pipeline-runner.sh`)

একসাথে অনেক target চালালে `00-pipeline-runner.sh` প্রতিটি domain-এর জন্য `02`-এর পর `04` স্বয়ংক্রিয়ভাবে চালায় (`--verify` দিলে সেটাও `04`-এ forward হয়)।

---

## ৪. আউটকাম — কী কী ফাইল তৈরি হয় (Outcomes)

সব আউটপুট `<target_root>/` (যেমন `./recon_target/wild.example.com/`) এর নিচে তৈরি হয়:

| ফাইল / ডিরেক্টরি | Format / বিষয়বস্তু | বিবরণ |
| :--- | :--- | :--- |
| `urls/raw/{gau,waybackurls,waymore}.txt` | Plain URLs | প্রতিটি tool-এর আলাদা raw output |
| `urls/all_raw.txt` | Plain URLs (unique) | সব tool-এর মিলিত raw URL (scope filter-এর আগে; third-party cloud URL এখানেও থাকে) |
| `urls/archive_scoped.txt` | Plain URLs (unique) | Fragment ছাড়া, in-scope ও exclude-filtered চূড়ান্ত archive URL |
| `urls/archive_discarded.txt` | Plain URLs | Scope filter-এ বাদ পড়া URL (audit trail ও cloud URL চেকের জন্য) |
| `urls/js_urls.txt` | Plain URLs | `archive_scoped.txt`-এর `.js` ও `.mjs` URL |
| `urls/other_urls.txt` | Plain URLs | `archive_scoped.txt`-এর বাকি সব non-JS URL |
| `urls/archive_verified.txt` | `<code>\t<url>` | (`--verify` দিলে) Live target-এ যেসব URL `2xx`/`3xx`/`401`/`403`/`405` দিয়েছে |
| `urls/archive_candidates.txt` | Plain URLs | (`archive_filter`) High-signal JS, `.js.map`, config, API spec, backup URL |
| `urls/archive_dead_candidates.txt` | `<live_code>\t<url>` | (`archive_dead`) যেসব high-signal URL live-এ `404`/`410`/`000` (বা `--include-live` সহ সব) |
| `urls/archive_files/<hash12>.<ext>` | Raw file content | (`archive_fetch`) Wayback থেকে নামানো unmodified snapshot (`hash12` = URL-এর SHA-1-এর প্রথম ১২ অক্ষর) |
| `urls/archive_files/manifest.tsv` | `<hash12>\t<live_code>\t<timestamp>\t<url>` | ডাউনলোড করা প্রতিটি snapshot-এর ম্যাপ |
| `urls/archive_files/.cdx_checked` | `<versions>\t<url>` | CDX-completed URL list। Same `--versions` দিয়ে rerun এ match হলে skip; `--versions` বদলালে key বদলে re-fetch; `--force` দিলে truncate। |
| `urls/archive_files/.fetch_failed` | `<kind>\t[<ts>\t]<url>` | Transient failure list। প্রতি run এ truncate। Non-empty থাকলে `archive_fetch` marker লেখা হয় না, পরের run এ শুধু fail হওয়া URL retry। |
| `urls/archive_files/cloud_refs.tsv` | `<category>\t<kind>\t<match>\t<source>` | (`archive_cloud`) পাওয়া সব `storage`, `paas_cdn`, এবং `config_hint` রেফারেন্স |
| `logs/04.<phase>.done` | Timestamp | প্রতিটি phase-এর resume marker |
| `logs/04.run.log` | Execution log | বিস্তারিত লগ (custom header-এর value redacted থাকে) |
| `summaries/04.summary.txt` | Key-value summary | মোট URL, JS, other, candidate, snapshot ও cloud ref সংখ্যা |

---

## ৫. কারা এই ডেটা Consume করে ও কীভাবে Integrate করবেন

### ক. Built-in / স্বয়ংক্রিয় Consumers (এখনই কাজ করে)

1. `02-subdomain-recon.sh` (`phase_subs`):
   - কী নেয়: `urls/all_raw.txt` (যদি `02`-এর আগে `04` চালানো থাকে)।
   - কীভাবে integrate করবেন: একই `-o <target_root>` দিয়ে `02`-এর আগে `04` চালালেই হবে। `02` নিজেই `all_raw.txt` থেকে hostname বের করে তার subdomain list-এ যোগ করবে।
2. `05-har-js-endpoint-recon.sh`:
   - কী নেয়: `urls/js_urls.txt` ও `urls/other_urls.txt`।
   - কীভাবে integrate করবেন:
     ```
     ./05-har-js-endpoint-recon.sh -t example.com --from ./recon_target/wild.example.com
     ```
     `05` এই JS URL-গুলো live server থেকে নামিয়ে Beautify + LinkFinder + SecretFinder চালায় এবং `gf` pattern filter করে।
3. `06-site-crawl-recon.sh`:
   - কী নেয়: `urls/archive_scoped.txt`।
   - কীভাবে integrate করবেন: `--from ./recon_target/wild.example.com` দিলে `06` তার crawl ফলাফলের সাথে archive URL-গুলো `[archive]` ট্যাগ দিয়ে `enumeration/crawl/all_crawl_urls.txt`-এ merge করে (নতুন করে fetch করে না)।
4. `09-attack-vector-builder.sh`:
   - কী নেয়: `urls/archive_scoped.txt`।
   - কীভাবে integrate করবেন: `--from ./recon_target/wild.example.com` দিলে `09` archive URL-গুলোকে `archive` ট্যাগ দিয়ে `endpoints/attack_vectors_UNVERIFIED.txt`-এ রাখে (অথবা live source-এও থাকলে `FINAL_ATTACK_VECTORS.txt`-এ merge করে; `--merge-unverified` দিলে সবই `FINAL`-এ নেয়)।

### খ. নতুন ডেটার (`archive_files/` ও `cloud_refs.tsv`) Integration অপশন

নতুন ডাউনলোড করা ফাইলগুলো আপাতত আলাদা রাখা হয়েছে যেন stale archive ডেটা আপনার live recon দূষিত না করে। যখনই integrate করতে চাইবেন:

1. Archived JS ফাইলগুলো `05` → `09` ও `10`-এ feed করা:
   `04`-এর `archive_fetch` এবং `05`-এর `fetch_js` একই `hash12` (`sha1sum | cut -c1-12`) নামকরণ ব্যবহার করে। তাই `05` চালানোর আগে archived `.js` ফাইলগুলো `js/files/<hash12>.js.src` নামে কপি করে দিলে (`--force` ছাড়া `05` চালালে):
   ```
   mkdir -p ./recon_target/wild.example.com/js/files
   for f in ./recon_target/wild.example.com/urls/archive_files/*.js; do
     cp -n "$f" "./recon_target/wild.example.com/js/files/$(basename "$f").src"
   done
   ./05-har-js-endpoint-recon.sh -t example.com --from ./recon_target/wild.example.com
   ```
   ফলে `05` live server-এ 404 পেলেও archived JS ফাইলটি beautify করবে, LinkFinder দিয়ে endpoint বের করে `09`-এ দেবে, এবং SecretFinder দিয়ে secret বের করে `10-secret-key-validation.sh`-এ দেবে।
2. `cloud_refs.tsv` কে `03-cloud-asset-recon.sh`-এ কাজে লাগানো:
   - `cloud_refs.tsv`-এর `config_hint` লাইন থেকে পাওয়া bucket/project নামগুলো `-k` হিসেবে `03`-এ দিন:
     ```
     ./03-cloud-asset-recon.sh --from ./recon_target/wild.example.com -k <found-bucket-keyword>
     ```
   - `storage` ক্যাটাগরির S3/GCS/Azure URL-গুলো ব্রাউজার বা `curl` দিয়ে check করে দেখুন এখনো public/listable বা takeover-eligible কি না।
   - `paas_cdn` ক্যাটাগরির origin host (`execute-api`, `run.app`, `azurewebsites.net`, `cloudfront.net`) গুলো সরাসরি probe করে দেখুন CDN/WAF bypass করা যায় কি না বা dangling CNAME/takeover আছে কি না।
3. Non-JS ফাইল (`.json`, `.yml`, `.sql`, `.js.map`, ইত্যাদি) স্ক্যান করা:
   এগুলোর জন্য `trufflehog filesystem urls/archive_files/` বা `grep`/`jq` চালিয়ে API endpoint ও secret খুঁজে ম্যানুয়ালি Burp বা `09`-এ (`--burp-sitemap`) ব্যবহার করতে পারেন।

---

## ৬. ডিজাইন ডিসিশনসমূহ (Design Decisions)

1. Default-এ কেন Passive (`--verify` ও `--fetch-archive` opt-in)?
   অনেক সময় আপনি শুধু scope বুঝতে বা subdomain seed (`02`) তৈরি করতে `04` চালান। তাই default run-এ target-এ কোনো packet না পাঠিয়ে শুধু third-party archive query করা হয়—এতে accidental out-of-scope traffic বা rate-limit হওয়ার ঝুঁকি থাকে না।
2. `waymore -mode U` কেন (পুরো archive body না নামানোর কারণ)?
   সব URL-এর response body নামালে গিগাবাইট ডেটা, হাজার হাজার 404/CSS/HTML noise, আর প্রচুর সময় নষ্ট হয়। তাই `collect`-এ শুধু URL নেওয়া হয়, আর `--fetch-archive` দিয়ে কেবল high-signal + dead/404 ফাইলগুলোকেই target করা হয়।
3. Target-এ `archive_dead` check কেন করা হয় (এবং `archive_verified.txt` reuse)?
   যে ফাইল এখনো live আছে, সেটি `05` সরাসরি target থেকেই নামাতে পারে—তার জন্য Wayback-এ সময় নষ্ট করার দরকার নেই। আর আগে `--verify` চালানো থাকলে `archive_dead` নতুন করে target-এ request না পাঠিয়ে `archive_verified.txt` থেকেই dead list বের করে নেয়।
4. Wayback CDX-এ `filter=statuscode:200&collapse=digest` এবং `id_` flag কেন?
   - `statuscode:200` নিশ্চিত করে Wayback-এর 404/302 capture যেন ডাউনলোড না হয়।
   - `collapse=digest` একই ফাইলের duplicate snapshot বাদ দিয়ে শুধু পরিবর্তিত version-গুলো দেয়।
   - `https://web.archive.org/web/<ts>id_/<url>`-এর `id_` modifier Wayback-এর HTML toolbar ও rewritten link ছাড়া অবিকল আসল ফাইল দেয়।
   - Permanent vs transient: response 302/3xx/4xx (408/429 বাদে) মানে Wayback-এর ওই snapshot সত্যিই আর নেই — তাই checkpoint করে skip, retry করা হয় না (নাহলে infinite loop হবে)। শুধু 408/429/5xx/network reset transient, `--wb-retries` বার backoff সহ retry হয়ে `.fetch_failed`-এ যায়।
5. Research Headers কেন Wayback-এ পাঠানো হয় না?
   `fetch_url --third-party` ব্যবহার করায় `-H1`/`-HBB` বা `headers.conf`-এর research header কখনোই `web.archive.org`-এ যায় না; এগুলো কেবল target-touching phase (`verify`, `archive_dead`) এ পাঠানো হয়।
6. Third-party Cloud URLs কেন `archive_cloud` দিয়ে আলাদাভাবে recover করা হয়?
   `phase_scope` শুধু target domain-এর URL `archive_scoped.txt`-এ রাখে; ফলে `*.s3.amazonaws.com` বা `*.cloudfront.net` ধরনের URL `archive_discarded.txt`-এ চলে যায়। `archive_cloud` সরাসরি `all_raw.txt` ও ডাউনলোড করা ফাইল স্ক্যান করে সেই হারানো cloud asset-গুলোকে ধরে আনে।
7. `archive_files/` ও `cloud_refs.tsv` কেন `05`/`09` থেকে আলাদা রাখা হয়েছে?
   পুরোনো archive ডেটায় অনেক সময় retired endpoint বা revoked key থাকে। আলাদা রাখলে আপনি আগে যাচাই করে সিদ্ধান্ত নিতে পারবেন কোন অংশগুলো `05`, `03`, বা `09`-এ feed করবেন।
8. `hash12` নামকরণ ও ৫ MB ফাইল সীমা:
   `05-har-js-endpoint-recon.sh`-এর সাথে হুবহু মিল রেখে `sha1sum | cut -c1-12` ও `5 MB` cap রাখা হয়েছে, যাতে ভবিষ্যতে যেকোনো archived JS সরাসরি `05`-এ drop-in করা যায়।

---
