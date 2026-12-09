"""Signaux infrarouges hors codes Harmony : bases publiques, Pronto, apprentissage.

Un signal se range dans le champ « ir » d'une commande du panneau, sous l'une de deux formes :

- « irp:<protocole>:<D>:<S>:<F> » : commande d'un protocole connu (NEC1, Sony12, RC5…), comme
  la notent irdb et IrScrutinizer ; S vaut -1 quand le protocole n'en a pas ou qu'il prend sa
  valeur par défaut. Le signal est calculé à l'émission (répétitions comprises : 3 trames Sony) ;
- un code Pronto (« 0000 006D … ») : signal enregistré tel quel (code appris, fichier Flipper
  brut).

Le hub reçoit des durées : `vers_durees(ir)` → (kHz, [marque, silence, marque…] en µs).

Formules des protocoles : notation IRP publique (protocoles de irdb / IrpTransmogrifier),
réécrite ici. Convention interne : impulsions signées, marque > 0, silence < 0.
"""
from __future__ import annotations

import hashlib
import re
from typing import Iterable

MAX_DUREES = 320
PRONTO_UNITE = 0.241246          # µs par période de l'horloge Pronto (4,145146 MHz)
_PRONTO = re.compile(r"^0000( [0-9A-Fa-f]{4}){3,}$")
_IRP = re.compile(r"^irp:([A-Za-z0-9_-]{2,16}):(-?\d{1,5}):(-?\d{1,5}):(-?\d{1,5})$")


class SignalInconnu(ValueError):
    """Protocole non pris en charge ou valeurs hors limites."""


# ----------------------------------------------------------------------------- Pronto

def pronto_lire(texte: str) -> tuple[int, list[int], list[int]]:
    """Pronto « appris » (0000) → (fréquence Hz, impulsions de la séquence unique, impulsions
    de la séquence répétée), impulsions signées en µs."""
    mots = [int(x, 16) for x in texte.split()]
    if len(mots) < 4 or mots[0] != 0 or mots[1] == 0:
        raise SignalInconnu("Pronto : seul le format appris (0000) est lu")
    unite = mots[1] * PRONTO_UNITE
    n1, n2 = mots[2], mots[3]
    if len(mots) != 4 + 2 * (n1 + n2):
        raise SignalInconnu("Pronto : longueur incohérente")
    vals = [round(m * unite) for m in mots[4:]]
    sig = [v if i % 2 == 0 else -v for i, v in enumerate(vals)]
    return round(1e6 / unite), sig[:2 * n1], sig[2 * n1:]


