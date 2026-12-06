# Mutual TLS for the serial bridge

The client validates the U213's certificate and hostname. The U213
requires a client certificate signed by the configured client CA before
it forwards UART data. The bridge serves one authenticated client at a
time.

## Build with your own credentials

Copy `firmware/` to a private build directory. Use a server certificate
whose DNS subject alternative name matches the U213's hostname, and a
client certificate for the computer that runs the relay. Give the
certificates the `serverAuth` and `clientAuth` extended key usages
respectively. Use a dedicated CA for bridge clients because any valid
client certificate issued by that CA can authenticate.

Create `credentials.h` next to the private copy of `bridge-mtls.yaml`.
Define these null-terminated `inline constexpr unsigned char[]` arrays in
`namespace esphome::serial_tls`. Each array holds one PEM value, including
its boundary lines. A C++ raw string literal can hold the PEM as written.

| Array | Content |
| --- | --- |
| `CLIENT_CA` | CA certificate used to verify client certificates |
| `SERVER_CERT` | U213 server certificate |
| `SERVER_KEY` | Matching U213 private key |

The bridge waits for time synchronization to validate certificate
dates. Supply a reachable NTP server at build time. Run the following in
the private build directory and replace the example values. Apply any
serial settings your device needs before compiling or flashing.

```sh
esphome -s bridge_name serial-bridge -s ntp_server ntp.example.org config bridge-mtls.yaml
esphome -s bridge_name serial-bridge -s ntp_server ntp.example.org compile bridge-mtls.yaml
```

## PEM client

Use the hostname in the server certificate. The printed path is the
temporary terminal that your serial application should open.

```sh
python3 bin/serial-relay.py serial-bridge.local \
  --tls-ca /path/to/server-ca.pem \
  --tls-cert /path/to/client.pem \
  --tls-key /path/to/client.key
```

Supply `--port` if you changed the listener port. Keep the CA private
key, firmware images, and client credentials outside Git. A
password-protected PKCS#12 bundle can serve as a portable backup of the
client identity. Rotate the bridge's client trust if you need to revoke
an identity on this firmware.

## macOS Keychain client

Compile and sign the Swift relay, then install it at its final path
before importing the identity. Its import command restricts use of the
Keychain private key to that signed executable. The passphrase file is
needed for import. Keep it and the PKCS#12 bundle outside Git.

```sh
swiftc -O bin/serial-keychain-relay.swift -o /path/to/serial-keychain-relay
codesign --force --sign - --identifier local.serial.keychain-relay /path/to/serial-keychain-relay
/path/to/serial-keychain-relay --import /path/to/client.p12 /path/to/passphrase-file
/path/to/serial-keychain-relay --check-key CLIENT_CERT_SHA256
/path/to/serial-keychain-relay serial-bridge.local 8899 /path/to/server-ca.pem CLIENT_CERT_SHA256
```

Use the SHA-256 fingerprint of the DER-encoded client certificate,
without separators. Use an ECDSA client key for the `--check-key`
signing check. If the macOS importer rejects a verified PKCS#12 bundle,
a temporary compatibility copy using 3DES encryption and a SHA-1 MAC can
be used for import. Keep the modern bundle for recovery.

The relay uses the Keychain identity without allowing interactive
prompts. The optional final `CONNECT_ADDRESS` argument changes the
connection endpoint while retaining the certificate hostname check.
