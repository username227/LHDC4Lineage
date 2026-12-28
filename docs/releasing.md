# Release procedure

The two release workflows automate metadata and Magisk's update feed. They
do not publish a release, create a tag, change signing keys, or change the
installed module ID.

## Prepare a release

One-time setup: in the repository's **Settings → Actions → General → Workflow
permissions**, enable **Allow GitHub Actions to create and approve pull
requests**. The workflow creates a PR but does not approve or merge it. It does
not require a personal access token or additional secrets.

1. Open **Actions → Prepare Release → Run workflow**, select **main**.
2. Enter a new stable version without the `v` prefix (e.g. `0.5.3`).
3. Enter the changelog text. Separate bullets using literal `\n` (or actual
   newlines when using the CLI). Leading `- ` markers are optional.
4. Run the workflow. Select **dry_run** to validate and run tests without
   creating a branch or PR.
5. Review the PR from `release/<version>` and squash-merge it.

Preparation increments the APK and Magisk version codes independently, updates
their version strings, the installer message, module README heading, and
CHANGELOG.md. It rejects invalid or non-increasing versions, inconsistent
metadata, duplicate branches/tags, incomplete prior releases, and test
failures. The existing `update.json` stays unchanged.

If PR creation is blocked after the branch is pushed, use the manual PR link in
the workflow summary. Preparation will not overwrite an existing branch; review
or delete the branch before retrying.

## Build and publish

After merging, create and push the matching tag (e.g. `v0.5.3`). Run the existing
**Build LHDC4Lineage** workflow on that tag with **release_signing** enabled.
Publish the GitHub release with its matching Magisk ZIP, signed APK and
SHA256SUMS as usual. Attach the binaries before publishing, and leave the
release marked as the latest stable release.

The **Publish Magisk Update** workflow then reconciles `update.json` on main
with GitHub's latest stable published release. It reads metadata from the
actual tag (which must be an ancestor of main), verifies the expected ZIP
filename, uploaded state, nonzero size and download URL through GitHub's asset
metadata, and rejects downgrades or reused version codes. It does not download
the binary or change release assets. The usual build verification and
maintainer review of the uploaded artifacts remain necessary.

If the release was published before the ZIP was attached, the workflow fails
without changing the feed. After attaching the ZIP, run **Publish Magisk
Update → Run workflow** on main to reconcile it. The same manual run can recover
from a concurrent push to main or other transient failure. Re-running it after
a successful update is a no-op. A draft, prerelease or older release will not
replace the latest stable update feed.

The feed continues pointing to the last verified published ZIP during
preparation and building, so Magisk users are not offered an unavailable update.
