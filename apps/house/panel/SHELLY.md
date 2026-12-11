# Shelly H&T Gen3: the local API that "Add sensor" uses

The panel pairs a Shelly H&T Gen3 with no app and no cloud
(REQ-HOUSE-034). This page records what the Shelly documents say, what the
panel does with it, and what is not sure yet. The hardware test with a
real sensor checks the items under "Not sure".

## What the documents say

| Fact | Source |
|---|---|
| The setup network is open. Its name is `ShellyHTG3-` and 12 hex digits. | [Knowledge base: H&T Gen3](https://kb.shelly.cloud/knowledge-base/shelly-h-t-gen3), [WiFi component](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/WiFi) |
| The sensor is at `192.168.33.1` on its setup network. | [WiFi component](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/WiFi) (all examples) |
| A short press of the button changes between sleep and setup mode. The display shows "SEt" in setup mode, and "AP" when the setup network is on. A 10 s press resets the sensor. | [Knowledge base](https://kb.shelly.cloud/knowledge-base/shelly-h-t-gen3) |
| In setup mode the sensor stays awake for 3 minutes, and answers on its setup network and on the home network. | [Wake-up schemes](https://allterco.freshdesk.com/en/support/solutions/articles/103000226308-wake-up-schemes-and-data-reporting-for-shelly-plus-h-t-and-shelly-gen3-h-t-devices) |
| On batteries the sensor measures each minute. It reports a change of 0.5 °C or 5 % (the default). With no report for 2 hours, it reports anyway. After a report it sleeps for 5 minutes. On USB power it reports each 5 minutes. | [Knowledge base](https://kb.shelly.cloud/knowledge-base/shelly-h-t-gen3), [Wake-up schemes](https://allterco.freshdesk.com/en/support/solutions/articles/103000226308-wake-up-schemes-and-data-reporting-for-shelly-plus-h-t-and-shelly-gen3-h-t-devices) |
| `WiFi.SetConfig` with `{"config":{"sta":{"ssid":…,"pass":…,"enable":true}}}` sets the home network. The sensor joins it about 1 s after it stores the settings. `{"ap":{"enable":false}}` turns the setup network off. | [WiFi component](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/WiFi) |
| `Webhook.Create` takes `cid`, `enable`, `event`, `name` and `urls`. A battery device keeps 10 webhooks, with 2 URLs each (the API page says 5). A URL has at most 300 characters. `Webhook.DeleteAll` removes all of them. | [Webhook service](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/Webhook), [Knowledge base](https://kb.shelly.cloud/knowledge-base/shelly-h-t-gen3) |
| A URL can hold tokens: `${ev.tC}`, `${status["temperature:0"].tC}`, `${config.sys.device.mac}`. The sensor fills them in and URL-encodes the values. A token that fails stays as text. | [Webhook service](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/Webhook) |
| Events: `temperature.change` (a change larger than `report_thr_C`, attribute `tC`) and `humidity.change` (larger than `report_thr`, attribute `rh`). `*.measurement` comes each 60 s. | [Temperature](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/Temperature), [Humidity](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/Humidity) |
| An RPC is a JSON-RPC POST to `http://<sensor>/rpc`. | [WiFi component](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/WiFi) |

## What the panel sends

`sensors.rpcPair` writes the requests. `sensor-net setup`
(`utils/netthings/initramfs/sensor-net`) sends them in order to
`192.168.33.1` on the setup network:

1. `Shelly.GetDeviceInfo`. The panel checks that the MAC in the answer is
   the id in the network name.
2. `Webhook.DeleteAll`.
3. `Webhook.Create`, event `temperature.change`, one URL:
   `http://<tablet>:8780/api/sensor?id=<id>&t=${ev.tC}&h=${status["humidity:0"].rh}&b=${status["devicepower:0"].battery.percent}`
4. `Webhook.Create`, event `humidity.change`, the same URL with
   `t=${status["temperature:0"].tC}&h=${ev.rh}`.
5. `WiFi.SetConfig` with the home network and password of the tablet (from
   `/etc/wpa.conf`).
6. `Shelly.Reboot`. In the first hardware test (firmware 1.4.5), the
   sensor took `WiFi.SetConfig` but stayed on its setup network, and then
   slept. A second press of the black button started it again, and it
   joined the home network at once. The answer to `WiFi.SetConfig` has
   `restart_required`, so the tablet restarts the sensor each time.

The setup network stays on until the first reading comes on the home
network. Then the sensor is awake, and the panel sends
`WiFi.SetConfig {"config":{"ap":{"enable":false}}}` to the address of the
reading. If the home Wi-Fi details were wrong, the setup network is still
there, and "Add sensor" can find the sensor again.

After Remove, the panel remembers the sensor for 1 h. At its next reading
in that time, the panel sends `WiFi.SetConfig
{"config":{"ap":{"enable":true}}}` to the address of the reading, so that
one press of the button opens the setup network again. A reading from an
unknown sensor while "Add sensor" scans adopts the sensor: its webhooks
already point at this tablet (REQ-HOUSE-048).

The id in the URL is a fixed text (from the network name), not the token
`${config.sys.device.mac}`, so a token that fails cannot break the id.

## When the tablet gets a new address

A webhook URL holds an address. The tablet has no mDNS responder, and the
documents do not say that a webhook can use a host name. So the panel
keeps the address correct in three ways (REQ-HOUSE-036):

1. The tablet asks for its old address. After a pairing, `sensor-net`
   starts `udhcpc -r <old address>`. A home router keeps a lease for each
   MAC, so the tablet usually gets the same address.
2. The store keeps, for each sensor, the tablet address in its webhooks
   (`hook_ip`), and the sensor's own address from its last reading. When
   `/tmp/wifi-ip` is not `hook_ip`, the panel sends new webhooks
   (`sensors.rpcRebind`) to the sensor's address each 20 s, with
   `sensor-net send`. A sleeping sensor does not answer. The sensor
   answers while it is awake: always in the 3 minutes after one press of
   the black button.
3. A sensor that sends nothing for 2.5 hours shows its last reading in
   grey, with the time of that reading (the Sensors screen shows it in
   orange). One press of its black button wakes it, and item 2 then
   updates it.

If the sensor also gets a new address, item 2 cannot find it. Then "Add
sensor" again finds the same sensor: it keeps its name and history. That
needs the setup network on (a 5 s press in setup mode, see the knowledge
base).

## Not sure (the hardware test checks these)

- That the battery sensor sends webhooks after each change report, and
  after the 2-hour report. The wake-up article names the cloud, MQTT and
  the outbound WebSocket as channels, not webhooks. The knowledge base
  says "all connected channels".
- How long the sensor stays awake after a report, so that a visit
  (`rpcRebind`) can reach it with no button press.
- That the `${status[...]}` tokens work in a webhook URL on this device.
  If they do not, the URL holds the token text, and the panel keeps the
  other value from the last reading (`Store.record`).
- That `WiFi.SetConfig` and `Shelly.Reboot` answer before the sensor
  leaves the setup network. The panel accepts a missing answer to these
  two requests only. Then the first reading decides.
- That one press is now enough: after `Shelly.Reboot`, the sensor joins
  the home network and sends a reading with no second press.
- That the sensor sends a reading by itself when it joins the home network
  in setup mode. If not, the waiting screen asks for one more press of the
  black button, and that press makes a report.
- A home network with a 64-digit hex key, not a password, in
  `/etc/wpa.conf`: the tablet cannot give it to the sensor. The panel
  shows "The tablet is not on your Wi-Fi." The panel's own Wi-Fi setup
  always writes a password.
- The sensor uses 2.4 GHz only. The tablet's RTL8188EU is 2.4 GHz only
  too, so the home network of the tablet is a network that the sensor can
  join.
