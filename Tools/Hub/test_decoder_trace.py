"""Test du decodeur de traces. Lancer : python3 -I Tools/Hub/test_decoder_trace.py"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import decoder_trace as d

BONNE = ['[I][x] bruit', '{"event":"BOOT","firmware":"f"}', '{"event":"HUBPAIR_APPAIRE","adresse":"0xF305984508"}',
         '{"event":"HUB_PROVISION","mode":3,"info":"getProvisionInfo servi"}',
         '{"event":"HUB_CMD","type":9,"compteur":1,"json":{"uri":"proxy.resource?get"}}',
         '{"event":"HUB_RES","action":"get304","trames":2}', '{"event":"HUB_RES","action":"get","trames":23}', '{"truncated":']
MAUVAISE = ['{"event":"HUBPAIR_APPAIRE","adresse":"0x1"}', '{"event":"HUB_CMD","type":9,"compteur":1,"json":{"a":1}}',
            '{"event":"HUB_RES","action":"get404","trames":2}', '{"event":"HOT_ERREUR","raison":"zlib"}']

def main():
    ev = list(d.lire(BONNE))
    assert len(ev) == 6 and d.lire.ignorees == 2
    l, a = d.analyser(ev)
    assert a == [] and any("mode 3" in x for x in l) and any("23 trames" in x for x in l)
    l, a = d.analyser(list(d.lire(MAUVAISE)))
    t = " ".join(a)
    assert "get404" in t and "jamais servi" in t and "erreur" in t
    print("OK")

if __name__ == "__main__":
    main()
