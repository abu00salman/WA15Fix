# WA15Fix - Theos makefile (RootHide)
# Build:  make package FINALPACKAGE=1
# Requires the RootHide fork of Theos: https://github.com/roothide/theos

TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME ?= roothide
INSTALL_TARGET_PROCESSES = WhatsApp

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = WA15Fix

WA15Fix_FILES = Tweak.x \
	Sources/WFConfig.m \
	Sources/WFLog.m \
	Sources/WFMatch.c \
	Sources/WFImageHooks.m \
	Sources/WFOSSpoof.m \
	Sources/WFSafety.m
WA15Fix_CFLAGS = -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Werror -DDISABLE_ROOTLESS_COMPAT_WARNING
WA15Fix_FRAMEWORKS = Foundation UIKit CoreFoundation
WA15Fix_LIBRARIES = substrate
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
WA15Fix_LIBRARIES += roothide
endif

include $(THEOS_MAKE_PATH)/tweak.mk
