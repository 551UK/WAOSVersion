TARGET := iphone:clang:16.5:15.1
ARCHS = arm64
THEOS_PACKAGE_SCHEME = roothide
include $(THEOS)/makefiles/common.mk
TOOL_NAME = waosversion-control
waosversion-control_FILES = main.c
waosversion-control_INSTALL_PATH = /usr/libexec
waosversion-control_CODESIGN_FLAGS = -Sentitlements.plist
include $(THEOS_MAKE_PATH)/tool.mk
