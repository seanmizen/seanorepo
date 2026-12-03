# Tuya sensors and the netthings tablet

Research for the house panel: can a cheap Tuya temperature and humidity
sensor send its readings to a netthings wall tablet, with no Tuya cloud?
The tablet has Wi-Fi (RTL8188EU) only. It has no Bluetooth and no Zigbee
radio. Prices are UK prices from December 2026. The sources are at the end
of each part.

## Summary

| Question | Answer |
|---|---|
| RISOON T+H sensor (ASIN B0B99R64FV): chip | Not confirmed. Very probably a Beken BK7231N (Tuya CBU or CB3S module). Open the case to find out. |
| RISOON: no flash, local only | No. The sensor sleeps, and the tablet has no Python for tinytuya. |
| RISOON: cloud only | Yes, with a Tuya developer account. A server polls the cloud, not the tablet. |
| RISOON: flash | Probably. Over the air with tuya-cloudcutter if its firmware version has a profile. Otherwise with 4 soldered wires. |
| What the tablet runs | A small HTTP endpoint on the LAN. MQTT also works, but it needs a broker. |
| What to buy | Shelly H&T Gen3 (about £30 to £34) or ESP32-C3 + SHT40 with ESPHome (about £10). Do not buy more Tuya Wi-Fi sensors. |
| Zigbee or Bluetooth on the tablet | Not recommended. The one USB port is the power port and it is set to USB device mode. |

## 1. The RISOON sensor

### What is confirmed

- The sensor uses the Tuya Smart or Smart Life app, on 2.4 GHz Wi-Fi only
  (manuals.plus and the Amazon listings).
- It uses 2 x AAA batteries (LR03, 1.5 V), and the batteries are in the box
  (manuals.plus listing for B0B99R64FV). So it is a battery sensor.
- Range -20 to 60 °C, 0 to 100 %RH. Accuracy ±1 °C and ±5 %RH
  (manuals.plus).
- The app name "T+H" is not in a public source. Home Assistant shows the
  same kind of device as "T & H Sensor".

### What is not confirmed

No teardown, FCC ID or Tuya product ID of this RISOON model is public.
The FCC ID and the module name are on the label and the board. Sean must
read them.

The probable hardware is this. Each battery Tuya Wi-Fi temperature and
humidity sensor in the tuya-cloudcutter device list uses a BK7231N. The
module is a CBU or a CB3S. The sensor chip is a CHT8305, CHT8310, CHT8315,
SHT30 or AHT20. There are two board types:

| Board type | How it works | Effect on the flash |
|---|---|---|
| Direct I2C | The BK7231N reads the sensor chip on I2C and goes to deep sleep. Example: the cloudcutter profile "Temperature and Humidity Sensor v1.1.17" (CBU, SDA pin 8, SCL pin 7). | Easiest. OpenBeken reads the sensor and controls the sleep. |
| TuyaMCU | A small MCU reads the sensor. It switches the power of the Wi-Fi module on only to send. Example: cloudcutter "TuyaMCU Temperature and Humidity Sensor v2.1.8" (`bk7231n-lowpower-common`). | Harder. OpenBeken must use its `TuyaMCU` and `tmSensor` drivers. To flash over the wires, you must isolate the MCU's UART (cut traces or remove 2 resistors). |

A board with a CHT8305 sensor and a UM8005 MCU also exists. There, the MCU
switches the radio on only to send.

### Route A: local Tuya protocol, no flash (tinytuya)

The Tuya local protocol (versions 3.3 to 3.5) uses TCP port 6668. Each
packet is encrypted with the device's local key. tinytuya gets the local key
from the Tuya cloud one time, then talks to the device on the LAN.

This route does not work well for this sensor:

1. The sensor is asleep for almost all of the time. It wakes, connects to
   Wi-Fi for a few seconds, sends its data points to the Tuya cloud, and
   sleeps again. One user reports a connection "only once at 24h to wifi
   for less than 5 seconds". A poll from the tablet finds nobody to answer.
2. LocalTuya and Tuya Local in Home Assistant fail on these sensors for the
   same reason.
3. A listener could catch the device's UDP broadcast (ports 6666 and 6667)
   when it wakes. No source confirms that a battery sensor sends a reading
   that a listener can use.
4. tinytuya is Python. The tablet image is a busybox initramfs with no
   Python.