def pronto_ecrire(hz: int, impulsions: list[int], repetee: list[int] | None = None) -> str:
    """Impulsions signées (marque d'abord, finies par un silence) → Pronto appris."""
    hz = hz or 38000
    unite = 1e6 / hz
    mot_f = max(1, min(0xFFFF, round(unite / PRONTO_UNITE)))
    unite = mot_f * PRONTO_UNITE

    def paires(seq):
        seq = list(seq or [])
        if seq and seq[-1] > 0:
            seq.append(-20000)                     # silence de fin de trame
        return [max(1, min(0xFFFF, round(abs(v) / unite))) for v in seq]
    a, b = paires(impulsions), paires(repetee)
    mots = [0, mot_f, len(a) // 2, len(b) // 2] + a + b
    return " ".join(f"{m:04X}" for m in mots)


# ------------------------------------------------------------------- construction des trames

class _Trame:
    """Construit une trame d'impulsions signées (µs)."""

    def __init__(self, unite: float):
        self.u = unite
        self.p: list[int] = []

    def _ajouter(self, v: float) -> None:
        v = round(v)
        if v == 0:
            return
        if self.p and (self.p[-1] > 0) == (v > 0):
            self.p[-1] += v
        else:
            self.p.append(v)

    def duree(self, *unites: float) -> "_Trame":
        for x in unites:
            self._ajouter(x * self.u)
        return self

    def us(self, *valeurs: float) -> "_Trame":
        for x in valeurs:
            self._ajouter(x)
        return self

    def bits(self, valeur: int, n: int, zero, un, msb: bool = False) -> "_Trame":
        ordre = range(n - 1, -1, -1) if msb else range(n)
        for i in ordre:
            self.duree(*(un if (valeur >> i) & 1 else zero))
        return self

    def periode(self, total_us: float) -> "_Trame":
        """Prolonge le dernier silence pour que la trame dure `total_us`."""
        reste = total_us - sum(abs(x) for x in self.p)
        self._ajouter(-max(reste, 1000))
        return self


_NEC_0, _NEC_1 = (1, -1), (1, -3)


def _nec(octets: Iterable[int], entete: tuple[int, int], khz: int = 38) -> tuple[int, list[int]]:
    t = _Trame(564).duree(*entete)
    for o in octets:
        t.bits(o & 0xFF, 8, _NEC_0, _NEC_1)
    return khz, t.duree(1).periode(108000).p


def _defaut(s: int, d: int) -> int:
    return (~d & 0xFF) if s < 0 else s


def _rendu(proto: str, d: int, s: int, f: int) -> tuple[int, list[list[int]]]:
    """Protocole irdb → (kHz, trames d'un appui bref). Lève SignalInconnu."""
    p = proto.lower()
    if p in ("nec", "nec1", "nec2"):
        khz, t = _nec((d, _defaut(s, d), f, ~f), (16, -8))
        return khz, [t]
    if p in ("necx", "necx1", "necx2"):
        khz, t = _nec((d, d if s < 0 else s, f, ~f), (8, -8))
        return khz, [t]
    if p == "pioneer":
        khz, t = _nec((d, _defaut(s, d), f, ~f), (16, -8), 40)
        return khz, [t, t]
    if p in ("sony12", "sony15", "sony20"):
        nd = {"sony12": 5, "sony15": 8, "sony20": 5}[p]
        if not (0 <= f < 128 and 0 <= d < (1 << nd)):
            raise SignalInconnu("Sony : valeurs hors limites")
        t = _Trame(600).duree(4, -1).bits(f, 7, (1, -1), (2, -1)).bits(d, nd, (1, -1), (2, -1))
        if p == "sony20":
            t.bits(max(s, 0), 8, (1, -1), (2, -1))
        trame = t.periode(45000).p
        return 40, [trame] * 3
    if p in ("rc5", "rc5x"):
        if not (0 <= d < 32 and 0 <= f < 128):
            raise SignalInconnu("RC5 : valeurs hors limites")
        t = _Trame(889)
        # S1, champ (commande < 64), bascule, adresse 5 bits, commande 6 bits : 14 bits
        valeur = (1 << 13) | ((0 if f >= 64 else 1) << 12) | (0 << 11) | (d << 6) | (f & 63)
        t.bits(valeur, 14, (1, -1), (-1, 1), msb=True)
        if t.p and t.p[0] < 0:
            t.p.pop(0)                      # le silence de tête n'est pas émis
        return 36, [t.periode(113778).p]
    if p in ("rc6", "rc6-0-16"):
        if not (0 <= d < 256 and 0 <= f < 256):
            raise SignalInconnu("RC6 : valeurs hors limites")
        t = _Trame(444).duree(6, -2)
        t.bits(1, 1, (-1, 1), (1, -1))                  # bit de départ
        t.bits(0, 3, (-1, 1), (1, -1), msb=True)        # mode 0
        t.duree(-2, 2)                                  # bascule (0), double durée
        t.bits(d, 8, (-1, 1), (1, -1), msb=True).bits(f, 8, (-1, 1), (1, -1), msb=True)
        return 36, [t.periode(107000).p]
    if p == "jvc":
        t = _Trame(525).duree(16, -8)
        for _ in range(2):
            t.bits(d & 0xFF, 8, (1, -1), (1, -3)).bits(f & 0xFF, 8, (1, -1), (1, -3)).duree(1, -45)
        return 38, [t.p]
    if p in ("panasonic", "kaseikyo"):
        s2 = max(s, 0)
        t = _Trame(432).duree(8, -4)
        for o in (2, 32, d, s2, f, d ^ s2 ^ f):
            t.bits(o & 0xFF, 8, (1, -1), (1, -3))
        return 37, [t.duree(1, -173).p]
    if p in ("sharp", "denon"):
        if not (0 <= d < 32 and 0 <= f < 256):
            raise SignalInconnu("Sharp/Denon : valeurs hors limites")
        e1, e2 = (1, 2) if p == "sharp" else (0, 3)
        t = _Trame(264)
        t.bits(d, 5, (1, -3), (1, -7)).bits(f, 8, (1, -3), (1, -7)).bits(e1, 2, (1, -3), (1, -7)).duree(1, -165)
        t.bits(d, 5, (1, -3), (1, -7)).bits(~f & 0xFF, 8, (1, -3), (1, -7)).bits(e2, 2, (1, -3), (1, -7)).duree(1, -165)
        return 38, [t.p]
    if p == "rca":
        if not (0 <= d < 16 and 0 <= f < 256):
            raise SignalInconnu("RCA : valeurs hors limites")
        t = _Trame(460).duree(8, -8)
        t.bits(d, 4, (1, -2), (1, -4), msb=True).bits(f, 8, (1, -2), (1, -4), msb=True)
        t.bits(~d & 0xF, 4, (1, -2), (1, -4), msb=True).bits(~f & 0xFF, 8, (1, -2), (1, -4), msb=True)
        trame = t.duree(1, -16).p
        return 58, [trame, trame]
    if p == "mitsubishi":
        t = _Trame(300).bits(d & 0xFF, 8, (1, -3), (1, -7)).bits(f & 0xFF, 8, (1, -3), (1, -7)).duree(1, -80)
        return 33, [t.p, t.p]
    raise SignalInconnu(f"protocole {proto} non pris en charge")


PROTOCOLES = ("NEC1", "NEC2", "NECx1", "NECx2", "Pioneer", "Sony12", "Sony15", "Sony20", "RC5", "RC6",
              "JVC", "Panasonic", "Sharp", "Denon", "RCA", "Mitsubishi")


def irp(proto: str, d: int, s: int, f: int) -> str:
    _rendu(proto, d, s, f)                       # vérifie que le protocole est rendu
    return f"irp:{proto}:{d}:{s}:{f}"


def valide(ir: str) -> bool:
    if not isinstance(ir, str) or len(ir) > 4000:
        return False
    try:
        vers_durees(ir)
    except (SignalInconnu, ValueError):
        return False
    return True


def impulsions(ir: str) -> tuple[int, list[int]]:
    """Signal d'une commande → (kHz, impulsions signées d'un appui bref)."""
    ir = ir.strip()
    m = _IRP.match(ir)
    if m:
        khz, trames = _rendu(m[1], int(m[2]), int(m[3]), int(m[4]))
        return khz, [x for t in trames for x in t]
    if _PRONTO.match(ir):
        hz, une, rep = pronto_lire(ir)
        return round(hz / 1000), (une or rep)
    raise SignalInconnu("signal illisible")


def vers_durees(ir: str) -> tuple[int, list[int]]:
    """Signal → (kHz, durées positives en commençant par une marque et finissant par une
    marque), forme attendue par l'action ESPHome ir_brut du hub."""
    khz, imp = impulsions(ir)
    durees: list[int] = []
    for v in imp:
        if not durees and v < 0:
            continue
        if durees and (v > 0) == (len(durees) % 2 == 1):
            durees[-1] += abs(v)
        else:
            durees.append(abs(v))
    if len(durees) % 2 == 0:
        durees.pop()
    if not durees or len(durees) > MAX_DUREES:
        raise SignalInconnu("signal vide ou trop long pour le hub")
    return max(20, min(60, khz)), durees


def cle_signal(ir: str) -> str:
    """KeyCode court envoyé à la télécommande pour une commande qui porte son signal : le
    signal reste dans Home Assistant (la liste d'appareils de la télécommande ne grossit pas)."""
    return "S:" + hashlib.sha1(ir.strip().encode()).hexdigest()[:12]


# ------------------------------------------------------------------------ fichiers Flipper

def flipper_lire(texte: str) -> list[dict]:
    """Fichier .ir de Flipper Zero → [{"name", "ir"} ou {"name", "erreur"}]."""
    blocs, cur = [], {}
    for ligne in texte.splitlines():
        ligne = ligne.strip()
        if ligne.startswith("#"):
            if cur:
                blocs.append(cur)
            cur = {}
            continue
        if ":" not in ligne:
            continue
        k, v = ligne.split(":", 1)
        k = k.strip().lower()
        if k == "name" and "name" in cur:
            blocs.append(cur)
            cur = {}
        if k not in ("filetype", "version"):
            cur[k] = v.strip()
    if cur:
        blocs.append(cur)
    out = []
    for b in blocs:
        nom = (b.get("name") or "").strip()
        if not nom:
            continue
        try:
            out.append({"name": nom[:80], "ir": _flipper_signal(b)})
        except (SignalInconnu, ValueError) as err:
            out.append({"name": nom[:80], "erreur": str(err)})
    return out


def _octets(v: str) -> list[int]:
    return [int(x, 16) for x in (v or "").split()]


def _le(o: list[int], n: int) -> int:
    return sum(b << (8 * i) for i, b in enumerate(o[:n]))


def _flipper_signal(b: dict) -> str:
    if (b.get("type") or "").lower() == "raw":
        hz = int(float(b.get("frequency") or 38000))
        vals = [int(x) for x in (b.get("data") or "").split()]
        if not vals:
            raise SignalInconnu("enregistrement vide")
        imp = [v if i % 2 == 0 else -v for i, v in enumerate(vals)]
        if len(imp) > MAX_DUREES:
            raise SignalInconnu("enregistrement trop long")
        return pronto_ecrire(hz, imp)
    proto = (b.get("protocol") or "").lower()
    a, c = _octets(b.get("address")), _octets(b.get("command"))
    if not a or not c:
        raise SignalInconnu("adresse ou commande absente")
    if proto == "nec":
        return irp("NEC1", a[0], -1, c[0])
    if proto == "necext":
        if len(c) > 1 and c[1] != (~c[0] & 0xFF):
            khz, t = _nec((a[0], a[1] if len(a) > 1 else 0, c[0], c[1]), (16, -8))
            return pronto_ecrire(khz * 1000, t)
        return irp("NEC1", a[0], a[1] if len(a) > 1 else 0, c[0])
    if proto == "samsung32":
        return irp("NECx2", a[0], a[0], c[0])
    if proto == "pioneer":
        return irp("Pioneer", a[0], -1, c[0])
    if proto in ("rc5", "rc5x"):
        return irp("RC5", a[0], -1, c[0])
    if proto == "rc6":
        return irp("RC6", a[0], -1, c[0])
    if proto == "sirc":
        return irp("Sony12", a[0], -1, c[0])
    if proto == "sirc15":
        return irp("Sony15", a[0], -1, c[0])
    if proto == "sirc20":
        v = _le(a, 2)
        return irp("Sony20", v & 0x1F, (v >> 5) & 0xFF, c[0])
    if proto == "rca":
        return irp("RCA", a[0], -1, c[0])
    raise SignalInconnu(f"protocole Flipper {b.get('protocol')} non pris en charge")


# --------------------------------------------------------------------------- fichiers irdb

def irdb_lire(texte: str) -> list[dict]:
    """CSV irdb (functionname,protocol,device,subdevice,function) → [{"name", "ir"|"erreur"}]."""
    out = []
    for ligne in texte.splitlines()[1:]:
        champs = [x.strip() for x in ligne.split(",")]
        if len(champs) < 5 or not champs[0]:
            continue
        nom, proto = champs[0][:80], champs[1]
        try:
            d, s, f = int(champs[2]), int(champs[3]), int(champs[4])
            out.append({"name": nom, "ir": irp(_alias(proto), d, s, f)})
        except (SignalInconnu, ValueError) as err:
            out.append({"name": nom, "erreur": str(err) or "valeurs illisibles"})
    return out


def _alias(proto: str) -> str:
    p = proto.strip()
    for nom in PROTOCOLES:
        if nom.lower() == p.lower():
            return nom
    return {"nec": "NEC1", "necx": "NECx2", "sony": "Sony12", "rc6-0-16": "RC6",
            "kaseikyo": "Panasonic"}.get(p.lower(), p)


# --------------------------------------------------------------- lecture d'un code appris

def _proche(mesure: int, attendu: int, tol: float = 0.3) -> bool:
    if (mesure > 0) != (attendu > 0):
        return False
    return abs(abs(mesure) - abs(attendu)) <= max(120, abs(attendu) * tol)


def trames(imp: list[int], ecart: int = 10000) -> list[list[int]]:
    """Coupe un enregistrement en trames aux silences d'au moins `ecart` µs."""
    out, cur = [], []
    for v in imp:
        cur.append(v)
        if v < 0 and -v >= ecart:
            out.append(cur)
            cur = []
    if cur:
        out.append(cur)
    return out


def _meme_trame(mesure: list[int], modele: list[int]) -> bool:
    """La trame mesurée est-elle la trame du modèle (dernier silence ignoré) ?"""
    b = list(modele)
    while b and b[-1] < 0:
        b.pop()
    a = list(mesure[:len(b)])
    # après la trame : fin de l'enregistrement ou long silence (trame suivante collée : RCA)
    suite = mesure[len(b)] if len(mesure) > len(b) else None
    if suite is not None and not (suite < 0 and -suite >= 5000):
        return False
    return len(a) == len(b) and all(_proche(x, y) for x, y in zip(a, b))


def _candidats(t: list[int]) -> list[tuple[str, int, int, int]]:
    """Valeurs (protocole, D, S, F) plausibles d'une trame, à vérifier par rendu."""
    out = []

    def lire(debut: int, n: int, unite: int, zero: tuple, un: tuple, msb=False) -> int | None:
        v, i = 0, debut
        for k in range(n):
            if i + 1 >= len(t) + (1 if k == n - 1 else 0):
                return None
            paire = t[i:i + 2]
            if len(paire) < 2:
                paire = paire + [-(un[1] * unite)]
            if _proche(paire[0], zero[0] * unite) and _proche(paire[1], zero[1] * unite, 0.45):
                b = 0
            elif _proche(paire[0], un[0] * unite) and _proche(paire[1], un[1] * unite, 0.45):
                b = 1
            elif k == n - 1 and _proche(paire[0], zero[0] * unite) and paire[1] < 0:
                b = 0 if abs(paire[1]) < (zero[1] + un[1]) / 2 * unite or zero == un else 1
            else:
                return None
            v = (v << 1 | b) if msb else (v | b << k)
            i += 2
        return v
    if len(t) < 3:
        return out
    m0, s0 = t[0], -t[1] if t[1] < 0 else 0
    # NEC et apparentés : en-tête 9 ou 4,5 ms puis 32 bits
    if _proche(m0, 9024) or _proche(m0, 4512):
        v = lire(2, 32, 564, (1, -1), (1, -3))
        if v is not None:
            o = [(v >> (8 * i)) & 0xFF for i in range(4)]
            if o[3] == (~o[2] & 0xFF):
                if _proche(m0, 9024) and _proche(-s0, -4512):
                    out.append(("NEC1", o[0], o[1], o[2]))
                    out.append(("Pioneer", o[0], o[1], o[2]))
                elif _proche(m0, 4512):
                    out.append(("NECx2", o[0], o[1], o[2]))
    # JVC : 8,4 ms / 4,2 ms puis 16 bits
    if _proche(m0, 8400) and _proche(-s0, -4200):
        v = lire(2, 16, 525, (1, -1), (1, -3))
        if v is not None:
            out.append(("JVC", v & 0xFF, -1, v >> 8))
    # Panasonic : 3,5 ms / 1,7 ms puis 48 bits
    if _proche(m0, 3456) and _proche(-s0, -1728):
        v = lire(2, 48, 432, (1, -1), (1, -3))
        if v is not None:
            o = [(v >> (8 * i)) & 0xFF for i in range(6)]
            out.append(("Panasonic", o[2], o[3], o[4]))
    # Sony : 2,4 ms puis bits en largeur de marque
    if _proche(m0, 2400):
        bits, i = [], 1
        while i + 1 < len(t) and t[i] < 0 and _proche(t[i], -600):
            if _proche(t[i + 1], 1200):
                bits.append(1)
            elif _proche(t[i + 1], 600):
                bits.append(0)
            else:
                break
            i += 2
        n = len(bits)
        v = sum(b << k for k, b in enumerate(bits))
        if n == 12:
            out.append(("Sony12", v >> 7, -1, v & 0x7F))
        elif n == 15:
            out.append(("Sony15", v >> 7, -1, v & 0x7F))
        elif n == 20:
            out.append(("Sony20", (v >> 7) & 0x1F, v >> 12, v & 0x7F))
    # RCA : 4 ms / 4 ms puis 24 bits (bit fort d'abord)
    if _proche(m0, 3680) and _proche(-s0, -3680):
        v = lire(2, 24, 460, (1, -2), (1, -4), msb=True)
        if v is not None:
            out.append(("RCA", v >> 20, -1, (v >> 12) & 0xFF))
    # RC5 et RC6 : biphase
    for nom, unite in (("RC5", 889), ("RC6", 444)):
        demi = []
        for v in t:
            n = round(abs(v) / unite)
            if n < 1 or n > 6 or abs(abs(v) - n * unite) > unite * 0.4:
                break
            demi += [1 if v > 0 else 0] * n
        if nom == "RC5" and len(demi) >= 20:
            demi = [0] + demi                        # silence de tête non mesuré
            bits = []
            for k in range(0, 28, 2):
                if k + 1 >= len(demi) + 1:
                    break
                a, b = demi[k], demi[k + 1] if k + 1 < len(demi) else 0
                if a == b:
                    bits = []
                    break
                bits.append(1 if (a, b) == (0, 1) else 0)
            if len(bits) == 14:                      # S1, champ, bascule, adresse 5, commande 6
                d = int("".join(map(str, bits[3:8])), 2)
                f = int("".join(map(str, bits[8:])), 2) | (0 if bits[1] else 64)
                out.append(("RC5", d, -1, f))
        if nom == "RC6" and len(demi) > 30 and demi[:8] == [1] * 6 + [0, 0]:
            d2 = demi[8:] + [0, 0]                   # dernier demi-bit : fondu dans le silence final
            bits, k = [], 0
            while k + 1 < len(d2) and len(bits) < 21:
                if len(bits) == 4:                   # bascule, double durée
                    if k + 3 >= len(d2):
                        break
                    bits.append(1 if d2[k] == 1 else 0)
                    k += 4
                    continue
                a, b = d2[k], d2[k + 1]
                if a == b:
                    break
                bits.append(1 if a == 1 else 0)
                k += 2
            if len(bits) >= 21 and bits[0] == 1 and bits[1:4] == [0, 0, 0]:
                d = int("".join(map(str, bits[5:13])), 2)
                f = int("".join(map(str, bits[13:21])), 2)
                out.append(("RC6", d, -1, f))
    # Sharp, Denon, Mitsubishi : pas d'en-tête
    if _proche(m0, 264):
        v = lire(0, 15, 264, (1, -3), (1, -7))
        if v is not None:
            d, f, e = v & 0x1F, (v >> 5) & 0xFF, v >> 13
            out.append(("Sharp" if e == 1 else "Denon", d, -1, f))
    if _proche(m0, 300):
        v = lire(0, 16, 300, (1, -3), (1, -7))
        if v is not None:
            out.append(("Mitsubishi", v & 0xFF, -1, v >> 8))
    return out


def reconnaitre(imp: list[int]) -> dict | None:
    """Enregistrement (impulsions signées) → {"protocole", "D", "S", "F", "ir"} si une trame
    se lit dans un protocole connu ET que ce protocole, rendu avec ces valeurs, redonne la
    trame (jamais par simple ressemblance). None sinon."""
    for t in trames(imp)[:4]:
        for proto, d, s, f in _candidats(t):
            try:
                _, rendues = _rendu(proto, d, s, f)
            except SignalInconnu:
                continue
            premiere = trames(rendues[0])[0]
            if _meme_trame(t, premiere):
                ss = -1 if proto in ("NEC1", "Pioneer") and s == (~d & 0xFF) else s
                if proto in ("RC5", "RC6", "JVC", "Sony12", "Sony15", "RCA", "Sharp", "Denon",
                             "Mitsubishi"):
                    ss = -1
                return {"protocole": proto, "D": d, "S": ss, "F": f, "ir": irp(proto, d, ss, f)}
    return None


def signal_appris(imp: list[int], hz: int = 38000) -> str:
    """Code appris → signal à ranger : protocole reconnu, sinon Pronto de la 1re trame."""
    r = reconnaitre(imp)
    if r:
        return r["ir"]
    t = trames(imp)
    une = t[0] if t else imp
    if len(une) > MAX_DUREES:
        raise SignalInconnu("enregistrement trop long")
    return pronto_ecrire(hz, une)


# ------------------------------------------------------------- empreinte (index d'Afterglow)

CLASSE_ENTETE = 250
ECART_TRAME = 10000


def _proche_af(a: int, b: int) -> bool:
    if (a < 0) != (b < 0):
        return False
    return abs(abs(a) - abs(b)) <= max(80, abs(b) * 0.10)


def _deux_formes(paires):
    groupes: list[list] = []
    for p in paires:
        for g in groupes:
            if _proche_af(p[0], g[0][0]) and _proche_af(p[1], g[0][1]):
                g.append(p)
                break
        else:
            groupes.append([p])
    if len(groupes) != 2:
        return None
    formes = [tuple(round(sum(x[i] for x in g) / len(g)) for i in (0, 1)) for g in groupes]
    return sorted(formes, key=lambda f: abs(f[0]) + abs(f[1]))


def _forme(trame: list[int]):
    corps = trame[:-1] if trame and trame[-1] < 0 and -trame[-1] >= ECART_TRAME else trame
    for entete, fin in ((2, 1), (1, 0)):
        bits = corps[entete:len(corps) - fin]
        if len(bits) < 8 or len(bits) % 2:
            continue
        formes = _deux_formes([(bits[i], bits[i + 1]) for i in range(0, len(bits), 2)])
        if formes is not None:
            return corps[:entete], corps[len(corps) - fin:], formes, len(bits) // 2
    return None


def _valeur(trame: list[int], forme) -> int | None:
    entete, fin, formes, n = forme
    i = 0

    def prendre(seq) -> bool:
        nonlocal i
        if i + len(seq) > len(trame) or not all(_proche_af(trame[i + k], seq[k]) for k in range(len(seq))):
            return False
        i += len(seq)
        return True
    if not prendre(list(entete)):
        return None
    v = 0
    for _ in range(n):
        for b, f in enumerate(formes):
            if prendre(list(f)):
                v = v << 1 | b
                break
        else:
            return None
    return v if prendre(list(fin)) else None


def _cle_paires(trame: list[int]) -> str | None:
    corps = trame[:-1] if trame and trame[-1] < 0 and -trame[-1] >= ECART_TRAME else trame
    if not corps or corps[0] < 0:
        return None
    if len(corps) % 2:
        corps = corps + [-1]
    paires = [(corps[i], corps[i + 1]) for i in range(0, len(corps), 2)]
    if any(m < 0 or s > 0 for m, s in paires):
        return None
    entete = 0
    if len(paires) > 1 and all(paires[0][0] > 1.5 * m for m, _ in paires[1:]):
        entete = paires[0][0]
        paires = paires[1:]
    if len(paires) < 8:
        return None
    sortes: list[list] = []
    de = []
    for p in paires:
        for k, s in enumerate(sortes):
            if _proche_af(p[0], s[0][0]) and _proche_af(p[1], s[0][1]):
                s.append(p)
                de.append(k)
                break
        else:
            sortes.append([p])
            de.append(len(sortes) - 1)
    if len(sortes) > 8:
        return None
    moy = [(sum(m for m, _ in s) / len(s), sum(-x for _, x in s) / len(s)) for s in sortes]
    ordre = sorted(range(len(sortes)), key=lambda k: (moy[k][0] + moy[k][1], moy[k][0]))
    rang = {k: i for i, k in enumerate(ordre)}
    return f"g{round(entete / CLASSE_ENTETE)}-{len(paires)}-" + "".join(str(rang[k]) for k in de)


def empreinte(imp: list[int]) -> str | None:
    """Clé de la 1re trame dans l'index des codes de l'archive d'Afterglow (code_key 1) :
    « <classe d'en-tête>-<bits>-<valeur hex> », ou « g… » pour une trame lue par paires."""
    tt = trames(list(imp), ECART_TRAME)
    for t in tt:
        f = _forme(t)
        if f is None:
            continue
        v = _valeur(t, f)
        if v is None:
            continue
        entete = abs(f[0][0]) if f[0] else 0
        return f"{round(entete / CLASSE_ENTETE)}-{f[3]}-{v:x}"
    for t in tt:
        k = _cle_paires(t)
        if k:
            return k
    return None


def empreinte_signal(ir: str) -> str | None:
    """Empreinte d'un signal rangé (rendu propre : comme le Pronto de l'archive)."""
    try:
        _, imp = impulsions(ir)
    except SignalInconnu:
        return None
    return empreinte(imp)
