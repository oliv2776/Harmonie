// Service de ressources du hub : repond a `proxy.resource?get` / `?put` de la telecommande.
// Specification : Documentation/RF/PROTOCOLE-RESSOURCES-HOT.md (a lire avant de modifier).
//
// Pas de dependance a Arduino : teste sur PC (esphome/tests/test_resources.cpp).
//
// Principe :
//  * Home Assistant fournit chaque ressource DEJA COMPRESSEE (deflate brut, vide avec
//    Z_SYNC_FLUSH, donc aligne sur l'octet) avec la longueur et l'Adler-32 de la version
//    non compressee. L'ESP32 n'a ni la memoire ni le temps de compresser 100 Ko.
//  * Le hub assemble la reponse sans copie : en-tete zlib + bloc « stocke » (debut du
//    JSON de reponse) + flux deflate de la ressource + bloc « stocke » final + Adler-32.
//    L'Adler-32 du tout est calcule par combinaison, sans relire la ressource.
//  * etag identique a celui de la telecommande -> reponse "304" de quelques octets.
#pragma once
#include <stdio.h>
#include <stdlib.h>
#include "hot_wire.h"

// Verrou : la table est lue par la tache radio et ecrite par la tache principale (API).
// Sur ESP32 hot_core.h definit ces macros avec un semaphore ; sur PC elles sont vides.
#ifndef RES_VERROU
#define RES_VERROU()
#define RES_DEVERROU()
#endif

// Stockage des flux deflate : en flash sur ESP32 (res_flash.h, inclus avant ce fichier, definit
// RES_STOCKAGE), en RAM sinon (tests sur PC).
#ifndef RES_STOCKAGE
static uint8_t *resStockAllouer(uint32_t n, bool &flash) { flash = false; return static_cast<uint8_t *>(malloc(n)); }
static bool resStockEcrire(uint8_t *p, bool, uint32_t off, const uint8_t *d, uint32_t n) { memcpy(p + off, d, n); return true; }
static void resStockLiberer(uint8_t *p, bool) { free(p); }
static void resStockToutLiberer() {}
#endif

#ifndef HARMONIE_RES_MAX
#define HARMONIE_RES_MAX 48   // 8 ressources + 2 PNG par image perso (activités, fond, logos des touches d écran)
#endif

struct ResEntry {
  char name[24];
  char etag[48];
  char hetag[48];
  uint32_t maxAge;
  uint8_t *def;          // flux deflate brut (non final, vide avec Z_SYNC_FLUSH), en flash ou en RAM
  bool enFlash;          // `def` pointe dans la partition projetee (res_flash.h)
  uint32_t defLen;
  uint32_t rawLen;       // longueur du JSON non compresse
  uint32_t adler;        // Adler-32 du JSON non compresse
  uint32_t recu;         // octets de `def` deja recus (envoi en morceaux)
  bool utilise;
  bool pret;             // complet : seules les ressources pretes sont servies
  bool distantPlusRecent;  // la telecommande a envoye un `put` que le hub n'a pas pu conserver
};
static ResEntry resTable[HARMONIE_RES_MAX];
static HotOutbox hotOut;   // emission en cours : pointe dans resTable, donc protege contre le remplacement

static ResEntry *resTrouver(const char *name) {
  for (auto &e : resTable)
    if (e.utilise && strcmp(e.name, name) == 0) return &e;
  return nullptr;
}

static void resLiberer(ResEntry &e) {
  if (e.def) resStockLiberer(e.def, e.enFlash);
  memset(&e, 0, sizeof(e));
}

static void resToutEffacer() {
  for (auto &e : resTable) resLiberer(e);
  resStockToutLiberer();
}

