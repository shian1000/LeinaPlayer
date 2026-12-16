#!/usr/bin/env bash
# Builds the release APK numbered by tool/build_info.sh (shown in Informacje i pomoc) and leaves
# that numbering next to it in app-release.version, for check_build_fresh.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ ! -f android/key.properties && -z "${ALLOW_DEBUG_KEY:-}" ]]; then
  echo "android/key.properties missing: the APK would be signed with the debug key and could not" >&2
  echo "update one installed from a release (docs/agent-notes/signing.md). ALLOW_DEBUG_KEY=1 to build anyway." >&2
  exit 1
fi

# Build-time settings that point at the owner's own services (tool/release.env.example);
# without the file the features that need them stay off.
defines=()
if [[ -f tool/release.env ]]; then
  while IFS='=' read -r key value; do
    [[ "$key" =~ ^(UPDATE_REPO|GOOGLE_WEB_CLIENT_ID)$ ]] && defines+=("--dart-define=$key=$value")
  done < <(grep -E '^[A-Z_]+=' tool/release.env)
fi

# --split-per-abi (tool/prepare_release.sh): one APK per CPU instead of the universal one.
# BUILD_TIME tells each build's kept name matches (SongCatalog.findByName) from another's,
# even of one commit with other uncommitted changes.
read -r number commit < <(tool/build_info.sh)
flutter build apk --release \
  --build-number="$number" \
  --dart-define=GIT_COMMIT="$commit" \
  --dart-define=BUILD_NUMBER="$number" \
  --dart-define=BUILD_TIME="$(date +%s)" \
  ${defines[@]+"${defines[@]}"} \
  "$@"
[[ " $* " == *" --split-per-abi "* ]] || echo "$number $commit" > build/app/outputs/flutter-apk/app-release.version