The data points of these sensors are usually `1` = temperature x 10,
`2` = humidity, `3` or `4` = battery. Some models use other numbers (for
example 27 and 46).

Verdict: not usable for the house panel.

### Route B: Tuya cloud OpenAPI (fallback, no flash)

1. Make an account on the Tuya Developer Platform (iot.tuya.com).
2. Make a cloud project, and link the Smart Life app account to it.
3. Read the device status from the OpenAPI. Each request needs an HMAC-SHA256
   signature and an access token.

The free plan is the Trial Edition of the IoT Core service. Users report
one month, then an "extend" request of 6 months at a time. Tuya approves it
by hand, in minutes or in days. Some users got a shorter extension. When the
trial or its quota ends, the devices stop in the API. Tuya does not publish
the current trial quota in a page that this research found.

The tablet does not do this. The house backend (Bun) can poll the cloud and
store the reading as a normal sensor reading. This route needs the internet,
and it fails each time the trial ends.

Verdict: a fallback only.

### Route C: flash OpenBeken over the air (tuya-cloudcutter)

tuya-cloudcutter uses a hole in the Tuya pairing process. It can disconnect
a device from the cloud, or put new firmware on it, with no wires. It works
only on firmware that is compiled against an SDK with no fix. Tuya fixed the
SDK in February 2022.

The cloudcutter device list has these battery temperature and humidity
profiles. All are BK7231N:

| Profile | Board |
|---|---|
| Temperature and Humidity Sensor v1.0.5, v1.0.10 | `bk7231n-lowpower-common` (TuyaMCU, 9600 baud) |
| Temperature and Humidity Sensor v1.1.11, v1.1.17 | `oem-bk7231n-temp-hum-sensor` (CBU, direct I2C) |
| Temperature and Humidity Sensor CHT8315 v1.1.27 | `oem-bk7231n-temp-hum-sensor` (CBU, direct I2C) |
| TuyaMCU Temperature and Humidity Sensor v2.1.8 | `bk7231n-lowpower-common` |
| TH08, ZY-TH02Pro, Emylo TH16 and others | see the list |

One user flashed a battery sensor with the profile "Tuya Generic
Temperature and Humidity Sensor Battery Powered SHT30". After the restart,
OpenBeken showed the readings and the battery voltage. Other users report
failures, so this route is not certain.

Steps:

1. In Smart Life, open the sensor, then the update page. Write down the
   firmware version of the main module.
2. Compare the version with the cloudcutter device list. No match: use
   route D.
3. Get a Linux computer with Docker and a second Wi-Fi adapter that can
   make an access point (AP mode). A Raspberry Pi is the usual choice. WSL
   is not a good choice, because WSL has no direct Wi-Fi adapter.
4. Clone `tuya-cloudcutter` and run `./tuya-cloudcutter.sh`. Select "flash
   third-party firmware", then the device profile, then the OpenBeken
   (OpenBK7231N) image.
5. Put the sensor in AP pairing mode. Hold its button until the LED blinks
   slowly. The tool then finds the `SmartLife-xxxx` network.
6. After the flash, join the `OpenBK7231N_xxxx` network. Open
   `http://192.168.4.1`, and give it the home Wi-Fi.
7. Do the OpenBeken setup in "Set up OpenBeken" below.

Do not accept a firmware update in Smart Life before the flash. A new Tuya
firmware can close the hole.

### Route D: flash OpenBeken with wires

This route always works on a BK7231N, but it needs a soldering iron.

1. Open the case. Find the module (CBU or CB3S) and the sensor chip.
2. Solder 4 wires to the module: 3.3 V, GND, TX1 and RX1. Use a 3.3 V USB
   serial adapter (CH340 or CP2102).
3. On a TuyaMCU board, isolate the MCU from TX1 and RX1 first. Power the
   module from the adapter, not from the batteries.
4. Run `bk7231tools` or `ltchiptool` on the PC. Read a backup of the full
   flash first. Then write the OpenBeken image `OpenBK7231N_QIO_*.bin`.
5. Do the OpenBeken setup.

The OpenBeken web flasher and the Elektroda teardowns give the pins of
each module.

### Set up OpenBeken

For a direct I2C board, set the pin roles in "Configure Module". Use the
pins of the matching cloudcutter profile, or the OpenBeken template of the
board. Then put a script like this in `autoexec.bat`. The script is a
sketch and nobody tested it on this sensor:

