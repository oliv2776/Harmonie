// Reponse a `setup.account?getProvisionInfo` : informe la telecommande que ce hub
// est en « mode hub » (mode 3). Elle passera alors elle-meme en mode 4 (« surface »).
//
// Source : firmware telecommande 4.15.330, tasks/setup/apihandler/account.lua,
// fonction autoProvisionFromHub :
//   - la telecommande envoie hot.1.setup.account?getProvisionInfo (attente max 180 s) ;
//   - elle exige data.errorCode == "200" et data.mode == 3, sinon elle refuse
//     (« Pimento is not in hub mode ») ;
//   - elle recopie ensuite accountId, activeRemoteId, email, susChannel, language,
//     discoveryServer dans son propre fichier de provisionnement.
//
// Module sans dependance Arduino : testable sur PC (voir test_provision.cpp).
#pragma once
#include <stddef.h>
#include <stdio.h>
#include <string.h>

// Valeurs a adapter. Elles ne doivent contenir ni guillemet ni antislash.
#ifndef HARMONIE_ACCOUNT_ID
#define HARMONIE_ACCOUNT_ID "1000"
#endif
#ifndef HARMONIE_REMOTE_ID
#define HARMONIE_REMOTE_ID "1"
#endif
#ifndef HARMONIE_EMAIL
#define HARMONIE_EMAIL "hub@harmonie.local"
#endif
#ifndef HARMONIE_DISCOVERY_SERVER
#define HARMONIE_DISCOVERY_SERVER "http://harmonie.local/"
#endif
#ifndef HARMONIE_SUS_CHANNEL
#define HARMONIE_SUS_CHANNEL "stable"
#endif
#ifndef HARMONIE_LANGUAGE
#define HARMONIE_LANGUAGE "fr"
#endif

// Forme que la telecommande enregistre (account.lua, fixUriIfNeeded : prefixe http://,
// suffixe /Discovery/Discovery.svc). C'est elle qu'il faut envoyer : quand la
// telecommande est sur son socle, autoProvisionFromHub redemande getProvisionInfo toutes
// les 30 s et compare data.discoveryServer, SANS le normaliser, a discoveryServerUri.
// Avec la forme courte, la comparaison echouait a chaque fois : la telecommande se
// « reprovisionnait » (contexte efface, evenement provision) et affichait l'ecran
// d'installation au retrait du socle, jusqu'a un redemarrage force.
// La normalisation etant idempotente, l'appairage initial n'est pas change.
#ifndef HARMONIE_DISCOVERY_URI
#define HARMONIE_DISCOVERY_URI HARMONIE_DISCOVERY_SERVER "/Discovery/Discovery.svc"
#endif

struct HotProvision {
  const char *accountId;
  const char *activeRemoteId;
  const char *email;
  const char *discoveryServer;
  const char *susChannel;
  const char *language;
};

static const HotProvision HOT_PROVISION_DEFAUT = {
    HARMONIE_ACCOUNT_ID, HARMONIE_REMOTE_ID,    HARMONIE_EMAIL,
    HARMONIE_DISCOVERY_URI, HARMONIE_SUS_CHANNEL, HARMONIE_LANGUAGE};

// Ecrit le champ `data` de la reponse. Retourne la longueur (> 0) ou -1 si la
// sortie est trop petite ou si une valeur contient un guillemet ou un antislash.
// La borne de 290 octets garde la reponse sous ~15 paquets radio de 27 octets
// (l'index de fragment du protocole HOT tient sur 4 bits).
static int hotProvisionJson(char *out, size_t n, const HotProvision &p) {
  const char *champs[] = {p.accountId, p.activeRemoteId, p.email,
                          p.discoveryServer, p.susChannel, p.language};
  for (const char *c : champs) {
    if (!c || strchr(c, '"') || strchr(c, '\\')) return -1;
  }
  if (n > 290) n = 290;
  const int k = snprintf(
      out, n,
      "{\"errorCode\":\"200\",\"mode\":3,\"accountId\":\"%s\",\"email\":\"%s\","
      "\"username\":\"%s\",\"activeRemoteId\":\"%s\",\"discoveryServer\":\"%s\","
      "\"susChannel\":\"%s\",\"language\":\"%s\",\"se\":true}",
      p.accountId, p.email, p.email, p.activeRemoteId, p.discoveryServer,
      p.susChannel, p.language);
  return (k > 0 && static_cast<size_t>(k) < n) ? k : -1;
}
