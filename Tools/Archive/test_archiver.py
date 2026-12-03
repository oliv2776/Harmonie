#!/usr/bin/env python3
"""Test de l'archiveur contre un faux site local. Lancer : python3 -I Tools/Archive/test_archiver.py"""
import importlib.util
import json
import os
import tempfile
import threading
import http.server
import unittest

ICI = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("archiver", os.path.join(ICI, "archiver.py"))
arch = importlib.util.module_from_spec(spec)
spec.loader.exec_module(arch)

SITE = {
    "/app/index.html": ("text/html", '<link href="css/s.css" rel="stylesheet"><script src="js/app.js"></script>'),
    "/app/css/s.css": ("text/css", "body{background:url('../img/fond.png')}"),
    "/app/js/app.js": ("application/javascript",
                       'var a="../data/conf.json"; var b="https://exemple.invalid/x.js"; var c="mod/sans-extension";'),
    "/app/img/fond.png": ("image/png", "PNG"),
    "/app/data/conf.json": ("application/json", '{"logo":"../img/logo.svg"}'),
    "/app/img/logo.svg": ("image/svg+xml", "<svg/>"),
}


class Faux(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        chemin = self.path.split("?")[0]
        if chemin in SITE:
            type_, corps = SITE[chemin]
            self.send_response(200); self.send_header("Content-Type", type_); self.end_headers()
            self.wfile.write(corps.encode())
        else:
            self.send_response(404); self.end_headers()

    def log_message(self, *a):
        pass


class Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Faux)
        cls.port = cls.srv.server_address[1]
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()

    def test_references_et_hotes(self):
        refs = arch.references('<script src="a.js"></script><img src="https://autre.com/x.png">'
                               "<a href='/b/c.css'>x</a> url(d.png) \"e/f.json\"",
                               "https://sl.dhg.myharmony.com/app/index.html", ("myharmony.com",))
        self.assertEqual(refs, {"https://sl.dhg.myharmony.com/app/a.js", "https://sl.dhg.myharmony.com/b/c.css",
                                "https://sl.dhg.myharmony.com/app/d.png", "https://sl.dhg.myharmony.com/app/e/f.json"})

    def test_chemin_local_sans_evasion(self):
        c = arch.chemin_local("/sortie", "https://h.myharmony.com/a/../../etc/passwd")
        self.assertTrue(c.startswith("/sortie/h.myharmony.com/"))
        self.assertNotIn("..", c)

    def test_fetch_suit_les_references(self):
        with tempfile.TemporaryDirectory() as d:
            code = arch.main(["fetch", "--out", d, "--start", f"http://127.0.0.1:{self.port}/app/index.html",
                              "--hosts", "127.0.0.1", "--delay", "0"])
            self.assertEqual(code, 0)
            man = json.load(open(os.path.join(d, "manifest.json")))
            ok = {e["url"].split(str(self.port))[1] for e in man if "sha256" in e}
            self.assertEqual(ok, set(SITE))                      # tout, y compris le logo cité par le JSON
            self.assertTrue(os.path.exists(os.path.join(d, "127.0.0.1", "app", "img", "logo.svg")))
            self.assertEqual(sum(1 for e in man if "sha256" not in e), 0)   # l'hôte étranger n'est pas visité

    def test_urls_supplementaires(self):
        with tempfile.TemporaryDirectory() as d:
            lst = os.path.join(d, "u.txt")
            open(lst, "w").write(f"http://127.0.0.1:{self.port}/app/img/logo.svg\nhttp://autre.invalid/x\n")
            arch.main(["fetch", "--out", d, "--start", f"http://127.0.0.1:{self.port}/app/img/fond.png",
                       "--urls", lst, "--hosts", "127.0.0.1", "--delay", "0"])
            man = json.load(open(os.path.join(d, "manifest.json")))
            self.assertEqual(len(man), 2)


if __name__ == "__main__":
    unittest.main(verbosity=2)
