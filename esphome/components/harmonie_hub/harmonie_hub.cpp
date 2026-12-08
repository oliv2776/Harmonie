#include "esphome/core/defines.h"   // HARMONIE_* (account_id, remote_id, email du YAML)
#include "harmonie_hub.h"
#include "esphome/core/log.h"
#include "esphome/core/hal.h"
#ifdef USE_API_HOMEASSISTANT_SERVICES
#include "esphome/components/api/api_server.h"
#endif
#ifdef USE_TIME_TIMEZONE
#include "esphome/components/time/posix_tz.h"
#endif

#ifdef USE_ARDUINO
#include <Arduino.h>
#include <SPI.h>
#include "RF24.h"
#include <Preferences.h>
#include <freertos/FreeRTOS.h>
#include <freertos/queue.h>
#include <freertos/task.h>
#include <string.h>

static const char *const TAG = "harmonie_hub";

// ---------------------------------------------------------------------------
// Couche de compatibilite : le code radio vient du firmware de test
// (Tools/ESP32Controller). On lui fournit ici ce qu'il attendait de main.cpp.
// ---------------------------------------------------------------------------
#ifndef HARMONIE_CE_PIN
#define HARMONIE_CE_PIN 4
#endif
#ifndef HARMONIE_CSN_PIN
#define HARMONIE_CSN_PIN 5
#endif

namespace {
// Le "journal serie" du firmware d'origine devient du log ESPHome (niveau DEBUG).
class LogPrint : public Print {
 public:
  using Print::write;  // garde write(const uint8_t*, size_t), masquée par la surcharge ci-dessous
  size_t write(uint8_t c) override {
    if (c == '\n') {
      buf_[n_] = 0;
      // Erreurs et requetes de la telecommande visibles au niveau INFO (diagnostic sans
      // passer tout le journal en DEBUG, qui ralentit la boucle). Requetes tronquees.
      if (strstr(buf_, "HOT_ERREUR")) {
        ESP_LOGW(TAG, "%.300s", buf_);
      } else if (strncmp(buf_, "{\"event\":\"HUB_CMD\"", 18) == 0 ||
                 strncmp(buf_, "{\"event\":\"HOT_FENETRE_RECUE\"", 28) == 0 ||
                 strncmp(buf_, "{\"event\":\"HUB_RES\"", 18) == 0 ||
                 strncmp(buf_, "{\"event\":\"HUB_HEURE\"", 20) == 0 ||
                 strncmp(buf_, "{\"event\":\"HUB_BRUT", 18) == 0 ||
                 strncmp(buf_, "{\"event\":\"HUB_PROVISION\"", 24) == 0 ||
                 // liaison radio (rares) : appairage, canal trouve, reprise au demarrage
                 strncmp(buf_, "{\"event\":\"HUBPAIR_DEMANDE\"", 26) == 0 ||
                 strncmp(buf_, "{\"event\":\"HUBPAIR_FENETRE\"", 26) == 0 ||
                 strncmp(buf_, "{\"event\":\"HUBPAIR_APPAIRE\"", 26) == 0 ||
                 strncmp(buf_, "{\"event\":\"HUBPAIR_CANAL_FIXE\"", 29) == 0 ||
                 strncmp(buf_, "{\"event\":\"HUBLINK_", 18) == 0) {
        ESP_LOGI(TAG, "%.200s", buf_);
      } else {
        ESP_LOGD(TAG, "%s", buf_);
      }
      n_ = 0;
    } else if (c != '\r' && n_ < sizeof(buf_) - 1) {
      buf_[n_++] = c;
    }
    return 1;
  }
 private:
  char buf_[400];
  size_t n_{0};
};
LogPrint harmony_log;
}  // namespace
#undef Serial
#define Serial harmony_log

RF24 radio(HARMONIE_CE_PIN, HARMONIE_CSN_PIN);
static constexpr uint8_t HUB_CHANNELS[12] = {5, 8, 14, 17, 32, 35, 41, 44, 62, 65, 71, 74};
static constexpr uint64_t PAIR_ADDRESS = 0xBB0ADCA575ULL;
static uint8_t rfChannel = 0;
static bool rfListening = false;

static void emitError(const char *m) { ESP_LOGE(TAG, "%s", m); }
static void stopRf();

