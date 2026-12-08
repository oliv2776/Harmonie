// Ressources en flash (res_flash.h + resource_core.h) sur une partition simulee :
// effacement avant ecriture, place a la suite, repli en RAM quand la partition est pleine,
// tout repart du debut apres resToutEffacer.
// g++ -std=c++17 -Istub_esp -o /tmp/trf test_res_flash.cpp && /tmp/trf
#include <cstdio>
#include <cstdlib>
#include <vector>
struct SerialSim {
  template <typename T> void print(T) {}
  template <typename T> void println(T) {}
  void println() {}
} Serial;
#define F(x) x
#define HARMONIE_CORE_CONTEXT
#include "esp_partition.h"
#include "../components/harmonie_hub/res_flash.h"
#include "../components/harmonie_hub/resource_core.h"
static void harmony_on_put(const char *, const uint8_t *, size_t) {}

static int echecs = 0;
#define VERIF(c, m) do { if (c) printf("  [ok] %s\n", m); else { printf("  [ECHEC] %s\n", m); ++echecs; } } while (0)

static bool pousser(const char *nom, const std::vector<uint8_t> &d) {
  if (!resDebut(nom, "e", "e", 60, d.size(), d.size() * 3, 1)) return false;
  for (size_t o = 0; o < d.size(); o += 480)
    if (!resMorceau(nom, o, d.data() + o, d.size() - o < 480 ? d.size() - o : 480)) return false;
  return resFin(nom);
}

static std::vector<uint8_t> donnees(size_t n, uint8_t graine) {
  std::vector<uint8_t> v(n);
  for (size_t i = 0; i < n; ++i) v[i] = static_cast<uint8_t>(graine + i * 7);
  return v;
}

int main() {
  memset(simFlash, 0x00, sizeof(simFlash));            // flash « sale » au depart
  const auto a = donnees(6209, 1), b = donnees(3680, 2), c = donnees(5300, 3);
  VERIF(pousser("DeviceList", a) && pousser("MapList", b) && pousser("img", c), "trois ressources poussees");
  const ResEntry *ra = resTrouver("DeviceList"), *rb = resTrouver("MapList"), *rc = resTrouver("img");
  VERIF(ra->enFlash && rb->enFlash && rc->enFlash, "toutes en flash");
  VERIF(memcmp(ra->def, a.data(), a.size()) == 0 && memcmp(rb->def, b.data(), b.size()) == 0 &&
            memcmp(rc->def, c.data(), c.size()) == 0, "contenu relu a l'identique a travers la projection");
  VERIF(rb->def == ra->def + ((a.size() + 3) & ~3u), "place a la suite, alignee sur 4 octets");
  VERIF(simErreursBits == 0, "aucune ecriture sans effacement prealable");
  VERIF(simEffacements == 4, "secteurs effaces au fur et a mesure (15,2 Ko -> 4 secteurs)");

  // remplacement d'une ressource du meme nom : nouvelle place, ancienne perdue jusqu'au prochain effacement
  const auto b2 = donnees(3000, 9);
  VERIF(pousser("MapList", b2), "MapList remplacee");
  rb = resTrouver("MapList");
  VERIF(rb->enFlash && memcmp(rb->def, b2.data(), b2.size()) == 0, "nouvelle version servie");

  // partition pleine : repli en RAM
  const auto gros = donnees(50 * 1024, 4);
  VERIF(pousser("Fond", gros), "ressource de 50 Ko acceptee");
  const ResEntry *rg = resTrouver("Fond");
  VERIF(!rg->enFlash && memcmp(rg->def, gros.data(), gros.size()) == 0, "trop grande pour la flash : en RAM");

  // nouvelle poussee : tout repart du debut, reefface
  resToutEffacer();
  const int avant = simEffacements;
  VERIF(pousser("DeviceList", b) && resTrouver("DeviceList")->def == simFlash, "apres effacement, retour au debut");
  VERIF(simEffacements == avant + 1 && simErreursBits == 0, "le secteur reutilise est reefface");
  VERIF(memcmp(resTrouver("DeviceList")->def, b.data(), b.size()) == 0, "contenu correct apres reutilisation");

  printf(echecs ? "ECHECS : %d\n" : "OK\n", echecs);
  return echecs ? 1 : 0;
}
