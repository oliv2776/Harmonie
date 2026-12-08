// Emulation du hub Harmony : couche HOT (src/libhal/rf/hot.c du firmware de
// la telecommande) au-dessus de la liaison radio appairee.
//
// Format retrouve par retro-ingenierie (firmware telecommande 4.15.330) :
//  * Trame radio telecommande -> hub (32 o) : [00][D2][01][hdr][27 o][somme]
//  * Trame radio hub -> telecommande, en ACK payload (32 o) :
//      [00][12][dernier octet de l'adresse][hdr][27 o][somme]
//    (filtre de la puce CC2544 : bit 0x40 de l'octet 1 a 0, octet 2 = adresse)
//  * hdr : 0x20|seq = debut d'objet, 0x60|i = suite, bit 0x10 = dernier paquet.
//    Le numero de message 0 est toujours accepte (hal: hot_verify_msg_seq).
//  * Objet = varints LEB128 [ack][longueur zlib][513][CRC-32/BZIP2 du zlib]
//    [type][compteur] puis le flux zlib (JSON, eventuellement suivi de binaire).
//    ack = seq du dernier objet recu de l'autre cote ; une reponse porte
//    type|0x80 et le compteur de la requete (hal: hot_send_data_wait_reply).
#pragma once
// ESPHome inclut d'office tous les .h d'un composant dans esphome.h (main.cpp) : ce fichier ne
// compile que dans le contexte de harmonie_hub.cpp (ou du contrôleur), qui définissent ce symbole.
#ifdef HARMONIE_CORE_CONTEXT
// tinfl/tdefl : « miniz.h » selon le SDK (ESP-IDF récent), « rom/miniz.h » sinon (Arduino/IDF 4.x).
#if defined(__has_include)
#  if __has_include("miniz.h")
#    include "miniz.h"
#  elif __has_include(<rom/miniz.h>)
#    include <rom/miniz.h>
#  else
#    include "miniz.h"
#  endif
#else
#  include "miniz.h"
#endif
#include <Preferences.h>
#include "provision_core.h"
#include <freertos/FreeRTOS.h>
#include <freertos/semphr.h>
static SemaphoreHandle_t resMutex = nullptr;
#define RES_VERROU() do { if (!resMutex) resMutex = xSemaphoreCreateRecursiveMutex(); xSemaphoreTakeRecursive(resMutex, portMAX_DELAY); } while (0)
#define RES_DEVERROU() xSemaphoreGiveRecursive(resMutex)
#include "hot_wire.h"
#include <ctype.h>
#include <stdlib.h>
#include <time.h>
#include "res_flash.h"         // ressources en flash (avant resource_core.h)
#include "resource_core.h"

// Objet entrant (compresse). La telecommande envoie des ressources entieres par
// proxy.resource?put (Settings quand on change un reglage sur la telecommande) : a 1,5 Ko,
// l'objet etait abandonne en silence et la telecommande restait sur « Enregistrement des
// modifications sur votre hub Harmony ».
static constexpr size_t HOT_MAX = 6144;   // put Settings mesure : ~550 octets compresses
static constexpr size_t HOT_JSON_MAX = 12288;   // JSON decompresse (meme raison que HOT_MAX)
#ifdef HARMONIE_TAMPONS_TAS
// Avec le Bluetooth, le controleur reserve une zone fixe de la RAM statique (DRAM) : les grands
// tampons passent dans le tas, alloues une fois au demarrage (hotAllouer, avant la tache radio).
static uint8_t *hotBuf = nullptr;
static uint8_t *hotJson = nullptr;
static bool hotAllouer() {
  if (!hotBuf) hotBuf = static_cast<uint8_t *>(malloc(HOT_MAX));
  if (!hotJson) hotJson = static_cast<uint8_t *>(malloc(HOT_JSON_MAX));
  return hotBuf != nullptr && hotJson != nullptr;
}
static bool hotTamponsPrets() { return hotBuf != nullptr && hotJson != nullptr; }
#else
static uint8_t hotBuf[HOT_MAX];
static uint8_t hotJson[HOT_JSON_MAX];
static bool hotAllouer() { return true; }
static bool hotTamponsPrets() { return true; }
#endif
static size_t hotLong = 0;
static bool hotEnCours = false;
static uint8_t hotIdxAttendu = 0;   // index (4 bits) du prochain fragment de suite
static uint16_t hotDoublons = 0;
// Reception par fenetres (objet de plus de 8 trames, ex. proxy.resource?put de Settings) :
// la telecommande decoupe comme le hub d'origine (voir HotSortie::suivante) : 0x20 + en-tete,
// trames 0x60|idx, la 8e marquee 0x10 ; elle attend alors un accuse (0x50|n + varint du
// numero de fenetre, format releve sur ses propres accuses) avant d'envoyer 0x40|seq +
// varint(ack) + varint(position dans le flux zlib) puis la suite.
static size_t hotEntete = 0;        // octets de l'en-tete d'objet (varints) dans hotBuf
static size_t hotTotal = 0;         // en-tete + flux zlib annonce ; 0 = inconnu
static uint8_t hotSeqFen = 0;       // numero de la fenetre en cours de reception
static uint8_t hotAccuses = 0;      // compteur (4 bits) des accuses envoyes
static bool hotFenAttendue = false; // fin de fenetre accusee, debut de la suivante attendu
// Version de configuration annoncee par connect.statedigest : augmentee a chaque ressource chargee.
static uint32_t hotVersionConfig = 100;
/// A appeler au demarrage : base aleatoire, sinon apres un redemarrage du hub la version
/// recalculee (100 + ressources chargees) peut egaler celle que garde la telecommande, qui
/// ne telecharge alors rien (verifie le 2026-12-04).
static void hotVersionInit() { hotVersionConfig = 1000 + (esp_random() % 1000000); }
// HARMONIE_DISCOVERY_URI : defini dans provision_core.h (forme enregistree par la telecommande).
static uint8_t hotSeqDistant = 0;
static void hotEmettreIR(const uint8_t *b, size_t n);

static void aqAjouterOctets(const uint8_t *t, uint8_t n) {
  if (aqNb >= AQ_MAX || n == 0 || n > 32) return;
  const uint8_t i = static_cast<uint8_t>((aqTete + aqNb) % AQ_MAX);
  memcpy(aqTrames[i], t, n);
  aqLong[i] = n;
  ++aqNb;
}




/// Flux zlib "stocke" (sans compression) : valide pour tout decompresseur.
static size_t hotZlibStocke(uint8_t *o, const uint8_t *d, uint16_t n) {
  size_t k = 0;
  o[k++] = 0x78; o[k++] = 0x01;
  o[k++] = 0x01;                               // BFINAL=1, BTYPE=00
  o[k++] = n & 0xFF; o[k++] = n >> 8;
  o[k++] = ~n & 0xFF; o[k++] = (~n >> 8) & 0xFF;
  memcpy(o + k, d, n); k += n;
  uint32_t a = 1, b = 0;
  for (uint16_t i = 0; i < n; ++i) { a = (a + d[i]) % 65521; b = (b + a) % 65521; }
  const uint32_t adler = (b << 16) | a;
  o[k++] = adler >> 24; o[k++] = adler >> 16; o[k++] = adler >> 8; o[k++] = adler;
  return k;
}

