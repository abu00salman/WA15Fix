# WA15Fix - Theos makefile
# RootHide (default):  make package FINALPACKAGE=1
# Rootless Dopamine:   make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
# Requires the RootHide fork of Theos (it also builds rootless): https://github.com/roothide/theos

TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME ?= roothide
INSTALL_TARGET_PROCESSES = WhatsApp

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = WA15Fix

WA15Fix_FILES = Tweak.x \
	Sources/WFConfig.m \
	Sources/WFCrash.m \
	Sources/WFLog.m \
	Sources/WFMatch.c \
	Sources/WFImageHooks.m \
	Sources/WFOSSpoof.m \
	Sources/WFRuntime.m \
	Sources/WFSafety.m
# -Wunguarded-availability + -Werror: any API newer than the iOS 15.0
# deployment target used without a runtime check fails the build.
WA15Fix_CFLAGS = -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Wunguarded-availability -Werror \
	-DDISABLE_ROOTLESS_COMPAT_WARNING
WA15Fix_FRAMEWORKS = Foundation UIKit CoreFoundation
WA15Fix_LIBRARIES = substrate
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
WA15Fix_LIBRARIES += roothide
endif

include $(THEOS_MAKE_PATH)/tweak.mk

# The settings plist is a dpkg conffile (user edits survive upgrades). Theos
# does not prefix conffiles for rootless, so write the right path per scheme.
before-package::
	$(ECHO_NOTHING)mkdir -p "$(THEOS_STAGING_DIR)/DEBIAN"$(ECHO_END)
	$(ECHO_NOTHING)printf '%s\n' "$(THEOS_PACKAGE_INSTALL_PREFIX)/var/mobile/Library/Preferences/com.abu00salman.wa15fix.plist" > "$(THEOS_STAGING_DIR)/DEBIAN/conffiles"$(ECHO_END)
