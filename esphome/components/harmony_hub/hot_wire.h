// Briques « sur le fil » du protocole HOT, sans aucune dependance a Arduino :
// testables sur PC (esphome/tests/test_resources.cpp + Tools/Hub/test_resources.py).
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

  void reset() { nseg_ = 0; flux_ = 0; hdrN_ = 0; frame_ = 0; nframes_ = 0; actif_ = false; }
  bool actif() const { return actif_; }
  size_t trames() const { return nframes_; }
  size_t restantes() const { return actif_ ? nframes_ - frame_ : 0; }

  /// Ajoute un morceau du flux zlib (la memoire doit rester valide jusqu'a la fin de l'emission).
  bool ajouter(const uint8_t *p, size_t n) {
    if (actif_ || nseg_ >= MAX_SEG) return false;
    if (n == 0) return true;
    seg_[nseg_].p = p; seg_[nseg_].n = n; ++nseg_;
    flux_ += n;
    return true;
  }

  /// Calcule l'en-tete (CRC du flux zlib compris) et arme l'emission.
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
    nframes_ = (hdrN_ + flux_ + 26) / 27;
    frame_ = 0;
    actif_ = true;
  }

  /// Produit la trame suivante (32 octets) ; faux quand tout est parti.
  bool suivante(uint8_t adresse, uint8_t t[32]) {
    if (!actif_ || frame_ >= nframes_) { actif_ = false; return false; }
    memset(t, 0, 32);
    t[1] = 0x12; t[2] = adresse;
    uint8_t h = (frame_ == 0) ? 0x20 : static_cast<uint8_t>(0x60 | ((frame_ - 1) & 0x0F));
    if (frame_ == nframes_ - 1) h |= 0x10;
    t[3] = h;
    lire(frame_ * 27, t + 4, 27);
    uint8_t s = 0;
    for (uint8_t i = 0; i < 31; ++i) s = static_cast<uint8_t>(s - t[i]);
    t[31] = s;
    if (++frame_ >= nframes_) actif_ = false;
    return true;
  }

 private:
  /// Lit jusqu'a `n` octets a partir de `off` dans (en-tete || flux) ; le reste est laisse a zero.
  void lire(size_t off, uint8_t *dst, size_t n) const {
    size_t pos = 0;                                       // debut du morceau courant
    for (size_t k = 0; k < n; ++k) {
      const size_t o = off + k;
      if (o < hdrN_) { dst[k] = hdr_[o]; continue; }
      size_t f = o - hdrN_;
      if (f >= flux_) return;
      pos = 0;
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
  size_t frame_ = 0, nframes_ = 0;
  bool actif_ = false;
};
