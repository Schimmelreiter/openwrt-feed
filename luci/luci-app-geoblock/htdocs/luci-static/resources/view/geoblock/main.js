'use strict';
'require view';
'require rpc';
'require ui';
'require poll';
'require dom';

const callStatus = rpc.declare({ object: 'geoblock', method: 'status' });
const callConfig = rpc.declare({ object: 'geoblock', method: 'config' });
const callTop = rpc.declare({ object: 'geoblock', method: 'top', params: [ 'count' ] });
const callCheck = rpc.declare({ object: 'geoblock', method: 'check', params: [ 'ip' ] });
const callAction = rpc.declare({ object: 'geoblock', method: 'action', params: [ 'name' ] });
const callApply = rpc.declare({ object: 'geoblock', method: 'apply', params: [ 'countries', 'ipsec', 'tcp', 'udp', 'devices', 'mode' ] });

const REGIONS = [
	[ _('Europe'), 'ad al at ax ba be bg by ch cy cz de dk ee es eu fi fo fr gb gg gi gr hr hu ie im is it je li lt lu lv mc md me mk mt nl no pl pt ro rs ru se si sj sk sm ua va' ],
	[ _('North America'), 'bm ca gl pm us' ],
	[ _('Latin America'), 'ar bo br bz cl co cr cu do ec fk gf gt gy hn ht mx ni pa pe pr py sr sv uy ve' ],
	[ _('Caribbean'), 'ag ai aw bb bl bq bs cw dm gd gp jm kn ky lc mf mq ms sx tc tt vc vg vi' ],
	[ _('Africa'), 'ao bf bi bj bw cd cf cg ci cm cv dj dz eg er et ga gh gm gn gq gw ke km lr ls ly ma mg ml mr mu mw mz na ne ng re rw sc sd sl sn so ss st sz td tg tn tz ug yt za zm zw' ],
	[ _('Asia and Middle East'), 'ae af am ap az bd bh bn bt cn ge hk id il in io iq ir jo jp kg kh kp kr kw kz la lb lk mm mn mo mv my np om ph pk ps qa sa sg sy th tj tl tm tr tw uz vn ye' ],
	[ _('Oceania and Antarctica'), 'aq as au ck fj fm gu ki mh mp nc nf nr nu nz pf pg pw sb tk to tv vu wf ws' ]
];
const SPECIAL = { eu: _('EU (no specific country)'), ap: _('Asia/Pacific (no specific country)') };
// texts from the backend, listed here for the translation
const ERRORS = [ _('Not a valid IP address.'), _('The filter is switched off.'), _('Another job is still running.'),
	_('Invalid list of IPsec countries.'), _('Invalid TCP ports.'), _('Invalid UDP ports.'), _('Invalid mode.'), _('Invalid device name.'),
	_('The settings file is damaged.'), _('The settings could not be written.') ];
