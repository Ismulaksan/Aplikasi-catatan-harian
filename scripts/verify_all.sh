#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

export CLANG_MODULE_CACHE_PATH=/tmp/dn-mc26
export TMPDIR=/tmp/dn-tmp
mkdir -p /tmp/dn-mc26 /tmp/dn-tmp /tmp/dn-mod26

echo "=== [1/6] DayNoteCore Swift Package Unit & AI Evaluation Tests ==="
(
  cd ios/Packages/DayNoteCore
  swift test --disable-sandbox --enable-swift-testing \
    -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
)

echo "=== [2/6] Building DayNoteCore SwiftModule for SDK Typecheck ==="
swiftc -emit-module -parse-as-library -disable-sandbox \
  -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  -target arm64-apple-macos26.0 \
  -swift-version 6 \
  -module-name DayNoteCore \
  -emit-module-path /tmp/dn-mod26/DayNoteCore.swiftmodule \
  $(find ios/Packages/DayNoteCore/Sources/DayNoteCore -name "*.swift" | sort)

echo "=== [3/6] Typechecking Native iOS App (DayNoteAI — 34 Swift files) ==="
swiftc -typecheck -disable-sandbox \
  -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  -target arm64-apple-macos26.0 \
  -swift-version 5 \
  -I /tmp/dn-mod26 \
  -load-plugin-executable "$ROOT_DIR/ios/Tools/verify/macro_shim.py#SwiftDataMacros" \
  -load-plugin-executable "$ROOT_DIR/ios/Tools/verify/macro_shim.py#FoundationMacros" \
  $(find ios/DayNoteAI -name "*.swift" | sort)

echo "=== [4/6] Typechecking WidgetKit Extension (DayNoteWidgets) ==="
swiftc -typecheck -disable-sandbox \
  -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  -target arm64-apple-macos26.0 \
  -swift-version 5 \
  -I /tmp/dn-mod26 \
  -load-plugin-executable "$ROOT_DIR/ios/Tools/verify/macro_shim.py#SwiftDataMacros" \
  -load-plugin-executable "$ROOT_DIR/ios/Tools/verify/macro_shim.py#FoundationMacros" \
  ios/DayNoteWidgets/DayNoteWidgetsBundle.swift \
  $(find ios/DayNoteAI/Data/Models ios/DayNoteAI/Intents -name "*.swift" | sort) \
  ios/DayNoteAI/Data/Repositories/DayNoteStore.swift \
  ios/DayNoteAI/Data/Repositories/DocumentProcessor.swift \
  ios/DayNoteAI/Integrations/NotificationService.swift

echo "=== [5/6] Validating Xcode Project, Plists, Entitlements & Privacy Manifest ==="
python3 scripts/generate_xcodeproj.py
plutil -lint \
  ios/DayNoteAI/App/Info.plist \
  ios/DayNoteAI/App/DayNoteAI.entitlements \
  ios/DayNoteAI/App/PrivacyInfo.xcprivacy \
  ios/DayNoteWidgets/Info.plist \
  ios/DayNoteWidgets/DayNoteWidgets.entitlements \
  ios/DayNoteAI.xcodeproj/project.pbxproj

echo "=== [6/6] Running Backend Security, Isolation, Autonomy & RAG Tests ==="
python3 -m py_compile \
  backend/app/config.py \
  backend/app/security.py \
  backend/app/supabase_auth.py \
  backend/app/database.py \
  backend/app/ai/providers.py \
  backend/app/ai/orchestrator.py \
  backend/app/services.py \
  backend/app/main.py \
  backend/run_local_server.py
python3 -m unittest discover -s backend/tests -v

echo ""
echo "✅ ALL VERIFICATION CHECKS PASSED."
