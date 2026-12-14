# LHDC Control v4.3 source

The app sources began as the verified v4.3 baseline and now include development refinements. For ongoing development, build directly from this tree using `bash tools/build-control-app.sh` from the repository root. The original root-level `build-lhdc-control-v43.sh` is retained as an archival, self-contained reproduction of v4.3, not the active build path.

The new builder uses the existing local signing key and never installs the APK. The Xposed stubs are used only during compilation and are not packaged. The historical builder is not used for development. Run `tests/test-control-telemetry.sh` to exercise the telemetry parser on a desktop JDK without an Android SDK.
