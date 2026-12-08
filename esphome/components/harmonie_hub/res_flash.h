// Ressources de la telecommande rangees en flash plutot qu'en RAM (ESP32).
//
// Les ressources poussees par Home Assistant (ActivityList, DeviceList, MapList, images...)
// pesent ~42 Ko compressees (synchro du 2026-12-07) et restaient en RAM : de quoi faire tomber
// le hub quand le Bluetooth occupe deja une bonne part du tas.
//
// Elles vont dans la partition « spiffs » de la table d'ESPHome (60 Ko sur un ESP32 4 Mo), que
// rien n'utilise ici, puis sont lues a travers le cache flash (esp_partition_mmap) : le reste du
// code garde un simple pointeur (ResEntry::def), la RAM ne garde que la table des ressources.
//  * Allocation en pile : chaque ressource suit la precedente ; resStockToutLiberer (debut de
//    chaque poussee de Home Assistant, action ressources_effacer) repart du debut.
//  * Secteurs effaces au fur et a mesure (4 Ko, ~45 ms chacun), au debut de chaque ressource.
//  * Ressource qui ne tient plus, partition absente ou trop petite : RAM, comme avant.
//  * Rien n'est relu au demarrage : apres un redemarrage du hub, Home Assistant repousse tout,
//    comme avant (seule la table en RAM fait foi).
// Pas d'usure notable : ~11 secteurs effaces par synchro, chacun tient ~100 000 effacements.
//
// Ne compile que dans le contexte ESP32 (hot_core.h) ; sur PC, resource_core.h garde malloc.
#pragma once
#if defined(__has_include)
#  if __has_include("esp_idf_version.h")
#    include "esp_idf_version.h"
#  endif
#endif
// ESP-IDF 5 (ESPHome) ; le controleur PlatformIO (Arduino 2, IDF 4) garde les ressources en RAM
#if defined(HARMONIE_CORE_CONTEXT) && (!defined(ESP_IDF_VERSION_MAJOR) || ESP_IDF_VERSION_MAJOR >= 5)
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "esp_partition.h"

#define RES_STOCKAGE 1

static const esp_partition_t *rfPart = nullptr;
static const uint8_t *rfMap = nullptr;
static esp_partition_mmap_handle_t rfHandle;
static bool rfEssaye = false;
static uint32_t rfHaut = 0;      // premier octet libre
static uint32_t rfEfface = 0;    // octets deja effaces depuis le debut (multiple de 4 Ko)
static constexpr uint32_t RF_SECTEUR = 4096;

static bool rfOuvrir() {
  if (rfEssaye) return rfMap != nullptr;
  rfEssaye = true;
  const esp_partition_t *p =
      esp_partition_find_first(ESP_PARTITION_TYPE_DATA, ESP_PARTITION_SUBTYPE_DATA_SPIFFS, nullptr);
  if (p == nullptr || p->size < 4 * RF_SECTEUR || p->encrypted) {
    Serial.println(F("{\"event\":\"RES_FLASH\",\"info\":\"pas de partition spiffs : ressources en RAM\"}"));
    return false;
  }
  const void *m = nullptr;
  if (esp_partition_mmap(p, 0, p->size, ESP_PARTITION_MMAP_DATA, &m, &rfHandle) != ESP_OK || m == nullptr) {
    Serial.println(F("{\"event\":\"RES_FLASH\",\"info\":\"projection impossible : ressources en RAM\"}"));
    return false;
  }
  rfPart = p;
  rfMap = static_cast<const uint8_t *>(m);
  Serial.print(F("{\"event\":\"RES_FLASH\",\"info\":\"ressources en flash\",\"octets\":"));
  Serial.print(static_cast<unsigned long>(p->size));
  Serial.println('}');
  return true;
}

/// Place pour `n` octets : en flash si possible (`flash` vrai), sinon en RAM (nullptr si rien).
static uint8_t *resStockAllouer(uint32_t n, bool &flash) {
  flash = false;
  if (n > 0 && rfOuvrir() && n <= rfPart->size - rfHaut) {
    const uint32_t fin = (rfHaut + n + RF_SECTEUR - 1) & ~(RF_SECTEUR - 1);
    bool ok = true;
    if (fin > rfEfface) {
      ok = esp_partition_erase_range(rfPart, rfEfface, fin - rfEfface) == ESP_OK;
      if (ok) rfEfface = fin;
    }
    if (ok) {
      uint8_t *p = const_cast<uint8_t *>(rfMap + rfHaut);
      rfHaut = (rfHaut + n + 3) & ~3u;
      if (rfHaut > rfPart->size) rfHaut = rfPart->size;
      flash = true;
      return p;
    }
  }
  return static_cast<uint8_t *>(malloc(n));
}

/// Ecrit `n` octets a la position `off` de la place `p` (morceau d'une ressource).
static bool resStockEcrire(uint8_t *p, bool flash, uint32_t off, const uint8_t *d, uint32_t n) {
  if (!flash) {
    memcpy(p + off, d, n);
    return true;
  }
  const size_t adr = static_cast<size_t>(p - rfMap) + off;
  return esp_partition_write(rfPart, adr, d, n) == ESP_OK;
}

static void resStockLiberer(uint8_t *p, bool flash) {
  if (!flash) free(p);       // en flash : rendu en bloc par resStockToutLiberer
}

static void resStockToutLiberer() {
  rfHaut = 0;
  rfEfface = 0;              // tout sera reefface avant d'etre reecrit
}

#endif  // HARMONIE_CORE_CONTEXT && IDF 5
