# Codes infrarouges : sources, apprentissage, aperçu de la synchro

Depuis v0.11.0, un appareil peut avoir des codes qui ne viennent pas de l'archive Harmony. Trois
idées viennent d'autres projets de l'après-Logitech :

- [Afterglow](https://github.com/harmonic-afterglow/afterglow) : reconnaître un code appris
  et retrouver le modèle grâce à son index des codes ;
- [RE-HARMONY](https://github.com/Unkn0wn-dx/RE-HARMONY) : montrer chaque changement avant
  d'écrire ;
- les bases publiques que ces projets et l'app Mac Harmonie indé utilisaient déjà.

Ces deux projets sont sous GPL-3.0. Rien de leur code n'est repris : les idées sont
réécrites ici. Les données lues en ligne sont CC0 (archives Harmony de pickysysadmin et
d'Afterglow) ou publiques (Flipper-IRDB, irdb). Elles sont lues à la demande et jamais
redistribuées par ce dépôt.

## Où vit le code d'une commande

Une commande du panneau porte :

- soit un **code Harmony** (`keycode` « G:<protocole>:… »), calculé avec la définition Logitech
  du protocole ;
- soit **son propre signal** (champ `ir`), sous l'une de deux formes :
  - `irp:<protocole>:<D>:<S>:<F>`, notation d'irdb. S vaut -1 s'il est absent ou s'il prend sa
    valeur par défaut. Le signal est calculé à l'émission, répétitions comprises : 3 trames
    pour le Sony, 2 pour le RCA, le Pioneer et le Mitsubishi, la double trame du Sharp et du
    Denon ;
  - un **code Pronto** appris (« 0000 … ») : signal enregistré tel quel.

La télécommande ne reçoit pas ce signal. Elle reçoit seulement une clé courte,
`S:<12 caractères>`, comme KeyCode : sa liste d'appareils, chargée dans le hub, ne grossit
pas. Home Assistant garde le signal et l'émet par le hub (action `ir_brut`) quand la touche
arrive. Le module est `custom_components/harmonie/irsig.py`.

Protocoles calculés :

| Famille | Protocoles |
|---|---|
| NEC | NEC1, NEC2, NECx1, NECx2 (Samsung), Pioneer |
| Sony | Sony12, Sony15, Sony20 |
| Philips | RC5, RC6 (mode 0) |
| Autres | JVC, Panasonic (Kaseikyo), Sharp, Denon, RCA, Mitsubishi |

Les autres protocoles sont signalés comme « ignorés » à l'import.

### Protocoles absents du lot

Un appareil ajouté depuis l'archive Harmony a des codes « G:… ». Leur protocole n'est pas
forcément dans la ProtocolList du lot importé, et ces touches restaient alors muettes. Depuis
v0.11.0, Home Assistant télécharge la définition manquante dans l'archive (`protocols/`) et la
garde dans `.storage/harmonie.protocoles`.

## Ajouter un appareil depuis Flipper-IRDB ou irdb

Panneau → Appareils → Ajouter → **Autres bases** :

- **Flipper-IRDB** : environ 9 000 fichiers `.ir`, nommés par catégorie, marque et modèle. Les
  codes « parsed » deviennent des `irp:` (NEC, NECext, Samsung32, RC5, RC6, SIRC, RCA, Pioneer),
  les codes « raw » deviennent des Pronto. Kaseikyo et NEC42 sont ignorés.
- **irdb** : des jeux de codes par fabricant et type (protocole, device, subdevice, function).

Le navigateur lit le fichier, et Home Assistant le convertit (`harmonie/ir_convertir`).
**Essayer** émet un code par le hub avant l'ajout : ces bases sont moins sûres que l'archive
Harmony.

## Apprendre les codes d'une ancienne télécommande

### Matériel

Un récepteur IR 38 kHz à 3 pattes (TSOP38238, VS1838B…), branché sur le hub :

- VCC sur 3,3 V ;
- GND ;
- sortie sur GPIO27.

Dans le YAML du hub, décommenter le bloc entre `apprentissage-ir-debut` et
`apprentissage-ir-fin`. L'action `ir_apprendre`, la variable `ir_apprentissage` et le script
`ir_ecoute` sont déjà dans le modèle `harmonie-hub.yaml` : les reprendre dans votre copie.

### Fonctionnement

1. Le panneau appelle `harmonie/ir_apprendre`. Home Assistant lance l'action ESPHome
   `ir_apprendre` : le hub écoute pendant 15 s.
2. Chaque code capté arrive dans l'événement `esphome.harmonie_ir_appris`, sous forme de durées
   signées : marque positive, silence négatif.
3. Home Assistant garde ce qui arrive pendant 0,4 s après le premier signal : ce sont les
   trames répétées du même appui.
4. **Reconnaissance par synthèse.** Une trame est lue dans chaque protocole connu. Elle n'est
   acceptée que si ce protocole, rendu avec les valeurs lues, redonne la trame, avec 30 % de
   tolérance ou 120 µs. Une simple ressemblance ne suffit jamais. Le code est alors rangé en
   `irp:` ; sinon, en Pronto de sa première trame. Le récepteur démodule : on suppose 38 kHz
   quand le protocole n'est pas reconnu.

Rien n'arrive ? Vérifier que l'intégration ESPHome autorise le hub à agir dans Home Assistant
(options de l'appareil : « Autoriser l'appareil à effectuer des actions Home Assistant »). Sans
elle, l'événement `esphome.harmonie_ir_appris` est refusé. Les réglages changés sur la
télécommande passent par le même chemin.

### Retrouver le modèle

Chaque code appris donne une **empreinte** (`irsig.empreinte`). Elle suit les règles
`code_key` 1 de l'index d'Afterglow :

- la première trame est lue comme un en-tête, des bits de deux formes et une fin ;
- la clé est « <classe de 250 µs de la 1re marque>-<nombre de bits>-<valeur hex> », par exemple
  `36-32-20df10ef` pour le bouton marche d'une télé LG ;
- une trame d'une autre forme (biphase RC5/RC6, Samsung 36 bits…) est lue par ses paires et
  donne une clé « g… ».

L'index en ligne (`codes/<sha1(clé)[:2]>.json.gz`, puis `codeset_devices/`) donne les jeux de
codes qui envoient ce code, puis les modèles qui utilisent ces jeux. Les modèles sont rangés
par nombre de codes reconnus, puis par accord avec le nom donné à l'appareil. Le nom de la
touche dans l'archive est proposé (« → PowerToggle »).

**Utiliser ce modèle** ajoute l'appareil de l'archive avec toutes ses commandes, ses entrées et
son alimentation. Les codes appris qui n'y sont pas sont gardés.

Le même apprentissage existe dans l'éditeur d'un appareil : bouton « Apprendre » sous ses
commandes.

## Aperçu avant « Charger dans le hub »

Le bouton ouvre d'abord la liste de ce qui a changé depuis la dernière synchro réussie. On y
voit :

- les appareils, commandes, codes, entrées et activités ajoutés, retirés ou modifiés ;
- les séquences, les touches d'écran, les favoris, les réglages et le fond d'écran ;
- les **ressources que la télécommande téléchargera** (empreinte différente de la dernière
  envoyée).

Le résumé de référence est dans `.storage/harmonie.synchro`. Il est écrit à chaque synchro
réussie et à l'import d'un lot. Sans synchro enregistrée, la référence est le lot importé.

## Le catalogue Logitech en ligne : non retenu

RE-HARMONY lit encore le catalogue d'appareils de Logitech. Il faut pour cela le compte
Logitech et un identifiant extrait de l'app Android Harmony. Cela n'apporte rien ici :
l'archive utilisée par le panneau est une copie complète de ce même catalogue (276 000
appareils, capturés en septembre et novembre 2026). Elle se lit sans compte ni identifiant
emprunté à l'app de Logitech.
