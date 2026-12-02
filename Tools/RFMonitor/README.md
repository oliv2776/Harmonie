# Outils RF sur Raspberry Pi

Deux radios valent mieux qu'une : l'une parle, l'autre observe. C'est ce qui
manquait pour comprendre pourquoi notre réponse d'appairage est ignorée.

| Fichier | Rôle |
|---|---|
| [`CABLAGE-PI.md`](CABLAGE-PI.md) | brancher un nRF24 sur le Raspberry Pi |
| [`test_ack.py`](test_ack.py) | **à faire en premier** : vérifier que l'ACK payload fonctionne |
| [`appairage.py`](appairage.py) | récepteur d'appairage Unifying, instrumenté |

## Ordre des opérations

### 1. Vérifier la radio

```bash
~/rfvenv/bin/python -c "
from pyrf24 import RF24
r = RF24(22, 0)
print('présente :', r.begin()); r.print_details()"
```

### 2. Tester l'ACK payload

Sur le Pi :

```bash
~/rfvenv/bin/python test_ack.py --ecoute
```

Puis, depuis l'ESP32 ou un second Pi :

```bash
~/rfvenv/bin/python test_ack.py --emet
```

**Si ce test échoue, aucune réponse d'appairage ne peut fonctionner** : c'est le
mécanisme même de transmission qui serait en cause, pas le contenu de la trame.

### 3. Écouter l'appairage

Télécommande en mode appairage, puis :

```bash
~/rfvenv/bin/python appairage.py --duree 60
```

Si une ligne affiche `<<< ADRESSE ACCEPTÉE`, c'est gagné : la télécommande a
retenu l'adresse que nous lui avons donnée.

Pour comparer, sans jamais répondre :

```bash
~/rfvenv/bin/python appairage.py --sans-reponse --duree 60
```
