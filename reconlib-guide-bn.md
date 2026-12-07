
# Script reconlib Guidebook — `reconlib.sh` (v2.0.0)

> এই গাইডবুকটি `reconlib.sh` (v2.0.0)-এর সোর্স কোড অনুযায়ী লেখা। এটি একটি shared Bash library, যা `00`–`10` স্ক্রিপ্টগুলোর মধ্যে source করা হয়।

---

## ১. পরিচিতি (Overview)

`reconlib.sh` হলো `00-pipeline-runner.sh` থেকে `10-secret-key-validation.sh` পর্যন্ত সব স্ক্রিপ্টের shared Bash library। এটি direct execute করার জন্য নয়, source করার জন্য:

```
. "$SCRIPT_DIR/reconlib.sh"
```

- Version: `RECONLIB_VERSION="2.0.0"`
- Double-source guard: `RECONLIB_LOADED=1` set থাকলে দ্বিতীয়বার source no-op (`return 0`)।
- Self-test mode:
  ```
  bash reconlib.sh --selftest
  ```
- Library-টি নিজে কিছু print করে না, যদি না কোনো function call করা হয়।

---

## ২. Globals (caller set করে, sane defaults আছে)

| Global | Default | Caller দায়িত্ব |
| :--- | :--- | :--- |
| `QUIET` | `0` | `-q` |
| `LOG_FILE` | `/dev/null` | `<root>/logs/NN.run.log` |
| `LOG_READY` | `1` | `0` হলে log `PRELOG[]` এ buffer |
| `SCRIPT_ID` | `""` | `"02"`, `"04"` ইত্যাদি |
| `FORCE` | `0` | `--force` |
| `ONLY` | `""` | `--only <phase>` |
| `YES` | `0` | `--yes` |
| `DRY_RUN` | `0` | `--dry-run` |
| `HEADERS_ALLOWED` | `0` | target-touching phase এ `1` |
| `NO_HEADERS` | `0` | `--no-headers` |
| `CONFIRM_COUNT` | `""` | non-TTY typed confirmation |
| `C_RED`, `C_GRN`, `C_YEL`, `C_CYN`, `C_RST` | `""` | `init_colors` সেট করে |

Array globals: `CLI_HEADERS`, `CFG_HEADERS`, `CUSTOM_HEADERS`, `FETCH_H`, `SENS_RAW`, `SENS_RED`, `PRELOG`, `EXCLUDE_PATTERNS`, `MISSING_TOOLS`।

Scope globals: `SCOPE_MODE` (`exact`/`regex`/`cidr`), `SCOPE_RE`, `WILDCARD_RE`, `SCOPE_ROOT`, `NET_LO`, `NET_HI`, `EXACT_SCOPE_SET{}`।

---

## ৩. Logging

| Function | কাজ |
| :--- | :--- |
| `log <msg>` | সবুজ timestamp, console + file |
| `say <msg>` | plain, no prefix |
| `warn <msg>` | হলুদ, auto `[!]` prefix |
| `err <msg>` | লাল, stderr + file |
| `die [code] <msg>` | `err` + `exit code` (default 1) |
| `cmdlog <msg>` | শুধু file এ `CMD:` prefix |
| `init_colors` | TTY হলে ANSI color set করে |

`LOG_READY=0` থাকলে সব log `PRELOG[]` array-তে buffer হয়। Caller পরে `LOG_FILE` ready হলে flush করে।

---

## ৪. Redaction

```
redact_header "Authorization: Bearer abc"
# → "Authorization: [REDACTED]"

redact_text "token=ABC...xyz"
# → sensitive substrings replaced

cmd_str curl -H "X-Auth: xyz" ...
# → printable, secrets hidden
```

- `REDACT_RE='(token|key|secret|auth|password|cookie)'` — header name based।
- `redact_text` আরো independent ভাবে Bearer token ও 32+ char run redact করে।

---

## ৫. Headers

| Function | কাজ |
| :--- | :--- |
| `norm_header "Name:value"` | → `"Name: value"`, fail হলে return 1 |
| `add_h1_header <user>` | `X-HackerOne-Research: <user>` |
| `add_hbb_header <user>` | `X-Bug-Bounty: <user>` |
| `add_raw_header "Name: val"` | raw custom header |
| `build_headers` | `~/.config/recon/headers.conf` + CLI merge (CLI wins), `FETCH_H` build, `NO_HEADERS=1` হলে সব clear |
| `require_headers_or_warn` | header না থাকলে warn (target phase এ) |

Merge priority: CLI > config।

---

## ৬. Validation / Math

| Function | কাজ |
| :--- | :--- |
| `have <cmd>` | `command -v` shortcut |
| `usort` | `LC_ALL=C sort -u` |
| `count_lines <file>` | 0 if missing |
| `is_ipv4 <str>` | octet ≤ 255 validation |
| `ip2int` / `int2ip` | IPv4 ↔ int (32-bit) |
| `cidr_bounds <a.b.c.d/N>` | `"lo hi"` ints, fail on invalid |
| `glob_to_regex <glob>` | anchored ERE, `*` → `.*`, `?` → `.` |
| `is_hostname <str>` | dotted, letters TLD |
| `slug <target>` | filesystem-safe slug |
| `public_suffix_root <host>` | PSL `_psl_root` বা heuristic fallback |

