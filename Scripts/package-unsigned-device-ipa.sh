#!/usr/bin/env bash
# iPhoneOS ARM64 IPA, not Simulator. No certificates, provisioning, or secrets.
set -euo pipefail
APP="$1"
OUT="$2"
IPA="$OUT/VeilLinkNYC-unsigned-ios15-arm64.ipa"
if [[ ! -d "$APP" || "$(basename "$APP")" != "VeilLinkNYC.app" ]]; then
  echo "Invalid iPhoneOS app path" >&2; exit 2
fi
if [[ "$APP" != *"Release-iphoneos/VeilLinkNYC.app" || ! -f "$APP/VeilLinkNYC" ]]; then
  echo "Refusing to turn a Simulator app into an IPA" >&2; exit 2
fi
ARCHS="$(xcrun lipo -archs "$APP/VeilLinkNYC")"
if [[ " $ARCHS " != *" arm64 "* || " $ARCHS " == *" x86_64 "* ]]; then
  echo "Expected ARM64 iPhone device binary, got $ARCHS" >&2; exit 2
fi
if /usr/bin/codesign --verify --deep --strict "$APP" >/dev/null 2>&1; then
  echo "Unexpected signed binary; unsigned-only build" >&2; exit 2
fi
if [[ -e "$APP/embedded.mobileprovision" ]]; then
  echo "Unexpected provisioning profile in unsigned app" >&2; exit 2
fi
mkdir -p "$OUT"
TMP="$(mktemp -d -t veillink-nyc-ipa)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/Payload"
ditto "$APP" "$TMP/Payload/VeilLinkNYC.app"
rm -f "$IPA"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$TMP/Payload" "$IPA"
[[ -s "$IPA" ]] || { echo "IPA not created" >&2; exit 2; }
echo "UNSIGNED_IPA=$IPA"
echo "DEVICE_ARCHITECTURE=$ARCHS"
shasum -a 256 "$IPA"
