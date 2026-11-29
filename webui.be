import json
import string
import webserver

# Tasmota web UI driver:
#  - Main page: live valve positions per heat circuit (web_sensor)
#  - /atb: graphical heat circuit / room layout editor (atb_flow.html)
#  - /atb/data: GET live data + layout, POST layout/target/valve override
class AtbWebUI
  static var CHANNELS = [1, 2, 3, 4]
  static var HTML_PATH = "atb_flow.html"
  static var CHUNK_SIZE = 1024

  var gw, sens

  def init(gw, sens)
    self.gw = gw
    self.sens = sens
    tasmota.add_driver(self)
  end

  def web_add_handler()
    webserver.on("/atb", / -> self.page_main(), webserver.HTTP_GET)
    webserver.on("/atb/data", / -> self.api_get(), webserver.HTTP_GET)
    webserver.on("/atb/data", / -> self.api_post(), webserver.HTTP_POST)
  end

  def web_add_main_button()
    webserver.content_send("<p></p><form action='atb' method='get'><button>ATB-Flow Circuits &amp; Rooms</button></form>")
  end

  def _room_of(ch)
    var rooms = self.sens.config["rooms"]
    for name : rooms.keys()
      if rooms[name].find("channels", []).find(ch) != nil return name end
    end
    return nil
  end

  # Valve positions are whole percent, both in the API and on the main page.
  def _pos_int(v)
    if v == nil return nil end
    return int(real(v) + 0.5)
  end

  def _valve_label(ch)
    var prof = self.gw.profiles.find(str(ch))
    if prof == nil return "not calibrated" end
    var label = string.format("%d %%", self._pos_int(prof["current_pos_pct"]))
    if self.gw.cal_state["ch"] == ch
      if self.gw.drive_busy() label += " (moving)" end
      if self.gw.cal_state["error"] != nil label += " (last move failed or stopped)" end
    end
    if self.sens.config["circuits"].contains(str(ch))
      label += " (manual)"
    end
    return label
  end

  def web_sensor()
    var msg = ""
    for ch : self.CHANNELS
      var room = self._room_of(ch)
      if !self.gw.profiles.contains(str(ch)) && room == nil continue end
      var name = room != nil ? string.format("Valve %d %s", ch, webserver.html_escape(room)) : string.format("Valve %d", ch)
      msg += string.format("{s}%s{m}%s{e}", name, self._valve_label(ch))
    end
    if msg != "" tasmota.web_send(msg) end
  end

  def page_main()
    if !webserver.check_privileged_access() return nil end
    webserver.content_start("ATB-Flow")
    webserver.content_send_style()
    try
      var f = open(self.HTML_PATH, "r")
      var chunk = f.read(self.CHUNK_SIZE)
      while size(chunk) > 0
        webserver.content_send(chunk)
        chunk = f.read(self.CHUNK_SIZE)
      end
      f.close()
    except .. as e, msg
      webserver.content_send(string.format("<p>Missing %s: %s</p>", self.HTML_PATH, webserver.html_escape(str(msg))))
    end
    webserver.content_button(webserver.BUTTON_MAIN)
    webserver.content_stop()
  end

  def _valves()
    var out = {}
    for ch : self.CHANNELS
      var prof = self.gw.profiles.find(str(ch))
      var ovr = self.sens.config["circuits"].find(str(ch))
      out[str(ch)] = {
        "calibrated": prof != nil,
        "pos": prof != nil ? self._pos_int(prof["current_pos_pct"]) : nil,
        "moving": self.gw.drive_busy() && self.gw.cal_state["ch"] == ch,
        "error": self.gw.cal_state["ch"] == ch ? self.gw.cal_state["error"] : nil,
        "override_pos": ovr != nil ? self._pos_int(ovr["override_pos"]) : nil
      }
    end
    return out
  end

  def _send_json(code, obj)
    webserver.content_open(code, "application/json")
    webserver.content_send(json.dump(obj))
    webserver.content_close()
  end

  def api_get()
    if !webserver.check_privileged_access() return nil end
    self._send_json(200, {
      "config": self.sens.config,
      "live": self.sens.read_mapped(),
      "valves": self._valves(),
      "gw_state": self.gw.cal_state["state"]
    })
  end

  def _handle_action(req)
    var action = req.find("action")
    if action == "layout"
      return self.sens.set_layout(req.find("layout"))
    end

    var ch = req.find("ch")
    if type(ch) != "int" || self.CHANNELS.find(ch) == nil return "INVALID_CHANNEL" end
    if action == "override_clear" return self.sens.set_override(ch, nil) end
    if action == "override"
      var pos = req.find("pos")
      if type(pos) != "int" || !(pos >= 0 && pos <= 100)
        return "INVALID_POSITION"
      end
      var res = self.gw.move_valve(ch, pos)
      if res.contains("error") return res["error"] end
      return self.sens.set_override(ch, pos)
    end
    return "INVALID_ACTION"
  end

  def api_post()
    if !webserver.check_privileged_access() return nil end
    var body = webserver.arg("plain")
    if size(body) > 4096
      self._send_json(413, {"error": "CONFIG_TOO_LARGE"})
      return
    end
    var req = json.load(body)
    var err = (type(req) == 'instance' && classname(req) == 'map') ? self._handle_action(req) : "INVALID_JSON"
    if err != nil
      self._send_json(err == "SAVE_FAILED" ? 500 : 400, {"error": err})
      return
    end
    self._send_json(200, {"status": "OK", "config": self.sens.config, "valves": self._valves()})
  end
end

return AtbWebUI
