// Bluetooth vers un PC (media center Linux ou Windows) : le Hub Harmonie se presente comme un
// clavier Bluetooth Low Energy (HID over GATT), avec les touches media.
//
// BLE seul, pile NimBLE : la partie « Bluetooth classique » (consoles) n'est pas compilee et
// le coeur Arduino rend sa memoire au demarrage (bleInUse vrai, btClassicInUse faux).
// Une seule connexion a la fois (CONFIG_BT_NIMBLE_MAX_CONNECTIONS=1) ; plusieurs PC peuvent
// rester appaires (liaisons gardees en NVS), le premier qui se reconnecte est servi.
//
// Active seulement avec « bluetooth_pc: true » sous harmonie_hub (sdkconfig : __init__.py).
// Ne compile que dans harmonie_hub.cpp (ESPHome inclut tous les .h du composant ailleurs).
#pragma once
#if defined(HARMONIE_CORE_CONTEXT) && defined(HARMONIE_BT_PC)

#include <cstdarg>
#include <cstdio>
#include <cstring>
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "host/ble_hs.h"
#include "host/util/util.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"

extern "C" void ble_store_config_init(void);

// Le coeur Arduino libere au demarrage la memoire des modes Bluetooth non utilises : on garde
// le BLE, on rend le Bluetooth classique. Defini ici, donc dans harmonie_hub.cpp (toujours lie) :
// la version faible du coeur est remplacee.
extern "C" bool bleInUse(void) { return true; }

// ---------------------------------------------------------------------------
// Journal : derniere etape, recopiee par loop() dans le capteur « Bluetooth (journal) »
// (les rappels NimBLE tournent dans sa propre tache).
// ---------------------------------------------------------------------------
static portMUX_TYPE bpMux = portMUX_INITIALIZER_UNLOCKED;
static char bpJournal[112];
static volatile uint32_t bpJournalN = 0;

static void bpNoter(const char *fmt, ...) {
  char t[sizeof(bpJournal)];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(t, sizeof(t), fmt, ap);
  va_end(ap);
  ESP_LOGI("harmonie_bt", "%s", t);
  taskENTER_CRITICAL(&bpMux);
  memcpy(bpJournal, t, sizeof(t));
  bpJournalN = bpJournalN + 1;
  taskEXIT_CRITICAL(&bpMux);
}

/// Copie la derniere etape si elle a change depuis `vu`.
static bool harmonie_bt_journal(uint32_t &vu, char *out, size_t n) {
  if (vu == bpJournalN) return false;
  taskENTER_CRITICAL(&bpMux);
  vu = bpJournalN;
  snprintf(out, n, "%s", bpJournal);
  taskEXIT_CRITICAL(&bpMux);
  return true;
}

// ---------------------------------------------------------------------------
// Descripteur HID : rapport 1 clavier (modificateurs, reserve, 6 touches ; voyants en sortie),
// rapport 2 touches media (usage Consumer 16 bits).
// ---------------------------------------------------------------------------
static const uint8_t bpDescripteur[] = {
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
};