const COUNTERS = {
	'open worldwide TCP': _('Ports open worldwide, TCP'), 'open worldwide UDP': _('Ports open worldwide, UDP'),
	'allowed country IPv4': _('Allowed country, IPv4'), 'allowed country IPv6': _('Allowed country, IPv6'),
	'IPsec allowed country IPv4': _('IPsec from allowed country, IPv4'), 'IPsec allowed country IPv6': _('IPsec from allowed country, IPv6'),
	'other country IPv4': _('Other country, IPv4'), 'other country IPv6': _('Other country, IPv6')
};
const SERVICES = {
	'tcp 21': 'FTP', 'tcp 22': 'SSH', 'tcp 23': 'Telnet', 'tcp 25': 'SMTP', 'udp 53': 'DNS', 'tcp 80': 'HTTP',
	'udp 123': 'NTP', 'udp 161': 'SNMP', 'tcp 443': 'HTTPS', 'tcp 445': 'SMB', 'udp 500': 'IPsec (IKE)',
	'udp 623': 'IPMI', 'tcp 1194': 'OpenVPN', 'tcp 1433': 'MS SQL', 'udp 1900': 'SSDP/UPnP', 'tcp 2222': _('SSH (alternative port)'),
	'tcp 2323': _('Telnet (alternative port)'), 'tcp 2375': 'Docker', 'tcp 3306': 'MySQL', 'tcp 3389': 'RDP',
	'udp 4500': 'IPsec (NAT-T)', 'tcp 4899': 'Radmin', 'udp 5060': 'SIP', 'tcp 5060': 'SIP', 'tcp 5432': 'PostgreSQL',
	'tcp 5555': 'Android-ADB', 'tcp 5900': 'VNC', 'tcp 5984': 'CouchDB', 'tcp 6379': 'Redis', 'tcp 7547': 'TR-069',
	'tcp 8080': _('HTTP (alternative port)'), 'tcp 8443': _('HTTPS (alternative port)'), 'tcp 8728': 'MikroTik', 'tcp 9200': 'Elasticsearch',
	'tcp 27017': 'MongoDB', 'tcp 34567': _('Video recorders/cameras'), 'tcp 8001': _('Enigma2 streaming'), 'tcp 8002': _('Enigma2 transcoding')
};
const CSS = `
.gb-grid { display:grid; grid-template-columns:repeat(auto-fill,minmax(min(100%,15em),1fr)); gap:.15em 1em; }
.gb-grid label { display:flex; align-items:flex-start; gap:.5em; padding:.25em 0; width:auto; text-align:left; float:none; cursor:pointer; }
.gb-grid input { flex:none; margin:.2em 0 0; }
.gb-region { margin:.4em 0; border-top:1px solid rgba(128,128,128,.35); padding-top:.4em; }
.gb-region summary { cursor:pointer; padding:.35em 0; font-weight:bold; }
.gb-region .gb-n { font-weight:normal; opacity:.75; }
.gb-bar { display:flex; flex-wrap:wrap; gap:.5em; align-items:center; margin:.6em 0; }
.gb-two { display:grid; grid-template-columns:repeat(auto-fit,minmax(min(100%,22em),1fr)); gap:0 2em; }
.gb-num { text-align:right !important; font-variant-numeric:tabular-nums; }
.gb-tab { width:100%; border-collapse:collapse; }
.gb-tab th, .gb-tab td { padding:.35em .5em; text-align:left; border-bottom:1px solid rgba(128,128,128,.25); overflow-wrap:anywhere; }
.gb-log { white-space:pre-wrap; overflow-wrap:anywhere; }
`;

const LANG = document.documentElement.lang || 'en';
let names = null;
try { names = new Intl.DisplayNames([ LANG ], { type: 'region' }); } catch (e) {}

function cname(cc) {
	if (SPECIAL[cc]) return SPECIAL[cc];
	try { return names.of(cc.toUpperCase()) || cc.toUpperCase(); } catch (e) { return cc.toUpperCase(); }
}
const when = d => { const x = new Date(d.replace(' ', 'T')); return isNaN(x) ? d : x.toLocaleString(LANG, { dateStyle: 'medium', timeStyle: 'short' }); };
const num = n => Number(n || 0).toLocaleString(LANG);

function table(head, rows, numcol) {
	return E('table', { 'class': 'gb-tab' }, [
		E('tr', {}, head.map((h, i) => E('th', { 'class': i == numcol ? 'gb-num' : '' }, [ h ]))),
		...rows.map(r => E('tr', {}, r.map((c, i) => E('td', { 'class': i == numcol ? 'gb-num' : '' }, [ c ]))))
	]);
}

function portsValid(v) {
	return v.split(/[\s,]+/).filter(w => w).every(w => {
		const m = w.match(/^(\d{1,5})(?:-(\d{1,5}))?$/);
		return m && +m[1] >= 1 && +(m[2] || m[1]) <= 65535 && +m[1] <= +(m[2] || m[1]);
	});
}

