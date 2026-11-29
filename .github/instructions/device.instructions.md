---
description: "Use when editing deploy.sh or debugging Tasmota HTTP access, console dumps, filesystem uploads, or device restarts for ATB-Flow."
applyTo: "deploy.sh"
---

# Tasmota HTTP Access

- Tasmota rejects privileged endpoints (`/cm`, `/cs`, `/ufs*`, and custom routes like `/atb`) unless the request carries `Referer: http://<device-host>/`; the referer check is enabled unless `SetOption128 1` is set. The TCP connection succeeds but the device sends an empty reply: `curl: (52) Empty reply from server`, HTTP `000`. This is not a network failure; do not retry with HTTP/1.0, different endpoints, or longer timeouts.
- Send the Referer on every command and filesystem request, and match its host to the URL host. Prefer `curl -sS` plus `-w '%{http_code} %{size_download}'` so empty responses are visible.
- `/ufsu` uploads require multipart field `ufsu`, `?fsz=<byte-size>`, a matching Referer, and `-H "Expect:"`; a hand-rolled `-F "file=@..."` upload fails or hangs. `deploy.sh` already implements this recipe.
- After `restart 1` or a template change, poll `Status 0` with the Referer until it returns 200. WiFi reconnect takes roughly 30–40 seconds; do not re-run `deploy.sh` while the device is booting.
- A direct browser navigation to a privileged route has no Referer and fails with `ERR_EMPTY_RESPONSE`; open the Tasmota main page and click the route's link instead.
