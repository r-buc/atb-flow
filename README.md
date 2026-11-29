# ATB-Flow

**Active Thermal-spread Balancing & Flow Optimizer for under floor heating (and cooling)**

`atb-flow` ist eine auf **ESP32-S3 (Tasmota / BerryScript)** basierende, stetige Einzelkreis- und Rücklauftemperaturregelung für Fußbodenheizungs- und -kühlsysteme in Verbindung mit Wärmepumpen (aktuell Luxtronik Steuerung via ModbusTCP).

Anstelle klassischer thermoelektrischer Stellantriebe (2-Punkt-Regelung), die den Volumenstrom der Wärmepumpe abwürgen können, regelt **ATB-Flow** jeden Heizkreis stetig ($0\text{--}100\,\%$) anhand seiner realen Temperaturspreizung ($\Delta T = T_{VL} - T_{RL}$) sowie der Raumtemperatur und versucht dabei den Mindestvolumenstrom ($\dot{V}_{\min}$) der Wärmepumpe einzuhalten.

---

## ⚠ Problem

Klassische Einzelraumregelungen (ERR) arbeiten fast ausschließlich im **Pulsbetrieb (Auf/Zu)**. In modernen Wärmepumpensystemen führt dies zu bekannten Problemen:
* **Hydraulische Instabilität & Takten:** Schließen mehrere Raumthermostate gleichzeitig, bricht der Volumenstrom ein – die Wärmepumpe taktet oder geht auf Hochdruck-/Durchflussstörung.
* **Unzureichender Volumenstrom:** Durch die Taktung werden die Räume nicht warm, obwohl die Wärmepumpe genug Wärme liefern kann.

Der häufig präferierte manuelle thermische Abgleich ohne ERR funktioniert nur für Heizen **oder** Kühlen – beim Wechsel muss neu justiert werden.

Die am Markt erhältlichen Lösungen wie Homematic IP FALMOT-C12 oder Strawa EGO können diese Probleme bestenfalls teilweise lösen (keine direkte Wärmepumpen-/Volumenstrom-Kopplung) und kosten dazu noch ein Vielfaches.

## 🎯 Zielsetzung
**ATB-Flow verfolgt daher vier Kernziele:**
1. **Dynamischer thermischer Abgleich ($\Delta T$-Balancing):** Kontinuierliche Angleichung der Temperaturspreizung aller Heizkreise bei voll geöffneten Topmetern (bzw. eingestellt auf maximal erwünschten Volumenstrom, der Strömungsgeräusche vermeidet).

2. **Stetige Ventilpositionierung ($0\text{--}100\,\%$):** Einsatz leiser, stromsparender $3\,\text{V DC}$-Getriebemotoren (`Sygonix SY365` / `Hysen HY365` / `HmIP-VDMOT`) statt thermoelektrischer Stellantriebe, die kontinuierlich Strom verbrauchen.

3. **Wärmepumpen-Volumenstromgarantie ($\dot{V}_{\min}$):** Übergeordnete Koordination mit der Wärmepumpe (Heizen, Kühlen, Abtauen) und Normalisierung der Ventilstellungen, sodass immer mindestens der wärmeführendste Kreis nahezu vollständig geöffnet bleibt ($\approx 95\,\%$).

4. **Taupunktsicherer Kühlbetrieb:** Inverses Regelverhalten im Kühlmodus mit kontinuierlicher Taupunktberechnung je Raum und Verteiler-Aufstellort auf Basis von BLE-Raumklimasensoren.

---

## 🧠 Funktionskonzept

Das System arbeitet in drei aufeinander aufbauenden Ebenen:

1. **Stellantrieb-Kalibrierung:** Automatische Erkennung von Ventilkontakt (*Touch-Point*) und Endanschlägen über den Motorstrom (`INA219`), um den toten Leerhub herauszurechnen und das Ventil exakt zwischen $0\text{--}100\,\%$ zu positionieren.
2. **$\Delta T$- & Raumregelung:** Kontinuierliche Nachführung der einzelnen Ventile anhand der gemessenen Vor-/Rücklaufspreizung ($\Delta T$) und der Raumtemperatur – im Kühlbetrieb ergänzt um eine automatische Taupunktüberwachung.
3. **Wärmepumpen-Koordinator & Fail-Safe:** Ein Master-Knoten liest die Wärmepumpe via Modbus TCP aus, entdrosselt die Ventile (Führungsraum auf $\approx 95\,\%$) und sichert den Mindestvolumenstrom ($\dot{V}_{\min}$) bei Heizen, Kühlen und Abtauen.

---

## 🛠️ POC Hardware-Überblick

