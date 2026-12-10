TARGET := iphone:clang:latest:15.0
INSTALL_TARGET_PROCESSES = SpringBoard PosterBoard

ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ChronoDepth

ChronoDepth_FILES = src/CDPrefs.m src/CDWallpaperAnalyzer.m src/CDCustomClockView.m src/CDSystemBridge.m src/CDShadeDialogs.m src/CDPixelShadeView.m src/CDDuoTiltController.m src/Tweak.xm
ChronoDepth_CFLAGS = -fobjc-arc -Isrc
ChronoDepth_FRAMEWORKS = UIKit QuartzCore CoreGraphics CoreText CoreImage Vision CoreVideo AVFoundation CoreMotion

SUBPROJECTS += ChronoDepthPrefs

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/aggregate.mk