```text
// sensor driver: CHT83XX, SHT3X or AHT2X (match the chip)
startDriver CHT83XX
// battery voltage on the ADC pin (values from the board)
Battery_Setup 2200 3000
// wait for Wi-Fi, then for one reading
waitFor WiFiState 4
delay_s 3
// one reading to the tablet (channel 1: temperature x 10)
sendPOST http://<tablet>:8080/reading 8080 "application/json" "{\"id\":\"$MAC\",\"t10\":$CH1,\"humidity\":$CH2}"
delay_s 2
// sleep 15 minutes
DeepSleep 900
```

- `sendGet` and `sendPOST` are OpenBeken commands. Both expand `$CH1` to the
  value of channel 1.
- Users report that the sensor lasts only a few days with no deep sleep.
  With deep sleep and a 30-minute cycle, a CBU sensor became usable.
- `PinDeepSleep` wakes the device on a button press and on a timer.
- For a TuyaMCU board, use `startDriver TuyaMCU`, `startDriver tmSensor` and
  `linkTuyaMCUOutputToChannel`. The MCU, not OpenBeken, controls the sleep.
  One user reports 3 days of battery before the low-power fix, and nearly
  2 months after it.

ESPHome (with LibreTiny) also runs on the BK7231N. For a battery sensor,
OpenBeken has the drivers and the forum support, so use OpenBeken.

### Verdict for the RISOON sensor

**Probably flashable. The route is not confirmed until Sean reads the
board.**

1. Open the case, and photograph the board. Read the module name (CBU, CB3S,
   WB3S or other) and the sensor chip. Look for a second MCU.
2. Read the firmware version in Smart Life.
3. BK7231N, and the version has a cloudcutter profile: route C, with no
   soldering.
4. BK7231N, and no profile: route D, with soldering.
5. An ESP module: flash ESPHome over the wires.
6. Another chip (for example a BK7238 or a Realtek module): treat the sensor
   as cloud only (route B), and do not use it for the panel.

Sources:

- RISOON manual: https://manuals.plus/asin/B0B99R64FV
- RISOON listings: https://www.amazon.co.uk/dp/B0B99R64FV,
  https://www.amazon.nl/dp/B0B99R64FV
- tuya-cloudcutter (supported chips, the February 2022 fix):
  https://github.com/tuya-cloudcutter/tuya-cloudcutter
- cloudcutter device profiles:
  https://github.com/tuya-cloudcutter/tuya-cloudcutter.github.io/tree/master/devices
- BK7231N + CHT8310, 2 x AAA, no screen:
  https://www.elektroda.com/rtvforum/topic4098816.html
- CB3S + TuyaMCU sensor, reverse engineering:
  https://www.elektroda.com/rtvforum/topic3975583.html
- TH01, CB3S + AHT20: https://www.elektroda.com/rtvforum/topic3968377-120.html
- TH08, 3 x AAA, battery life with the low-power fix:
  https://www.elektroda.com/news/news4000657.html
- TH11, CB3S + CHT8310: https://www.elektroda.com/news/news4162538.html
- Generic CB3S sensor: https://www.elektroda.com/rtvforum/topic3918884.html
- A BK7238 sensor: https://www.elektroda.com/rtvforum/topic4178273.html
- OpenBeken commands (sendGet, sendPOST, DeepSleep, tuyaMcu_*):
  https://github.com/openshwprojects/OpenBK7231T_App/blob/main/docs/commands.md
- OpenBeken drivers (CHT83XX, SHT3X, AHT2X, tmSensor):
  https://github.com/openshwprojects/OpenBK7231T_App/blob/main/docs/drivers.md
- tinytuya: https://github.com/jasonacox/tinytuya
- tinytuya with a sleeping sensor:
  https://community.home-assistant.io/t/tuya-wifi-temperature-and-humidity-detect/269034/15
- Battery sensors and local Tuya:
  https://community.home-assistant.io/t/tuya-local-control-battery-powered-devices/940647
- "T & H Sensor" data points: https://github.com/home-assistant/core/issues/130949,
  https://github.com/home-assistant/core/issues/161176
- Tuya trial renewal:
  https://community.home-assistant.io/t/tuya-dev-account-renewal-steps/685268,
  https://community.home-assistant.io/t/tuya-iot-account-expired-unstable-operation/369202

