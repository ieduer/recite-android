#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
REPO="ieduer/recite-android"
R2_BUCKET="blog-images"
R2_PREFIX="apps/recite-android"
VERSION="${1:-}"
VERSION_CODE="${2:-}"
# build:   test, lint, sign and stage the candidate; nothing leaves this machine.
# publish: publish the exact candidate staged by an earlier `build` (same bytes,
#          same source commit) after it has passed device acceptance.
# all:     build, then publish in one run.
STAGE="${3:-all}"

RELEASE_NOTES_JSON='[
  "新增「用論壇帳號登入」：會開啟瀏覽器完成登入，以前的學習記錄可在那裡接回",
  "原有的帳號密碼登入保留，供已有帳號的同學使用",
  "繼續在安裝前核對套件名、版本、大小、SHA-256 與目前 App 簽章"
]'

[[ "$VERSION" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || {
  print -u2 "Usage: scripts/release-android.zsh <x.y.z> <positive-version-code> [build|publish|all]"
  exit 2
}
[[ "$VERSION_CODE" =~ '^[1-9][0-9]*$' ]] || {
  print -u2 "versionCode must be a positive integer"
  exit 2
}
[[ "$STAGE" == (build|publish|all) ]] || {
  print -u2 "stage must be build, publish or all"
  exit 2
}

cd "$ROOT"
[[ -z "$(git status --porcelain)" ]] || {
  print -u2 "Release requires a clean Git tree"
  exit 2
}

: ${RECITE_ANDROID_KEYSTORE_PATH:=${BDFZ_ANDROID_KEYSTORE_PATH:-}}
: ${RECITE_ANDROID_KEYSTORE_PASSWORD:=${BDFZ_ANDROID_KEYSTORE_PASSWORD:-}}
: ${RECITE_ANDROID_KEY_ALIAS:=${BDFZ_ANDROID_KEY_ALIAS:-}}
: ${RECITE_ANDROID_KEY_PASSWORD:=${BDFZ_ANDROID_KEY_PASSWORD:-}}
export RECITE_ANDROID_KEYSTORE_PATH RECITE_ANDROID_KEYSTORE_PASSWORD RECITE_ANDROID_KEY_ALIAS RECITE_ANDROID_KEY_PASSWORD

if [[ "$STAGE" != publish ]]; then
  for name in RECITE_ANDROID_KEYSTORE_PATH RECITE_ANDROID_KEYSTORE_PASSWORD RECITE_ANDROID_KEY_ALIAS RECITE_ANDROID_KEY_PASSWORD; do
    [[ -n "${(P)name:-}" ]] || {
      print -u2 "Missing signing variable: $name"
      exit 2
    }
  done
fi

RECITE_GRADLE_USER_HOME="${GRADLE_USER_HOME:-/private/tmp/recite-gradle-home}"
RECITE_ANDROID_USER_HOME="${ANDROID_USER_HOME:-/private/tmp/recite-android-home}"

ACTUAL_VERSION="$(sed -n 's/.*versionName = "\([^"]*\)".*/\1/p' app/build.gradle.kts | head -n 1)"
ACTUAL_CODE="$(sed -n 's/.*versionCode = \([0-9]*\).*/\1/p' app/build.gradle.kts | head -n 1)"
[[ "$VERSION" == "$ACTUAL_VERSION" && "$VERSION_CODE" == "$ACTUAL_CODE" ]] || {
  print -u2 "build.gradle.kts is version $ACTUAL_VERSION ($ACTUAL_CODE), not $VERSION ($VERSION_CODE)"
  exit 2
}

SOURCE_COMMIT="$(git rev-parse HEAD)"
RELEASE_DIR="release/v${VERSION}-${VERSION_CODE}"
STAGED_APK="$RELEASE_DIR/langlang-${VERSION}.apk"
STAGED_AAB="$RELEASE_DIR/langlang-play-${VERSION}.aab"
CANDIDATE_JSON="$RELEASE_DIR/candidate.json"

ANDROID_SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}}"
AAPT="$ANDROID_SDK/build-tools/37.0.0/aapt"
APKSIGNER="$ANDROID_SDK/build-tools/37.0.0/apksigner"
[[ -x "$AAPT" && -x "$APKSIGNER" ]] || {
  print -u2 "Android build-tools 37.0.0 are required"
  exit 2
}
EXPECTED_APP_ID="net.bdfz.recite.direct"

signer_digest() {
  "$APKSIGNER" verify --print-certs "$1" |
    sed -n 's/^.*certificate SHA-256 digest: //p' | head -n 1
}

if [[ "$STAGE" != publish ]]; then
  [[ ! -e "$CANDIDATE_JSON" ]] || {
    print -u2 "A candidate is already staged in $RELEASE_DIR; publish it or remove it first"
    exit 2
  }

  # RECITE_GRADLE_FLAGS may carry extra Gradle switches such as --offline.
  env \
    GRADLE_USER_HOME="$RECITE_GRADLE_USER_HOME" \
    ANDROID_USER_HOME="$RECITE_ANDROID_USER_HOME" \
    ./gradlew ${=RECITE_GRADLE_FLAGS:-} :app:lintDirectRelease :app:testDirectDebugUnitTest \
      :app:assembleDirectRelease :app:assemblePlayRelease :app:bundlePlayRelease

  APK="app/build/outputs/apk/direct/release/app-direct-release.apk"
  PLAY_APK="app/build/outputs/apk/play/release/app-play-release.apk"
  AAB="app/build/outputs/bundle/playRelease/app-play-release.aab"
  [[ -f "$APK" && -f "$PLAY_APK" && -f "$AAB" ]] || {
    print -u2 "Release artifacts are missing"
    exit 2
  }

  DIRECT_APP_ID="$("$AAPT" dump badging "$APK" | sed -n "s/^package: name='\\([^']*\\)'.*/\\1/p")"
  PLAY_APP_ID="$("$AAPT" dump badging "$PLAY_APK" | sed -n "s/^package: name='\\([^']*\\)'.*/\\1/p")"
  [[ "$DIRECT_APP_ID" == "$EXPECTED_APP_ID" && "$PLAY_APP_ID" == "$EXPECTED_APP_ID" ]] || {
    print -u2 "Direct and Play must both use $EXPECTED_APP_ID"
    exit 1
  }
  "$AAPT" dump permissions "$APK" | grep -q 'android.permission.REQUEST_INSTALL_PACKAGES' || {
    print -u2 "Direct APK is missing REQUEST_INSTALL_PACKAGES"
    exit 1
  }
  if "$AAPT" dump permissions "$PLAY_APK" | grep -q 'android.permission.REQUEST_INSTALL_PACKAGES'; then
    print -u2 "Play APK must not request REQUEST_INSTALL_PACKAGES"
    exit 1
  fi

  DIRECT_CERT="$(signer_digest "$APK")"
  PLAY_CERT="$(signer_digest "$PLAY_APK")"
  [[ -n "$DIRECT_CERT" && "$DIRECT_CERT" == "$PLAY_CERT" ]] || {
    print -u2 "Direct and Play signer certificates differ"
    exit 1
  }

  mkdir -p "$RELEASE_DIR"
  cp "$APK" "$STAGED_APK"
  cp "$AAB" "$STAGED_AAB"
  jq -n \
    --arg appId "$EXPECTED_APP_ID" \
    --arg version "$VERSION" \
    --argjson versionCode "$VERSION_CODE" \
    --arg sourceCommit "$SOURCE_COMMIT" \
    --arg apkSha256 "$(sha256sum "$STAGED_APK" | awk '{print $1}')" \
    --argjson apkSize "$(stat -f '%z' "$STAGED_APK")" \
    --arg aabSha256 "$(sha256sum "$STAGED_AAB" | awk '{print $1}')" \
    --argjson aabSize "$(stat -f '%z' "$STAGED_AAB")" \
    --arg signerSha256 "$DIRECT_CERT" \
    --arg builtAt "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{
      schema: "recite-android-candidate-v1",
      appId: $appId,
      version: $version,
      versionCode: $versionCode,
      sourceCommit: $sourceCommit,
      apk: {sha256: $apkSha256, size: $apkSize},
      playBundle: {sha256: $aabSha256, size: $aabSize},
      signerSha256: $signerSha256,
      builtAt: $builtAt
    }' > "$CANDIDATE_JSON"
