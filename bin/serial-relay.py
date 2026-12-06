#!/usr/bin/env python3
"""Expose a U213 serial stream as a temporary serial port."""

import argparse
import os
import pty
import select
import socket
import ssl
import sys
import tty


def relay(sock):
    master, slave = pty.openpty()
    try:
        tty.setraw(slave)
        print(os.ttyname(slave), flush=True)
        # The serial application must reopen the tty after a disconnect.
        socket_timeout = sock.gettimeout()
        read_needs_write = False
        while True:
            buffered = isinstance(sock, ssl.SSLSocket) and sock.pending()
            read_fds = [master] if read_needs_write else [sock, master]
            write_fds = [sock] if read_needs_write else []
            readable, writable, _ = select.select(
                read_fds, write_fds, [], 0 if buffered and not read_needs_write else None,
            )
            if master in readable:
                sock.sendall(os.read(master, 512))
            if sock in readable or sock in writable or (buffered and not read_needs_write):
                # TLS control records can make the socket readable before any
                # application bytes arrive. Keep servicing the serial port.
                sock.setblocking(False)
                try:
                    data = sock.recv(512)
                except (BlockingIOError, ssl.SSLWantReadError):
                    read_needs_write = False
                    continue
                except ssl.SSLWantWriteError:
                    read_needs_write = True
                    continue
                finally:
                    sock.settimeout(socket_timeout)
                read_needs_write = False
                if not data:
                    raise ConnectionError("U213 closed the TCP connection")
                pending = memoryview(data)
                while pending:
                    pending = pending[os.write(master, pending):]
    finally:
        os.close(slave)
        os.close(master)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("host", help="U213 IPv4 address or local hostname")
    parser.add_argument("--port", type=int, default=8899)
    parser.add_argument("--tls-ca", help="PEM CA certificate for the bridge")
    parser.add_argument("--tls-cert", help="PEM collector certificate")
    parser.add_argument("--tls-key", help="PEM collector private key")
    args = parser.parse_args()
    credentials = (args.tls_ca, args.tls_cert, args.tls_key)
    if any(credentials) and not all(credentials):
        parser.error("--tls-ca, --tls-cert and --tls-key are required together")

    try:
        with socket.create_connection((args.host, args.port), timeout=5) as sock:
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            if args.tls_ca:
                context = ssl.create_default_context(cafile=args.tls_ca)
                context.minimum_version = ssl.TLSVersion.TLSv1_2
                context.load_cert_chain(args.tls_cert, args.tls_key)
                with context.wrap_socket(sock, server_hostname=args.host) as secured:
                    relay(secured)
            else:
                relay(sock)
    except KeyboardInterrupt:
        return 0
    except OSError as error:
        print(f"Serial bridge stopped: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
