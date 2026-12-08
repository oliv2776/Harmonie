// Clavier et souris du Hub Harmonie, communs au Bluetooth BLE (bt_ble.h) et classique
// (bt_classique.h) : descripteur HID, noms des touches envoyees par Home Assistant (action
// bt_touche) et deplacements de la souris.
#pragma once
#if defined(HARMONIE_CORE_CONTEXT) && (defined(HARMONIE_BT_BLE) || defined(HARMONIE_BT_CLASSIQUE))
#include <cstdint>
#include <cstring>
#include "esp_timer.h"

// ---------------------------------------------------------------------------
// Descripteur HID : rapport 1 clavier (modificateurs, reserve, 6 touches ; voyants en sortie),
// rapport 2 touches media (usage Consumer 16 bits), rapport 3 souris (3 boutons, X, Y, molette
// relatifs, 4 octets).
// ---------------------------------------------------------------------------
static const uint8_t btDescripteur[] = {
    0x05, 0x01, 0x09, 0x06, 0xA1, 0x01, 0x85, 0x01,             // clavier, rapport 1
    0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01,
    0x75, 0x01, 0x95, 0x08, 0x81, 0x02,                         //   modificateurs
    0x95, 0x01, 0x75, 0x08, 0x81, 0x01,                         //   reserve
    0x95, 0x05, 0x75, 0x01, 0x05, 0x08, 0x19, 0x01, 0x29, 0x05,
    0x91, 0x02, 0x95, 0x01, 0x75, 0x03, 0x91, 0x01,             //   voyants (sortie)
    0x95, 0x06, 0x75, 0x08, 0x15, 0x00, 0x25, 0x65,
    0x05, 0x07, 0x19, 0x00, 0x29, 0x65, 0x81, 0x00,             //   6 touches
    0xC0,
    0x05, 0x0C, 0x09, 0x01, 0xA1, 0x01, 0x85, 0x02,             // media, rapport 2
    0x15, 0x00, 0x26, 0xFF, 0x03, 0x19, 0x00, 0x2A, 0xFF, 0x03,
    0x75, 0x10, 0x95, 0x01, 0x81, 0x00,
    0xC0,
    0x05, 0x01, 0x09, 0x02, 0xA1, 0x01, 0x85, 0x03,             // souris, rapport 3
    0x09, 0x01, 0xA1, 0x00,                                     //   pointeur
    0x05, 0x09, 0x19, 0x01, 0x29, 0x03, 0x15, 0x00, 0x25, 0x01,
    0x95, 0x03, 0x75, 0x01, 0x81, 0x02,                         //   3 boutons
    0x95, 0x01, 0x75, 0x05, 0x81, 0x01,                         //   bourrage
    0x05, 0x01, 0x09, 0x30, 0x09, 0x31, 0x09, 0x38,
    0x15, 0x81, 0x25, 0x7F, 0x75, 0x08, 0x95, 0x03, 0x81, 0x06, //   X, Y, molette relatifs
    0xC0,
    0xC0,
};

struct BtTouche { const char *nom; uint8_t rapport; uint16_t code; };
// Noms utilises par Home Assistant (francais et anglais) -> usage HID.
static const BtTouche BT_TOUCHES[] = {
    {"haut", 1, 0x52}, {"bas", 1, 0x51}, {"gauche", 1, 0x50}, {"droite", 1, 0x4F},
    {"up", 1, 0x52}, {"down", 1, 0x51}, {"left", 1, 0x50}, {"right", 1, 0x4F},
    {"ok", 1, 0x28}, {"entree", 1, 0x28}, {"select", 1, 0x28},
    {"retour", 1, 0x29}, {"echap", 1, 0x29}, {"back", 1, 0x29},
    {"effacer", 1, 0x2A}, {"tab", 1, 0x2B}, {"espace", 1, 0x2C},
    {"debut", 1, 0x4A}, {"fin", 1, 0x4D}, {"page_haut", 1, 0x4B}, {"page_bas", 1, 0x4E},
    {"menu", 1, 0x65}, {"f1", 1, 0x3A}, {"f2", 1, 0x3B}, {"f3", 1, 0x3C}, {"f4", 1, 0x3D},
    {"f11", 1, 0x44}, {"plein_ecran", 1, 0x44},
    {"lecture_pause", 2, 0x00CD}, {"play_pause", 2, 0x00CD}, {"stop", 2, 0x00B7},
    {"suivant", 2, 0x00B5}, {"precedent", 2, 0x00B6}, {"avance", 2, 0x00B3}, {"recul", 2, 0x00B4},
    {"volume_plus", 2, 0x00E9}, {"volume_moins", 2, 0x00EA}, {"muet", 2, 0x00E2},
    {"accueil", 2, 0x0223},
};