/// Debut d'un envoi : reserve la memoire. Faux si la table ou la memoire manque.
static bool resDebut(const char *name, const char *etag, const char *hetag, uint32_t maxAge,
                     uint32_t defLen, uint32_t rawLen, uint32_t adler) {
  if (!name || !*name || strlen(name) >= sizeof(ResEntry::name) || !etag ||
      strlen(etag) >= sizeof(ResEntry::etag) || !hetag || strlen(hetag) >= sizeof(ResEntry::hetag) ||
      defLen == 0 || defLen > 262144)
    return false;
  if (hotOut.actif()) return false;                  // la reponse en cours lit une ressource : on reessaie
  ResEntry *e = resTrouver(name);
  if (e) {
    resLiberer(*e);
  } else {
    for (auto &x : resTable)
      if (!x.utilise) { e = &x; break; }
    if (!e) return false;
  }
  bool flash = false;
  uint8_t *m = resStockAllouer(defLen, flash);
  if (!m) return false;
  memset(e, 0, sizeof(*e));
  e->enFlash = flash;
  strcpy(e->name, name); strcpy(e->etag, etag); strcpy(e->hetag, hetag);
  e->maxAge = maxAge; e->def = m; e->defLen = defLen; e->rawLen = rawLen; e->adler = adler;
  e->utilise = true;
  return true;
}

/// Morceau de `def` a la position `off` : l'ordre est libre, le total est verifie a la fin.
static bool resMorceau(const char *name, uint32_t off, const uint8_t *d, uint32_t n) {
  ResEntry *e = resTrouver(name);
  if (!e || e->pret || off > e->defLen || n > e->defLen - off) return false;
  if (!resStockEcrire(e->def, e->enFlash, off, d, n)) return false;
  e->recu += n;
  return true;
}

/// Fin d'un envoi : la ressource n'est servie que si tous les octets sont la.
static bool resFin(const char *name) {
  ResEntry *e = resTrouver(name);
  if (!e || e->recu != e->defLen) return false;
  e->pret = true;
  e->distantPlusRecent = false;
  return true;
}

/// Decode du base64 (standard, '=' facultatifs) ; retourne la longueur, ou -1 si invalide / trop long.
static int resBase64(const char *in, uint8_t *out, size_t cap) {
  uint32_t acc = 0; int bits = 0; size_t n = 0;
  for (const char *p = in; *p && *p != '='; ++p) {
    int v;
    const char c = *p;
    if (c >= 'A' && c <= 'Z') v = c - 'A';
    else if (c >= 'a' && c <= 'z') v = c - 'a' + 26;
    else if (c >= '0' && c <= '9') v = c - '0' + 52;
    else if (c == '+') v = 62;
    else if (c == '/') v = 63;
    else return -1;
    acc = (acc << 6) | v; bits += 6;
    if (bits >= 8) {
      bits -= 8;
      if (n >= cap) return -1;
      out[n++] = (acc >> bits) & 0xFF;
    }
  }
  return static_cast<int>(n);
}

// --- Analyse de la requete ---------------------------------------------------

/// Valeur de la chaine JSON "cle":"..." (`\/`, `\"` et `\\` decodes). Faux si absente.
static bool resChaineJson(const uint8_t *j, size_t n, const char *cle, char *out, size_t cap,
                          const char *ignorerPrefixe = nullptr) {
  char motif[40];
  const int m = snprintf(motif, sizeof(motif), "\"%s\"", cle);
  if (m <= 0 || static_cast<size_t>(m) >= sizeof(motif) || n < static_cast<size_t>(m)) return false;
  for (size_t i = 0; i + m <= n; ++i) {
    if (memcmp(j + i, motif, m) != 0) continue;
    size_t d = i + m;                                  // tolere les espaces autour des « : »
    while (d < n && (j[d] == ' ' || j[d] == '\t')) ++d;
    if (d >= n || j[d] != ':') continue;
    ++d;
    while (d < n && (j[d] == ' ' || j[d] == '\t')) ++d;
    if (d >= n || j[d] != '"') continue;
    ++d;
    size_t k = 0;
    for (size_t p = d; p < n; ++p) {
      char c = static_cast<char>(j[p]);
      if (c == '"') break;
      if (c == '\\' && p + 1 < n) c = static_cast<char>(j[++p]);
      if (k + 1 >= cap) return false;
      out[k++] = c;
    }
    out[k] = '\0';
    // occurrence suivante si celle-ci est a ignorer (ex. l'« uri » de la commande « proxy.… »)
    if (ignorerPrefixe && strncmp(out, ignorerPrefixe, strlen(ignorerPrefixe)) == 0) continue;
    return true;
  }
  return false;
}

static bool resContient(const uint8_t *j, size_t n, const char *motif) {
  const size_t m = strlen(motif);
  if (m == 0 || n < m) return false;
  for (size_t i = 0; i + m <= n; ++i)
    if (memcmp(j + i, motif, m) == 0) return true;
  return false;
}

