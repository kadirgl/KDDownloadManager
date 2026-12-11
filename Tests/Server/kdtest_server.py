#!/usr/bin/env python3
"""KD Download Manager: shared local test server (QA phase 3).

The same scenarios for both apps. The Mac tests use it on 127.0.0.1. The Windows VM reaches it over the
VMware network address (for example 192.168.206.1). Python standard library only; the certificates are made
with openssl at start-up, in a temporary folder that is removed on exit.

    python3 Tests/Server/kdtest_server.py --host 127.0.0.1 --port 47700

Ports: HTTP on --port, HTTPS with a self-signed certificate on +1, HTTPS with an expired certificate on +2.
The content is deterministic: 4 KiB blocks, each the SHA-256 of (seed, block number) repeated, so a byte in the
wrong place changes the hash. GET /_sha?size=N&seed=S gives the expected SHA-256 of a whole file.

Scenarios: the first path segment picks the behaviour, the last one is the file name. Query: size (bytes,
default 3_000_000), seed (default 1), and for some scenarios more (below).

    /file/<name>             Range (206) + ETag + Last-Modified; cd=<variant> adds a Content-Disposition;
                             rate=B (here, /changing and /huge too) limits each response to B bytes per second
    /norange/<name>          200 always, Range ignored, no Accept-Ranges
    /chunked/<name>          chunked transfer encoding, no Content-Length, no Range
    /redirect/<code>/<name>  301/302/307/308 to /file/<name> (same query)
    /loop/<name>             302 to itself forever
    /tohttps/<name>          301 to the self-signed HTTPS port
    /status/<code>/<name>    that status; 429 and 503 with Retry-After: 2
    /dropone/<name>          each request range is cut in the middle once, then served whole
    /dropall/<name>          every response is cut in the middle
    /slow/<name>?rate=B      at most B bytes per second (default 100_000)
    /stall/<name>            headers and 64 KiB, then nothing (up to 10 minutes)
    /changing/<name>         content and ETag follow a seed that /_flip/<name> changes
    /gzipwrong/<name>        gzip body that the client did not ask for, Content-Length of the plain size
    /shortbody/<name>        Content-Length larger than the body, then the connection closes
    /zero/<name>             0 bytes
    /huge/<name>             10 GiB unless size= is given; content made on the fly
    /_sha  /_flip/<name>  /_reset  /_requests (JSON)  /_health
"""

import argparse
import email.utils
import gzip
import hashlib
import json
import os
import shutil
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BLOCK = 4096
DEFAULT_SIZE = 3_000_000
HUGE = 10 * 1024 ** 3
LAST_MODIFIED = email.utils.formatdate(1_700_000_000, usegmt=True)

# Content-Disposition variants for /file/<name>?cd=<variant>. The name the app should pick is in the test list.
DISPOSITIONS = {
    "plain": 'attachment; filename=rapor-2024.pdf',
    "quoted": 'attachment; filename="Yıllık Rapor (son).pdf"',
    "utf8": "attachment; filename*=UTF-8''T%C3%BCrk%C3%A7e%20%C3%87%C4%B1%C4%9F%20%C3%96%C4%9F%C3%BC%C5%9F.pdf",
    "both": "attachment; filename=\"fallback.pdf\"; filename*=UTF-8''%C3%A7ift-ad%C4%B1.pdf",
    "inline": 'inline; filename="belge.txt"',
    "traversal": 'attachment; filename="../../kacak.txt"',
}

state_lock = threading.Lock()
drop_seen = set()
seeds = {}
requests_log = []


