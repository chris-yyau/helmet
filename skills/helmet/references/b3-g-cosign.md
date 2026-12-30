#### G. Release with Cosign (forge only)

For repos that produce binaries, add `.github/workflows/release-build.yml`, triggered by `release: types: [published]`. semantic-release in `release.yml` creates that release (see I). In this setup, give semantic-release a GitHub App token (or a PAT) with the permissions of the `release` job in I: GitHub starts no workflow for a release that was created with the default `GITHUB_TOKEN`.

```yaml
# Triggers on: a published GitHub Release
# Produces: cross-compiled binaries + SBOM + Cosign signatures
# Verify: cosign verify-blob --signature forge-linux-amd64.sig --certificate forge-linux-amd64.pem forge-linux-amd64
```

**Belt-and-suspenders for release artifacts:**
| Layer | Tool | Applies to | What it proves |
|-------|------|-----------|----------------|
| SBOM | Syft (anchore/sbom-action) | All repos with deps | What dependencies are inside |
| Release attestation | GitHub (attest-build-provenance) | Source-only repos (Section D. Release Archive Attestation) | Source archives built by CI, not tampered |
| Signature | Cosign (keyless via Sigstore) | Binary repos only | Binary integrity (not tampered post-build) |
| Binary attestation | GitHub (attest-build-provenance) | Binary repos only | Who built it and how |

**Requires:** GitHub Team plan or public repo for all attestation features.