struct BpTouche { const char *nom; uint8_t rapport; uint16_t code; };
// Noms utilises par Home Assistant (francais et anglais) -> usage HID.
static const BpTouche BP_TOUCHES[] = {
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
// Etat
// ---------------------------------------------------------------------------
static volatile bool bpDemarre = false;
static volatile bool bpConnecte = false;
static volatile bool bpVisible = false;      // fenetre d'appairage ouverte
static uint16_t bpConn = BLE_HS_CONN_HANDLE_NONE;
static uint8_t bpAdrType = BLE_OWN_ADDR_PUBLIC;
static uint16_t bpHClavier = 0, bpHMedia = 0, bpHBatterie = 0;
static esp_timer_handle_t bpTimerRelache = nullptr;
static esp_timer_handle_t bpTimerVisible = nullptr;
static volatile uint8_t bpRapportRelache = 0;
static void bpAnnoncer();

// ---------------------------------------------------------------------------
// GATT : service HID (0x1812), batterie (0x180F), informations (0x180A)
// ---------------------------------------------------------------------------
struct BpValeur { const uint8_t *p; uint16_t n; };
static const uint8_t BP_HID_INFO[] = {0x11, 0x01, 0x00, 0x02};          // HID 1.11, normalement connectable
static const uint8_t BP_PROTOCOLE[] = {0x01};                           // mode rapport
static const uint8_t BP_BATTERIE[] = {100};
static const uint8_t BP_PNP[] = {0x02, 0x3A, 0x30, 0x01, 0x48, 0x00, 0x01};   // USB, VID 0x303A, PID 0x4801
static const uint8_t BP_FABRICANT[] = {'H', 'a', 'r', 'm', 'o', 'n', 'i', 'e'};
static const uint8_t BP_VIDE[8] = {0};
static const uint8_t BP_REF_CLAVIER[] = {0x01, 0x01};    // rapport 1, entree
static const uint8_t BP_REF_MEDIA[] = {0x02, 0x01};      // rapport 2, entree
static const uint8_t BP_REF_VOYANTS[] = {0x01, 0x02};    // rapport 1, sortie

static const BpValeur bvInfo = {BP_HID_INFO, sizeof(BP_HID_INFO)};
static const BpValeur bvCarte = {bpDescripteur, sizeof(bpDescripteur)};
static const BpValeur bvProtocole = {BP_PROTOCOLE, sizeof(BP_PROTOCOLE)};
static const BpValeur bvClavier = {BP_VIDE, 8};
static const BpValeur bvMedia = {BP_VIDE, 2};
static const BpValeur bvVoyants = {BP_VIDE, 1};
static const BpValeur bvBatterie = {BP_BATTERIE, sizeof(BP_BATTERIE)};
static const BpValeur bvPnp = {BP_PNP, sizeof(BP_PNP)};
static const BpValeur bvFabricant = {BP_FABRICANT, sizeof(BP_FABRICANT)};
static const BpValeur bvRefClavier = {BP_REF_CLAVIER, 2};
static const BpValeur bvRefMedia = {BP_REF_MEDIA, 2};
static const BpValeur bvRefVoyants = {BP_REF_VOYANTS, 2};

/// Lecture d'une valeur fixe ; ecritures acceptees et ignorees (voyants, point de controle).
static int bpAcces(uint16_t, uint16_t, struct ble_gatt_access_ctxt *ctxt, void *arg) {
  if (ctxt->op == BLE_GATT_ACCESS_OP_READ_CHR || ctxt->op == BLE_GATT_ACCESS_OP_READ_DSC) {
    const BpValeur *v = static_cast<const BpValeur *>(arg);
    if (!v) return 0;
    return os_mbuf_append(ctxt->om, v->p, v->n) == 0 ? 0 : BLE_ATT_ERR_INSUFFICIENT_RES;
  }
  return 0;
}

static ble_uuid16_t bpU(uint16_t v) {
  ble_uuid16_t u;
  u.u.type = BLE_UUID_TYPE_16;
  u.value = v;
  return u;
}

// UUID (memoire statique : NimBLE garde les pointeurs)
static ble_uuid16_t uHid, uInfo, uCarte, uCtrl, uProto, uRapport, uRef, uBatt, uNiveau, uDev, uPnp, uFab;
static ble_gatt_dsc_def dRefClavier[2], dRefMedia[2], dRefVoyants[2];
static ble_gatt_chr_def cHid[8], cBatt[2], cDev[3];
static ble_gatt_svc_def bpServices[4];

static void bpDsc(ble_gatt_dsc_def *d, const BpValeur *v) {
  memset(d, 0, 2 * sizeof(ble_gatt_dsc_def));         // le 2e element termine la liste
  d[0].uuid = &uRef.u;
  d[0].att_flags = BLE_ATT_F_READ;
  d[0].access_cb = bpAcces;
  d[0].arg = const_cast<BpValeur *>(v);
}

static void bpChr(ble_gatt_chr_def *c, const ble_uuid16_t *u, ble_gatt_chr_flags f, const BpValeur *v,
                  uint16_t *h = nullptr, ble_gatt_dsc_def *d = nullptr) {
  memset(c, 0, sizeof(ble_gatt_chr_def));
  c->uuid = &u->u;
  c->access_cb = bpAcces;
  c->arg = const_cast<BpValeur *>(v);
  c->flags = f;
  c->val_handle = h;
  c->descriptors = d;
}

static void bpConstruireGatt() {
  uHid = bpU(0x1812); uInfo = bpU(0x2A4A); uCarte = bpU(0x2A4B); uCtrl = bpU(0x2A4C);
  uProto = bpU(0x2A4E); uRapport = bpU(0x2A4D); uRef = bpU(0x2908);
  uBatt = bpU(0x180F); uNiveau = bpU(0x2A19); uDev = bpU(0x180A); uPnp = bpU(0x2A50); uFab = bpU(0x2A29);
  bpDsc(dRefClavier, &bvRefClavier);
  bpDsc(dRefMedia, &bvRefMedia);
  bpDsc(dRefVoyants, &bvRefVoyants);

  memset(cHid, 0, sizeof(cHid));
  bpChr(&cHid[0], &uInfo, BLE_GATT_CHR_F_READ, &bvInfo);
  // carte lue chiffree : la premiere lecture declenche l'appairage (liaison gardee)
  bpChr(&cHid[1], &uCarte, BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_READ_ENC, &bvCarte);
  bpChr(&cHid[2], &uCtrl, BLE_GATT_CHR_F_WRITE_NO_RSP, nullptr);
  bpChr(&cHid[3], &uProto, BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_WRITE_NO_RSP, &bvProtocole);
  bpChr(&cHid[4], &uRapport, BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_READ_ENC | BLE_GATT_CHR_F_NOTIFY,
        &bvClavier, &bpHClavier, dRefClavier);
  bpChr(&cHid[5], &uRapport, BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_READ_ENC | BLE_GATT_CHR_F_NOTIFY,
        &bvMedia, &bpHMedia, dRefMedia);
  bpChr(&cHid[6], &uRapport,
        BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_READ_ENC | BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_NO_RSP |
            BLE_GATT_CHR_F_WRITE_ENC,
        &bvVoyants, nullptr, dRefVoyants);
  // cHid[7] : zero, fin de liste

  memset(cBatt, 0, sizeof(cBatt));
  bpChr(&cBatt[0], &uNiveau, BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY, &bvBatterie, &bpHBatterie);
  memset(cDev, 0, sizeof(cDev));
  bpChr(&cDev[0], &uPnp, BLE_GATT_CHR_F_READ, &bvPnp);
  bpChr(&cDev[1], &uFab, BLE_GATT_CHR_F_READ, &bvFabricant);

  memset(bpServices, 0, sizeof(bpServices));
  bpServices[0].type = BLE_GATT_SVC_TYPE_PRIMARY; bpServices[0].uuid = &uHid.u; bpServices[0].characteristics = cHid;
  bpServices[1].type = BLE_GATT_SVC_TYPE_PRIMARY; bpServices[1].uuid = &uBatt.u; bpServices[1].characteristics = cBatt;
  bpServices[2].type = BLE_GATT_SVC_TYPE_PRIMARY; bpServices[2].uuid = &uDev.u; bpServices[2].characteristics = cDev;
  // bpServices[3] : zero, fin de liste
}

// ---------------------------------------------------------------------------
// GAP : annonces, connexion, appairage
// ---------------------------------------------------------------------------
static int bpGap(struct ble_gap_event *ev, void *) {
  switch (ev->type) {
    case BLE_GAP_EVENT_CONNECT:
      if (ev->connect.status == 0) {
        bpConn = ev->connect.conn_handle;
        bpConnecte = true;
        bpNoter("PC connecte");
      } else {
        bpNoter("connexion echouee (%d)", ev->connect.status);
        bpAnnoncer();
      }
      return 0;
    case BLE_GAP_EVENT_DISCONNECT:
      bpConnecte = false;
      bpConn = BLE_HS_CONN_HANDLE_NONE;
      bpNoter("PC deconnecte (raison 0x%03x)", ev->disconnect.reason);
      bpAnnoncer();
      return 0;
    case BLE_GAP_EVENT_ADV_COMPLETE:
      bpAnnoncer();
      return 0;
    case BLE_GAP_EVENT_ENC_CHANGE:
      bpNoter(ev->enc_change.status == 0 ? "liaison chiffree (PC appaire)" : "chiffrement refuse (%d)",
              ev->enc_change.status);
      return 0;
    case BLE_GAP_EVENT_REPEAT_PAIRING: {
      // le PC a oublie la liaison mais pas nous : on efface l'ancienne et on recommence
      struct ble_gap_conn_desc desc;
      if (ble_gap_conn_find(ev->repeat_pairing.conn_handle, &desc) == 0) ble_store_util_delete_peer(&desc.peer_id_addr);
      bpNoter("nouvel appairage d'un PC deja connu");
      return BLE_GAP_REPEAT_PAIRING_RETRY;
    }
    default:
      return 0;
  }
}

/// Annonce le hub : visible de tous pendant la fenetre d'appairage, sinon seulement
/// joignable par les PC deja appaires (ils se reconnectent seuls a l'adresse connue).
static void bpAnnoncer() {
  if (!bpDemarre || bpConnecte) return;
  if (ble_gap_adv_active()) ble_gap_adv_stop();
  struct ble_hs_adv_fields f;
  memset(&f, 0, sizeof(f));
  f.flags = (bpVisible ? BLE_HS_ADV_F_DISC_GEN : 0) | BLE_HS_ADV_F_BREDR_UNSUP;
  f.appearance = 0x03C1;                       // clavier
  f.appearance_is_present = 1;
  f.uuids16 = &uHid;
  f.num_uuids16 = 1;
  f.uuids16_is_complete = 1;
  const char *nom = ble_svc_gap_device_name();
  f.name = reinterpret_cast<const uint8_t *>(nom);
  f.name_len = strlen(nom);
  f.name_is_complete = 1;
  int rc = ble_gap_adv_set_fields(&f);
  if (rc != 0) { bpNoter("annonce : champs refuses (%d)", rc); return; }
  struct ble_gap_adv_params p;
  memset(&p, 0, sizeof(p));
  p.conn_mode = BLE_GAP_CONN_MODE_UND;
  p.disc_mode = bpVisible ? BLE_GAP_DISC_MODE_GEN : BLE_GAP_DISC_MODE_NON;
  p.itvl_min = 160;                            // 100 a 200 ms : peu de temps d'antenne pris au Wi-Fi
  p.itvl_max = 320;
  rc = ble_gap_adv_start(bpAdrType, nullptr, BLE_HS_FOREVER, &p, bpGap, nullptr);
  if (rc != 0) bpNoter("annonce refusee (%d)", rc);
}

static void bpSync() {
  int rc = ble_hs_util_ensure_addr(0);
  if (rc == 0) rc = ble_hs_id_infer_auto(0, &bpAdrType);
  if (rc != 0) { bpNoter("adresse Bluetooth indisponible (%d)", rc); return; }
  bpDemarre = true;
  bpNoter("pret : %s", bpVisible ? "visible pour l'appairage" : "en attente d'un PC appaire");
  bpAnnoncer();
}

static void bpReset(int raison) { bpNoter("pile Bluetooth reinitialisee (%d)", raison); }

static void bpTache(void *) {
  nimble_port_run();               // ne revient qu'a l'arret de la pile
  nimble_port_freertos_deinit();
}

// ---------------------------------------------------------------------------
// Touches
// ---------------------------------------------------------------------------
static void bpEnvoyer(uint8_t rapport, uint16_t code) {
  if (!bpConnecte) return;
  uint8_t clavier[8] = {0, 0, static_cast<uint8_t>(code), 0, 0, 0, 0, 0};
  uint8_t media[2] = {static_cast<uint8_t>(code & 0xFF), static_cast<uint8_t>(code >> 8)};
  struct os_mbuf *om = rapport == 1 ? ble_hs_mbuf_from_flat(clavier, sizeof(clavier))
                                    : ble_hs_mbuf_from_flat(media, sizeof(media));
  if (!om) return;
  ble_gatts_notify_custom(bpConn, rapport == 1 ? bpHClavier : bpHMedia, om);   // libere om
}

static void bpRelacher(void *) {
  const uint8_t r = bpRapportRelache;
  bpRapportRelache = 0;
  if (r) bpEnvoyer(r, 0);
}

static void bpMasquer(void *) {
  bpVisible = false;
  bpNoter("fenetre d'appairage fermee");
  bpAnnoncer();
}

/// Demarre la pile (une fois, quelques secondes apres le Wi-Fi). Faux si elle n'a pas pu.
static bool harmonie_bt_demarrer() {
  esp_err_t e = nimble_port_init();
  if (e != ESP_OK) { bpNoter("demarrage impossible : %s", esp_err_to_name(e)); return false; }
  ble_hs_cfg.sync_cb = bpSync;
  ble_hs_cfg.reset_cb = bpReset;
  ble_hs_cfg.store_status_cb = ble_store_util_status_rr;
  ble_hs_cfg.sm_io_cap = BLE_HS_IO_NO_INPUT_OUTPUT;   // « juste ca marche » : pas de code a saisir
  ble_hs_cfg.sm_bonding = 1;
  ble_hs_cfg.sm_mitm = 0;
  ble_hs_cfg.sm_sc = 1;
  ble_hs_cfg.sm_our_key_dist = BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
  ble_hs_cfg.sm_their_key_dist = BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
  ble_svc_gap_init();
  ble_svc_gatt_init();
  bpConstruireGatt();
  int rc = ble_gatts_count_cfg(bpServices);
  if (rc == 0) rc = ble_gatts_add_svcs(bpServices);
  if (rc != 0) { bpNoter("services HID refuses (%d)", rc); return false; }
  ble_svc_gap_device_name_set("Harmonie");
  ble_svc_gap_device_appearance_set(0x03C1);
  ble_store_config_init();         // liaisons gardees en NVS (reconnexion apres redemarrage)

  esp_timer_create_args_t a = {};
  a.callback = bpRelacher;
  a.name = "bt_relache";
  esp_timer_create(&a, &bpTimerRelache);
  a.callback = bpMasquer;
  a.name = "bt_visible";
  esp_timer_create(&a, &bpTimerVisible);

  nimble_port_freertos_init(bpTache);
  return true;
}

/// Rend le hub visible pour un nouvel appairage pendant `secondes`.
static void harmonie_bt_appairer(uint32_t secondes) {
  if (!bpTimerVisible) return;
  bpVisible = true;
  esp_timer_stop(bpTimerVisible);
  esp_timer_start_once(bpTimerVisible, static_cast<uint64_t>(secondes) * 1000000ULL);
  bpNoter("visible %u s : appairer « Harmonie » depuis le PC", static_cast<unsigned>(secondes));
  if (bpConnecte) {
    // une seule connexion a la fois : on libere la place pour le nouveau PC
    ble_gap_terminate(bpConn, BLE_ERR_REM_USER_CONN_TERM);
  } else {
    bpAnnoncer();
  }
}

/// Oublie tous les PC appaires.
static void harmonie_bt_oublier() {
  if (!bpDemarre) return;
  if (bpConnecte) ble_gap_terminate(bpConn, BLE_ERR_REM_USER_CONN_TERM);
  ble_store_clear();
  bpNoter("PC appaires oublies");
}

/// Appuie sur une touche pendant `ms` millisecondes. Faux si la touche est inconnue ou
/// qu'aucun PC n'est connecte.
static bool harmonie_bt_touche(const char *nom, uint32_t ms) {
  for (const auto &t : BP_TOUCHES) {
    if (strcmp(t.nom, nom) != 0) continue;
    if (!bpConnecte) return false;
    if (bpRapportRelache) { esp_timer_stop(bpTimerRelache); bpRelacher(nullptr); }
    bpEnvoyer(t.rapport, t.code);
    bpRapportRelache = t.rapport;
    esp_timer_start_once(bpTimerRelache, static_cast<uint64_t>(ms < 20 ? 20 : ms) * 1000ULL);
    return true;
  }
  bpNoter("touche inconnue : %s", nom);
  return false;
}

static bool harmonie_bt_connecte() { return bpConnecte; }

#endif  // HARMONIE_CORE_CONTEXT && HARMONIE_BT_PC
