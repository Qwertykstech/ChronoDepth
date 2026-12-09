TARGET := iphone:clang:latest:15.0

ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = ChronoDepthPrefs

ChronoDepthPrefs_FILES = CDRootListController.m CDPrefsBridge.m CDWallpaperBridge.m CDClockBridge.m
ChronoDepthPrefs_FRAMEWORKS = UIKit QuartzCore CoreGraphics CoreText CoreImage Vision CoreVideo
ChronoDepthPrefs_PRIVATE_FRAMEWORKS = Preferences
ChronoDepthPrefs_INSTALL_PATH = /Library/PreferenceBundles
ChronoDepthPrefs_CFLAGS = -fobjc-arc -I../src

include $(THEOS_MAKE_PATH)/bundle.mk