// country selection with search, grouped by region
function CountryPicker(selected, nets) {
	const boxes = {}, groups = [];
	const search = E('input', { 'type': 'search', 'placeholder': _('Search country'), 'aria-label': _('Search country') });
	const sum = E('span', {});
	const known = new Set(REGIONS.map(r => r[1].split(' ')).flat());
	const regions = REGIONS.map(r => [ r[0], r[1].split(' ') ]);
	const extra = selected.filter(c => !known.has(c));
	if (extra.length) regions.push([ _('Others'), extra ]);

	const refresh = () => {
		let n = 0;
		groups.forEach(g => {
			const k = g.codes.filter(c => boxes[c].checked).length;
			n += k;
			g.count.textContent = ' ' + _('%d of %d').format(k, g.codes.length);
		});
		sum.textContent = n == 1 ? _('1 country selected') : _('%d countries selected').format(n);
	};

	const node = E('div', {}, [ E('div', { 'class': 'gb-bar' }, [ search, sum ]) ]);
	regions.forEach(([ title, codes ]) => {
		codes = codes.slice().sort((a, b) => cname(a).localeCompare(cname(b), LANG));
		const count = E('span', { 'class': 'gb-n' });
		const labels = {};
		const grid = E('div', { 'class': 'gb-grid' }, codes.map(c => {
			boxes[c] = E('input', { 'type': 'checkbox', 'change': refresh });
			boxes[c].checked = selected.includes(c);
			return labels[c] = E('label', { 'title': nets[c] ? _('%s IPv4 and %s IPv6 networks').format(num(nets[c][0]), num(nets[c][1])) : '' },
				[ boxes[c], E('span', {}, [ '%s (%s)'.format(cname(c), c) ]) ]);
		}));
		const all = on => ev => { ev.preventDefault(); codes.forEach(c => { if (labels[c].style.display != 'none') boxes[c].checked = on; }); refresh(); };
		const det = E('details', { 'class': 'gb-region' }, [
			E('summary', {}, [ title, count ]),
			E('div', { 'class': 'gb-bar' }, [
				E('button', { 'class': 'btn cbi-button', 'click': all(true) }, [ _('All') ]),
				E('button', { 'class': 'btn cbi-button', 'click': all(false) }, [ _('None') ])
			]),
			grid
		]);
		groups.push({ codes, count, labels, det });
		node.appendChild(det);
	});
	search.addEventListener('input', () => {
		const q = search.value.trim().toLowerCase();
		groups.forEach(g => {
			let hits = 0;
			g.codes.forEach(c => {
				const hit = !q || c == q || cname(c).toLowerCase().includes(q);
				g.labels[c].style.display = hit ? '' : 'none';
				if (hit) hits++;
			});
			g.det.style.display = hits ? '' : 'none';
			g.det.open = !!q && hits > 0;
		});
	});
	refresh();
	return { node, value: () => Object.keys(boxes).filter(c => boxes[c].checked) };
}

