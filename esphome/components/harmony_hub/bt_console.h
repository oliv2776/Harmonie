// Bluetooth classique du hub : il se presente aux consoles comme le faisait le hub Harmony.
//
// Etape 1 : clavier HID (PS4, et tout appareil qui accepte un clavier Bluetooth). Touches de
// navigation et touches media, envoyees a la demande de Home Assistant (action bt_touche).
// Le Bluetooth classique (BR/EDR seul, pas de BLE) partage l'antenne avec le Wi-Fi (coexistence
// ESP-IDF). Active seulement avec « bluetooth: true » (sdkconfig : HID device, voir __init__.py).
#pragma once
#ifdef HARMONIE_BT

#include <cstring>
#include "esp_bt.h"
#include "esp_bt_main.h"
#include "esp_bt_device.h"
#include "esp_gap_bt_api.h"
#include "esp_hidd_api.h"
#include "esp_timer.h"
#include "esp_log.h"
#include <cstdarg>
#include <cstdio>
#include "freertos/FreeRTOS.h"

// btClassicInUse() (harmony_hub.cpp) : sans elle, le coeur Arduino libere la memoire du controleur.

static const char *const BT_TAG = "harmonie_bt";

// Journal : derniere etape Bluetooth, recopiee par loop() dans le capteur « Bluetooth (journal) »
// (les rappels Bluetooth tournent dans la tache bluedroid, pas dans la boucle ESPHome).
static portMUX_TYPE btMux = portMUX_INITIALIZER_UNLOCKED;
static char btJournal[112];
static volatile uint32_t btJournalN = 0;
static void btNoter(const char *fmt, ...) {
  char t[sizeof(btJournal)];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(t, sizeof(t), fmt, ap);
  va_end(ap);
  btNoter("%s", t);
  taskENTER_CRITICAL(&btMux);
  memcpy(btJournal, t, sizeof(t));
  btJournalN = btJournalN + 1;
  taskEXIT_CRITICAL(&btMux);
}
/// Copie la derniere etape si elle a change depuis `vu`.
static bool harmonie_bt_journal(uint32_t &vu, char *out, size_t n) {
  if (vu == btJournalN) return false;
  taskENTER_CRITICAL(&btMux);
  vu = btJournalN;
  snprintf(out, n, "%s", btJournal);
  taskEXIT_CRITICAL(&btMux);
  return true;
}
#define BT_MAC(a) (a)[0], (a)[1], (a)[2], (a)[3], (a)[4], (a)[5]