/// Longueur du premier objet JSON (accolades equilibrees, chaines ignorees).
static size_t hotFinJson(const uint8_t *s, size_t n) {
  int prof = 0; bool chaine = false, echap = false;
  for (size_t i = 0; i < n; ++i) {
    const char c = s[i];
    if (chaine) {
      if (echap) echap = false;
      else if (c == '\\') echap = true;
      else if (c == '"') chaine = false;
      continue;
    }
    if (c == '"') chaine = true;
    else if (c == '{') ++prof;
    else if (c == '}' && --prof == 0) return i + 1;
  }
  return 0;
}

/// Construit et met en file la reponse {"id":<id>,"code":200,...}.
/// `donnees` : objet JSON du champ "data" (par defaut vide). Au plus ~290 octets : au-dela,
/// la reponse depasserait 16 fragments et l'index de fragment (4 bits) reboucle.
static void hotEmettreCharge(uint32_t type, uint32_t compteur, const uint8_t *z, size_t nz);
// Requete brute « optimisee » 0..3 (control.button?press/hold/release/fire) : transmise a
// l'application (Home Assistant pour ESPHome), qui en fait une action.
static void harmony_on_brut(const uint8_t *d, size_t n);
// Trackpad de la telecommande (ecran « Wii », luadraws/hops/wii.lua) : hot.1.bthid.report,
// rapport brut apres le JSON (0x22 dx dy relatifs, 0x21 x y absolus, 0x20 bouton etat).
static void harmony_on_bthid(const uint8_t *d, size_t n, const uint8_t *json, size_t nj);
// Appareils Bluetooth « appaires au hub » annonces a la telecommande (setup.content?
// getbtsettings, hops/btpairtutorial.lua) : objet « data » JSON dans out, 0 si aucun.
static size_t harmony_bt_adresses(char *out, size_t n);
// Diagnostic : chaque requete JSON de la telecommande, chaque objet illisible et chaque requete
// brute inconnue (journal visible dans Home Assistant, sans les logs serie du hub).
static void harmony_on_diag(const char *quoi, const uint8_t *d, size_t n);
/// Fuseau de l'hote au format POSIX (TZ) ; faux s'il est inconnu.
static bool harmony_tz_posix(char *out, size_t n);
// "304" : la telecommande saute syncProvision/syncFirmware (resync.lua) ; utile quand son
// statedigest local garde un ancien compte (« conflit de comptes »). Synchro manuelle seulement.
#ifndef HOT_DIGEST_CODE
#define HOT_DIGEST_CODE "304"
#endif
// Activite en cours, annoncee dans connect.statedigest (luadraws/appscommon/harmony.lua) :
// 0 aucune, 1 demarrage, 2 en cours, 3 extinction. En mode hub, la telecommande transmet
// harmony.activityengine?runactivity au hub puis interroge le statedigest toutes les ~5 s ;
// sans activityId/activityStatus, elle ne voit jamais l'activite demarrer.
static char hotActId[16] = "-1";
static uint8_t hotActStatut = 0;
static uint32_t hotActDepuis = 0;
// Incremente a chaque demande de la telecommande (debut ou fin) : la boucle principale
// ESPHome le compare pour publier « Activite en cours » vers Home Assistant.
static volatile uint32_t hotActCompteur = 0;
// Notification harmony.engine?startActivityFinished a envoyer a la telecommande quand une
// transition se termine (demarrage -> en cours, extinction -> aucune). Sans elle, la telecommande
// n'affiche pas l'ecran de l'activite et ne revient pas a l'accueil apres « Off »
// (luadraws/hops/launcher.lua, activityFinishedUiCallback ; hub d'origine :
// activityengine/core/activitymanager.lua, sendResponse).
static bool hotNotifPrete = false;
static char hotNotifId[16] = "-1";
static uint32_t hotNotifDepuis = 0;
static uint32_t hotCompteurHub = 1;      // compteur des objets emis spontanement par le hub
// Duree de l'ecran « demarrage / arret de l'activite » sur la telecommande. Home Assistant est
// prevenu des la demande (capteur Activite) : ce delai ne retarde que l'affichage. Pas encore
// d'IR emis par le hub ; quand il y en aura, il faudra couvrir la duree de la sequence.
#ifndef HARMONIE_ACT_TRANSITION_MS
#define HARMONIE_ACT_TRANSITION_MS 1000
#endif
// Reglable depuis Home Assistant (entite number du YAML -> HarmonieHub::set_activity_delay_ms).
static volatile uint32_t hotActTransitionMs = HARMONIE_ACT_TRANSITION_MS;

/// runactivity recu : `debut` vrai pour rule "start", faux pour "end" (ou activityId -1).
static void hotActiviteDemandee(const char *id, bool debut) {
  if (debut) {
    snprintf(hotActId, sizeof(hotActId), "%s", id);
    hotActStatut = 1;
  } else {
    hotActStatut = 3;
  }
  hotActDepuis = millis();
  hotActCompteur = hotActCompteur + 1;
  Serial.print(F("{\"event\":\"HUB_ACTIVITE\",\"activityId\":\""));
  Serial.print(hotActId);
  Serial.print(F("\",\"statut\":"));
  Serial.print(hotActStatut);
  Serial.println('}');
}

/// Fait avancer l'etat : demarrage -> en cours, extinction -> aucune.
static void hotActiviteAvancer() {
  if ((hotActStatut == 1 || hotActStatut == 3) && millis() - hotActDepuis >= hotActTransitionMs) {
    if (hotActStatut == 1) {
      hotActStatut = 2;
    } else {
      hotActStatut = 0;
      snprintf(hotActId, sizeof(hotActId), "-1");
    }
    snprintf(hotNotifId, sizeof(hotNotifId), "%s", hotActId);
    hotNotifPrete = true;
    hotNotifDepuis = millis();
    Serial.print(F("{\"event\":\"HUB_ACTIVITE\",\"activityId\":\""));
    Serial.print(hotActId);
    Serial.print(F("\",\"statut\":"));
    Serial.print(hotActStatut);
    Serial.println('}');
  }
}

/// Reponse a harmony.engine?getTime (luadraws hops/settings/setTimeZone.lua, updateRemotetime ;
/// aussi demande au demarrage) : data.utcTime {year, month, day, hour, min, sec} regle l'horloge
/// de la telecommande (date -u), data.tz (TZ POSIX) est ecrit dans /etc/TZ par un echo non cite :
/// on l'omet s'il contient autre chose que des caracteres sans risque pour le shell.
/// Heure systeme mise a jour par le composant time (platform homeassistant) du YAML ; tant
/// qu'elle n'est pas connue, reponse vide (la telecommande garde son heure).
/// Derniere activite de synchro (setup.sync ou ressource demandee), en millis ; 0 = aucune.
static uint32_t hotSyncDepuis = 0;

