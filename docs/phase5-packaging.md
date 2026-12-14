# Build and distribution

GitHub Actions builds the two installable components using the existing source builders. Development/main pushes affecting code trigger a build. Manual runs are available once the workflow is on the default branch. Nothing publishes a release automatically.

Ordinary CI runs create an ephemeral test-signed APK. It is not suitable for release or for upgrading an APK signed with another certificate.

## Persistent APK signing

Create and back up a dedicated release keystore locally, or reuse the existing private signing key if it is appropriate for public distribution and has not been shared. Keep the same certificate for future upgrades. Never commit the key or passwords or paste them into chat.

Set these repository Actions secrets in Settings > Secrets and variables > Actions:

- LHDC_KEYSTORE_B64: base64 of the keystore file, e.g. `base64 -w0 /path/to/release.jks`
- LHDC_STORE_PASSWORD: keystore password
- LHDC_KEY_PASSWORD: key password

If the alias differs from lhdctest, set the repository Actions variable LHDC_SIGNING_ALIAS. Use strong passwords for a new key. Keep an offline backup. If adopting a different release certificate, existing test APKs cannot be upgraded in place; migration and LSPosed scope restoration must be handled before the first public release.

Run the workflow manually on the trusted release commit or tag with release_signing enabled. It fails if the key or required secrets are missing. The runner deletes the decoded keystore after signing. Download the Actions artifact and extract the two independent installable files and SHA256SUMS. Upload the versioned LHDC4Lineage-Magisk-v0.5.0.zip and LHDC-Control-v0.5.0.apk separately to the GitHub release, optionally with SHA256SUMS. Do not upload the CI-test APK or the enclosing Actions artifact ZIP as the Magisk module.

The workflow does not create tags or releases. Confirm component version metadata before creating the release tag.

## Installation

Both assets are required. Install the Magisk ZIP from Magisk, install the APK, enable LHDC Control in LSPosed for com.android.bluetooth only, and reboot. Requires an updated official ARM64 LineageOS 24 build with software A2DP routing, Magisk and compatible LSPosed. The separate audio-policy module is unnecessary on the tested G84. If the Bluetooth library fails compatibility checks, do not force the patch. Disable the Magisk module and reboot for recovery. See the module README and Phase 3 findings.

CI runs the telemetry and PCM capability unit tests and simulated early mount/zygote tests. The full native fixture tests need local stock Bluetooth libraries and are not part of this workflow. On-device testing remains a separate requirement.

## Local development builds

From the repository root, run `tools/build-native-module.sh "$PWD/LHDC4Lineage-Magisk-v0.5.0.zip"` (Go and zip required) and `bash tools/build-control-app.sh "$PWD/LHDC-Control-local.apk"` (JDK, Android SDK platform 34 or newer, build tools and a local signing key required). The local APK defaults to the development signing key; use the production-signed Actions artifact for public distribution. See the builder for environment overrides. Reboot after every APK update to reload the LSPosed hook.
