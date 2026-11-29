# Unit test suite for webui.be (AtbWebUI) incl. sensors.be layout API
# Run with standalone Berry interpreter from repository root:
#   berry -m tests:. tests/test_webui.be

import json
import string
import os
import math
import mock_tasmota
import gpio
import global
import webserver

print("--- atb-flow Berry Web UI Unit Tests ---")
var _pass = 0
var _fail = 0

def check(name, cond)
    if cond
        print("  PASS: " + name)
        _pass += 1
    else
        print("  FAIL: " + name)
        _fail += 1
    end
end

var test_cfg_path = "/tmp/test_atb_flow_webui_sensors.json"
var test_prof_path = "/tmp/test_atb_flow_webui_profile.json"
try os.remove(test_cfg_path) except .. end
try os.remove(test_prof_path) except .. end

import gateway
import sensors
import webui
var gw = gateway
var sm = sensors
gw.profile_path = test_prof_path
gw.profiles = {"1": {
    "current_pos_pct": 40.0, "i_stall_open_ma": 42.3, "i_stall_close_ma": 120.0,
    "t_close_ms": 2000, "t_open_total_ms": 1500, "t_hub_auf_ms": 1000.0, "t_hub_zu_ms": 1200.0, "t_touch_ms": 0
}}
sm.config_path = test_cfg_path
sm.config = sm._default_config()

def post(body)
    return webserver.dispatch(webserver.HTTP_POST, "/atb/data", {"plain": json.dump(body)})
end

# ---------------------------------------------------------------------------
print("\n[1] Driver registration & routes")
var ui = webui(gw, sm)
check("driver registered", global.tasmota._drivers.find(ui) != nil)
ui.web_add_handler()
check("GET /atb/data routed", webserver.dispatch(webserver.HTTP_GET, "/atb/data")['code'] == 200)
check("page serves the editor", string.find(webserver.dispatch(webserver.HTTP_GET, "/atb")['body'], "Save layout") >= 0)
check("unknown route 404", webserver.dispatch(webserver.HTTP_GET, "/nope")['code'] == 404)

# ---------------------------------------------------------------------------
print("\n[2] Layout save")
global.tasmota._sensors_json = json.dump({
    "DS18B20-1": {"Id": "3C01F0961234", "Temperature": 32.1},
    "DS18B20-2": {"Id": "3C01F0965678", "Temperature": 28.4}
})
var r = post({"action": "layout", "layout": {
    "vl": "3c01f0961234",
    "rl": {"1": "3C01F0965678"},
    "rooms": {"Bad": {"mac": "a4:c1:38:12:34:56", "channels": [1, 2], "target_temp": 23.5}}
}})
check("layout save OK", r['code'] == 200)
check("vl id normalized", sm.config["ds18b20"]["vl"]["id"] == "3C01F0961234")
check("rl mapped", sm.config["ds18b20"]["rl"]["1"]["id"] == "3C01F0965678")
check("room mac normalized", sm.config["rooms"]["Bad"]["mac"] == "A4C138123456")
check("room target stored", sm.config["rooms"]["Bad"]["target_temp"] == 23.5)
check("room defaults allow_cooling", sm.config["rooms"]["Bad"]["allow_cooling"] == true)
var f = open(test_cfg_path, "r")
var saved = json.load(f.read())
f.close()
check("layout persisted to json", saved["rooms"]["Bad"]["channels"][1] == 2)

sm.config["ds18b20"]["rl"]["1"]["offset"] = -0.12
r = post({"action": "layout", "layout": {"vl": "3C01F0961234", "rl": {"1": "3C01F0965678"},
    "rooms": {"Bad": {"mac": nil, "channels": [1], "target_temp": nil}, "Flur": {"channels": [2]}}}})
check("relayout OK", r['code'] == 200)
check("offset preserved for unchanged id", math.abs(sm.config["ds18b20"]["rl"]["1"]["offset"] + 0.12) < 0.001)
check("room without sensor allowed", sm.config["rooms"]["Bad"]["mac"] == nil)
check("room without target allowed", sm.config["rooms"]["Flur"]["target_temp"] == nil)

var st = sm.read_mapped()
check("read_mapped handles sensorless room", st["rooms"]["Bad"]["online"] == false)

