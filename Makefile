TARGET := iphone:clang:16.5:15.1
ARCHS = arm64
THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = WhatsApp
include $(THEOS)/makefiles/common.mk
TWEAK_NAME = WAOSVersion
WAOSVersion_FILES = Tweak.m WABanner.m Rebind.c
WAOSVersion_FRAMEWORKS = Foundation UIKit CoreFoundation
WAOSVersion_CFLAGS = -Os
include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += prefs helper
include $(THEOS_MAKE_PATH)/aggregate.mk

