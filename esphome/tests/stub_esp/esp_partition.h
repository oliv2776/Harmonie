// Simulation de la partition flash pour test_res_flash.cpp : une ecriture ne peut que passer
// des bits de 1 a 0 (comme la vraie flash), l'effacement remet des secteurs entiers a 0xFF.
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <string.h>
typedef int esp_err_t;
#define ESP_OK 0
#define ESP_FAIL -1
enum { ESP_PARTITION_TYPE_DATA = 1 };
enum { ESP_PARTITION_SUBTYPE_DATA_SPIFFS = 0x82 };
enum { ESP_PARTITION_MMAP_DATA = 0 };
typedef uint32_t esp_partition_mmap_handle_t;
struct esp_partition_t { uint32_t size; bool encrypted; };
static uint8_t simFlash[60 * 1024];
static esp_partition_t simPart = {sizeof(simFlash), false};
static bool simPartPresente = true;
static int simEffacements = 0;
static int simErreursBits = 0;     // ecriture qui aurait du remettre un 0 a 1
static const esp_partition_t *esp_partition_find_first(int, int, const char *) {
  return simPartPresente ? &simPart : nullptr;
}
static esp_err_t esp_partition_mmap(const esp_partition_t *, size_t, size_t, int, const void **p,
                                    esp_partition_mmap_handle_t *) { *p = simFlash; return ESP_OK; }
static esp_err_t esp_partition_erase_range(const esp_partition_t *, size_t off, size_t n) {
  if (off % 4096 || n % 4096 || off + n > sizeof(simFlash)) return ESP_FAIL;
  memset(simFlash + off, 0xFF, n);
  simEffacements += static_cast<int>(n / 4096);
  return ESP_OK;
}
static esp_err_t esp_partition_write(const esp_partition_t *, size_t off, const void *d, size_t n) {
  if (off + n > sizeof(simFlash)) return ESP_FAIL;
  const uint8_t *s = static_cast<const uint8_t *>(d);
  for (size_t i = 0; i < n; ++i) {
    if ((simFlash[off + i] & s[i]) != s[i]) ++simErreursBits;
    simFlash[off + i] &= s[i];
  }
  return ESP_OK;
}
