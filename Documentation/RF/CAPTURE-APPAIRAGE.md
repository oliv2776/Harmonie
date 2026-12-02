# Capture RF en mode appairage (Harmony Ultimate One)

Première capture réussie du trafic radio d'une télécommande Harmony Ultimate One
placée **en mode appairage**, reçue par le hub DIY (ESP32 + nRF24L01).

## Dispositif

| Élément | Valeur |
|---|---|
| Carte | ESP32-D0WD-V3 rev 3.1, MAC `08:d1:f9:98:6c:68` |
| Module | nRF24L01+ PA/LNA |
| Port | `/dev/cu.usbserial-02DQ6093` (CP2104) |
| Firmware | `harmonie-controller-0.1` |
| Commande | `RF_SNIFF_PAIR,400` (400 ms par canal) |

## Ce qui est reçu

Environ **280 paquets en 45 secondes**, répartis sur **les 12 canaux** de la
liste d'appairage, avec **100 % de sommes de contrôle valides**.

## Structure des trames

### Trame courte (5 octets) — la plus fréquente

```
XX 40 00 08 CC
```

| Octet | Rôle |
|---|---|
| 0 | identifiant du burst (change à chaque cycle) |
| 1–3 | `40 00 08` — constant, probablement le type de trame |
| 4 | somme de contrôle |

### Trame longue (22 octets) — une par burst

```
XX 5F 01 00 00 00 00 00 28 40 21 04 02 07 04 00 00 00 00 00 FF CC
```

Le corps (après l'identifiant) est **identique d'un burst à l'autre**. Il
décrit probablement le modèle et les capacités de la télécommande.

### Somme de contrôle

Elle est **nulle sur l'ensemble de la trame** : la somme de tous les octets,
dernier inclus, vaut 0 modulo 256. Autrement dit le dernier octet est le
complément à deux de la somme des précédents.

```python
def valide(payload: bytes) -> bool:
    return sum(payload) % 256 == 0
```

## Déroulement observé

1. La télécommande émet une trame longue (type `5F`) sur un canal ;
2. elle la répète sous forme de trames courtes (type `40`) une trentaine de fois ;
3. elle passe au canal suivant et recommence avec un nouvel identifiant ;
4. l'ordre des canaux n'est pas séquentiel : `8 → 62 → 17 → 5 → 44 → 17 …`

Le cycle complet parcourt les 12 canaux `{5, 8, 14, 17, 32, 35, 41, 44, 62, 65, 71, 74}`.

## Ce que cette capture ne dit pas encore

- Le **contenu exact** du corps de la trame longue (identifiant de modèle ?
  version ?) demande une comparaison avec une autre télécommande.
- La **réponse attendue** du hub : nous n'avons capturé que l'émission de la
  télécommande, jamais la réponse d'un hub réel.
- Aucun **appairage** n'a été tenté : le firmware est en réception seule.

## Reproduire

```bash
cd Tools/ESP32Controller
python3 mac/controller.py --port /dev/cu.usbserial-02DQ6093 --rf-sniff-pair
```

Mettre la télécommande en mode appairage pendant la capture.