* **Spannungsversorgung:** Zentrale $12\,\text{V DC}$ (SELV) aus dem Heizraum (`MeanWell HDR-60-12`), im Verteiler per `LM2596S` auf $5\,\text{V}$ (Logik) und $3{,}0\text{--}3{,}3\,\text{V}$ (Motoren) gewandelt.
* **Controller:** `ESP32-S3-WROOM-1U-N16R8` mit Tasmota (WLAN & BLE).
* **Aktorik:** `Sygonix SY365` / `HmIP-VDMOT` Stellantriebe, angesteuert über `DRV8833` H-Brücken und überwacht per `INA219` I2C-Stromsensor.
* **Sensorik:** `DS18B20` 1-Wire-Anlegefühler an Vor- und Rückläufen sowie `Xiaomi LYWSD03MMC` BLE-Sensoren für Raumtemperatur und Luftfeuchtigkeit.

Die Hardwarekosten bei 4 HKV und 12 Heizkreisen liegen bei unter 400 €.

---

## 🧩 Firmware

Der Controller braucht einen **eigenen Tasmota-Build**, nicht das offizielle `tasmota32-bluetooth`-Release:

| | offizieller `-bluetooth`-Build (S3) | `tasmota32s3-qio_opi-bluetooth` (ATB-Flow) |
|---|---|---|
| Board | `esp32s3-qio_qspi` | `esp32s3-qio_opi` |
| PSRAM (8 MB) | QSPI-Konfiguration – der **OPI-PSRAM** des `N16R8` bleibt ungenutzt | OPI-PSRAM aktiv (`BOARD_HAS_PSRAM`) |
| `DS18Alias` | nicht enthalten | `-DDS18x20_USE_ID_ALIAS` |
| `BLEAlias` / `MI32Period` | enthält vollständigen BLE-Treiber | nicht enthalten (`USE_MI_EXT_GUI` aktiviert den MI32-Treiber) |
| MI32-Sensor-GUI | – | `-DUSE_MI_EXT_GUI` |
| Berry ULP | – | `-DUSE_BERRY_ULP` |

