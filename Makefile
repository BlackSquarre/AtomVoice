APP_NAME    = AtomVoice
SRC_DIR     = Sources/AtomVoice
VERSION     = 0.12.1
MINIMUM_MACOS = 14.0
BUILD_DIR   = .build/release
RELEASE_BUILD_ROOT = .build/release-artifacts
DIST_DIR    = dist
APP_BUNDLE  = $(BUILD_DIR)/$(APP_NAME).app
INSTALL_DIR = /Applications
DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
CODE_SIGN_IDENTITY ?= Apple Development: Lingru Miao (555ZHJ6B72)
export DEVELOPER_DIR
# 当前 Swift/Clang 链接驱动只有 --sysroot 时会把 Mach-O SDK 记成 deployment target。
# 显式把真实 SDK 传给 Clang；参数进入构建签名，旧缓存也会重新链接，无需清理。
MACOS_SDK_PATH := $(shell DEVELOPER_DIR="$(DEVELOPER_DIR)" xcrun --sdk macosx --show-sdk-path)
SWIFT_SDK_FLAGS = --sdk "$(MACOS_SDK_PATH)" -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$(MACOS_SDK_PATH)"
SHERPA_MEMORY_PROVIDERS ?= cpu,coreml
SHERPA_MEMORY_RUNS ?= 3

