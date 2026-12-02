# ============================================================
# MomoTail —— 陌陌聊天尾巴注入 dylib
#
#   macOS:      make package          -> packages/*.deb
#   Linux/CI:   make package FINALPACKAGE=1
#   只要 dylib: make                  -> .theos/obj/debug/*.dylib
#
# 本工程不链接 substrate，全部 hook 走 runtime，
# 因此构建环境只需要 clang + iPhoneOS SDK。
# ============================================================

# 默认出双切片：arm64 给 A11 及以下 / 模拟器侧，arm64e 给 A12+。
# 如果你的设备确认是 arm64（非 arm64e），只编一个即可，更快更小：
#     make package ARCHS=arm64
# 反过来，若设备是 arm64e 而 dylib 只有 arm64，dyld 会静默拒绝加载。
export ARCHS        = arm64 arm64e
export TARGET       = iphone:clang:latest:15.0
export INSTALL_TARGET_PROCESSES = Momo

# Dopamine/palera1n rootless -> rootless（/var/jb）
# roothide                -> roothide（jbroot 随机路径，需要 roothide 的 theos）
# 有根越狱                 -> 注释掉这行
#
# 用 ?= 是为了让 CI 能用环境变量覆盖（roothide/theos 拉不到时自动退回 rootless）。
# 若你的 theos 报 "unknown scheme roothide"，说明用的是官方 theos：
#     make package THEOS_PACKAGE_SCHEME=rootless
export THEOS_PACKAGE_SCHEME ?= roothide

export THEOS_DEVICE_IP ?= 192.168.1.100
export THEOS_DEVICE_PORT ?= 22

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = MomoTail

MomoTail_FILES      = Tweak.mm \
                      src/TailConfig.mm \
                      src/TailParser.mm \
                      src/TailSpool.mm \
                      src/TailJB.mm \
                      src/TailGenericHook.mm \
                      src/TailFilter.mm \
                      src/TailDiag.mm \
                      src/TailProbe.mm \
                      src/TailStealth.mm

MomoTail_CFLAGS     = -fobjc-arc -O2 -Wno-deprecated-declarations -Wno-unused-function
MomoTail_CCFLAGS    = -fobjc-arc -O2 -Wno-deprecated-declarations
MomoTail_FRAMEWORKS = Foundation UIKit CoreFoundation
MomoTail_LDFLAGS    = -Wl,-undefined,dynamic_lookup

include $(THEOS_MAKE_PATH)/tweak.mk

.PHONY: dylib
dylib: all
	@echo "[*] $(THEOS_OBJ_DIR)/$(TWEAK_NAME).dylib"
	@ls -la $(THEOS_OBJ_DIR)/$(TWEAK_NAME).dylib || true

.PHONY: dist
dist: package
	@mkdir -p dist
	@cp packages/*.deb dist/ 2>/dev/null || true
	@ls -la dist/
