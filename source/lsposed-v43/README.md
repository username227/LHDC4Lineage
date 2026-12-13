# LHDC Control v4.3 source

The Java sources, manifest, assets and compile-only Xposed API stubs are the verified v4.3 baseline. For ongoing development, build directly from this tree using `bash tools/build-control-app.sh` from the repository root. The original root-level `build-lhdc-control-v43.sh` is retained as an archival, self-contained reproduction of v4.3, not the active build path.

The new builder uses the existing local signing key and never installs the APK. The Xposed stubs are used only during compilation and are not packaged. No runtime source changes are introduced by this build refactor.
