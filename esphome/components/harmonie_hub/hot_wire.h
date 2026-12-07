// Briques « sur le fil » du protocole HOT, sans aucune dependance a Arduino :
// testables sur PC (esphome/tests/resources_cli.cpp + Tools/Hub/test_resources.py, esphome/tests/test_outbox.cpp).
//
//  * varints LEB128, CRC-32/BZIP2, Adler-32 (et sa combinaison) ;
//  * HotOutbox : un objet HOT assemble a partir de plusieurs morceaux de memoire,
//    sans jamais en faire une copie, puis decoupe PAUSE PAR TRAME de 32 octets.
//    Necessaire pour les ressources (jusqu'a ~100 Ko) : le FIFO d'ACK du nRF24
//    ne tient que 3 trames, la suite part au fil des echanges radio.
//
// Hypothese NON verifiee sur le materiel : l'index de fragment (4 bits) reboucle
// apres 16 trames et la telecommande reassemble d'apres la longueur de l'en-tete.
#pragma once
#include <stddef.h>
#include <stdint.h>
#include <string.h>

static size_t hotVarint(uint8_t *o, uint32_t v) {
  size_t n = 0;
  do {
    uint8_t x = v & 0x7F;
    v >>= 7;
    o[n++] = v ? (x | 0x80) : x;
  } while (v);
  return n;
}

static bool hotLireVarint(const uint8_t *b, size_t lg, size_t &i, uint32_t &v) {
  v = 0;
  for (uint8_t k = 0; k < 35; k += 7) {
    if (i >= lg) return false;
    const uint8_t x = b[i++];
    v |= static_cast<uint32_t>(x & 0x7F) << k;
    if (!(x & 0x80)) return true;
  }
  return false;
}

static uint32_t hotCrc32Bzip2(const uint8_t *d, size_t n) {
  uint32_t c = 0xFFFFFFFF;
  for (size_t i = 0; i < n; ++i) {
    c ^= static_cast<uint32_t>(d[i]) << 24;
    for (uint8_t k = 0; k < 8; ++k) c = (c & 0x80000000) ? (c << 1) ^ 0x04C11DB7 : (c << 1);
  }
  return ~c;
}

/// CRC-32/BZIP2 en continu : c = 0xFFFFFFFF au depart, resultat = ~c.
static uint32_t hwCrcMaj(uint32_t c, const uint8_t *d, size_t n) {
  for (size_t i = 0; i < n; ++i) {
    c ^= static_cast<uint32_t>(d[i]) << 24;
    for (uint8_t k = 0; k < 8; ++k) c = (c & 0x80000000) ? (c << 1) ^ 0x04C11DB7 : (c << 1);
  }
  return c;
}

/// Adler-32 en continu : a = 1 au depart.
static uint32_t hwAdlerMaj(uint32_t adler, const uint8_t *d, size_t n) {
  uint32_t a = adler & 0xFFFF, b = adler >> 16;
  for (size_t i = 0; i < n; ++i) { a = (a + d[i]) % 65521; b = (b + a) % 65521; }
  return (b << 16) | a;
}

/// Adler-32 de la concatenation A||B, connaissant adler(A), adler(B) et la longueur de B (zlib).
static uint32_t hwAdlerCombine(uint32_t a1, uint32_t a2, size_t len2) {
  const uint32_t BASE = 65521;
  const uint32_t rem = static_cast<uint32_t>(len2 % BASE);
  uint32_t sum1 = a1 & 0xFFFF;
  uint32_t sum2 = (rem * sum1) % BASE;
  sum1 += (a2 & 0xFFFF) + BASE - 1;
  sum2 += ((a1 >> 16) & 0xFFFF) + ((a2 >> 16) & 0xFFFF) + BASE - rem;
  if (sum1 >= BASE) sum1 -= BASE;
  if (sum1 >= BASE) sum1 -= BASE;
  if (sum2 >= (BASE << 1)) sum2 -= (BASE << 1);
  if (sum2 >= BASE) sum2 -= BASE;
  return sum1 | (sum2 << 16);
}

/// En-tete d'un bloc zlib « stocke » (5 octets) : BFINAL, longueur, complement.
static void hwBlocStocke(uint8_t *o, uint16_t n, bool dernier) {
  o[0] = dernier ? 0x01 : 0x00;
  o[1] = n & 0xFF; o[2] = n >> 8;
  o[3] = ~n & 0xFF; o[4] = (~n >> 8) & 0xFF;
}

/// Objet HOT en cours d'emission : en-tete (varints) + flux zlib fait de morceaux.
class HotOutbox {
 public:
  static constexpr uint8_t MAX_SEG = 8;