static const char *hotHeure() {
  static char out[200];
  const time_t t = time(nullptr);
  if (t < 1700000000) return "{}";
  struct tm u;
  gmtime_r(&t, &u);
  // Avec un tz, la telecommande applique fuseau et heure (echo > /etc/TZ puis date -u). Le moteur
  // (luaworks harmonyengine/main.lua) exige en plus data.errorCode == 200, sinon « unable to get
  // time from hub » et rien n'est applique ; l'ecran Fuseau horaire ne regarde que le code.
  // Par prudence, pas de tz pendant une synchro (getTime au redemarrage du moteur) : le blocage
  // a 84 % venait de UserImages, mais changer l'heure en pleine synchro n'a pas ete essaye.
  char tzBuf[72];
  const char *tz = nullptr;
  const bool enSynchro = hotSyncDepuis && millis() - hotSyncDepuis < 60000;
  if (!enSynchro) tz = harmony_tz_posix(tzBuf, sizeof(tzBuf)) ? tzBuf : getenv("TZ");
  bool tzOk = tz && *tz && strlen(tz) < 64;
  for (const char *c = tz; tzOk && *c; ++c)
    tzOk = isalnum(static_cast<unsigned char>(*c)) || strchr(",.:/+-", *c);
  char champTz[80] = "";
  if (tzOk) snprintf(champTz, sizeof(champTz), "\"tz\":\"%s\",", tz);
  snprintf(out, sizeof(out),
           "{\"errorCode\":\"200\",%s\"utcTime\":{\"year\":%d,\"month\":%d,\"day\":%d,\"hour\":%d,\"min\":%d,\"sec\":%d}}",
           champTz, u.tm_year + 1900, u.tm_mon + 1, u.tm_mday, u.tm_hour, u.tm_min, u.tm_sec);
  return out;
}

/// Etat du hub pour connect.statedigest (voir luadraws/hops/resync.lua, checkStateVersion).
static const char *hotDigest() {
  hotActiviteAvancer();
  static char digest[360];
  snprintf(digest, sizeof(digest),
           "{\"errorCode\":\"" HOT_DIGEST_CODE "\",\"stateVersion\":%lu,\"configVersion\":%lu,\"contentVersion\":%lu,"
           "\"isSetupComplete\":true,\"mode\":3,\"accountId\":\"%s\",\"discoveryServer\":\"%s\","
           "\"hubSwVersion\":\"4.15.600\",\"syncStatus\":0,\"activityId\":\"%s\",\"activityStatus\":%u}",
           static_cast<unsigned long>(hotVersionConfig), static_cast<unsigned long>(hotVersionConfig),
           static_cast<unsigned long>(hotVersionConfig), HOT_PROVISION_DEFAUT.accountId, HARMONIE_DISCOVERY_URI,
           hotActId, static_cast<unsigned>(hotActStatut));
  return digest;
}

static void hotRepondre(const char *idBrut, uint32_t type, uint32_t compteur,
                        const char *donnees = "{}") {
  static char json[360];   // statique : evite de charger la pile de la tache radio
  int nj = snprintf(json, sizeof(json),
                    "{\"id\":%s,\"code\":200,\"msg\":\"OK\",\"data\":%s}", idBrut, donnees);
  if (nj <= 0 || nj >= static_cast<int>(sizeof(json))) {   // trop long : reponse vide
    nj = snprintf(json, sizeof(json),
                  "{\"id\":%s,\"code\":200,\"msg\":\"OK\",\"data\":{}}", idBrut);
  }
  static uint8_t z[380];
  const size_t nz = hotZlibStocke(z, reinterpret_cast<const uint8_t *>(json), static_cast<uint16_t>(nj));
  hotEmettreCharge(type, compteur, z, nz);
}

/// Emet un objet-reponse dont la charge est deja prete (zlib ou octets bruts).
static void hotEmettreCharge(uint32_t type, uint32_t compteur, const uint8_t *z, size_t nz) {
  static uint8_t flux[420];
  if (nz > 380) return;
  size_t k = 0;
  k += hotVarint(flux + k, hotSeqDistant);         // acquitte l'objet recu
  k += hotVarint(flux + k, nz);
  k += hotVarint(flux + k, 513);                   // HOT version 1
  k += hotVarint(flux + k, hotCrc32Bzip2(z, nz));
  k += hotVarint(flux + k, type | 0x80);           // reponse
  k += hotVarint(flux + k, compteur);              // meme compteur que la requete
  memcpy(flux + k, z, nz); k += nz;

  aqVider();
  const uint8_t adr = static_cast<uint8_t>(hpAdresse & 0xFF);
  const size_t nbPaquets = (k + 26) / 27;
  for (size_t p = 0; p < nbPaquets; ++p) {
    uint8_t t[32] = {0x00, 0x12, adr, 0};
    uint8_t h = (p == 0) ? 0x20 : static_cast<uint8_t>(0x60 | ((p - 1) & 0x0F));
    if (p == nbPaquets - 1) h |= 0x10;
    t[3] = h;
    const size_t m = (k - p * 27 < 27) ? k - p * 27 : 27;
    memcpy(t + 4, flux + p * 27, m);
    uint8_t s = 0;
    for (uint8_t i = 0; i < 31; ++i) s = static_cast<uint8_t>(s - t[i]);
    t[31] = s;
    aqAjouterOctets(t, 32);
  }
  aqRemplir();
}

/// Emet un objet SPONTANE (pas une reponse) : notification hbus {"id","cmd","source","data"},
/// type 10 (hal : json_pack "{s:O, s:s, s:i}" id/cmd/source + data) ; la telecommande la passe a ses abonnes (luadraws/network/hbus.lua, notifyAll).
/// Ajoutee a la suite de la file d'ACK, sans la vider (appelee quand rien d'autre n'est en cours).
static void hotEmettreObjet(uint32_t typeObj, const char *json, size_t nj);
static void hotEmettreNotif(const char *nom, const char *d) {
  static char json[560];
  // Format attendu par le hal de la telecommande (json_unpack "{s:O, s:s, s?i}" : data, cmd,
  // timeout) ; sans « cmd » / « data » il repond 0x81 (erreur). Le hal le transmet ensuite a
  // l'interface sous la forme {"i","n","d"} (luadraws/network/hbus.lua, notifyAll).
  // ... et l'interface (luadraws/network/hbus.lua, notifyAll) lit data.n / data.d : sans « n »,
  // getShortCmd(nil) leve une erreur, le message reste en tete du tampon et bloque toutes les
  // reponses suivantes (sablier sans fin). On met donc les deux formes.
  const unsigned long idn = static_cast<unsigned long>(hotCompteurHub);
  const int nj = snprintf(json, sizeof(json),
                          "{\"id\":%lu,\"cmd\":\"%s\",\"source\":0,\"data\":%s,\"i\":%lu,\"n\":\"%s\",\"d\":%s}",
                          idn, nom, d, idn, nom, d);
  if (nj <= 0 || nj >= static_cast<int>(sizeof(json))) return;
  hotEmettreObjet(10, json, static_cast<size_t>(nj));
}

