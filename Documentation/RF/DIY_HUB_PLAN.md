# Plan — Hub Harmonie (ESP32 + nRF24L01+ + infrarouge)

## Objectif

Remplacer le Hub Logitech : la télécommande envoie ses appuis en radio, un ESP32 les reçoit, exécute les séquences et émet l'infrarouge vers les appareils. Option : relais Wi‑Fi/MQTT.

Aujourd'hui la Harmony Ultimate One (N-R0007) fonctionne en **IR direct** : elle n'émet pas de radio vers un hub. Le hub DIY n'apporte donc rien tant que le lien radio n'est pas établi. Tout ce plan est conditionné à l'étape 1.

## Ce qui est établi (sources)

- **Harmoino** (github.com/joakimjalden/Harmoino) : le Hub Harmony et ses télécommandes utilisent un nRF24L01+ en Enhanced ShockBurst, 2 Mbit/s, charges dynamiques, adresse 40 bits, CRC 16 bits. Le hub écoute l'un des 12 canaux 5, 8, 14, 17, 32, 35, 41, 44, 62, 65, 71, 74 ; la télécommande les essaie tous.
- **Appairage** (même source) : la télécommande envoie un paquet de 22 octets à l'adresse commune `0xBB0ADCA575`, puis des paquets de 5 octets. Le hub répond par la **charge utile d'acquittement** (22 octets) dont les octets 3 à 7 contiennent l'adresse réseau (le dernier octet moins 1).
- **Somme de contrôle** : la somme de tous les octets d'un paquet vaut 0 modulo 256. Vérifié sur les deux messages du dépôt ; le firmware l'expose dans `checksum_ok`.
- **Limite annoncée par l'auteur** : testé avec un Hub Harmony et une télécommande sans écran, et avec la Harmony Companion. **Pas testé avec l'Ultimate à écran tactile.**
- **Matériel du Hub Ultimate** (O-R0004, associé à la N-R0007) : d'après la fiche TechInfoDepot, il contient une radio propriétaire 2,4 GHz **TI CC2544** et un Bluetooth CSR8811. TI documente pour cette puce du GFSK 2 Mbit/s avec acquittement automatique : même famille de paramètres qu'un nRF24, mais **compatibilité non démontrée**.

## Ce qui n'est pas établi

- Que la N-R0007 émette des trames ShockBurst lisibles par un nRF24.
- Le contenu exact des 22 octets de l'acquittement d'appairage (seule la position de l'adresse est connue).
- Le format des paquets d'activités de l'Ultimate (écran tactile, plus riche que les boutons seuls).
- Que la télécommande propose l'appairage à un hub quand sa configuration est en IR direct.

## Architecture cible

1. **Lien radio** : appairage côté hub, réception des appuis et des demandes d'activité.
2. **Moteur d'activités** : table (bouton, activité) vers séquences d'IR. Les codes viennent de la configuration d'Harmonie indé.
3. **Sortie IR** : LED IR derrière un transistor, `IRremoteESP8266` (déjà dans le contrôleur : `IR_SEND_RAW`).

## Étapes et critères de passage

### 0. Banc validé
Alimentation, SPI du nRF24, IR en réception et émission : voir `PLAN_TESTS_NRF24L01.md`. Passage : tests 1 à 3 réussis.

### 1. Expérience décisive : la N-R0007 parle-t-elle ce langage ?
Mettre la télécommande en mode appairage (voir support.myharmony.com, « How to re-pair Harmony with your remote »), puis :

    python3 Tools/ESP32Controller/mac/controller.py --port /dev/cu.usbserial-XXXX --rf-sniff-pair

Le firmware balaye les 12 canaux sur `0xBB0ADCA575` (150 ms chacun) et affiche un `RF_SNIFF_SWEEP` à chaque tour pour montrer qu'il tourne.

| Résultat | Lecture | Suite |
|---|---|---|
| `RF_RX` de 22 octets, `checksum_ok: true` | Même langage que Harmoino | Étape 2 |
| `RF_RX` avec `checksum_ok: false` | Radio proche mais format ou ordre d'octets différent | Comparer au message d'Harmoino avant de conclure |
| Rien après plusieurs balayages complets, télécommande bien en appairage | Radio différente, ou appairage indisponible sans hub dans la configuration | Ne pas poursuivre avec le nRF24 : plan B |

Limite honnête : le nRF24 renvoie automatiquement des acquittements **vides** (nécessaires à la réception de charges dynamiques). La télécommande les prendra pour une réponse de hub sans adresse : l'appairage échoue, aucun changement d'état n'est attendu, mais ce n'est pas vérifié. En cas de doute, redémarrer la télécommande.

### 2. Comparer la requête d'appairage
Si l'étape 1 réussit : confronter les 22 octets reçus au `pairMessage` d'Harmoino (octets fixes ou propres à la télécommande) et relever les paquets de 5 octets.

### 3. Appairage côté hub
Il faut fabriquer l'acquittement de 22 octets. On ne connaît que l'emplacement de l'adresse. Deux voies : capturer une réponse réelle d'un Hub Ultimate d'occasion avec `NetworkAddress.ino`, ou procéder par essais contrôlés. Sans cela la télécommande ne retient pas d'adresse. **Ne pas annoncer de hub fonctionnel avant cette étape.**

### 4. Réception des boutons et activités
Décoder les paquets une fois l'appairage obtenu. Distinguer appui, maintien et relâchement (Harmoino : deux paquets de 10 octets à l'appui, deux au relâchement, un de 5 octets toutes les 100 ms en maintien).

### 5. Moteur d'activités et IR
Exporter d'Harmonie indé les activités et leurs séquences (appareil, protocole, bits, code) vers l'ESP32 ; émettre avec `IRremoteESP8266`. Les codes de la base irdb sont au format Harmony : prévoir une conversion vers les protocoles de la bibliothèque.

### 6. Optionnel
Wi‑Fi et MQTT pour Home Assistant.

## Plan B si la radio est incompatible

- **Hub IR Wi‑Fi** : un ESP32 avec LED IR piloté depuis le Mac ou Home Assistant, la télécommande restant en IR direct (déjà fonctionnelle).
- **Autre radio** : une puce de la famille TI CC254x serait la piste suivante, puisque c'est celle du hub d'origine. C'est une hypothèse, non vérifiée.

## Réglementation et sécurité

Alimentation 3,3 V uniquement, antenne vissée, faible portée, règles locales sur les émissions 2,4 GHz : voir `PLAN_TESTS_NRF24L01.md`.
