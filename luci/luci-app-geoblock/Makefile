#
# This is free software, licensed under the Apache License, Version 2.0 .
#

include $(TOPDIR)/rules.mk

LUCI_TITLE:=LuCI support for geoblock (country filter)
LUCI_DEPENDS:=+luci-base +geoblock +rpcd-mod-ucode +nftables-json

PKG_VERSION:=1.0.0
PKG_RELEASE:=1

PKG_MAINTAINER:=Schimmelreiter
PKG_LICENSE:=Apache-2.0

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