return view.extend({
	handleSave: null, handleSaveApply: null, handleReset: null,

	load: function() {
		return Promise.all([ callStatus(), callConfig() ]);
	},

	fail: function(msg) {
		ui.addNotification(null, E('p', { 'class': 'gb-log' }, [ msg ]), 'danger');
	},

	updateStatus: function(s) {
		const stateText = !s.active ? _('Off: connections from all countries reach the firewall')
			: s.blocking ? _('Active: other countries are dropped') : _('Counting only: nothing is dropped');
		dom.content(this.elState, [
			E('p', {}, [ E('strong', {}, [ stateText ]) ]),
			E('p', {}, [ s.date ? _('Country lists of %s, %s IPv4 and %s IPv6 networks.').format(when(s.date), num(s.v4), num(s.v6)) : _('No country lists yet. Select the allowed countries under Settings.') ]),
			s.date && s.stale && s.job != 'running' ? E('p', { 'class': 'alert-message warning' }, [ _('The stored lists do not match the selected countries. Please update the lists.') ]) : ''
		]);
		dom.content(this.elCounters, s.active
			? table([ _('Connection attempts since the last loading'), _('Packets') ],
				s.counters.map(c => [ (COUNTERS[c.name] || c.name) + (c.chain == 'refuse' ? ' (' + (s.blocking ? _('dropped') : _('only counted')) + ')' : ''), num(c.packets) ]), 1)
			: '');
		this.btnPower.textContent = s.active ? _('Switch off') : _('Switch on');
		this.active = s.active;
		const busy = s.job == 'running';
		[ this.btnPower, this.btnUpdate, this.btnApply ].forEach(b => b.disabled = busy || this.readonly);
		this.elBusy.style.display = busy ? '' : 'none';
		if (this.waiting && !busy) {
			this.waiting = false;
			if (s.job == 'ok') {
				ui.addTimeLimitedNotification
					? ui.addTimeLimitedNotification(null, E('p', {}, [ _('Applied.') ]), 5000, 'info')
					: ui.addNotification(null, E('p', {}, [ _('Applied.') ]), 'info');
				this.refreshTop();
			}
			else this.fail(_('That did not work.') + '\n' + s.log);
		}
	},

	refreshStatus: function() { return callStatus().then(s => this.updateStatus(s)); },

	refreshTop: function() {
		return callTop(25).then(t => {
			dom.content(this.elTop, [
				E('p', {}, [ _('%s different sources in the last 24 hours. The 25 most frequent ones are shown.').format(num(t.total)) ]),
				E('div', { 'class': 'gb-two' }, [
					E('div', {}, [ E('h4', {}, [ _('Sources') ]), table([ _('Address'), _('Packets') ], t.senders.map(x => [ x.val, num(x.packets) ]), 1) ]),
					E('div', {}, [ E('h4', {}, [ _('Destination ports') ]), table([ _('Port'), _('Usual service'), _('Packets') ],
						t.ports.map(x => [ '%s %s'.format(x.proto, x.port), SERVICES[x.proto + ' ' + x.port] || '', num(x.packets) ]), 2) ])
				])
			]);
		});
	},

	started: function(r) {
		if (r.error) return this.fail(_(r.error));
		this.waiting = true;
		return this.refreshStatus();
	},

	power: function() {
		if (!this.active) return callAction('load').then(r => this.started(r));
		ui.showModal(_('Switch the GeoBlocker off?'), [
			E('p', {}, [ _('Connections from all countries will reach the firewall again. The filter comes back by itself at the next reboot or weekly list update.') ]),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, [ _('Cancel') ]), ' ',
				E('button', { 'class': 'btn cbi-button-negative', 'click': () => { ui.hideModal(); return callAction('off').then(r => r.error ? this.fail(_(r.error)) : this.refreshStatus()); } }, [ _('Switch off') ])
			])
		]);
	},

	apply: function() {
		const c = this.pick.value(), i = this.pickIpsec.value();
		if (!c.length) return this.fail(_('Select at least one allowed country.'));
		if (!portsValid(this.inTcp.value)) return this.fail(_('Please enter TCP ports as numbers or ranges, for example 113, 2000-2009.'));
		if (!portsValid(this.inUdp.value)) return this.fail(_('Please enter UDP ports as numbers or ranges, for example 113, 2000-2009.'));
		return callApply(c, i, this.inTcp.value, this.inUdp.value, this.inDev.value, this.inMode.value).then(r => this.started(r));
	},

	render: function([ s, c ]) {
		this.readonly = !L.hasViewPermission();
		this.elState = E('div'); this.elCounters = E('div'); this.elTop = E('div', {}, [ E('em', { 'class': 'spinning' }, [ _('Loading…') ]) ]);
		this.elBusy = E('span', { 'class': 'spinning' }, [ _('Being applied, this takes up to a minute.') ]);
		this.btnPower = E('button', { 'class': 'btn cbi-button', 'click': ui.createHandlerFn(this, 'power') });
		this.btnUpdate = E('button', { 'class': 'btn cbi-button', 'click': ui.createHandlerFn(this, () => callAction('update').then(r => this.started(r))) }, [ _('Update lists') ]);
		this.btnApply = E('button', { 'class': 'btn cbi-button cbi-button-apply', 'click': ui.createHandlerFn(this, 'apply') }, [ _('Save and apply') ]);
		this.pick = CountryPicker(c.countries, c.nets);
		this.pickIpsec = CountryPicker(c.ipsec, c.nets);
		this.inTcp = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'id': 'gb-tcp', 'value': c.tcp });
		this.inUdp = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'id': 'gb-udp', 'value': c.udp });
		this.inDev = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'id': 'gb-dev', 'value': c.devices.join(' '), 'placeholder': _('automatic') });
		this.inMode = E('select', { 'class': 'cbi-input-select', 'id': 'gb-mode' }, [
			E('option', { 'value': 'block' }, [ _('Drop') ]), E('option', { 'value': 'count' }, [ _('Only count') ]) ]);
		this.inMode.value = c.mode == 'block' ? 'block' : 'count';

		const ipIn = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'placeholder': _('IPv4 or IPv6'), 'aria-label': _('IP address') });
		const ipOut = E('span', { 'aria-live': 'polite' });
		const doCheck = () => callCheck(ipIn.value).then(r => {
			ipOut.textContent = r.error ? _(r.error) : '%s: %s'.format(r.ip, r.allowed ? _('allowed country') : _('not in an allowed country'));
		});
		const btnCheck = E('button', { 'class': 'btn cbi-button', 'click': ui.createHandlerFn(this, doCheck) }, [ _('Check') ]);
		ipIn.addEventListener('keydown', ev => { if (ev.key == 'Enter') btnCheck.click(); });

		const field = (id, title, el, help) => E('div', { 'class': 'cbi-value' }, [
			E('label', { 'class': 'cbi-value-title', 'for': id }, [ title ]),
			E('div', { 'class': 'cbi-value-field' }, [ el, E('div', { 'class': 'cbi-value-description' }, [ help ]) ])
		]);

		const tabs = E('div', {}, [
			E('div', { 'data-tab': 'status', 'data-tab-title': _('Overview') }, [
				E('div', { 'class': 'cbi-section' }, [ this.elState, E('div', { 'class': 'gb-bar' }, [ this.btnUpdate, this.btnPower ]), this.elCounters ]),
				E('div', { 'class': 'cbi-section' }, [ E('h3', {}, [ _('Check an address') ]), E('div', { 'class': 'gb-bar' }, [ ipIn, btnCheck, ipOut ]) ])
			]),
			E('div', { 'data-tab': 'top', 'data-tab-title': _('Rejected') }, [
				E('div', { 'class': 'cbi-section' }, [
					this.elTop,
					E('div', { 'class': 'gb-bar' }, [ E('button', { 'class': 'btn cbi-button', 'click': ui.createHandlerFn(this, 'refreshTop') }, [ _('Refresh') ]) ])
				])
			]),
			E('div', { 'data-tab': 'settings', 'data-tab-title': _('Settings') }, [
				E('div', { 'class': 'cbi-section' }, [
					field('gb-mode', _('Other countries'), this.inMode, _('With "Only count" you can try a change without locking anyone out.')),
					field('gb-tcp', _('TCP ports open worldwide'), this.inTcp, _('Ports on the target device for which the country does not matter. They still have to be opened in the firewall.')),
					field('gb-udp', _('UDP ports open worldwide'), this.inUdp, _('Numbers and ranges, separated by commas.')),
					field('gb-dev', _('Internet devices'), this.inDev, _('Devices the internet comes in on, separated by spaces. Empty: all devices of the firewall zone "wan".'))
				]),
				E('div', { 'class': 'cbi-section' }, [ E('h3', {}, [ _('Allowed countries') ]),
					E('p', {}, [ _('New connections from the internet are only accepted from these countries. Outbound connections are not affected.') ]), this.pick.node ]),
				E('div', { 'class': 'cbi-section' }, [ E('h3', {}, [ _('IPsec only from these countries') ]),
					E('p', {}, [ _('Without a selection the allowed countries apply to IPsec as well.') ]), this.pickIpsec.node ]),
				E('div', { 'class': 'cbi-page-actions' }, [ this.btnApply ])
			])
		]);

		const page = E('div', {}, [
			E('style', {}, [ CSS ]),
			E('h2', {}, [ _('GeoBlocker') ]),
			E('div', { 'class': 'cbi-map-descr' }, [ _('Filters new connections from the internet by country of origin before the firewall checks them.') ]),
			E('p', {}, [ this.elBusy ]),
			tabs
		]);
		ui.tabs.initTabGroup(tabs.childNodes);
		this.waiting = s.job == 'running';
		this.updateStatus(s);
		this.refreshTop();
		poll.add(() => this.refreshStatus(), 5);
		return page;
	}
});