/// « harmony://Account/42/MapList?x=1 » -> « MapList » ; « …/Remote/7/Settings » -> « Settings ».
static bool resNomDepuisUri(const char *uri, char *out, size_t cap) {
  if (strstr(uri, "HomeAutomationService/Config")) { snprintf(out, cap, "AutomationConfig"); return true; }
  const char *q = strchr(uri, '?');
  size_t fin = q ? static_cast<size_t>(q - uri) : strlen(uri);
  while (fin > 0 && uri[fin - 1] == '/') --fin;
  size_t deb = fin;
  while (deb > 0 && uri[deb - 1] != '/') --deb;
  if (fin == deb || fin - deb >= cap) return false;
  memcpy(out, uri + deb, fin - deb);
  out[fin - deb] = '\0';
  return true;
}

// --- Construction de la reponse ---------------------------------------------

struct ResTampon {
  uint8_t zhdr[2];
  uint8_t blocDebut[5];
  char debut[640];        // debut du JSON de reponse (jusqu'a « "resource": » si 200)
  uint8_t blocFin[5];
  char fin[8];
  uint8_t adler[4];
};
static ResTampon resTampon;
static char resDerniereAction[24];   // "get", "get304", "get404", "put" : pour les traces

/// Assemble le flux zlib : debut [+ ressource deflate] [+ fin] et arme l'emission.
static bool resAssembler(const char *debut, const ResEntry *r, const char *fin,
                         uint32_t ack, uint32_t type, uint32_t compteur) {
  ResTampon &t = resTampon;
  const size_t nd = strlen(debut), nf = fin ? strlen(fin) : 0;
  if (nd == 0 || nd >= sizeof(t.debut) || nf >= sizeof(t.fin)) return false;
  memcpy(t.debut, debut, nd);
  if (nf) memcpy(t.fin, fin, nf);
  t.zhdr[0] = 0x78; t.zhdr[1] = 0x01;
  const bool final_dans_debut = (r == nullptr && nf == 0);
  hwBlocStocke(t.blocDebut, static_cast<uint16_t>(nd), final_dans_debut);
  uint32_t adler = hwAdlerMaj(1, reinterpret_cast<const uint8_t *>(t.debut), nd);
  hotOut.reset();
  bool ok = hotOut.ajouter(t.zhdr, 2) && hotOut.ajouter(t.blocDebut, 5) &&
            hotOut.ajouter(reinterpret_cast<const uint8_t *>(t.debut), nd);
  if (r) {
    ok = ok && hotOut.ajouter(r->def, r->defLen);
    adler = hwAdlerCombine(adler, r->adler, r->rawLen);
  }
  if (nf) {
    hwBlocStocke(t.blocFin, static_cast<uint16_t>(nf), true);
    ok = ok && hotOut.ajouter(t.blocFin, 5) && hotOut.ajouter(reinterpret_cast<const uint8_t *>(t.fin), nf);
    adler = hwAdlerCombine(adler, hwAdlerMaj(1, reinterpret_cast<const uint8_t *>(t.fin), nf), nf);
  } else if (r) {
    // la ressource se termine par un bloc vide non final : on ferme le flux
    static const uint8_t blocVideFinal[5] = {0x01, 0x00, 0x00, 0xFF, 0xFF};
    ok = ok && hotOut.ajouter(blocVideFinal, 5);
  }
  t.adler[0] = adler >> 24; t.adler[1] = adler >> 16; t.adler[2] = adler >> 8; t.adler[3] = adler;
  ok = ok && hotOut.ajouter(t.adler, 4);
  if (!ok) { hotOut.reset(); return false; }
  hotOut.demarrer(ack, type, compteur);
  return true;
}

/// Reponse sans ressource : {"id":..,"code":200,"msg":"OK","data":{"code":"<code>", ...}}.
static bool resReponseCode(const char *idBrut, const char *code, const char *etag, const char *hetag,
                           uint32_t ack, uint32_t type, uint32_t compteur) {
  char j[420];
  int n = snprintf(j, sizeof(j), "{\"id\":%s,\"code\":200,\"msg\":\"OK\",\"data\":{\"code\":\"%s\"", idBrut, code);
  if (etag && *etag) n += snprintf(j + n, sizeof(j) - n, ",\"etag\":\"%s\"", etag);
  if (hetag && *hetag) n += snprintf(j + n, sizeof(j) - n, ",\"hetag\":\"%s\"", hetag);
  n += snprintf(j + n, sizeof(j) - n, "}}");
  if (n <= 0 || static_cast<size_t>(n) >= sizeof(j)) return false;
  return resAssembler(j, nullptr, nullptr, ack, type, compteur);
}

