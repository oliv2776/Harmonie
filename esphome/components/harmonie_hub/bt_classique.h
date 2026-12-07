// Bluetooth classique (BR/EDR) du Hub Harmonie, pile Bluedroid : le hub se presente comme un
// clavier Bluetooth avec touches media, comme le faisait le hub Logitech. Compris par la PS4 et
// par les PC (Linux, Windows) ; base des futures manettes emulees (Switch, Wii).
//
// Memoire : controleur en mode BR/EDR seul (la memoire du BLE est rendue au demarrage par le
// coeur Arduino), Bluedroid sans BLE ni profils audio/serie, une seule connexion, blocs de
// controle de la pile alloues dans le tas (voir __init__.py).
//
// Active avec « bluetooth: classique » sous harmonie_hub. Ne compile que dans harmonie_hub.cpp.
//
// Note (2026-12-07) : la version du 6 decembre plantait en boucle des que le Bluetooth demarrait :
// sa fonction de journal s'appelait elle-meme (debordement de pile). Corrige ici.
#pragma once
#if defined(HARMONIE_CORE_CONTEXT) && defined(HARMONIE_BT_CLASSIQUE)

#include <cstdarg>
#include <cstdio>
#include <cstring>
#include "esp_bt.h"
#include "esp_bt_main.h"
#include "esp_bt_device.h"
#include "esp_gap_bt_api.h"
#include "esp_hidd_api.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "bt_touches.h"

// Le coeur Arduino libere au demarrage la memoire des modes Bluetooth non utilises : on garde le
// classique, on rend le BLE. Defini ici, donc dans harmonie_hub.cpp (toujours lie).
extern "C" bool btClassicInUse(void) { return true; }

// ---------------------------------------------------------------------------
// Journal : derniere etape, recopiee par loop() dans le capteur « Bluetooth (journal) »
// (les rappels Bluetooth tournent dans la tache de Bluedroid, pas dans la boucle ESPHome).
// ---------------------------------------------------------------------------
static portMUX_TYPE btMux = portMUX_INITIALIZER_UNLOCKED;
static char btJournal[112];
static volatile uint32_t btJournalN = 0;

static void btNoter(const char *fmt, ...) {
  char t[sizeof(btJournal)];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(t, sizeof(t), fmt, ap);
  va_end(ap);
  ESP_LOGI("harmonie_bt", "%s", t);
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

// ---------------------------------------------------------------------------
// Etat
// ---------------------------------------------------------------------------
static volatile bool btPret = false;        // application HID enregistree
static volatile bool btConnecte = false;
static bool btHoteConnu = false;            // appareil deja appaire (cable virtuel)
static esp_bd_addr_t btHote;
static esp_timer_handle_t btTimerRelache = nullptr;
static esp_timer_handle_t btTimerVisible = nullptr;
static volatile uint8_t btRapportRelache = 0;
static esp_hidd_app_param_t btApp;
static esp_hidd_qos_param_t btQos;

// Reconnexion. Comme un vrai clavier, c'est le hub qui rappelle l'appareil connu : un Mac ou une
// PS4 ne le font pas d'eux-memes (Bluetooth de l'appareil coupe puis rallume, veille...).
//  - apres une coupure : un essai toutes les 15 s pendant 3 min ;
//  - a chaque touche envoyee hors connexion : un essai, et la touche est gardee 10 s puis
//    envoyee des que la liaison est rouverte (au lieu d'etre perdue).
static constexpr uint8_t BT_ESSAIS_MAX = 12;
static constexpr uint64_t BT_ESSAI_US = 15000000ULL;
static constexpr int64_t BT_ATTENTE_MAX_US = 10000000LL;
static esp_timer_handle_t btTimerReco = nullptr;
static esp_timer_handle_t btTimerAttente = nullptr;
static volatile bool btFenetre = false;           // fenetre d'appairage ouverte : on ne rappelle pas
static volatile bool btConnexionEnCours = false;
static volatile int64_t btConnexionT = 0;
static volatile uint8_t btEssais = 0;
static const BtTouche *volatile btAttente = nullptr;
// Pause pendant une synchro de la telecommande : la pile Bluedroid (~50 Ko de tas) est arretee
// pour laisser la place aux ressources poussees par Home Assistant, puis relancee. Le
// controleur reste actif (sa memoire est statique) et les liaisons restent en NVS.
static volatile bool btPause = false;
static volatile bool btHoteActif = false;      // Bluedroid + profil HID demarres
static volatile bool btDeinitFait = false;
static volatile uint32_t btAttenteMs = 0;
static volatile int64_t btAttenteT = 0;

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
  const uint8_t r = btRapportRelache;
  btRapportRelache = 0;
  if (r && btConnecte) btEnvoyer(r, 0);
}

