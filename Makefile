# qtunnel-ios-web — build / run / TestFlight pipeline
#
# ⚠️  ACCOUNT SEPARATION — read before touching any credential here.
#
#   qtunnel-ios-web : team 25FH23Q3GA — "Hongtao Wang" (Individual)
#   drasif (sibling): team 3C48ZZ4ZCW — "KANJU LTD"
#
#   Both teams live under the same Apple ID, but their App Store Connect API
#   keys are NOT interchangeable. `make asc-check` refuses to upload when the
#   key's account does not own this app's bundle id — that is the guard
#   against pasting drasif's key here by mistake.
#
# ---------------------------------------------------------------------------
#   make help          list every target
#   make project       xcodegen generate  (MUST run after editing project.yml)
#   make ios-list      list available build destinations
#   make ios-sim       build + install + launch on the simulator
#   make ios-device    build + install + launch on the real iPhone Air
#   make ios-test      unit tests (SIM=1 simulator, DEVICE=1 real device)
#   make ios-ipa       archive + export  -> build/ios/export/Qtunnel.ipa
#   make ios-tf        upload that IPA to TestFlight
#   make asc-check     verify the ASC key belongs to THIS app's team
# ---------------------------------------------------------------------------

.PHONY: help project ios-list ios-sim ios-device ios-test ios-ipa ios-tf asc-check clean

# ── Project ──────────────────────────────────────────────────────────────────
PROJECT    := Qtunnel.xcodeproj
SCHEME     := Qtunnel
BUNDLE_ID  := info.karsa.ios.app.qtunnel
APP_NAME   := Qtunnel
INFOPLIST  := exportOptions-appstore.plist

# ── Team (qtunnel only — do NOT use drasif's 3C48ZZ4ZCW) ─────────────────────
DEVELOPMENT_TEAM := 25FH23Q3GA

# ── Devices ──────────────────────────────────────────────────────────────────
# iPhone Air, iOS 26.3, wirelessly paired.
DEVICE_UDID ?= 00008150-0009781A2152401C
# devicectl addresses the device by CoreDevice id, not by UDID.
DEVICE_ID   ?= 3C0B7BE4-2AEF-54E4-B937-9A0C96326420
SIM_NAME    ?= iPhone 17 Pro

# ── Build layout ─────────────────────────────────────────────────────────────
BUILD_DIR  := build/ios
ARCHIVE    := $(BUILD_DIR)/$(APP_NAME).xcarchive
EXPORT_DIR := $(BUILD_DIR)/export
DD_SIM     := build/sim
DD_DEVICE  := build/device

# ── App Store Connect credentials ────────────────────────────────────────────
# qtunnel's OWN key, stored per team so sibling projects can never collide:
#   ~/.asc/Hongtao_Wang/team_key/{key_id, issuer_id, AuthKey_<KEYID>.p8}
#
#   1. appstoreconnect.com → Users and Access → Integrations → App Store Connect API
#      → pick the "Hongtao Wang (Individual)" team → create an App Manager key
#   2. download AuthKey_<KEYID>.p8 (one-time download)
#   3. store it with its key_id / issuer_id in ~/.asc/Hongtao_Wang/team_key/
#   4. altool only reads the .p8 from ~/.private_keys/ — keep a copy there:
#        cp ~/.asc/Hongtao_Wang/team_key/AuthKey_<KEYID>.p8 ~/.private_keys/
#   5. override the folder or the values with Makefile.local (gitignored)
#        ASC_KEY_DIR = /path/to/team_key
#        ASC_API_KEY_ID = XXXXXXXXXX
#        ASC_API_ISSUER = 11111111-2222-3333-4444-555555555555

# Private, machine-local overrides (gitignored) — must come before the `?=`
# defaults so a value set there wins.
-include Makefile.local

# Credentials live in a per-team folder, so sibling projects can never collide:
#   ~/.asc/<Team Name>/team_key/{key_id, issuer_id, AuthKey_<KEYID>.p8}
# altool only reads the .p8 from ~/.private_keys/ — keep a copy there.
ASC_KEY_DIR   ?= $(HOME)/.asc/Hongtao_Wang/team_key
ASC_API_KEY_ID ?= $(shell tr -d '[:space:]' < $(ASC_KEY_DIR)/key_id 2>/dev/null)
ASC_API_ISSUER ?= $(shell tr -d '[:space:]' < $(ASC_KEY_DIR)/issuer_id 2>/dev/null)

# Optional version overrides; ASC rejects duplicate build numbers.
IOS_BUILD   ?=
IOS_VERSION ?=
BUILD_ARGS  := $(if $(IOS_BUILD),CURRENT_PROJECT_VERSION=$(IOS_BUILD),) $(if $(IOS_VERSION),MARKETING_VERSION=$(IOS_VERSION),)