`slug` examples:

```
slug '*.example.com'    → wild.example.com
slug '10.0.0.0/24'      → 10.0.0.0_24
slug 'Example.COM'      → example.com
```

---

## ৭. Scope Setup ও Checking

Setup (একটা mode একবার):

```
scope_setup_regex <domain> [<wildcard_glob>]
scope_setup_exact <file>
scope_setup_cidr <cidr>
scope_resolve <exact_file|""> <root_dir|""> <root_cand|""> [<wildcard>]
```

`scope_resolve` order: exact file → `root_dir/scope_exact.txt` → regex `root_cand`।

Check:

```
host_in_scope <host_or_ip>     # 0 = in scope, 1 = out
exclude_match <host_or_ip>     # 0 = excluded (drop it)
scope_filter < hosts           # stdin→stdout, in-scope only
url_scope_filter < urls        # stdin→stdout, URL host in scope
url_to_host < urls             # stdin→stdout, bare hostnames
```

Mode details:

- regex: `SCOPE_RE` — `^([a-z0-9_]([a-z0-9_-]*[a-z0-9_])?\.)*<domain>$`, optional `WILDCARD_RE` narrowing
- exact: `EXACT_SCOPE_SET[host]=1`
- cidr: `NET_LO`/`NET_HI` ints, host must be valid IPv4 in range

`-x` (`EXCLUDE_PATTERNS`): Bash glob (`*.internal.example.com`), literal host, IP, বা CIDR — সবই support করে।

---

## ৮. Confirmation

```
confirm_yn "Proceed? [y/N]"
# --yes / TTY: y/N
# non-TTY without --yes → exit 2

confirm_typed "FAST" "Type FAST:"
# --yes NEVER skips
# non-TTY needs CONFIRM_COUNT env = expected string
```

---

## ৯. Preflight Tool Checks

```
need_tools core <names...>       # each required; any missing → block
need_tools source <names...>     # alternatives; ALL missing → block; SOME → warn
```

Caller pattern:

```
preflight() {
  MISSING_TOOLS=()
  selected collect && need_tools source gau waybackurls waymore || true
  for m in "${MISSING_TOOLS[@]}"; do warn "preflight: $m"; done
}
```

---

## ১০. Rate Limiting

```
rate_sleep <rps>
```

- decimals OK: `0.5` → `sleep 2.000`; `2` → `sleep 0.500`
- `0`, negative, invalid → `rate=1` fallback
- `awk`-based (bc dependency নেই)

---

## ১১. fetch_url

```
fetch_url [--no-headers] [--third-party] <url> <out> [<rate>] [<timeout_s>]
```

Return codes (v2.0.0):

| Code | Meaning | Caller behavior |
| :--- | :--- | :--- |
| `0` | Success (2xx) | Normal |
| `1` | Transient failure — network reset / timeout / 408 / 429 / 5xx after retries exhausted, OR out-of-scope refusal | Retry later, don't checkpoint |
| `2` | Permanent HTTP error — 3xx / 4xx (408, 429 বাদে) | Skip permanently, checkpoint |

Behavior matrix:

| Scenario | Scope check | Headers | Retry | Return |
| :--- | :--- | :--- | :--- | :--- |
| Target URL 200 | `host_in_scope` | `FETCH_H` if `HEADERS_ALLOWED=1 && !no_hdr && !NO_HEADERS` | no | `0` |
| Target URL out of scope | fail | — | no | `1` |
| Target URL transient fail | ok | as above | no | `1` |
| Third-party URL 200 | skip | none | no | `0` |
| Third-party URL 302 | skip | none | no | `2` |
| Third-party URL 429/5xx/reset | skip | none | `FETCH_RETRIES` times, backoff `FETCH_BACKOFF * 2^(n-1)` | `1` if exhausted |
| `DRY_RUN=1` | skip | — | no | `0` (cmdlog only) |

Third-party env vars:

```
FETCH_RETRIES=4  FETCH_BACKOFF=10   # defaults
```

Caller override:

```
FETCH_RETRIES=6 FETCH_BACKOFF=30 ./04-archive-url-recon.sh ...
```

Third-party curl uses `--compressed` (target path does not)।

---

## ১২. Resume Markers

```
resume_ok <phase> <output_file_or_dir>   # 0 = skip, 1 = run
begin_phase <phase>                      # clear this marker + all later markers (unless --only)
mark_done <phase>                        # timestamp file
selected <phase>                         # 0 = run, 1 = skip
```

Marker naming: `$LOG_DIR/NN.<phase>.done` (SCRIPT_ID namespaced)।

`resume_ok` returns 0 (skip) when all true:

- `FORCE ≠ 1`
- `ONLY` empty
- marker file exists
- output non-empty (file: `-s`; dir: has at least one file)

---

## ১৩. Self-test Coverage

```
bash reconlib.sh --selftest
```

Tests: `norm_header`, `add_h1_header`, `build_headers` CLI-over-config, `redact_header`/`redact_text`, regex/exact/cidr scope, `-x` glob/literal/CIDR exclusions, `cidr_bounds`, `slug`, `public_suffix_root` heuristic, `resume_ok` + `--force` + empty output।

Output: `reconlib.sh selftest: ALL PASS`।