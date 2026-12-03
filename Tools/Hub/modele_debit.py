#!/usr/bin/env python3
"""Modele de debit de la liaison hub -> telecommande (reponses en ACK-payload, 27 octets utiles/trame).

Les hypotheses sont des PARAMETRES, pas des mesures : la cadence reelle des echanges n'est pas
connue tant qu'on n'a pas mesure sur le materiel (voir Documentation/RF/PROTOCOLE-RESSOURCES-HOT.md).
Usage : python3 -I Tools/Hub/modele_debit.py [octets_json ...]"""
import sys

UTILE, TRAME = 27, 32
SURCOUT_ENTETE = 14 + 11 + 40        # varints de l'objet + zlib/blocs « stockes » + debut de reponse (approx.)


def trames(octets_compresses: int) -> int:
    return -(-(octets_compresses + SURCOUT_ENTETE) // UTILE)


def duree(n_trames: int, echanges_par_s: float) -> float:
    return n_trames / echanges_par_s


def main(argv):
    tailles = [int(x) for x in argv[1:]] or [2_000, 15_000, 40_000, 100_000]
    ratios = (2, 4, 8)                  # JSON / deflate : a mesurer sur un vrai lot (hypothese)
    cadence = 50                        # echanges radio par seconde (hypothese)
    print(f"Duree d'envoi d'une ressource a {cadence} echanges/s (une trame de 27 octets utiles par echange)\n")
    print("JSON (octets)   " + "   ".join(f"compression {r}:1" for r in ratios))
    for t in tailles:
        cases = []
        for r in ratios:
            n = trames(t // r)
            cases.append(f"{n:>5d} tr. {duree(n, cadence):>5.1f} s")
        print(f"{t:>12d}    " + "     ".join(cases))
    print("\nReponse « 304 » (etag inchange) : 2 a 4 trames, bien moins d'une seconde.")
    print("L'etag evite donc de retransmettre ce que la telecommande a deja : ne changer que ce qui change.")


if __name__ == "__main__":
    main(sys.argv)
