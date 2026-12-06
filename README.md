# U213 USB serial-over-Ethernet bridge

Use a PoE-powered M5Stack Unit PoE-P4 (U213) to connect a USB serial
device to a computer over Ethernet. The firmware forwards bytes in
both directions. The client exposes a temporary local serial port to
the application that speaks the device's protocol.

```text
USB serial device <-> U213 <-> Ethernet (mutual TLS) <-> client serial port <-> application
```

The configuration targets the original pre-v3 ESP32-P4 U213 and one USB
serial channel. Use the U213's USB host port for the device and its
programming port to flash firmware. The bridge handles serial byte
streams. USB drives, webcams, and other devices that require native USB
enumeration need a different transport.

## Configure and build

Use ESPHome 2026.11.1. The shared [hardware profile](firmware/u213.yaml)
defaults to CH340 at 9600 baud, 8 data bits, no parity, and one stop bit.
Select a USB UART driver supported by your ESPHome version that matches
the device's USB interface. Set the serial parameters to the device's
requirements. The client port transports bytes, so set the actual line
parameters in firmware.

| Build substitution | Default | Purpose |
| --- | --- | --- |
| `bridge_name` | `u213-serial-bridge` | Device name |
| `bridge_port` | `8899` | TCP listener port |
| `serial_type` | `ch340` | ESPHome USB UART driver |
| `serial_baud` | `9600` | Baud rate |
| `serial_data_bits` | `8` | Data bits per character |
| `serial_parity` | `NONE` | Parity |
| `serial_stop_bits` | `1` | Stop bits |

Follow [mutual TLS setup](TLS.md) for deployment. For an isolated bench
test, `firmware/bridge.yaml` uses ESPHome's upstream UART TCP component.
The bench listener passes unencrypted data and filters by source IPv4
address. Set `collector_ip` to the bench client's address. The address
below is a documentation placeholder.

```sh
esphome -s collector_ip 192.0.2.10 -s serial_baud 115200 config firmware/bridge.yaml
esphome -s collector_ip 192.0.2.10 -s serial_baud 115200 compile firmware/bridge.yaml
```

Confirm the chip revision and back up the factory flash before uploading
over the programming port. After flashing, connect the device to the
USB host port and connect Ethernet. For the bench build, run
`python3 bin/serial-relay.py u213-serial-bridge.local` and open the
printed terminal in your serial application. If a connection drops,
restart the relay and reopen the new terminal in the application.

## Example and deployment files

The [Atlantis OnePower S1200 example](examples/atlantis-s1200/README.md)
uses CH340 at 2400 baud and Network UPS Tools for telemetry. Its
Mac collector supports a configurable UPS name and local NUT port.

Keep real network addresses, certificate material, configuration
overrides, flash images, device backups, and logs outside this repo.
Compiled firmware can embed a private key.

- [M5Stack hardware and download mode](https://docs.m5stack.com/en/unit/Unit_PoE-P4)
- [ESPHome USB UART](https://esphome.io/components/usb_uart/)
- [ESPHome UART TCP](https://esphome.io/components/uart_tcp/)

## License

The project's original code is licensed under the GNU General Public
License, version 3 only (`GPL-3.0-only`). See [LICENSE](LICENSE).

## Third-party software

- **ESPHome** provides the build tools and firmware runtime. The C++
  runtime is GPLv3 and the Python tooling is MIT-licensed.
  [ESPHome 2026.11.1 license](https://github.com/esphome/esphome/blob/2026.11.1/LICENSE)
- **ESP-IDF** provides the ESP32-P4 platform, networking and TLS APIs.
  Espressif's original source uses Apache 2.0. Bundled libraries have
  their own terms. [ESP-IDF license information](https://docs.espressif.com/projects/esp-idf/en/latest/esp32p4/COPYRIGHT.html)
- **Network UPS Tools (NUT)** is installed separately for the Atlantis
  S1200 example. The example runs the installed NUT driver, server and
  logging tools. [NUT 2.8.5 licensing](https://github.com/networkupstools/nut/blob/v2.8.5/COPYING)
- The Python clients use the Python standard library. The Swift relay
  uses macOS system frameworks, including Security, Network and CryptoKit.

Distribute firmware binaries with the corresponding source for that
build, including its configuration and build scripts, and preserve the
applicable third-party license and copyright notices.
