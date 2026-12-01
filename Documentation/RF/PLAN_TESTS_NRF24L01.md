# Plan de tests matériel — ESP32, nRF24L01+ PA/LNA et infrarouge

## Objectif

Construire progressivement un banc de test économique pour le projet Harmonie, à partir du matériel déjà possédé/commandé. Ce document ne prétend pas que le nRF24L01+ est compatible avec la liaison RF propriétaire de la Logitech Harmony Ultimate One.

## Inventaire de départ

- Un ESP32 classique (modèle exact et brochage à confirmer).
- Quatre modules nRF24L01+ PA/LNA avec antennes SMA.
- Un kit IR comprenant des LED émettrices 5 mm et des récepteurs VS1838B.
- Résistances traversantes 1/2 W, résistances SMD 1206.
- Transistors assortis, notamment 2N2222, BC337 et S8050.
- Breadboard et fils Dupont.
- Logitech Harmony Ultimate One N-R0007, actuellement en mode IR direct.

## Important : portée réelle du nRF24L01+

Le nRF24L01+ est un transceiver 2,4 GHz avec modem GFSK et format de paquets propre à Nordic. Un essai réussi entre deux modules prouve seulement que les modules, le câblage et le logiciel nRF24 fonctionnent ensemble.

Cela ne prouve PAS :
- que la télécommande Logitech utilise un nRF24 ;
- que sa modulation, son débit, ses canaux, son adressage ou son format de paquets sont identiques ;
- qu'un nRF24 peut recevoir ou reproduire les messages Logitech ;
- que l'appairage avec la télécommande sera possible.

Le module PA/LNA n'est pas un analyseur RF universel et ne fournit pas d'échantillons IQ.

## Alimentation et précautions

- Alimentation du module : 3,3 V uniquement. Ne jamais appliquer 5 V à VCC.
- Les entrées/sorties SPI doivent être compatibles 3,3 V.
- Les versions PA/LNA peuvent demander des pointes de courant importantes. Prévoir une alimentation 3,3 V régulée et propre, avec une capacité disponible d'au moins 300 mA par module utilisé comme marge de conception.
- Relier la masse de l'alimentation externe à la masse de l'ESP32.
- Placer un condensateur électrolytique (par exemple 47 à 100 µF) au plus près de VCC/GND du module, en respectant sa polarité. Un condensateur céramique 100 nF en parallèle est également utile si disponible.
- Ne pas alimenter plusieurs modules PA/LNA depuis une broche 3V3 sans avoir vérifié le courant maximal du régulateur de la carte.
- Ne jamais relier ensemble deux sorties 3,3 V de sources différentes.
- Vérifier le brochage sérigraphié du module et de la carte ESP32 avant branchement. Les numéros GPIO ci-dessous sont un exemple courant, pas un brochage universel.
- Garder les antennes vissées pendant les essais d'émission des versions PA/LNA ; ne pas émettre avec l'étage amplificateur sans antenne adaptée.
- Commencer à faible portée et respecter les règles locales relatives aux émissions radio.

## Brochage SPI indicatif

Exemple pour un ESP32 DevKit courant :

| nRF24L01+ | ESP32 |
|---|---|
| GND | GND commun |
| VCC | 3,3 V régulé externe adapté |
| CE | GPIO 4 (modifiable) |
| CSN / CS | GPIO 5 (modifiable) |
| SCK | GPIO 18 (VSPI courant) |
| MOSI | GPIO 23 (VSPI courant) |
| MISO | GPIO 19 (VSPI courant) |
| IRQ | Non connecté pour le premier test |

Vérifier le pinout exact de la carte avant d'utiliser cet exemple. Éviter les broches de strapping/boot si le comportement de la carte n'est pas connu.

### Deuxième module sur le même ESP32

