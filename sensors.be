import json
import string
import math

class SensorManager
  static var BLE_ALIAS_MAX = 32
  static var DS18_ALIAS_MAX = 16
  static var BOOT_ALIAS_RETRY_MS = 5000
  static var BOOT_ALIAS_RETRIES = 12

  var config_path, config, max_age_s
  var _ble_last_seen, _ble_cache
  var _applied_ble_aliases, _applied_ds_aliases
  var _ble_alias_warned

  def init(config_path)
    self.config_path = (config_path != nil && config_path != "") ? str(config_path) : "sensors.json"
    self.max_age_s = 1200  # 20 min max-age check (cooling dew-point safety)
    self._ble_last_seen = {}
    self._ble_cache = {}
    self._applied_ble_aliases = {}
    self._applied_ds_aliases = {}
    self._ble_alias_warned = false
    self.config = self._default_config()
    self._load_config()

    tasmota.add_cmd('SensorScan',      /cmd, idx, payload -> self.cmd_sensor_scan())
    tasmota.add_cmd('SensorMap',       /cmd, idx, payload -> self.cmd_sensor_map(payload))
    tasmota.add_cmd('SensorWaterbath', /cmd, idx, payload -> self.cmd_sensor_waterbath(payload))
    tasmota.add_cmd('SensorStatus',    /cmd, idx, payload -> self.cmd_sensor_status())

    # tasmota32s3-bluetooth.bin (USE_BLE_ESP32 / xsns_62_esp32_mi_ble.ino) publishes BLE
    # sensors via TELE/SENSOR rule events rather than tasmota.read_sensors() (FUNC_JSON_APPEND).
    # The sensor name key varies per device and map iteration order is not stable, but every
    # SENSOR payload starts with a "Time" key, so a single-key rule fires for all of them.
    try
      tasmota.add_rule("Time", /val, trig, payload -> self._on_ble_rule(payload), "atb_sensors_tele")
    except ..
    end

    # DS18x20 aliases are RAM-only, and the BLE driver initializes only after
    # WiFi connects; retry until its alias API becomes available.
    try
      tasmota.set_timer(self.BOOT_ALIAS_RETRY_MS, / -> self._boot_aliases(self.BOOT_ALIAS_RETRIES))
    except ..
    end
  end

  def _boot_aliases(remaining)
    self._apply_ds18_aliases()
    if self._apply_ble_aliases()
      return
    end
    if remaining <= 0
      if !self._ble_alias_warned
        log("SENS: BLE aliases not applied; BLEAlias/MI32 unavailable or sensor not discovered", 2)
        self._ble_alias_warned = true
      end
      return
    end
    tasmota.set_timer(self.BOOT_ALIAS_RETRY_MS, / -> self._boot_aliases(remaining - 1))
  end

  # Alias names are used as Tasmota JSON keys and MQTT fragments, so keep them
  # free of command separators and truncate to the driver's buffer size.
  def _alias_name(name, max_len)
    var s = str(name)
    for bad : [" ", ",", "=", ";", "\"", "\\", "\n", "\r"]
      s = string.replace(s, bad, "_")
    end
    if size(s) > max_len
      s = s[0..max_len-1]
    end
    return s
  end

  def _room_of_channel(ch)
    for room : self.config["rooms"].keys()
      if self.config["rooms"][room].find("channels", []).find(ch) != nil
        return room
      end
    end
    return nil
  end

  # The legacy BLE driver exposes BLEAlias; the MI32 driver selected by
  # USE_MI_EXT_GUI does not and uses per-slot names instead.
  def _ble_alias_available()
    var res = tasmota.cmd("BLEAlias", true)
    return self._is_map(res) && !res.contains("Command")
  end

  # MI32 names persist in /mi32cfg, so only names that differ are rewritten.
  # Result: {MAC: {"slot": slot, "name": name}} or nil without the MI32 Berry module.
  def _mi32_devices()
    var devices = nil
    try
      import MI32
      devices = {}
      var count = MI32.devices()
      var slot = 0
      while slot < count
        var mac = MI32.get_MAC(slot)
        if mac != nil
          devices[mac.tohex()] = {"slot": slot, "name": str(MI32.get_name(slot))}
        end
        slot += 1
      end
    except ..
      devices = nil
    end
    return devices
  end

  # MI32Name/MI32Cfg are only dispatched after MI32Init marks the driver ready.
  # MI32Option0 without payload is a read-only readiness probe.
  def _mi32_ready()
    var res = tasmota.cmd("MI32Option0", true)
    return self._is_map(res) && !res.contains("Command")
  end

  def _apply_mi32_aliases(wanted)
    var devices = self._mi32_devices()
    if devices == nil || !self._mi32_ready()
      return false
    end
    if size(devices) == 0
      return size(wanted) == 0
    end

    var changed = false
    for mac : wanted.keys()
      var dev = devices.find(mac)
      if dev == nil || dev["name"] == wanted[mac] continue end
      tasmota.cmd(string.format("MI32Name%d %s", dev["slot"], wanted[mac]), true)
      changed = true
    end
    # Drop names this app applied earlier for sensors no longer assigned to a room.
    for mac : self._applied_ble_aliases.keys()
      if wanted.contains(mac) continue end
      var dev = devices.find(mac)
      if dev == nil || dev["name"] != self._applied_ble_aliases[mac] continue end
      tasmota.cmd(string.format("MI32Name%d", dev["slot"]), true)
      changed = true
    end
    if changed
      tasmota.cmd("MI32Cfg", true)
    end
    return true
  end

  def _apply_ble_aliases()
    var wanted = {}
    for room : self.config["rooms"].keys()
      var mac = self.config["rooms"][room].find("mac")
      if mac == nil || mac == "" continue end
      wanted[mac] = self._alias_name(room, self.BLE_ALIAS_MAX)
    end

    var applied = false
    if self._ble_alias_available()
      # Drop aliases this app applied earlier for sensors no longer assigned to a room.
      for mac : self._applied_ble_aliases.keys()
        if !wanted.contains(mac)
          tasmota.cmd("BLEAlias " + mac, true)
        end
      end
      for mac : wanted.keys()
        tasmota.cmd("BLEAlias " + mac + "=" + wanted[mac], true)
      end
      applied = true
    else
      applied = self._apply_mi32_aliases(wanted)
    end
    self._applied_ble_aliases = wanted
    return applied
  end

  # DS18Alias needs the full 16 hex character ROM id. The sensor JSON only has
  # the 12 character serial, so take the full id from the alias listing itself,
  # matching it by the sensor name reported in read_sensors().
  def _apply_ds18_aliases()
    var listing = tasmota.cmd("DS18Alias", true)
    if !self._is_map(listing) || listing.contains("Command")
      log("SENS: DS18Alias unavailable; build firmware with DS18x20_USE_ID_ALIAS", 2)
      return
    end

    var cfg = self.config["ds18b20"]
    var wanted = {}
    if cfg["vl"] != nil && cfg["vl"].contains("id")
      wanted[cfg["vl"]["id"]] = "Vorlauf"
    end
    for ch : cfg["rl"].keys()
      var entry = cfg["rl"][ch]
      if entry == nil || !entry.contains("id") continue end
      var room = self._room_of_channel(int(ch))
      var name = room != nil ? string.format("RL%s_%s", ch, room) : "RL" + str(ch)
      wanted[entry["id"]] = self._alias_name(name, self.DS18_ALIAS_MAX)
    end

    var raw_ds = self.read_raw()["ds18b20"]
    var resolved = {}
    for sid : wanted.keys()
      if !raw_ds.contains(sid) continue end
      var item = listing.find(raw_ds[sid]["key"])
      if self._is_map(item) && item.find("Id") != nil
        resolved[sid] = item["Id"]
      end
    end

    # Drop aliases this app applied earlier for sensors no longer mapped.
    for sid : self._applied_ds_aliases.keys()
      if !wanted.contains(sid)
        tasmota.cmd(string.format("DS18Alias %s,0", self._applied_ds_aliases[sid]), true)
        self._applied_ds_aliases.remove(sid)
      end
    end
    for sid : resolved.keys()
      tasmota.cmd(string.format("DS18Alias %s,%s", resolved[sid], wanted[sid]), true)
      self._applied_ds_aliases[sid] = resolved[sid]
    end
  end

  def apply_aliases()
    self._apply_ble_aliases()
    self._apply_ds18_aliases()
  end

  def _default_config()
    return {
      "ds18b20": {"vl": nil, "rl": {}},
      "rooms": {},
      "circuits": {}
    }
  end

  def _is_map(v)
    return type(v) == 'instance' && classname(v) == 'map'
  end

  def _round2(val)
    if val == nil return nil end
    var v = real(val)
    if v >= 0.0
      return math.floor(v * 100.0 + 0.5) / 100.0
    end
    return -math.floor((-v) * 100.0 + 0.5) / 100.0
  end

  def normalize_id(raw_id)
    if raw_id == nil return "" end
    var s = string.toupper(str(raw_id))
    s = string.replace(s, ":", "")
    s = string.replace(s, "-", "")
    s = string.replace(s, " ", "")
    return s
  end

  def calc_dew_point(temp_c, hum_pct)
    if temp_c == nil || hum_pct == nil return nil end
    var t = real(temp_c)
    var rh = real(hum_pct)
    if rh <= 0.0 || rh > 100.0 return nil end
    # Magnus formula: a = 17.62, b = 243.12 degC
    var a = 17.62
    var b = 243.12
    var gamma = math.log(rh / 100.0) + (a * t) / (b + t)
    if (a - gamma) == 0.0 return nil end
    return self._round2((b * gamma) / (a - gamma))
  end

  def _load_config()
    try
      var f = open(self.config_path, 'r')
      var raw = f.read()
      f.close()
      var data = json.load(raw)
      if data != nil && type(data) == 'instance' && classname(data) == 'map'
        var cfg = self._default_config()
        if data.contains("ds18b20") && type(data["ds18b20"]) == 'instance' && classname(data["ds18b20"]) == 'map'
          var ds = data["ds18b20"]
          if ds.contains("vl") && ds["vl"] != nil
            cfg["ds18b20"]["vl"] = ds["vl"]
          end
          if ds.contains("rl") && type(ds["rl"]) == 'instance' && classname(ds["rl"]) == 'map'
            cfg["ds18b20"]["rl"] = ds["rl"]
          end
        end
        if data.contains("rooms") && type(data["rooms"]) == 'instance' && classname(data["rooms"]) == 'map'
          cfg["rooms"] = data["rooms"]
        end
        if data.contains("circuits") && self._is_map(data["circuits"])
          cfg["circuits"] = data["circuits"]
        end
        self.config = cfg
      end
    except ..
      self.config = self._default_config()
    end
  end

  def _save_config(config)
    if config == nil config = self.config end
    var f = nil
    try
      var encoded = json.dump(config)
      f = open(self.config_path, 'w')
      f.write(encoded)
      f.close()
      return true
    except .. as e, msg
      if f != nil f.close() end
      log(string.format("SENS: Failed to save %s [%s]: %s", self.config_path, str(e), str(msg)), 1)
      return false
    end
  end

  def _now_local_epoch()
    try
      var rtc = tasmota.rtc()
      if rtc != nil && type(rtc) == 'instance' && classname(rtc) == 'map'
        # MI32 MIBLEsensors[].lastTime uses Rtc.local_time
        if rtc.contains("local") && int(rtc["local"]) > 1000000000
          return int(rtc["local"])
        end
        if rtc.contains("utc") && int(rtc["utc"]) > 1000000000
          return int(rtc["utc"])
        end
      end
    except ..
    end
    return nil
  end

  def _ble_age_s(mac, pkt_time)
    var now_local = self._now_local_epoch()
    if now_local != nil && pkt_time != nil && int(pkt_time) > 1000000000
      var age = now_local - int(pkt_time)
      if age < 0 age = 0 end
      return age
    end
    # Fallback for USE_BLE_ESP32 (no per-sensor epoch Time in JSON) or missing RTC
    var now_ms = tasmota.millis()
    if self._ble_last_seen.contains(mac)
      var diff_s = int((now_ms - self._ble_last_seen[mac]) / 1000)
      if diff_s < 0 diff_s = 0 end
      return diff_s
    end
    return nil
  end

  def _extract_ble_entry(k, v)
    var mac_raw = nil
    if v.contains("MAC")
      mac_raw = v["MAC"]
    elif v.contains("mac")
      mac_raw = v["mac"]
    end
    if mac_raw == nil return nil end
    var mac = self.normalize_id(mac_raw)
    if mac == "" return nil end

    var temp = v.contains("Temperature") && v["Temperature"] != nil ? real(v["Temperature"]) : nil
    var hum  = v.contains("Humidity")    && v["Humidity"] != nil    ? real(v["Humidity"])    : nil
    var dp   = v.contains("DewPoint")    && v["DewPoint"] != nil    ? real(v["DewPoint"])    : self.calc_dew_point(temp, hum)
    var bat  = v.contains("Battery")     && v["Battery"] != nil     ? int(v["Battery"])      : nil
    var rssi = v.contains("RSSI")        && v["RSSI"] != nil        ? int(v["RSSI"])         : nil
    var pkt_t = v.contains("Time")       && v["Time"] != nil        ? int(v["Time"])         : nil

    return {
      "key": k,
      "mac": mac,
      "temp": temp,
      "hum": hum,
      "dew_point": dp,
      "battery": bat,
      "rssi": rssi,
      "time": pkt_t
    }
  end

  # BLE driver status messages also carry a MAC but no readings; only cache entries
  # with a measurement so they neither overwrite valid data nor show up as sensors.
  def _ingest_ble_entry(k, v, now_ms)
    var entry = self._extract_ble_entry(k, v)
    if entry == nil || (entry["temp"] == nil && entry["hum"] == nil) return nil end
    self._ble_last_seen[entry["mac"]] = now_ms
    self._ble_cache[entry["mac"]] = entry
    return entry
  end

  def _on_ble_rule(payload)
    if !self._is_map(payload) return end
    var now_ms = tasmota.millis()
    for k : payload.keys()
      var v = payload[k]
      if !self._is_map(v) continue end
      self._ingest_ble_entry(k, v, now_ms)
    end
  end

  def read_raw()
    var ds = {}
    var ble = {}
    for mac : self._ble_cache.keys()
      ble[mac] = self._ble_cache[mac]
    end

    var raw_str = nil
    try
      raw_str = tasmota.read_sensors()
    except .. as e, msg
      log(string.format("SENS: read_sensors failed [%s]: %s", str(e), str(msg)), 1)
      return {"ds18b20": ds, "ble": ble}
    end
    if raw_str == nil || raw_str == ""
      return {"ds18b20": ds, "ble": ble}
    end
    var data = json.load(raw_str)
    if data == nil || type(data) != 'instance' || classname(data) != 'map'
      return {"ds18b20": ds, "ble": ble}
    end

    var now_ms = tasmota.millis()
    for k : data.keys()
      var v = data[k]
      if type(v) != 'instance' || classname(v) != 'map'
        continue
      end

      # DS18B20 aliases replace the JSON key ("Vorlauf", "RL1_DG2", ...),
      # so identify 1-Wire entries by Id/Temperature rather than the key prefix.
      if v.contains("Id") && v.contains("Temperature") && !v.contains("MAC")
        var sid = self.normalize_id(v["Id"])
        if sid != "" && v["Temperature"] != nil
          ds[sid] = {
            "key": k,
            "id": sid,
            "temp": real(v["Temperature"])
          }
        end
        continue
      end

      # MI32 BLE entries when !USE_BLE_ESP32 (xsns_62_esp32_mi.ino includes them in read_sensors)
      var entry = self._ingest_ble_entry(k, v, now_ms)
      if entry != nil
        ble[entry["mac"]] = entry
      end
    end

    return {"ds18b20": ds, "ble": ble}
  end

  def _find_ds_role(sid)
    var ds_cfg = self.config["ds18b20"]
    if ds_cfg["vl"] != nil && ds_cfg["vl"].contains("id") && ds_cfg["vl"]["id"] == sid
      return "vl"
    end
    for ch : ds_cfg["rl"].keys()
      var entry = ds_cfg["rl"][ch]
      if entry != nil && entry.contains("id") && entry["id"] == sid
        return "rl_" + str(ch)
      end
    end
    return nil
  end

  def _find_ble_room(mac)
    for rname : self.config["rooms"].keys()
      var r = self.config["rooms"][rname]
      if r != nil && r.find("mac") != nil && r["mac"] == mac
        return rname
      end
    end
    return nil
  end

  def cmd_sensor_scan()
    var raw = self.read_raw()
    var ds_list = []
    for sid : raw["ds18b20"].keys()
      var item = raw["ds18b20"][sid]
      ds_list.push({
        "id": sid,
        "key": item["key"],
        "temp": self._round2(item["temp"]),
        "role": self._find_ds_role(sid)
      })
    end

    var ble_list = []
    for mac : raw["ble"].keys()
      var item = raw["ble"][mac]
      ble_list.push({
        "mac": mac,
        "key": item["key"],
        "temp": item["temp"] != nil ? self._round2(item["temp"]) : nil,
        "hum": item["hum"] != nil ? self._round2(item["hum"]) : nil,
        "dew_point": item["dew_point"],
        "battery": item["battery"],
        "rssi": item["rssi"],
        "room": self._find_ble_room(mac)
      })
    end

    tasmota.resp_cmnd(json.dump({
      "SensorScan": {
        "ds18b20": ds_list,
        "ble": ble_list
      }
    }))
  end

  def cmd_sensor_map(payload)
    if payload == nil || payload == ""
      tasmota.resp_cmnd(json.dump({"SensorMap": self.config}))
      return
    end
    var p = json.load(payload)
    if p == nil || type(p) != 'instance' || classname(p) != 'map'
      tasmota.resp_cmnd(json.dump({"error": "INVALID_ARGS"}))
      return
    end

    var changed = false

    # Map Vorlauf DS18B20: {"vl": "3C01F0961234", "offset": 0.0}
    if p.contains("vl")
      if p["vl"] == nil || str(p["vl"]) == ""
        self.config["ds18b20"]["vl"] = nil
      else
        var vl_id = self.normalize_id(p["vl"])
        if vl_id == ""
          tasmota.resp_cmnd(json.dump({"error": "INVALID_ID"}))
          return
        end
        var offset = 0.0
        if p.contains("offset") && p["offset"] != nil
          offset = real(p["offset"])
        elif self.config["ds18b20"]["vl"] != nil && self.config["ds18b20"]["vl"]["id"] == vl_id
          offset = real(self.config["ds18b20"]["vl"]["offset"])
        end
        self.config["ds18b20"]["vl"] = {"id": vl_id, "offset": self._round2(offset)}
      end
      changed = true
    end

    # Map Ruecklauf DS18B20: {"ch": 1, "id": "3C01F0965678", "offset": -0.12}
    if p.contains("ch") && p.contains("id")
      var ch = int(p["ch"])
      if ch < 1 || ch > 4
        tasmota.resp_cmnd(json.dump({"error": "INVALID_CHANNEL"}))
        return
      end
      var ch_key = str(ch)
      var rl_id = self.normalize_id(p["id"])
      if rl_id == ""
        tasmota.resp_cmnd(json.dump({"error": "INVALID_ID"}))
        return
      end
      var offset = 0.0
      if p.contains("offset") && p["offset"] != nil
        offset = real(p["offset"])
      elif self.config["ds18b20"]["rl"].contains(ch_key) && self.config["ds18b20"]["rl"][ch_key]["id"] == rl_id
        offset = real(self.config["ds18b20"]["rl"][ch_key]["offset"])
      end
      self.config["ds18b20"]["rl"][ch_key] = {"id": rl_id, "offset": self._round2(offset)}
      changed = true
    end

    # Delete Ruecklauf channel mapping: {"delete_ch": 1}
    if p.contains("delete_ch")
      var dch_key = str(int(p["delete_ch"]))
      if self.config["ds18b20"]["rl"].contains(dch_key)
        self.config["ds18b20"]["rl"].remove(dch_key)
        changed = true
      end
    end

    # Map BLE room sensor: {"room": "wohnzimmer", "mac": "A4:C1:38:12:34:56", "channels": [1,2], "allow_cooling": true, "host_hkv": false}
    if p.contains("room")
      var rname = str(p["room"])
      if rname == ""
        tasmota.resp_cmnd(json.dump({"error": "INVALID_ROOM"}))
        return
      end
      var existing = self.config["rooms"].contains(rname) ? self.config["rooms"][rname] : nil
      var mac = nil
      if p.contains("mac") && p["mac"] != nil
        mac = self.normalize_id(p["mac"])
      elif existing != nil && existing.contains("mac")
        mac = existing["mac"]
      end
      if mac == nil || size(mac) != 12
        tasmota.resp_cmnd(json.dump({"error": "INVALID_MAC"}))
        return
      end
      var channels = (existing != nil && existing.contains("channels")) ? existing["channels"] : []
      if p.contains("channels") && type(p["channels"]) == 'instance' && classname(p["channels"]) == 'list'
        channels = p["channels"]
      end
      var allow_cooling = (existing != nil && existing.contains("allow_cooling")) ? existing["allow_cooling"] : true
      if p.contains("allow_cooling")
        allow_cooling = bool(p["allow_cooling"])
      end
      var host_hkv = (existing != nil && existing.contains("host_hkv")) ? existing["host_hkv"] : false
      if p.contains("host_hkv")
        host_hkv = bool(p["host_hkv"])
      end
      var target_temp = existing != nil ? existing.find("target_temp") : nil
      self.config["rooms"][rname] = {
        "mac": mac,
        "channels": channels,
        "allow_cooling": allow_cooling,
        "host_hkv": host_hkv,
        "target_temp": target_temp
      }
      changed = true
    end

    # Delete room mapping: {"delete_room": "wohnzimmer"}
    if p.contains("delete_room")
      var dr = str(p["delete_room"])
      if self.config["rooms"].contains(dr)
        self.config["rooms"].remove(dr)
        changed = true
      end
    end

    if !changed
      tasmota.resp_cmnd(json.dump({"error": "INVALID_ARGS"}))
      return
    end

    if !self._save_config()
      tasmota.resp_cmnd(json.dump({"error": "SAVE_FAILED"}))
      return
    end
    self.apply_aliases()
    tasmota.resp_cmnd(json.dump({"SensorMap": {"status": "OK", "config": self.config}}))
  end

  def cmd_sensor_waterbath(payload)
    var ref_temp = nil
    if payload != nil && payload != ""
      var p = json.load(payload)
      if p != nil && type(p) == 'instance' && classname(p) == 'map' && p.contains("ref_temp")
        ref_temp = real(p["ref_temp"])
      else
        ref_temp = real(payload)
      end
    end

    var raw = self.read_raw()["ds18b20"]
    var entries = []
    var ds_cfg = self.config["ds18b20"]

    if ds_cfg["vl"] != nil && ds_cfg["vl"].contains("id")
      var vid = ds_cfg["vl"]["id"]
      if raw.contains(vid)
        entries.push({"role": "vl", "cfg": ds_cfg["vl"], "raw": raw[vid]["temp"]})
      end
    end
    for ch : ds_cfg["rl"].keys()
      var rcfg = ds_cfg["rl"][ch]
      if rcfg != nil && rcfg.contains("id") && raw.contains(rcfg["id"])
        entries.push({"role": "rl_" + str(ch), "cfg": rcfg, "raw": raw[rcfg["id"]]["temp"]})
      end
    end

    if size(entries) == 0
      tasmota.resp_cmnd(json.dump({"error": "NO_MAPPED_SENSORS_ONLINE"}))
      return
    end

    if ref_temp == nil
      var sum_t = 0.0
      for e : entries
        sum_t += e["raw"]
      end
      ref_temp = sum_t / real(size(entries))
    end
    ref_temp = self._round2(ref_temp)

    var results = {}
    for e : entries
      var off = self._round2(ref_temp - e["raw"])
      e["cfg"]["offset"] = off
      results[e["role"]] = {
        "id": e["cfg"]["id"],
        "raw_temp": self._round2(e["raw"]),
        "offset": off
      }
    end

    self._save_config()
    tasmota.resp_cmnd(json.dump({
      "SensorWaterbath": {
        "status": "OK",
        "ref_temp": ref_temp,
        "sensors": results
      }
    }))
  end

  def read_mapped()
    var raw = self.read_raw()
    var ds_raw = raw["ds18b20"]
    var ble_raw = raw["ble"]
    var ds_cfg = self.config["ds18b20"]

    var vl_out = nil
    var vl_temp = nil
    var mapped_ds_ids = {}

    if ds_cfg["vl"] != nil && ds_cfg["vl"].contains("id")
      var vid = ds_cfg["vl"]["id"]
      var voff = real(ds_cfg["vl"]["offset"])
      mapped_ds_ids[vid] = true
      if ds_raw.contains(vid)
        var r = ds_raw[vid]["temp"]
        vl_temp = self._round2(r + voff)
        vl_out = {
          "id": vid,
          "raw_temp": self._round2(r),
          "offset": voff,
          "temp": vl_temp,
          "online": true
        }
      else
        vl_out = {"id": vid, "offset": voff, "temp": nil, "online": false}
      end
    end

    var rl_out = {}
    for ch : ds_cfg["rl"].keys()
      var rcfg = ds_cfg["rl"][ch]
      var rid = rcfg["id"]
      var roff = real(rcfg["offset"])
      mapped_ds_ids[rid] = true
      if ds_raw.contains(rid)
        var r = ds_raw[rid]["temp"]
        var t = self._round2(r + roff)
        var dt = (vl_temp != nil) ? self._round2(vl_temp - t) : nil
        rl_out[ch] = {
          "id": rid,
          "raw_temp": self._round2(r),
          "offset": roff,
          "temp": t,
          "delta_t": dt,
          "online": true
        }
      else
        rl_out[ch] = {"id": rid, "offset": roff, "temp": nil, "delta_t": nil, "online": false}
      end
    end

    var unmapped_ds = []
    for sid : ds_raw.keys()
      if !mapped_ds_ids.contains(sid)
        unmapped_ds.push({"id": sid, "temp": self._round2(ds_raw[sid]["temp"])})
      end
    end

    var rooms_out = {}
    var mapped_macs = {}
    for rname : self.config["rooms"].keys()
      var rcfg = self.config["rooms"][rname]
      var mac = rcfg.find("mac")
      if mac != nil mapped_macs[mac] = true end
      if mac != nil && ble_raw.contains(mac)
        var b = ble_raw[mac]
        var age = self._ble_age_s(mac, b["time"])
        var stale = (age != nil) ? (age > self.max_age_s) : false
        rooms_out[rname] = {
          "mac": mac,
          "temp": b["temp"] != nil ? self._round2(b["temp"]) : nil,
          "hum": b["hum"] != nil ? self._round2(b["hum"]) : nil,
          "dew_point": b["dew_point"],
          "battery": b["battery"],
          "rssi": b["rssi"],
          "age_s": age,
          "stale": stale,
          "online": !stale && b["temp"] != nil,
          "channels": rcfg["channels"],
          "allow_cooling": rcfg["allow_cooling"],
          "host_hkv": rcfg["host_hkv"],
          "target_temp": rcfg.find("target_temp")
        }
      else
        rooms_out[rname] = {
          "mac": mac,
          "temp": nil,
          "hum": nil,
          "dew_point": nil,
          "battery": nil,
          "rssi": nil,
          "age_s": nil,
          "stale": true,
          "online": false,
          "channels": rcfg["channels"],
          "allow_cooling": rcfg["allow_cooling"],
          "host_hkv": rcfg["host_hkv"],
          "target_temp": rcfg.find("target_temp")
        }
      end
    end

    var unmapped_ble = []
    for mac : ble_raw.keys()
      if !mapped_macs.contains(mac)
        var b = ble_raw[mac]
        unmapped_ble.push({
          "mac": mac,
          "key": b["key"],
          "rssi": b["rssi"],
          "temp": b["temp"] != nil ? self._round2(b["temp"]) : nil,
          "hum": b["hum"] != nil ? self._round2(b["hum"]) : nil
        })
      end
    end

    return {
      "vl": vl_out,
      "rl": rl_out,
      "rooms": rooms_out,
      "unmapped_ds18b20": unmapped_ds,
      "unmapped_ble": unmapped_ble
    }
  end

  # -------------------------------------------------------------------------
  # Web UI layout (whole-config replace) & manual valve overrides
  # -------------------------------------------------------------------------

  def _ds_entry(old_entry, raw_id)
    var sid = self.normalize_id(raw_id)
    if sid == "" return nil end
    var offset = 0.0
    if old_entry != nil && old_entry["id"] == sid
      offset = real(old_entry["offset"])
    end
    return {"id": sid, "offset": self._round2(offset)}
  end

  # layout: {"vl": id|nil, "rl": {"1": id}, "rooms": {name: {"mac", "channels", "target_temp", "allow_cooling", "host_hkv"}}}
  # Returns nil on success, otherwise an error code string. Calibration offsets of unchanged sensor IDs are kept.
  def set_layout(layout)
    if !self._is_map(layout) return "INVALID_ARGS" end
    var old_ds = self.config["ds18b20"]
    var ds = {"vl": nil, "rl": {}}
    var used_ids = {}

    var vl = layout.find("vl")
    if vl != nil && str(vl) != ""
      ds["vl"] = self._ds_entry(old_ds["vl"], vl)
      if ds["vl"] == nil return "INVALID_ID" end
      used_ids[ds["vl"]["id"]] = true
    end

    var rl = layout.find("rl", {})
    if !self._is_map(rl) return "INVALID_ARGS" end
    for k : rl.keys()
      var ch = int(k)
      if str(ch) != k || ch < 1 || ch > 4 return "INVALID_CHANNEL" end
      if rl[k] == nil || str(rl[k]) == "" continue end
      var entry = self._ds_entry(old_ds["rl"].find(str(ch)), rl[k])
      if entry == nil return "INVALID_ID" end
      if used_ids.contains(entry["id"]) return "DUPLICATE_ID" end
      used_ids[entry["id"]] = true
      ds["rl"][str(ch)] = entry
    end

    var rooms_in = layout.find("rooms", {})
    if !self._is_map(rooms_in) return "INVALID_ARGS" end
    var rooms = {}
    var used_macs = {}
    var used_chs = {}
    for name : rooms_in.keys()
      var rname = str(name)
      if rname == "" || size(rname) > 32 return "INVALID_ROOM" end
      var r = rooms_in[name]
      if !self._is_map(r) return "INVALID_ROOM" end

      var mac = nil
      if r.find("mac") != nil && str(r["mac"]) != ""
        mac = self.normalize_id(r["mac"])
        if size(mac) != 12 return "INVALID_MAC" end
        if used_macs.contains(mac) return "DUPLICATE_MAC" end
        used_macs[mac] = true
      end

      var channels = []
      var chs_in = r.find("channels", [])
      if type(chs_in) != 'instance' || classname(chs_in) != 'list' return "INVALID_CHANNEL" end
      for c : chs_in
        var ch = int(c)
        if type(c) != "int" || ch < 1 || ch > 4 return "INVALID_CHANNEL" end
        if used_chs.contains(ch) return "DUPLICATE_CHANNEL" end
        used_chs[ch] = true
        channels.push(ch)
      end

      var target = nil
      if r.find("target_temp") != nil
        var value = r["target_temp"]
        if (type(value) != "int" && type(value) != "real") || !(value >= 5 && value <= 30)
          return "INVALID_TARGET_TEMP"
        end
        target = self._round2(value)
      end

      var old_room = self.config["rooms"].find(rname)
      var allow_cooling = old_room != nil ? old_room.find("allow_cooling", true) : true
      var host_hkv = old_room != nil ? old_room.find("host_hkv", false) : false
      rooms[rname] = {
        "mac": mac,
        "channels": channels,
        "allow_cooling": bool(r.find("allow_cooling", allow_cooling)),
        "host_hkv": bool(r.find("host_hkv", host_hkv)),
        "target_temp": target
      }
    end

    var err = self._commit_config({"ds18b20": ds, "rooms": rooms, "circuits": self.config["circuits"]})
    if err == nil self.apply_aliases() end
    return err
  end

  def _commit_config(config)
    if !self._save_config(config) return "SAVE_FAILED" end
    self.config = config
    return nil
  end

  # Clearing the override removes the label without moving the valve.
  def set_override(ch, pos)
    var ch_key = str(ch)
    var existing = self.config["circuits"]
    var circuits = {}
    for key : existing.keys()
      if key != ch_key circuits[key] = existing[key] end
    end
    if pos != nil circuits[ch_key] = {"override_pos": int(pos)} end
    return self._commit_config({"ds18b20": self.config["ds18b20"], "rooms": self.config["rooms"], "circuits": circuits})
  end

  def cmd_sensor_status()
    tasmota.resp_cmnd(json.dump({"SensorStatus": self.read_mapped()}))
  end
end

return SensorManager()