/// Objet spontane du hub (type 10 notification, 9 commande) : en-tete HOT + JSON zlib stocke.
static void hotEmettreObjet(uint32_t typeObj, const char *json, size_t nj) {
  static uint8_t z[600];
  // Notification (type 10) : JSON BRUT, sans zlib. Le hal de la telecommande la passe telle
  // quelle a l'interface (0x1a9f0 -> libhal_hbus_notify, sans hbus_decompress, contrairement
  // aux commandes type 9) ; compressee, l'interface recoit des octets illisibles, json.decode
  // echoue et son tampon reste bloque (plus aucune reponse traitee : sablier sans fin).
  size_t nz;
  if (typeObj == 10) {
    if (nj > sizeof(z)) return;
    memcpy(z, json, nj);
    nz = nj;
  } else {
    nz = hotZlibStocke(z, reinterpret_cast<const uint8_t *>(json), static_cast<uint16_t>(nj));
  }
  static uint8_t flux[640];
  if (nz > 600) return;
  size_t k = 0;
  k += hotVarint(flux + k, hotSeqDistant);
  k += hotVarint(flux + k, nz);
  k += hotVarint(flux + k, 513);
  k += hotVarint(flux + k, hotCrc32Bzip2(z, nz));
  // type 10 : notification (hal de la telecommande, hot_hbus_notify_send -> envoi type 0x0A) ;
  // en type 9 elle la traite comme une commande (« Invalid command no handler »)
  k += hotVarint(flux + k, typeObj);
  k += hotVarint(flux + k, hotCompteurHub++);
  memcpy(flux + k, z, nz); k += nz;
  const uint8_t adr = static_cast<uint8_t>(hpAdresse & 0xFF);
  const size_t nbPaquets = (k + 26) / 27;
  for (size_t p = 0; p < nbPaquets; ++p) {
    uint8_t t[32] = {0x00, 0x12, adr, 0};
    uint8_t h = (p == 0) ? 0x20 : static_cast<uint8_t>(0x60 | ((p - 1) & 0x0F));
    if (p == nbPaquets - 1) h |= 0x10;
    t[3] = h;
    const size_t m = (k - p * 27 < 27) ? k - p * 27 : 27;
    memcpy(t + 4, flux + p * 27, m);
    uint8_t s = 0;
    for (uint8_t i = 0; i < 31; ++i) s = static_cast<uint8_t>(s - t[i]);
    t[31] = s;
    aqAjouterOctets(t, 32);
  }
  Serial.print(typeObj == 10 ? F("{\"event\":\"HUB_NOTIF\",\"json\":") : F("{\"event\":\"HUB_DEMANDE\",\"json\":"));
  Serial.write(reinterpret_cast<const uint8_t *>(json), nj);
  Serial.println('}');
}

// Appareils de l'activite en cours de demarrage (notifications de progression).
static constexpr uint8_t HOT_PROGRES_MAX = 16;
// Un seul decompresseur (~11 Ko) pour tout le hub : il ne sert que dans la tache radio, une
// decompression apres l'autre (requete entrante, lecture de l'ActivityList).
static tinfl_decompressor hotDec;
static uint32_t hotProgresDevs[HOT_PROGRES_MAX];
static uint8_t hotProgresNb = 0, hotProgresEnvoyes = 0;
static uint32_t hotProgresVu = 0, hotProgresDernier = 0;

/// Ids des appareils (Roles[].DeviceId-) de l'activite `id`, lus dans l'ActivityList que le hub
/// sert a la telecommande (deflate brut en memoire, decompresse le temps de la lecture).
static uint8_t hotAppareilsActivite(const char *id, uint32_t *out, uint8_t cap) {
  const ResEntry *r = resTrouver("ActivityList");
  if (r == nullptr || !r->pret || r->rawLen == 0) return 0;
  uint8_t *j = static_cast<uint8_t *>(malloc(r->rawLen + 1));
  if (j == nullptr) return 0;
  tinfl_decompressor &dec = hotDec;
  tinfl_init(&dec);
  size_t entree = r->defLen, n = r->rawLen;
  // flux deflate non final (vide avec Z_SYNC_FLUSH) : NEEDS_MORE_INPUT une fois tout sorti
  tinfl_decompress(&dec, r->def, &entree, j, j, &n, TINFL_FLAG_USING_NON_WRAPPING_OUTPUT_BUF);
  j[n] = 0;
  const char *t = reinterpret_cast<const char *>(j);
  char motif[32];
  snprintf(motif, sizeof(motif), "\"Id-\":%s", id);
  uint8_t nb = 0;
  // l'objet activite qui porte cet Id- : on remonte a son « { » (meme profondeur) puis on
  // parcourt jusqu'a sa fin en relevant les DeviceId- de son tableau Roles
  const char *m = strstr(t, motif);
  while (m && isdigit(static_cast<unsigned char>(m[strlen(motif)]))) m = strstr(m + 1, motif);
  if (m) {
    int prof = 0;
    const char *debut = nullptr;
    for (const char *q = m; q >= t; --q) {
      if (*q == '}' || *q == ']') ++prof;
      else if ((*q == '{' || *q == '[') && prof-- == 0) { debut = *q == '{' ? q : nullptr; break; }
    }
    const char *roles = debut ? strstr(debut, "\"Roles\":[") : nullptr;
    // Roles doit appartenir a cet objet : fin de l'objet = accolade fermante de meme profondeur
    const char *fin = nullptr;
    if (debut) {
      int p = 0;
      bool chaine = false;
      for (const char *q = debut; *q; ++q) {
        if (chaine) { if (*q == '\\' && q[1]) ++q; else if (*q == '"') chaine = false; continue; }
        if (*q == '"') chaine = true;
        else if (*q == '{' || *q == '[') ++p;
        else if ((*q == '}' || *q == ']') && --p == 0) { fin = q; break; }
      }
    }
    if (roles && fin && roles < fin) {
      const char *q = roles + 9;
      int p = 1;
      for (; *q && q < fin && p > 0; ++q) {
        if (*q == '[' || *q == '{') ++p;
        else if (*q == ']' || *q == '}') --p;
        else if (strncmp(q, "\"DeviceId-\":", 12) == 0 && nb < cap) {
          const char *v = q + 12;
          while (*v == ' ' || *v == '"') ++v;
          const uint32_t d = static_cast<uint32_t>(strtoul(v, nullptr, 10));
          bool deja = false;
          for (uint8_t k = 0; k < nb; ++k) deja = deja || out[k] == d;
          if (d && !deja) out[nb++] = d;
        }
      }
    }
  }
  free(j);
  return nb;
}

