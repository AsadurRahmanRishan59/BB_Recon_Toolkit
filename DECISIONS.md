# DECISIONS.md

Resolved ambiguities for the Bug Bounty Recon Toolkit build. The spec
(`Bug Bounty Recon Toolkit — Build Specification (rev. 2).md`) is the
source of truth; this file records how named gaps were resolved and any
new gaps found while reading. Entries a–j are the operator-supplied
resolutions from `prompt_for_claude.txt`; k onward are gaps found during
Phase 0 reading and environment verification.

---

## Operator-supplied resolutions (use as given)

### a. §0 "§6.3" reference → treat as §6
§0's preface says "third-party tool behavior beyond the versions in §6.3."
There is no §6.3; the version-pin list lives in §6 ("Tool versions
pinned"). **Resolution:** every "§6.3" reference means §6.

### b. 03 `katana_cloud` grep → grep headers and HTML bodies; one pass over the raw response file
Katana `-sr -srd <dir>` stores each response (status line + headers +
body) in one file per URL. A single grep over that whole stored file
matches provider patterns whether they appear in a header (e.g.
`Location:`, `Server:`) or in the HTML body. The body grep is a superset,
so **one pass over each raw stored response file suffices** — no separate
header/body passes.

### c. naabu `-rate` is packets/sec — correct as written in §4.1
§4.1 shows `naabu -rate 100` (default) / `-rate 500` (--fast). naabu's
`-rate` flag is packets per second. This is **correct as written**; do
not "fix" it to anything else. (Note: §4.1 `--fast` row says naabu
`-rate 500`; the existing recon.sh used 1000. The spec value 500 wins —
see decision (q).)

### d. §5.0.8 slug: `*` → `wild` standalone; `*` → `_` when embedded
`slug(target)`: `*` becomes the literal word `wild` when it is the whole
label (`*.example.com` → `wild.example.com`), but a `*` embedded inside a
larger label becomes `_` (`api-*.example.com` → `api-_.example.com`).
**Resolution:** replace a standalone `*` label with `wild`; replace an
embedded `*` with `_`. Implemented in `slug()` as: first turn any `*`
that constitutes an entire dot-delimited label into `wild`, then map any
remaining `*` (embedded) to `_`, then apply the general
`[^a-z0-9.-] → _` rule and `_` collapse.

### e. 00 IP/CIDR validation is pre-batch
If any target line in the scope file is an IP or CIDR and `--include-cloud`
is set but no `-k`/`--keywords-map` entry covers that IP/CIDR target, 00
**exits 2 before the batch starts** (before touching the first target).
Per §5 00 keyword rule 4: "An IP/CIDR target with no `-k`/`--keywords-map`
entry covering it → exit 2 naming the target." Validation happens during
arg/plan validation, pre-batch.

### f. 10 Twilio "line/key" → same line or immediately preceding line contains literal 'token'
§5 10 Twilio-token rule: a 32-hex value is a token candidate only when
"immediately preceded by a line/key containing `token`." **Resolution:**
the value's own `sf_out.txt` line, **or the line immediately before it**,
contains the literal substring `token` (case-insensitive). Both the same
line and the one directly above count; nothing further back.

### g. All-sources-skipped = clean skip; at-least-one-attempted-and-all-failed = hard-fail
Per §5.0.7. If every source of a multi-source phase is **skipped**
(e.g. tool not installed → caught at preflight, or input empty), that is a
clean skip (exit 0 / warning). If **at least one source was attempted and
every attempt failed** (tool present, ran, produced nothing / errored for
all), the phase hard-fails (contributes exit 1). Preflight's
"all sources missing → exit 2" is distinct and happens earlier.

### h. Empty-input = clean skip; hard-fail only if input non-empty and every attempt failed
A phase whose input list is empty/missing **skips cleanly** (warning,
exit 0 for that phase). Hard-fail (exit 1) requires: input was non-empty
**and** every unit of work attempted on it failed.

### i. 09 confirmed-source set: `params` counts as confirmed; annotate params-sourced vectors
Per §5 09 "Split rule": confirmed sources = {`har`, `crawl`, `ffuf`,
`params`, `burp`}. `params` is confirmed because 08 only runs against a
live endpoint. **Additional annotation:** a vector whose params came from
the `params` source is annotated with `| confirmed=endpoint` in its
trailing fields, to record *why* it is confirmed (the endpoint was live).

### j. §3.2: add `02` to the consumer column for `urls/all_raw.txt`
`urls/all_raw.txt` is produced by `04`; its consumers are `04` and **also
`02`** (02's `subs` phase harvests hostnames from `urls/all_raw.txt` if 04
already ran — §2 stage 1.2.1, §3.2 note "02 (optional hostname harvest)").
The registry row's Consumers column reads: `04`, `02` (optional hostname
harvest).

