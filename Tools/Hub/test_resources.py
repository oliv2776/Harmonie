"""Verifie le service de ressources du hub (resource_core.h / hot_wire.h) contre une implementation
independante : compile esphome/tests/resources_cli.cpp, lui donne une ressource compressee par zlib,
puis redecode les trames 32 octets (checksum, fragments, varints, CRC-32/BZIP2, zlib) et compare le JSON.
Lancer : python3 -I Tools/Hub/test_resources.py"""
import binascii, json, os, random, subprocess, tempfile, zlib

RACINE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(RACINE, "esphome", "tests", "resources_cli.cpp")


def crc_bzip2(d):
    c = 0xFFFFFFFF
    for b in d:
        c ^= b << 24
        for _ in range(8):
            c = ((c << 1) ^ 0x04C11DB7) & 0xFFFFFFFF if c & 0x80000000 else (c << 1) & 0xFFFFFFFF
    return ~c & 0xFFFFFFFF


def varint(b, i):
    v = s = 0
    while True:
        x = b[i]; i += 1
        v |= (x & 0x7F) << s; s += 7
        if not x & 0x80:
            return v, i


def deflate_sync(raw):
    o = zlib.compressobj(6, zlib.DEFLATED, -15)
    return o.compress(raw) + o.flush(zlib.Z_SYNC_FLUSH)


FENETRE = 8   # HOT_FENETRE : paquets par fenetre (hot_wire.h)


def reassembler(lignes):
    """Trames -> flux zlib. Verifie checksum, fenetres 0x40|n (ack + position), index 0x60|i, marques 0x10."""
    flux = b""
    for k, l in enumerate(lignes):
        t = bytes.fromhex(l)
        assert len(t) == 32 and sum(t[:32]) & 0xFF == 0, "checksum de trame"
        assert t[1] == 0x12 and t[2] == 0x42
        h = t[3]
        d = t[4:31]
        if k == 0:
            assert h & 0xE0 == 0x20, "premiere trame"
        elif k % FENETRE == 0:
            assert h & 0xE0 == 0x40, "debut de fenetre"
            _, j = varint(d, 0)
            pos, j = varint(d, j)
            d = d[j:]
        else:
            assert h & 0xE0 == 0x60 and (h & 0x0F) == ((k % FENETRE - 1) & 0x0F), "index de continuation"
        fin = k == len(lignes) - 1 or k % FENETRE == FENETRE - 1
        assert bool(h & 0x10) == fin, "marque de derniere trame (objet ou fenetre)"
        flux += d
    return flux


def decoder(lignes):
    """Trames -> (ack, type, compteur, JSON). Leve AssertionError si le fil est incorrect."""
    flux = reassembler(lignes)
    ack, i = varint(flux, 0)
    lg, i = varint(flux, i)
    ver, i = varint(flux, i)
    crc, i = varint(flux, i)
    typ, i = varint(flux, i)
    cpt, i = varint(flux, i)
    z = flux[i:i + lg]
    assert ver == 513 and crc == crc_bzip2(z), "CRC du flux"
    assert not flux[i + lg:].strip(b"\0"), "octets en trop"
    return ack, typ, cpt, json.loads(zlib.decompress(z))


def decoder_fichier(lignes):
    """Reponse a hot.1.data.resource : JSON puis, collés, les octets du fichier."""
    flux = reassembler(lignes)
    i = 0
    for _ in range(6):
        _, i = varint(flux, i)
    lg = varint(flux, 1)[0]
    brut = zlib.decompress(flux[i:i + lg])
    entete, fin = json.JSONDecoder().raw_decode(brut.decode())
    return entete, brut[len(brut.decode()[:fin].encode()):]


def fichier(nom):
    return {"id": 8, "cmd": "data.resource", "data": {"file": "/data/resources/%s.json" % nom}}


def lancer(tmp, nom, etag, raw_json, requete, morceau=700):
    brut = json.dumps(raw_json, separators=(",", ":")).encode()
    d = deflate_sync(brut)
    fd, fq = os.path.join(tmp, "d.bin"), os.path.join(tmp, "q.json")
    open(fd, "wb").write(d); open(fq, "w").write(json.dumps(requete, separators=(",", ":")))
    exe = os.path.join(tmp, "cli")
    if not os.path.exists(exe):
        subprocess.run(["g++", "-std=c++17", "-O1", "-o", exe, SRC], check=True)
    r = subprocess.run([exe, nom, etag, "h-" + etag, fd, str(len(brut)), str(zlib.adler32(brut)), fq, str(morceau)],
                       capture_output=True, text=True)
    assert r.returncode == 0, (r.returncode, r.stderr)
    sortie = r.stdout.split("\n")
    return sortie[0], [l for l in sortie[1:] if l], brut