// Mailbox vers le thread principal.
static QueueHandle_t g_ir_queue = nullptr;
static volatile uint32_t g_last_rx = 0;
// Bouton « Mode appairage » : fenetre d'appairage de FENETRE_APPAIRAGE_MS, sans effacer la
// liaison memorisee (reprise a la fermeture si la telecommande ne s'est pas appairee).
static volatile bool g_pair_req = false;
static bool g_pair_ouverte = false;
static uint32_t g_pair_fin = 0;
static constexpr uint32_t FENETRE_APPAIRAGE_MS = 60000;
static constexpr uint32_t PROLONGATION_APPAIRAGE_MS = 15000;   // appairage commence a l'echeance

static void harmony_on_ir(const uint16_t *d, uint16_t n, uint16_t khz, uint8_t repeats);
// Commandes de touche de la telecommande (tache radio) -> file -> capteur « Commande reçue ».
struct CmdMsg { char t[200]; };
static QueueHandle_t g_cmd_queue = nullptr;
static void harmony_cmd_poster(const char *t) {
  if (!g_cmd_queue) return;
  CmdMsg m;
  snprintf(m.t, sizeof(m.t), "%s", t);
  xQueueSend(g_cmd_queue, &m, 0);   // file pleine : on jette, jamais de blocage radio
}
static void harmony_on_cmd(const uint8_t *json, size_t n) {
  // Favori de la page Favoris : harmony.engine?changeChannel {channel:"<n>"} ; forme courte
  // (le JSON complet, avec timestamp et ule, peut dépasser le tampon de 200 caractères)
  static const char CLE_CH[] = "engine?changeChannel";
  if (memmem(json, n, CLE_CH, sizeof(CLE_CH) - 1)) {
    static const char CLE_NUM[] = "\"channel\":";
    const char *p = static_cast<const char *>(memmem(json, n, CLE_NUM, sizeof(CLE_NUM) - 1));
    char num[12] = "";
    if (p) {
      p += sizeof(CLE_NUM) - 1;
      const char *fin = reinterpret_cast<const char *>(json) + n;
      if (p < fin && *p == '"') ++p;
      size_t k = 0;
      while (p + k < fin && k < sizeof(num) - 1 && p[k] >= '0' && p[k] <= '9') { num[k] = p[k]; ++k; }
      num[k] = '\0';
    }
    char t[96];
    snprintf(t, sizeof(t), "{\"cmd\":\"harmony.engine?changeChannel\",\"data\":{\"channel\":\"%s\"}}", num);
    harmony_cmd_poster(t);
    return;
  }
  static const char CLE[] = "control.button";
  if (!memmem(json, n, CLE, sizeof(CLE) - 1)) return;
  char t[200];
  const size_t k = n < sizeof(t) - 1 ? n : sizeof(t) - 1;
  memcpy(t, json, k);
  t[k] = '\0';
  harmony_cmd_poster(t);
}
static void harmony_on_brut(const uint8_t *d, size_t n) {
  // press (0) et fire (3) servent a Home Assistant. Le relache d'une touche d'ecran
  // (champ indexInMenu, bit 0x02 de l'octet 1) suit l'appui de quelques ms : publie aussi, il
  // remplacait l'appui avant que l'API ne l'envoie. Celui d'une touche physique arrive apres
  // la duree de l'appui : il est publie, Home Assistant en deduit l'appui long.
  if (n == 0 || d[0] == 1) return;
  if (d[0] == 2 && (n < 2 || (d[1] & 0x02))) return;
  char t[64] = "brut:";
  size_t k = 5;
  for (size_t i = 0; i < n && k + 2 < sizeof(t); ++i) k += snprintf(t + k, sizeof(t) - k, "%02X", d[i]);
  harmony_cmd_poster(t);
}

