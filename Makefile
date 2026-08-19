#
# Copyright (C) 2006-2014 OpenWrt.org
#
# This is free software, licensed under the GNU General Public License v2.
# See /LICENSE for more information.
#

include $(TOPDIR)/rules.mk

PKG_NAME:=router-time-sync-app
PKG_VERSION:=4.1
PKG_RELEASE:=0


include $(INCLUDE_DIR)/package.mk

define Package/$(PKG_NAME)
  SECTION:=niseva
  CATEGORY:=xNet
  SUBMENU:=Time-sync-app
  TITLE:=Time Sync App 
  PKGARCH:=all
endef

define Package/$(PKG_NAME)/description
Luci pages for $(PKG_NAME) package
endef

define Build/Compile
endef

define Package/$(PKG_NAME)/install
	$(CP) ./files/* $(1)
endef

$(eval $(call BuildPackage,$(PKG_NAME)))
