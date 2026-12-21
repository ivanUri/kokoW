# Shopee request inventory

This is a development-only mitmproxy addon for an iPhone and Wi-Fi network
controlled by the developer. It maps public web traffic from `shopee.vn` into
an endpoint inventory for KokoWatch investigation.

The collector intentionally does not save authorization headers, cookies,
query values, request bodies, response bodies or user identifiers. It writes
only redacted method/host/path/query-key/status/content-type/size/timing data
to `.zig-cache/shopee-proxy`.

## Start on Windows

From the repository root:

```powershell
$proxy = "F:\koko-project\kokoW\.tools\mitmproxy-venv\Scripts\mitmdump.exe"
& $proxy --listen-host 0.0.0.0 --listen-port 8081 `
  -s tools/shopee-proxy/capture.py
```

The Wi-Fi address of the current development machine is `192.168.1.22`.
Keep the Windows network profile private and allow TCP `8081` only on the
private network if the firewall prompts.

## Configure the iPhone

1. Connect the iPhone and this machine to the same private Wi-Fi.
2. Open Wi-Fi details for that network, choose **Configure Proxy → Manual**.
3. Set server `192.168.1.22`, port `8081`, then save.
4. In Safari, open `http://mitm.it` and install the mitmproxy iOS profile.
5. In **Settings → General → About → Certificate Trust Settings**, enable
   trust for the installed mitmproxy root certificate.
6. Browse the Shopee website in Safari and exercise only the flows you own.
7. Restore **Configure Proxy → Off** after capture.

Use Safari for this workflow. If the Shopee native app rejects the proxy due
to certificate pinning, do not bypass that protection; use the public web flow
or an authorized test environment instead.

## Outputs

- `.zig-cache/shopee-proxy/requests.ndjson`: one redacted event per response.
- `.zig-cache/shopee-proxy/endpoints.json`: deduplicated endpoint inventory.

The inventory is an observation aid, not an authorization to replay private
requests or to call undocumented endpoints outside the owned test session.
