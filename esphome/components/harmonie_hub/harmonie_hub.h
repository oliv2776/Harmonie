#pragma once
#include <vector>
#include "esphome/core/component.h"
#include "esphome/core/preferences.h"
#include "esphome/components/binary_sensor/binary_sensor.h"
#include "esphome/components/sensor/sensor.h"
#include "esphome/components/text_sensor/text_sensor.h"
#include "esphome/components/event/event.h"
#include "esphome/components/button/button.h"
#include "esphome/components/remote_transmitter/remote_transmitter.h"

namespace esphome {
namespace harmonie_hub {

class HarmonieHub : public Component {
 public:
  void setup() override;
  void loop() override;
  float get_setup_priority() const override { return setup_priority::LATE; }
  void dump_config() override;

  void set_ce_pin(uint8_t p) { ce_pin_ = p; }
  void set_csn_pin(uint8_t p) { csn_pin_ = p; }
  void set_transmitter(remote_transmitter::RemoteTransmitterComponent *t) { tx_ = t; }
  void set_forward_ir(bool v) { forward_ir_ = v; }
  /// Duree de l'ecran « demarrage / arret de l'activite » sur la telecommande (0 a 10 s).
  void set_activity_delay_ms(uint32_t ms);
  void set_connected_sensor(binary_sensor::BinarySensor *s) { connected_ = s; }
  void set_channel_sensor(sensor::Sensor *s) { channel_ = s; }
  void set_last_code_sensor(text_sensor::TextSensor *s) { last_code_ = s; }
  void set_state_sensor(text_sensor::TextSensor *s) { state_ = s; }
  void set_remote_state_sensor(text_sensor::TextSensor *s) { remote_state_ = s; }
  void set_key_event(event::Event *e) { key_event_ = e; }
  void set_activity_sensor(text_sensor::TextSensor *s) { activity_ = s; }
  void set_command_sensor(text_sensor::TextSensor *s) { command_ = s; }
  void set_bt_connected_sensor(binary_sensor::BinarySensor *s) { bt_connected_ = s; }
  void set_bt_journal_sensor(text_sensor::TextSensor *s) { bt_journal_ = s; }

  // appelees par les boutons (thread principal)
  void request_repair();
  // Ressources servies a la telecommande (poussees par Home Assistant, voir resource_core.h)
  bool ressource_debut(const std::string &nom, const std::string &etag, const std::string &hetag,
                       int max_age, int def_len, int raw_len, int64_t adler);
  bool ressource_morceau(const std::string &nom, int offset, const std::string &base64);
  bool ressource_fin(const std::string &nom);
  void ressources_effacer();
  void test_ir();
  // signal IR calcule par Home Assistant (codes Harmony) : marque, silence, marque... en us
  void emettre_ir(int khz, const std::vector<int32_t> &durees);
  // demande a la telecommande de se synchroniser (comme depuis son menu)
  void synchroniser_telecommande();
  // Clavier Bluetooth du hub (option bluetooth: ble ou classique) : sans effet sinon
  void bt_touche(const std::string &touche, int duree_ms);
  void bt_appairer(int secondes);
  void bt_oublier();
  // Id- (lot) des appareils Bluetooth que la telecommande pilote avec son trackpad, separes par
  // des virgules ; envoyes par Home Assistant a chaque synchro, gardes en flash
  void bt_trackpad(const std::string &appareils);

  // appelees depuis la tache radio (via file d'attente, jamais directement)
  struct IrMsg {
    uint16_t khz;
    uint16_t n;
    uint8_t repeats;
    uint16_t d[320];
  };

 protected:
  void send_ir_(const IrMsg &m);
  uint8_t ce_pin_{4}, csn_pin_{5};
  remote_transmitter::RemoteTransmitterComponent *tx_{nullptr};
  bool forward_ir_{true};
  binary_sensor::BinarySensor *connected_{nullptr};
  sensor::Sensor *channel_{nullptr};
  text_sensor::TextSensor *last_code_{nullptr};
  text_sensor::TextSensor *state_{nullptr};
  text_sensor::TextSensor *remote_state_{nullptr};
  const char *last_remote_state_{nullptr};
  event::Event *key_event_{nullptr};
  text_sensor::TextSensor *activity_{nullptr};
  text_sensor::TextSensor *command_{nullptr};
  binary_sensor::BinarySensor *bt_connected_{nullptr};
  text_sensor::TextSensor *bt_journal_{nullptr};
  int last_bt_connected_{-1};
  uint32_t bt_journal_vu_{0};
  bool bt_lance_{false};
  uint32_t cmd_n_{0};
  uint32_t act_vu_{0xFFFFFFFF};   // force une premiere publication (« aucune ») au demarrage
  uint32_t last_status_{0};
  int last_channel_{-1};
  int last_connected_{-1};
  int last_state_{-1};
};

class RepairButton : public button::Button, public Parented<HarmonieHub> {
 protected:
  void press_action() override { this->parent_->request_repair(); }
};
class TestIrButton : public button::Button, public Parented<HarmonieHub> {
 protected:
  void press_action() override { this->parent_->test_ir(); }
};

}  // namespace harmonie_hub
}  // namespace esphome