def block(seed, index):
    return hashlib.sha256(f"{seed}:{index}".encode()).digest() * (BLOCK // 32)


def content(seed, start, end):
    """Bytes [start, end) of the file with this seed."""
    out = bytearray()
    index = start // BLOCK
    while index * BLOCK < end:
        data = block(seed, index)
        lo = max(start - index * BLOCK, 0)
        hi = min(end - index * BLOCK, BLOCK)
        out += data[lo:hi]
        index += 1
    return bytes(out)


def sha(size, seed):
    digest = hashlib.sha256()
    for offset in range(0, size, 1 << 20):
        digest.update(content(seed, offset, min(offset + (1 << 20), size)))
    return digest.hexdigest()


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "KDTestServer/1.0"

    def log_message(self, fmt, *args):
        if self.server.verbose:
            sys.stderr.write("%s %s\n" % (self.address_string(), fmt % args))

    # --- helpers -----------------------------------------------------------

    def parsed(self):
        url = urllib.parse.urlsplit(self.path)
        query = dict(urllib.parse.parse_qsl(url.query))
        parts = [urllib.parse.unquote(p) for p in url.path.split("/") if p]
        return url, query, parts

    def send(self, status, headers=(), body=b""):
        self.send_response(status)
        for key, value in headers:
            self.send_header(key, value)
        if not any(k.lower() == "content-length" for k, _ in headers):
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body and self.command != "HEAD":
            self.wfile.write(body)

    def json(self, value, status=200):
        self.send(status, [("Content-Type", "application/json")], json.dumps(value).encode())

    def requested_range(self, size):
        header = self.headers.get("Range")
        if not header or not header.startswith("bytes="):
            return None
        first = header[6:].split(",")[0].strip()
        lo, _, hi = first.partition("-")
        if lo == "":
            length = int(hi)
            return max(size - length, 0), size - 1
        lo = int(lo)
        hi = int(hi) if hi else size - 1
        return lo, min(hi, size - 1)

    def stream(self, seed, start, end, rate=None, cut_at=None):
        """Writes [start, end) in 64 KiB pieces; cut_at closes the connection there."""
        if self.command == "HEAD":
            return
        position = start
        began = time.monotonic()
        while position < end:
            stop = min(position + 65536, end)
            if cut_at is not None and stop >= cut_at:
                if cut_at > position:
                    self.wfile.write(content(seed, position, cut_at))
                self.wfile.flush()
                self.close_connection = True
                try:
                    self.connection.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
                return
            self.wfile.write(content(seed, position, stop))
            position = stop
            if rate:
                ahead = (position - start) / rate - (time.monotonic() - began)
                if ahead > 0:
                    time.sleep(ahead)

    def serve_file(self, name, query, seed, size, ranges=True, extra=(), rate=None, cut=None):
        etag = f'"{seed}-{size}"'
        headers = [("Content-Type", "application/octet-stream"), ("Last-Modified", LAST_MODIFIED)]
        if ranges:
            headers += [("Accept-Ranges", "bytes"), ("ETag", etag)]
        headers += list(extra)
        wanted = self.requested_range(size) if ranges else None
        if wanted and wanted[0] >= size and size > 0:
            self.send(416, [("Content-Range", f"bytes */{size}")])
            return
        if wanted and size > 0:
            lo, hi = wanted
            self.send_response(206)
            for key, value in headers:
                self.send_header(key, value)
            self.send_header("Content-Range", f"bytes {lo}-{hi}/{size}")
            self.send_header("Content-Length", str(hi - lo + 1))
            self.end_headers()
            start, end = lo, hi + 1
        else:
            self.send_response(200)
            for key, value in headers:
                self.send_header(key, value)
            self.send_header("Content-Length", str(size))
            self.end_headers()
            start, end = 0, size
        cut_at = None
        if cut == "once" and self.first_time(name, start):
            cut_at = start + max((end - start) // 2, 1)
        elif cut == "all":
            # Never the last byte: halving alone lets a client that retries at once (aria2 on Windows) creep up
            # to the end and finish the file (QA phase 5); "every response is cut" must really never complete.
            cut_at = min(start + max((end - start) // 2, 1), size - 1)
        self.stream(seed, start, end, rate=rate, cut_at=cut_at)

    def first_time(self, name, start):
        key = (name, start)
        with state_lock:
            if key in drop_seen:
                return False
            drop_seen.add(key)
            return True

    # --- routing -----------------------------------------------------------

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        url, query, parts = self.parsed()
        with state_lock:
            requests_log.append({"method": self.command, "path": self.path,
                                 "range": self.headers.get("Range"), "time": time.time()})
            del requests_log[:-2000]
        try:
            self.route(url, query, parts)
        except (BrokenPipeError, ConnectionResetError, ssl.SSLError):
            self.close_connection = True

    def route(self, url, query, parts):
        if not parts:
            return self.send(200, [("Content-Type", "text/plain")], b"KD test server\n")
        kind, rest = parts[0], parts[1:]
        size = int(query.get("size", DEFAULT_SIZE))
        seed = query.get("seed", "1")
        name = rest[-1] if rest else "file.bin"
        rate = int(query["rate"]) if "rate" in query else None

        if kind == "_health":
            return self.json({"ok": True, "https": self.server.https_ports})
        if kind == "_sha":
            return self.json({"sha256": sha(size, seed), "size": size})
        if kind == "_reset":
            with state_lock:
                drop_seen.clear(); seeds.clear(); requests_log.clear()
            return self.json({"ok": True})
        if kind == "_requests":
            with state_lock:
                return self.json(list(requests_log))
        if kind == "_flip":
            with state_lock:
                seeds[name] = seeds.get(name, 0) + 1
                return self.json({"generation": seeds[name]})

        if kind == "file":
            extra = []
            if query.get("cd") in DISPOSITIONS:
                # Raw UTF-8 bytes, as many servers send them; http.server would write the header as latin-1.
                extra.append(("Content-Disposition", DISPOSITIONS[query["cd"]].encode().decode("latin-1")))
            return self.serve_file(name, query, seed, size, extra=extra, rate=rate)
        if kind == "norange":
            return self.serve_file(name, query, seed, size, ranges=False)
        if kind == "chunked":
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            if self.command == "HEAD":
                return
            for offset in range(0, size, 50_000):
                piece = content(seed, offset, min(offset + 50_000, size))
                self.wfile.write(f"{len(piece):x}\r\n".encode() + piece + b"\r\n")
            self.wfile.write(b"0\r\n\r\n")
            return
        if kind == "redirect" and rest and rest[0].isdigit():
            target = "/file/" + urllib.parse.quote(name) + ("?" + url.query if url.query else "")
            return self.send(int(rest[0]), [("Location", target)])
        if kind == "loop":
            return self.send(302, [("Location", url.path + ("?" + url.query if url.query else ""))])
        if kind == "tohttps":
            host = self.headers.get("Host", "127.0.0.1").rsplit(":", 1)[0]
            target = f"https://{host}:{self.server.https_ports[0]}/file/{urllib.parse.quote(name)}"
            return self.send(301, [("Location", target + ("?" + url.query if url.query else ""))])
        if kind == "status" and rest and rest[0].isdigit():
            code = int(rest[0])
            headers = [("Content-Type", "text/html; charset=utf-8")]
            if code in (429, 503):
                headers.append(("Retry-After", "2"))
            return self.send(code, headers, f"<html><body>{code}</body></html>".encode())
        if kind == "dropone":
            return self.serve_file(name, query, seed, size, cut="once")
        if kind == "dropall":
            return self.serve_file(name, query, seed, size, cut="all")
        if kind == "slow":
            return self.serve_file(name, query, seed, size, rate=int(query.get("rate", 100_000)))
        if kind == "stall":
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(size))
            self.end_headers()
            if self.command == "HEAD":
                return
            self.wfile.write(content(seed, 0, min(65536, size)))
            self.wfile.flush()
            time.sleep(600)
            return
        if kind == "changing":
            with state_lock:
                generation = seeds.get(name, 0)
            return self.serve_file(name, query, f"{seed}.{generation}", size, rate=rate)
        if kind == "gzipwrong":
            body = gzip.compress(content(seed, 0, size), compresslevel=1)
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Encoding", "gzip")
            self.send_header("Content-Length", str(size))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)
            self.close_connection = True
            return
        if kind == "shortbody":
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(size))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(content(seed, 0, size // 2))
            self.close_connection = True
            return
        if kind == "zero":
            return self.send(200, [("Content-Type", "application/octet-stream"), ("Accept-Ranges", "bytes")])
        if kind == "huge":
            return self.serve_file(name, query, seed, int(query.get("size", HUGE)), rate=rate)
        self.send(404, [("Content-Type", "text/plain")], b"unknown scenario\n")


class Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True
    request_queue_size = 64


def make_certificates(folder, host):
    """Self-signed (valid now) and expired certificates for host; openssl is required."""
    openssl = shutil.which("openssl")
    if not openssl:
        sys.exit("openssl not found")
    alt = f"subjectAltName=IP:{host}" if host.replace(".", "").isdigit() else f"subjectAltName=DNS:{host}"
    paths = {}
    for label, dates in (("self", ["-days", "30"]),
                         ("expired", ["-not_before", "20200101000000Z", "-not_after", "20210101000000Z"])):
        key, cert = os.path.join(folder, label + ".key"), os.path.join(folder, label + ".pem")
        subprocess.run([openssl, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", cert,
                        "-subj", f"/CN={host}", "-addext", alt, *dates],
                       check=True, capture_output=True)
        paths[label] = (cert, key)
    return paths


def start(host, port, handler, verbose, certificate=None, https_ports=()):
    server = Server((host, port), handler)
    server.verbose = verbose
    server.https_ports = list(https_ports)
    if certificate:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(*certificate)
        server.socket = context.wrap_socket(server.socket, server_side=True)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--host", default="127.0.0.1",
                        help="address to listen on: 127.0.0.1, or the VMware network address for the VM")
    parser.add_argument("--port", type=int, default=47700)
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()

    folder = tempfile.mkdtemp(prefix="kdtest-certs-")
    try:
        certs = make_certificates(folder, args.host)
        https = [args.port + 1, args.port + 2]
        servers = [start(args.host, args.port, Handler, args.verbose, https_ports=https),
                   start(args.host, https[0], Handler, args.verbose, certs["self"], https),
                   start(args.host, https[1], Handler, args.verbose, certs["expired"], https)]
        print(f"KD test server: http://{args.host}:{args.port}  https(self-signed): {https[0]}  "
              f"https(expired): {https[1]}", flush=True)
        while True:
            time.sleep(3600)
    except KeyboardInterrupt:
        pass
    finally:
        shutil.rmtree(folder, ignore_errors=True)
        for server in locals().get("servers", []):
            server.shutdown()


if __name__ == "__main__":
    main()