# ---------------------------------------------------------------------------
print("\n[3] Layout validation")
var before = json.dump(sm.config)
check("duplicate channel rejected", post({"action": "layout", "layout": {"rooms": {"A": {"channels": [1]}, "B": {"channels": [1]}}}})['code'] == 400)
check("invalid channel rejected", post({"action": "layout", "layout": {"rooms": {"A": {"channels": [5]}}}})['code'] == 400)
check("invalid mac rejected", post({"action": "layout", "layout": {"rooms": {"A": {"mac": "123"}}}})['code'] == 400)
check("target out of range rejected", json.load(post({"action": "layout", "layout": {"rooms": {"A": {"target_temp": 40}}}})['body'])['error'] == "INVALID_TARGET_TEMP")
check("duplicate DS id rejected", post({"action": "layout", "layout": {"vl": "AA", "rl": {"1": "AA"}}})['code'] == 400)
check("invalid JSON rejected", webserver.dispatch(webserver.HTTP_POST, "/atb/data", {"plain": "{bad"})['code'] == 400)
check("unknown action rejected", post({"action": "foo", "ch": 1})['code'] == 400)
check("config unchanged after rejects", json.dump(sm.config) == before)

# ---------------------------------------------------------------------------
print("\n[4] Manual valve override")
check("invalid position rejected", post({"action": "override", "ch": 1, "pos": -5})['code'] == 400)
check("fractional position rejected", json.load(post({"action": "override", "ch": 1, "pos": 15.3})['body'])['error'] == "INVALID_POSITION")
var old_path = sm.config_path
sm.config_path = "/dev/null/atb-sensors.json"
check("write error returned to editor", post({"action": "layout", "layout": {}})['code'] == 500)
check("failed save leaves in-memory config intact", json.dump(sm.config) == before)
sm.config_path = old_path
r = post({"action": "override", "ch": 1, "pos": 70})
check("override starts move", r['code'] == 200 && gw.is_moving)
check("override stored", sm.config["circuits"]["1"]["override_pos"] == 70.0)
check("busy gateway rejected", json.load(post({"action": "override", "ch": 1, "pos": 10})['body'])['error'] == "BUSY")
global.tasmota.run_timers()
check("valve reached target", gw.profiles["1"]["current_pos_pct"] == 70.0)
check("uncalibrated channel rejected", json.load(post({"action": "override", "ch": 2, "pos": 10})['body'])['error'] == "NOT_CALIBRATED")
check("invalid channel rejected", post({"action": "override", "ch": 9, "pos": 10})['code'] == 400)
r = post({"action": "override_clear", "ch": 1})
check("override cleared", r['code'] == 200 && !sm.config["circuits"].contains("1"))
global.tasmota._wire._fail_read = true
check("I2C failure rejected", json.load(post({"action": "override", "ch": 1, "pos": 80})['body'])['error'] == "I2C_ERROR")
check("failed move does not update position", gw.profiles["1"]["current_pos_pct"] == 70.0)
global.tasmota._wire._fail_read = false
gw.cal_state["error"] = nil

# ---------------------------------------------------------------------------
print("\n[5] Main page valve positions & data API")
global.tasmota.web_buf = ""
ui.web_sensor()
check("main page shows valve 1 with room", string.find(global.tasmota.web_buf, "{s}Valve 1 Bad{m}70 %{e}") >= 0)
check("main page shows uncalibrated valve 2", string.find(global.tasmota.web_buf, "Valve 2 Flur{m}not calibrated") >= 0)
check("main page hides unused valve 3", string.find(global.tasmota.web_buf, "Valve 3") < 0)
var d = json.load(webserver.dispatch(webserver.HTTP_GET, "/atb/data")['body'])
check("api returns valve pos", d["valves"]["1"]["pos"] == 70.0)
check("api returns config", d["config"]["rooms"].contains("Flur"))
check("api returns live data", d["live"]["vl"]["temp"] == 32.1)

webserver.set_privileged(false)
check("unprivileged POST ignored", post({"action": "override_clear", "ch": 1})['body'] == "")
webserver.set_privileged(true)

try os.remove(test_cfg_path) except .. end
try os.remove(test_prof_path) except .. end

print(string.format("\n=== Results: %d passed, %d failed ===", _pass, _fail))
if _fail > 0
    raise 'test_failure', string.format("%d test(s) failed", _fail)
end