// Synchro demandee par Home Assistant : comme le hub d'origine quand l'appli mobile lance une
// synchro, deux connect.stateDigest?notify (luadraws/appscommon/harmony.lua, resyncNotifyCallback
// puis handleSyncStatus) : syncStatus 1 (« synchro en cours », la telecommande passe son etat
// local a 1), puis syncStatus 0 ; avec l'etat local a 1 et 0 annonce, elle lance
// resync("manual"), la meme synchro que depuis son menu (code 304 accepte en manuel).
// sleepTimerId -1 obligatoire : sinon handleSleepTimer interroge un minuteur inexistant.
// 0 = rien, 1 = annoncer « en cours », 2 = annoncer la fin.
static volatile uint8_t hotSyncEtape = 0;
static uint32_t hotDemSyncDepuis = 0;
#ifndef HARMONIE_SYNC_PAUSE_MS
#define HARMONIE_SYNC_PAUSE_MS 2000
#endif
static void hotSyncDemander() { hotDemSyncDepuis = millis(); hotSyncEtape = 1; }
static bool hotSyncAvancer() {
  if (hotSyncEtape == 0 || aqNb > 0 || hotOut.actif()) return false;
  if (hotSyncEtape == 2 && millis() - hotDemSyncDepuis < HARMONIE_SYNC_PAUSE_MS) return false;
  const unsigned statut = hotSyncEtape == 1 ? 1u : 0u;
  // charge courte : la notification entiere doit tenir en 16 trames (index de fragment sur 4 bits) ;
  // errorCode inutile (hbus.lua, notifyAll : tostring(nil) sans erreur)
  char d[200];
  snprintf(d, sizeof(d),
           "{\"result\":\"{\\\"syncStatus\\\":%u,\\\"isSetupComplete\\\":true,"
           "\\\"sleepTimerId\\\":-1,\\\"activityId\\\":\\\"%s\\\",\\\"activityStatus\\\":%u}\"}",
           statut, hotActId, static_cast<unsigned>(hotActStatut));
  hotEmettreNotif("connect.stateDigest?notify", d);
  Serial.print(F("{\"event\":\"HUB_SYNC_NOTIFY\",\"syncStatus\":"));
  Serial.print(statut);
  Serial.println('}');
  hotSyncEtape = hotSyncEtape == 1 ? 2 : 0;
  hotDemSyncDepuis = millis();
  return true;
}

/// Fin de transition d'activite : envoie startActivityFinished quand la sortie est libre.
static void hotNotifAvancer() {
  hotActiviteAvancer();
  if (hotSyncAvancer()) return;
  // Progression du demarrage (harmony.engine?startActivity, une notification par appareil de
  // l'activite, comme le hub d'origine) : la telecommande affiche le nom de chaque appareil.
  if (hotProgresVu != hotActCompteur) {
    hotProgresVu = hotActCompteur;
    hotProgresEnvoyes = 0;
    hotProgresNb = hotActStatut == 1 ? hotAppareilsActivite(hotActId, hotProgresDevs, HOT_PROGRES_MAX) : 0;
    hotProgresDernier = millis();
    if (hotActStatut == 1) {
      Serial.print(F("{\"event\":\"HUB_APPAREILS\",\"activityId\":\""));
      Serial.print(hotActId);
      Serial.print(F("\",\"nb\":"));
      Serial.print(hotProgresNb);
      Serial.println('}');
    }
  }
  if (hotActStatut == 1 && hotProgresEnvoyes < hotProgresNb && aqNb == 0 && !hotOut.actif() &&
      millis() - hotProgresDernier >= 300) {
    char dp[200];
    snprintf(dp, sizeof(dp),
             "{\"errorCode\":\"200\",\"errorString\":\"OK\",\"result\":\"deviceId=%lu:done=%u:total=%u\"}",
             static_cast<unsigned long>(hotProgresDevs[hotProgresEnvoyes]),
             static_cast<unsigned>(hotProgresEnvoyes + 1), static_cast<unsigned>(hotProgresNb));
    hotProgresEnvoyes++;
    hotProgresDernier = millis();
    hotEmettreNotif("harmony.engine?startActivity", dp);
    return;
  }
  if (!hotNotifPrete || aqNb > 0 || hotOut.actif() || millis() - hotNotifDepuis < 150) return;
  hotNotifPrete = false;
  char d[160];
  snprintf(d, sizeof(d),
           "{\"errorCode\":\"200\",\"errorString\":\"OK\",\"result\":\"activityId=%s:errorCode=200:errorString=OK\"}",
           hotNotifId);
  hotEmettreNotif("harmony.engine?startActivityFinished", d);
}

/// Approvisionne la file d'ACK depuis l'objet HOT en cours d'emission (reponses longues).
/// Appelee par aqRemplir() : une trame de plus a chaque echange radio, sans saturer la file.
static void aqPomper() {
  static constexpr uint8_t NIVEAU = 6;     // trames d'avance au plus : borne la latence apres un nouvel objet
  uint8_t t[32];
  const uint8_t adr = static_cast<uint8_t>(hpAdresse & 0xFF);
  hotNotifAvancer();
  RES_VERROU();
  const uint32_t ms = millis();
  const uint32_t abandons = hotOut.abandons();
  hotOut.tic(ms);
  while (hotOut.actif() && aqNb < NIVEAU && hotOut.suivante(adr, t, ms)) aqAjouterOctets(t, 32);
  const bool abandon = hotOut.abandons() != abandons;
  RES_DEVERROU();
  if (abandon)
    Serial.println(F("{\"event\":\"HOT_ERREUR\",\"raison\":\"reponse longue abandonnee : plus d'accuse de la telecommande\"}"));
}

