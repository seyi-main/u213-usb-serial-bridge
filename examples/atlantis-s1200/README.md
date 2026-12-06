# Atlantis OnePower S1200 and NUT

This example uses the UPS's CH340 USB serial interface at 2400 baud,
8 data bits, no parity, and one stop bit. The bridge forwards bytes.
NUT's `nutdrv_hashx` decodes the UPS protocol.

Follow the [mutual TLS guide](../../TLS.md) to prepare a private build,
then apply the S1200 baud rate. Run this from the private firmware
directory and replace the NTP hostname with a reachable time source.

```sh
esphome -s bridge_name atlantis-bridge -s ntp_server ntp.example.org \
  -s serial_baud 2400 compile bridge-mtls.yaml
```

Connect the UPS to the U213's USB host port. Start either relay from the
[TLS guide](../../TLS.md) using the S1200 bridge hostname. In a separate
terminal, pass the relay's printed tty to the NUT driver for one read.

```sh
NUT_STATEPATH="$(mktemp -d)" nutdrv_hashx -s s1200-test \
  -x port=/dev/tty-example -d 1
```

Use a NUT installation that includes `nutdrv_hashx`. Check the driver's
output for the UPS status, load, and battery charge. Stop the test driver
before starting the collector.

## Collect on a Mac

After importing the client identity into Keychain, run the supplied
supervisor from the repository root. Replace the paths, hostname and
certificate fingerprint with your deployment values. The default TLS
port is 8899. Set `--bridge-port` if you changed it in firmware.

```sh
python3 examples/atlantis-s1200/collect-keychain.py \
  --relay /path/to/serial-keychain-relay \
  --ca /path/to/server-ca.pem --fingerprint CLIENT_CERT_SHA256 \
  --host atlantis-bridge.local --nut-prefix /path/to/nut-installation \
  --state /path/to/private-state --log /path/to/atlantis.tsv
```

The supervisor creates the NUT configuration in the state directory
and logs every 30 seconds once live telemetry is available. The local
NUT server binds to `127.0.0.1:3493` by default, with the UPS named
`ups`. Query it from the same Mac.

```sh
upsc ups@127.0.0.1:3493
```

To give the UPS a descriptive name or run alongside an existing NUT
server, add `--ups-name example-ups --nut-port 13493` to the collector
command and query `upsc example-ups@127.0.0.1:13493`. Choose an unused
local port. For each additional collector, use its own state directory,
log file, and local port. `--bridge-port` controls the separate TLS
connection to the U213.

A per-user LaunchAgent with `KeepAlive` can restart the supervisor after
a relay disconnect. Verify fresh rows in the log after a restart. Store
your LaunchAgent, private state and log files outside Git.

- [NUT hash protocol driver](https://networkupstools.org/docs/man/nutdrv_hashx.html)