Ziel-Definition: [`platformio_tasmota_cenv.ini`](https://github.com/r-buc/Tasmota/blob/master/platformio_tasmota_cenv.ini) im Fork `r-buc/Tasmota`. **Fehlende Tasmota-Features gehören in dieses Target**, nicht in die Standard-Envs.

Das Image wird **nicht lokal** gebaut: Ein Push auf `master` (oder `qemu-squash`) im Tasmota-Fork startet `Build_firmware_master`, das u. a. `tasmota32s3-qio_opi-bluetooth` kompiliert und als gleichnamiges Workflow-Artefakt bereitstellt. Dieses `firmware.bin` wird über die Tasmota-Weboberfläche (**Firmware Upgrade**) geflasht.

Die Berry-Skripte selbst werden anschließend mit `./deploy.sh` hochgeladen; sie sind nicht Teil des Firmware-Images.

---

## Tasmota-Weboberfläche

Nach `./deploy.sh` zeigt die Tasmota-Startseite die zuletzt bestätigte, geschätzte Ventilöffnung pro kalibriertem Kanal (`0 %` geschlossen, `100 %` offen). Das ist keine direkte Positionsmessung.

Über **ATB-Flow Circuits & Rooms** auf der Startseite gelangt man im Admin-Webmodus zum Editor. Vorlauf- und Rücklauffühler, BLE-Sensoren und Heizkreise lassen sich per Drag-and-drop oder durch Antippen und anschließende Auswahl eines Felds zuordnen. **Save layout** speichert die Zuordnung und optionalen Raum-Solltemperaturen (5–30 °C) in `sensors.json`. Die Solltemperaturen lösen noch keine automatische Regelung aus.

Beim Speichern des Layouts und bei jedem Boot setzt `sensors.be` die Sensor-Namen passend zur Zuordnung: Der ATB-Flow-Build nutzt den MI32-Treiber und benennt BLE-Raumsensoren per `MI32Name<Slot> <Raum>`; die Namen werden nur bei Änderungen über `MI32Cfg` in `/mi32cfg` persistiert. `DS18Alias` setzt `Vorlauf` für den Vorlauffühler und `RL<Heizkreis>_<Raum>` für die Rücklauffühler. Nicht mehr zugeordnete Namen werden entfernt. `DS18Alias` ist nur in einer Firmware mit `DS18x20_USE_ID_ALIAS` verfügbar (siehe [Firmware](#-firmware)) – ohne diese Unterstützung wird beim Boot ein Log-Hinweis geschrieben und nur der BLE-Name gesetzt.

**Set** fährt ein kalibriertes Ventil manuell auf den gewählten Öffnungsgrad (ganzzahlig, `0–100 %`) und speichert den Sollwert unter `circuits` in `sensors.json`. **Clear** löscht die manuelle Vorgabe, ohne das Ventil zu bewegen. Beim Neustart wird kein Stellbefehl wiederholt. Bei Handbetrieb den erforderlichen Mindestvolumenstrom der Wärmepumpe beachten.

## 🔧 CLI-Tools (`tools/`) & On-Device-Commands

* **On-Device Tasmota-Commands (`gateway.be` + `valve_cal.be` + `sensors.be`)**:
  * `ValveCal <ch>` – Vollautomatische, schwellwertfreie Kalibrierung direkt auf dem ESP32-S3 (Homing, Schließ-/Öffnungshub mit `O(N)`-Kniepunkt-Erkennung, Persistenz in `valve_profile.json`).
  * `ValvePos {"ch":1,"pos":50}` – Stetige Ventilpositionierung nach **Öffnungsgrad** (`pos` ganzzahlig `0–100`; `0 %` = vollständig geschlossen, `100 %` = vollständig geöffnet am Touch-Point) inkl. Endlagen-Drift-Eliminierung.
  * `ValveStatus [ch]` – Aktueller Status und gespeicherte Kanalprofile.
  * `SensorScan` – Listet alle erkannten 1-Wire-`DS18B20` (inkl. 12-stelliger `Id`) und passiven BLE-Raumsensoren (`MI32`, inkl. `MAC`, Temp, rH%, RSSI) inkl. aktueller Zuordnung auf.
  * `SensorMap <json>` – Persistentes Mapping in `sensors.json` für Vorlauf (`{"vl":"<ID>"}`), Rücklauf (`{"ch":1,"id":"<ID>"}`) und BLE-Raumsensoren (`{"room":"wohnzimmer","mac":"A4:C1:38:...","channels":[1,2],"allow_cooling":true,"host_hkv":false}`).
  * `SensorWaterbath [ref_temp]` – Wasserbad-Offset-Abgleich aller gemappten `DS18B20` (gegen Mittelwert oder Referenztemperatur) inkl. Persistenz in `sensors.json`.
  * `SensorStatus` – Kalibrierte Vor-/Rücklauftemperaturen inkl. $\Delta T$, Raumwerte inkl. Taupunkt (Magnus-Formel) und 20-Min.-*Max-Age*-Prüfung (`stale`).
  * `./deploy.sh --setup-template` – Konfiguriert das Tasmota-GPIO-Template (`GPIO4` DS18x20, `GPIO8/9` I2C), deaktiviert natives INA219-Polling (`I2CDriver14 0`) und aktiviert BLE `MI32` (`SetOption115 1`). MI32-Sensoren werden im `TelePeriod` (Standard 300 s) gemeldet.
* **`tools/profile_valve.py`** – Remote Auto-Profiling & schwellwertfreie Ventilkalibrierung inkl. ASCII-Stromprofil und Trace-Export über das ESP32-S3 Tasmota-Gateway.
* **`tools/drive_valve.py`** – Minimales Live-CLI zum direkten Auf-/Zufahren eines Kanals mit zeilenweiser Stromausgabe und automatischem Cutoff.
* **`tools/telink_mi_flasher.py`** – Linux-CLI-Port von `pvvx/TelinkMiFlasher.html` (inkl. Xiaomi-Firmware `2.1.1_0159` Mi-Token-Login & `sign_2.1.1_0159c.bin` OTA-Unlock):
  ```bash
  pip install bleak
  # Extrahierte Xiaomi-Cloud-Tokens anzeigen & Sensoren in Reichweite scannen
  python3 tools/telink_mi_flasher.py list-tokens tokens.json --only-lywsd03mmc
  python3 tools/telink_mi_flasher.py scan --tokens-file tokens.json

  # Einzelnen LYWSD03MMC (2.1.1_0159) auf aktuelle pvvx/ATC-Firmware flashen
  python3 tools/telink_mi_flasher.py flash --mac A4:C1:38:XX:XX:XX --tokens-file tokens.json

  # Für neuere 2025er Hardware-Revisionen (B1.5 / B1.6 / B1.1) im 2-Stufen-Modus:
  python3 tools/telink_mi_flasher.py flash --mac A4:C1:38:XX:XX:XX --tokens-file tokens.json --two-stage --config-preset atb-flow

  # Konfiguration auslesen / für ATB-Flow setzen (BTHome v2, unverschlüsselt, AdFlags, 2500 ms / 10 s):
  python3 tools/telink_mi_flasher.py config --mac A4:C1:38:XX:XX:XX
  python3 tools/telink_mi_flasher.py config --mac A4:C1:38:XX:XX:XX --preset atb-flow --sync-time
  python3 tools/telink_mi_flasher.py config --all-lywsd03mmc --tokens-file tokens.json --preset atb-flow --sync-time
  ```

---

## 📄 Weiterführende Dokumentation

Alle mathematischen Formeln, Pinbelegungen, Stücklisten (BOM), der Referenz-Code für das Gateway sowie der detaillierte Umsetzungsplan sind im System-Design-Dokument beschrieben:

* 📘 **[System-Design: FBH-Steuerung (Heizen & Kühlen)](atb_flow_system_design.md)**
* 📐 **[Elektrischer Schaltplan (SVG)](schaltplan_hkv_knoten.svg)**

## 📜 Lizenz

Dieses Projekt steht unter der **GNU Affero General Public License v3.0 (AGPL-3.0)** – siehe [LICENSE](LICENSE).