static void hotTraiterObjet() {
  size_t i = 0;
  uint32_t ack, lg, ver, crc, type, compteur = 0;
  if (!hotLireVarint(hotBuf, hotLong, i, ack) || !hotLireVarint(hotBuf, hotLong, i, lg) ||
      !hotLireVarint(hotBuf, hotLong, i, ver) || !hotLireVarint(hotBuf, hotLong, i, crc) ||
      !hotLireVarint(hotBuf, hotLong, i, type)) return;
  if (ver > 512 && !hotLireVarint(hotBuf, hotLong, i, compteur)) return;
  if (i + lg > hotLong) {
    Serial.println(F("{\"event\":\"HOT_ERREUR\",\"raison\":\"objet tronque\"}"));
    return;
  }
  const bool estReponse = (type & 0x80) != 0;   // reponse a une notification du hub
  // Objets de type 0 : 1 ou 2 octets bruts (pas de zlib ; CRC verifie sur ces octets), emis
  // en mode hub (« surface ») et repetes jusqu'a obtenir une reponse. Sans reponse, la
  // telecommande ne passe pas a l'objet suivant (ex. connect.statedigest apres setup.sync).
  // Ce sont les requetes hbus « optimisees » de la telecommande (hal, hot_hbus_optimized.c) :
  // 1er octet = 0..3 control.button?press/hold/release/fire, 4 connect.statedigest?get,
  // 5 harmony.engine?getEventQueueCount. Reponse : type 0x80, meme compteur, charge brute
  // 0x80 suivie du JSON de "data" (json_loadb cote hal) ; 0x81 = erreur.
  if (type == 0 && lg <= 16) {
    Serial.print(F("{\"event\":\"HUB_BRUT\",\"compteur\":"));
    Serial.print(compteur);
    Serial.print(F(",\"hex\":\""));
    for (size_t q = 0; q < lg; ++q) {
      if (hotBuf[i + q] < 16) Serial.print('0');
      Serial.print(hotBuf[i + q], HEX);
    }
    Serial.println(F("\"}"));
    static uint8_t rep[384];
    const char *j = "{}";
    if (hotBuf[i] == 4) j = hotDigest();
    // luadraws (hops/init.lua, rappel « suspend ») ne se met en veille que si result.count == 0 :
    // sans "count", nil ~= 0 et l'ecran reste allume sur le socle (« Queued up Events »).
    else if (hotBuf[i] == 5) j = "{\"count\":0}";
    else if (hotBuf[i] <= 3) harmony_on_brut(hotBuf + i, lg);
    else harmony_on_diag("brut inconnu", hotBuf + i, lg);
    const size_t nj = strnlen(j, sizeof(rep) - 2);
    rep[0] = 0x80;
    memcpy(rep + 1, j, nj);
    Serial.print(F("{\"event\":\"HUB_BRUT_REP\",\"json\":"));
    Serial.print(j);
    Serial.println(F("}"));
    hotEmettreCharge(type, compteur, rep, nj + 1);
    return;
  }
  // decompresseur partage (hotDec) : tinfl_decompress_mem_to_mem le placerait sur la
  // pile (~11 Ko) et ferait deborder la pile de loopTask (8 Ko)
  tinfl_decompressor &dec = hotDec;
  tinfl_init(&dec);
  size_t entree = lg, n = HOT_JSON_MAX - 1;
  const tinfl_status st = tinfl_decompress(&dec, hotBuf + i, &entree, hotJson, hotJson, &n,
                                           TINFL_FLAG_PARSE_ZLIB_HEADER |
                                           TINFL_FLAG_USING_NON_WRAPPING_OUTPUT_BUF);
  if (st != TINFL_STATUS_DONE) {
    // releve brut pour analyse sur le Mac (tools/Hub/decoder_trace.py)
    harmony_on_diag("objet illisible (zlib)", hotBuf, hotLong);
    Serial.print(F("{\"event\":\"HOT_ERREUR\",\"raison\":\"zlib\",\"statut\":"));
    Serial.print(static_cast<int>(st));
    Serial.print(F(",\"lg\":"));
    Serial.print(static_cast<unsigned long>(lg));
    Serial.print(F(",\"recu\":"));
    Serial.print(static_cast<unsigned long>(hotLong));
    Serial.print(F(",\"doublons\":"));
    Serial.print(hotDoublons);
    Serial.print(F(",\"hex\":\""));
    for (size_t q = 0; q < hotLong && q < 900; ++q) {
      if (hotBuf[q] < 16) Serial.print('0');
      Serial.print(hotBuf[q], HEX);
    }
    Serial.println(F("\"}"));
    return;
  }
  const size_t nj = hotFinJson(hotJson, n);
  // Reponse de la telecommande a un objet spontane du hub (notification) : rien a repondre.
  if (estReponse) {
    Serial.print(F("{\"event\":\"HUB_REPONSE_RECUE\",\"type\":"));
    Serial.print(type);
    Serial.print(F(",\"compteur\":"));
    Serial.print(compteur);
    Serial.print(F(",\"json\":\""));
    for (size_t q = 0; q < n && q < 200; ++q)
      Serial.print(hotJson[q] == '"' ? '\'' : (hotJson[q] < 32 ? '.' : static_cast<char>(hotJson[q])));
    Serial.println(F("\"}"));
    return;
  }

  harmony_on_diag("requete", hotJson, n);
  // id brut (nombre ou true) pour le recopier tel quel dans la reponse
  char idBrut[16] = "null";
  for (size_t k = 0; nj && k + 5 < nj; ++k) {
    if (memcmp(hotJson + k, "\"id\":", 5) == 0) {
      size_t d = k + 5, f = d;
      while (f < nj && hotJson[f] != ',' && hotJson[f] != '}' && f - d < sizeof(idBrut) - 1) ++f;
      memcpy(idBrut, hotJson + d, f - d);
      idBrut[f - d] = '\0';
      break;
    }
  }
  // getProvisionInfo : la telecommande demande si ce hub est en « mode hub ».
  static const char CLE_PROV[] = "getProvisionInfo";
  static char prov[300];
  const char *donnees = "{}";
  bool provisionRepondu = false;
  if (nj && memmem(hotJson, nj, CLE_PROV, sizeof(CLE_PROV) - 1) &&
      hotProvisionJson(prov, sizeof(prov), HOT_PROVISION_DEFAUT) > 0) {
    donnees = prov;
    provisionRepondu = true;
  }
  // Ressources (proxy.resource?get / ?put) : reponse longue, envoyee au fil des echanges radio.
  RES_VERROU();
  const bool estRessource = nj && resTraiter(hotJson, nj, idBrut, type, compteur, hotSeqDistant);
  if (estRessource) hotSyncDepuis = millis() | 1;
  RES_DEVERROU();
  if (estRessource) {
    aqVider();                                  // une nouvelle requete remplace toute sortie en cours
    aqPomper();
    Serial.print(F("{\"event\":\"HUB_RES\",\"action\":\""));
    Serial.print(resDerniereAction);
    Serial.print(F("\",\"trames\":"));
    Serial.print(static_cast<unsigned long>(hotOut.trames()));
    Serial.print(F(",\"requete\":\""));
    for (size_t q = 0; q < nj && q < 220; ++q)   // pour savoir quelle ressource est demandee
      Serial.print(hotJson[q] == '"' ? '\'' : static_cast<char>(hotJson[q]));
    Serial.println(F("\"}"));
    return;
  }
  // Écran « Synchroniser » de la télécommande (luadraws/appscommon/syncwifi.lua, firmware 4.15.330) :
  //  1. hot.1.wifi.status : il faut data.wlan.ssid non vide et un serveur data.servers.* dont
  //     l'adresse differe de la passerelle, avec http ; sinon l'ecran reste sur « Verification
  //     du logiciel » (next(nil) sur data.servers) ou affiche l'echec de verification ;
  //  2. setup.firmware?check : remote.data.status == 0 et hub.data.status == 0 (« a jour ») ;
  //  3. hot.1.setup.sync : data.errorCode == "200", puis la telecommande demande ses ressources.
  if (!provisionRepondu && nj) {
    static const char CLE_WIFI[] = "\"wifi.status\"";
    static const char CLE_FW[] = "setup.firmware?check";
    static const char CLE_SYNC[] = "\"setup.sync\"";
    static const char CLE_DIGEST[] = "connect.statedigest?get";
    static const char CLE_ACT[] = "activityengine?runactivity";
    static const char CLE_HEURE[] = "engine?getTime";
    static const char CLE_CHAINE[] = "engine?changeChannel";
    static const char CLE_BTHID[] = "bthid.report";
    static const char CLE_BTSET[] = "getbtsettings";
    static char btRep[200];
    if (memmem(hotJson, nj, CLE_BTHID, sizeof(CLE_BTHID) - 1)) {
      // le trackpad attend la reponse avant d'envoyer le rapport suivant (cursorReport)
      harmony_on_bthid(hotJson + nj, n - nj, hotJson, nj);
    } else if (memmem(hotJson, nj, CLE_BTSET, sizeof(CLE_BTSET) - 1)) {
      if (harmony_bt_adresses(btRep, sizeof(btRep)) > 0) donnees = btRep;
      Serial.print(F("{\"event\":\"HUB_BTSETTINGS\",\"data\":"));
      Serial.print(donnees);
      Serial.println(F("}"));
    } else if (memmem(hotJson, nj, CLE_CHAINE, sizeof(CLE_CHAINE) - 1)) {
      // favori choisi (page Favoris) : Home Assistant joue l'action (harmony_on_cmd) ;
      // sans errorCode 200 la telecommande ne confirme pas (changeChannelCallback)
      donnees = "{\"errorCode\":\"200\",\"errorString\":\"OK\"}";
    } else if (memmem(hotJson, nj, CLE_HEURE, sizeof(CLE_HEURE) - 1)) {
      donnees = hotHeure();
      Serial.print(F("{\"event\":\"HUB_HEURE\",\"rep\":"));
      Serial.print(donnees);
      Serial.println(F("}"));
    } else if (memmem(hotJson, nj, CLE_ACT, sizeof(CLE_ACT) - 1)) {
      // {"activityId":"54050008", "args":{"rule":"start"|"end"}}
      char id[16] = "-1";
      static const char CLE_ID[] = "\"activityId\":\"";
      const char *p = static_cast<const char *>(memmem(hotJson, nj, CLE_ID, sizeof(CLE_ID) - 1));
      if (p) {
        p += sizeof(CLE_ID) - 1;
        size_t k = 0;
        while (p + k < reinterpret_cast<const char *>(hotJson) + nj && p[k] != '"' && k < sizeof(id) - 1) { id[k] = p[k]; ++k; }
        id[k] = '\0';
      }
      const bool fin = memmem(hotJson, nj, "\"rule\":\"end\"", 12) || strcmp(id, "-1") == 0;
      hotActiviteDemandee(id, !fin);
      donnees = "{\"errorCode\":\"200\"}";
    } else if (memmem(hotJson, nj, CLE_WIFI, sizeof(CLE_WIFI) - 1)) {
      donnees = "{\"wlan\":{\"ssid\":\"harmonie\",\"status\":\"connected\",\"gateway\":\"192.168.1.1\"},"
                "\"servers\":{\"harmonie\":{\"address\":\"192.168.1.2\",\"http\":true,\"https\":true}}}";
    } else if (memmem(hotJson, nj, CLE_FW, sizeof(CLE_FW) - 1)) {
      donnees = "{\"errorCode\":\"200\",\"status\":0,\"remote\":{\"data\":{\"status\":0}},"
                "\"hub\":{\"data\":{\"status\":0}}}";
    } else if (memmem(hotJson, nj, CLE_SYNC, sizeof(CLE_SYNC) - 1)) {
      hotSyncDepuis = millis() | 1;
      donnees = "{\"errorCode\":\"200\"}";
    } else if (memmem(hotJson, nj, CLE_DIGEST, sizeof(CLE_DIGEST) - 1)) {
      // Etat du hub (luadraws/juniper/resync.lua, checkStateVersion puis performResync) :
      // stateVersion obligatoire avec errorCode 200 ; isSetupComplete vrai, sinon pas de synchro ;
      // syncProvision exige le meme accountId et discoveryServer que la telecommande et mode == 3 ;
      // syncFirmware exige le meme numero majeur de logiciel (4.x).
      // La version change a chaque chargement de ressources : la telecommande retelecharge.
      donnees = hotDigest();
    }
  }
  hotRepondre(idBrut, type, compteur, donnees);
  if (nj && memmem(hotJson, nj, "bthid.report", 12)) return;   // jusqu'a ~20 par seconde
  if (provisionRepondu) {
    Serial.println(F("{\"event\":\"HUB_PROVISION\",\"mode\":3,\"info\":\"getProvisionInfo servi\"}"));
  }

  Serial.print(F("{\"event\":\"HUB_CMD\",\"type\":"));
  Serial.print(type);
  Serial.print(F(",\"compteur\":"));
  Serial.print(compteur);
  Serial.print(F(",\"json\":"));
  Serial.write(hotJson, nj ? nj : 2);
  if (nj && nj < n) {                       // donnees binaires (code IR)
    Serial.print(F(",\"binaire_hex\":\""));
    hpHex(hotJson + nj, static_cast<uint8_t>((n - nj) > 255 ? 255 : (n - nj)));
    Serial.print('"');
  }
  Serial.println('}');
  harmony_on_cmd(hotJson, nj);

  // Emission IR apres la reponse (la reponse part deja dans l'ACK suivant)
  static const char CLE_IR[] = "\"cmd\":\"/ir/ir_send\"";
  static const char CLE_ON[] = "\"enable\":true";
  if (nj && nj < n && memmem(hotJson, nj, CLE_IR, sizeof(CLE_IR) - 1) &&
      memmem(hotJson, nj, CLE_ON, sizeof(CLE_ON) - 1)) {
    hotEmettreIR(hotJson + nj, n - nj);
  }
}