# SwiftPM 在不同 Xcode 版本下使用不同的 release 二进制输出目录。
release_binary = $(firstword $(wildcard $(1)/*-apple-macosx/release/$(APP_NAME)) $(wildcard $(1)/out/Products/Release/$(APP_NAME)))

.PHONY: build dev run install clean release sherpa-memory doctor test lint-loc \
        clean-release-cache release-cold release-fast release-verify build-release-binaries \
        build-release-arm64 build-release-x86_64 build-debug-arm64 build-debug-x86_64 \
        package-arm64 package-x86_64 package-universal package-debug-universal

# ── 开发调试构建：安装到 dist/Test/（供确认后使用）──────────────────
dev:
	swift build $(SWIFT_SDK_FLAGS) -c release --product $(APP_NAME) -Xswiftc -DDEBUG_BUILD
	$(call bundle_app,$(BUILD_DIR)/$(APP_NAME),$(DIST_DIR)/Test/$(APP_NAME).app)
	@echo "Dev build: $(DIST_DIR)/Test/$(APP_NAME).app"

# ── 默认构建（当前机器原生架构，含 DEBUG_BUILD 标记）────────────────
build:
	swift build $(SWIFT_SDK_FLAGS) -c release --product $(APP_NAME) -Xswiftc -DDEBUG_BUILD
	$(call bundle_app,$(BUILD_DIR)/$(APP_NAME),$(APP_BUNDLE))
	@echo "Built: $(APP_BUNDLE)"

run: build
	open "$(APP_BUNDLE)"

install: build
	cp -R "$(APP_BUNDLE)" "$(INSTALL_DIR)/$(APP_NAME).app"
	@echo "Installed to $(INSTALL_DIR)/$(APP_NAME).app"

clean:
	swift package clean
	rm -rf .build $(DIST_DIR)

test:
	swift run $(SWIFT_SDK_FLAGS) -Xswiftc -enable-testing AtomVoiceArchitectureTests

lint-loc:
	swift Scripts/check_localization.swift

# ── Debug-only Sherpa model memory benchmark ────────────────────────────────
sherpa-memory:
	mkdir -p $(DIST_DIR)
	swift build $(SWIFT_SDK_FLAGS) -c release --product SherpaMemoryProbe -Xswiftc -DDEBUG_BUILD
	swift build $(SWIFT_SDK_FLAGS) -c release --product SherpaMemoryBenchmark -Xswiftc -DDEBUG_BUILD
	.build/release/SherpaMemoryBenchmark --providers "$(or $(PROVIDERS),$(SHERPA_MEMORY_PROVIDERS))" --runs $(or $(RUNS),$(SHERPA_MEMORY_RUNS)) --output-dir "$(DIST_DIR)" $(if $(AUDIO),--audio "$(AUDIO)",)

# ── 本机环境诊断：只读 JSON 输出，不请求权限/录音/下载模型 ─────────────────
doctor:
	@swift run $(SWIFT_SDK_FLAGS) -q -Xswiftc -enable-testing -Xswiftc -DDEBUG_BUILD AtomVoiceDoctor --json

# ── Release：复用独立 scratch cache，并行构建正式/Debug 二进制，再串行打包 ───────
release: clean-dist build-release-binaries package-arm64 package-x86_64 package-universal package-debug-universal sha256sums
	@echo "\n✓ Release artifacts in $(DIST_DIR)/"
	@ls -lh $(DIST_DIR)/

# 需要完全冷构建时使用；普通 release 默认保留四套 scratch cache 来减少发版等待时间。
release-cold: clean-release-cache release

# 发版快速路径：测试/本地化检查和四套 release 二进制并行，打包仍串行避免 dist/AtomVoice.app 竞态。
release-fast: clean-dist
	@$(MAKE) -j2 build-release-binaries release-verify
	@$(MAKE) package-arm64 package-x86_64 package-universal package-debug-universal sha256sums
	@echo "\n✓ Release artifacts in $(DIST_DIR)/"
	@ls -lh $(DIST_DIR)/

release-verify:
	@echo "→ Running release verification in parallel..."
	@$(MAKE) -j2 test lint-loc
	@echo "  Release verification done"

# ── 生成 SHA256 校验文件，供客户端自动更新校验 ───────────────────────
sha256sums:
	@echo "→ Generating SHA256SUMS.txt..."
	cd $(DIST_DIR) && shasum -a 256 *.zip > SHA256SUMS.txt
	@cat $(DIST_DIR)/SHA256SUMS.txt

clean-dist:
	rm -rf $(DIST_DIR)
	mkdir -p $(DIST_DIR)

clean-release-cache:
	rm -rf "$(RELEASE_BUILD_ROOT)"

build-release-binaries:
	@echo "→ Building release binaries in parallel..."
	@$(MAKE) -j4 build-release-arm64 build-release-x86_64 build-debug-arm64 build-debug-x86_64
	@echo "  Release binaries done"

build-release-arm64:
	@echo "→ Building Apple Silicon (arm64)..."
	swift build $(SWIFT_SDK_FLAGS) -c release --product $(APP_NAME) --arch arm64 --scratch-path "$(RELEASE_BUILD_ROOT)/arm64"
	@echo "  Apple Silicon binary done"

build-release-x86_64:
	@echo "→ Building Intel (x86_64)..."
	swift build $(SWIFT_SDK_FLAGS) -c release --product $(APP_NAME) --arch x86_64 --scratch-path "$(RELEASE_BUILD_ROOT)/x86_64"
	@echo "  Intel binary done"

build-debug-arm64:
	@echo "→ Building Debug Apple Silicon (arm64)..."
	swift build $(SWIFT_SDK_FLAGS) -c release --product $(APP_NAME) --arch arm64 --scratch-path "$(RELEASE_BUILD_ROOT)/debug-arm64" -Xswiftc -DDEBUG_BUILD
	@echo "  Debug Apple Silicon binary done"

build-debug-x86_64:
	@echo "→ Building Debug Intel (x86_64)..."
	swift build $(SWIFT_SDK_FLAGS) -c release --product $(APP_NAME) --arch x86_64 --scratch-path "$(RELEASE_BUILD_ROOT)/debug-x86_64" -Xswiftc -DDEBUG_BUILD
	@echo "  Debug Intel binary done"

package-arm64:
	@echo "→ Packaging Apple Silicon (arm64)..."
	$(call bundle_app,$(call release_binary,$(RELEASE_BUILD_ROOT)/arm64),$(DIST_DIR)/$(APP_NAME).app)
	cd $(DIST_DIR) && zip -qr "$(APP_NAME)-$(VERSION)-AppleSilicon.zip" $(APP_NAME).app
	rm -rf $(DIST_DIR)/$(APP_NAME).app
	@echo "  Apple Silicon done"

package-x86_64:
	@echo "→ Packaging Intel (x86_64)..."
	$(call bundle_app,$(call release_binary,$(RELEASE_BUILD_ROOT)/x86_64),$(DIST_DIR)/$(APP_NAME).app)
	cd $(DIST_DIR) && zip -qr "$(APP_NAME)-$(VERSION)-Intel.zip" $(APP_NAME).app
	rm -rf $(DIST_DIR)/$(APP_NAME).app
	@echo "  Intel done"

package-universal:
	@echo "→ Packaging Universal (Apple Silicon + Intel)..."
	lipo -create \
		$(call release_binary,$(RELEASE_BUILD_ROOT)/arm64) \
		$(call release_binary,$(RELEASE_BUILD_ROOT)/x86_64) \
		-output $(DIST_DIR)/$(APP_NAME)-universal-bin
	$(call bundle_app,$(DIST_DIR)/$(APP_NAME)-universal-bin,$(DIST_DIR)/$(APP_NAME).app)
	rm -f $(DIST_DIR)/$(APP_NAME)-universal-bin
	cd $(DIST_DIR) && zip -qr "$(APP_NAME)-$(VERSION)-Universal.zip" $(APP_NAME).app
	rm -rf $(DIST_DIR)/$(APP_NAME).app
	@echo "  Universal done"

package-debug-universal:
	@echo "→ Packaging Debug Universal (Apple Silicon + Intel)..."
	lipo -create \
		$(call release_binary,$(RELEASE_BUILD_ROOT)/debug-arm64) \
		$(call release_binary,$(RELEASE_BUILD_ROOT)/debug-x86_64) \
		-output $(DIST_DIR)/$(APP_NAME)-debug-universal-bin
	$(call bundle_app,$(DIST_DIR)/$(APP_NAME)-debug-universal-bin,$(DIST_DIR)/$(APP_NAME).app)
	rm -f $(DIST_DIR)/$(APP_NAME)-debug-universal-bin
	cd $(DIST_DIR) && zip -qr "$(APP_NAME)-$(VERSION)-Debug-Universal.zip" $(APP_NAME).app
	rm -rf $(DIST_DIR)/$(APP_NAME).app
	@echo "  Debug Universal done"

# ── 通用 bundle 函数：$(1)=二进制路径, $(2)=.app目标路径 ─────────────
define bundle_app
	sh Scripts/check_build_sdk.sh "$(1)" "$(MINIMUM_MACOS)"
	rm -rf "$(2)"
	mkdir -p "$(2)/Contents/MacOS" "$(2)/Contents/Resources"
	cp "$(1)" "$(2)/Contents/MacOS/$(APP_NAME)"
	cp $(SRC_DIR)/Info.plist "$(2)/Contents/Info.plist"
	sh Scripts/compile_app_icon.sh "$(2)" "$(MINIMUM_MACOS)"
	cp -R Resources/*.lproj "$(2)/Contents/Resources/"
	cp -R Resources/Icons "$(2)/Contents/Resources/"
	find "$(2)/Contents/Resources" -name "*.strings" | while read f; do printf '\xef\xbb\xbf' > "$$f.tmp" && cat "$$f" >> "$$f.tmp" && mv "$$f.tmp" "$$f"; done
	codesign --force --sign "$(CODE_SIGN_IDENTITY)" --entitlements AtomVoice.entitlements "$(2)"
endef
