# PDFium dependency validation

Status: **phase 1 remains open**. Dependency resolution, Windows x64 loading,
and Windows x64 and Android release builds have been verified on the host below;
the outstanding platform, security, licensing, and reproducibility checks remain
release gates. This is not an adapter or an import feature.

## Selection and host

`pdfium_flutter` is pinned to 0.4.4; `pubspec.lock` records the resolved
`pdfium_dart` 0.4.4 and all Dart transitive versions and package hashes. The
minimum SDK is Dart 3.14 and Flutter 3.50. Validation used Flutter 3.50.3,
Dart 3.14.3, Windows 11 x64, Visual Studio Community 2026 18.12.0 and Windows
SDK 10.0.28000.0. Flutter reported native assets and SwiftPM enabled, Android SDK
36.0.0 and available network resources. Resolution succeeded. The native hook
requires a C compiler even when process coordination is disabled.

## Validation performed

On the recorded host, `flutter pub get`, `flutter analyze`, the PDFium native
loading smoke test, and the full `flutter test` suite passed. The full suite
reported 183 passing tests. `flutter build windows` and a standalone
`flutter build apk` succeeded. These were not clean-host builds and the Android
APK was not tested on a device.

`dart format .` failed while traversing a path in the existing local
`third_party/pdf_engines` checkout. Formatting the new smoke test directly
with `dart format test/parser/pdfium_dependency_smoke_test.dart` succeeded.
All Flutter and Dart commands were run with the elevated permissions required
by repository policy.

## Target matrix

Architectures listed here are package claims, not application release support.
All builds and loading checks must be repeated on clean target hosts.

| Target | Package architectures | Project minimum | Evidence and remaining work |
| --- | --- | --- | --- |
| Windows | x64, ARM64 | Flutter/Windows toolchain default; OS minimum unverified | x64 release built and test process loaded/initialized PDFium on this host; clean build, packaged-app load and ARM64 unverified. |
| Android | ARMv7, ARM64, x86, x64 | 24 (`flutter.minSdkVersion` in the tested SDK) | Release APK built on this host; clean build and device loading unverified. The default APK contains ARMv7, ARM64 and x64 libraries, not x86. |
| iOS | ARM64, simulator | 15.0 | CocoaPods and SwiftPM packaging declared by plugin; builds, simulator slices and loading unverified. |
| macOS | x64, ARM64 | 12.0 | CocoaPods and SwiftPM packaging declared by plugin; builds and loading unverified. |
| Linux | x86, x64, ARM, ARM64 | distribution and ABI minimum unverified | Builds and loading unverified. |

Windows x64 `pdfium.dll` measured 7,586,816 bytes, SHA-256
`4b0dec92555d69437bef0df37be630181ab3e83a6823ca264ede355a4f2ef994`;
the accompanying gate DLL measured 105,984 bytes. These are local build
outputs, not proofs for other architectures or clean builds. Binary sizes and
extracted-library hashes remain unverified elsewhere. The Android APK's
uncompressed PDFium libraries measure 4,324,288 bytes (ARMv7), 6,598,376
bytes (ARM64) and 6,886,848 bytes (x64). The APK is 70.1 MB as reported by
Flutter. The initial Android build failed with AGP 9.1.0; updating it to 9.1.1
met the installed Flutter minimum. Flutter warns that Gradle, AGP and Kotlin
will need further upgrades. A concurrent test run caused a generated-plugin
registrant collision; the standalone retry passed.

## Native artifacts and integrity

The `pdfium_dart` 0.4.4 hook downloads `chromium/8125` archives from
`https://github.com/bblanchon/pdfium-binaries/releases/download/chromium%2F8125/`
and checks each downloaded archive against the SHA-256 values in its
`lib/src/pdfium_archive_integrity.dart`. The pinned package's archive digests
are below; they are upstream expectations, not independent verification of
every archive or of a reused hook cache.

| Archive suffix (`pdfium-<suffix>.tgz`) | SHA-256 |
| --- | --- |
| android-arm | ac4ac5319ded88ba5d885747a6b2641e7f712c9797de0770465104abe4dbf7da |
| android-arm64 | 0495e57163429937caaee1bdd9b07924a7098dbd51d1b97645d124e349f097b4 |
| android-x64 | bd68707f29f2316c20f9d5c793b8731796a4a65408ac4d3c30bc606390354e41 |
| android-x86 | 9d4f7edf5b46e1ab155d9da3e56520f2554900997c74e21951f524ea7928c622 |
| linux-arm | 4f86498cf83aa62c4892b30d7041e16de2f1ac6099cd117982561222b54618ff |
| linux-arm64 | 8b8818f2ec57d1b213d952ca6d7f0ffeca9d0110487d0e20ad83ba918bc92efa |
| linux-x64 | e1c3ce6e270cb5e0c20816b379ad9f2c1309972697c505f508de92bf5e7d6659 |
| linux-x86 | 890ccf6a0eef4440c4b6bb213bca6e11d593111deb77875dd6153ac72ff3a11a |
| win-arm64 | d394ba61991fb53f4d87f70988035f337d9e73f2bd2c3c1b966df8c43fcabb05 |
| win-x64 | 9a964261760cff52570aabf038ab346d3a5034dd8b30d0d5fe8861235d356b8b |
| win-x86 | 5aa1eb3e7de0589534245a181cb51def90d1dc76e987aea4be524a8cb3db1069 |

Flutter Apple targets use the plugin's XCFramework from
`https://github.com/espresso3389/pdfium-xcframework/releases/tag/v158.0.8125.0-20261029-150241`.
Its CocoaPods specification and SwiftPM manifest pin ZIP SHA-256
`4e83df9e096b98963070a91e1c8fe7252d5c3a80d505e8acfda3f18ac904230d`.
The hook also lists macOS standalone archives, but the Flutter plugin's link
hook is intended to suppress that duplicate library. Actual Apple linkage has
not been checked. Native transitive dependency versions, licenses and actual
build flags are not established for any target.

## Active content and release gates

The generated bindings expose form and XFA APIs; their presence does not prove
the downloaded binaries' V8 or XFA configuration. JavaScript, actions, forms,
external-resource behavior and the precise build flags remain unverified on
every target. No production adapter or active-content policy has been wired.
The adapter must avoid form initialization, XFA loading, JavaScript/action
execution and external callbacks unless separately reviewed and tested. This
intent alone is not proof of safety; verify the actual binaries and entry points
before enabling import.

The Dart packages declare MIT licenses. PDFium and bundled third-party native
components require a complete per-artifact license and notices inventory before
distribution; do not treat the package license as a substitute. On upgrades,
review upstream security advisories, update the pinned versions and lockfile,
compare binary origins, hashes, flags and notices, then rerun all target tests.
For a vulnerability, assess exposure, block affected releases and update or
replace the binary before shipping. Assign ownership as part of release process.

The hook skips downloading when its extracted output already exists; this is
not a fresh integrity check. CocoaPods similarly trusts its cached framework
and hash marker. CI caching is not yet configured or validated. Key any caches
by SDK, package lock, platform, architecture and artifact digest; treat them as
untrusted until checked, and test clean builds. A reproducible offline workflow
must archive the exact SDK, Dart packages, native archives, platform toolchains,
Apple dependencies and license notices, verify their hashes, and prove builds
with network disabled. That workflow and Apple package-manager caches are not
yet implemented or verified.
