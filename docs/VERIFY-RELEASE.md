# Verifying a dictyonos release

A release attaches six files.  [.github/workflows/release.yml](../.github/workflows/release.yml)
builds them from the tagged tree, boots both published bootable artifacts (the
qemu bundle archive and the bootable disk image) before publishing, signs the
checksum manifest, and verifies its own signature before anything is uploaded:

| asset | what it is |
| --- | --- |
| `dictyonos-<tag>-x86_64-qemu.tar.zst` | the prebuilt qemu bundle (kernel ELF, initramfs, ext2 rootfs, `start.sh`, `BUILD-INFO`, docs) |
| `dictyonos-<tag>-x86_64-bootable.img.zst` | the self-bootable disk image (same kernel/initramfs/rootfs, no host `-kernel` needed), zstd-compressed |
| `asterinas-osdk-bin.elf` | the bare kernel ELF, also inside the bundle |
| `BUILD-INFO` | the provenance record described below; also inside the qemu bundle |
| `SHA256SUMS` | `sha256sum` lines covering both archives, the ELF and `BUILD-INFO` |
| `SHA256SUMS.sigstore.json` | a Sigstore bundle: keyless cosign signature over `SHA256SUMS` |

`SHA256SUMS` cannot list itself, and it cannot list the signature sidecar that
signs it.  Those two are the only attachments outside the manifest.

## Check the hashes

Download every asset into one directory and run the manifest from there:

```sh
mkdir dictyonos-<tag> && cd dictyonos-<tag>
gh release download <tag> -R LinTrau/DictyonOS
sha256sum -c SHA256SUMS
```

Every listed file must print `OK`.  This proves the files are the ones the
manifest describes, but not who produced the manifest; that is the signature's
job.

## Verify the signature over SHA256SUMS

