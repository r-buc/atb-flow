# Agents Instructions

## Codebase Awareness

- Always explore the full codebase before making changes. Understand all scripts, modules, and their interactions to avoid missing dependencies or requirements.
- Read existing code for patterns and conventions. When implementing new logic, follow the same patterns already used in the codebase (e.g., WiFi/Ethernet fallback patterns, error handling, logging).

## Tasmota Source of Truth

- The Tasmota source code at [r-buc/Tasmota](https://github.com/r-buc/Tasmota) is the authoritative reference for all Tasmota APIs and internals.
- Before analyzing source code, check if the https://github.com/r-buc/Tasmota/tree/master/.doc_for_ai provides the required information.
- The device runs the custom target `tasmota32s3-qio_opi-bluetooth` (board `esp32s3-qio_opi`, OPI PSRAM) from `platformio_tasmota_cenv.ini`; the stock S3 `-bluetooth` build uses `esp32s3-qio_qspi`, which leaves the N16R8's OPI PSRAM unused, and lacks `DS18Alias`. Add missing Tasmota features (`-D...`) to that custom target, not to the standard envs. Images are built by the `Build_firmware_master` GitHub Action on push (`master`/`qemu-squash`); do not build firmware locally.
- Always verify Tasmota Berry API behavior (e.g., `tasmota.wifi()`, `tasmota.eth()`, `tasmota.rtc()`) against the actual Tasmota source code rather than relying on assumptions or external documentation alone.

## Tasmota Berry & Environment Quirk Awareness

- **Native Modules vs. Mocks**: Tasmota on ESP32 *does* natively include several modules like `re` (Regex). Files in the `tests/` directory (like `tests/re.be`) are local mocks intended for standalone PC testing. Do not assume a module is missing in Tasmota just because a mock exists in `tests/`.
- **Identifying Native Modules**: To definitively check if a Berry module exists in Tasmota firmware, do not rely on guesses. Search the Tasmota source code (e.g., `lib/libesp32/berry/default/be_modtab.c` or similar) for `be_native_module(<module_name>)` or check for definitions in the Tasmota `lib/libesp32/berry/` directory.
- **MI32 BLE values in Berry**: The ESP32 Bluetooth build (`xsns_62_esp32_mi_ble.ino`) does not expose BLE sensors via `tasmota.read_sensors()`; its `FUNC_JSON_APPEND` handler is a no-op. Values arrive only as rule events. Trigger on the always-present `Time` key (`tasmota.add_rule("Time", ...)`) and read the full event map from the callback's third argument. Do not use a wildcard-first-key pattern like `?#mac`: map iteration order is undefined and `Time` is usually first, so the rule silently never fires. BLE driver status messages (e.g. `BLEOperation`) also carry a MAC, so only cache entries that contain a measurement.
- **MI32 driver selection / naming**: The ATB-Flow target defines `USE_MI_EXT_GUI`, which disables `USE_BLE_ESP32`. The active driver is then `xsns_62_esp32_mi.ino` (`#ifndef USE_BLE_ESP32`), which exposes sensors through `read_sensors()`/`SENSOR` and has **no** `BLEAlias` or `MI32Period` commands. Name sensors with `MI32Name<slot> <name>` and persist with `MI32Cfg` (`/mi32cfg`). Map MAC to slot with `MI32.get_MAC(slot).tohex()` and read names with `MI32.get_name(slot)`; `MI32Name<slot>` without a value *clears* the name. MI32 commands are not dispatched until `MI32Init` (after WiFi connects), so probe `MI32Option0` and retry before applying names at boot.
- **Regex & Memory Constraints**: Be extremely cautious with regex on resource-constrained MCUs. Always use non-greedy matches (e.g., `.*?`) instead of greedy matches (e.g., `.*`) to prevent massive backtracking. Greedy unbounded regexes over payloads will rapidly exhaust MCU memory, triggering GC panics (`be_gc_collect`) and crashing the device.

## Tasmota Web UI

- Verify web hooks, native APIs, and request authentication against the target firmware version. Use `web_sensor` for cheap main-page status and a privileged route for configuration or manual controls.
- Store room targets separately from live actuator commands. Until a controller exists, saving a target must not move a valve. Document whether manual settings are reapplied after a restart.

## Continuous Improvement

- Always update this `AGENTS.md` file when user feedback contains instructions or lessons that apply beyond the scope of a single PR.
- Summarize gathered knowledge in this `AGENTS.md` for future easier retrieval.
- Distill feedback into clear, generic guidelines and add them to the appropriate section (or create a new section if needed).