fi

# From here on only the staged candidate is used. `publish` never rebuilds:
# the bytes that passed device acceptance are the bytes that are published.
[[ -f "$STAGED_APK" && -f "$STAGED_AAB" && -f "$CANDIDATE_JSON" ]] || {
  print -u2 "No staged candidate in $RELEASE_DIR; run the build stage first"
  exit 2
}
APK_SHA="$(sha256sum "$STAGED_APK" | awk '{print $1}')"
APK_SIZE="$(stat -f '%z' "$STAGED_APK")"
jq -e \
  --arg appId "$EXPECTED_APP_ID" \
  --arg version "$VERSION" \
  --argjson versionCode "$VERSION_CODE" \
  --arg sourceCommit "$SOURCE_COMMIT" \
  --arg apkSha256 "$APK_SHA" \
  --argjson apkSize "$APK_SIZE" \
  --arg aabSha256 "$(sha256sum "$STAGED_AAB" | awk '{print $1}')" \
  --arg signerSha256 "$(signer_digest "$STAGED_APK")" \
  '.schema == "recite-android-candidate-v1" and .appId == $appId and
    .version == $version and .versionCode == $versionCode and
    .sourceCommit == $sourceCommit and .apk.sha256 == $apkSha256 and
    .apk.size == $apkSize and .playBundle.sha256 == $aabSha256 and
    .signerSha256 == $signerSha256' "$CANDIDATE_JSON" >/dev/null || {
  print -u2 "Staged candidate does not match candidate.json or the current source commit"
  exit 1
}
STAGED_BADGING="$("$AAPT" dump badging "$STAGED_APK" | head -n 1)"
[[ "$STAGED_BADGING" == *"name='$EXPECTED_APP_ID'"* &&
   "$STAGED_BADGING" == *"versionCode='$VERSION_CODE'"* &&
   "$STAGED_BADGING" == *"versionName='$VERSION'"* ]] || {
  print -u2 "Staged APK is not $EXPECTED_APP_ID $VERSION ($VERSION_CODE)"
  exit 1
}

