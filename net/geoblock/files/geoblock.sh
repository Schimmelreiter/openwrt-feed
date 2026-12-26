#!/bin/sh
# geoblock - country filter for connections from the internet
#
# Own nftables table "inet geoblock", independent of fw4 (survives fw4 reload).
# It runs before the firewall chains and drops NEW connections that come in on
# a WAN device from a country that is not allowed. Whatever passes is then
# checked by the normal firewall rules. Outbound connections are not affected.
#
#   geoblock update    fetch the country lists from ipdeny.com, store and load
#   geoblock load      rebuild the table from the stored lists
#   geoblock status    counters, size and date of the lists
#   geoblock top [n]   most frequent rejected sources and ports (24 h)
#   geoblock check IP  is this address in an allowed country?
#   geoblock off       remove the table (until the next load, update or boot)
#
# Settings: /etc/geoblock/geoblock.conf   Data: /etc/geoblock/data
CONF=/etc/geoblock/geoblock.conf
DATA=/etc/geoblock/data
URL4='https://www.ipdeny.com/ipblocks/data/aggregated/%s-aggregated.zone'
URL6='https://www.ipdeny.com/ipv6/ipaddresses/aggregated/%s-aggregated.zone'
LOCK=/var/run/geoblock.lock
. "$CONF" || exit 1
COUNTRIES=$(echo $COUNTRIES)
IPSEC_COUNTRIES=$(echo $IPSEC_COUNTRIES)
log() { logger -t geoblock "$*"; echo "$*"; }
count() { zcat "$DATA/$1.gz" 2>/dev/null | wc -l; }

