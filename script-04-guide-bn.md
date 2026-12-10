# Script 04 Guidebook — `04-archive-url-recon.sh` (v2.1.0)

> এই গাইডবুকটি [`04-archive-url-recon.sh`](file:///run/media/rishan/D0/Antigravity_Recon_Toolkit/BB_Toolkit/04-archive-url-recon.sh) (v2.1.0) এবং [`reconlib.sh`](file:///run/media/rishan/D0/Antigravity_Recon_Toolkit/BB_Toolkit/reconlib.sh)-এর সোর্স কোড অনুযায়ী লেখা।  
> **সতর্কতা:** শুধুমাত্র authorized bug bounty program-এর in-scope asset-এ ব্যবহার করুন।

---

## ১. পরিচিতি (Overview)

`04-archive-url-recon.sh` হলো **passive historical URL mining** ও **targeted Wayback snapshot + cloud-hosting extraction** স্ক্রিপ্ট (Group B, Script ID: `04`)।

এর মূল কাজ:
1. Third-party archive (`gau`, `waybackurls`, `waymore`) থেকে কোনো target domain-এর পুরোনো ও ঐতিহাসিক URL সংগ্রহ করা।
2. Scope অনুযায়ী পরিষ্কার করে JS (`.js` / `.mjs`) ও অন্যান্য URL আলাদা করা।
3. *(Opt-in)* Live target-এ URL-গুলো যাচাই (`--verify`) করা।
4. *(Opt-in)* High-signal dead/404 ফাইল (যেমন `config*.js`, `admin*.js`, `.js.map`, `.json`, `.yml`, `swagger`, `graphql`, `.sql`, `.bak`) ফিল্টার করে **Wayback Machine** থেকে raw snapshot ডাউনলোড করা (`--fetch-archive`)।
5. *(Opt-in / Zero-network)* Archive URL ও ডাউনলোড করা ফাইল থেকে **Cloud hosting / Storage bucket / PaaS / CDN** রেফারেন্স খুঁজে বের করা (`--cloud-archive` বা `--fetch-archive`)।

> **গুরুত্বপূর্ণ নিয়ম:**  
> - Default mode-এ `04` কখনোই target-এ কোনো request পাঠায় না (১০০% passive)।  
> - IP বা CIDR (যেমন `10.0.0.1` বা `10.0.0.0/24`) target হিসেবে নেয় না, কারণ archive-গুলো domain-keyed।

---

## ২. স্ক্রিপ্ট কীভাবে কাজ করে — প্রতিটি Phase ও Resume Marker

`04`-এর পূর্ণ phase pipeline হলো:

```text
collect -> scope -> split -> verify -> archive_filter -> archive_dead -> archive_fetch -> archive_cloud -> summary
```

প্রতিটি phase সফলভাবে শেষ হলে `logs/` ফোল্ডারে একটি করে **resume marker** তৈরি হয় (`logs/04.<phase>.done`)। পরের বার স্ক্রিপ্ট চালালে (যদি `--force` বা `--only` না দেন এবং output ফাইলটি খালি না থাকে), সেই phase-টি `[=] resuming` দেখিয়ে skip হয়।

| ক্রম | Phase | Network / Target Traffic | কাজ কী করে | Output ফাইল | Resume Marker |
| :--- | :--- | :--- | :--- | :--- | :--- |
| ১ | `collect` | Third-party only (Zero target traffic) | `gau` (wayback, commoncrawl, otx, urlscan), `waybackurls`, এবং `waymore -mode U` চালিয়ে সব raw URL একত্র করে ও sort/dedup করে। | `urls/raw/*.txt`, `urls/all_raw.txt` | `logs/04.collect.done` |
| ২ | `scope` | Zero network | URL fragment (`#...`) বাদ দেয়, `url_scope_filter` দিয়ে in-scope রাখে, এবং বাদ পড়া URL আলাদা করে। | `urls/archive_scoped.txt`, `urls/archive_discarded.txt` | `logs/04.scope.done` |
| ৩ | `split` | Zero network | `archive_scoped.txt` থেকে path-এর শেষে `.js`/`.mjs` আছে এমন URL ও বাকি URL আলাদা করে। | `urls/js_urls.txt`, `urls/other_urls.txt` | `logs/04.split.done` |
| ৪ | `verify` | **Target-touching** (শুধু `--verify` দিলে) | Scope confirm (`y/N`) নিয়ে research header সহ প্রতিটি scoped URL `curl` করে live status (`2xx`, `3xx`, `401`, `403`, `405`) নোট করে। | `urls/archive_verified.txt` | `logs/04.verify.done` |
| ৫ | `archive_filter` | Zero network (শুধু `--fetch-archive` বা `--only`) | `js_urls.txt` ও `other_urls.txt` থেকে high-signal JS, `.js.map`, API spec, config, ও backup URL ফিল্টার করে। | `urls/archive_candidates.txt` | `logs/04.archive_filter.done` |
| ৬ | `archive_dead` | **Target-touching** (যদি `archive_verified.txt` না থাকে) | `archive_verified.txt` থাকলে তা থেকেই dead বের করে (target hit না করে)। না থাকলে শুধু `archive_candidates.txt`-এ `HEAD`/`GET` পাঠিয়ে `404`/`410`/`000` (অথবা `--include-live` হলে সব) বেছে নেয়। | `urls/archive_dead_candidates.txt` | `logs/04.archive_dead.done` |
| ৭ | `archive_fetch` | Third-party only (`web.archive.org`) | Wayback CDX API থেকে সর্বশেষ `200 OK` snapshot-এর timestamp নেয় (`collapse=digest`), এবং `https://web.archive.org/web/<ts>id_/<url>` দিয়ে raw ফাইল ডাউনলোড করে (৫ MB cap)। | `urls/archive_files/<hash12>.<ext>`, `urls/archive_files/manifest.tsv` | `logs/04.archive_fetch.done` |
| ৮ | `archive_cloud` | Zero network (শুধু `--fetch-archive`, `--cloud-archive` বা `--only`) | `urls/all_raw.txt` ও `urls/archive_files/*` স্ক্যান করে Cloud storage (S3, GCS, Azure, DO, Wasabi, Firebase, B2, R2), PaaS/CDN (`cloudfront`, `execute-api`, `run.app`, `azurewebsites`, `workers.dev`, ইত্যাদি), ও config bucket key বের করে। | `urls/archive_files/cloud_refs.tsv` | `logs/04.archive_cloud.done` |
| ৯ | `summary` | Zero network | সব phase-এর সংখ্যা ও target root summary লিখে screen + ফাইলে দেখায়। | `summaries/04.summary.txt` | *(সবসময় চলে)* |

### Scope কীভাবে নির্ধারিত হয়?
1. `--exact-scope <file>` দিলে exact-match mode চালু হয় (ওই ফাইলের প্রতিটি host-ই কেবল allowed)।  
   * *নিরাপত্তা গার্ড:* `01`-এর output ডিরেক্টরি থেকে দিলে ফাইলের নাম অবশ্যই `verified_candidates.txt` হতে হবে (`unverified_candidates.txt` থাকলে script থেমে যাবে)।
2. না দিলে output root-এ `scope_exact.txt` থাকলে সেটি নেয়।
3. তাও না থাকলে `<target>` hostname ধরে wildcard regex mode (`*.<target>`) ব্যবহার করে।
4. `-x <pattern>` দিয়ে যেকোনো out-of-scope subdomain, IP বা CIDR বাদ দেওয়া যায়।

---

## ৩. সব CLI Flag এবং সম্ভাব্য সব Usage

### সব Flag-এর তালিকা

| Flag | কাজ | Default |
| :--- | :--- | :--- |
| `-o <dir>` | Output root ডিরেক্টরি সেট করা | `./recon_target/<slug>` |
| `--exact-scope <file>` | Exact-match scope ফাইল (প্রতি লাইনে একটি hostname) | Wildcard regex mode |
| `-x`, `--exclude <pat>` | Out-of-scope host/IP/CIDR বাদ দেওয়া (একাধিকবার দেওয়া যায়) | নেই |
| `-H "Name: val"` | Custom header যোগ করা (শুধু target-touching phase-এ) | নেই |
| `-H1 <user>` | `X-HackerOne-Research: <user>` header শর্টকাট | নেই |
| `-HBB <user>` | `X-Bug-Bounty: <user>` header শর্টকাট | নেই |
| `--no-headers` | সব custom ও config header বন্ধ করা | Off |
| `--rate <N>` | Target-এ request/sec (`verify` এবং `archive_dead`-এর জন্য) | `5` |
| `--verify` | Scoped URL-গুলো live target-এ probe করা | Off |
| `--fetch-archive` | `archive_filter -> archive_dead -> archive_fetch -> archive_cloud` চালানো | Off |
| `--cloud-archive` | শুধু `archive_cloud` চালানো (zero network) | Off |
| `--include-live` | `archive_dead`-এ dead ছাড়াও live candidate রাখা (Wayback diff-এর জন্য) | Off |
| `--wb-rate <N>` | Wayback Machine-এ request/sec (`archive_fetch`) | `1` |
| `--versions <N>` | প্রতি URL-এ কয়টি distinct Wayback digest ডাউনলোড হবে | `1` |
| `--pattern <regex>` | `archive_filter`-এ বাড়তি custom regex যোগ করা (একাধিকবার দেওয়া যায়) | নেই |
| `--force` | পুরোনো resume marker উপেক্ষা করে সব phase নতুন করে চালানো | Off |
| `--only <phase>` | নির্দিষ্ট শুধু একটি phase চালানো | সব selected phase |
| `--yes` | `verify` / `archive_dead`-এর `y/N` confirmation অটো-accept করা | Off |
| `-q` | Quiet mode (স্ক্রিনে কম log দেখাবে) | Off |
| `-h`, `--help` | Help টেক্সট দেখানো | — |

---

### ব্যবহারের সব বাস্তব Scenario (Usage Examples)

#### Scenario 1: Day-1 Default Passive Run (Zero target traffic)
নতুন target-এ প্রথমবার চালানোর স্ট্যান্ডার্ড নিয়ম:
```bash
./04-archive-url-recon.sh -o ./recon_target/wild.example.com -x 'blog.example.com' example.com
```

#### Scenario 2: Exact Scope File দিয়ে Run
যেসব program-এ wildcard নেই, শুধু নির্দিষ্ট কিছু subdomain in-scope:
```bash
./04-archive-url-recon.sh -o ./recon_target/example --exact-scope ./scope.txt app.example.com
```

#### Scenario 3: Live Verification (`--verify`) সহ Run
Archive URL-গুলোর কোনটা এখনো live আছে তা দেখতে (research header সহ):
```bash
./04-archive-url-recon.sh -o ./recon_target/wild.example.com -H1 myuser --rate 5 --verify example.com
```

#### Scenario 4: Targeted Wayback Snapshot Download (`--fetch-archive`)
High-signal dead ফাইল (`.js.map`, `config*.js`, `admin*.js`, `.json`, `.yml`, `swagger`, `.sql`, `.bak` ইত্যাদি) ফিল্টার করে Wayback থেকে নামানো এবং সাথে সাথে cloud reference বের করা:
```bash
./04-archive-url-recon.sh -o ./recon_target/wild.example.com -H1 myuser --fetch-archive example.com
```
*(দ্রষ্টব্য: আগেই `--verify` চালানো থাকলে `archive_dead` আর target-এ probe না করেই `archive_verified.txt` থেকে dead list তৈরি করে নেবে।)*

#### Scenario 5: শুধু Cloud Hosting খোঁজা — Zero Network (`--cloud-archive`)
আগে `04` চালানো থাকলে কোনো network request না পাঠিয়েই `all_raw.txt` ও ডাউনলোড করা ফাইল থেকে cloud bucket/PaaS/CDN বের করা:
```bash
./04-archive-url-recon.sh -o ./recon_target/wild.example.com --cloud-archive example.com
```

#### Scenario 6: Custom Pattern + Multiple Versions + Live Diff
ধরুন আপনি `internal` বা `v1/auth` যুক্ত ফাইলও ধরতে চান, প্রতিটি ফাইলের সর্বশেষ ৩টি version চান, এবং live ফাইলেরও পুরোনো snapshot চান:
```bash
./04-archive-url-recon.sh -o ./recon_target/wild.example.com \
  --fetch-archive --include-live --versions 3 --wb-rate 2 \
  --pattern 'internal|v1/auth|firebase' example.com
```

#### Scenario 7: নির্দিষ্ট কোনো Phase আলাদাভাবে চালানো (`--only`) বা Rerun (`--force`)
```bash
# শুধু filter phase চালানো (কী কী candidate পেল দেখতে)
./04-archive-url-recon.sh -o ./recon_target/wild.example.com --only archive_filter example.com

# শুধু Wayback download phase আবার চালানো
./04-archive-url-recon.sh -o ./recon_target/wild.example.com --only archive_fetch example.com

# সব marker মুছে পুরোটা নতুন করে চালানো
./04-archive-url-recon.sh -o ./recon_target/wild.example.com --force --fetch-archive example.com
```

#### Scenario 8: Batch Pipeline (`00-pipeline-runner.sh`)
একসাথে অনেক target চালালে [`00-pipeline-runner.sh`](file:///run/media/rishan/D0/Antigravity_Recon_Toolkit/BB_Toolkit/00-pipeline-runner.sh) প্রতিটি domain-এর জন্য `02`-এর পর `04` স্বয়ংক্রিয়ভাবে চালায় (`--verify` দিলে সেটাও `04`-এ forward হয়)।

---

## ৪. আউটকাম — কী কী ফাইল তৈরি হয় (Outcomes)

সব আউটপুট `<target_root>/` (যেমন `./recon_target/wild.example.com/`) এর নিচে তৈরি হয়:

| ফাইল / ডিরেক্টরি | Format / বিষয়বস্তু | বিবরণ |
| :--- | :--- | :--- |
| `urls/raw/{gau,waybackurls,waymore}.txt` | Plain URLs | প্রতিটি tool-এর আলাদা raw output |
| `urls/all_raw.txt` | Plain URLs (unique) | সব tool-এর মিলিত raw URL (scope filter-এর আগে; third-party cloud URL এখানেও থাকে) |
| `urls/archive_scoped.txt` | Plain URLs (unique) | Fragment ছাড়া, in-scope ও exclude-filtered চূড়ান্ত archive URL |
| `urls/archive_discarded.txt` | Plain URLs | Scope filter-এ বাদ পড়া URL (audit trail ও cloud URL চেকের জন্য) |
| `urls/js_urls.txt` | Plain URLs | `archive_scoped.txt`-এর `.js` ও `.mjs` URL |
| `urls/other_urls.txt` | Plain URLs | `archive_scoped.txt`-এর বাকি সব non-JS URL |
| `urls/archive_verified.txt` | `<code>\t<url>` | (`--verify` দিলে) Live target-এ যেসব URL `2xx`/`3xx`/`401`/`403`/`405` দিয়েছে |
| `urls/archive_candidates.txt` | Plain URLs | (`archive_filter`) High-signal JS, `.js.map`, config, API spec, backup URL |
| `urls/archive_dead_candidates.txt` | `<live_code>\t<url>` | (`archive_dead`) যেসব high-signal URL live-এ `404`/`410`/`000` (বা `--include-live` সহ সব) |
| `urls/archive_files/<hash12>.<ext>` | Raw file content | (`archive_fetch`) Wayback থেকে নামানো unmodified snapshot (`hash12` = URL-এর SHA-1-এর প্রথম ১২ অক্ষর) |
| `urls/archive_files/manifest.tsv` | `<hash12>\t<live_code>\t<timestamp>\t<url>` | ডাউনলোড করা প্রতিটি snapshot-এর ম্যাপ |
| `urls/archive_files/cloud_refs.tsv` | `<category>\t<kind>\t<match>\t<source>` | (`archive_cloud`) পাওয়া সব `storage`, `paas_cdn`, এবং `config_hint` রেফারেন্স |
| `logs/04.<phase>.done` | Timestamp | প্রতিটি phase-এর resume marker |
| `logs/04.run.log` | Execution log | বিস্তারিত লগ (custom header-এর value redacted থাকে) |
| `summaries/04.summary.txt` | Key-value summary | মোট URL, JS, other, candidate, snapshot ও cloud ref সংখ্যা |

---

## ৫. কারা এই ডেটা Consume করে ও কীভাবে Integrate করবেন

### ক. Built-in / স্বয়ংক্রিয় Consumers (এখনই কাজ করে)

1. **[`02-subdomain-recon.sh`](file:///run/media/rishan/D0/Antigravity_Recon_Toolkit/BB_Toolkit/02-subdomain-recon.sh#L384-L388)** (`phase_subs`):
   * **কী নেয়:** `urls/all_raw.txt` (যদি `02`-এর আগে `04` চালানো থাকে)।
   * **কীভাবে integrate করবেন:** একই `-o <target_root>` দিয়ে `02`-এর আগে `04` চালালেই হবে। `02` নিজেই `all_raw.txt` থেকে hostname বের করে তার subdomain list-এ যোগ করবে।
2. **[`05-har-js-endpoint-recon.sh`](file:///run/media/rishan/D0/Antigravity_Recon_Toolkit/BB_Toolkit/05-har-js-endpoint-recon.sh#L173-L186)**:
   * **কী নেয়:** `urls/js_urls.txt` ও `urls/other_urls.txt`।
   * **কীভাবে integrate করবেন:**
     ```bash
     ./05-har-js-endpoint-recon.sh -t example.com --from ./recon_target/wild.example.com
     ```
     `05` এই JS URL-গুলো live server থেকে নামিয়ে Beautify + LinkFinder + SecretFinder চালায় এবং `gf` pattern filter করে।
3. **[`06-site-crawl-recon.sh`](file:///run/media/rishan/D0/Antigravity_Recon_Toolkit/BB_Toolkit/06-site-crawl-recon.sh#L201-L203)**:
   * **কী নেয়:** `urls/archive_scoped.txt`।
   * **কীভাবে integrate করবেন:** `--from ./recon_target/wild.example.com` দিলে `06` তার crawl ফলাফলের সাথে archive URL-গুলো `[archive]` ট্যাগ দিয়ে `enumeration/crawl/all_crawl_urls.txt`-এ merge করে (নতুন করে fetch করে না)।
4. **[`09-attack-vector-builder.sh`](file:///run/media/rishan/D0/Antigravity_Recon_Toolkit/BB_Toolkit/09-attack-vector-builder.sh#L195-L197)**:
   * **কী নেয়:** `urls/archive_scoped.txt`।
   * **কীভাবে integrate করবেন:** `--from ./recon_target/wild.example.com` দিলে `09` archive URL-গুলোকে `archive` ট্যাগ দিয়ে `endpoints/attack_vectors_UNVERIFIED.txt`-এ রাখে (অথবা live source-এও থাকলে `FINAL_ATTACK_VECTORS.txt`-এ merge করে; `--merge-unverified` দিলে সবই `FINAL`-এ নেয়)।

---

### খ. নতুন ডেটার (`archive_files/` ও `cloud_refs.tsv`) Integration অপশন

নতুন ডাউনলোড করা ফাইলগুলো আপাতত আলাদা রাখা হয়েছে যেন stale archive ডেটা আপনার live recon দূষিত না করে। যখনই integrate করতে চাইবেন:

1. **Archived JS ফাইলগুলো `05` → `09` ও `10`-এ feed করা:**  
   `04`-এর `archive_fetch` এবং `05`-এর `fetch_js` **একই `hash12` (`sha1sum | cut -c1-12`) নামকরণ** ব্যবহার করে। তাই `05` চালানোর আগে archived `.js` ফাইলগুলো `js/files/<hash12>.js.src` নামে কপি করে দিলে (`--force` ছাড়া `05` চালালে):
   ```bash
   mkdir -p ./recon_target/wild.example.com/js/files
   for f in ./recon_target/wild.example.com/urls/archive_files/*.js; do
     cp -n "$f" "./recon_target/wild.example.com/js/files/$(basename "$f").src"
   done
   ./05-har-js-endpoint-recon.sh -t example.com --from ./recon_target/wild.example.com
   ```
   ফলে `05` live server-এ 404 পেলেও archived JS ফাইলটি beautify করবে, LinkFinder দিয়ে endpoint বের করে `09`-এ দেবে, এবং SecretFinder দিয়ে secret বের করে [`10-secret-key-validation.sh`](file:///run/media/rishan/D0/Antigravity_Recon_Toolkit/BB_Toolkit/10-secret-key-validation.sh)-এ দেবে।

2. **`cloud_refs.tsv` কে [`03-cloud-asset-recon.sh`](file:///run/media/rishan/D0/Antigravity_Recon_Toolkit/BB_Toolkit/03-cloud-asset-recon.sh)-এ কাজে লাগানো:**
   * `cloud_refs.tsv`-এর `config_hint` লাইন থেকে পাওয়া bucket/project নামগুলো `-k` হিসেবে `03`-এ দিন:
     ```bash
     ./03-cloud-asset-recon.sh --from ./recon_target/wild.example.com -k <found-bucket-keyword>
     ```
   * `storage` ক্যাটাগরির S3/GCS/Azure URL-গুলো ব্রাউজার বা `curl` দিয়ে check করে দেখুন এখনো public/listable বা takeover-eligible কি না।
   * `paas_cdn` ক্যাটাগরির origin host (`execute-api`, `run.app`, `azurewebsites.net`, `cloudfront.net`) গুলো সরাসরি probe করে দেখুন CDN/WAF bypass করা যায় কি না বা dangling CNAME/takeover আছে কি না।

3. **Non-JS ফাইল (`.json`, `.yml`, `.sql`, `.js.map`, ইত্যাদি) স্ক্যান করা:**  
   এগুলোর জন্য `trufflehog filesystem urls/archive_files/` বা `grep`/`jq` চালিয়ে API endpoint ও secret খুঁজে ম্যানুয়ালি Burp বা `09`-এ (`--burp-sitemap`) ব্যবহার করতে পারেন।

---

## ৬. ডিজাইন ডিসিশনসমূহ (Design Decisions)

1. **Default-এ কেন Passive (`--verify` ও `--fetch-archive` opt-in)?**  
   অনেক সময় আপনি শুধু scope বুঝতে বা subdomain seed (`02`) তৈরি করতে `04` চালান। তাই default run-এ target-এ কোনো packet না পাঠিয়ে শুধু third-party archive query করা হয়—এতে accidental out-of-scope traffic বা rate-limit হওয়ার ঝুঁকি থাকে না।
2. **`waymore -mode U` কেন (পুরো archive body না নামানোর কারণ)?**  
   সব URL-এর response body নামালে গিগাবাইট ডেটা, হাজার হাজার 404/CSS/HTML noise, আর প্রচুর সময় নষ্ট হয়। তাই `collect`-এ শুধু URL নেওয়া হয়, আর `--fetch-archive` দিয়ে কেবল **high-signal + dead/404** ফাইলগুলোকেই target করা হয়।
3. **Target-এ `archive_dead` check কেন করা হয় (এবং `archive_verified.txt` reuse)?**  
   যে ফাইল এখনো live আছে, সেটি `05` সরাসরি target থেকেই নামাতে পারে—তার জন্য Wayback-এ সময় নষ্ট করার দরকার নেই। আর আগে `--verify` চালানো থাকলে `archive_dead` নতুন করে target-এ request না পাঠিয়ে `archive_verified.txt` থেকেই dead list বের করে নেয়।
4. **Wayback CDX-এ `filter=statuscode:200&collapse=digest` এবং `id_` flag কেন?**  
   - `statuscode:200` নিশ্চিত করে Wayback-এর 404/302 capture যেন ডাউনলোড না হয়।  
   - `collapse=digest` একই ফাইলের duplicate snapshot বাদ দিয়ে শুধু পরিবর্তিত version-গুলো দেয়।  
   - `https://web.archive.org/web/<ts>id_/<url>`-এর `id_` modifier Wayback-এর HTML toolbar ও rewritten link ছাড়া **অবিকল আসল ফাইল** দেয়।
5. **Research Headers কেন Wayback-এ পাঠানো হয় না?**  
   `fetch_url --third-party` ব্যবহার করায় `-H1`/`-HBB` বা `headers.conf`-এর research header কখনোই `web.archive.org`-এ যায় না; এগুলো কেবল target-touching phase (`verify`, `archive_dead`) এ পাঠানো হয়।
6. **Third-party Cloud URLs কেন `archive_cloud` দিয়ে আলাদাভাবে recover করা হয়?**  
   `phase_scope` শুধু target domain-এর URL `archive_scoped.txt`-এ রাখে; ফলে `*.s3.amazonaws.com` বা `*.cloudfront.net` ধরনের URL `archive_discarded.txt`-এ চলে যায়। `archive_cloud` সরাসরি `all_raw.txt` ও ডাউনলোড করা ফাইল স্ক্যান করে সেই হারানো cloud asset-গুলোকে ধরে আনে।
7. **`archive_files/` ও `cloud_refs.tsv` কেন `05`/`09` থেকে আলাদা রাখা হয়েছে?**  
   পুরোনো archive ডেটায় অনেক সময় retired endpoint বা revoked key থাকে। আলাদা রাখলে আপনি আগে যাচাই করে সিদ্ধান্ত নিতে পারবেন কোন অংশগুলো `05`, `03`, বা `09`-এ feed করবেন।
8. **`hash12` নামকরণ ও ৫ MB ফাইল সীমা:**  
   `05-har-js-endpoint-recon.sh`-এর সাথে হুবহু মিল রেখে `sha1sum | cut -c1-12` ও `5 MB` cap রাখা হয়েছে, যাতে ভবিষ্যতে যেকোনো archived JS সরাসরি `05`-এ drop-in করা যায়।

---

## ৭. Advanced Workflows & Real-World Case Study (`ticketmaster.de`)

বড় কোনো টার্গেটে (যেমন `ticketmaster.de`) এক কমান্ডে (`--fetch-archive`) পুরো পাইপলাইন না চালিয়ে, ফেজ বাই ফেজ স্ক্রিপ্ট চালিয়ে কীভাবে নিখুঁতভাবে ডেটা অ্যানালাইসিস করা যায়, তার একটি বাস্তব উদাহরণ নিচে দেওয়া হলো। এই ম্যানুয়াল অ্যাপ্রোচে আমরা টাইম এবং রিসোর্স বাঁচিয়ে শুধুমাত্র "High-Signal" ফাইলগুলোর পেছনে লেগেছি।

> **কোন ধাপে কার সাথে যোগাযোগ হয়েছে:**  
> - ধাপ ১, ২, ৩, ৫, ৬ → target-এ **কোনো** request যায়নি (শুধু third-party archive বা local ফাইল)।  
> - ধাপ ৪ (`archive_dead`) → **এটিই একমাত্র ধাপ যা target-এ request পাঠিয়েছে** (৩০৬টি candidate-এ HEAD, `403`/`405` হলে GET)।

---

### ৭.১. রিয়েল-ওয়ার্ল্ড Step-by-Step কেস স্টাডি (`ticketmaster.de`)

#### ধাপ ১: শুধুমাত্র র’ ডেটা কালেক্ট করা (Collect)
প্রথমে আমরা শুধুমাত্র থার্ড-পার্টি সোর্স (Wayback, Common Crawl) থেকে URL কালেক্ট করেছি।
```bash
./04-archive-url-recon.sh -o ./recon_target/wild.ticketmaster.de ticketmaster.de --only collect
```
**ফলাফল:** এটি `urls/all_raw.txt` তৈরি করেছে যেখানে প্রায় ৪,২৮,০০০+ র’ URL ছিল।

#### ধাপ ২: Scope, Split এবং gf (Filtering)
এরপর আমরা কালেক্ট করা ডেটাকে স্কোপ করেছি, JS ও অন্যান্য ফাইলে ভাগ করেছি, এবং প্যারামিটার ভিত্তিক অ্যানালাইসিসের জন্য `gf` চালিয়েছি (এখানে `--verify` দেওয়া হয়নি, তাই টার্গেটে কোনো লাইভ রিকোয়েস্ট যায়নি)।
```bash
./04-archive-url-recon.sh -o ./recon_target/wild.ticketmaster.de ticketmaster.de --gf
```
**ফলাফল:** এটি ডুপ্লিকেট বাদ দিয়ে ১,২৭,৩৮৮টি স্কোপড URL (127k) তৈরি করেছে এবং ৬৯৪টি JS ফাইল আলাদা করেছে।

*(দ্রষ্টব্য: `gf` কোনো pattern-এ ৯০%-এর বেশি URL match করলে স্ক্রিপ্ট ওয়ার্নিং দেয়—তখন `~/.gf/<pattern>.json`-এ ফাঁকা বা অতি-বিস্তৃত regex আছে কিনা দেখুন।)*

#### ধাপ ৩: ক্যান্ডিডেট ফিল্টার এবং Locale Collapse
আমরা শুধুমাত্র হাই-সিগন্যাল ফাইলগুলো (যেমন `.json`, `.js`, `graphql`, `config` ইত্যাদি) বের করার জন্য `archive_filter` চালালাম। যেহেতু টার্গেটটি জার্মান ডোমেইন ছিল এবং এতে অনেক ভাষার (`/de-de/`, `/en-us/`) ডুপ্লিকেট পেজ ছিল, তাই আমরা `--collapse-locales 2` ব্যবহার করেছি।
```bash
./04-archive-url-recon.sh -o ./recon_target/wild.ticketmaster.de ticketmaster.de --only archive_filter --collapse-locales 2
```
**ফলাফল:** ১,২৭,৩৮৮টি URL থেকে ফিল্টার করে মাত্র ৩০৬টি (306) হাই-সিগন্যাল ক্যান্ডিডেট পাওয়া গেল (`urls/archive_candidates.txt`)।

#### ধাপ ৪: লাইভ সার্ভারে ডেড লিংক চেক (Archive Dead)
ক্যান্ডিডেটগুলো লাইভ টার্গেটে এখনো আছে কিনা, তা চেক করার জন্য আমরা এই ফেজ চালালাম।
```bash
./04-archive-url-recon.sh -o ./recon_target/wild.ticketmaster.de ticketmaster.de -H1 <your-handle> --only archive_dead
```
**ফলাফল:** স্ক্রিপ্টটি ৩০৬টি URL-এ curl রিকোয়েস্ট পাঠিয়ে দেখল— ১১টি `404` এবং ১৪টি `000` (কানেকশন ফেইল) দিচ্ছে। মোট ২৫টি ডেড ক্যান্ডিডেট (`urls/archive_dead_candidates.txt`) খুঁজে পাওয়া গেল, যা Wayback থেকে ডাউনলোড করার জন্য পারফেক্ট।

*(দ্রষ্টব্য: এই ধাপে scope confirm prompt (`y/N`) আসে, আর research header (`-H1`) না দিলে ওয়ার্নিং দেখায়। শেষে স্ক্রিপ্ট একটি status histogram ছাপে, যেমন `status: 404=11 000=14 200=...`।)*

#### ধাপ ৫: ওয়েব্যাক মেশিনের টাইমলাইন চেক (Archive Inventory)
আমরা ব্লাইন্ডলি ফাইল ডাউনলোড না করে, প্রথমে দেখলাম ফাইলগুলোর কত বছরের হিস্ট্রি আছে।
```bash
./04-archive-url-recon.sh -o ./recon_target/wild.ticketmaster.de ticketmaster.de --only archive_inventory
```
**ফলাফল:** এটি `urls/archive_inventory.tsv` তৈরি করল। আমরা দেখলাম ৩০৬টি ফাইলের মোট ৭০৫টি ইউনিক স্ন্যাপশট (Unique Snapshots) আছে।

#### ধাপ ৬: ম্যানুয়াল ফিল্টারিং এবং শুধু "পরিবর্তিত" ফাইলগুলো ডাউনলোড (Custom Fetch)
আমরা চাইনি ৭০৫টি ফাইল ডাউনলোড করতে। তাই আমরা `awk` কমান্ড দিয়ে ইনভেন্টরি ফাইল থেকে শুধুমাত্র সেই URL-গুলো বের করলাম যেগুলো সময়ের সাথে কমপক্ষে ১ বারের বেশি পরিবর্তন হয়েছে (`unique_snapshots > 1`)।
```bash
OUT=./recon_target/wild.ticketmaster.de

# ১. শুধু পরিবর্তিত URL-গুলোর লিস্ট তৈরি (কলাম ৩ = unique_snapshots)
awk -F'\t' 'NR>1 && $3 > 1 {print $1}' "$OUT/urls/archive_inventory.tsv" > "$OUT/urls/changed_only.txt"

# ২. ক্যান্ডিডেটদের মধ্যে যেগুলো পরিবর্তিত (exact match), তার থেকে শুধু API/JS/JSON ফাইল ফিল্টার
grep -Fxf "$OUT/urls/changed_only.txt" "$OUT/urls/archive_candidates.txt" \
  | grep -Ei '\.(js|json)|graphql|api' > "$OUT/urls/juicy_targets.txt"
```
*(দ্রষ্টব্য: `changed_only.txt` ধাপ ২-এ ব্যবহার না করলে `juicy_targets.txt`-এ অপরিবর্তিত ফাইলও ঢুকে যায়।)*

এরপর আমরা শুধুমাত্র সেই "Juicy Targets" গুলো Wayback থেকে ডাউনলোড করলাম, এবং প্রতিটির সর্বোচ্চ ৫টি পুরোনো ভার্সন (oldest) নামালাম।
```bash
./04-archive-url-recon.sh -o ./recon_target/wild.ticketmaster.de ticketmaster.de \
  --fetch-from ./recon_target/wild.ticketmaster.de/urls/juicy_targets.txt \
  --versions 5 --snapshot-mode oldest
```
*(দ্রষ্টব্য: `--fetch-from` নিজে থেকেই `archive_fetch` চালু করে—আলাদা `--fetch-archive` লাগে না। পুরোনো স্ক্রিপ্ট কপিতে এটি skip হয়ে যায় (`skipped: archive_fetch`); সেক্ষেত্রে `--fetch-archive` যোগ করুন। `--versions 5` মানে প্রতি URL-এ সর্বোচ্চ ৫টি **ভিন্ন content**; কম থাকলে কম নামে।)*

> আরও সতর্ক থাকতে চাইলে snapshot ডাউনলোডের পর `--cloud-archive` দিয়ে নতুন ফাইলগুলো cloud reference-এর জন্য স্ক্যান করুন (`--fetch-from` একা এটি করে না):
> ```bash
> ./04-archive-url-recon.sh -o ./recon_target/wild.ticketmaster.de ticketmaster.de --only archive_cloud --cloud-archive
> ```

**কেন এই ম্যানুয়াল পদ্ধতিটি সেরা?**

- ধাপ ৫ ও ৬ লাইভ টার্গেটে কোনো অপ্রয়োজনীয় ট্রাফিক পাঠায় না (Target Safe)—শুধু `web.archive.org`-এ যায়।
- হাজার হাজার ফাইল ডাউনলোড করে ডিস্ক ভরে ফেলার ঝুঁকি নেই।
- `--fetch-from` ব্যবহার করার কারণে স্ক্রিপ্ট আগের `archive_dead` ফেজটি স্কিপ করে সরাসরি Wayback Machine-এ যায়।
- `grep` এবং `awk` দিয়ে ফিল্টার করার কারণে আমরা সরাসরি `config.js`, `graphql` বা `api` ফাইলগুলোর ডিফারেন্ট ভার্সন পেয়ে যাই, যেখানে প্রায়ই সিক্রেট বা ওল্ড এন্ডপয়েন্ট লিক হয়।

---

### ৭.২. Advanced Techniques & Edge Cases

#### ১. Understanding and Using `--collapse-locales`
- **কী:** আধুনিক ওয়েবসাইটগুলোতে একই পেজ বিভিন্ন ভাষায় (যেমন `/en-us/`, `/de-de/`) থাকে। `--collapse-locales 2` দিলে স্ক্রিপ্ট **একই host + একই base path**-এ সর্বোচ্চ ২টি ভাষার ভার্সন রাখে, বাকিগুলো বাদ দেয়।
- **কেন সাধারণত নিরাপদ:** ফ্রন্টএন্ড JS এবং API এন্ডপয়েন্টগুলো সাধারণত গ্লোবাল থাকে (যেমন `/js/main.js`), আর সেগুলোর path-এর শুরুতে locale segment থাকে না—তাই সেগুলো collapse হয় না। ফলে ডাউনলোড টাইম অনেক কমে, কিন্তু কোর কোড মিস হওয়ার সম্ভাবনা কম।
- **সীমাবদ্ধতা:** path-এর প্রথম segment যদি দুই অক্ষরের (বা `xx-yy`) হয়, যেমন `/me/`, `/id/`, সেটিকেও locale ধরা হতে পারে—তবে কেবল তখনই কিছু বাদ পড়বে যখন একই host + base path-এর **৩টি বা তার বেশি** variant থাকে। সন্দেহ হলে ফ্ল্যাগ ছাড়া `archive_candidates.txt`-এর সাথে তুলনা করুন।

#### ২. Handling SPAs (Single Page Applications) in `archive_dead`
- **সমস্যা:** SPA সাইটগুলোতে ডিলিট হওয়া `.json` বা `.js` ফাইলের জন্যও সার্ভার `200 OK` এবং `text/html` রিটার্ন করে।
- **স্ক্রিপ্টের সমাধান:** স্ক্রিপ্ট এই মিসম্যাচ ধরতে পেরে ওয়ার্নিং দেয়: `[!] content-type mismatch: ... -> text/html (expected json)`। (শুধু `2xx` উত্তরেই এটি চেক হয়; `404` পেজ HTML হওয়াই স্বাভাবিক।)
- **ব্যবহার:** ডিফল্টভাবে স্ক্রিপ্ট এগুলোকে "Live" ধরে বাদ দেয়। যদি আপনি জোর করে SPA-র আড়ালে লুকানো ওল্ড ফাইল Wayback থেকে নামাতে চান, তবে `--include-live` ফ্ল্যাগ ব্যবহার করতে হবে।
- **ভুল ধারণা এড়ান:** `0 dead candidates` আসা মানে এই নয় যে ফাইলগুলো নিশ্চিতভাবে SPA—status histogram ও mismatch ওয়ার্নিং দেখে সিদ্ধান্ত নিন।

#### ৩. The "Changed-Only" Diff Workflow (Inventory Filtering)
ফাইল ডাউনলোড না করে শুধু ইনভেন্টরি দেখে বোঝা যায় কোন ফাইলগুলো আসলে পরিবর্তন হয়েছে। যেমন:
```bash
OUT=./recon_target/wild.ticketmaster.de

# ইনভেন্টরি থেকে শুধু পরিবর্তিত ফাইলগুলোর লিস্ট বের করা (যেখানে unique_snapshots > 1)
awk -F'\t' 'NR>1 && $3 > 1 {print $1}' "$OUT/urls/archive_inventory.tsv" > "$OUT/urls/changed_only.txt"

# ইনভেন্টরিতে কতবার পরিবর্তন হয়েছে তা একনজরে দেখা
grep -Ff "$OUT/urls/juicy_targets.txt" "$OUT/urls/archive_inventory.tsv" | awk -F'\t' '{print $3 " changes -> " $1}' | sort -rn
```
*(দ্রষ্টব্য: `grep -F` substring মিলায়, তাই `/a.js` লাইন `/a.js?v=2`-ও ধরতে পারে—ফলাফল দ্রুত নজর বুলানোর জন্য, নির্ভুল গণনার জন্য নয়।)*

#### ৪. Filtering "Juicy" Targets
৩০০+ ক্যান্ডিডেট থেকে শুধু API বা JS ফাইলগুলো আলাদা করতে:
```bash
grep -Ei '\.(js|json)|graphql|api' "$OUT/urls/archive_candidates.txt" > "$OUT/urls/juicy_targets.txt"
```
*(সবচেয়ে সংকীর্ণ লিস্ট চাইলে ৭.১-এর ধাপ ৬-এর মতো আগে `changed_only.txt`-এর সাথে intersect করুন।)*

#### ৫. Live Probing (`archive_dead`) without downloading
কোনো snapshot না নামিয়ে শুধু দেখতে চাইলে কোন ফাইলগুলো এখন 404:
```bash
./04-archive-url-recon.sh -o <target_dir> <target> -H1 <your-handle> --only archive_dead
```
> এটি snapshot ডাউনলোড করে না, কিন্তু **target-এ request পাঠায়** (scope confirm prompt আসবে)।

| Status | মানে |
|---|---|
| `404` / `410` | ফাইলটি সার্ভার থেকে ডিলিট করা হয়েছে → dead candidate |
| `000` | কানেকশন ফেইল (সম্ভবত ডেড সাবডোমেইন, বা timeout/TLS সমস্যা) → dead candidate |
| `301` / `302` | রিডাইরেক্ট (dead ধরা হয় না) |
| `403` | অ্যাক্সেস নিষিদ্ধ—WAF হতে পারে; ফাইল আছে কিনা বোঝা যায় না (dead ধরা হয় না) |
| `200` | live (SPA হলে `text/html` mismatch ওয়ার্নিং দেখুন) |