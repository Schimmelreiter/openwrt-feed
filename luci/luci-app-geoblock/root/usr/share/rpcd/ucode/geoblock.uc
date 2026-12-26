#!/usr/bin/env ucode
// rpcd backend of luci-app-geoblock
// The error texts are translated by the page (see ERRORS in main.js).
'use strict';

import { readfile, writefile, popen, access } from 'fs';

const CONF = '/etc/geoblock/geoblock.conf';
const NEW = '/tmp/geoblock.conf.new';
const INFO = '/etc/geoblock/data/info';
const LOCK = '/var/run/geoblock-web.lock';

function run_json(cmd) {
	let p = popen(cmd + ' 2>/dev/null', 'r');
	if (!p) return null;
	let out = p.read('all');
	p.close();
	try { return json(out); } catch (e) { return null; }
}

// position of NAME=value or NAME="value" (may span lines) in the conf
function locate(text, name) {
	let p = index('\n' + text, '\n' + name + '=');
	if (p < 0) return null;
	let s = p + length(name) + 1;
	if (substr(text, s, 1) == '"') {
		let e = index(substr(text, s + 1), '"');
		return e < 0 ? null : { start: s, end: s + e + 2, value: substr(text, s + 1, e) };
	}
	let e = index(substr(text, s), '\n');
	if (e < 0) e = length(text) - s;
	return { start: s, end: s + e, value: trim(substr(text, s, e)) };
}

function set_var(text, name, value) {
	let l = locate(text, name);
	return l ? substr(text, 0, l.start) + value + substr(text, l.end) : null;
}

function words(s) { return filter(split(trim(s ?? ''), /[ \t\n]+/), w => length(w) > 0); }

function read_conf() {
	let t = readfile(CONF) ?? '';
	let g = n => locate(t, n)?.value ?? '';
	return {
		text: t,
		countries: words(g('COUNTRIES')),
		ipsec: words(g('IPSEC_COUNTRIES')),
		tcp: g('EXEMPT_TCP'),
		udp: g('EXEMPT_UDP'),
		devices: words(g('WAN_DEVICES')),
		mode: g('MODE')
	};
}

function read_info() {
	let l = split(readfile(INFO) ?? '', '\n'), nets = {};
	for (let i = 1; i < length(l); i++) {
		let m = match(l[i], /^([a-z][a-z]) ([0-9]+) ([0-9]+)$/);
		if (m) nets[m[1]] = [ +m[2], +m[3] ];
	}
	return { date: l[0] ?? '', nets };
}

// "113, 2000-2009" -> sorted, overlaps merged; null = invalid
function norm_ports(s) {
	let r = [];
	for (let w in split(s ?? '', /[ \t\n,]+/)) {
		if (w == '') continue;
		let m = match(w, /^([0-9]{1,5})(-([0-9]{1,5}))?$/);
		if (!m) return null;
		let a = int(m[1], 10), b = m[3] ? int(m[3], 10) : a;
		if (a < 1 || b > 65535 || a > b) return null;
		push(r, [ a, b ]);
	}
	sort(r, (x, y) => x[0] - y[0]);
	let o = [];
	for (let x in r) {
		let last = length(o) ? o[length(o) - 1] : null;
		if (last && x[0] <= last[1]) last[1] = max(last[1], x[1]);
		else push(o, x);
	}
	return join(', ', map(o, x => x[0] == x[1] ? `${x[0]}` : `${x[0]}-${x[1]}`));
}

function norm_countries(a) {
	if (type(a) != 'array' || length(a) > 260) return null;
	let seen = {};
	for (let c in a) {
		if (type(c) != 'string' || !match(c, /^[a-z][a-z]$/)) return null;
		seen[c] = true;
	}
	return keys(seen);
}

function same_set(a, b) { return join(' ', sort([ ...a ])) == join(' ', sort([ ...b ])); }

// keep the line layout of the conf, append new countries as last line
function country_block(old, want) {
	if (!length(want)) return '';
	let left = {}, out = '\n';
	for (let c in want) left[c] = true;
	for (let line in split(old, '\n')) {
		let keep = [];
		for (let c in words(line)) if (left[c]) { push(keep, c); delete left[c]; }
		if (length(keep)) out += ' ' + join(' ', keep) + '\n';
	}
	if (length(left)) out += ' ' + join(' ', sort(keys(left))) + '\n';
	return out;
}

function running() { return access(LOCK); }

function start(args) {
	system(`/usr/libexec/geoblock-web ${args} </dev/null >/dev/null 2>&1 &`);
	return { ok: true };
}