// Reglages modifies sur la telecommande (put Settings, tache radio) -> evenement Home
// Assistant « esphome.harmonie_reglages » envoye par loop(). Le dernier envoi l'emporte.
// Copie allouee a la reception et liberee apres l'envoi : ni tampon fixe de 12 Ko, ni seconde
// copie dans une std::string (24 Ko de tas gagnes en dehors des changements de reglages).
static constexpr size_t REGLAGES_MAX = 12288;
static char *g_reglages = nullptr;   // en attente d'envoi (nullptr : rien)
static portMUX_TYPE g_reglages_mux = portMUX_INITIALIZER_UNLOCKED;
static void harmony_on_put(const char *nom, const uint8_t *json, size_t n) {
  if (strcmp(nom, "Settings") != 0) return;
  if (n >= REGLAGES_MAX) {
    ESP_LOGW(TAG, "Reglages de la telecommande trop longs (%u octets) : non transmis", static_cast<unsigned>(n));
    return;
  }
  char *copie = static_cast<char *>(malloc(n + 1));
  if (copie == nullptr) {
    ESP_LOGW(TAG, "Reglages de la telecommande : memoire insuffisante (%u octets)", static_cast<unsigned>(n));
    return;
  }
  memcpy(copie, json, n);
  copie[n] = '\0';
  portENTER_CRITICAL(&g_reglages_mux);
  char *ancienne = g_reglages;
  g_reglages = copie;
  portEXIT_CRITICAL(&g_reglages_mux);
  free(ancienne);   // pas encore envoyee : remplacee par la plus recente
}

// Fuseau d'ESPHome (composant time, fourni par Home Assistant) remis en texte POSIX pour
// la telecommande (/etc/TZ). ESPHome ne garde que la forme analysee : on la reconstruit, avec
// des noms neutres (STD/DST) pour rester sans caractere risque dans l'echo de la telecommande.
#ifdef USE_TIME_TIMEZONE
static size_t tz_offset(char *o, size_t n, int32_t s) {
  const char *signe = s < 0 ? "-" : "";
  if (s < 0) s = -s;
  const int h = s / 3600, m = (s / 60) % 60, sec = s % 60;
  if (sec) return snprintf(o, n, "%s%d:%02d:%02d", signe, h, m, sec);
  if (m) return snprintf(o, n, "%s%d:%02d", signe, h, m);
  return snprintf(o, n, "%s%d", signe, h);
}
static size_t tz_regle(char *o, size_t n, const esphome::time::DSTRule &r) {
  size_t k = 0;
  using T = esphome::time::DSTRuleType;
  if (r.type == T::MONTH_WEEK_DAY) k = snprintf(o, n, ",M%u.%u.%u", r.month, r.week, r.day_of_week);
  else if (r.type == T::JULIAN_NO_LEAP) k = snprintf(o, n, ",J%u", r.day);
  else k = snprintf(o, n, ",%u", r.day);
  if (k < n && r.time_seconds != 7200) {
    o[k++] = '/';
    if (k < n) k += tz_offset(o + k, n - k, r.time_seconds);
  }
  return k;
}
static bool harmony_tz_posix(char *out, size_t n) {
  const auto &tz = esphome::time::get_global_tz();
  if (tz.std_offset_seconds == 0 && !tz.has_dst()) return false;   // pas encore recu (ou UTC)
  size_t k = snprintf(out, n, "STD");
  k += tz_offset(out + k, n - k, tz.std_offset_seconds);
  if (tz.has_dst() && k < n) {
    k += snprintf(out + k, n - k, "DST");
    if (k < n) k += tz_offset(out + k, n - k, tz.dst_offset_seconds);
    if (k < n) k += tz_regle(out + k, n - k, tz.dst_start);
    if (k < n) k += tz_regle(out + k, n - k, tz.dst_end);
  }
  return k < n;
}
#else
static bool harmony_tz_posix(char *out, size_t n) { (void) out; (void) n; return false; }
#endif

#define HARMONIE_CORE_CONTEXT
#include "unifying_core.h"
#include "hot_core.h"
#include "bt_ble.h"
#include "bt_classique.h"

// --- Trackpad de la telecommande ---------------------------------------------------------
// Ecrit par la tache principale (action bt_trackpad), lu par la tache radio.
static char g_bt_ids[64] = "";
static portMUX_TYPE g_bt_ids_mux = portMUX_INITIALIZER_UNLOCKED;

static void harmony_on_bthid(const uint8_t *d, size_t n, const uint8_t *json, size_t nj) {
#ifdef HARMONIE_BT
  if (n == 0) btTrackpadSansDonnees(json, nj);
  else btTrackpad(d, n);
#else
  (void) d; (void) n; (void) json; (void) nj;
#endif
}

