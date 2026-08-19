# 琅琅 Android operations

Last verified: 2026-08-16 PDT  
Owner: suen  
Lifecycle: active  
Data class: student_owned

## Authority and resources

- Git authority: private `ieduer/recite-android`.
- Canonical checkout: `/Users/ylsuen/CF/recite-android`.
- Isolated 2026 release worktree:
  `/Users/ylsuen/CF/recite-android-release-20260816`.
- Packaged source of truth: `app/src/main/assets/corpus.json`.
- Public update manifest:
  `https://img.bdfz.net/apps/recite-android/latest.json`.
- Public fixed APK alias:
  `https://img.bdfz.net/apps/recite-android/latest.apk`.
- Immutable artifacts:
  `blog-images/apps/recite-android/releases/v<VERSION>/<SHA12>/`.
- Central identity/progress: User Center `siteKey=recite`.
- Online API: `https://recite.bdfz.net`; App rankings use `recite-rankings`.

Current public authority remains v0.1.3 / code 4. Its immutable and bare-alias APK
is 2,529,258 bytes, SHA-256
`94d4ac0c02c52e9a8a9d19a587213dfadf0df56c2cf019af542ef42de9f46e23`.
The manifest points to
`apps/recite-android/releases/v0.1.3/94d4ac0c02c5/langlang-0.1.3.apk`.

## 2026 Beijing candidate

- Candidate: 0.1.4 / code 5.
- Corpus SHA-256:
  `9d87dfe8592ad091ce0766578ede70ec77445e26c7eda6c51a7d86c205f82782`.
- Direct APK: 2,529,605 bytes, SHA-256
  `f9be4b8c7ba7d6d65c5d1a6a85e875169aa68cee4a00a17e700fdd237fddd972`.
- Play APK: 2,513,200 bytes, SHA-256
  `4abe577c54b28c59b93e5c48ffebc9836698cc6ee60041bd5e52dc9035b30479`.
- Play AAB: 5,070,833 bytes, SHA-256
  `a9e4639a96ea35257f4f29560a291b7eed22297ed3f0ce7bdfb90286a4778552`.
- Both APKs use package `net.bdfz.recite.direct`, version code 5 and the existing
  certificate SHA-256
  `508429787cb0605f73c9fe423324fd14bc60873802f8d5e167d591bfc352fe0d`.
- Only Direct requests `REQUEST_INSTALL_PACKAGES`; Play does not.
- Detailed content evidence: [BEIJING_2026_CONTENT.md](BEIJING_2026_CONTENT.md).

No-new-capability receipt: this release changes only packaged static corpus,
native presentation and release metadata. It adds no Cloudflare capability,
binding, schema, route, account, progress, ranking or update-protocol contract.

## Build and verification

Use JDK 17, AGP 9.2.1, Gradle 9.6.1 and API 37:

```bash
node scripts/validate-beijing-2026.mjs
env GRADLE_USER_HOME=/private/tmp/recite-gradle-home \
  ANDROID_USER_HOME=/private/tmp/recite-android-home \
  ./gradlew :app:lintDirectRelease :app:testDirectDebugUnitTest \
  :app:assembleDirectRelease :app:assemblePlayRelease \
  :app:bundlePlayRelease
```

Before publication, run the selected-phone contract in
[VERIFICATION.md](VERIFICATION.md). The registered hardware serial, exact signed
APK, pre/post package, certificate, first-install identity, Room/session/outbox,
offline/recovery, Back, rotation/multi-window, 200% font, reversible expanded
layout, authenticated sync, scoped fatal/ANR and restored settings must all be
recorded. An emulator or build cannot replace this gate.

## Publish and rollback

Publication is allowed only from a clean pushed commit after the workspace
normal deploy gate and selected-phone acceptance:

```bash
scripts/release-android.zsh 0.1.4 5
```

The script uploads immutable APK/manifest first, creates the GitHub release,
moves and byte-verifies bare `latest.apk`, and moves `latest.json` last.
Do not run it while the physical-device gate is open.

Rollback restores the v0.1.3 immutable APK bytes to bare `latest.apk`, verifies
bare parity, then restores the matching v0.1.3 `latest.json`. Do not overwrite
immutable objects. Device recovery uses a same-signer APK with a higher
`versionCode`; never uninstall or clear owner data.

## Current blocker

At 2026-08-16 no registered phone appeared in `adb devices` or mDNS. The last
known IN2020 endpoint `172.16.193.27:39553` returned connection refused.
Therefore 0.1.4 remains an unpublished draft even though all local signed build
and artifact checks pass.