wan_devices() {
	if [ -n "$WAN_DEVICES" ]; then echo $WAN_DEVICES; return; fi
	for z in $(uci -q show firewall | sed -n "s/^firewall\.\(.*\)\.name='wan'$/\1/p"); do
		[ "$(uci -q get "firewall.$z")" = zone ] || continue
		for n in $(uci -q get "firewall.$z.network"); do
			p=$(uci -q get "network.$n.proto")
			case "$p" in
				pppoe|pptp|l2tp) echo "$p-$n" ;;
				wireguard) echo "$n" ;;
				*) d=$(uci -q get "network.$n.device")
				   case "$d" in ''|*/*|@*|*' '*) ;; *) echo "$d" ;; esac ;;
			esac
		done
	done | sort -u
}

elements() { # file with one network per line -> "add element" commands
	zcat "$DATA/$1.gz" 2>/dev/null | awk -v s="$1" '
		{ if ((NR - 1) % 2000 == 0) printf "%sadd element inet geoblock %s { %s", (NR > 1 ? " }\n" : ""), s, $0; else printf ", %s", $0 }
		END { if (NR) print " }" }'
}

cmd_load() {
	[ -n "$COUNTRIES" ] || { log "no countries configured, filter stays off"; return 1; }
	for f in allow4 allow6 ipsec4 ipsec6; do
		[ -s "$DATA/$f.gz" ] || { log "no data ($f), run 'geoblock update' first"; return 1; }
	done
	devs=$(for d in $(wan_devices); do printf '"%s", ' "$d"; done | sed 's/, $//')
	[ -n "$devs" ] || { log "no WAN device found, set WAN_DEVICES"; return 1; }
	case "$MODE" in block) verdict=drop ;; *) MODE=count; verdict=accept ;; esac
	ex_tcp=""; [ -z "$EXEMPT_TCP" ] || ex_tcp="tcp dport { $EXEMPT_TCP } counter accept comment \"open worldwide TCP\""
	ex_udp=""; [ -z "$EXEMPT_UDP" ] || ex_udp="udp dport { $EXEMPT_UDP } counter accept comment \"open worldwide UDP\""
	vpn=""; [ -z "$IPSEC_COUNTRIES" ] || vpn="meta l4proto { esp, ah } jump vpn_ipsec; udp dport { 500, 4500 } jump vpn_ipsec"
	# needs kmod-nft-xfrm, only relevant for routers with IPsec tunnels
	xfrm="meta ipsec exists accept comment \"decrypted IPsec traffic\""
	printf 'table inet geoblock_probe {\nchain c {\n%s\n}\n}\n' "$xfrm" | nft -c -f - 2>/dev/null || xfrm=""
	t=/tmp/geoblock.nft
	{
	cat <<N
table inet geoblock
delete table inet geoblock
table inet geoblock {
	set allow4 { type ipv4_addr; flags interval; auto-merge; }
	set allow6 { type ipv6_addr; flags interval; auto-merge; }
	set ipsec4 { type ipv4_addr; flags interval; auto-merge; }
	set ipsec6 { type ipv6_addr; flags interval; auto-merge; }
	set rejected4 { type ipv4_addr; flags dynamic,timeout; timeout 1d; size 8192; }
	set rejected6 { type ipv6_addr; flags dynamic,timeout; timeout 1d; size 8192; }
	set targets { type inet_proto . inet_service; flags dynamic,timeout; timeout 1d; size 4096; }

	chain inbound {
		type filter hook input priority -5; policy accept;
		iifname { $devs } ct state new jump verify
	}
	chain through {
		type filter hook forward priority -5; policy accept;
		iifname { $devs } ct state new jump verify
	}
	chain verify {
		$xfrm
		ip6 saddr fe80::/10 accept comment "neighbours on the link"
		meta l4proto igmp accept
		icmpv6 type != echo-request accept comment "ICMPv6 except ping"
		udp dport { 68, 546 } accept comment "DHCP from the provider"
		$ex_tcp
		$ex_udp
		$vpn
		ip saddr @allow4 counter accept comment "allowed country IPv4"
		ip6 saddr @allow6 counter accept comment "allowed country IPv6"
		jump refuse
	}
	chain vpn_ipsec {
		ip saddr @ipsec4 counter accept comment "IPsec allowed country IPv4"
		ip6 saddr @ipsec6 counter accept comment "IPsec allowed country IPv6"
		jump refuse
	}
	chain refuse {
		meta nfproto ipv4 update @rejected4 { ip saddr counter }
		meta nfproto ipv6 update @rejected6 { ip6 saddr counter }
		meta l4proto { tcp, udp } update @targets { meta l4proto . th dport counter }
		meta nfproto ipv4 counter $verdict comment "other country IPv4"
		meta nfproto ipv6 counter $verdict comment "other country IPv6"
	}
}
N
	for s in allow4 allow6 ipsec4 ipsec6; do elements $s; done
	} > $t
	if nft -f $t; then
		rm -f $t
		log "loaded: mode $MODE, $(count allow4) IPv4 and $(count allow6) IPv6 networks, lists of $(head -n 1 $DATA/info 2>/dev/null)"
	else
		log "loading failed, the previous table stays; see $t"
		return 1
	fi
}

# fetch <url> <file>: 0 = ok, 1 = failed, 2 = the list does not exist
fetch() {
	code=$(curl -sS -m 60 --retry 2 -o "$2" -w '%{http_code}' "$1" 2>/dev/null) || return 1
	case "$code" in 200) return 0 ;; 404) return 2 ;; *) return 1 ;; esac
}

cmd_update() {
	[ -n "$COUNTRIES" ] || { log "no countries configured, filter stays off"; return 1; }
	w=/tmp/geoblock.dl; rm -rf $w; mkdir -p $w $DATA
	all=$(echo $COUNTRIES $IPSEC_COUNTRIES | tr ' ' '\n' | sort -u)
	fail=""
	for cc in $all; do
		fetch "$(printf "$URL4" $cc)" $w/$cc.4 && grep -qE '^[0-9.]+/[0-9]+$' $w/$cc.4 || { fail="$fail $cc"; continue; }
		fetch "$(printf "$URL6" $cc)" $w/$cc.6
		case $? in 1) fail="$fail $cc" ;; 2) : > $w/$cc.6 ;; esac
	done
	[ -z "$fail" ] || { log "update cancelled, no list for:$fail (the previous lists stay)"; rm -rf $w; return 1; }
	pick() { for cc in $1; do grep -hE "$3" $w/$cc.$2; done | sort -u; }
	pick "$COUNTRIES" 4 '^[0-9.]+/[0-9]+$' > $w/allow4
	pick "$COUNTRIES" 6 '^[0-9a-fA-F:]+/[0-9]+$' > $w/allow6
	pick "$IPSEC_COUNTRIES" 4 '^[0-9.]+/[0-9]+$' > $w/ipsec4
	pick "$IPSEC_COUNTRIES" 6 '^[0-9a-fA-F:]+/[0-9]+$' > $w/ipsec6
	{ date '+%Y-%m-%d %H:%M'
	  for cc in $all; do echo "$cc $(wc -l < $w/$cc.4) $(wc -l < $w/$cc.6)"; done; } > $w/info
	for f in allow4 allow6 ipsec4 ipsec6; do
		gzip -c $w/$f > $DATA/$f.gz.new && mv $DATA/$f.gz.new $DATA/$f.gz || { log "cannot write $DATA/$f.gz"; rm -rf $w; return 1; }
	done
	cp $w/info $DATA/info; rm -rf $w
	cmd_load
}

cmd_status() {
	nft -t list table inet geoblock >/dev/null 2>&1 || { echo "geoblock is OFF (no table)"; return 1; }
	echo "geoblock is active, mode $MODE, lists of $(head -n 1 $DATA/info 2>/dev/null)"
	echo "Devices: $(echo $(wan_devices))"
	echo "Countries: $COUNTRIES"
	echo "Networks: $(count allow4) IPv4, $(count allow6) IPv6; IPsec only from: ${IPSEC_COUNTRIES:-same countries}"
	nft -t list table inet geoblock | sed -n 's/.*counter packets \([0-9]*\) bytes [0-9]* .*comment "\(.*\)"/  \1  \2/p'
	echo "  rejected sources (24 h): $(nft list set inet geoblock rejected4 | grep -o counter | wc -l) IPv4, $(nft list set inet geoblock rejected6 | grep -o counter | wc -l) IPv6"
}

cmd_top() {
	n=$(($1 + 0)); [ $n -gt 0 ] || n=15
	echo "Destination ports (packets protocol port):"
	nft -n list set inet geoblock targets | tr ',' '\n' |
		sed -n 's/.*\(tcp\|udp\|6\|17\) \. \([0-9]*\) .*counter packets \([0-9]*\).*/\3 \1 \2/p' |
		sed 's/ 6 / tcp /; s/ 17 / udp /' | sort -rn | head -n $n
	echo "Sources (packets address):"
	for s in rejected4 rejected6; do
		nft list set inet geoblock $s | tr ',' '\n' |
			sed -n 's/.*[{ 	]\([0-9a-f:.]*[.:][0-9a-f:.]*\) .*counter packets \([0-9]*\).*/\2 \1/p' | sort -rn | head -n $n
	done
}

cmd_check() {
	[ -n "$1" ] || { echo "usage: geoblock check <IP>"; return 2; }
	case "$1" in *:*) s=allow6 ;; *) s=allow4 ;; esac
	if nft get element inet geoblock $s "{ $1 }" >/dev/null 2>&1; then echo "$1: allowed country"; else echo "$1: NOT in the list of allowed countries"; return 1; fi
}

case "$1" in
	update|load)
		find $LOCK -maxdepth 0 -mmin +15 -exec rmdir {} \; 2>/dev/null
		mkdir $LOCK 2>/dev/null || { echo "already running"; exit 1; }
		trap 'rmdir $LOCK' EXIT
		cmd_$1 ;;
	status) cmd_status ;;
	top) cmd_top "$2" ;;
	check) cmd_check "$2" ;;
	off) nft delete table inet geoblock 2>/dev/null; log "switched off" ;;
	*) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//' ;;
esac