  void reset() {
    nseg_ = 0; flux_ = 0; hdrN_ = 0; frame_ = 0; nframes_ = 0; actif_ = false; attente_ = false;
    renvoisSuite_ = 0;
  }
  bool actif() const { return actif_; }
  size_t trames() const { return nframes_; }
  size_t restantes() const { return actif_ ? nframes_ - frame_ : 0; }
  bool enAttente() const { return actif_ && attente_; }
  uint32_t renvois() const { return renvois_; }
  /// Emissions abandonnees depuis le demarrage (la telecommande n'accusait plus rien).
  uint32_t abandons() const { return abandons_; }

  /// Renvois de la meme fenetre sans aucun accuse valide entre deux : au-dela, la telecommande
  /// a abandonne l'echange (redemarrage, perte radio). Sans cette limite, la fenetre etait
  /// renvoyee indefiniment et, l'emission restant active, le hub refusait toute autre reponse
  /// longue jusqu'a son redemarrage. Au moins 20 x 300 ms = 6 s : au-dela des 5 s que la
  /// telecommande attend une reponse.
  static constexpr uint32_t MAX_RENVOIS_SUITE = 20;

  /// Accuse de la telecommande (paquet 0x40 recu d'elle) : la fenetre suivante peut partir.
  /// `ack` = varint porte par l'accuse : numero de la derniere fenetre que la telecommande a
  /// validee (hal : [0xa8] <- seq du dernier en-tete, mis a jour seulement si la fenetre est
  /// complete ; en etat RecvDrop elle accuse quand meme mais sans le mettre a jour).
  /// Faux si l'accuse ne correspond pas a la fenetre en cours : elle est alors renvoyee.
  bool accuse(uint32_t ack, uint32_t ms = 0) {
    if (!attente_) return true;
    attente_ = false;
    if (ack != seqFen_) { renvoyer(); return false; }
    renvoisSuite_ = 0;
    tLibre_ = ms + pauseMs;
    return true;
  }

  /// Pause imposee apres chaque accuse de fenetre (diagnostic : allonger la duree d'envoi).
  static inline uint32_t pauseMs = 0;

  /// Sans accuse apres une fin de fenetre : on la renvoie depuis son debut. La telecommande
  /// reprend la position annoncee par le paquet 0x40 (hal, hot_set_pos_idx) ; apres une
  /// trame perdue (etat RecvDrop) elle ignore tout jusqu'au prochain 0x40.
  void tic(uint32_t ms) {
    if (!actif_ || !attente_ || ms - tAttente_ < DELAI_ACK_MS) return;
    attente_ = false;
    renvoyer();
  }

  /// Ajoute un morceau du flux zlib (la memoire doit rester valide jusqu'a la fin de l'emission).
  bool ajouter(const uint8_t *p, size_t n) {
    if (actif_ || nseg_ >= MAX_SEG) return false;
    if (n == 0) return true;
    seg_[nseg_].p = p; seg_[nseg_].n = n; ++nseg_;
    flux_ += n;
    return true;
  }

  /// Calcule l'en-tete (CRC du flux zlib compris) et arme l'emission.
  ///
  /// Decoupage du hub d'origine (hal, hot_send_message_and_data) : fenetres de FENETRE paquets.
  /// Le 1er paquet de l'objet est 0x20 + en-tete complet ; chaque fenetre suivante commence par
  /// 0x40 + varint(ack) + varint(position dans le flux zlib), qui rearme le minuteur de reception
  /// de la telecommande et remet son index de fragment a 0 (hal, hot_set_pos_idx) ; puis
  /// 0x60 | index (0..FENETRE-2). Le reste de chaque paquet porte la suite du flux.
  void demarrer(uint32_t ack, uint32_t type, uint32_t compteur) {
    uint32_t c = 0xFFFFFFFF;
    for (uint8_t i = 0; i < nseg_; ++i) c = hwCrcMaj(c, seg_[i].p, seg_[i].n);
    hdrN_ = 0;
    hdrN_ += hotVarint(hdr_ + hdrN_, ack);
    hdrN_ += hotVarint(hdr_ + hdrN_, static_cast<uint32_t>(flux_));
    hdrN_ += hotVarint(hdr_ + hdrN_, 513);               // HOT version 1
    hdrN_ += hotVarint(hdr_ + hdrN_, ~c);
    hdrN_ += hotVarint(hdr_ + hdrN_, type | 0x80);       // reponse
    hdrN_ += hotVarint(hdr_ + hdrN_, compteur);          // compteur de la requete
    ack_ = ack;
    // nombre de paquets : simulation du decoupage
    size_t pos = 0, f = 0;
    do {
      uint8_t tmp[8];
      size_t entete = (f == 0) ? hdrN_ : (fenetre(f) ? hotVarint(tmp, ack) + hotVarint(tmp, pos) : 0);
      size_t place = 27 - entete;
      pos += (flux_ - pos < place) ? flux_ - pos : place;
      ++f;
    } while (pos < flux_);
    nframes_ = f;
    frame_ = 0;
    pos_ = 0;
    fenFrame_ = 0;
    fenPos_ = 0;
    attente_ = false;
    renvois_ = 0;
    renvoisSuite_ = 0;
    actif_ = true;
  }

