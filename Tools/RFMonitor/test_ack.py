#!/usr/bin/env python3
"""Vérifie que la fonction ACK payload fonctionne entre deux radios.

C'est le test qui manquait : si ce script échoue, aucune réponse d'appairage
ne peut aboutir, quel que soit son contenu.

Branchement : voir CABLAGE-PI.md. Un seul nRF24 sur le Pi.

Le Pi joue le rôle du récepteur (comme un hub) et attend une trame. Le premier
radio qui émet est l'ESP32 — mais ce script accepte aussi un second Pi.

Usage :
    test_ack.py --ecoute        # le Pi attend et répond par ACK payload
    test_ack.py --emet          # envoie une trame et lit la réponse
"""
import argparse
import struct
import sys
import time

try:
    from pyrf24 import RF24, RF24_PA_LOW, RF24_2MBPS, RF24_CRC_16
except ImportError:
    sys.exit("pyrf24 manquant : ~/rfvenv/bin/pip install pyrf24")

CHEMIN_CE = 22          # GPIO25
NUMERO_CSN = 0          # CE0
ADRESSE_APPAIRAGE = b"\xBB\x0A\xDC\xA5\x75"
CANAL_APPAIRAGE = [62, 8, 35, 65, 14, 41, 71, 17, 44, 74, 5]

REPONSE = bytes([0x00, 0x5F, 0x01,
                 0xF3, 0x05, 0x98, 0x45, 0x08,
                 0x14, 0x40, 0x0B, 0x04,
                 0x00, 0x00, 0x00,
                 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
# somme de contrôle nulle, comme toutes les trames Unifying
somme = sum(REPONSE) % 256
REPONSE = REPONSE + bytes([(0x100 - somme) % 256])


def configurer(radio, canal):
    radio.pa_level = RF24_PA_LOW
    radio.data_rate = RF24_2MBPS
    radio.set_crc_length(RF24_CRC_16)
    radio.payload_size = 32
    radio.channel = canal


def ecoute():
    radio = RF24(CHEMIN_CE, NUMERO_CSN)
    if not radio.begin():
        sys.exit("nRF24 absente : vérifier le câblage et le 3,3 V")
    configurer(radio, CANAL_APPAIRAGE[1])
    radio.enable_dynamic_payloads()
    radio.enable_ack_payload()
    radio.open_rx_pipe(1, ADRESSE_APPAIRAGE)
    radio.listen = True
    radio.write_ack_payload(1, REPONSE)
    print(f"à l'écoute sur le canal {CANAL_APPAIRAGE[1]}, adresse {ADRESSE_APPAIRAGE.hex()}")
    print(f"réponse armée ({len(REPONSE)} o) : {REPONSE.hex()}")
    print("en attente d'une trame… (Ctrl-C pour arrêter)")
    try:
        while True:
            if radio.available():
                taille = radio.get_dynamic_payload_size()
                trame = radio.read(taille)
                print(f"  reçu {taille} o : {bytes(trame).hex()}")
                print(f"  ACK envoyé avec {len(REPONSE)} octets")
                radio.write_ack_payload(1, REPONSE)   # réarmer
            time.sleep(0.001)
    except KeyboardInterrupt:
        radio.listen = False
        print("\narrêt")


def emet():
    radio = RF24(CHEMIN_CE, NUMERO_CSN)
    if not radio.begin():
        sys.exit("nRF24 absente : vérifier le câblage et le 3,3 V")
    configurer(radio, CANAL_APPAIRAGE[1])
    radio.enable_dynamic_payloads()
    radio.enable_ack_payload()
    radio.set_auto_ack(True)
    radio.listen = False
    radio.open_tx_pipe(ADRESSE_APPAIRAGE)
    trame = bytes(range(22))
    print(f"émission de 22 octets sur le canal {CANAL_APPAIRAGE[1]}")
    for essai in range(5):
        ok = radio.write(trame)
        if radio.ack_payload_available:
            taille = radio.get_dynamic_payload_size() if hasattr(radio, "get_dynamic_payload_size") else 32
            reponse = radio.read(taille)
            print(f"  essai {essai + 1} : ACK reçu, payload = {bytes(reponse).hex()}")
            return 0
        print(f"  essai {essai + 1} : écriture {'acceptée' if ok else 'refusée'}, "
              f"pas d'ACK payload")
        time.sleep(0.5)
    print("aucune réponse : l'ACK payload ne fonctionne pas dans ce sens")
    return 1


if __name__ == "__main__":
    parseur = argparse.ArgumentParser(description=__doc__)
    groupe = parseur.add_mutually_exclusive_group(required=True)
    groupe.add_argument("--ecoute", action="store_true")
    groupe.add_argument("--emet", action="store_true")
    arguments = parseur.parse_args()
    sys.exit(ecoute() if arguments.ecoute else emet())