/// {"btAddresses":{"<Id->":"<adresse>",...}} : la telecommande tient ces appareils pour
/// appaires (btpairtutorial.lua, updateBtDeviceList) et montre alors l'ecran trackpad dans leurs
/// activites. L adresse n est pas lue par la telecommande (adresse locale fictive).
static size_t harmony_bt_adresses(char *out, size_t n) {
#ifdef HARMONIE_BT
  char ids[sizeof(g_bt_ids)];
  portENTER_CRITICAL(&g_bt_ids_mux);
  memcpy(ids, g_bt_ids, sizeof(ids));
  portEXIT_CRITICAL(&g_bt_ids_mux);
  if (!ids[0] || n < 32) return 0;
  size_t k = snprintf(out, n, "{\"btAddresses\":{");
  int i = 0;
  for (char *p = strtok(ids, ","); p && k + 40 < n; p = strtok(nullptr, ","), ++i)
    k += snprintf(out + k, n - k, "%s\"%s\":\"02:00:00:00:00:%02x\"", i ? "," : "", p, i + 1);
  if (i == 0 || k + 3 >= n) return 0;
  k += snprintf(out + k, n - k, "}}");
  return k;
#else
  (void) out; (void) n;
  return 0;
#endif
}

static void harmony_on_diag(const char *quoi, const uint8_t *d, size_t n) {
#ifdef HARMONIE_BT
  if (btJournalNoter == nullptr) return;
  // les ressources demandees pendant une synchro : trop nombreuses, sans interet ici
  if (n > 20 && memmem(d, n < 120 ? n : 120, "proxy.resource", 14)) return;
  // les rapports du trackpad ont leur propre journal (tpJournal)
  if (n > 20 && memmem(d, n < 60 ? n : 60, "bthid.report", 12)) return;
  char t[72];
  size_t k = 0;
  const bool texte = strcmp(quoi, "requete") == 0;
  for (size_t i = 0; i < n && k + 3 < sizeof(t); ++i) {
    if (texte) t[k++] = d[i] >= 32 && d[i] < 127 ? static_cast<char>(d[i]) : '.';
    else k += snprintf(t + k, sizeof(t) - k, "%02x", d[i]);
  }
  t[k] = '\0';
  btJournalNoter("%s (%u o) : %s", quoi, static_cast<unsigned>(n), t);
#else
  (void) quoi; (void) d; (void) n;
#endif
}

static void bt_ids_charger() {
  Preferences pr;
  pr.begin("harmonie", true);
  char ids[sizeof(g_bt_ids)] = "";
  pr.getString("bt_trackpad", ids, sizeof(ids));
  pr.end();
  portENTER_CRITICAL(&g_bt_ids_mux);
  memcpy(g_bt_ids, ids, sizeof(g_bt_ids));
  g_bt_ids[sizeof(g_bt_ids) - 1] = '\0';
  portEXIT_CRITICAL(&g_bt_ids_mux);
}

static void stopRf() {
  hubPairMode = false;
  if (rfListening) radio.stopListening();
  rfListening = false;
}

static void harmony_on_ir(const uint16_t *d, uint16_t n, uint16_t khz, uint8_t repeats) {
  esphome::harmonie_hub::HarmonieHub::IrMsg m;
  m.khz = khz;
  m.n = n > 320 ? 320 : n;
  m.repeats = repeats;
  memcpy(m.d, d, m.n * sizeof(uint16_t));
  xQueueSend(g_ir_queue, &m, 0);  // file pleine : on jette, jamais de blocage radio
}

// Oublie tout echange HOT en cours (reponse longue, objet entrant, file d'ACK) : apres un
// (re)appairage, la telecommande repart de zero et n'accuserait jamais l'ancienne sortie.
static void reinitialiser_session() {
  RES_VERROU();
  hotOut.reset();
  RES_DEVERROU();
  hotEnCours = false;
  hotLong = 0;
  aqVider();
}