/// Ressource envoyee par la telecommande (proxy.resource?put), JSON complet de la requete.
/// Defini par l'hote (ESPHome : transmis a Home Assistant ; banc : rien).
static void harmony_on_put(const char *nom, const uint8_t *json, size_t n);

/// Traite une requete HOT. Vrai si c'etait une requete de ressource (la reponse est dans hotOut).
static bool resTraiter(const uint8_t *j, size_t nj, const char *idBrut, uint32_t type,
                       uint32_t compteur, uint32_t ack) {
  const bool get = resContient(j, nj, "proxy.resource?get");
  const bool put = resContient(j, nj, "proxy.resource?put");
  if (!get && !put && resContient(j, nj, "data.resource")) {
    // hot.1.data.resource {"file":"/data/resources/ActivityList.json"} : demande, apres un
    // proxy.resource?get 200, pour ActivityList, DeviceList, MapList et CapabilityList
    // (luaworks harmonywebservices/proxy/sync.lua, getResourceFromHub). Le hub d'origine lit
    // le fichier et l'envoie en BINAIRE : la reponse JSON est suivie des octets du fichier
    // (hal, libhal_file_read ; cote telecommande, tout ce qui suit le JSON est la charge).
    char fichier[96] = "";
    resChaineJson(j, nj, "file", fichier, sizeof(fichier));
    const char *base = strrchr(fichier, '/');
    base = base ? base + 1 : fichier;
    char nomF[sizeof(fichier)] = "";   // meme taille que la source : pas de troncature
    snprintf(nomF, sizeof(nomF), "%s", base);
    char *point = strstr(nomF, ".json");
    if (point) *point = '\0';
    ResEntry *e = resTrouver(nomF);
    char debut[64];
    snprintf(debut, sizeof(debut), "{\"id\":%s,\"code\":200,\"msg\":\"OK\",\"data\":{}}", idBrut);
    if (!e || !e->pret || !resAssembler(debut, e, "", ack, type, compteur)) {
      snprintf(resDerniereAction, sizeof(resDerniereAction), "fichier404");
      resReponseCode(idBrut, "404", nullptr, nullptr, ack, type, compteur);
      return true;
    }
    snprintf(resDerniereAction, sizeof(resDerniereAction), "fichier");
    return true;
  }
  if (!get && !put) return false;

  char uri[160] = "", nom[32] = "", etag[48] = "", hetag[48] = "";
  resChaineJson(j, nj, "uri", uri, sizeof(uri), "proxy.");
  resChaineJson(j, nj, "etag", etag, sizeof(etag));
  resChaineJson(j, nj, "hetag", hetag, sizeof(hetag));
  if (!resNomDepuisUri(uri, nom, sizeof(nom))) {
    snprintf(resDerniereAction, sizeof(resDerniereAction), "uri?");
    resReponseCode(idBrut, "400", nullptr, nullptr, ack, type, compteur);
    return true;
  }
  ResEntry *e = resTrouver(nom);

  if (put) {
    // Le hub ne conserve pas le contenu d'un `put` (objet entrant limite a ~1,5 Ko) : il
    // accepte (204) et SIGNALE que la telecommande a une version plus recente.
    snprintf(resDerniereAction, sizeof(resDerniereAction), "put");
    if (e) { e->distantPlusRecent = true; if (*etag && strlen(etag) < sizeof(e->etag)) strcpy(e->etag, etag); }
    harmony_on_put(nom, j, nj);
    resReponseCode(idBrut, "204", etag, hetag, ack, type, compteur);
    return true;
  }

  // Ressource non chargee mais deja detenue par la telecommande (elle envoie son etag) :
  // « inchangee » plutot que 404, qui arreterait la synchronisation. Cas de CapabilityList,
  // venue du cloud Logitech et absente des lots de l'app.
  if ((!e || !e->pret) && *etag) {
    snprintf(resDerniereAction, sizeof(resDerniereAction), "get304");
    resReponseCode(idBrut, "304", etag, hetag, ack, type, compteur);
    return true;
  }
  if (!e || !e->pret) {
    snprintf(resDerniereAction, sizeof(resDerniereAction), "get404");
    resReponseCode(idBrut, "404", nullptr, nullptr, ack, type, compteur);
    return true;
  }
  if (*etag && strcmp(etag, e->etag) == 0 && (!*hetag || strcmp(hetag, e->hetag) == 0)) {
    snprintf(resDerniereAction, sizeof(resDerniereAction), "get304");
    resReponseCode(idBrut, "304", e->etag, e->hetag, ack, type, compteur);
    return true;
  }
  // ActivityList, DeviceList, MapList et CapabilityList : la telecommande ignore « resource »
  // dans cette reponse et prend le contenu de hot.1.data.resource, demande juste apres
  // (sync.lua, getResourceFromHub : data.resource = nil si la ressource est dans resourceList).
  // On n'envoie donc que l'en-tete : DeviceList (~200 trames) ne voyage plus qu'une fois, la
  // telecommande n'accordant que 5 s a chaque reponse.
  // Images (UserImages, icones d'activite) : la telecommande ne lit pas data.resource mais les
  // octets qui SUIVENT le JSON de la reponse (sync.lua, getResourceFromHub : hors resourceList,
  // proxy.resource?get renvoie (json, binaire) et le binaire est enregistre tel quel). La
  // ressource contient donc le PNG brut (hubpush.preparer, body-type image/png).
  const size_t lnom = strlen(nom);
  // « f1.png;maxX=54;maxY=54 » : image d'un favori (content-image://1.0/image/…), meme forme
  if ((lnom > 4 && !strcmp(nom + lnom - 4, ".png")) || strstr(nom, ".png;")) {
    char court[sizeof(resTampon.debut)];
    const int nc = snprintf(court, sizeof(court),
                            "{\"id\":%s,\"code\":200,\"msg\":\"OK\",\"data\":{\"code\":\"200\",\"etag\":\"%s\","
                            "\"hetag\":\"%s\",\"maxAge\":%lu}}",
                            idBrut, e->etag, e->hetag, static_cast<unsigned long>(e->maxAge));
    if (nc > 0 && static_cast<size_t>(nc) < sizeof(court) && resAssembler(court, e, "", ack, type, compteur)) {
      snprintf(resDerniereAction, sizeof(resDerniereAction), "image");
      return true;
    }
  }
  if (!strcmp(nom, "ActivityList") || !strcmp(nom, "DeviceList") || !strcmp(nom, "MapList") ||
      !strcmp(nom, "CapabilityList")) {
    char court[sizeof(resTampon.debut)];
    const int nc = snprintf(court, sizeof(court),
                            "{\"id\":%s,\"code\":200,\"msg\":\"OK\",\"data\":{\"code\":\"200\",\"etag\":\"%s\","
                            "\"hetag\":\"%s\",\"maxAge\":%lu,\"resource\":{}}}",
                            idBrut, e->etag, e->hetag, static_cast<unsigned long>(e->maxAge));
    if (nc > 0 && static_cast<size_t>(nc) < sizeof(court) &&
        resAssembler(court, nullptr, "", ack, type, compteur)) {
      snprintf(resDerniereAction, sizeof(resDerniereAction), "getEntete");
      return true;
    }
  }
  char debut[sizeof(resTampon.debut)];
  const int n = snprintf(debut, sizeof(debut),
                         "{\"id\":%s,\"code\":200,\"msg\":\"OK\",\"data\":{\"code\":\"200\",\"etag\":\"%s\","
                         "\"hetag\":\"%s\",\"maxAge\":%lu,\"resource\":",
                         idBrut, e->etag, e->hetag, static_cast<unsigned long>(e->maxAge));
  if (n <= 0 || static_cast<size_t>(n) >= sizeof(debut) ||
      !resAssembler(debut, e, "}}", ack, type, compteur)) {
    snprintf(resDerniereAction, sizeof(resDerniereAction), "get500");
    resReponseCode(idBrut, "500", nullptr, nullptr, ack, type, compteur);
    return true;
  }
  snprintf(resDerniereAction, sizeof(resDerniereAction), "get");
  return true;
}
