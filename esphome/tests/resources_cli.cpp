// Outil hote : charge une ressource, traite une requete HOT et ecrit les trames (hex, une par ligne).
// Usage : resources_cli <nom> <etag> <hetag> <deflate.bin> <rawLen> <adler> <requete.json> [morceau]
// Pilote par Tools/Hub/test_resources.py. (hors de components/ : ESPHome compile tous les .cpp)
#include "../components/harmonie_hub/resource_core.h"
static const size_t HOT_FENETRE_TEST = HOT_FENETRE;
// Crochet normalement fourni par harmonie_hub.cpp (put reçu de la télécommande) : sans effet ici.
static void harmony_on_put(const char *, const uint8_t *, size_t) {}
// Emet toutes les trames en jouant la telecommande : elle accuse la fin de chaque fenetre
// (numero 0 pour la 1re, puis 1..15 en boucle, comme hot_wire.h).
static void emettreTout(uint8_t *t) {
  size_t n = 0;
  for (;;) {
    while (hotOut.suivante(0x42, t)) { ++n; for (int i = 0; i < 32; ++i) printf("%02x", t[i]); putchar('\n'); }
    if (!hotOut.enAttente()) break;
    size_t w = (n - 1) / HOT_FENETRE_TEST;
    hotOut.accuse(w == 0 ? 0 : ((w - 1) % 15) + 1);
  }
}
static uint8_t *lire(const char *p, size_t &n) {
  FILE *f = fopen(p, "rb"); if (!f) return nullptr;
  fseek(f, 0, SEEK_END); n = ftell(f); fseek(f, 0, SEEK_SET);
  uint8_t *b = (uint8_t *)malloc(n + 1); if (fread(b, 1, n, f) != n) return nullptr; fclose(f); return b;
}
// Mode --plan : rejoue une suite d'actions (une par ligne, comme les actions ESPHome) puis traite la requete.
//   efface | debut nom etag hetag max def raw adler | morceau nom offset base64 | fin nom
static int modePlan(const char *plan, const char *requete) {
  FILE *f = fopen(plan, "r"); if (!f) return 2;
  static char l[2048]; int ligne = 0;
  while (fgets(l, sizeof(l), f)) {
    ++ligne;
    char *mots[9] = {0}; int n = 0;
    for (char *t = strtok(l, " \r\n"); t && n < 9; t = strtok(nullptr, " \r\n")) mots[n++] = t;
    if (!n) continue;
    bool ok = false;
    if (!strcmp(mots[0], "efface")) { resToutEffacer(); ok = true; }
    else if (!strcmp(mots[0], "debut") && n == 8)
      ok = resDebut(mots[1], mots[2], mots[3], atoi(mots[4]), atoi(mots[5]), atoi(mots[6]), strtoul(mots[7], 0, 10));
    else if (!strcmp(mots[0], "morceau") && n == 4) {
      static uint8_t b[768]; int k = resBase64(mots[3], b, sizeof(b));
      ok = k > 0 && resMorceau(mots[1], atoi(mots[2]), b, k);
    } else if (!strcmp(mots[0], "fin") && n == 2) ok = resFin(mots[1]);
    if (!ok) { printf("REFUS ligne %d\n", ligne); return 0; }
  }
  fclose(f);
  size_t nq = 0; uint8_t *q = lire(requete, nq); if (!q) return 2;
  if (!resTraiter(q, nq, "7", 9, 5, 3)) { puts("NONRES"); return 0; }
  printf("ACTION %s\n", resDerniereAction);
  uint8_t t[32];
  emettreTout(t);
  return 0;
}

int main(int argc, char **argv) {
  if (argc == 4 && !strcmp(argv[1], "--plan")) return modePlan(argv[2], argv[3]);
  if (argc < 8) return 2;
  size_t nd = 0, nq = 0;
  uint8_t *d = lire(argv[4], nd), *q = lire(argv[7], nq);
  if (!d || !q) return 2;
  const uint32_t morceau = argc > 8 ? atoi(argv[8]) : 700;
  if (strcmp(argv[1], "-") != 0) {
    if (!resDebut(argv[1], argv[2], argv[3], 60, nd, strtoul(argv[5], 0, 10), strtoul(argv[6], 0, 10))) return 3;
    for (uint32_t o = 0; o < nd; o += morceau)               // envoi en morceaux, comme le fera HA
      if (!resMorceau(argv[1], o, d + o, (nd - o < morceau) ? nd - o : morceau)) return 4;
    if (!resFin(argv[1])) return 5;
  }
  if (!resTraiter(q, nq, "7", 9, 5, 3)) { puts("NONRES"); return 0; }
  printf("ACTION %s\n", resDerniereAction);
  uint8_t t[32];
  emettreTout(t);
  return 0;
}
