"""KeyCode Harmony -> durees IR brutes (microsecondes), pour le hub (remote_transmitter d'ESPHome).

Format des KeyCode « G: » observes dans un lot capture : `G:<protocole>:(<a>)(<b>)(<c>):<n>`
  exemple `G:Sony 12 Bit:()(0x95)():3`. Pour Sony, le groupe du milieu est le MOT COMPLET :
  0x95 = (adresse 1 << 7) | commande 0x15 = « power » des televiseurs Sony (verifie par calcul).
Les KeyCode « L:<n> » sont des codes APPRIS : leurs durees sont dans les ressources du lot, pas ici.

Protocoles pris en charge : Sony SIRC 12/15/20 bits ; NEC (adresse, commande). Les autres
declenchent ProtocoleInconnu : on n'invente pas de timings. Le sens exact du dernier champ
`:<n>` (nombre de trames envoyees) est une HYPOTHESE, a confirmer sur le materiel."""
from __future__ import annotations

import re
from dataclasses import dataclass


class ProtocoleInconnu(ValueError):
    pass


@dataclass
class Signal:
    porteuse_hz: int
    durees: list[int]          # + = marque, - = espace (microsecondes) ; une trame
    repetitions: int           # nombre de trames a envoyer
    periode_us: int            # debut de trame a debut de trame

    def repete(self) -> list[int]:
        """Toutes les trames, espacees pour respecter la periode."""
        out: list[int] = []
        for _ in range(self.repetitions):
            trame = list(self.durees)
            reste = self.periode_us - sum(abs(x) for x in trame)
            if reste > 0:
                trame[-1] -= reste if trame[-1] < 0 else 0
                if trame[-1] > 0:
                    trame.append(-reste)
            out += trame
        return out


_RE = re.compile(r"^G:(?P<proto>[^:]+):(?P<g1>\([^)]*\))(?P<g2>\([^)]*\))(?P<g3>\([^)]*\)):(?P<n>\d+)$")


def _entiers(g: str) -> list[int]:
    corps = g[1:-1].strip()
    return [int(x, 0) for x in corps.split(",")] if corps else []


def analyser(keycode: str) -> tuple[str, list[list[int]], int]:
    m = _RE.match(keycode.strip())
    if not m:
        raise ProtocoleInconnu(f"KeyCode non pris en charge : {keycode!r}")
    return m["proto"].strip(), [_entiers(m["g1"]), _entiers(m["g2"]), _entiers(m["g3"])], int(m["n"])


def _sony(bits: int, mot: int, rep: int) -> Signal:
    if not 0 <= mot < (1 << bits):
        raise ValueError(f"mot Sony hors limites pour {bits} bits : {mot:#x}")
    d = [2400, -600]
    for i in range(bits):                                   # poids faible d'abord
        d += [1200 if (mot >> i) & 1 else 600, -600]
    return Signal(40000, d, max(1, rep), 45000)


def _nec(adresse: int, commande: int, rep: int) -> Signal:
    if not (0 <= adresse < 256 and 0 <= commande < 256):
        raise ValueError("NEC : adresse et commande sur 8 bits")
    mot = adresse | (~adresse & 0xFF) << 8 | commande << 16 | (~commande & 0xFF) << 24
    d = [9000, -4500]
    for i in range(32):
        d += [560, -1690 if (mot >> i) & 1 else -560]
    d += [560, -560]
    return Signal(38000, d, max(1, rep), 108000)


def convertir(keycode: str) -> Signal:
    proto, g, n = analyser(keycode)
    p = proto.lower().replace(" ", "")
    mot = [x for grp in g for x in grp]
    m = re.fullmatch(r"sony(12|15|20)bit", p)
    if m:
        if len(mot) == 1:
            return _sony(int(m[1]), mot[0], n)
        if len(mot) == 2:                                   # (adresse)(commande)
            adr, cmd = mot
            dec = {12: 7, 15: 7, 20: 7}[int(m[1])]
            return _sony(int(m[1]), (adr << dec) | cmd, n)
        raise ProtocoleInconnu(f"Sony : {len(mot)} parametres")
    if p in ("nec", "nec1", "nec32bit") and len(mot) == 2:
        return _nec(mot[0], mot[1], n)
    raise ProtocoleInconnu(f"protocole {proto!r} : timings non connus (non invente)")


def vers_esphome(sig: Signal) -> str:
    """Ligne a coller dans `remote_transmitter.transmit_raw` (valeurs signees, microsecondes)."""
    return "[" + ", ".join(str(x) for x in sig.repete()) + "]"


def vers_pronto(sig: Signal) -> str:
    """Code Pronto brut (0000) d'une trame : mot de frequence, puis durees en periodes de porteuse."""
    mot_f = int(round(1_000_000 / (sig.porteuse_hz * 0.241246)))
    cycles = [round(abs(x) * sig.porteuse_hz / 1_000_000) for x in sig.durees]
    if len(cycles) % 2:
        cycles.append(round(sig.periode_us * sig.porteuse_hz / 1_000_000) - sum(cycles))
    return " ".join(f"{x:04X}" for x in [0, mot_f, len(cycles) // 2, 0] + cycles)