if [[ "$STAGE" == build ]]; then
  print "Staged candidate v${VERSION} (${VERSION_CODE}) from ${SOURCE_COMMIT}"
  print "APK: $STAGED_APK"
  print "SHA-256: $APK_SHA"
  print "Size: $APK_SIZE"
  print "Signer certificate SHA-256: $(jq -r .signerSha256 "$CANDIDATE_JSON")"
  print "Nothing was uploaded. After device acceptance run the publish stage."
  exit 0
fi

SHA12="${APK_SHA[1,12]}"
PUBLISHED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

APK_KEY="$R2_PREFIX/releases/v${VERSION}/${SHA12}/langlang-${VERSION}.apk"
RELEASE_KEY="$R2_PREFIX/releases/v${VERSION}/${SHA12}/release.json"
DOWNLOAD_URL="https://img.bdfz.net/${APK_KEY}"
LATEST_APK_KEY="$R2_PREFIX/latest.apk"
LATEST_APK_URL="https://img.bdfz.net/${LATEST_APK_KEY}"

jq -n \
  --arg schema "bdfz-android-update-v1" \
  --arg appId "$EXPECTED_APP_ID" \
  --arg version "$VERSION" \
  --argjson versionCode "$VERSION_CODE" \
  --argjson minAndroidApi 23 \
  --arg apkUrl "$DOWNLOAD_URL" \
  --arg sha256 "$APK_SHA" \
  --argjson size "$APK_SIZE" \
  --arg publishedAt "$PUBLISHED_AT" \
  --argjson mandatory false \
  --argjson notes "$RELEASE_NOTES_JSON" \
  '{
    schema: $schema,
    appId: $appId,
    version: $version,
    versionCode: $versionCode,
    minAndroidApi: $minAndroidApi,
    apkUrl: $apkUrl,
    sha256: $sha256,
    size: $size,
    publishedAt: $publishedAt,
    releaseNotes: $notes,
    mandatory: $mandatory,
    minimumSupportedVersionCode: 1,
    downloadUrl: $apkUrl,
    notes: $notes
  }' > "$RELEASE_DIR/latest.json"
cp "$RELEASE_DIR/latest.json" "$RELEASE_DIR/release.json"

if wrangler r2 object get "${R2_BUCKET}/${APK_KEY}" --pipe --remote >/dev/null 2>&1; then
  print -u2 "Immutable APK key already exists: $APK_KEY"
  exit 1
