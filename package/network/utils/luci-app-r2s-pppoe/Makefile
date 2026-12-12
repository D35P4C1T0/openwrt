include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-r2s-pppoe
PKG_VERSION:=1.0
PKG_RELEASE:=1

PKG_LICENSE:=GPL-2.0-only
PKG_MAINTAINER:=D35P4C1T0

include $(INCLUDE_DIR)/package.mk

define Package/luci-app-r2s-pppoe
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=NanoPi R2S PPPoE RPS profile selector
  DEPENDS:=+luci-base
  PKGARCH:=all
endef

define Package/luci-app-r2s-pppoe/description
  LuCI web interface page for selecting the NanoPi R2S packet steering
  (RPS) profile and viewing live RPS masks and PPPoE GRO statistics.
endef

define Build/Prepare
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/luci-app-r2s-pppoe/install
	$(INSTALL_DIR) $(1)/usr/share/luci/menu.d
	$(INSTALL_DATA) ./root/usr/share/luci/menu.d/luci-app-r2s-pppoe.json \
		$(1)/usr/share/luci/menu.d/luci-app-r2s-pppoe.json

	$(INSTALL_DIR) $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) ./root/usr/share/rpcd/acl.d/luci-app-r2s-pppoe.json \
		$(1)/usr/share/rpcd/acl.d/luci-app-r2s-pppoe.json

	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/network
	$(INSTALL_DATA) ./root/www/luci-static/resources/view/network/r2s-pppoe.js \
		$(1)/www/luci-static/resources/view/network/r2s-pppoe.js
endef

$(eval $(call BuildPackage,luci-app-r2s-pppoe))
