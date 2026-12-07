// Test hote : cd esphome/tests && g++ -std=c++11 -Wall -o /tmp/tp test_provision.cpp && /tmp/tp
// (hors de components/ : ESPHome compile tous les .cpp d un composant, et celui-ci a un main())
#include "../components/harmonie_hub/provision_core.h"
#include <assert.h>
int main() {
  char out[400];
  int n = hotProvisionJson(out, sizeof(out), HOT_PROVISION_DEFAUT);
  assert(n > 0 && n < 290);
  puts(out);
  // taille de la reponse HOT : json complet, zlib stocke (+11), en-tete (~14), 27 octets par paquet
  int json = 46 + n, z = json + 11, flux = z + 14, paquets = (flux + 26) / 27;
  printf("data=%d json=%d flux=%d paquets=%d (max 16)\n", n, json, flux, paquets);
  assert(paquets <= 16);
  // refus d'une valeur dangereuse et d'un tampon trop petit
  HotProvision mauvais = HOT_PROVISION_DEFAUT; mauvais.email = "a\"b";
  assert(hotProvisionJson(out, sizeof(out), mauvais) == -1);
  assert(hotProvisionJson(out, 20, HOT_PROVISION_DEFAUT) == -1);
  puts("OK");
  return 0;
}
