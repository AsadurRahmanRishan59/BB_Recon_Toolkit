# Wildcard Host Output Structure (Scripts 01–10)

This guide combines the output paths defined by scripts `01` through `10`.
Replace `example.com` with the authorized program domain. Files and folders
marked optional are created only when the related phase runs, its tool/input is
available, or it produces results. Empty result files may still be created.

## Wildcard target root

For a wildcard such as `*.example.com`, script `02` uses the slug
`wild.example.com`, so the default target root is
`recon_target/wild.example.com/`. Scripts `03`–`09` use that same root when
passed `--from` or `-o` as appropriate.

```text
recon_target/
└── wild.example.com/
    ├── scope_exact.txt                       # only when exact scope is supplied to 02
    ├── subdomains/                           # 02
    │   ├── unique.txt
    │   ├── alive_hosts.txt
    │   ├── alive_urls.txt
    │   ├── index.json
    │   ├── diff.txt
    │   ├── raw/
    │   │   └── amass_raw.txt
    │   └── history/
    │       └── unique.<UTC timestamp>.txt
    ├── wordlists/                            # 02; when brute runs
    │   └── custom_wordlist.txt
    ├── screenshots/                          # 02; when screenshots run
    │   └── <gowitness screenshot files>
    ├── ports/                                # 02; when port scan runs
    │   ├── naabu.txt
    │   ├── hosts_open.txt
    │   ├── hosts_clean.txt
    │   └── waf_suspicion.txt                 # only when suspicious hosts are found
    ├── scans/                                # 02; when nmap runs
    │   └── nmap.txt
    ├── urls/                                 # 02 and 04
    │   ├── raw/                              # 04; archive sources that ran
    │   │   ├── gau.txt
    │   │   ├── waybackurls.txt
    │   │   └── waymore.txt
    │   ├── all_raw.txt                       # 04
    │   ├── archive_scoped.txt                # 04
    │   ├── archive_discarded.txt             # 04
    │   ├── archive_verified.txt              # 04; only with --verify
    │   ├── js_urls.txt                       # 04
    │   ├── other_urls.txt                    # 04
    │   └── crawl_subs/                       # 02; when crawl_subs runs
    │       ├── katana_urls.txt
    │       ├── subjs_urls.txt
    │       ├── js_inventory.tsv
    │       ├── extracted_endpoints.txt
    │       ├── endpoint_hosts.txt
    │       ├── endpoint_host_evidence.tsv
    │       ├── crawl_hosts_scoped.txt
    │       └── glf/                          # GoLinkFinder evidence, when available
    │           ├── completed.txt
    │           ├── timed_out.txt
    │           ├── failed.txt
    │           └── raw/
    │               └── job.<id>/
    │                   ├── raw.txt
    │                   ├── source_url.txt
    │                   ├── status.txt
    │                   └── stderr.txt
    ├── cloud/                                # 03; when run
    │   ├── cloud_assets_found.txt
    │   ├── bucket_probe_all.tsv
    │   └── by_provider/                      # when bucket_perm runs
    │       ├── S3/{found.txt, probe_all.tsv, error.log}
    │       ├── GCS/{found.txt, probe_all.tsv, error.log}
    │       ├── Azure/{found.txt, probe_all.tsv, error.log}
    │       ├── DO/{found.txt, probe_all.tsv, error.log}
    │       ├── Wasabi/{found.txt, probe_all.tsv, error.log}
    │       └── Firebase/{found.txt, probe_all.tsv, error.log}
    ├── har/                                  # 05; input HARs copied here
    │   └── <capture>.har
    ├── js/                                   # 05
    │   ├── urls.txt
    │   ├── url_map.txt
    │   └── files/
    │       ├── <sha1-12>.js.src
    │       ├── <sha1-12>.js                  # beautified output
    │       └── <sha1-12>.js.map              # optional source map
    ├── endpoints/                            # 05, 09
    │   ├── url_pool.txt                      # 05
    │   ├── har_requests.txt                  # 05
    │   ├── if_out.txt                        # 05
    │   ├── if_out_filtered.txt               # 05
    │   ├── merged_endpoints.txt              # 09
    │   ├── endpoints_without_params.txt      # 09; input to 08
    │   ├── FINAL_ATTACK_VECTORS.txt          # 09
    │   ├── attack_vectors_UNVERIFIED.txt     # 09
    │   └── attack_vectors_API_UNCONFIRMED.txt # 09
    ├── secrets/                              # 05; 10 when directed here
    │   ├── sf_out.txt                        # 05
    │   ├── key_status.txt                    # 10
    │   └── 10.run.log                        # 10
    ├── gf/                                   # 05; only patterns with hits
    │   └── gf_<pattern>.txt
    ├── enumeration/                          # 06, 07, 08
    │   ├── crawl/                            # 06
    │   │   ├── .seeds.txt
    │   │   ├── katana_results.txt
    │   │   ├── katana_headless_results.txt   # only with --headless
    │   │   ├── golinkfinder_results.txt
    │   │   └── all_crawl_urls.txt
    │   ├── ffuf/                             # 07; only with --confirm-noisy
    │   │   ├── raw/
    │   │   │   └── <host>.<dir|file|api>.json
    │   │   ├── dir_fuzz_results.json
    │   │   ├── file_fuzz_results.json
    │   │   ├── api_fuzz_results.json
    │   │   └── ffuf_discovered_urls.txt
    │   └── params/                           # 08
    │       └── hidden_parameters_found.txt
    ├── notes.md                              # 05; created once, not overwritten
    ├── summaries/
    │   ├── 02.summary.txt
    │   ├── 03.summary.txt                    # 03
    │   ├── 03.summary_providers.txt          # 03; bucket_perm provider breakdown
    │   ├── 04.summary.txt
    │   ├── 05.summary.txt
    │   ├── 06.summary.txt
    │   ├── 07.summary.txt
    │   ├── 08.summary.txt
    │   └── 09.summary.txt
    └── logs/
        ├── 02.run.log
        ├── 02.<phase>.done
        ├── 03.run.log
        ├── 03.<phase>.done
        ├── 04.run.log
        ├── 04.<phase>.done
        ├── 05.run.log
        ├── 05.<phase>.done
        ├── 06.run.log
        ├── 06.<phase>.done
        ├── 07.run.log
        ├── 07.<phase>.done
        ├── 08.run.log
        ├── 08.<phase>.done
        ├── 09.run.log
        └── 09.<phase>.done
```