static void btAppuyer(const BtTouche *t, uint32_t ms) {
  esp_timer_stop(btTimerRelache);
  if (btRapportRelache && btRapportRelache != t->rapport) btEnvoyer(btRapportRelache, 0);
  btEnvoyer(t->rapport, t->code);
  btRapportRelache = t->rapport;
  esp_timer_start_once(btTimerRelache, static_cast<uint64_t>(ms < 20 ? 20 : ms) * 1000ULL);
}

/// Touche gardee pendant la reconnexion : envoyee peu apres l'ouverture de la liaison.
static void btEnvoyerAttente(void *) {
  const BtTouche *t = btAttente;
  btAttente = nullptr;
  if (t && btConnecte && esp_timer_get_time() - btAttenteT < BT_ATTENTE_MAX_US) btAppuyer(t, btAttenteMs);
}

/// Rappelle l'appareil connu (sans effet si deja connecte, en cours, ou fenetre d'appairage ouverte).
static void btConnecter(const char *pourquoi) {
  if (!btPret || !btHoteConnu || btConnecte || btFenetre) return;
  if (btConnexionEnCours && esp_timer_get_time() - btConnexionT < 12000000LL) return;
  btConnexionEnCours = true;
  btConnexionT = esp_timer_get_time();
  if (esp_bt_hid_device_connect(btHote) == ESP_OK) btNoter("rappel de l'appareil connu (%s)", pourquoi);
  else btConnexionEnCours = false;
}

static void btReessayer(void *) {
  if (btConnecte || !btHoteConnu || btFenetre || btPause || btEssais >= BT_ESSAIS_MAX) {
    esp_timer_stop(btTimerReco);
    if (!btConnecte && btEssais >= BT_ESSAIS_MAX) btNoter("appareil injoignable : nouvel essai a la prochaine touche");
    return;
  }
  btEssais = btEssais + 1;
  btConnecter("apres coupure");
}

static void btPlanifierReconnexion() {
  if (!btTimerReco || !btHoteConnu || btFenetre || btPause) return;
  btEssais = 0;
  esp_timer_stop(btTimerReco);
  esp_timer_start_periodic(btTimerReco, BT_ESSAI_US);
}

static void btMasquer(void *) {
  // fin de la fenetre d'appairage : joignable par l'appareil connu, invisible des autres
  esp_bt_gap_set_scan_mode(ESP_BT_CONNECTABLE, ESP_BT_NON_DISCOVERABLE);
  btFenetre = false;
  btNoter("fenetre d'appairage fermee");
  if (!btConnecte) btPlanifierReconnexion();   // rien de nouveau : on revient a l'appareil connu
}

static void btNomEtClasse() {
  esp_bt_gap_set_device_name("Harmonie");
  esp_bt_cod_t cod = {};
  cod.major = ESP_BT_COD_MAJOR_DEV_PERIPHERAL;
  cod.minor = ESP_BT_COD_MINOR_PERIPHERAL_KEYBOARD;
  esp_bt_gap_set_cod(cod, ESP_BT_SET_COD_MAJOR_MINOR);
}