def requete(op, uri, etag=None):
    p = {"uri": uri}
    if etag:
        p["etag"] = etag
    return {"id": 7, "uri": "proxy.resource?" + op, "params": p}


def main():
    with tempfile.TemporaryDirectory() as tmp:
        grosse = {"Devices": [{"Id": i, "Name": "Appareil %d" % i, "Cmd": ["c%03d" % k for k in range(30)]}
                              for i in range(60)]}
        # DeviceList (comme ActivityList, MapList, CapabilityList) : la telecommande ignore
        # « resource » du get et lit le fichier envoye par hot.1.data.resource -> en-tete seul.
        act, tr, brut = lancer(tmp, "DeviceList", "e1", grosse, requete("get", "harmony://Account/1/DeviceList"))
        assert act == "ACTION getEntete", act
        _, typ, cpt, rep = decoder(tr)
        assert typ == 9 | 0x80 and cpt == 5
        assert rep["id"] == 7 and rep["code"] == 200 and rep["data"]["code"] == "200"
        assert rep["data"]["etag"] == "e1" and rep["data"]["resource"] == {} and len(tr) <= 10
        act, tr, _ = lancer(tmp, "DeviceList", "e1", grosse, fichier("DeviceList"))
        assert act == "ACTION fichier", act
        entete, contenu = decoder_fichier(tr)
        assert entete["code"] == 200 and entete["data"] == {} and contenu == brut
        print("get 200 : en-tete ; data.resource : %d octets JSON -> %d trames" % (len(brut), len(tr)))
        act, tr, _ = lancer(tmp, "DeviceList", "e1", grosse, fichier("Inconnue"))
        assert act == "ACTION fichier404"
        act, tr, _ = lancer(tmp, "Settings", "s1", grosse, requete("get", "harmony://Account/1/Remote/2/Settings"))
        assert act == "ACTION get" and decoder(tr)[3]["data"]["resource"] == grosse
        act, tr, _ = lancer(tmp, "DeviceList", "e1", grosse, requete("get", "harmony://Account/1/DeviceList", "e1"))
        assert act == "ACTION get304"
        rep = decoder(tr)[3]
        assert rep["data"]["code"] == "304" and "resource" not in rep["data"] and len(tr) <= 4
        act, tr, _ = lancer(tmp, "DeviceList", "e2", grosse, requete("get", "harmony://Account/1/DeviceList", "e1"))
        assert act == "ACTION getEntete" and decoder(tr)[3]["data"]["etag"] == "e2"
        act, tr, _ = lancer(tmp, "DeviceList", "e1", grosse, requete("get", "harmony://Account/1/Nope"))
        assert act == "ACTION get404" and decoder(tr)[3]["data"]["code"] == "404"
        act, tr, _ = lancer(tmp, "Settings", "s1", {"a": 1}, requete("put", "harmony://Remote/2/Settings", "s9"))
        assert act == "ACTION put" and decoder(tr)[3]["data"]["code"] == "204"
        for n in (0, 1, 2, 30, 200, 3000, 20000):
            petit = {"k": "x" * n}
            for m in (1, 13, 700, 5000):
                act, tr, _ = lancer(tmp, "Context", "m", petit, requete("get", "harmony://Remote/1/Context"), m)
                assert decoder(tr)[3]["data"]["resource"] == petit, (n, m)
        random.seed(1)
        bruit = {"b": binascii.hexlify(bytes(random.getrandbits(8) for _ in range(40000))).decode()}
        act, tr, brut = lancer(tmp, "ProtocolList", "a", bruit, requete("get", "harmony://A/1/ProtocolList"))
        assert decoder(tr)[3]["data"]["resource"] == bruit
        print("pire cas : %d octets JSON -> %d trames (%d Ko radio)" % (len(brut), len(tr), len(tr) * 32 // 1024))
        act, tr, _ = lancer(tmp, "X", "e", {"a": 1}, {"id": 1, "uri": "proxy.ir/ir_send"})
        assert act == "NONRES"
    print("OK")


if __name__ == "__main__":
    main()
