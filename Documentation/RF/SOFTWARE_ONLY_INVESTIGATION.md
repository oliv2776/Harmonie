# Investigation RF sans matériel radio

## Objectif

Préparer l'investigation de la Harmony Ultimate One (USB VID:PID `046D:C12B`, référence radio N-R0007) sans SDR, sans CC2500 et sans Hub Logitech.

## Limite fondamentale

La connexion USB expose le protocole HID de configuration/synchronisation. Elle ne transporte pas les émissions radio de la télécommande. Une capture USB ne permet donc pas de déduire la fréquence instantanée, la modulation, les paquets RF, les accusés de réception radio ou la séquence d'appairage.

En mode IR direct, les appuis de touches destinés aux appareils sont normalement émis en infrarouge. Ils ne deviennent pas des rapports HID USB simplement parce que le câble USB est branché.

La phase logicielle peut établir un inventaire, vérifier la stabilité de la session USB et conserver des rapports HID observés pendant les opérations USB normales. Elle ne doit pas présenter ces rapports comme des captures RF.

## Règles de sécurité

- Ne pas réinitialiser la télécommande.
- Ne pas écrire dans `/sys/hlapi`, déclencher de synchronisation ou modifier de configuration pour cette phase.
- Ne pas appeler `harmony_usb_re_enumerate` depuis le diagnostic.
- Ne pas enregistrer le numéro de série, les identifiants de compte, les jetons ou le contenu de ressources privées.
- Ne pas interpréter les rapports HID de synchronisation comme des trames radio.

## Étapes

### A. Inventaire USB en lecture seule

Depuis l'écran d'information existant de Harmonie, relever :
- VID/PID et nom produit ;
- version firmware ;
- skin / architecture ;
- longueur des rapports HID ;
- état de connexion et stabilité de l'interface.

La lecture de `/sys/sysinfo` existe déjà dans `HarmonyIdentify.swift`. Réutiliser cette lecture uniquement si elle est déjà disponible dans le flux normal de l'application ; sinon, ajouter une action explicite et non destructive, sans reset USB automatique.

### B. Observation HID passive

Ajouter temporairement des points d'observation :
- dans le callback `inputReport`, après réception d'un rapport ;
- dans `writeReport`, après une écriture HID réussie.

Pour chaque rapport, conserver seulement :
- horodatage ;
- direction (`input` / `output`) ;
- report ID ;
- longueur ;
- octets hexadécimaux.

Démarrer une session, laisser la télécommande au repos, puis effectuer une opération USB connue (par exemple ouvrir l'écran de diagnostic ou une synchronisation volontaire déjà prévue par l'utilisateur). Comparer les rapports. Les appuis sur les touches en mode IR direct peuvent ne produire aucun événement USB : c'est un résultat attendu, pas un échec du logger.

### C. Conclusion de la phase logicielle

À la fin, le rapport doit distinguer :
1. observations USB vérifiées ;
2. absence d'observation USB pendant les appuis ;
3. hypothèses RF non vérifiées.

Aucune conclusion sur la modulation ou l'appairage RF ne peut être tirée de ces seuls éléments.

## Suite nécessaire pour l'analyse RF réelle

Il faudra ensuite un récepteur couvrant 2,4 GHz (SDR ou équipement équivalent) pour enregistrer des échantillons IQ. Le matériel radio pourra être choisi après validation de la chaîne de capture. Le firmware ESP32/CC2500 ne doit pas être figé avant cette étape.

## Fichiers concernés

- `Sources/HarmonyHID.swift` : points d'observation HID, sans changer le protocole ni le comportement.
- `Sources/HarmonyIdentify.swift` : lecture sysinfo existante.
- `Sources/RF/RFSoftwareDiagnostics.swift` : tampon et export local des observations HID.
