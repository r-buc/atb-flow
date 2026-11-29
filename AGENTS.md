# Agents Instructions

## Project

ATB-Flow is a continuous per-circuit and return-temperature controller for underfloor heating/cooling on ESP32-S3 with Tasmota/Berry. `README.md` and `atb_flow_system_design.md` are the user-facing references.

## Architecture

- `gateway.be` — valve/motor gateway, drive state machine, and Tasmota commands.
- `valve_cal.be` — on-device calibration and knee/seat detection math.
- `sensors.be` — DS18B20 and BLE MI32 sensor mapping, naming, and config persistence.
- `webui.be` — main-page valve status and the `/atb` editor routes.
- `atb_flow.html` — browser UI for the circuit/room editor.
- `autoexec.be` — boot wiring.
- `tools/` — host-side CLI tools; `tests/` — Berry and Python tests.

## Firmware

The device runs the custom target `tasmota32s3-qio_opi-bluetooth` (board `esp32s3-qio_opi`, OPI PSRAM) from the `r-buc/Tasmota` fork. The stock S3 `-bluetooth` build uses `esp32s3-qio_qspi`, leaves the N16R8 OPI PSRAM unused, and lacks `DS18Alias`. Add missing Tasmota features (`-D...`) to that custom target, not to the standard envs. Images are built by the `Build_firmware_master` GitHub Action on push (`master`/`qemu-squash`); do not build firmware locally.

## Build and test

CI is the portable baseline: `.github/workflows/tests.yml`.

- `./berry/berry -m tests:. tests/test_gateway.be`
- `./berry/berry -m tests:. tests/test_sensors.be`
- `./berry/berry -m tests:. tests/test_webui.be`
- `python3 -m unittest discover -s tests -p "test_*.py" -v`

Deploy Berry scripts with `deploy.sh`; see the path-specific device rules.

## Conventions

- Explore the full codebase and follow existing patterns before changing code.
- Path-specific rules live in `.github/instructions/`: Berry/MI32/motor, web UI, tests, and device HTTP.
- Reuse the existing drive state machine; enforce busy checks across timer gaps and never bypass current/time limits.
- Store room targets separately from live actuator commands. Saving a target must not move a valve.
- Keep `README.md` and `atb_flow_system_design.md` current for user-facing behavior changes, and update `AGENTS.md`/`.github/instructions/` when conventions change.

## Tool Usage

- Search Berry files with `glob: "*.be"` or plain `rg`; ripgrep has no `be`/`berry` file type.
- `success: true` only means the tool ran. Check exit codes, HTTP codes, and output; repeated near-identical probes are a failure signal.
- Read offloaded temp output immediately; check `wc -l` before `view_range`; re-read after `edit` returns `No match found`.
- For GitHub repo files, list the tree/API first instead of guessing raw URLs. If `list_pull_requests` reports a missing `Mcp-Param-owner` header, use `search_pull_requests`.

## Delivery

- GitHub coding agent (cloud sandbox; no local device or user skills): work on a feature branch, commit, push, and open a pull request.
- VS Code Copilot (local workspace): commit to the current branch; do not push or open a pull request.
- Run the relevant tests before committing.
- If a push or PR triggers CI, wait for all runs; fix failures and re-run until green.
