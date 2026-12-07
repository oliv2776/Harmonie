# Outils de laboratoire

| Dossier | Contenu | Matériel |
|---|---|---|
| [`ESP32Controller`](ESP32Controller/README.md) | Firmware PlatformIO : apprendre/émettre de l'IR, écouter la radio, appairage et mode hub. Le protocole vient de `../esphome/components/harmonie_hub/`. | ESP32 + nRF24 + LED/récepteur IR |
| [`ESP32Diagnostic`](ESP32Diagnostic/README.md) | Détection de la famille de puce et diagnostic PlatformIO (ESP32, S2, S3, C3, C6). `banc-arduino/` : ancien sketch du banc (SPI nRF24, liaison à deux nRF24, réception IR). | ESP32 |
| [`RFMonitor`](RFMonitor/README.md) | Deuxième radio d'observation sur Raspberry Pi (test d'ACK, appairage instrumenté). | Raspberry Pi + nRF24 |
| [`Lot`](Lot/) | `verifier.py` : contrôle un lot capturé (ressources présentes, aller-retour identique). Tests du module `custom_components/harmonie/lot.py`. | aucun |
| [`Archive`](Archive/) | `archiver.py` : copie locale de l'interface web de Logitech (voir `Documentation/CACHE-HORS-LIGNE.md`). | aucun |
| [`Hub`](Hub/) | Tests du service de ressources et de la poussee HA → hub (rejouent le vrai code C++ du hub), `decoder_trace.py` (lit une trace série et signale les anomalies), `modele_debit.py` (durée d'envoi selon taille et cadence — hypothèses à mesurer). | g++ |
| [`IR`](IR/) | `harmony_ir.py` : KeyCode Harmony (`G:Sony 12 Bit:()(0x95)():3`) → durées IR brutes / Pronto. Sony 12/15/20 et NEC ; refuse les protocoles dont les timings ne sont pas connus. | aucun |
| [`USB`](USB/) | Scripts Python pour parler à la télécommande en USB : `harmony-fs.py` (fichiers), `envoi-hlapi.py` (écriture), `probe-sequence.py`, `ecoute-passive.py`, `extraire-ressources.py` (capture de Native), `usbreset.c`. | Télécommande en USB |

Les trois premiers sont des projets distincts mais complémentaires : le diagnostic dit
ce que la carte sait faire, le contrôleur la fait travailler, le moniteur observe ce qu'elle émet.