## 2. Tuya temperature and humidity sensors by radio

| Radio | Examples | Chip | Can the tablet read it? |
|---|---|---|---|
| Wi-Fi, battery | RISOON T+H, TH01, TH08, TH11, ZY-T03Pro, Emylo TH16 | BK7231N (CBU, CB3S). Some new ones use a BK7238. | Only after a flash to OpenBeken. Cloud only before the flash. |
| Wi-Fi, USB power, screen | Tuya S09 (IR remote, clock), ZY-TH02Pro. | WB3S (BK7231T) or CB3S, often with a TuyaMCU. | Only after a flash. The device is always on, so tinytuya can poll it, but the tablet has no Python. |
| Zigbee | TS0201, TS0601 (LCD), ZG-227Z. | Telink or Silicon Labs Zigbee chips. | Only with a Zigbee USB adapter and a Zigbee stack. |
| Bluetooth LE | Tuya BLE thermometers, Xiaomi LYWSD03MMC. | Telink TLSR825x, PHY6222. | Only with a Bluetooth USB adapter, or an ESP32 as a bridge. |

The Tuya brand does not tell you the radio. Read the listing for "Zigbee
gateway required", "Bluetooth" or "No hub required" (Wi-Fi).

Sources: the Elektroda topics above, and
https://www.elektroda.com/rtvforum/topic4035679.html (S09, WB3S).

## 3. Zigbee and Bluetooth on the tablet

### The USB port

The tablet has one USB port. It is the power input too. The device tree
(`utils/netthings/dts/netthings.dts`) sets the A23's MUSB controller to
`dr_mode = "peripheral"`. The install and the USB serial line use this
mode. The RTL8188EU Wi-Fi sits on the internal host port.

To use a USB adapter, all of these changes are necessary:

1. Set `dr_mode` to `"otg"` or `"host"` in the device tree.
2. Use a USB OTG Y-cable with a power input (about £5 to £8). It gives power
   to the tablet and to the adapter.
3. Test that the AXP223 power chip takes power in while the port is a host.
   Nobody tested this on the netthings tablet.
4. Load the kernel modules. The armmp config has them as modules:
   `cdc_acm`, `cp210x`, `ch341`, `btusb`. The image already has the
   `firmware-realtek` package for the Realtek Bluetooth firmware.

The cost: the port is then not free for `install.sh` and the USB serial
line. A failed host-mode change can stop USB recovery until FEL.

### The adapters

| Adapter | Radio | Price (UK) | On the tablet |
|---|---|---|---|
| SONOFF ZBDongle-E (EFR32MG21) | Zigbee | about £27 to £29 | Needs a Zigbee stack, for example zigbee2mqtt (Node.js). Too large for the busybox image and its 420 MB of RAM. |
| SONOFF ZBDongle-P (CC2652P, CP2102). | Zigbee. | About £25 to £30 (not checked). | The same problem. |
| A Realtek RTL8761B Bluetooth 5 dongle (for example TP-Link UB500). | BLE. | About £8 to £12 (not checked). | `btusb` and a small passive scanner. Possible, but new work on the image. |

### Verdict

Do not put a radio adapter on the tablet. To use Bluetooth sensors, put an
ESP32 with ESPHome near them. ESPHome reads the BLE advertisements and sends
the readings over Wi-Fi. Zigbee belongs on a home server with a full Linux,
not on the tablet.

Sources:

- SONOFF ZBDongle-E: https://sonoff.tech/product/diy-smart-switch/sonoff-zigbee-3-0-usb-dongle-plus-e/
- UK prices: https://www.mytrendyphone.co.uk/shop/sonoff-zbdongle-e-zigbee-370286p.html,
  https://www.desertcart.co.uk/products/459677731-sonoff-zigbee-3-0-usb-dongle-plus-e-gateway-universal
- ESPHome Xiaomi BLE sensors: https://esphome.io/components/sensor/xiaomi_ble.html
- pvvx firmware for BLE thermometers: https://github.com/pvvx/ATC_MiThermometer

## 4. What the tablet must run