# ── Help ─────────────────────────────────────────────────────────────────────
help:
	@echo "qtunnel-ios-web  (team $(DEVELOPMENT_TEAM) — Hongtao Wang / Individual)"
	@echo
	@echo "  make project      xcodegen generate  (after editing project.yml)"
	@echo "  make ios-list     list build destinations"
	@echo "  make ios-sim      build + install + launch on simulator ($(SIM_NAME))"
	@echo "  make ios-device   build + install + launch on iPhone Air"
	@echo "  make ios-test     unit tests   (SIM=1 | DEVICE=1)"
	@echo "  make ios-ipa      archive + export IPA"
	@echo "  make ios-tf       upload IPA to TestFlight"
	@echo "  make asc-check    verify the ASC key owns $(BUNDLE_ID)"
	@echo "  make clean        remove build artefacts"
	@echo
	@echo "  make ios-ipa IOS_VERSION=0.2.0 IOS_BUILD=2   override version / build"

# ── Project generation ───────────────────────────────────────────────────────
project:
	@command -v xcodegen >/dev/null || { echo "xcodegen not installed (brew install xcodegen)"; exit 1; }
	xcodegen generate

# ── Destinations ─────────────────────────────────────────────────────────────
ios-list: project
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -showdestinations

# ── Simulator ────────────────────────────────────────────────────────────────
ios-sim: project
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
	  -destination 'platform=iOS Simulator,name=$(SIM_NAME)' \
	  -derivedDataPath $(DD_SIM) build
	@UDID=$$(xcrun simctl list devices booted | grep -m1 "$(SIM_NAME)" | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/'); \
	 if [ -z "$$UDID" ]; then \
	   echo "No booted simulator named '$(SIM_NAME)'. Boot one: xcrun simctl boot '$(SIM_NAME)'"; exit 1; \
	 fi; \
	 xcrun simctl install "$$UDID" "$(DD_SIM)/Build/Products/Debug-iphonesimulator/$(APP_NAME).app" && \
	 xcrun simctl launch "$$UDID" $(BUNDLE_ID)

# ── Real device (iPhone Air) ─────────────────────────────────────────────────
ios-device: project
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
	  -destination 'id=$(DEVICE_UDID)' \
	  -derivedDataPath $(DD_DEVICE) build -allowProvisioningUpdates
	xcrun devicectl device install app --device $(DEVICE_ID) \
	  "$(DD_DEVICE)/Build/Products/Debug-iphoneos/$(APP_NAME).app"
	@log=$$(mktemp); \
	 if xcrun devicectl device process launch --device $(DEVICE_ID) $(BUNDLE_ID) > $$log 2>&1; then \
	   tail -2 $$log; echo "→ launched on device"; \
	 elif grep -q 'Locked' $$log; then \
	   echo "⚠️  Device is locked — build + install succeeded."; \
	   echo "   Unlock the iPhone and open $(BUNDLE_ID) by hand."; \
	 else \
	   cat $$log; rm -f $$log; exit 1; \
	 fi; \
	 rm -f $$log

# ── Unit tests ───────────────────────────────────────────────────────────────
#   make ios-test            → simulator
#   make ios-test DEVICE=1   → real iPhone Air
ios-test: project
ifeq ($(DEVICE),1)
	xcodebuild test -project $(PROJECT) -scheme $(SCHEME) \
	  -destination 'id=$(DEVICE_UDID)' -derivedDataPath $(DD_DEVICE) \
	  -allowProvisioningUpdates DEVELOPMENT_TEAM=$(DEVELOPMENT_TEAM)
else
	xcodebuild test -project $(PROJECT) -scheme $(SCHEME) \
	  -destination 'platform=iOS Simulator,name=$(SIM_NAME)' \
	  -derivedDataPath $(DD_SIM)
endif

# ── Archive + export (App Store / TestFlight) ────────────────────────────────
# Signing is automatic: -allowProvisioningUpdates makes Xcode mint the
# "Apple Distribution: Hongtao Wang" certificate on first run.
#
#   make ios-ipa                 → build/ios/export/Qtunnel.ipa
#   make ios-ipa IOS_BUILD=2     → override build number (ASC rejects duplicates!)
#   make ios-ipa IOS_VERSION=0.2.0
ios-ipa: project
	@rm -rf $(BUILD_DIR)
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release \
	  -destination 'generic/platform=iOS' \
	  -archivePath $(ARCHIVE) archive -allowProvisioningUpdates \
	  DEVELOPMENT_TEAM=$(DEVELOPMENT_TEAM) $(BUILD_ARGS)
	rm -rf $(EXPORT_DIR)
	xcodebuild -exportArchive \
	  -archivePath $(ARCHIVE) \
	  -exportOptionsPlist $(INFOPLIST) \
	  -exportPath $(EXPORT_DIR) -allowProvisioningUpdates
	@test -f $(EXPORT_DIR)/$(APP_NAME).ipa || { echo "EXPORT FAILED: no $(APP_NAME).ipa"; exit 1; }
	@ls -lh $(EXPORT_DIR)/$(APP_NAME).ipa
	@echo "→ IPA ready: $(EXPORT_DIR)/$(APP_NAME).ipa"

# ── ASC credential guard ─────────────────────────────────────────────────────
# Proves the key/issuer pair belongs to the account that owns this bundle id.
# Running drasif's key here fails here, before anything is uploaded.
asc-check:
	@test -n "$(ASC_API_KEY_ID)" || { \
	  echo "ASC_API_KEY_ID is not set."; \
	  echo "  → expected it in $(ASC_KEY_DIR)/key_id"; \
	  echo "  → or create Makefile.local (gitignored) with:"; \
	  echo "      ASC_API_KEY_ID = <key id for the Hongtao Wang team>"; \
	  echo "      ASC_API_ISSUER = <issuer uuid>"; \
	  echo "  → or pass them inline: make ios-tf ASC_API_KEY_ID=... ASC_API_ISSUER=..."; \
	  exit 1; }
	@test -n "$(ASC_API_ISSUER)" || { echo "ASC_API_ISSUER is not set (expected $(ASC_KEY_DIR)/issuer_id)"; exit 1; }
	@test -f "$(HOME)/.private_keys/AuthKey_$(ASC_API_KEY_ID).p8" || { \
	  echo "Missing $(HOME)/.private_keys/AuthKey_$(ASC_API_KEY_ID).p8"; \
	  echo "  → altool only reads .p8 from ~/.private_keys/"; \
	  echo "  → cp $(ASC_KEY_DIR)/AuthKey_$(ASC_API_KEY_ID).p8 ~/.private_keys/ && chmod 600 ~/.private_keys/AuthKey_$(ASC_API_KEY_ID).p8"; \
	  exit 1; }
	@out=$$(mktemp); \
	 xcrun altool --list-apps --apiKey $(ASC_API_KEY_ID) --apiIssuer $(ASC_API_ISSUER) --type ios > $$out 2>&1; \
	 if ! grep -q 'Bundle ID: $(BUNDLE_ID)' $$out; then \
	   echo "ASC ACCOUNT MISMATCH — key $(ASC_API_KEY_ID) cannot see $(BUNDLE_ID)."; \
	   echo "Either this app has no App Store Connect record yet, or you are using another team's key."; \
	   echo "(drasif's key belongs to KANJU LTD / 3C48ZZ4ZCW and must NOT be used here.)"; \
	   echo "--- apps visible to this key ---"; cat $$out; rm -f $$out; exit 1; \
	 fi; \
	 rm -f $$out; \
	 echo "✓ ASC key $(ASC_API_KEY_ID) owns $(BUNDLE_ID)"

# ── TestFlight upload ────────────────────────────────────────────────────────
# Processing takes ~10-30 min, then the build appears in TestFlight.
# ASC rejects re-uploads of an approved train/version:
#   ITMS-90186 "Invalid Pre-Release Train" + ITMS-90062 "must contain a
#   higher version"  → bump IOS_VERSION
# Duplicate build numbers within one train are rejected → bump IOS_BUILD.
ios-tf: asc-check
	@test -f $(EXPORT_DIR)/$(APP_NAME).ipa || { echo "No IPA at $(EXPORT_DIR)/$(APP_NAME).ipa — run 'make ios-ipa' first."; exit 1; }
	xcrun altool --upload-app \
	  -f $(EXPORT_DIR)/$(APP_NAME).ipa \
	  --apiKey $(ASC_API_KEY_ID) --apiIssuer $(ASC_API_ISSUER) --type ios
	@echo "→ Uploaded. Track processing: appstoreconnect.apple.com → My Apps → TestFlight"
# ── Release tail (after EVERY upload, before a release task may end) ─────────
# 1. Poll GET /v1/builds?filter[app]=<app-id> until processingState=VALID.
# 2. Add the build to the internal beta group "friend"
#    (group id 1c3139b1-8cd5-4b34-b14c-49bdd0123d3c) — iOS beta groups do NOT
#    pick up builds automatically:
#    POST /v1/betaGroups/1c3139b1-8cd5-4b34-b14c-49bdd0123d3c/relationships/builds
# 3. Verify all three by API: VALID + usesNonExemptEncryption=false + the build
#    is in the group. The wait → group-add → verify protocol is owned by the
#    `fastlane-upload` skill.
# Export compliance is baked into App/Info.plist (ITSAppUsesNonExemptEncryption
# = NO), so no MISSING_EXPORT_COMPLIANCE step should ever appear again.

# ── Cleanup ──────────────────────────────────────────────────────────────────
clean:
	rm -rf $(BUILD_DIR) $(DD_SIM) $(DD_DEVICE) build-sim build-real build-device