// Boucle radio : tache dediee pour ne pas dependre de la charge de Wi-Fi/API.
static void radio_task(void *) {
  hotReprendreLiaison();
  for (;;) {
    if (g_pair_req) {
      g_pair_req = false;
      reinitialiser_session();
      startHubPair(nullptr);
      g_pair_ouverte = true;
      g_pair_fin = millis() + FENETRE_APPAIRAGE_MS;
      Serial.println(F("{\"event\":\"HUBPAIR_FENETRE\",\"info\":\"appairage ouvert 60 s : lancer l'appairage sur la telecommande\"}"));
    }
    if (g_pair_ouverte) {
      const int32_t reste = static_cast<int32_t>(g_pair_fin - millis());
      if (hpPhase >= 4) {
        // hpAppaire() a memorise la nouvelle liaison
        g_pair_ouverte = false;
        reinitialiser_session();
        Serial.println(F("{\"event\":\"HUBPAIR_FENETRE\",\"info\":\"telecommande appairee\"}"));
      } else if (reste <= 0 && (hpPhase <= 1 || reste <= -static_cast<int32_t>(PROLONGATION_APPAIRAGE_MS))) {
        g_pair_ouverte = false;
        reinitialiser_session();
        hotReprendreLiaison();
        Serial.println(F("{\"event\":\"HUBPAIR_FENETRE\",\"info\":\"fenetre fermee sans appairage : liaison precedente reprise\"}"));
      }
    }
    if (rfListening) {
      uint8_t pipe = 0;
      if (radio.available(&pipe)) {
        const uint8_t length = radio.getDynamicPayloadSize();
        if (length == 0 || length > 32) {
          radio.flush_rx();
        } else {
          uint8_t payload[32] = {};
          radio.read(payload, length);
          g_last_rx = millis();
          hpRecevoir(pipe, payload, length);
          if (hpPhase >= 4) hotRecevoir(pipe, payload, length);
          aqRemplir();
        }
      }
    }
    hopHubPair();
    vTaskDelay(1);
  }
}

