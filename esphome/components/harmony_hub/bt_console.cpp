#include "esphome/core/defines.h"
#ifdef HARMONIE_BT
// Le coeur Arduino libere la memoire du controleur Bluetooth au demarrage si aucun module ne
// declare s'en servir (initArduino) : le controleur ne pourrait plus etre initialise.
extern "C" bool btInUse() { return true; }
#endif