`02.<phase>.done` through `09.<phase>.done` are resume markers for completed
phases, not scan results. Script `10` does not use this shared `logs/` layout:
it writes `10.run.log` alongside `key_status.txt` in its output directory.
The tree shows representative files; a phase may skip a file if its
prerequisites are missing or it is disabled.

## Script-by-script coverage

| Script | Output location and files | Notes |
| --- | --- | --- |
| `01-company-asset-discovery.sh` | Separate `company-discovery-<company_slug>/` directory; see below. | Takes a company name, not a wildcard target. It is not the producer of `recon_target/wild.example.com/`; use it only when starting from a company and candidates need review. |
| `02-subdomain-recon.sh` | Wildcard target root: `subdomains/`, `wordlists/`, `screenshots/`, `ports/`, `scans/`, `urls/crawl_subs/`, `summaries/02.summary.txt`, `logs/02.run.log` and phase markers. | Primary creator of the target root. Screenshots, crawl evidence, ports, and nmap output depend on options, tools, and results. |
| `03-cloud-asset-recon.sh` | `cloud/` and `summaries/03.summary*.txt`; `logs/03.run.log` and phase markers. | Pass `--from recon_target/wild.example.com` to share the wildcard root. Provider directories are created for bucket probing. |
| `04-archive-url-recon.sh` | `urls/raw/`, `urls/all_raw.txt`, `urls/archive_scoped.txt`, `urls/archive_discarded.txt`, `urls/js_urls.txt`, `urls/other_urls.txt`, optional `urls/archive_verified.txt`, summary and log/markers. | Archive collection is passive by default; `archive_verified.txt` is only produced with `--verify`. |
| `05-har-js-endpoint-recon.sh` | `har/`, `js/`, `endpoints/`, `secrets/sf_out.txt`, `gf/`, `notes.md`, summary and log/markers. | Use `--from` with the target root to consume 04 archive URL lists and write to the same root. |
| `06-site-crawl-recon.sh` | `enumeration/crawl/`, summary and log/markers. | Reads 02 `subdomains/alive_urls.txt`; reads and merges 04 `urls/archive_scoped.txt`. Headless output requires `--headless`. |
| `07-endpoint-bruteforce.sh` | `enumeration/ffuf/`, summary and log/markers. | Requires `--from <target-root> --confirm-noisy`; result JSON and discovered URLs depend on ffuf/jq and successful runs. |
| `08-param-discovery.sh` | `enumeration/params/hidden_parameters_found.txt`, summary and log/markers. | `--from` reads 09 `endpoints/endpoints_without_params.txt`. By default, only GET parameter discovery is enabled. |
| `09-attack-vector-builder.sh` | `endpoints/merged_endpoints.txt`, `endpoints/endpoints_without_params.txt`, three attack-vector lists, summary and log/markers. | Merges existing endpoint evidence without network requests; `FINAL_ATTACK_VECTORS.txt` and unverified lists are kept distinct by default. |
| `10-secret-key-validation.sh` | `secrets/key_status.txt` and `secrets/10.run.log` when given `-o recon_target/wild.example.com/secrets`. | Input is 05's `secrets/sf_out.txt`. Requires `--program-policy-ack`; checks are sent to the candidate key's service, not the target. |

