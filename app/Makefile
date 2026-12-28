ARCHS = arm64
TARGET = iphone:clang:latest:14.0
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = WXPhoneHelperApp
WXPhoneHelperApp_FILES = main.m AppDelegate.m ConsoleViewController.m
WXPhoneHelperApp_FRAMEWORKS = UIKit Foundation
WXPhoneHelperApp_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/application.mk