// --- Emission infrarouge des commandes /ir/ir_send -------------------------
// Donnees binaires (firmware telecommande, irmanager.lua) :
//   [2..4] periode de la porteuse en ns (big-endian), [8] nombre d'emissions,
//   [16..17] nombre de durees, puis durees 16 bits : bit 15 = impulsion,
//   sinon silence, valeur en microsecondes.
static uint16_t irBrut[320];

static void hotEmettreIR(const uint8_t *b, size_t n) {
  if (n < 18) return;
  const uint32_t periode = (static_cast<uint32_t>(b[2]) << 16) | (b[3] << 8) | b[4];
  const uint8_t emissions = b[8] ? b[8] : 1;
  const uint16_t nb = static_cast<uint16_t>((b[16] << 8) | b[17]);
  if (periode == 0 || 18 + 2u * nb > n) return;
  const uint16_t khz = static_cast<uint16_t>((1000000UL + periode / 2) / periode);

  // sendRaw attend impulsion, silence, impulsion... : fusion des durees de meme type
  uint16_t k = 0;
  bool impulsion = true;
  uint32_t cumul = 0;
  for (uint16_t i = 0; i < nb; ++i) {
    const uint16_t v = static_cast<uint16_t>((b[18 + 2 * i] << 8) | b[19 + 2 * i]);
    const bool m = v & 0x8000;
    const uint32_t us = v & 0x7FFF;
    if (i == 0 && !m) continue;                        // silence initial ignore
    if (m == impulsion) { cumul += us; continue; }
    if (k < sizeof(irBrut) / 2) irBrut[k++] = cumul > 65535 ? 65535 : cumul;
    impulsion = m;
    cumul = us;
  }
  if (k < sizeof(irBrut) / 2) irBrut[k++] = cumul > 65535 ? 65535 : cumul;

  harmony_on_ir(irBrut, k, khz, emissions);
  Serial.print(F("{\"event\":\"IR_EMIS\",\"khz\":"));
  Serial.print(khz);
  Serial.print(F(",\"durees\":"));
  Serial.print(k);
  Serial.print(F(",\"emissions\":"));
  Serial.print(emissions);
  Serial.println('}');
}

/// Trame marquee 0x10 : fin de l'objet, ou seulement fin de fenetre s'il en manque.
static void hotFinTrame() {
  if (hotTotal && hotLong < hotTotal) {
    uint8_t t[32];
    memset(t, 0, sizeof(t));
    t[1] = 0x12;
    t[2] = static_cast<uint8_t>(hpAdresse & 0xFF);
    t[3] = static_cast<uint8_t>(0x50 | (hotAccuses++ & 0x0F));
    hotVarint(t + 4, hotSeqFen);
    uint8_t s = 0;
    for (uint8_t i = 0; i < 31; ++i) s = static_cast<uint8_t>(s - t[i]);
    t[31] = s;
    aqAjouterOctets(t, 32);
    hotFenAttendue = true;
    Serial.print(F("{\"event\":\"HOT_FENETRE_RECUE\",\"seq\":"));
    Serial.print(hotSeqFen);
    Serial.print(F(",\"recu\":"));
    Serial.print(static_cast<unsigned long>(hotLong));
    Serial.print(F(",\"total\":"));
    Serial.print(static_cast<unsigned long>(hotTotal));
    Serial.println('}');
    return;
  }
  hotEnCours = false;
  // La reponse doit accuser le numero de la DERNIERE fenetre recue (celui de l'en-tete 0x20
  // pour un objet d'une seule fenetre, comme avant).
  hotSeqDistant = hotSeqFen;
  hotTraiterObjet();
}