The plan is that the tablet receives the readings (#1304) and shows a "+"
tile to add a sensor (#1306). The house backend already accepts
`POST /api/house/readings` with `{"temp":19.2,"humidity":55}` and a sensor
token, over HTTPS.

| Sender | HTTP | MQTT | HTTPS to the house backend |
|---|---|---|---|
| OpenBeken | `sendGet`, `sendPOST` | yes | Not confirmed. Use plain HTTP on the LAN. |
| Shelly H&T Gen3 | Webhook (URL action) on a change | yes | Not checked |
| ESPHome | `http_request` with a JSON body | yes | yes (ESP32) |

Recommendation: an HTTP endpoint on the tablet, on the LAN, on one port
(for example 8080). It accepts a GET with query values (Shelly) and a POST
with JSON (OpenBeken and ESPHome). Two ways to make it:

1. The busybox `httpd` applet with a CGI shell script. Add `httpd` to the
   applet list in `utils/netthings/initramfs/build-initramfs.sh`. The Debian
   `busybox-static` binary probably has the applet. Run
   `busybox --list | grep httpd` to check.
2. A small Zig program, next to the panel. This is better for the RAM
   buffer and the batch writes of #1304.

MQTT needs a broker on the tablet (for example a mosquitto binary from
Debian armhf, as the image does for dropbear). It is more parts for the
same result. Use HTTP.

Plain HTTP on the LAN does not agree with the rule "a device token goes over
HTTPS only" (README). For a reading on the LAN, a per-sensor ID (the MAC)
with a pairing from the "+" tile is enough. The tablet then sends the
readings to the server over HTTPS with its own token.

## 5. Recommendation

| Sensor | Power | Price (UK) | Route to the tablet | Notes |
|---|---|---|---|---|
| RISOON T+H (Sean has one) | 2 x AAA | £0 | OpenBeken, `sendPOST` | Flash first. The chip is not confirmed. |
| Shelly H&T Gen3. | 4 x AA, about 1 year. | £29.99 to £34.99. | Webhook (HTTP GET). | No flash, local, works from the box. Wakes each minute. Reports at 0.5 °C or 5 %RH change, and at least each 2 hours. |
| ESP32-C3 SuperMini + SHT40 with ESPHome. | USB (mains). | About £10. SHT40: £3.80 to £5.70. ESP32-C3: about £3 to £5 (not checked). Add a USB power supply. | `http_request` POST each minute. | Cheapest. Best accuracy (SHT40 ±0.2 °C). Needs a case and a socket. |
| Xiaomi LYWSD03MMC with pvvx firmware + one ESP32 bridge. | CR2032. | About £4 to £6 each (not checked in the UK), and the ESP32. | BLE to ESPHome, then HTTP. | Cheapest battery sensor for many rooms. The pvvx project warns about board revision B1.6 (from March 2025). |

Buy:

1. **Flash the RISOON first.** It costs nothing, and it shows if Tuya Wi-Fi
   sensors are worth the work.
2. **Shelly H&T Gen3 for each room that has no socket.** It is the only
   battery Wi-Fi sensor here that sends to a local HTTP address with no
   flash.
3. **ESP32-C3 + SHT40 for each room with a socket.** It is the cheapest
   and the most accurate.

Do not buy more Tuya Wi-Fi battery sensors. The board, the chip and the
firmware change from one batch to the next. A new batch can have a fixed
SDK or a BK7238, and then only the soldering route is left. Do not buy
Zigbee sensors for this project.

Sources:

- Shelly H&T Gen3 (battery, report interval, webhooks):
  https://www.shelly.com/blogs/documentation/shelly-h-t-gen3,
  https://www.shelly.com/blogs/documentation/shelly-h-t-gen3-device-smart-control
- UK prices: https://shellystore.co.uk/?p=94049,
  https://smarthomeshopuk.com/products/shelly-h-t-gen3,
  https://thepihut.com/products/shelly-h-t-gen3
- SHT40 breakout: https://thepihut.com/products/adafruit-sensirion-sht40-temperature-humidity-sensor-stemma-qt-qwiic,
  https://shop.pimoroni.com/products/adafruit-sensirion-sht40-temperature-humidity-sensor-stemma-qt-qwiic
- ESPHome HTTP request: https://esphome.io/components/http_request.html
- Tuya Zigbee sensor prices: https://www.onbuy.com/gb/p/2pcs-tuya-smart-temperature-humidity-sensor-zigbee~p143118032/
- LYWSD03MMC firmware and price: https://hackaday.com/2025/01/16/fighting-to-keep-bluetooth-thermometers-hackable