Pour un test radio entre deux nRF24 pilotés par le même ESP32, les lignes SCK/MOSI/MISO peuvent être partagées, mais chaque module doit avoir ses propres broches CE et CSN. Exemple :
- Radio A : CE GPIO 4, CSN GPIO 5.
- Radio B : CE GPIO 16, CSN GPIO 17.

Les deux modules ont besoin d'une alimentation 3,3 V stable. Un test à deux radios sur une même carte est possible en principe, mais nécessite un programme gérant deux instances et ne doit être tenté qu'après validation séparée de chaque module. Si le logiciel ou l'alimentation devient instable, interrompre le test et diagnostiquer avant de poursuivre.

## Séquence de tests

### Test 0 — inspection sans alimentation

1. Vérifier les inscriptions sur chaque module.
2. Vérifier la présence de l'antenne SMA et son raccordement.
3. Identifier VCC, GND, CE, CSN, SCK, MOSI, MISO, IRQ.
4. Photographier les deux faces du module et la carte ESP32 pour confirmer le brochage.
5. Ne pas connecter le module tant que VCC/GND ne sont pas certains.

### Test 1 — un module, alimentation et SPI

1. Connecter un seul module selon le tableau indicatif, après vérification du pinout.
2. Alimenter le module avec une source 3,3 V appropriée et masse commune.
3. Lancer un programme de diagnostic nRF24 qui initialise SPI, écrit puis relit quelques registres non destructifs et affiche le registre STATUS.
4. Répéter après coupure d'alimentation si le résultat est incohérent.
5. Consigner le modèle de carte, les GPIO, la tension mesurée et les valeurs de registres.

Un registre qui se relit correctement indique que le dialogue SPI est plausible ; ce n'est pas une preuve de réception RF.

### Test 2 — deuxième module et liaison nRF24

1. Valider séparément le deuxième module.
2. Connecter les deux modules, chacun avec CE/CSN indépendants.
3. Utiliser un exemple minimal d'émission/réception nRF24 avec adresse, canal, débit et payload documentés.
4. Vérifier les accusés de réception et répéter à faible distance.
5. Inverser les rôles émission/réception.
6. Consigner les pertes, la stabilité et les conditions d'alimentation.

Ce test valide uniquement une liaison entre deux nRF24L01+.

### Test 3 — infrarouge

Réception :
1. Connecter un VS1838B à 3,3 V, GND et une entrée GPIO.
2. Utiliser une bibliothèque de réception IR adaptée et relever le protocole, l'adresse, la commande et les timings.
3. Tester avec une télécommande IR connue.

Émission :
1. Commander une LED IR 940 nm depuis un GPIO au travers d'un transistor NPN (2N2222 ou BC337).
2. Ajouter une résistance de base et une résistance série de LED calculée à partir de la tension d'alimentation et du courant cible.
3. Ne pas connecter une LED IR de puissance directement à un GPIO.
4. Vérifier l'émission avec un récepteur IR ou une caméra sensible à l'infrarouge, puis tester sur un appareil connu.

Les valeurs de résistances finales doivent être calculées à partir des caractéristiques de la LED, de l'alimentation et du transistor retenu ; ne pas choisir une valeur au hasard pour une LED inconnue.

## Journal de résultats

Pour chaque essai, noter :
- date et version du firmware d'essai ;
- modèle exact ESP32 ;
- référence/inscriptions du module radio ;
- alimentation et tension mesurée ;
- GPIO utilisés ;
- bibliothèque et version ;
- paramètres radio (canal, débit, adresse, puissance) ;
- résultat observé et limites.

## Critère de passage vers l'étude Logitech

Ne commencer à parler de compatibilité Logitech que lorsqu'une capture indépendante de la télécommande aura établi des caractéristiques RF comparables. Les seuls éléments USB HID, la fréquence déclarée, ou une liaison réussie entre deux nRF24 ne suffisent pas.

Aucun reset, nouvel appairage, synchronisation ou changement de mode de la télécommande Logitech n'est requis pour les tests initiaux sur le banc ESP32.