static void btGap(esp_bt_gap_cb_event_t event, esp_bt_gap_cb_param_t *param) {
  switch (event) {
    case ESP_BT_GAP_AUTH_CMPL_EVT:
      if (param->auth_cmpl.stat == ESP_BT_STATUS_SUCCESS)
        btNoter("appaire avec %s", reinterpret_cast<const char *>(param->auth_cmpl.device_name));
      else
        btNoter("appairage refuse (statut %d)", param->auth_cmpl.stat);
      break;
    case ESP_BT_GAP_PIN_REQ_EVT: {
      // appairage ancien (sans SSP) : code 0000
      esp_bt_pin_code_t pin = {'0', '0', '0', '0'};
      esp_bt_gap_pin_reply(param->pin_req.bda, true, 4, pin);
      btNoter("code PIN demande : 0000 envoye");
      break;
    }
    case ESP_BT_GAP_CFM_REQ_EVT:
      esp_bt_gap_ssp_confirm_reply(param->cfm_req.bda, true);
      btNoter("confirmation %06u acceptee", static_cast<unsigned>(param->cfm_req.num_val));
      break;
    case ESP_BT_GAP_KEY_REQ_EVT:
      btNoter("l'appareil demande un code (non gere)");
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

static void btHid(esp_hidd_cb_event_t event, esp_hidd_cb_param_t *param) {
  switch (event) {
    case ESP_HIDD_INIT_EVT:
      if (param->init.status == ESP_HIDD_SUCCESS) esp_bt_hid_device_register_app(&btApp, &btQos, &btQos);
      else btNoter("HID : initialisation echouee (%d)", param->init.status);
      break;
    case ESP_HIDD_REGISTER_APP_EVT:
      if (param->register_app.status != ESP_HIDD_SUCCESS) {
        btNoter("HID : enregistrement echoue (%d)", param->register_app.status);
        break;
      }
      btPret = true;
      btNomEtClasse();   // reecrits apres le profil HID (nom et classe annonces)
      esp_bt_gap_set_scan_mode(ESP_BT_CONNECTABLE, ESP_BT_NON_DISCOVERABLE);
      if (param->register_app.in_use) {        // appareil deja appaire : on s'y reconnecte
        memcpy(btHote, param->register_app.bd_addr, sizeof(esp_bd_addr_t));
        btHoteConnu = true;
      } else {
        // Bluedroid ne garde pas toujours le « cable virtuel » au redemarrage (vu avec un Mac :
        // « appareil connu : non » apres chaque flash) ; la liaison, elle, est en NVS. On reprend
        // le dernier appareil lie.
        int n = esp_bt_gap_get_bond_device_num();
        if (n > 0) {
          esp_bd_addr_t liste[4];
          if (n > 4) n = 4;
          if (esp_bt_gap_get_bond_device_list(&n, liste) == ESP_OK && n > 0) {
            memcpy(btHote, liste[n - 1], sizeof(esp_bd_addr_t));
            btHoteConnu = true;
          }
        }
      }
      btNoter("pret (appareil connu : %s)", btHoteConnu ? "oui" : "non");
      if (btHoteConnu) {
        btConnecter("demarrage");
        btPlanifierReconnexion();
      }
      break;
    case ESP_HIDD_OPEN_EVT:
      btConnexionEnCours = false;
      if (param->open.status != ESP_HIDD_SUCCESS) {
        btNoter("appareil injoignable (statut %d)", param->open.status);
      } else if (param->open.conn_status == ESP_HIDD_CONN_STATE_CONNECTED) {
        btConnecte = true;
        esp_timer_stop(btTimerReco);
        if (btAttente) {   // laisser l'hote finir d'ouvrir le canal avant la touche gardee
          esp_timer_stop(btTimerAttente);
          esp_timer_start_once(btTimerAttente, 400000ULL);
        }
        memcpy(btHote, param->open.bd_addr, sizeof(esp_bd_addr_t));
        btHoteConnu = true;
        esp_bt_gap_set_scan_mode(ESP_BT_CONNECTABLE, ESP_BT_NON_DISCOVERABLE);
        btNoter("connecte a %02x:%02x:%02x:%02x:%02x:%02x", BT_MAC(btHote));
      }
      break;
    case ESP_HIDD_CLOSE_EVT:
      if (param->close.conn_status == ESP_HIDD_CONN_STATE_DISCONNECTED) {
        btConnecte = false;
        btConnexionEnCours = false;
        btNoter("HID : deconnecte (statut %d)", param->close.status);
        btPlanifierReconnexion();   // sans effet pendant la fenetre d'appairage
      }
      break;
    case ESP_HIDD_VC_UNPLUG_EVT:
      btConnecte = false;
      btHoteConnu = false;
      esp_timer_stop(btTimerReco);
      btNoter("HID : cable virtuel debranche");
      break;
    case ESP_HIDD_DEINIT_EVT:
      btDeinitFait = true;
      break;
    case ESP_HIDD_SET_PROTOCOL_EVT:
      btNoter("HID : protocole %s", param->set_protocol.protocol_mode == ESP_HIDD_BOOT_MODE ? "boot" : "rapport");
      break;
    case ESP_HIDD_GET_REPORT_EVT: {
      // l'hote demande l'etat courant : rien d'appuye
      uint8_t vide[8] = {0};
      esp_bt_hid_device_send_report(param->get_report.report_type, param->get_report.report_id,
                                    param->get_report.report_id == 2 ? 2 : 8, vide);
      break;
    }
    case ESP_HIDD_REPORT_ERR_EVT:
      btNoter("HID : erreur de rapport");
      break;
    case ESP_HIDD_API_ERR_EVT:
      btNoter("HID : erreur d'API");
      break;
    default:
      break;
  }
}

/// Demarre Bluedroid, le GAP et le profil HID (au demarrage, et a la reprise apres une pause).
static bool btDemarrerHote() {
  esp_err_t e;
  esp_bluedroid_config_t bcfg = BT_BLUEDROID_INIT_CONFIG_DEFAULT();
  if ((e = esp_bluedroid_init_with_cfg(&bcfg)) != ESP_OK) { btNoter("bluedroid : %s", esp_err_to_name(e)); return false; }
  if ((e = esp_bluedroid_enable()) != ESP_OK) {
    btNoter("bluedroid : %s", esp_err_to_name(e));
    esp_bluedroid_deinit();
    return false;
  }
  esp_bt_gap_register_callback(btGap);
  btNomEtClasse();
  esp_bt_sp_param_t type = ESP_BT_SP_IOCAP_MODE;
  esp_bt_io_cap_t iocap = ESP_BT_IO_CAP_NONE;        // « juste ca marche » : pas de code a saisir
  esp_bt_gap_set_security_param(type, &iocap, sizeof(uint8_t));
  esp_bt_pin_code_t pin = {};
  esp_bt_gap_set_pin(ESP_BT_PIN_TYPE_VARIABLE, 0, pin);
  esp_bt_hid_device_register_callback(btHid);
  if ((e = esp_bt_hid_device_init()) != ESP_OK) {
    btNoter("HID : %s", esp_err_to_name(e));
    esp_bluedroid_disable();
    esp_bluedroid_deinit();
    return false;
  }
  btHoteActif = true;
  return true;
}

/// Demarre le Bluetooth classique et le profil HID (une fois, apres le Wi-Fi). Faux si echec.
static bool harmonie_bt_demarrer() {
  esp_err_t e = esp_bt_controller_mem_release(ESP_BT_MODE_BLE);   // deja fait par Arduino en general
  if (e != ESP_OK && e != ESP_ERR_INVALID_STATE) btNoter("liberation BLE : %s", esp_err_to_name(e));
  esp_bt_controller_config_t cfg = BT_CONTROLLER_INIT_CONFIG_DEFAULT();
  if ((e = esp_bt_controller_init(&cfg)) != ESP_OK) { btNoter("controleur : %s", esp_err_to_name(e)); return false; }
  if ((e = esp_bt_controller_enable(ESP_BT_MODE_CLASSIC_BT)) != ESP_OK) {
    btNoter("controleur : %s", esp_err_to_name(e));
    return false;
  }
  btApp.name = "Harmonie";
  btApp.description = "Clavier Harmonie";
  btApp.provider = "Harmonie";
  btApp.subclass = ESP_HID_CLASS_KBD;
  btApp.desc_list = const_cast<uint8_t *>(btDescripteur);
  btApp.desc_list_len = sizeof(btDescripteur);
  memset(&btQos, 0, sizeof(btQos));

  esp_timer_create_args_t a = {};
  a.callback = btRelacher;
  a.name = "bt_relache";
  esp_timer_create(&a, &btTimerRelache);
  a.callback = btMasquer;
  a.name = "bt_visible";
  esp_timer_create(&a, &btTimerVisible);
  a.callback = btReessayer;
  a.name = "bt_rappel";
  esp_timer_create(&a, &btTimerReco);
  a.callback = btEnvoyerAttente;
  a.name = "bt_attente";
  esp_timer_create(&a, &btTimerAttente);
  if (!btDemarrerHote()) return false;
  btNoter("Bluetooth classique demarre");
  return true;
}

/// Arrete Bluedroid pour rendre sa memoire pendant une synchro de la telecommande. Bloquant
/// (jusqu'a ~3 s) : a appeler depuis la boucle ESPHome, jamais depuis un rappel Bluetooth.
static void harmonie_bt_pause() {
  if (btPause || !btHoteActif) return;
  btPause = true;
  btPret = false;
  btFenetre = false;
  btAttente = nullptr;
  esp_timer_stop(btTimerReco);
  esp_timer_stop(btTimerVisible);
  esp_timer_stop(btTimerAttente);
  btDeinitFait = false;
  // le deinit du profil desenregistre l'application et ferme la liaison avec le Mac/PC
  if (esp_bt_hid_device_deinit() == ESP_OK)
    for (int i = 0; i < 60 && !btDeinitFait; ++i) vTaskDelay(pdMS_TO_TICKS(50));
  const esp_err_t d = esp_bluedroid_disable();
  const esp_err_t q = esp_bluedroid_deinit();
  btConnecte = false;
  btConnexionEnCours = false;
  btHoteActif = q != ESP_OK;
  if (q == ESP_OK) btNoter("en pause pendant la synchro de la telecommande");
  else btNoter("pause impossible (%s / %s)", esp_err_to_name(d), esp_err_to_name(q));
}

/// Relance Bluedroid apres une synchro ; l'appareil connu est rappele (REGISTER_APP).
static void harmonie_bt_reprendre() {
  if (!btPause) return;
  btPause = false;
  if (btHoteActif) return;                  // la pause avait echoue : la pile tourne encore
  if (btDemarrerHote()) btNoter("repris apres la synchro");
  else btNoter("reprise impossible apres la synchro (memoire ?)");
}

static bool harmonie_bt_en_pause() { return btPause; }

/// Rend le hub visible pour un nouvel appairage pendant `secondes`.
static void harmonie_bt_appairer(uint32_t secondes) {
  if (btPause) { btNoter("appairage : Bluetooth en pause (synchro en cours)"); return; }
  if (!btPret || !btTimerVisible) { btNoter("appairage : Bluetooth pas pret"); return; }
  btFenetre = true;                                  // pas de rappel de l'ancien appareil pendant ce temps
  esp_timer_stop(btTimerReco);
  if (btConnecte) esp_bt_hid_device_disconnect();   // une connexion a la fois : place au nouveau
  esp_bt_gap_set_scan_mode(ESP_BT_CONNECTABLE, ESP_BT_GENERAL_DISCOVERABLE);
  esp_timer_stop(btTimerVisible);
  esp_timer_start_once(btTimerVisible, static_cast<uint64_t>(secondes) * 1000000ULL);
  btNoter("visible %u s : chercher « Harmonie » dans les reglages Bluetooth de l'appareil",
          static_cast<unsigned>(secondes));
}

/// Appuie sur une touche pendant `ms`. Hors connexion, rappelle l'appareil connu et garde la
/// touche 10 s. Faux si la touche est inconnue ou s'il n'y a aucun appareil appaire.
static bool harmonie_bt_touche(const char *nom, uint32_t ms) {
  const BtTouche *t = nullptr;
  for (const auto &x : BT_TOUCHES)
    if (strcmp(x.nom, nom) == 0) { t = &x; break; }
  if (t == nullptr) { btNoter("touche inconnue : %s", nom); return false; }
  if (btPause) return false;
  if (!btConnecte) {
    if (!btPret || !btHoteConnu) return false;
    btAttente = t;
    btAttenteMs = ms;
    btAttenteT = esp_timer_get_time();
    btConnecter("touche");
    btPlanifierReconnexion();
    return true;
  }
  btAppuyer(t, ms);
  return true;
}

/// Oublie les appareils appaires : il faudra appairer a nouveau.
static void harmonie_bt_oublier() {
  if (btPause) { btNoter("oubli impossible : Bluetooth en pause (synchro en cours)"); return; }
  if (btTimerReco) esp_timer_stop(btTimerReco);
  btAttente = nullptr;
  if (btPret) esp_bt_hid_device_virtual_cable_unplug();
  int n = esp_bt_gap_get_bond_device_num();
  if (n > 0) {
    esp_bd_addr_t liste[8];
    if (n > 8) n = 8;
    esp_bt_gap_get_bond_device_list(&n, liste);
    for (int i = 0; i < n; ++i) esp_bt_gap_remove_bond_device(liste[i]);
  }
  btHoteConnu = false;
  btNoter("appareils appaires oublies");
}

static bool harmonie_bt_connecte() { return btConnecte; }

#endif  // HARMONIE_CORE_CONTEXT && HARMONIE_BT_CLASSIQUE
