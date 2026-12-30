#### C. Compliance (SBOM + License + Vulnerability — combined single job)

Combine SBOM generation, license compliance, and vulnerability scanning into a single `compliance` job. This saves 2 billable minutes per push (3 jobs → 1), since each GitHub Actions job is billed minimum 1 minute even if it runs in 15 seconds.

**Scanner cadence (cost-aware split — where each layer runs):**

| Trigger | What runs | Where it lives | Why this cadence |
|---------|-----------|----------------|------------------|
| **PR** (every push) | Trivy CVE scan, Semgrep, Checkov, Zizmor (job-level skip on path-irrelevant changes) | `security.yml` | PR-time signal; required checks block merge on CRITICAL/HIGH |
| **Push to main** | SBOM generation (Syft), Trivy license + vuln scan, Cosign keyless sign (if release artifact) | `tests.yml` `compliance` job (`if: github.event_name == 'push'`) | SBOM is a release-artifact concern, not a per-PR concern — generating it for unmerged code wastes minutes and produces unused artifacts |
| **Release** (`release: types: [published]`) | GitHub-native build provenance attestation (when eligible — see Section D) + Cosign keyless sign for binaries | separate `release.yml` / `release-build.yml` | OIDC + attestations need release context, isolated permissions |
| **Weekly** (cron) | OpenSSF Scorecard (18 security practices) | `scorecard.yml` | Repo-level posture doesn't change per-commit; weekly catches drift in the practice score |
| **Weekly** (cron) | Trivy dependency re-scan against the current CVE database | `scheduled-cve-scan.yml` | The PR gate only fires on PRs/pushes — a CVE disclosed against an already-pinned dep stays dormant until some unrelated PR happens to re-run trivy. Time, not the diff, is the trigger |

This matches ChatGPT's "PR = lightweight, push = artifact, release = signing, weekly = posture" recommendation — the compliance and scorecard jobs are already gated to non-PR triggers; PR-time scanning is delegated to `security.yml`. Don't move SBOM generation onto PR triggers — it would burn minutes and storage on artifacts that never ship.

```yaml
  compliance:
    if: github.event_name == 'push'
    needs: test  # or 'build' if the first job is named 'build'
    runs-on: ubuntu-latest
    permissions:
      contents: read
    steps:
      - name: Harden Runner
        uses: step-security/harden-runner@bf7454d06d71f1098171f2acdf0cd4708d7b5920 # v2.20.0
        with:
          egress-policy: audit
      - uses: actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0 # v7.0.0
        with:
          persist-credentials: false
      - name: Generate SBOM
        uses: anchore/sbom-action@e22c389904149dbc22b58101806040fa8d37a610 # v0.24.0
        with:
          format: spdx-json
          output-file: sbom.spdx.json
      - name: Trivy license scan
        uses: aquasecurity/trivy-action@ed142fd0673e97e23eac54620cfb913e5ce36c25 # v0.36.0
        with:
          scan-type: fs
          scanners: license
          severity: CRITICAL
          exit-code: 1
      - name: Trivy vulnerability scan
        uses: aquasecurity/trivy-action@ed142fd0673e97e23eac54620cfb913e5ce36c25 # v0.36.0
        with:
          scan-type: fs
          scanners: vuln
          severity: CRITICAL,HIGH
          ignore-unfixed: true
          exit-code: 1
```

**Key points:**
- `needs:` must match the first job name (`test` or `build`)
- All three scans run sequentially in one runner (saves 2 billable minutes vs 3 parallel jobs)
- If license scan fails, vuln scan still won't run — acceptable tradeoff for the cost savings
- SBOM scans lockfiles (`package-lock.json`, `Cargo.lock`, `requirements.txt`, `Package.resolved`, etc.)
- Syft auto-detects the package manager from the repo contents
- Trivy vuln: `exit-code: 1` makes CRITICAL/HIGH a hard gate; `ignore-unfixed: true` skips unfixable CVEs
- Trivy license: CRITICAL only (GPL-3.0, AGPL-3.0); HIGH (LGPL) doesn't block

<details><summary>Adding Build Attestations (requires GitHub Team or public repos)</summary>

`actions/attest-build-provenance` creates a signed provenance statement ("this SBOM was built by this workflow, from this commit"). However, it requires **GitHub Team plan ($4/user/month) or a public repository**. Private repos on the free plan get:

```
Error: Feature not available for the <org> organization.
To enable this feature, please upgrade the billing plan, or make this repository public.
```

To add attestations when eligible, add these permissions and step to the `sbom` job:

```yaml
    permissions:
      contents: read
      id-token: write        # Sigstore OIDC for keyless attestation
      attestations: write    # GitHub Artifact Attestations API
    steps:
      # ... after SBOM generation ...
      - name: Attest SBOM provenance
        uses: actions/attest-build-provenance@a2bbfa25375fe432b6a289bc6b6cd05ecd0c4c32 # v4.1.0
        with:
          subject-path: sbom.spdx.json
```

Verify locally: `gh attestation verify sbom.spdx.json --repo owner/repo`

</details>

#### E–F. Vulnerability Scanning + License Compliance

**Now combined into the `compliance` job above (Section C. Compliance).** Previously separate `vuln-scan` and `license-check` jobs, consolidated 2026-03-25 to save 2 billable minutes per push (each job is billed minimum 1 minute).