---

## Gaps found during Phase 0 (proposed resolutions)

### k. Preflight under `--dry-run`: report-only, never exit 2 for missing tools
**Gap:** §5.0.2 says "a missing core tool → exit 2"; §5.0.9/§6 say
`--dry-run` must "print what would run and counts." On a host missing the
tools, exit-2-at-preflight would abort before the plan prints, defeating
dry-run and making every `--dry-run` smoke test unrunnable.
**Resolution:** under `--dry-run`, preflight runs as a **report** — it
lists, per phase, which tools are present and which are missing (core vs
source) — but does **not** exit 2 and makes no requests. Exit-2-on-
missing-core-tool still applies to real (non-dry-run) runs, where it
guards "before any request." Justification: dry-run issues zero requests,
so the guard that exit 2 protects does not apply; dry-run's whole purpose
(§6 "see before you commit") requires it to complete and print the plan.

### l. `python3` interpreter selection for 09 `--burp-sitemap`
**Gap:** spec says "parsed with `python3` stdlib `xml.etree`." On this host
`python3` is a non-functional Windows Store stub, while `python` is a real
Python 3.12. **Resolution:** 09 selects a Python 3 interpreter by trying,
in order, `python3` then `python`, and uses the first that runs
`python -c 'import sys; assert sys.version_info[0]==3'` successfully. "The
python3 stdlib" is read as "a Python 3 interpreter's stdlib," satisfying
Rule 3 (python3 stdlib is the one allowed non-bash exception; this picks
which Python 3 binary, it does not add a dependency). If neither is a
working Python 3, `--burp-sitemap` is skipped with a warning (the rest of
09 is pure bash and still runs).

### m. `js/url_map.txt` hash12 = **sha1**, not md5
**Gap:** §3.2 defines `hash12 = first 12 hex of sha1(url)`; the pre-rename
`jsrecon.sh` used `md5sum`. **Resolution:** 05 uses `sha1sum`, taking the
first 12 hex characters, to match the registry. (`js/files/<hash12>.js.src`
etc. are keyed by this.) This is a Phase 2 (05 feature) change.

### n. `bc` absent → integer rate math; `rate_sleep` flat-1s fallback
**Gap:** `bc` is not installed on this host. **Resolution:** `reconlib`'s
`rate_sleep` already falls back to a flat 1 s sleep when `bc` is missing
(acceptable; conservative). Everywhere else that needs a rate-derived
number (08's `D = ceil(1/rate)`, `delay_ms = 1000/rate`) uses **bash
integer arithmetic**, never `bc`, so the absence of `bc` changes only
sub-second sleep precision, never behavior.

### o. `jq` absent on this host → affected phases degrade, logged as environment finding
**Gap:** `jq` (pinned core in §6) is not installed here. It is used by:
02 (`httpx -json` parsing — has a grep/cut fallback already), 04 (none
directly), 05 (`parse_har` — core; no non-jq fallback), 07 (`jq -s`
result arrays — core), 01/03 (JSON API/response parsing). **Resolution:**
no code change to "work around" jq — it is a pinned dependency. Scripts
that need jq and don't find it warn and skip the affected phase (per the
missing-source/core rules); where jq is genuinely core (05 parse_har,
07 result-array assembly), preflight reports it. This is recorded as an
**environment limitation** of the build host, not a toolkit bug. Smoke
tests that depend on jq (05 HAR, 07 result arrays) are verified by
`--selftest`/`bash -n`/`--dry-run` plus logic inspection instead, and the
jq dependency is noted in BUILD_LOG.md.

