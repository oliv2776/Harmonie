// Outil hote : charge une ressource, traite une requete HOT et ecrit les trames (hex, une par ligne).
// Usage : resources_cli <nom> <etag> <hetag> <deflate.bin> <rawLen> <adler> <requete.json> [morceau]
// Pilote par Tools/Hub/test_resources.py. (hors de components/ : ESPHome compile tous les .cpp)
#include "../components/harmony_hub/resource_core.h"
static uint8_t *lire(const char *p, size_t &n) {
  FILE *f = fopen(p, "rb"); if (!f) return nullptr;
  fseek(f, 0, SEEK_END); n = ftell(f); fseek(f, 0, SEEK_SET);
  uint8_t *b = (uint8_t *)malloc(n + 1); if (fread(b, 1, n, f) != n) return nullptr; fclose(f); return b;
}
int main(int argc, char **argv) {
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
  while (hotOut.suivante(0x42, t)) { for (int i = 0; i < 32; ++i) printf("%02x", t[i]); putchar('\n'); }
  return 0;
}