// ---------------------------------------------------------------------------
// Souris. Un deplacement dure `ms` (250 ms au moins : un balayage sur l'ecran de la
// telecommande arrive en une seule fois) ; le pointeur accelere de 4 a 24 px par rapport
// (toutes les 15 ms). Le meme deplacement redemande avant la fin (touche maintenue, repetee
// par Home Assistant) prolonge le mouvement sans repartir lentement.
// ---------------------------------------------------------------------------
struct BtSouris { const char *nom; int8_t dx, dy, molette; uint8_t boutons; };
static const BtSouris BT_SOURIS[] = {
    {"souris_haut", 0, -1, 0, 0}, {"souris_bas", 0, 1, 0, 0},
    {"souris_gauche", -1, 0, 0, 0}, {"souris_droite", 1, 0, 0, 0},
    {"clic", 0, 0, 0, 1}, {"clic_droit", 0, 0, 0, 2}, {"clic_milieu", 0, 0, 0, 4},
    {"molette_haut", 0, 0, 1, 0}, {"molette_bas", 0, 0, -1, 0},
};

using BtSourisEnvoi = void (*)(uint8_t boutons, int8_t dx, int8_t dy, int8_t molette);
static BtSourisEnvoi btSourisEnvoi = nullptr;     // fourni par bt_ble.h / bt_classique.h
using BtNoter = void (*)(const char *fmt, ...);
static BtNoter btJournalNoter = nullptr;          // journal « Bluetooth (journal) » du mode actif
static esp_timer_handle_t bsTimerPas = nullptr, bsTimerClic = nullptr;
static const BtSouris *volatile bsMouvement = nullptr;
static volatile int64_t bsFin = 0;
static volatile uint16_t bsPas = 0;
static constexpr uint64_t BS_PERIODE_US = 15000;

static const BtSouris *btSourisTrouver(const char *nom) {
  for (const auto &s : BT_SOURIS)
    if (strcmp(s.nom, nom) == 0) return &s;
  return nullptr;
}

static void bsArreter() {
  if (bsTimerPas) esp_timer_stop(bsTimerPas);
  bsMouvement = nullptr;
  bsPas = 0;
}

static void bsTic(void *) {
  const BtSouris *m = bsMouvement;
  if (m == nullptr || btSourisEnvoi == nullptr || esp_timer_get_time() >= bsFin) { bsArreter(); return; }
  const uint16_t n = bsPas;
  bsPas = n + 1;
  if (m->molette) {
    if (n % 8 == 0) btSourisEnvoi(0, 0, 0, m->molette);       // un cran toutes les 120 ms
    return;
  }
  const int v = n < 20 ? 4 + n : 24;
  btSourisEnvoi(0, static_cast<int8_t>(m->dx * v), static_cast<int8_t>(m->dy * v), 0);
}

static void bsRelacherClic(void *) {
  if (btSourisEnvoi) btSourisEnvoi(0, 0, 0, 0);
}

static void btSourisInit() {
  esp_timer_create_args_t a = {};
  a.callback = bsTic;
  a.name = "bt_souris";
  esp_timer_create(&a, &bsTimerPas);
  a.callback = bsRelacherClic;
  a.name = "bt_clic";
  esp_timer_create(&a, &bsTimerClic);
}

// ---------------------------------------------------------------------------
// Trackpad de la telecommande. L'ecran trackpad du firmware Harmony (luadraws/hops/wii.lua),
// prevu pour la Wii, envoie au hub « hot.1.bthid.report » suivi d'un rapport brut :
//   0x22 dx dy : deplacement relatif, 16 bits gros-boutiste chacun (doigt x 1,5 ; une valeur
//                negative -a est codee 0xFFFF - a, donc avec 1 de trop) ;
//   0x21 x y   : position absolue (recentrage du curseur de la Wii) : ignore ici ;
//   0x20 0x0B e : bouton A (toucher) appuye (e = 1) ou relache (e = 0) -> clic gauche ;
//   0x20 0x0F e : bouton Home (en bas de l'ecran) -> clic droit.
// La telecommande attend la reponse du hub avant d'envoyer le rapport suivant et cumule le
// deplacement entre-temps.
// ---------------------------------------------------------------------------
static constexpr int TP_GAIN_NUM = 2, TP_GAIN_DEN = 1;   // pixels du Mac par unite recue
static uint8_t bsBoutonsTp = 0;
static esp_timer_handle_t tpTimerRelache = nullptr;
static uint32_t tpNb = 0, tpNbMvt = 0, tpNbBtn = 0, tpNbAutres = 0;
static int64_t tpDernierJournal = 0;

// Securite : un bouton du trackpad reste enfonce au plus 400 ms. Un « relache » perdu laissait
// sinon le bouton gauche enfonce cote Mac, qui ne prenait plus les clics de son propre trackpad.
static void tpRelacherTout(void *) {
  if (bsBoutonsTp == 0 || btSourisEnvoi == nullptr) return;
  bsBoutonsTp = 0;
  btSourisEnvoi(0, 0, 0, 0);
}

