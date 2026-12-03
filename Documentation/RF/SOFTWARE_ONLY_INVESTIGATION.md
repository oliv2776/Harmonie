# Investigation RF — phase logicielle puis banc de test économique

## Matériel et objectif

Télécommande : Logitech Harmony Ultimate One, USB VID:PID `046D:C12B`, référence radio N-R0007. Elle est actuellement utilisée en mode IR direct et peut être reliée en USB au Mac exécutant Harmonie.

Matériel disponible ou commandé par l'utilisateur :
- 1 ESP32 classique (carte exacte à confirmer) ;
- breadboard et fils Dupont ;
- assortiment de résistances traversantes 1/2 W et résistances SMD 1206 ;
- assortiment de transistors NPN/PNP, notamment 2N2222, BC337 et S8050 ;
- kit de modules nRF24L01+ PA+LNA avec antennes SMA (4 unités) ;
- kit d'émetteurs IR 5 mm et récepteurs IR VS1838B.

Le but est de construire un Hub autonome à faible coût, mais **la compatibilité du nRF24L01+ avec la liaison radio Logitech n'est pas établie**. Les essais nRF24 valideront d'abord les modules et le câblage, pas le protocole Logitech.

## Limite fondamentale de la phase USB

La connexion USB expose le protocole HID de configuration/synchronisation. Elle ne transporte pas les émissions radio de la télécommande. Une capture USB ne permet donc pas de déduire la fréquence instantanée, la modulation, les paquets RF, les accusés de réception radio ou la séquence d'appairage.

En mode IR direct, les appuis de touches destinés aux appareils sont normalement émis en infrarouge. Ils ne deviennent pas des rapports HID USB simplement parce que le câble USB est branché.

La phase logicielle peut établir un inventaire, vérifier la stabilité de la session USB et conserver des rapports HID observés pendant les opérations USB normales. Elle ne doit pas présenter ces rapports comme des captures RF.

## Règles de sécurité et de non-régression

- Ne pas réinitialiser la télécommande.
- Ne pas écrire dans `/sys/hlapi`, déclencher de synchronisation ou modifier de configuration pour cette phase d'observation.
- Ne pas appeler `harmony_usb_re_enumerate` depuis le diagnostic.
- Ne pas enregistrer le numéro de série, les identifiants de compte, les jetons ou le contenu de ressources privées.
- Ne pas interpréter les rapports HID de synchronisation comme des trames radio.
- Ne jamais alimenter un nRF24L01+ en 5 V : VCC doit recevoir 3,3 V ; les signaux logiques sont également en 3,3 V.
- Alimentation retenue : module RUNCCI-YUN 3,3 V fixe (entrée annoncée 4,75–12 V, sortie annoncée 800 mA). Le 5 V disponible alimente l'entrée du régulateur ; seule sa sortie vérifiée à 3,3 V alimente VCC du nRF24 PA/LNA.
- Avant de brancher le nRF24, mesurer au multimètre en mode tension continue entre OUT/3.3V et GND du régulateur. Vérifier environ 3,25–3,35 V. Identifier les broches à partir des marquages du module réel : ne pas supposer l'ordre des trois broches.
- Commencer par un seul PA/LNA. Après branchement, contrôler la tension directement entre VCC et GND du module pendant le fonctionnement. En cas de chute importante, instabilité ou échauffement anormal, couper l'alimentation.
- Relier le GND de l'alimentation 5 V, du régulateur, du nRF24 et de l'ESP32. Ajouter 47–100 µF près de VCC/GND du nRF24 (polarité correcte), et idéalement 100 nF en parallèle.
- Ne pas connecter la sortie 3,3 V du régulateur à la broche 3V3 de l'ESP32 et ne jamais mettre deux sorties d'alimentation en parallèle. Ne pas supposer que la sortie annoncée 800 mA est suffisante pour plusieurs PA/LNA en même temps.
- Limiter les essais RF à faible puissance/portée et respecter la réglementation locale.

## A. Inventaire USB en lecture seule

Depuis l'écran d'information existant de Harmonie, relever :
- VID/PID et nom produit ;
- version firmware ;
- skin / architecture ;
- longueur des rapports HID ;
- état de connexion et stabilité de l'interface.

La lecture de `/sys/sysinfo` existe déjà dans `HarmonyIdentify.swift`. Réutiliser cette lecture uniquement si elle est déjà disponible dans le flux normal de l'application ; sinon, ajouter une action explicite et non destructive, sans reset USB automatique.

## B. Observation HID passive

Ajouter temporairement des points d'observation :
- dans le callback `inputReport`, après réception d'un rapport ;
- dans `writeReport`, après une écriture HID réussie.

Pour chaque rapport, conserver seulement :
- horodatage ;
- direction (`input` / `output`) ;
- report ID ;
- longueur ;
- octets hexadécimaux.

Démarrer une session, laisser la télécommande au repos, puis effectuer une opération USB connue uniquement si l'utilisateur la demande. Les appuis sur les touches en mode IR direct peuvent ne produire aucun événement USB : c'est un résultat attendu, pas un échec du logger.

## C. Banc de test nRF24L01+ économique

Procédure et brochage de principe : [PLAN_TESTS_NRF24L01.md](PLAN_TESTS_NRF24L01.md).

Phases :
1. Inspection visuelle des quatre modules et vérification de leur brochage.
2. Essai d'un seul module : lecture/écriture des registres par SPI et contrôle du registre `STATUS`. Cela valide principalement alimentation, SPI et câblage.
3. Essai radio entre deux modules nRF24L01+ pilotés par l'ESP32, avec CE/CSN indépendants. Cela valide une liaison nRF24 entre ces deux modules, pas Logitech.
4. Essais IR séparés avec VS1838B en réception et LED IR commandée par transistor en émission.
5. Conserver les journaux, réglages, adresses et résultats afin de rendre les essais reproductibles.

Un seul ESP32 peut éventuellement piloter deux radios via deux paires CE/CSN distinctes, mais le test nécessite un logiciel capable de gérer deux instances radio et une alimentation adaptée. Si ce montage devient instable, utiliser une deuxième carte microcontrôleur plutôt que multiplier les achats au hasard.

## D. Conclusion de l'investigation

Chaque compte rendu doit séparer explicitement :
1. observations USB vérifiées ;
2. essais nRF24 validés entre modules nRF24 ;
3. essais IR validés ;
4. hypothèses RF Logitech non vérifiées.

**Ne pas conclure que Logitech utilise nRF24 ou que le nRF24 peut s'appairer à la télécommande** à partir de la seule fréquence 2,4 GHz ou d'un test réussi entre deux nRF24.

## Suite nécessaire pour analyser le RF Logitech

Pour établir réellement la modulation, les canaux, le format des paquets et le mécanisme d'association, il faudra une capture RF adaptée à 2,4 GHz ou une autre méthode de mesure démontrée. Le nRF24L01+ n'est pas un SDR généraliste : il ne fournit pas des échantillons IQ et ne peut recevoir que des trames compatibles avec son propre modem/protocole.

Ne pas figer le choix du transceiver final, ni annoncer un Hub RF fonctionnel, avant d'avoir obtenu des preuves de compatibilité sur l'air.

## Fichiers concernés

- `apps/shared/HarmonyHID.swift` : points d'observation HID, sans changer le protocole ni le comportement.
- `apps/shared/HarmonyIdentify.swift` : lecture sysinfo existante.
- `apps/native/Sources/RF/RFSoftwareDiagnostics.swift` : tampon et export local des observations HID.
- `Documentation/RF/PLAN_TESTS_NRF24L01.md` : protocole de test du matériel acheté.

---
