#
# This is free software, licensed under the Apache License, Version 2.0 .
#
# geoblock: country filter for inbound connections (nftables)

include $(TOPDIR)/rules.mk

PKG_NAME:=geoblock
PKG_VERSION:=1.0.0
PKG_RELEASE:=1

PKG_MAINTAINER:=Schimmelreiter
PKG_LICENSE:=Apache-2.0

include $(INCLUDE_DIR)/package.mk

define Package/geoblock
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=Firewall
  TITLE:=Country filter for inbound connections
  DEPENDS:=+firewall4 +curl +ca-bundle
  PKGARCH:=all
endef

define Package/geoblock/description
  Accepts new connections from the internet only from selected countries.
  Uses its own nftables table in front of fw4 and the aggregated country
  lists of ipdeny.com (IPv4 and IPv6). Outbound connections are not affected.
endef

define Package/geoblock/conffiles
/etc/geoblock/geoblock.conf
endef

define Build/Compile
endef

define Package/geoblock/install
	$(INSTALL_DIR) $(1)/usr/sbin $(1)/etc/init.d $(1)/etc/geoblock
	$(INSTALL_DIR) $(1)/etc/uci-defaults $(1)/etc/config.readme $(1)/lib/upgrade/keep.d
	$(INSTALL_BIN) ./files/geoblock.sh $(1)/usr/sbin/geoblock
	$(INSTALL_BIN) ./files/geoblock.init $(1)/etc/init.d/geoblock
	$(INSTALL_CONF) ./files/geoblock.conf $(1)/etc/geoblock/geoblock.conf
	$(INSTALL_BIN) ./files/geoblock.defaults $(1)/etc/uci-defaults/80-geoblock-cron
	$(INSTALL_DATA) ./files/geoblock.readme $(1)/etc/config.readme/geoblock.readme
	$(INSTALL_DATA) ./files/geoblock.keep $(1)/lib/upgrade/keep.d/geoblock
endef

$(eval $(call BuildPackage,geoblock))
