---
description: "Use when editing Tasmota web UI routes, the ATB-Flow editor, web_sensor output, authentication, or browser-facing HTML/CSS/JS."
applyTo: ["webui.be", "atb_flow.html", "tests/test_webui.be"]
---

# Web UI Guidelines

- Register routes with `webserver.on(path, callback, method)` in `web_add_handler`; install the driver with `tasmota.add_driver(instance)` during `autoexec.be`.
- Use `web_add_main_button` for navigation. Emit main-page rows with `tasmota.web_send()` and Tasmota's `{s}label{m}value{e}` markers; HTML-escape interpolated labels and keep the hook cheap.
- Gate privileged routes with `webserver.check_privileged_access()`. In Tasmota 16.0.0 this includes web mode, authentication, and a Referer check unless configured otherwise. Use same-origin navigation/fetch and keep Referer intact; do not disable the check to make a new route work.
- Use `content_start`, `content_send_style`, and `content_stop` for HTML; use `content_open(status, "application/json")`, `content_send`, and `content_close` for JSON. An `application/json` POST arrives in `webserver.arg("plain")` on the ESP32 web server.
- Bound request size, validate parsed types and ranges, and keep writes out of GET routes. Serve larger static assets in bounded `file.read(n)` chunks.
- Keep the HTML/CSS/JS readable and indented; prefer the existing CSS variables and accessible controls (`aria-label`, visible focus/state). Avoid adding frameworks or build steps.
- Do not move a valve merely because a target was saved; distinguish persisted targets from explicit manual commands.