/// Journal du trackpad (diagnostic) : rapports recus par type et dernier rapport, au plus toutes
/// les 2 s, et a chaque bouton.
static void tpJournal(const uint8_t *d, size_t n, bool forcer) {
  if (btJournalNoter == nullptr) return;
  const int64_t t = esp_timer_get_time();
  if (!forcer && t - tpDernierJournal < 2000000) return;
  tpDernierJournal = t;
  char hex[3 * 8 + 1] = "";
  for (size_t i = 0; i < n && i < 8; ++i) snprintf(hex + 3 * i, 4, "%02x ", d[i]);
  btJournalNoter("trackpad : %u rapports (mvt %u, bouton %u, autre %u), dernier %u o : %s", tpNb, tpNbMvt,
                 tpNbBtn, tpNbAutres, static_cast<unsigned>(n), hex);
}

/// Requete hot.1.bthid.report sans octets apres le JSON : on note le JSON pour comprendre.
static void btTrackpadSansDonnees(const uint8_t *json, size_t nj) {
  if (btJournalNoter == nullptr) return;
  char t[80];
  size_t k = 0;
  for (size_t i = 0; i < nj && k + 1 < sizeof(t); ++i) t[k++] = json[i] >= 32 && json[i] < 127 ? static_cast<char>(json[i]) : '.';
  t[k] = '\0';
  btJournalNoter("trackpad sans donnees : %s", t);
}

static void btTrackpad(const uint8_t *d, size_t n) {
  if (n < 1) return;
  ++tpNb;
  if (d[0] == 0x22 && n >= 5) ++tpNbMvt;
  else if (d[0] == 0x20 && n >= 3) ++tpNbBtn;
  else ++tpNbAutres;
  tpJournal(d, n, d[0] == 0x20 || tpNb == 1);
  if (btSourisEnvoi == nullptr) return;
  if (tpTimerRelache == nullptr) {
    esp_timer_create_args_t a = {};
    a.callback = tpRelacherTout;
    a.name = "bt_tp_relache";
    esp_timer_create(&a, &tpTimerRelache);
  }
  if (d[0] == 0x22 && n >= 5) {
    int dx = static_cast<int16_t>((d[1] << 8) | d[2]);
    int dy = static_cast<int16_t>((d[3] << 8) | d[4]);
    if (dx < 0) dx += 1;
    if (dy < 0) dy += 1;
    dx = dx * TP_GAIN_NUM / TP_GAIN_DEN;
    dy = dy * TP_GAIN_NUM / TP_GAIN_DEN;
    for (int k = 0; (dx || dy) && k < 16; ++k) {        // rapports de -127 a 127
      const int sx = dx > 127 ? 127 : (dx < -127 ? -127 : dx);
      const int sy = dy > 127 ? 127 : (dy < -127 ? -127 : dy);
      btSourisEnvoi(bsBoutonsTp, static_cast<int8_t>(sx), static_cast<int8_t>(sy), 0);
      dx -= sx;
      dy -= sy;
    }
  } else if (d[0] == 0x20 && n >= 3) {
    const uint8_t masque = d[1] == 0x0B ? 1 : (d[1] == 0x0F ? 2 : 0);
    if (masque == 0) return;
    bsBoutonsTp = d[2] ? static_cast<uint8_t>(bsBoutonsTp | masque) : static_cast<uint8_t>(bsBoutonsTp & ~masque);
    btSourisEnvoi(bsBoutonsTp, 0, 0, 0);
    if (tpTimerRelache) {
      esp_timer_stop(tpTimerRelache);
      if (bsBoutonsTp) esp_timer_start_once(tpTimerRelache, 400000ULL);
    }
  }
}

/// Clic (bouton enfonce `ms`, 40 ms au moins), deplacement ou molette pendant `ms`.
static void btSourisAction(const BtSouris *s, uint32_t ms) {
  if (btSourisEnvoi == nullptr || bsTimerPas == nullptr) return;
  if (s->boutons) {
    bsArreter();
    esp_timer_stop(bsTimerClic);
    btSourisEnvoi(s->boutons, 0, 0, 0);
    esp_timer_start_once(bsTimerClic, static_cast<uint64_t>(ms < 40 ? 40 : ms) * 1000ULL);
    return;
  }
  const int64_t fin = esp_timer_get_time() + static_cast<int64_t>(ms < 250 ? 250 : ms) * 1000;
  if (bsMouvement == s) {        // meme geste encore demande : on prolonge, sans ralentir
    bsFin = fin;
    return;
  }
  bsArreter();
  bsMouvement = s;
  bsFin = fin;
  bsTic(nullptr);                // premier pas tout de suite
  esp_timer_start_periodic(bsTimerPas, BS_PERIODE_US);
}

#endif
