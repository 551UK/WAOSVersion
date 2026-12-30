TARGET := iphone:clang:16.5:15.1
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless
include $(THEOS)/makefiles/common.mk
BUNDLE_NAME = WAOSVersionPrefs
WAOSVersionPrefs_FILES = WAPreferences.m
WAOSVersionPrefs_FRAMEWORKS = UIKit Foundation CoreFoundation QuartzCore
WAOSVersionPrefs_PRIVATE_FRAMEWORKS = Preferences
WAOSVersionPrefs_INSTALL_PATH = /Library/PreferenceBundles
WAOSVersionPrefs_CFLAGS = -fobjc-arc
include $(THEOS_MAKE_PATH)/bundle.mk