Install [cosign](https://github.com/sigstore/cosign) and verify the Sigstore
bundle.  The release workflow runs cosign from the flake's locked nixpkgs-lix
input (`nix shell --inputs-from . nixpkgs-lix#cosign --command cosign ...`);
from a checkout of this repository you can prefix the commands below with
`nix shell --inputs-from . nixpkgs-lix#cosign --command` to use that same
pinned cosign:

```sh
cosign verify-blob \
  --bundle SHA256SUMS.sigstore.json \
  --certificate-identity-regexp '(?i)^https://github\.com/LinTrau/dictyonos/\.github/workflows/release\.yml@refs/tags/v.*$' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  SHA256SUMS
```

`Verified OK` means the manifest was signed by a short-lived Fulcio certificate
issued to a GitHub Actions run of this repository's `release.yml` workflow on a
`v*` tag ref.  There is no private key in the repository or in Actions
secrets: GitHub Actions hands the run an OIDC token, cosign exchanges it for the
certificate, and the bundle carries the signature, the certificate and the
transparency-log proof.

Notes on the identity:

* The canonical repository name on GitHub is `LinTrau/DictyonOS`; other docs
  and older links spell it `LinTrau/dictyonos`.  The `(?i)` flag in the
  regexp matches the identity GitHub issues (`https://github.com/LinTrau/DictyonOS/.github/workflows/release.yml@refs/tags/<tag>`)
  without pinning the spelling of a renamed repository.
* The regexp accepts any `v*` tag.  To pin one release exactly, use an exact
  identity instead of the regexp:

  ```sh
  cosign verify-blob \
    --bundle SHA256SUMS.sigstore.json \
    --certificate-identity "https://github.com/LinTrau/DictyonOS/.github/workflows/release.yml@refs/tags/<tag>" \
    --certificate-oidc-issuer https://token.actions.githubusercontent.com \
    SHA256SUMS
  ```

* `--certificate-oidc-issuer https://token.actions.githubusercontent.com`
  pins the issuer to GitHub Actions; without it a certificate from another OIDC
  issuer with a matching subject could pass.

## What BUILD-INFO records

`BUILD-INFO` is plain text, one `key=value` per line (`#` lines are
comments; split each data line on the first `=`).  The bytes inside the qemu
bundle and the attached `BUILD-INFO` are identical, and the attached copy is
covered by `SHA256SUMS`.

| field | meaning |
| --- | --- |
| `source_revision` | `git rev-parse HEAD` of the tree the release was built from |
| `source_ref` | the git ref built: `refs/tags/<tag>` in release CI, or the local branch / `HEAD` |
| `source_tag` | the tag name, or `none` when the tree had no exact tag; in release CI it is the released tag |
| `source_dirty` | `true` if the worktree had uncommitted or untracked files during assembly; a release must be `false` |
| `flake_lock_sha256` | SHA-256 of `flake.lock` (hex), i.e. the exact pinned revisions of every input |
| `nix_version` | output of `nix --version` used to build and assemble |
| `build_system` | Nix system of the build (`x86_64-linux`) |
| `bundle_name` | the bundle directory name the archive was made from |
| `kernel` | Nix store path of the `kernel` derivation |
| `initramfs` | Nix store path of the `initramfs` derivation |
| `rootfs` | Nix store path of the `rootfs` derivation |
| `system` | Nix store path of the sixos `system` (configuration) derivation |
| `boot_image` | Nix store path of the `bootImage` derivation, or `none` if the flake had no such output |

## Check the build inputs yourself

The signature says the manifest and the files it lists came out of the release
workflow.  `BUILD-INFO` is what the workflow records about the inputs.  To
check that record against the source:

```sh
git clone https://github.com/LinTrau/DictyonOS
cd DictyonOS && git checkout <source_revision>
sha256sum flake.lock            # must equal flake_lock_sha256 in BUILD-INFO
nix build .#kernel .#initramfs .#rootfs .#system .#bootImage --no-link --print-out-paths
```

Compare the printed store paths with `BUILD-INFO`.  When `source_dirty=false`
and the checkout's `flake.lock` matches, these paths are the inputs a Nix build
of that revision resolves to; a mismatch means the release was not built from
that tree, or a lockfile escaped the record.  If `source_dirty=true`, the
bundle cannot be reproduced from the recorded commit at all: treat it as a
development artifact, not a release.

## What this proves — and what it does not

**What it proves.**  If `sha256sum -c` and `cosign verify-blob` both succeed
under the identity above, then:

* every file listed in `SHA256SUMS` is byte-for-byte the file that was
  hashed during a run of `.github/workflows/release.yml` in
  `LinTrau/DictyonOS` at a `v*` tag ref;
* the manifest itself was not replaced in transit: it is signed by a Fulcio
  certificate bound to the GitHub Actions OIDC identity of that workflow run,
  and the bundle's transparency-log entry records the signing event;
* the build and the packaging used the recorded `source_revision`, `source_ref`
  and `flake.lock` digest (the workflow reads them from its own checkout).

**What it does not prove.**

* **It is not a SLSA / in-toto provenance attestation.**  `SHA256SUMS.sigstore.json`
  authenticates the checksum manifest, not the build's claims: there is no
  signed statement binding the source revision, builder and outputs in a
  verifiable attestation format, and nothing verifies `BUILD-INFO` against an
  independent builder.  To check the inputs, reproduce the build as above.
* **It does not prove reproducibility.**  The store paths in `BUILD-INFO` are
  what Nix on the runner resolved; the workflow does not rebuild on a second
  machine and compare outputs.  `source_dirty=true` rules reproducibility out
  entirely.
* **It does not sign the assets individually.**  The signature covers only
  `SHA256SUMS`; the guarantee for the archives is transitive through the
  hashes in that manifest.  Keep the manifest and its bundle together.
* **It does not make the tag trustworthy.**  The identity regexp above accepts
  any `v*` tag pushed by anyone with write access to the repository and with
  permission to run its workflows.  Pin the exact tag identity when that
  matters, and review the source before trusting the code.
* **The signature sidecar is outside the manifest.**  `SHA256SUMS` cannot cover
  `SHA256SUMS.sigstore.json` (that would be self-referential).  The sidecar's
  authenticity comes from the Fulcio certificate and the transparency log, not
  from a hash in the manifest.