### Script 01 separate output

`01-company-asset-discovery.sh` writes to
`company-discovery-<company_slug>/` by default (or the directory passed with
`-o`). Its files are not nested in the wildcard target root:

```text
company-discovery-<company_slug>/
├── asn_list.txt
├── network_ranges.txt
├── free_source_domains.txt
├── paid_source_domains.txt
├── candidate_root_domains.txt
├── verified_candidates.txt
├── unverified_candidates.txt
├── verification_report.tsv
├── verified_ranges.txt
├── live_ips.txt                     # when ip_recon runs
├── ip_http_metadata.json            # when ip_recon runs
├── ip_dns_metadata.json             # when ip_recon runs
├── domains_from_ips.txt             # when ip_recon runs
├── summary.txt
└── logs/
    ├── 01.run.log
    └── 01.<phase>.done
```

## Output flow and important exceptions

1. Run `02` for the authorized wildcard/root domain. Its `alive_urls.txt` is
   the input used by `03`, `06`, and `07`.
2. Run `04` for archive URL collection. Its scoped URLs feed `05` and are
   merged (not refetched) by `06`.
3. Run `05` with `--from <target-root>` and any authorized HAR input. Its
   endpoint and secret outputs feed `09` and `10`.
4. Run `06` and, only when authorized, `07`. Run `09` to merge the collected
   endpoint sources; run `08` after `09` has created
   `endpoints_without_params.txt`.
5. To keep script 10's output inside the combined root, set
   `-o recon_target/wild.example.com/secrets`. Its default output directory is
   the directory containing the input file; it does not create
   `logs/10.run.log` or a `summaries/10.summary.txt`.

Script `01` is intentionally separate because company-name discovery and a
known wildcard scope are different starting points. Script `00` is a batch
runner, not part of the requested `01`–`10` output list; it adds
`batch_summary.txt` and `pipeline.log` at its base output directory.