// Rapport 1 : clavier (modificateurs, reserve, 6 touches) ; rapport 2 : touches media (16 bits).
static uint8_t btDescripteur[] = {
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

struct BtTouche { const char *nom; uint8_t rapport; uint16_t code; };
// Noms utilises par Home Assistant (en francais et en anglais) -> usage HID.
static const BtTouche BT_TOUCHES[] = {
    {"haut", 1, 0x52}, {"bas", 1, 0x51}, {"gauche", 1, 0x50}, {"droite", 1, 0x4F},
    {"up", 1, 0x52}, {"down", 1, 0x51}, {"left", 1, 0x50}, {"right", 1, 0x4F},
    {"ok", 1, 0x28}, {"entree", 1, 0x28}, {"select", 1, 0x28},
    {"retour", 1, 0x29}, {"echap", 1, 0x29}, {"back", 1, 0x29},
    {"effacer", 1, 0x2A}, {"tab", 1, 0x2B}, {"espace", 1, 0x2C},
    {"debut", 1, 0x4A}, {"fin", 1, 0x4D}, {"page_haut", 1, 0x4B}, {"page_bas", 1, 0x4E},
    {"menu", 1, 0x65}, {"f1", 1, 0x3A}, {"f2", 1, 0x3B}, {"f3", 1, 0x3C}, {"f4", 1, 0x3D},
    {"lecture_pause", 2, 0x00CD}, {"play_pause", 2, 0x00CD}, {"stop", 2, 0x00B7},
    {"suivant", 2, 0x00B5}, {"precedent", 2, 0x00B6}, {"avance", 2, 0x00B3}, {"recul", 2, 0x00B4},
    {"volume_plus", 2, 0x00E9}, {"volume_moins", 2, 0x00EA}, {"muet", 2, 0x00E2},
    {"accueil", 2, 0x0223},
};

static volatile bool btPret = false;        // application HID enregistree
static volatile bool btConnecte = false;
static bool btHoteConnu = false;            // console deja appairee (cable virtuel)
static esp_bd_addr_t btHote;
static esp_timer_handle_t btTimerRelache = nullptr;
static esp_timer_handle_t btTimerVisible = nullptr;
static uint8_t btRapportRelache = 0;

static void btEnvoyer(uint8_t rapport, uint16_t code) {
  if (rapport == 1) {
    uint8_t r[8] = {0, 0, static_cast<uint8_t>(code), 0, 0, 0, 0, 0};
    esp_bt_hid_device_send_report(ESP_HIDD_REPORT_TYPE_INTRDATA, 1, sizeof(r), r);
  } else {
    uint8_t r[2] = {static_cast<uint8_t>(code & 0xFF), static_cast<uint8_t>(code >> 8)};
    esp_bt_hid_device_send_report(ESP_HIDD_REPORT_TYPE_INTRDATA, 2, sizeof(r), r);
  }
}

static void btRelacher(void *) {
  if (btRapportRelache) btEnvoyer(btRapportRelache, 0);
  btRapportRelache = 0;
}

static void btMasquer(void *) {
  // fin de la fenetre d'appairage : joignable par la console connue, invisible des autres
  esp_bt_gap_set_scan_mode(ESP_BT_CONNECTABLE, ESP_BT_NON_DISCOVERABLE);
  btNoter("appairage termine (fenetre fermee)");
}

static void btGap(esp_bt_gap_cb_event_t event, esp_bt_gap_cb_param_t *param) {
  switch (event) {
    case ESP_BT_GAP_AUTH_CMPL_EVT:
      if (param->auth_cmpl.stat == ESP_BT_STATUS_SUCCESS)
        btNoter("appaire avec %s", param->auth_cmpl.device_name);
      else
        btNoter("appairage refuse (statut %d)", param->auth_cmpl.stat);
      break;
    case ESP_BT_GAP_PIN_REQ_EVT: {
      btNoter("code PIN demande : 0000 envoye");
      // appairage ancien (sans SSP) : code 0000
      esp_bt_pin_code_t pin = {'0', '0', '0', '0'};
      esp_bt_gap_pin_reply(param->pin_req.bda, true, 4, pin);
      break;
    }
    case ESP_BT_GAP_CFM_REQ_EVT:
      btNoter("confirmation SSP %06u acceptee", static_cast<unsigned>(param->cfm_req.num_val));
      esp_bt_gap_ssp_confirm_reply(param->cfm_req.bda, true);
      break;
    case ESP_BT_GAP_KEY_REQ_EVT:
      btNoter("la console demande un code (non gere)");
      break;
    case ESP_BT_GAP_ACL_CONN_CMPL_STAT_EVT:
      btNoter("liaison %02x:%02x:%02x:%02x:%02x:%02x statut %d", BT_MAC(param->acl_conn_cmpl_stat.bda),
              param->acl_conn_cmpl_stat.stat);
      break;
    case ESP_BT_GAP_ACL_DISCONN_CMPL_STAT_EVT:
      btNoter("liaison coupee, raison 0x%02x", param->acl_disconn_cmpl_stat.reason);
      break;
    default:
      break;
  }
}

static esp_hidd_app_param_t btApp;
static esp_hidd_qos_param_t btQos;

static void btHid(esp_hidd_cb_event_t event, esp_hidd_cb_param_t *param) {
  switch (event) {
    case ESP_HIDD_INIT_EVT:
      if (param->init.status == ESP_HIDD_SUCCESS) esp_bt_hid_device_register_app(&btApp, &btQos, &btQos);
      else btNoter("HID : initialisation echouee");
      break;
    case ESP_HIDD_REGISTER_APP_EVT:
      if (param->register_app.status != ESP_HIDD_SUCCESS) {
        btNoter("HID : enregistrement echoue");
        break;
      }
      btPret = true;
      esp_bt_gap_set_device_name("Harmonie");   // reecrit apres le profil HID (nom et classe annonces)
      {
        esp_bt_cod_t cod = {};
        cod.major = ESP_BT_COD_MAJOR_DEV_PERIPHERAL;
        cod.minor = ESP_BT_COD_MINOR_PERIPHERAL_KEYBOARD;
        esp_bt_gap_set_cod(cod, ESP_BT_SET_COD_MAJOR_MINOR);
      }
      esp_bt_gap_set_scan_mode(ESP_BT_CONNECTABLE, ESP_BT_NON_DISCOVERABLE);
      if (param->register_app.in_use) {        // console deja appairee : on s'y reconnecte
        memcpy(btHote, param->register_app.bd_addr, sizeof(esp_bd_addr_t));
        btHoteConnu = true;
        esp_bt_hid_device_connect(btHote);
      }
      btNoter("pret (console connue : %s)", btHoteConnu ? "oui" : "non");
      break;
    case ESP_HIDD_OPEN_EVT:
      if (param->open.status != ESP_HIDD_SUCCESS)
        btNoter("HID : ouverture refusee (statut %d)", param->open.status);
      if (param->open.status == ESP_HIDD_SUCCESS && param->open.conn_status == ESP_HIDD_CONN_STATE_CONNECTED) {
        btConnecte = true;
        memcpy(btHote, param->open.bd_addr, sizeof(esp_bd_addr_t));
        btHoteConnu = true;
        esp_bt_gap_set_scan_mode(ESP_BT_CONNECTABLE, ESP_BT_NON_DISCOVERABLE);
        btNoter("connecte a %02x:%02x:%02x:%02x:%02x:%02x", btHote[0], btHote[1], btHote[2],
                 btHote[3], btHote[4], btHote[5]);
      }
      break;
    case ESP_HIDD_CLOSE_EVT:
    case ESP_HIDD_VC_UNPLUG_EVT:
      if (param->close.conn_status == ESP_HIDD_CONN_STATE_DISCONNECTED) {
        btConnecte = false;
        btNoter("HID : console deconnectee (statut %d)", param->close.status);
      }
      if (event == ESP_HIDD_VC_UNPLUG_EVT) btHoteConnu = false;
      break;
    case ESP_HIDD_REPORT_ERR_EVT:
      btNoter("HID : erreur de rapport");
      break;
    case ESP_HIDD_SET_PROTOCOL_EVT:
      btNoter("HID : protocole %s", param->set_protocol.protocol_mode == ESP_HIDD_BOOT_MODE ? "boot" : "rapport");
      break;
    case ESP_HIDD_API_ERR_EVT:
      btNoter("HID : erreur d'API");
      break;
    case ESP_HIDD_GET_REPORT_EVT: {
      // la console demande l'etat courant : rien d'appuye
      uint8_t vide[8] = {0};
      esp_bt_hid_device_send_report(param->get_report.report_type, param->get_report.report_id,
                                    param->get_report.report_id == 2 ? 2 : 8, vide);
      break;
    }
    default:
      break;
  }
}

/// Demarre le Bluetooth classique et le profil HID (appele une fois, apres le Wi-Fi).
static void harmonie_bt_demarrer() {
  esp_err_t e = esp_bt_controller_mem_release(ESP_BT_MODE_BLE);
  if (e != ESP_OK && e != ESP_ERR_INVALID_STATE) btNoter("liberation BLE : %s", esp_err_to_name(e));
  esp_bt_controller_config_t cfg = BT_CONTROLLER_INIT_CONFIG_DEFAULT();
  if ((e = esp_bt_controller_init(&cfg)) != ESP_OK) { btNoter("controleur : %s", esp_err_to_name(e)); return; }
  if ((e = esp_bt_controller_enable(ESP_BT_MODE_CLASSIC_BT)) != ESP_OK) { btNoter("controleur : %s", esp_err_to_name(e)); return; }
  esp_bluedroid_config_t bcfg = BT_BLUEDROID_INIT_CONFIG_DEFAULT();
  if ((e = esp_bluedroid_init_with_cfg(&bcfg)) != ESP_OK) { btNoter("bluedroid : %s", esp_err_to_name(e)); return; }
  if ((e = esp_bluedroid_enable()) != ESP_OK) { btNoter("bluedroid : %s", esp_err_to_name(e)); return; }
  esp_bt_gap_register_callback(btGap);
  esp_bt_gap_set_device_name("Harmonie");
  esp_bt_cod_t cod = {};
  cod.major = ESP_BT_COD_MAJOR_DEV_PERIPHERAL;
  cod.minor = ESP_BT_COD_MINOR_PERIPHERAL_KEYBOARD;
  esp_bt_gap_set_cod(cod, ESP_BT_SET_COD_MAJOR_MINOR);
  esp_bt_sp_param_t type = ESP_BT_SP_IOCAP_MODE;
  esp_bt_io_cap_t iocap = ESP_BT_IO_CAP_NONE;        // « juste ça marche » : pas de code a saisir
  esp_bt_gap_set_security_param(type, &iocap, sizeof(uint8_t));
  esp_bt_pin_code_t pin = {};
  esp_bt_gap_set_pin(ESP_BT_PIN_TYPE_VARIABLE, 0, pin);

  btApp.name = "Harmonie";
  btApp.description = "Clavier Harmonie";
  btApp.provider = "Harmonie";
  btApp.subclass = ESP_HID_CLASS_KBD;
  btApp.desc_list = btDescripteur;
  btApp.desc_list_len = sizeof(btDescripteur);
  memset(&btQos, 0, sizeof(btQos));
  esp_timer_create_args_t a = {};
  a.callback = btRelacher;
  a.name = "bt_relache";
  esp_timer_create(&a, &btTimerRelache);
  a.callback = btMasquer;
  a.name = "bt_visible";
  esp_timer_create(&a, &btTimerVisible);
  esp_bt_hid_device_register_callback(btHid);
  esp_bt_hid_device_init();
  btNoter("Bluetooth demarre");
}

/// Rend le hub visible pour un appairage depuis la console, pendant `secondes`.
static void harmonie_bt_appairer(uint32_t secondes) {
  if (!btPret) { btNoter("appairage : Bluetooth pas pret"); return; }
  esp_bt_gap_set_scan_mode(ESP_BT_CONNECTABLE, ESP_BT_GENERAL_DISCOVERABLE);
  esp_timer_stop(btTimerVisible);
  esp_timer_start_once(btTimerVisible, static_cast<uint64_t>(secondes) * 1000000ULL);
  btNoter("visible %u s : chercher « Harmonie » dans les reglages Bluetooth de la console",
           static_cast<unsigned>(secondes));
}

/// Appuie brievement sur une touche (nom de BT_TOUCHES). Faux si inconnue ou pas connecte.
static bool harmonie_bt_touche(const char *nom, uint32_t duree_ms) {
  const BtTouche *t = nullptr;
  for (const auto &x : BT_TOUCHES)
    if (strcmp(x.nom, nom) == 0) { t = &x; break; }
  if (t == nullptr) { btNoter("touche inconnue : %s", nom); return false; }
  if (!btConnecte) {
    if (btPret && btHoteConnu) esp_bt_hid_device_connect(btHote);   // la console dort peut-etre
    btNoter("touche %s : console pas connectee%s", nom, btHoteConnu ? " (reconnexion lancee)" : "");
    return false;
  }
  esp_timer_stop(btTimerRelache);
  if (btRapportRelache && btRapportRelache != t->rapport) btEnvoyer(btRapportRelache, 0);
  btEnvoyer(t->rapport, t->code);
  btRapportRelache = t->rapport;
  esp_timer_start_once(btTimerRelache, static_cast<uint64_t>(duree_ms ? duree_ms : 60) * 1000ULL);
  return true;
}

/// Oublie la console appairee (cable virtuel debranche) : il faudra appairer a nouveau.
static void harmonie_bt_oublier() {
  if (btPret) esp_bt_hid_device_virtual_cable_unplug();
  int n = esp_bt_gap_get_bond_device_num();
  if (n > 0) {
    esp_bd_addr_t liste[8];
    if (n > 8) n = 8;
    esp_bt_gap_get_bond_device_list(&n, liste);
    for (int i = 0; i < n; ++i) esp_bt_gap_remove_bond_device(liste[i]);
  }
  btHoteConnu = false;
  btNoter("console oubliee");
}

static bool harmonie_bt_connecte() { return btConnecte; }

#endif  // HARMONIE_BT
