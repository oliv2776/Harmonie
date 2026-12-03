"""Tests du convertisseur KeyCode -> IR. Lancer : python3 -I Tools/IR/test_harmony_ir.py"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import harmony_ir as h


def decoder_sony(d):
    """Decodeur independant : durees -> (bits, mot)."""
    assert abs(d[0] - 2400) < 1 and d[1] == -600
    mot, n = 0, 0
    for i in range(2, len(d) - 1, 2):
        m = d[i]
        assert d[i + 1] == -600 or i + 1 == len(d) - 1
        assert m in (600, 1200)
        mot |= (1 if m == 1200 else 0) << n; n += 1
    return n, mot


def main():
    # code reel du lot capture : Sony 12 bits, 0x95 = adresse 1, commande 0x15 (power TV Sony)
    s = h.convertir("G:Sony 12 Bit:()(0x95)():3")
    assert s.porteuse_hz == 40000 and s.repetitions == 3
    assert decoder_sony(s.durees) == (12, 0x95)
    assert 0x95 == (1 << 7) | 0x15
    # duree d'une trame : en-tete 3000 + 12 x (600) + (marques « 1 » en plus de 600) x 600
    uns = bin(0x95).count("1")
    assert sum(abs(x) for x in s.durees) == 3000 + 12 * 1200 + uns * 600
    tout = s.repete()
    assert len(tout) >= 3 * len(s.durees) and sum(abs(x) for x in tout) >= 2 * 45000
    # adresse et commande separees = meme signal
    assert h.convertir("G:Sony 12 Bit:(1)(0x15)():1").durees == h.convertir("G:Sony 12 Bit:()(0x95)():1").durees
    # 15 et 20 bits
    assert decoder_sony(h.convertir("G:Sony 15 Bit:()(0x1234)():2").durees) == (15, 0x1234)
    assert decoder_sony(h.convertir("G:Sony 20 Bit:()(0x5A1F1)():2").durees) == (20, 0x5A1F1)
    # NEC : 2 + 64 + 2 durees ; l'octet inverse est bien emis
    n = h.convertir("G:NEC:(0x04)(0x08)():1")
    assert len(n.durees) == 2 + 64 + 2 and n.durees[:2] == [9000, -4500]
    mot = sum((1 if n.durees[2 + 2 * i + 1] == -1690 else 0) << i for i in range(32))
    assert mot & 0xFF == 0x04 and (mot >> 8) & 0xFF == 0xFB and (mot >> 16) & 0xFF == 0x08 and mot >> 24 == 0xF7
    assert h.vers_pronto(s).startswith("0000 0068 ") and len(h.vers_pronto(s).split()) == 4 + len(s.durees)
    # protocole inconnu / appris : on refuse au lieu d'inventer
    for kc in ("G:Panasonic:()(0x1)():1", "L:1", "n'importe quoi"):
        try:
            h.convertir(kc); raise SystemExit("devrait refuser " + kc)
        except h.ProtocoleInconnu:
            pass
    try:
        h.convertir("G:Sony 12 Bit:()(0x1000)():1"); raise SystemExit("hors limites")
    except ValueError:
        pass
    assert h.vers_esphome(h.convertir("G:Sony 12 Bit:()(0x95)():1")).startswith("[2400, -600, 1200")
    print("OK")


if __name__ == "__main__":
    main()