const methods = {
	config: {
		call: function() {
			let c = read_conf(), s = read_info();
			delete c.text;
			c.nets = s.nets;
			return c;
		}
	},

	status: {
		call: function() {
			let t = run_json('nft -t -j list table inet geoblock');
			let counters = [], drop = false;
			for (let o in t?.nftables ?? []) {
				if (!o.rule) continue;
				let c = null;
				for (let e in o.rule.expr) {
					if (type(e) != 'object') continue;
					if (exists(e, 'counter')) c = e.counter;
					if (exists(e, 'drop')) drop = true;
				}
				if (c && o.rule.comment)
					push(counters, { chain: o.rule.chain, name: o.rule.comment, packets: c.packets });
			}
			let s = read_info(), c = read_conf(), v4 = 0, v6 = 0;
			for (let cc in c.countries) { v4 += s.nets[cc]?.[0] ?? 0; v6 += s.nets[cc]?.[1] ?? 0; }
			return {
				active: t != null, blocking: drop, counters, date: s.date, v4, v6,
				stale: !same_set(keys(s.nets), uniq([ ...c.countries, ...c.ipsec ])),
				job: running() ? 'running' : trim(readfile('/var/run/geoblock-web.state') ?? ''),
				log: readfile('/var/run/geoblock-web.log') ?? ''
			};
		}
	},

	top: {
		args: { count: 25 },
		call: function(req) {
			let n = min(max(int(req.args.count ?? 25), 1), 200), r = { senders: [], ports: [], total: 0 };
			let get = s => {
				let j = run_json(`nft -j list set inet geoblock ${s}`), out = [];
				for (let o in j?.nftables ?? [])
					for (let e in o.set?.elem ?? [])
						if (e.elem) push(out, { val: e.elem.val, packets: e.elem.counter?.packets ?? 0, expires: e.elem.expires });
				return out;
			};
			let by = (a, b) => b.packets - a.packets;
			let snd = [ ...get('rejected4'), ...get('rejected6') ];
			r.total = length(snd);
			r.senders = slice(sort(snd, by), 0, n);
			r.ports = map(slice(sort(get('targets'), by), 0, n),
				p => ({ proto: p.val?.concat?.[0], port: p.val?.concat?.[1], packets: p.packets }));
			return r;
		}
	},

	check: {
		args: { ip: '' },
		call: function(req) {
			let ip = trim(req.args.ip ?? '');
			if (!match(ip, /^[0-9A-Fa-f:.]+$/) || !iptoarr(ip)) return { error: 'Not a valid IP address.' };
			if (system('nft list chain inet geoblock verify >/dev/null 2>&1') != 0)
				return { error: 'The filter is switched off.' };
			let set = index(ip, ':') >= 0 ? 'allow6' : 'allow4';
			return { ip, allowed: system(`nft get element inet geoblock ${set} '{ ${ip} }' >/dev/null 2>&1`) == 0 };
		}
	},

	action: {
		args: { name: '' },
		call: function(req) {
			if (running()) return { error: 'Another job is still running.' };
			switch (req.args.name) {
			case 'update': return start('update');
			case 'load': return start('load');
			case 'off': system('/usr/sbin/geoblock off >/dev/null 2>&1'); return { ok: true };
			}
			return { error: 'Unknown action.' };
		}
	},

	apply: {
		args: { countries: [], ipsec: [], tcp: '', udp: '', devices: '', mode: '' },
		call: function(req) {
			if (running()) return { error: 'Another job is still running.' };
			let a = req.args, old = read_conf(), s = read_info();
			let countries = norm_countries(a.countries), ipsec = norm_countries(a.ipsec);
			let tcp = norm_ports(a.tcp), udp = norm_ports(a.udp);
			if (!countries || !length(countries)) return { error: 'Select at least one allowed country.' };
			if (!ipsec) return { error: 'Invalid list of IPsec countries.' };
			if (tcp == null) return { error: 'Invalid TCP ports.' };
			if (udp == null) return { error: 'Invalid UDP ports.' };
			let devices = words(a.devices);
			for (let d in devices)
				if (!match(d, /^[A-Za-z0-9._-]+$/) || length(d) > 15) return { error: 'Invalid device name.' };
			if (a.mode != 'block' && a.mode != 'count') return { error: 'Invalid mode.' };

			let t = old.text;
			for (let kv in [
				[ 'COUNTRIES', `"${country_block(locate(t, 'COUNTRIES')?.value ?? '', countries)}"` ],
				[ 'IPSEC_COUNTRIES', `"${join(' ', ipsec)}"` ],
				[ 'EXEMPT_TCP', `"${tcp}"` ],
				[ 'EXEMPT_UDP', `"${udp}"` ],
				[ 'WAN_DEVICES', `"${join(' ', devices)}"` ],
				[ 'MODE', a.mode ]
			]) {
				t = set_var(t, kv[0], kv[1]);
				if (t == null) return { error: 'The settings file is damaged.' };
			}
			if (!writefile(NEW, t)) return { error: 'The settings could not be written.' };

			let fresh = same_set(countries, old.countries) && same_set(ipsec, old.ipsec) &&
				same_set(keys(s.nets), uniq([ ...countries, ...ipsec ]));
			return start(fresh ? 'apply load' : 'apply update');
		}
	}
};

return { geoblock: methods };