  /// Produit la trame suivante (32 octets) ; faux quand tout est parti.
  bool suivante(uint8_t adresse, uint8_t t[32], uint32_t ms = 0) {
    if (!actif_ || frame_ >= nframes_) { actif_ = false; return false; }
    if (attente_) return false;
    if (pauseMs && static_cast<int32_t>(ms - tLibre_) < 0) return false;
    if (FENETRE && frame_ % FENETRE == 0) {
      fenFrame_ = frame_; fenPos_ = pos_;
      // numero de fenetre comme le hub d'origine : 0 pour l'en-tete d'objet (toujours accepte
      // par hot_verify_msg_seq), puis 1..15 (la telecommande incremente son attendu a chaque
      // fenetre accusee et reboucle de 15 a 1)
      const size_t w = frame_ / FENETRE;
      seqFen_ = w == 0 ? 0 : static_cast<uint8_t>(((w - 1) % 15) + 1);
    }
    memset(t, 0, 32);
    t[1] = 0x12; t[2] = adresse;
    uint8_t *d = t + 4;
    size_t n = 0;
    uint8_t h;
    if (frame_ == 0) {
      h = 0x20;
      memcpy(d, hdr_, hdrN_); n = hdrN_;
    } else if (fenetre(frame_)) {
      h = static_cast<uint8_t>(0x40 | seqFen_);
      n += hotVarint(d + n, ack_);
      n += hotVarint(d + n, static_cast<uint32_t>(pos_));
    } else {
      h = static_cast<uint8_t>(0x60 | ((FENETRE ? (frame_ % FENETRE) - 1 : frame_ - 1) & 0x0F));
    }
    size_t place = 27 - n;
    size_t k = (flux_ - pos_ < place) ? flux_ - pos_ : place;
    lireFlux(pos_, d + n, k);
    pos_ += k;
    // 0x10 : dernier paquet de l'objet OU de la fenetre (hub d'origine, 0x42c54c) ; la
    // telecommande y repond par un accuse (evenement PacketAck de son automate).
    const bool finFenetre = FENETRE && frame_ % FENETRE == FENETRE - 1;
    if (frame_ == nframes_ - 1 || finFenetre) h |= 0x10;
    t[3] = h;
    uint8_t s = 0;
    for (uint8_t i = 0; i < 31; ++i) s = static_cast<uint8_t>(s - t[i]);
    t[31] = s;
    if (++frame_ >= nframes_) actif_ = false;
    else if (finFenetre) { attente_ = true; tAttente_ = ms; }
    return true;
  }

 private:
  // 0 = pas de paquets 0x40 (objet d'un seul tenant, index 4 bits qui reboucle).
  // 8 = decoupage du hub d'origine : fenetres de 8 paquets, la derniere marquee 0x10,
  // puis attente de l'accuse de la telecommande avant la fenetre suivante.
#ifndef HOT_FENETRE
#define HOT_FENETRE 8
#endif
  static constexpr uint32_t DELAI_ACK_MS = 300;
  static constexpr size_t FENETRE = HOT_FENETRE;
  static bool fenetre(size_t f) { return FENETRE != 0 && (f % (FENETRE ? FENETRE : 1)) == 0; }

  /// Repart du debut de la fenetre en cours, ou abandonne l'emission apres trop d'echecs.
  void renvoyer() {
    frame_ = fenFrame_;
    pos_ = fenPos_;
    ++renvois_;
    if (++renvoisSuite_ > MAX_RENVOIS_SUITE) {
      reset();
      ++abandons_;
    }
  }

  /// Copie `n` octets du flux zlib a partir de `off`.
  void lireFlux(size_t off, uint8_t *dst, size_t n) const {
    for (size_t k = 0; k < n; ++k) {
      size_t f = off + k, pos = 0;
      for (uint8_t i = 0; i < nseg_; ++i) {
        if (f < pos + seg_[i].n) { dst[k] = seg_[i].p[f - pos]; break; }
        pos += seg_[i].n;
      }
    }
  }

  struct Seg { const uint8_t *p; size_t n; } seg_[MAX_SEG];
  uint8_t nseg_ = 0;
  size_t flux_ = 0;
  uint8_t hdr_[32];
  size_t hdrN_ = 0;
  size_t frame_ = 0, nframes_ = 0, pos_ = 0;
  size_t fenFrame_ = 0, fenPos_ = 0;
  bool attente_ = false;
  uint8_t seqFen_ = 0;
  uint32_t tAttente_ = 0, renvois_ = 0, tLibre_ = 0;
  uint32_t renvoisSuite_ = 0, abandons_ = 0;
  uint32_t ack_ = 0;
  bool actif_ = false;
};
