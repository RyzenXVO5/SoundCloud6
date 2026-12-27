ARCHS = armv7
TARGET ?= iphone:6.1:6.0
THEOS_PACKAGE_SCHEME =

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = SoundCloud6

SoundCloud6_FILES = \
	SoundCloud6/main.m \
	SoundCloud6/SCAppDelegate.m \
	SoundCloud6/Models/SCTrack.m \
	SoundCloud6/Services/SCConfig.m \
	SoundCloud6/Services/SCModernTLSClient.m \
	SoundCloud6/Services/SCURLFetcher.m \
	SoundCloud6/Services/SCAPIClient.m \
	SoundCloud6/Services/SCImageLoader.m \
	SoundCloud6/Services/SCFavoritesManager.m \
	SoundCloud6/Services/SCLocalHLSProxy.m \
	SoundCloud6/Services/SCAudioPlayer.m \
	SoundCloud6/ViewControllers/SCUIHelpers.m \
	SoundCloud6/ViewControllers/SCTrackCell.m \
	SoundCloud6/ViewControllers/SCMiniPlayerBar.m \
	SoundCloud6/ViewControllers/SCBaseListViewController.m \
	SoundCloud6/ViewControllers/SCNowPlayingViewController.m \
	SoundCloud6/ViewControllers/SCQueueViewController.m \
	SoundCloud6/ViewControllers/SCSearchViewController.m \
	SoundCloud6/ViewControllers/SCFavoritesViewController.m \
	SoundCloud6/ViewControllers/SCSettingsViewController.m

SoundCloud6_FRAMEWORKS = UIKit Foundation AVFoundation MediaPlayer QuartzCore CoreMedia CoreGraphics
SoundCloud6_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -ISoundCloud6 -ISoundCloud6/Models -ISoundCloud6/Services -ISoundCloud6/ViewControllers -Ivendor/mbedtls/include
SoundCloud6_LDFLAGS = -Lvendor/mbedtls -lmbedtls_ios6
SoundCloud6_CODESIGN_FLAGS = -Sentitlements.plist
SoundCloud6_INSTALL_PATH = /Applications

include $(THEOS_MAKE_PATH)/application.mk

# Ensure Info.plist, iOS 6 icons/launch images, and pure iOS 6.1.3 SHA-1 signature are bundled
after-SoundCloud6-stage::
	cp -f SoundCloud6/Info.plist "$(THEOS_STAGING_DIR)/Applications/SoundCloud6.app/Info.plist"
	cp -f SoundCloud6/Resources/*.png "$(THEOS_STAGING_DIR)/Applications/SoundCloud6.app/"
	python3 scripts/sign_ios6.py "$(THEOS_STAGING_DIR)/Applications/SoundCloud6.app/SoundCloud6" com.classic.soundcloud6 entitlements.plist
	chmod 755 "$(THEOS_STAGING_DIR)/Applications/SoundCloud6.app/SoundCloud6"