namespace esphome {
namespace harmonie_hub {

// Etat expose : 0 = recherche, 1 = appairage, 2 = lie
static int hub_state() {
  if (hubPairMode && hpPhase < 4) return 1;
  return hpPhase >= 4 ? 2 : 0;
}

void HarmonieHub::setup() {
  hotVersionInit();
  bt_ids_charger();
#ifdef HARMONIE_TAMPONS_TAS
  // avant la tache radio et le Wi-Fi : le tas est encore peu fragmente
  if (!hotAllouer()) ESP_LOGE(TAG, "memoire insuffisante pour les tampons radio");
#else
  hotAllouer();
#endif
  RES_VERROU(); RES_DEVERROU();   // cree le semaphore des ressources avant tout acces concurrent
  g_ir_queue = xQueueCreate(4, sizeof(IrMsg));
  g_cmd_queue = xQueueCreate(6, sizeof(CmdMsg));
  // 8 Ko de pile : zlib (decompresseur statique) + JSON
  xTaskCreatePinnedToCore(radio_task, "harmony_rf", 8192, nullptr, 5, nullptr, 1);
}

void HarmonieHub::dump_config() {
#ifndef HARMONIE_VERSION
#define HARMONIE_VERSION "inconnue"
#endif
  ESP_LOGCONFIG(TAG, "Hub Harmonie v%s (nRF24L01+ Unifying/HOT)", HARMONIE_VERSION);
  ESP_LOGCONFIG(TAG, "  CE: GPIO%u  CSN: GPIO%u", ce_pin_, csn_pin_);
  ESP_LOGCONFIG(TAG, "  Emetteur IR: %s", tx_ ? (forward_ir_ ? "oui" : "present, retransmission coupee") : "non");
}

// Une ressource ne peut pas etre remplacee pendant que la sortie HOT la lit (resDebut refuse) ;
// la telecommande interroge le hub toutes les ~5 s pendant une activite : sans attente, une
// ressource etait refusee au hasard pendant une synchro HA, en silence, et la synchro de la
// telecommande restait ensuite bloquee a 48 % (ressource absente).
static bool attendre_sortie_libre(uint32_t ms) {
  const uint32_t t0 = millis();
  while (hotOut.actif()) {
    if (millis() - t0 > ms) return false;
    delay(20);
  }
  return true;
}

bool HarmonieHub::ressource_debut(const std::string &nom, const std::string &etag, const std::string &hetag,
                                 int max_age, int def_len, int raw_len, int64_t adler) {
  attendre_sortie_libre(5000);
  RES_VERROU();
  const bool ok = def_len > 0 && raw_len > 0 && resDebut(nom.c_str(), etag.c_str(), hetag.c_str(), max_age, def_len,
                                                         raw_len, static_cast<uint32_t>(adler));
  RES_DEVERROU();
  if (!ok) ESP_LOGW("harmonie_hub", "ressource %s : debut refuse (emission en cours, table pleine ou memoire)", nom.c_str());
  return ok;
}

bool HarmonieHub::ressource_morceau(const std::string &nom, int offset, const std::string &base64) {
  uint8_t buf[768];
  const int n = resBase64(base64.c_str(), buf, sizeof(buf));
  RES_VERROU();
  const bool ok = n > 0 && offset >= 0 && resMorceau(nom.c_str(), offset, buf, n);
  RES_DEVERROU();
  if (!ok) ESP_LOGW("harmonie_hub", "ressource %s : morceau @%d refuse", nom.c_str(), offset);
  return ok;
}

bool HarmonieHub::ressource_fin(const std::string &nom) {
  RES_VERROU();
  const bool ok = resFin(nom.c_str());
  if (ok) ++hotVersionConfig;   // connect.statedigest annonce une nouvelle version : la telecommande se synchronise
  const ResEntry *e = resTrouver(nom.c_str());
  const bool flash = e && e->enFlash;
  RES_DEVERROU();
  ESP_LOGI("harmonie_hub", "ressource %s : %s (%s)", nom.c_str(), ok ? "prete" : "INCOMPLETE", flash ? "flash" : "RAM");
  return ok;
}

void HarmonieHub::ressources_effacer() {
  attendre_sortie_libre(5000);
  RES_VERROU();
  const bool ok = !hotOut.actif();
  if (ok) resToutEffacer();
  RES_DEVERROU();
  if (!ok) ESP_LOGW("harmonie_hub", "ressources : effacement refuse (emission en cours)");
}

void HarmonieHub::bt_touche(const std::string &touche, int duree_ms) {
#ifdef HARMONIE_BT
  if (!harmonie_bt_touche(touche.c_str(), duree_ms > 0 ? duree_ms : 60))
    ESP_LOGW(TAG, "Bluetooth : touche %s non envoyee (aucun appareil connecte ou touche inconnue)", touche.c_str());
#else
  ESP_LOGW(TAG, "Bluetooth desactive (bluetooth: ble ou classique dans le YAML)");
#endif
}

void HarmonieHub::bt_appairer(int secondes) {
#ifdef HARMONIE_BT
  harmonie_bt_appairer(secondes > 0 ? secondes : 120);
#else
  ESP_LOGW(TAG, "Bluetooth desactive (bluetooth: ble ou classique dans le YAML)");
#endif
}

void HarmonieHub::bt_oublier() {
#ifdef HARMONIE_BT
  harmonie_bt_oublier();
#else
  ESP_LOGW(TAG, "Bluetooth desactive (bluetooth: ble ou classique dans le YAML)");
#endif
}

void HarmonieHub::bt_trackpad(const std::string &appareils) {
  char ids[sizeof(g_bt_ids)];
  size_t k = 0;
  for (char c : appareils) {                 // chiffres et virgules seulement
    if ((c >= '0' && c <= '9') || c == ',') {
      if (k + 1 >= sizeof(ids)) break;
      ids[k++] = c;
    }
  }
  ids[k] = '\0';
  bool change;
  portENTER_CRITICAL(&g_bt_ids_mux);
  change = strcmp(ids, g_bt_ids) != 0;
  if (change) memcpy(g_bt_ids, ids, k + 1);
  portEXIT_CRITICAL(&g_bt_ids_mux);
  if (!change) return;
  ::Preferences pr;            // celle d'Arduino (esphome::Preferences est une autre classe)
  pr.begin("harmonie", false);
  pr.putString("bt_trackpad", ids);
  pr.end();
  ESP_LOGI(TAG, "Trackpad : appareils Bluetooth annonces a la telecommande : %s", ids[0] ? ids : "aucun");
}

void HarmonieHub::request_repair() {
  ESP_LOGI(TAG, "Mode appairage demande (60 s, liaison actuelle conservee si rien ne s'appaire)");
  g_pair_req = true;
}

void HarmonieHub::send_ir_(const IrMsg &m) {
  if (!tx_) return;
  auto call = tx_->transmit();
  auto *data = call.get_data();
  data->set_carrier_frequency(m.khz * 1000u);
  for (uint8_t r = 0; r < (m.repeats ? m.repeats : 1); ++r)
    for (uint16_t i = 0; i < m.n; ++i) {
      if (i % 2 == 0) data->mark(m.d[i]); else data->space(m.d[i]);
    }
  call.perform();
}

void HarmonieHub::synchroniser_telecommande() {
  hotSyncDemander();
  ESP_LOGI(TAG, "synchro de la telecommande demandee (envoyee a son prochain echange radio)");
}

void HarmonieHub::emettre_ir(int khz, const std::vector<int32_t> &durees) {
  if (!tx_ || durees.empty() || durees.size() > 400 || khz < 20 || khz > 60) {
    ESP_LOGW(TAG, "IR refuse (%u durees, %d kHz)", static_cast<unsigned>(durees.size()), khz);
    return;
  }
  auto call = tx_->transmit();
  auto *data = call.get_data();
  data->set_carrier_frequency(static_cast<uint32_t>(khz) * 1000u);
  for (size_t i = 0; i < durees.size(); ++i) {
    const uint32_t us = durees[i] > 0 ? static_cast<uint32_t>(durees[i]) : 1u;
    if (i % 2 == 0) data->mark(us); else data->space(us);
  }
  call.perform();
  ESP_LOGI(TAG, "IR emis : %u durees a %d kHz", static_cast<unsigned>(durees.size()), khz);
}

void HarmonieHub::test_ir() {
  // trame NEC 0x00FF / 0x00 (neutre) : sert a voir la LED a la camera et le recepteur local
  IrMsg m{};
  m.khz = 38;
  m.repeats = 1;
  uint16_t n = 0;
  m.d[n++] = 9000; m.d[n++] = 4500;
  uint32_t v = 0x00FF00FF;
  for (int i = 0; i < 32; ++i) {
    m.d[n++] = 560;
    m.d[n++] = (v & 1) ? 1690 : 560;
    v >>= 1;
  }
  m.d[n++] = 560;
  m.n = n;
  send_ir_(m);
}

void HarmonieHub::set_activity_delay_ms(uint32_t ms) {
  hotActTransitionMs = ms > 10000 ? 10000 : ms;
  ESP_LOGI(TAG, "Ecran d'activite : %u ms", static_cast<unsigned>(hotActTransitionMs));
}

void HarmonieHub::loop() {
#ifdef HARMONIE_BT
  // Bluetooth demarre 8 s apres le boot : le Wi-Fi et l'API ont deja pris leur memoire, et
  // un echec ne bloque pas le reste du hub (il est seulement note dans le journal).
  if (!bt_lance_ && millis() > 8000) {
    bt_lance_ = true;
    harmonie_bt_demarrer();
  }
  if (bt_journal_) {
    char j[112];
    if (harmonie_bt_journal(bt_journal_vu_, j, sizeof(j))) bt_journal_->publish_state(j);
  }
  if (bt_connected_ && last_bt_connected_ != (int) harmonie_bt_connecte()) {
    last_bt_connected_ = harmonie_bt_connecte();
    bt_connected_->publish_state(last_bt_connected_);
  }
#endif
  // Activite demandee par la telecommande (tache radio) -> capteur « Activite en cours ».
  // Le compteur est relu apres la copie : si la tache radio l'a change entre-temps, on
  // recommencera au prochain passage.
  const uint32_t act = hotActCompteur;
  if (activity_ && act != act_vu_) {
    char id[sizeof(hotActId)];
    memcpy(id, hotActId, sizeof(id));
    id[sizeof(id) - 1] = '\0';
    const uint8_t statut = hotActStatut;
    if (act == hotActCompteur) {
      act_vu_ = act;
      const bool active = (statut == 1 || statut == 2) && strcmp(id, "-1") != 0;
      ESP_LOGI(TAG, "Activite : %s (statut %u)", active ? id : "aucune", statut);
      activity_->publish_state(active ? id : "aucune");
    }
  }
  if (g_reglages != nullptr) {
#ifdef USE_API_HOMEASSISTANT_SERVICES
    if (esphome::api::global_api_server && esphome::api::global_api_server->is_connected()) {
      portENTER_CRITICAL(&g_reglages_mux);
      char *copie = g_reglages;
      g_reglages = nullptr;
      portEXIT_CRITICAL(&g_reglages_mux);
      ESP_LOGI(TAG, "Reglages de la telecommande transmis a Home Assistant (%u octets)",
               static_cast<unsigned>(strlen(copie)));
      esphome::api::HomeassistantActionRequest req;
      req.service = esphome::ProgmemStringRef(esphome::StringRef("esphome.harmonie_reglages"));
      req.is_event = true;
      req.data.init(1);
      auto &kv = req.data.emplace_back();
      kv.key = esphome::ProgmemStringRef(esphome::StringRef("json"));
      kv.value = esphome::ProgmemStringRef(esphome::StringRef(copie, strlen(copie)));
      esphome::api::global_api_server->send_homeassistant_action(req);   // serialise ici
      free(copie);
    }
#else
    portENTER_CRITICAL(&g_reglages_mux);
    char *copie = g_reglages;
    g_reglages = nullptr;
    portEXIT_CRITICAL(&g_reglages_mux);
    free(copie);
#endif
  }
  CmdMsg c;
  while (g_cmd_queue && xQueueReceive(g_cmd_queue, &c, 0) == pdTRUE) {
    // numero en tete : deux appuis identiques donnent deux etats differents dans Home Assistant
    ++cmd_n_;
    char v[220];
    snprintf(v, sizeof(v), "%lu|%s", static_cast<unsigned long>(cmd_n_), c.t);
    ESP_LOGI(TAG, "Commande : %s", v);
    if (command_) command_->publish_state(v);
  }
  IrMsg m;
  while (g_ir_queue && xQueueReceive(g_ir_queue, &m, 0) == pdTRUE) {
    // signature stable : durees arrondies a 100 us, CRC-32 sur les 64 premieres
    uint32_t crc = 0xFFFFFFFF;
    for (uint16_t i = 0; i < m.n && i < 64; ++i) {
      uint16_t q = (m.d[i] + 50) / 100;
      for (uint8_t b : {uint8_t(q & 0xFF), uint8_t(q >> 8)}) {
        crc ^= b;
        for (int k = 0; k < 8; ++k) crc = (crc >> 1) ^ (0xEDB88320u & -(crc & 1));
      }
    }
    char code[9];
    snprintf(code, sizeof(code), "%08X", (unsigned) ~crc);
    ESP_LOGI(TAG, "Touche : code %s (%u durees, %u kHz)", code, m.n, m.khz);
    if (last_code_) last_code_->publish_state(code);
    // le code est publie AVANT l'evenement : le blueprint lit le capteur "dernier code"
    if (key_event_) key_event_->trigger("touche");
    if (forward_ir_) send_ir_(m);
  }

  if (millis() - last_status_ > 1000) {
    last_status_ = millis();
    // g_last_rx vient de la tache radio, horodatee par ::millis() d'Arduino (minuteur materiel).
    // Ici, millis() est celle d'ESPHome (compteur de ticks FreeRTOS), qui retarde sur la
    // premiere : les melanger donnait un ecart negatif, donc enorme en non signe, juste
    // apres chaque trame recue (voyant « perdue » une seconde, liaison qui clignote).
    const uint32_t rx = g_last_rx, maintenant = ::millis();
    const int32_t ecart = static_cast<int32_t>(maintenant - rx);
    const uint32_t silence = rx ? (ecart > 0 ? static_cast<uint32_t>(ecart) : 0) : maintenant;
    const bool linked = hpPhase >= 4 && rx != 0 && silence < 15000;
    if (connected_ && last_connected_ != (int) linked) {
      last_connected_ = linked;
      connected_->publish_state(linked);
    }
    if (channel_ && last_channel_ != (int) rfChannel) {
      last_channel_ = rfChannel;
      channel_->publish_state(rfChannel);
    }
    // Voyant : derniere trame recue de la telecommande (appairage compris)
    if (remote_state_) {
      static constexpr uint32_t ABSENTE_MS = 5UL * 60 * 1000, PERDUE_MS = 60UL * 60 * 1000;
      // jamais entendue : silence compte depuis le demarrage
      const char *etat = (rx && silence < ABSENTE_MS) ? "détectée" : silence < PERDUE_MS ? "absente" : "perdue";
      if (etat != last_remote_state_) {
        last_remote_state_ = etat;
        remote_state_->publish_state(etat);
      }
    }
    const int st = hub_state();
    if (state_ && last_state_ != st) {
      last_state_ = st;
      state_->publish_state(st == 2 ? "lie" : st == 1 ? "appairage" : "recherche");
    }
  }
}

}  // namespace harmonie_hub
}  // namespace esphome
#endif  // USE_ARDUINO