fi
if wrangler r2 object get "${R2_BUCKET}/${RELEASE_KEY}" --pipe --remote >/dev/null 2>&1; then
  print -u2 "Immutable release key already exists: $RELEASE_KEY"
  exit 1
fi

wrangler r2 object put "${R2_BUCKET}/${APK_KEY}" \
  --file "$STAGED_APK" \
  --content-type application/vnd.android.package-archive \
  --remote
wrangler r2 object put "${R2_BUCKET}/${RELEASE_KEY}" \
  --file "$RELEASE_DIR/release.json" \
  --content-type application/json \
  --remote

PUBLIC_SHA="$(curl -sS "$DOWNLOAD_URL" | sha256sum | awk '{print $1}')"
[[ "$PUBLIC_SHA" == "$APK_SHA" ]] || {
  print -u2 "Public R2 hash mismatch: expected $APK_SHA, got $PUBLIC_SHA"
  exit 1
}

gh release create "v${VERSION}" "$STAGED_APK" "$STAGED_AAB" "$RELEASE_DIR/release.json" \
  --repo "$REPO" \
  --title "琅琅 Android ${VERSION}" \
  --notes "Native Android release ${VERSION} (${VERSION_CODE}). APK SHA-256: ${APK_SHA}"

# Publish the fixed Portal download alias from the exact staged signed APK.
# The manifest continues to reference the immutable DOWNLOAD_URL.
wrangler r2 object put "${R2_BUCKET}/${LATEST_APK_KEY}" \
  --file "$STAGED_APK" \
  --content-type application/vnd.android.package-archive \
  --content-disposition 'attachment; filename="langlang-latest.apk"' \
  --cache-control 'no-cache, max-age=60' \
  --remote --force

LATEST_READBACK="$(mktemp "${TMPDIR:-/private/tmp}/recite-latest-apk.XXXXXX")"
cleanup_latest_readback() {
  rm -f "$LATEST_READBACK"
}
trap cleanup_latest_readback EXIT HUP INT TERM

# Verify the unqualified public alias. A cache-busted URL is not sufficient
# because the canonical Portal links to this exact bare URL.
curl -fsSL \
  -H 'Cache-Control: no-cache' \
  "$LATEST_APK_URL" \
  -o "$LATEST_READBACK"
LATEST_PUBLIC_SHA="$(sha256sum "$LATEST_READBACK" | awk '{print $1}')"
LATEST_PUBLIC_SIZE="$(stat -f '%z' "$LATEST_READBACK")"
[[ "$LATEST_PUBLIC_SHA" == "$APK_SHA" && "$LATEST_PUBLIC_SIZE" == "$APK_SIZE" ]] || {
  print -u2 "Public latest.apk mismatch: expected ${APK_SIZE}/${APK_SHA}, got ${LATEST_PUBLIC_SIZE}/${LATEST_PUBLIC_SHA}"
  exit 1
}
cmp -s "$STAGED_APK" "$LATEST_READBACK" || {
  print -u2 "Public latest.apk is not byte-identical to the staged signed APK"
  exit 1
}
cleanup_latest_readback
trap - EXIT HUP INT TERM

# latest.json is mutable release metadata and moves last, after the fixed
# Portal alias has been read back byte-for-byte.
wrangler r2 object put "${R2_BUCKET}/${R2_PREFIX}/latest.json" \
  --file "$RELEASE_DIR/latest.json" \
  --content-type application/json \
  --remote

curl -sS "https://img.bdfz.net/${R2_PREFIX}/latest.json" | jq -e \
  --arg schema "bdfz-android-update-v1" \
  --arg appId "$EXPECTED_APP_ID" \
  --arg version "$VERSION" \
  --arg sha256 "$APK_SHA" \
  --argjson size "$APK_SIZE" \
  '.schema == $schema and .appId == $appId and .version == $version and
    .sha256 == $sha256 and .size == $size and .apkUrl == .downloadUrl and
    .releaseNotes == .notes' >/dev/null

print "Released v${VERSION} (${VERSION_CODE})"
print "APK: $DOWNLOAD_URL"
print "Fixed latest APK: $LATEST_APK_URL"
print "SHA-256: $APK_SHA"
