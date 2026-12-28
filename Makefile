ARCHS = arm64
THEOS_PACKAGE_SCHEME = rootless
TARGET = iphone:clang:latest:14.0
INSTALL_TARGET_PROCESSES = Weixin

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = WXPhoneHelper
WXPhoneHelper_FILES = Tweak.x
WXPhoneHelper_FRAMEWORKS = UIKit Foundation WebKit
WXPhoneHelper_CFLAGS = -fobjc-arc
WXPhoneHelper_PRIVATE_FRAMEWORKS =

include $(THEOS_MAKE_PATH)/tweak.mk
