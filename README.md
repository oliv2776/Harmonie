

## Investigation radio du Hub Harmonie

Le plan de travail matériel et les limites de l'investigation RF sont documentés dans :

- [Investigation RF — phase logicielle et banc de test](Documentation/RF/SOFTWARE_ONLY_INVESTIGATION.md)
- [Plan de tests ESP32 / nRF24L01+ / infrarouge](Documentation/RF/PLAN_TESTS_NRF24L01.md)
- [Plan du hub DIY : étapes et critères de passage](Documentation/RF/DIY_HUB_PLAN.md)

**Important :** les modules nRF24L01+ PA/LNA sont actuellement des candidats de banc de test. Leur fonctionnement entre eux ne démontre pas leur compatibilité avec la liaison radio propriétaire Logitech. Ne pas présenter la fonction Hub RF comme acquise avant des mesures indépendantes.


## Firmware ESP32 de diagnostic

Le firmware Arduino de test du banc matériel est disponible dans [Firmware/ESP32_Diagnostic](Firmware/ESP32_Diagnostic/README.md) avec le sketch [ESP32_Diagnostic.ino](Firmware/ESP32_Diagnostic/ESP32_Diagnostic.ino). Il propose les tests SPI nRF24, la liaison entre deux nRF24 et la réception IR de la Harmony.


## Contrôleur autonome ESP32 (IR + RF expérimental)

Le contrôleur ESP32 relié au Mac pour apprendre et émettre des commandes IR, ainsi que tester la réception nRF24 expérimentale, est documenté dans [Tools/ESP32Controller](Tools/ESP32Controller/README.md). Il complète le diagnostic multi-familles [Tools/ESP32Diagnostic](Tools/ESP32Diagnostic/README.md).

La réception RF Logitech reste expérimentale : l'adresse 40 bits Harmoino est normalement obtenue depuis un Hub appairé, et la compatibilité de la Harmony Ultimate One à écran tactile n'est pas confirmée.
