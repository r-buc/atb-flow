---
description: "Use when editing Berry scripts, Tasmota APIs, MI32 BLE sensors, valve/motor control, or Berry tests in this repository."
applyTo: "**/*.be"
---

# Berry / Tasmota Guidelines

## Sources

- Verify Berry syntax against the [Berry reference](https://berry.readthedocs.io/en/latest/) and the project language reference if present.
- Verify Tasmota behavior against the firmware source matching the deployed version (`r-buc/Tasmota`), not assumptions. Start with `tasmota/tasmota_xdrv_driver/xdrv_52_9_berry.ino`, `xdrv_52_3_berry_webserver.ino`, and `xdrv_01_9_webserver.ino`; native bindings are under `lib/libesp32/berry_tasmota/src/`.
- Before analyzing the `r-buc/Tasmota` fork, check its `.doc_for_ai` directory for curated notes.
- Do not invent Berry features, methods, or Tasmota APIs that are not present in the source.
- Ensure the Berry version and firmware feature flags in use support the API; check the build target and `be_modtab.c`.

## Native modules and mocks

- A file in `tests/` (for example `tests/re.be`) is a standalone mock for PC testing; it does not mean the module is missing from ESP32 firmware.
- Confirm native registration in the firmware source (`be_native_module(...)` in `be_modtab.c` or the module implementation) before concluding a module is unavailable.

## Memory and regex

- Keep regex non-greedy (`.*?`) and bounded. Greedy patterns over payloads can exhaust MCU memory and crash the device (`be_gc_collect`).
- Avoid large temporary strings; process payloads in bounded chunks.

## MI32 BLE

- The ESP32 Bluetooth build (`xsns_62_esp32_mi_ble.ino`) does not expose BLE sensors through `tasmota.read_sensors()`; its `FUNC_JSON_APPEND` handler is a no-op. Values arrive as rule events.
- Trigger on the always-present `Time` key (`tasmota.add_rule("Time", ...)`) and read the full event map from the callback's third argument. Do not use a wildcard-first-key pattern like `?#mac`: map iteration order is undefined and `Time` is usually first, so the rule silently never fires. BLE driver status messages (for example `BLEOperation`) also carry a MAC; only cache entries that contain a measurement.

## MI32 driver selection and naming

- The ATB-Flow target defines `USE_MI_EXT_GUI`, which disables `USE_BLE_ESP32`. The active driver is `xsns_62_esp32_mi.ino` (`#ifndef USE_BLE_ESP32`), which exposes sensors through `read_sensors()`/`SENSOR` and has **no** `BLEAlias` or `MI32Period` commands.
- Name sensors with `MI32Name<slot> <name>` and persist with `MI32Cfg` (`/mi32cfg`). Map MAC to slot with `MI32.get_MAC(slot).tohex()` and read names with `MI32.get_name(slot)`; `MI32Name<slot>` without a value clears the name.
- MI32 commands are not dispatched until `MI32Init` (after WiFi connects). Probe `MI32Option0` and retry before applying names at boot.

## Motor control

- Reuse the existing drive state machine and enforce busy checks across timer gaps, not only while GPIO is energized.
- Enforce the configured current/time limits; never bypass the safety cutoff.
- Distinguish an accepted movement request from completed travel, and expose the last tracked position as an estimate rather than a measurement.

## Testing

- Standalone Berry: `./berry/berry -m tests:. tests/test_<name>.be`.
- Mocks verify logic only; they do not prove firmware routing, heap usage, Referer behavior, or hardware movement.
- Run the repository CI commands before committing; see `.github/workflows/tests.yml` for the portable baseline.