### p. 01 markers and outputs live under 01's own `-o` directory
**Gap:** §5.0.2 says markers are `logs/<NN>.<phase>.done` "under the target
root (01: under its own directory)." **Resolution:** 01 has no target
root; its `logs/` (markers + `01.run.log`) and all outputs sit under 01's
`-o` dir (default `./company-discovery-<company_slug>`). `SCRIPT_ID=01`.

### q. §4.1 rate values beat the pre-rename recon.sh values where they differ
**Gap:** the pre-rename `recon.sh` `--fast` used `naabu -rate 1000` and
`gowitness --delay 0`; §4.1 `--fast` row specifies naabu `-rate 500` and
gowitness `--threads 5 --delay 1`. **Resolution:** §4.1 is the single
source of truth for rates (§E2). The renamed 02 uses the **§4.1 values**:
`--fast` → subfinder `-rl 20`, httpx `-rl 50 -threads 50`, naabu
`-rate 500 -c 25`, gowitness `--threads 5 --delay 1`, nmap
`--max-rate 200`, dnsx `-rl 200`, katana `-rl 30`. Default naabu stays
`-rate 100 -c 10`.

### r. 02 `-d/--deep` → naabu `-p 1-10000` (spec), not a top-5000 frequency list
**Gap:** the pre-rename recon.sh built a top-5000 port list from
nmap-services for `--deep`. §5 02 `-d` says "naabu `-p 1-10000` instead of
`-top-ports 1000`." **Resolution:** use the spec: deep mode passes
naabu `-p 1-10000`. The frequency-table code is dropped.

### s. `summaries/<NN>.summary.txt` and `logs/<NN>.run.log` naming
**Gap:** pre-rename scripts wrote `summary.txt` at the target root and
`logs/run.log`. §3.2 requires per-script `summaries/<NN>.summary.txt` and
`logs/<NN>.run.log`. **Resolution:** every renamed/!new script writes its
summary to `summaries/<NN>.summary.txt` and its log to
`logs/<NN>.run.log`, and markers to `logs/<NN>.<phase>.done`. 01 keeps
`summary.txt` at its own-dir root only where §3.2's 01 list names it
(`summary.txt`), with markers/log under 01's `logs/`.

### t. `whois` absent → 01 `verify_owner` WHOIS source skips cleanly
**Gap:** `whois` is not installed. It is one of three independent
`verify_owner` sources. **Resolution:** a missing `whois` makes WHOIS a
skipped source (warning), leaving TLS + ASN; verdicts still compute. Noted
as an environment finding. (`verify_owner` PASS needs ≥2 sources, so a
missing WHOIS lowers achievable confidence but does not error.)

### u. Research "Findings Report" file is absent from the directory
**Gap:** `prompt_for_claude.txt` lists
`Findings Report Bug Bounty Recon Toolkit Spec.md` as present "for
context." It is **not** in the directory (only the rev. 2 spec is).
**Resolution:** proceed from the rev. 2 spec, which is the stated source of
truth and already incorporates every finding (see its Revision log). No
blocker.

### v. 00 `--exact` root grouping uses `public_suffix_root`
**Gap:** §5 00 input contract: in `--exact` mode, lines are "folded into
one shared `scope_exact.txt`, grouped by registrable root via
`public_suffix_root`, and one `02`/`04` run happens per distinct root."
**Resolution:** 00 reuses the **same** `public_suffix_root` algorithm as
01 (PSL file if present, else the documented heuristic). One shared exact
scope file per distinct registrable root; each root's `02`/`04` run gets
`--exact-scope <that root's file>`. `00 --selftest` covers this grouping.
