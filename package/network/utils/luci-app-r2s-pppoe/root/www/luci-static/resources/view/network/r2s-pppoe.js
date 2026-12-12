'use strict';
'require view';
'require form';
'require fs';
'require uci';

function readTrim(path) {
	return fs.read(path).then(function(val) {
		return val ? val.trim() : null;
	}).catch(function() {
		return null;
	});
}

return view.extend({
	load: function() {
		return Promise.all([
			uci.load('network'),
			readTrim('/sys/class/net/eth0/queues/rx-0/rps_cpus'),
			readTrim('/sys/class/net/eth1/queues/rx-0/rps_cpus'),
			readTrim('/sys/module/pppoe/parameters/gro_stats'),
			readTrim('/sys/class/thermal/thermal_zone0/temp'),
			readTrim('/sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq')
		]);
	},

	render: function(data) {
		var eth0Rps = data[1] || _('n/a');
		var eth1Rps = data[2] || _('n/a');
		var groRaw = data[3];
		var tempRaw = data[4];
		var freqRaw = data[5];

		var groText = _('n/a');
		if (groRaw) {
			var parts = groRaw.split(/\s+/);
			var batches = parseInt(parts[0], 10);
			var segs = parseInt(parts[1], 10);
			if (!isNaN(batches) && !isNaN(segs)) {
				var mean = batches > 0 ? (segs / batches).toFixed(2) : '0.00';
				groText = '%d batches, %d segments (mean %s segs/batch)'.format(batches, segs, mean);
			}
		}

		var thermalText = _('n/a');
		if (tempRaw || freqRaw) {
			var pieces = [];
			if (freqRaw && !isNaN(parseInt(freqRaw, 10)))
				pieces.push('%d MHz'.format(Math.round(parseInt(freqRaw, 10) / 1000)));
			if (tempRaw && !isNaN(parseInt(tempRaw, 10)))
				pieces.push('%.1f °C'.format(parseInt(tempRaw, 10) / 1000));
			if (pieces.length)
				thermalText = pieces.join(' / ');
		}

		var m = new form.Map('network', _('NanoPi R2S PPPoE Tuning'),
			_('Select the Receive Packet Steering (RPS) profile for eth0 (WAN) and eth1 (LAN). Changes apply live on Save & Apply via packet_steering reload without rebooting.'));

		var s = m.section(form.TypedSection, 'globals', _('Packet Steering & Live Status'));
		s.anonymous = true;
		s.addremove = false;

		var o;

		o = s.option(form.DummyValue, '_active_rps', _('Active RPS Masks'));
		o.cfgvalue = function() {
			return 'eth0 (WAN): %s  |  eth1 (LAN): %s'.format(eth0Rps, eth1Rps);
		};

		o = s.option(form.DummyValue, '_gro_stats', _('PPPoE GRO Totals'));
		o.cfgvalue = function() {
			return groText;
		};

		o = s.option(form.DummyValue, '_cpu_status', _('CPU Frequency / Temp'));
		o.cfgvalue = function() {
			return thermalText;
		};

		o = s.option(form.ListValue, 'r2s_rps_profile', _('RPS Profile'),
			_('Active when Packet Steering is Enabled (1) and Steering Flows (RFS) is 0.'));
		o.default = 'split';
		o.rmempty = false;
		o.value('split', _('Split — WAN: 8 / LAN: 1 (Dedicated core per direction, recommended)'));
		o.value('shared', _('Shared — WAN: 9 / LAN: 9 (Shared forwarding cores, highest bidir total)'));
		o.value('friendly', _('FriendlyWrt — WAN: d / LAN: b (All non-IRQ cores, highest 1-stream DL)'));
		o.value('direct', _('Direct — WAN: 0 / LAN: 0 (Disable RPS)'));

		o = s.option(form.ListValue, 'r2s_usb_rx_ns', _('RTL8153B USB RX Aggregation'),
			_('Optional r8152 RX coalescing timer in nanoseconds. Applied on boot only (reboot required).'));
		o.default = '';
		o.rmempty = true;
		o.value('', _('Driver default'));
		o.value('15000', _('15000 ns (15 µs)'));
		o.value('30000', _('30000 ns (30 µs)'));
		o.value('60000', _('60000 ns (60 µs)'));
		o.value('85000', _('85000 ns (85 µs)'));

		return m.render();
	}
});