/// Appelee pour chaque trame recue une fois la telecommande appairee.
static void hotRecevoir(uint8_t pipe, const uint8_t *p, uint8_t n) {
  if (pipe == 0 || n != 32 || (p[1] & 0x1F) != 0x12 || !hotTamponsPrets()) return;
  const uint8_t h = p[3];
  if ((h & 0xE0) == 0x20) {
    // premier fragment : une reemission du meme debut (ACK perdu) ne doit pas tout relancer
    if (hotEnCours && hotLong == 27 && hotSeqDistant == (h & 0x0F) && memcmp(hotBuf, p + 4, 27) == 0) {
      ++hotDoublons;
      return;
    }
    hotLong = 0;
    hotEnCours = true;
    hotSeqDistant = h & 0x0F;
    hotIdxAttendu = 0;
    hotSeqFen = h & 0x0F;
    hotFenAttendue = false;
    hotTotal = 0;
    {
      size_t ie = 0;
      uint32_t v[6] = {0, 0, 0, 0, 0, 0};
      bool ok = true;
      for (uint8_t q = 0; q < 5 && ok; ++q) ok = hotLireVarint(p + 4, 27, ie, v[q]);
      if (ok && v[2] > 512) ok = hotLireVarint(p + 4, 27, ie, v[5]);
      if (ok) { hotEntete = ie; hotTotal = ie + v[1]; }
    }
  } else if ((h & 0xE0) == 0x40 && hotEnCours && hotTotal && hotLong < hotTotal &&
             !hotOut.enAttente()) {
    // debut d'une fenetre suivante de l'objet en cours de reception
    size_t ia = 0;
    uint32_t ackDist = 0, pos = 0;
    if (!hotLireVarint(p + 4, 27, ia, ackDist) || !hotLireVarint(p + 4, 27, ia, pos) ||
        hotEntete + pos + (27 - ia) > HOT_MAX) {
      hotEnCours = false;
      Serial.println(F("{\"event\":\"HOT_ERREUR\",\"raison\":\"fenetre illisible\"}"));
      return;
    }
    hotLong = hotEntete + pos;
    memcpy(hotBuf + hotLong, p + 4 + ia, 27 - ia);
    hotLong += 27 - ia;
    hotSeqFen = h & 0x0F;
    hotIdxAttendu = 0;
    hotFenAttendue = false;
    if (h & 0x10) hotFinTrame();
    return;
  } else if ((h & 0xE0) == 0x40) {
    // Accuse de la telecommande (reponse a un paquet marque 0x10) : debloque la fenetre suivante
    const bool attendait = hotOut.enAttente();
    size_t ia = 0;
    uint32_t ackFen = 0;
    hotLireVarint(p + 4, 27, ia, ackFen);
    if (attendait) {
      if (!hotOut.accuse(ackFen, millis())) {
        Serial.print(F("{\"event\":\"HOT_FENETRE_REFUSEE\",\"ack\":"));
        Serial.print(ackFen);
        Serial.print(F(",\"renvois\":"));
        Serial.print(static_cast<unsigned long>(hotOut.renvois()));
        Serial.println('}');
      }
      return;                  // accuses de fenetre : pas de journal (un toutes les 8 trames)
    }
    Serial.print(F("{\"event\":\"HOT_PKTACK\",\"renvois\":"));
    Serial.print(static_cast<unsigned long>(hotOut.renvois()));
    Serial.print(F(",\"t\":"));
    Serial.print(millis());
    Serial.print(F(",\"restantes\":"));
    Serial.print(static_cast<unsigned long>(hotOut.restantes()));
    Serial.print(F(",\"trames\":"));
    Serial.print(static_cast<unsigned long>(hotOut.trames()));
    Serial.print(F(",\"hex\":\""));
    for (uint8_t i = 0; i < 16; ++i) { if (p[i] < 16) Serial.print('0'); Serial.print(p[i], HEX); }
    Serial.println(F("\"}"));
    return;
  } else if ((h & 0xE0) != 0x60 || !hotEnCours) {
    return;
  } else {
    // fragment de suite : son index (4 bits) doit etre celui attendu. Une trame reemise parce
    // que son ACK s'est perdu porte l'index precedent : on l'ignore au lieu de la recoller.
    const uint8_t idx = h & 0x0F;
    if (idx == static_cast<uint8_t>((hotIdxAttendu - 1) & 0x0F)) {
      ++hotDoublons;
      return;
    }
    if (idx != hotIdxAttendu) {
      Serial.print(F("{\"event\":\"HOT_ERREUR\",\"raison\":\"fragment manquant\",\"attendu\":"));
      Serial.print(hotIdxAttendu);
      Serial.print(F(",\"recu\":"));
      Serial.print(idx);
      Serial.println('}');
      hotEnCours = false;
      return;
    }
    hotIdxAttendu = static_cast<uint8_t>((hotIdxAttendu + 1) & 0x0F);
  }
  if (hotLong + 27 <= HOT_MAX) {
    memcpy(hotBuf + hotLong, p + 4, 27);
    hotLong += 27;
  } else {
    hotEnCours = false;
    Serial.println(F("{\"event\":\"HOT_ERREUR\",\"raison\":\"objet entrant trop long\"}"));
    return;
  }
  if (h & 0x10) hotFinTrame();
}

// --- Liaison memorisee ----------------------------------------------------
static void hotMemoriserLiaison(uint64_t adresse, uint8_t canal) {
  Preferences pr;
  pr.begin("harmonie", false);
  if (pr.getULong64("adresse", 0) == adresse && pr.getUChar("canal", 0) == canal) {
    pr.end();
    return;                     // deja memorisee : pas d'ecriture flash inutile
  }
  pr.putULong64("adresse", adresse);
  pr.putUChar("canal", canal);
  pr.end();
}

/// Au demarrage : reprend la liaison memorisee, si elle existe.
static void hotReprendreLiaison() {
  Preferences pr;
  pr.begin("harmonie", true);
  const uint64_t a = pr.getULong64("adresse", 0);
  const uint8_t c = pr.getUChar("canal", 0);
  pr.end();
  if (a == 0 || c == 0) {
    // rien de memorise (ex. apres un flash) : adresse d'appairage par defaut et
    // balayage des canaux jusqu'a entendre la telecommande
    startHubLink(nullptr, false);
    Serial.println(F("{\"event\":\"HUBLINK_RECHERCHE\",\"info\":\"balayage des canaux\"}"));
    return;
  }
  char arg[40];
  snprintf(arg, sizeof(arg), "0x%010llX,%u", static_cast<unsigned long long>(a), c);
  startHubLink(arg);
}
#endif  // HARMONIE_CORE_CONTEXT
