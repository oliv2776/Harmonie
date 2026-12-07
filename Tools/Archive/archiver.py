#!/usr/bin/env python3
"""Archive l'interface web de Harmony Desktop pour pouvoir la resservir hors ligne.

  archiver.py fetch [--out DOSSIER] [--start URL] [--urls FICHIER] [--hosts SUFFIXES] [--max N]
  archiver.py serve DOSSIER [--port 8080]

`fetch` part de la page d'entrée, suit les références qu'il trouve (HTML, JS, CSS, JSON)
sur les hôtes autorisés et enregistre chaque fichier sous DOSSIER/<hôte>/<chemin>, avec un
`manifest.json` (URL, fichier, taille, SHA-256, statut). `--urls` ajoute des URL à la main,
une par ligne : c'est le complément indispensable, car l'application charge des modules
dynamiquement (AMD) et une lecture du code ne les voit pas tous. Pour les récupérer, lancer
Native avec HARMONIE_TRACE=1, se connecter, puis :
    grep -o 'https://[^" ]*myharmony[^" ]*' ~/Library/Logs/HarmonieNatif.log | sort -u > urls.txt

`serve` sert l'archive en local (http://127.0.0.1:PORT/<hôte>/<chemin>).

Limite : l'interface a aussi besoin des services de Logitech (compte, base d'appareils).
Cette archive ne conserve que les fichiers statiques, pas ces services.
"""
import argparse
import hashlib
import http.server
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import deque

START = ("https://sl.dhg.myharmony.com/desktop/2/production/_en.desktop-app.html"
         "?discoveryUrl=https://svcs.myharmony.com/Discovery/Discovery.svc&susChannel=Production")
HOTES = (".myharmony.com", "myharmony.com")
TEXTE = ("html", "javascript", "ecmascript", "css", "json", "xml", "text")
EXT = r"js|css|json|html|htm|png|jpe?g|gif|svg|woff2?|ttf|eot|ico|xml|txt|map"
MOTIFS = (
    re.compile(r"""(?:src|href|data-[a-z-]+)\s*=\s*["']([^"'#]+)["']""", re.I),
    re.compile(r"""url\(\s*["']?([^)"']+)["']?\s*\)""", re.I),
    re.compile(r"""["']((?:https?:)?//[^"'\s<>\\]+|[^"'\s<>\\]+\.(?:%s)(?:\?[^"'\s<>\\]*)?)["']""" % EXT, re.I),
    re.compile(r"""https?://[^\s"'<>)\\]+""", re.I),
)


def hote_ok(url: str, suffixes) -> bool:
    h = urllib.parse.urlsplit(url).hostname or ""
    return any(h == s.lstrip(".") or h.endswith(s if s.startswith(".") else "." + s) for s in suffixes)


def references(texte: str, base: str, suffixes) -> set[str]:
    trouvees = set()
    for motif in MOTIFS:
        for m in motif.finditer(texte):
            brut = (m.group(1) if m.groups() else m.group(0)).strip()
            if not brut or brut.startswith(("data:", "javascript:", "mailto:", "#", "{", "$")) or "{{" in brut:
                continue
            try:
                url = urllib.parse.urljoin(base, brut)
            except ValueError:
                continue
            url = urllib.parse.urldefrag(url)[0]
            if url.startswith(("http://", "https://")) and hote_ok(url, suffixes):
                trouvees.add(url)
    return trouvees


def chemin_local(sortie: str, url: str) -> str:
    p = urllib.parse.urlsplit(url)
    chemin = urllib.parse.unquote(p.path) or "/"
    if chemin.endswith("/"):
        chemin += "index.html"
    parties = [x for x in chemin.split("/") if x not in ("", ".", "..")]
    nom = os.path.join(sortie, (p.hostname or "hote"), *parties)
    if p.query:   # la même page avec une autre requête est un autre fichier
        base, ext = os.path.splitext(nom)
        nom = f"{base}__{hashlib.sha1(p.query.encode()).hexdigest()[:8]}{ext}"
    return nom


def recuperer(url: str, delai: float):
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 MHDesktopClient/1.0.303",
                                               "X-Harmony-Client": "MHDesktopClient/1.0.303"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.status, r.headers.get("Content-Type", ""), r.read(20_000_000)


def fetch(args) -> int:
    suffixes = tuple(s.strip() for s in args.hosts.split(",") if s.strip())
    file = deque([args.start])
    if args.urls:
        with open(args.urls, encoding="utf-8") as f:
            file.extend(u.strip() for u in f if u.strip().startswith("http") and hote_ok(u.strip(), suffixes))
    vus, manifeste = set(), []
    os.makedirs(args.out, exist_ok=True)
    while file and len(manifeste) < args.max:
        url = file.popleft()
        if url in vus:
            continue
        vus.add(url)
        entree = {"url": url, "date": time.strftime("%Y-%m-%dT%H:%M:%S")}
        try:
            statut, type_, corps = recuperer(url, args.delay)
            fichier = chemin_local(args.out, url)
            os.makedirs(os.path.dirname(fichier), exist_ok=True)
            with open(fichier, "wb") as f:
                f.write(corps)
            entree.update(statut=statut, type=type_, fichier=os.path.relpath(fichier, args.out),
                          octets=len(corps), sha256=hashlib.sha256(corps).hexdigest())
            if any(t in type_.lower() for t in TEXTE) or url.endswith((".js", ".css", ".json", ".html")):
                for u in references(corps.decode("utf-8", "replace"), url, suffixes):
                    if u not in vus:
                        file.append(u)
        except (urllib.error.URLError, OSError, ValueError) as err:
            entree.update(statut=getattr(err, "code", None), erreur=str(err)[:200])
        manifeste.append(entree)
        time.sleep(args.delay)
    with open(os.path.join(args.out, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifeste, f, ensure_ascii=False, indent=1)
    ok = sum(1 for e in manifeste if "sha256" in e)
    print(f"{ok} fichier(s) archivé(s), {len(manifeste) - ok} échec(s), {len(file)} URL restantes (limite --max)")
    for e in manifeste:
        if "sha256" not in e:
            print(f"  échec {e.get('statut')}: {e['url'][:110]}")
    return 0 if ok else 1


def servir(args) -> int:
    racine = os.path.abspath(args.dossier)

    class H(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *a, **k):
            super().__init__(*a, directory=racine, **k)
    print(f"http://127.0.0.1:{args.port}/<hôte>/<chemin>  (dossier {racine})")
    http.server.ThreadingHTTPServer(("127.0.0.1", args.port), H).serve_forever()
    return 0


def main(argv=None) -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sp = p.add_subparsers(dest="cmd", required=True)
    f = sp.add_parser("fetch")
    f.add_argument("--out", default="archive-interface-logitech")
    f.add_argument("--start", default=START)
    f.add_argument("--urls")
    f.add_argument("--hosts", default=",".join(HOTES))
    f.add_argument("--max", type=int, default=3000)
    f.add_argument("--delay", type=float, default=0.1)
    s = sp.add_parser("serve")
    s.add_argument("dossier")
    s.add_argument("--port", type=int, default=8080)
    a = p.parse_args(argv)
    return fetch(a) if a.cmd == "fetch" else servir(a)


if __name__ == "__main__":
    sys.exit(main())
