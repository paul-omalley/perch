#!/usr/bin/env python3
"""A WebDAV server for testing Perch sync: Basic auth, ETags, and real If-Match / If-None-Match handling.
Files live in memory under one root. Every request is appended to the log file given as argv[2]."""
import base64, hashlib, sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1]); LOG = sys.argv[2]
USER, PASS = "paul", "test-password"
LOCK = threading.Lock()
FILES = {}        # path -> bytes
FOLDERS = set()   # existing collections, e.g. "/perch-sync"

def etag(data): return '"' + hashlib.sha1(data).hexdigest()[:16] + '"'

class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def _log(self, status):
        with open(LOG, "a") as f:
            f.write(f"{self.command} {self.path} If-Match={self.headers.get('If-Match')} If-None-Match={self.headers.get('If-None-Match')} -> {status}\n")
    def _send(self, status, body=b"", headers=None):
        self.send_response(status)
        for k, v in (headers or {}).items(): self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD": self.wfile.write(body)
        self._log(status)
    def _auth(self):
        want = "Basic " + base64.b64encode(f"{USER}:{PASS}".encode()).decode()
        if self.headers.get("Authorization") != want:
            self._send(401, b"no", {"WWW-Authenticate": 'Basic realm="perch"'}); return False
        return True
    def _body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return self.rfile.read(n) if n else b""
    def do_OPTIONS(self):
        self._send(200, b"", {"DAV": "1", "Allow": "OPTIONS, GET, PUT, DELETE, PROPFIND, MKCOL"})
    def do_PROPFIND(self):
        self._body()
        if not self._auth(): return
        p = self.path.rstrip("/") or "/"
        with LOCK:
            if p in FILES:
                x = f'<?xml version="1.0"?><d:multistatus xmlns:d="DAV:"><d:response><d:href>{p}</d:href><d:propstat><d:prop><d:getetag>{etag(FILES[p])}</d:getetag><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>'
                self._send(207, x.encode(), {"Content-Type": "application/xml"})
            elif p in FOLDERS:
                x = f'<?xml version="1.0"?><d:multistatus xmlns:d="DAV:"><d:response><d:href>{p}/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>'
                self._send(207, x.encode(), {"Content-Type": "application/xml"})
            else: self._send(404)
    def do_MKCOL(self):
        self._body()
        if not self._auth(): return
        p = self.path.rstrip("/")
        with LOCK:
            if p in FOLDERS: self._send(405)
            else: FOLDERS.add(p); self._send(201)
    def do_GET(self):
        if not self._auth(): return
        with LOCK:
            data = FILES.get(self.path)
            if data is None: self._send(404); return
            tag = etag(data)
            if self.headers.get("If-None-Match") == tag: self._send(304, b"", {"ETag": tag}); return
            self._send(200, data, {"ETag": tag, "Content-Type": "application/json"})
    def do_PUT(self):
        data = self._body()
        if not self._auth(): return
        parent = self.path.rsplit("/", 1)[0]
        with LOCK:
            if parent not in FOLDERS: self._send(409); return
            cur = etag(FILES[self.path]) if self.path in FILES else None
            im, inm = self.headers.get("If-Match"), self.headers.get("If-None-Match")
            if im is not None and im != cur: self._send(412); return
            if inm == "*" and cur is not None: self._send(412); return
            existed = cur is not None
            FILES[self.path] = data
            self._send(204 if existed else 201, b"", {"ETag": etag(data)})
    def do_DELETE(self):
        if not self._auth(): return
        with LOCK:
            if FILES.pop(self.path, None) is None: self._send(404)
            else: self._send(204)

ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
