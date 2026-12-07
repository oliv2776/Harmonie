// Test hote de HotOutbox (hot_wire.h) : une emission dont la telecommande n'accuse plus
// aucune fenetre est abandonnee apres MAX_RENVOIS_SUITE renvois, au lieu de bloquer le hub.
// g++ -std=c++17 -Wall -o /tmp/to test_outbox.cpp && /tmp/to
#include "../components/harmonie_hub/hot_wire.h"
#include <assert.h>
#include <stdio.h>

static uint8_t flux[600];

// Arme une emission de plusieurs fenetres (600 octets = ~23 trames, 3 fenetres de 8).
static void armer(HotOutbox &o) {
  for (size_t i = 0; i < sizeof(flux); ++i) flux[i] = static_cast<uint8_t>(i * 7);
  o.reset();
  assert(o.ajouter(flux, sizeof(flux)));
  o.demarrer(3, 9, 5);
  assert(o.actif());
}

// Emet jusqu'a la fin de la fenetre en cours (ou de l'objet) ; renvoie le nombre de trames.
static int emettreFenetre(HotOutbox &o, uint32_t ms) {
  uint8_t t[32];
  int n = 0;
  while (o.suivante(0x42, t, ms)) ++n;
  return n;
}

int main() {
  HotOutbox o;

  // 1. Telecommande muette : chaque fenetre est renvoyee apres le delai, puis abandonnee.
  armer(o);
  uint32_t ms = 0;
  assert(emettreFenetre(o, ms) == 8 && o.enAttente());
  uint32_t renvois = 0;
  while (o.actif() && renvois < 100) {
    ms += 400;            // plus que DELAI_ACK_MS : renvoi de la fenetre
    o.tic(ms);
    ++renvois;
    emettreFenetre(o, ms);
  }
  assert(!o.actif());
  assert(o.abandons() == 1);
  assert(renvois == HotOutbox::MAX_RENVOIS_SUITE + 1);
  // une nouvelle reponse longue peut de nouveau partir
  armer(o);
  assert(o.abandons() == 1);

  // 2. Mauvais accuses repetes : meme abandon.
  armer(o);
  emettreFenetre(o, 0);
  int essais = 0;
  while (o.actif() && essais < 100) {
    o.accuse(7);          // jamais le numero de la fenetre en cours (0)
    ++essais;
    emettreFenetre(o, 0);
  }
  assert(!o.actif() && o.abandons() == 2);

  // 3. Renvois isoles entre des accuses valides : jamais d'abandon, l'objet part en entier.
  armer(o);
  ms = 0;
  int trames = emettreFenetre(o, ms);
  for (int fenetre = 0; o.actif(); ++fenetre) {
    for (uint32_t k = 0; k < HotOutbox::MAX_RENVOIS_SUITE; ++k) {   // juste sous la limite
      ms += 400;
      o.tic(ms);
      emettreFenetre(o, ms);
    }
    assert(o.actif());
    const uint32_t numero = fenetre == 0 ? 0 : ((fenetre - 1) % 15) + 1;
    assert(o.accuse(numero, ms));
    trames += emettreFenetre(o, ms);
  }
  assert(o.abandons() == 2);
  assert(trames > 0);

  puts("OK");
  return 0;
}
