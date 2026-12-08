"""Hub Harmonie : nRF24L01+ qui se fait passer pour un recepteur Logitech Unifying."""
import voluptuous as vol

import esphome.codegen as cg
from esphome.coroutine import CoroPriority, coroutine_with_priority
import esphome.config_validation as cv
from esphome.components import binary_sensor, button, event, remote_transmitter, sensor, text_sensor
from esphome.const import (
    CONF_ID,
    ENTITY_CATEGORY_DIAGNOSTIC,
    ENTITY_CATEGORY_CONFIG,
)

CODEOWNERS = ["@oliv2776"]
AUTO_LOAD = ["binary_sensor", "sensor", "text_sensor", "event", "button"]
DEPENDENCIES = ["esp32"]

harmonie_ns = cg.esphome_ns.namespace("harmonie_hub")
HarmonieHub = harmonie_ns.class_("HarmonieHub", cg.Component)
RepairButton = harmonie_ns.class_("RepairButton", button.Button, cg.Parented.template(HarmonieHub))
TestIrButton = harmonie_ns.class_("TestIrButton", button.Button, cg.Parented.template(HarmonieHub))

CONF_CE_PIN = "ce_pin"
CONF_CSN_PIN = "csn_pin"
CONF_TRANSMITTER = "transmitter"
CONF_FORWARD_IR = "forward_ir"
CONF_CONNECTED = "connected"
CONF_CHANNEL = "channel"
CONF_LAST_CODE = "last_code"
CONF_STATE = "state"
CONF_KEY = "key"
CONF_ACTIVITY = "activity"
CONF_COMMAND = "command"
CONF_REPAIR = "repair"
CONF_REMOTE_STATE = "remote_state"
CONF_BLUETOOTH = "bluetooth"
CONF_BT_CONNECTED = "bt_connected"
CONF_BT_JOURNAL = "bt_journal"
CONF_TEST_IR = "test_ir"
CONF_ACCOUNT_ID = "account_id"
CONF_REMOTE_ID = "remote_id"
CONF_EMAIL = "email"

# Identite annoncee a la telecommande (getProvisionInfo) : elle doit etre celle que la
# telecommande a deja enregistree, sinon elle efface ses donnees ou refuse la synchro radio.
# Sans guillemet ni antislash : la valeur est recopiee dans une chaine C.
_texte_simple = cv.All(cv.string_strict, cv.Length(min=1, max=63),
                       vol.Match(r'^[^"\\]*$', msg="sans guillemet ni antislash"))

CONFIG_SCHEMA = cv.Schema(
    {
        cv.GenerateID(): cv.declare_id(HarmonieHub),
        cv.Optional(CONF_CE_PIN, default=4): cv.int_range(0, 39),
        cv.Optional(CONF_CSN_PIN, default=5): cv.int_range(0, 39),
        cv.Optional(CONF_TRANSMITTER): cv.use_id(remote_transmitter.RemoteTransmitterComponent),
        cv.Optional(CONF_FORWARD_IR, default=True): cv.boolean,
        # Clavier Bluetooth du hub. aucun : rien n'est compile, la memoire reste celle d'avant.
        # ble : BLE seul (NimBLE), le plus leger, pour un PC. classique : Bluetooth classique
        # (Bluedroid), pour un PC et la PS4.
        cv.Optional(CONF_BLUETOOTH, default="aucun"): cv.one_of("aucun", "ble", "classique", lower=True),
        cv.Optional(CONF_BT_CONNECTED, default={"name": "Bluetooth connecté"}): binary_sensor.binary_sensor_schema(
            device_class="connectivity", icon="mdi:bluetooth"
        ),
        cv.Optional(CONF_BT_JOURNAL, default={"name": "Bluetooth (journal)"}): text_sensor.text_sensor_schema(
            entity_category=ENTITY_CATEGORY_DIAGNOSTIC, icon="mdi:bluetooth-settings"
        ),
        cv.Optional(CONF_ACCOUNT_ID): _texte_simple,
        cv.Optional(CONF_REMOTE_ID): _texte_simple,
        cv.Optional(CONF_EMAIL): _texte_simple,
        cv.Optional(CONF_CONNECTED, default={"name": "Télécommande connectée"}): binary_sensor.binary_sensor_schema(
            device_class="connectivity", entity_category=ENTITY_CATEGORY_DIAGNOSTIC
        ),
        cv.Optional(CONF_CHANNEL, default={"name": "Canal radio"}): sensor.sensor_schema(
            accuracy_decimals=0, entity_category=ENTITY_CATEGORY_DIAGNOSTIC, icon="mdi:radio-tower"
        ),
        cv.Optional(CONF_STATE, default={"name": "État de la liaison"}): text_sensor.text_sensor_schema(
            entity_category=ENTITY_CATEGORY_DIAGNOSTIC
        ),
        # Voyant de presence : « détectée » (entendue depuis moins de 5 min), « absente »
        # (5 min a 1 h, ou jamais entendue depuis le demarrage), « perdue » (plus d'1 h).
        cv.Optional(CONF_REMOTE_STATE, default={"name": "État de la télécommande"}): text_sensor.text_sensor_schema(
            icon="mdi:remote"
        ),
        cv.Optional(CONF_LAST_CODE, default={"name": "Dernier code reçu"}): text_sensor.text_sensor_schema(
            icon="mdi:remote"
        ),
        # Id de l'activite lancee depuis la telecommande (« aucune » a l'arret) : l'integration
        # harmonie s'en sert pour executer les etapes Home Assistant de l'activite.
        cv.Optional(CONF_ACTIVITY, default={"name": "Activité en cours"}): text_sensor.text_sensor_schema(
            icon="mdi:play-box-outline"
        ),
        # Touche d'un appareil pressee sur la telecommande (control.button) : « n|<json> » ou
        # « n|brut:<hex> » ; l'integration harmonie en fait une action Home Assistant.
        cv.Optional(CONF_COMMAND, default={"name": "Commande reçue"}): text_sensor.text_sensor_schema(
            icon="mdi:gesture-tap", entity_category=ENTITY_CATEGORY_DIAGNOSTIC
        ),
        cv.Optional(CONF_KEY, default={"name": "Touche"}): event.event_schema(icon="mdi:gesture-tap-button"),
        # Fenetre d'appairage de 60 s ; la liaison actuelle est gardee si rien ne s'appaire
        cv.Optional(CONF_REPAIR, default={"name": "Mode appairage"}): button.button_schema(
            RepairButton, entity_category=ENTITY_CATEGORY_CONFIG, icon="mdi:link-variant-plus"
        ),
        cv.Optional(CONF_TEST_IR, default={"name": "Tester l'émetteur IR"}): button.button_schema(
            TestIrButton, entity_category=ENTITY_CATEGORY_CONFIG, icon="mdi:led-on"
        ),
    }
).extend(cv.COMPONENT_SCHEMA)


# Reseau sobre quand le Bluetooth occupe la memoire. ESPHome regle le Wi-Fi et lwIP pour le debit
# (16 tampons de reception Wi-Fi alloues des le demarrage, jusqu'a 64 tampons dynamiques, fenetre
# TCP de 64 Ko) : un hub n'en a pas besoin, et pendant une synchro Home Assistant pouvait ainsi
# remplir jusqu'a 64 Ko de tas avec ses envois, de quoi faire tomber le hub avec le Bluetooth.
# On revient aux valeurs par defaut d'ESP-IDF (ou en dessous). Un reglage mis par l'utilisateur
# dans esp32 > framework > sdkconfig_options l'emporte.
RESEAU_SOBRE = (
    ("CONFIG_ESP_WIFI_STATIC_RX_BUFFER_NUM", 8),     # ESPHome : 16 (1,6 Ko chacun, permanents)
    ("CONFIG_ESP_WIFI_DYNAMIC_RX_BUFFER_NUM", 16),   # ESPHome : 64
    ("CONFIG_ESP_WIFI_DYNAMIC_TX_BUFFER_NUM", 16),   # ESPHome : 64
    ("CONFIG_ESP_WIFI_RX_BA_WIN", 6),                # ESPHome : 32 (defaut ESP-IDF : 6)
    ("CONFIG_ESP_WIFI_TX_BA_WIN", 6),                # ESPHome : 32 (defaut ESP-IDF : 6)
    ("CONFIG_LWIP_TCP_WND_DEFAULT", 5744),           # ESPHome : 65534 (4 segments de 1436)
    ("CONFIG_LWIP_TCP_SND_BUF_DEFAULT", 5744),       # ESPHome : 65534
    ("CONFIG_LWIP_TCP_RECVMBOX_SIZE", 16),           # ESPHome : 64
)


@coroutine_with_priority(CoroPriority.FINAL)
async def _reseau_sobre():
    from esphome.components.esp32 import add_idf_sdkconfig_option
    from esphome.core import CORE
    esp32 = CORE.config.get("esp32") or {}
    utilisateur = (esp32.get("framework") or {}).get("sdkconfig_options") or {}
    for k, v in RESEAU_SOBRE:
        if k not in utilisateur:
            add_idf_sdkconfig_option(k, v)


def _wifi_compatible_bluetooth(config):
    """Wi-Fi et Bluetooth partagent la radio de l'ESP32 : la coexistence ne marche qu'avec la
    veille du modem Wi-Fi (exigence d'ESP-IDF). Avec « power_save_mode: none », le Wi-Fi
    perdait la main des que le Mac etait connecte, et le hub disparaissait de Home Assistant."""
    if config[CONF_BLUETOOTH] == "aucun":
        return config
    import esphome.final_validate as fv
    wifi = fv.full_config.get().get("wifi") or {}
    if str(wifi.get("power_save_mode", "LIGHT")).upper() == "NONE":
        raise cv.Invalid(
            "bluetooth: %s demande « power_save_mode: light » sous wifi: (avec none, le Wi-Fi "
            "decroche des qu'un appareil Bluetooth est connecte)" % config[CONF_BLUETOOTH],
            path=[CONF_BLUETOOTH],
        )
    return config


FINAL_VALIDATE_SCHEMA = _wifi_compatible_bluetooth


def _version_harmonie():
    """Version du depot (manifest de l'integration), affichee par le hub dans ses logs : on voit
    ainsi quel code tourne vraiment apres un flash (la date de compilation d'ESPHome n'en dit rien)."""
    import json
    from pathlib import Path
    try:
        m = Path(__file__).resolve().parents[3] / "custom_components" / "harmonie" / "manifest.json"
        return json.loads(m.read_text(encoding="utf-8"))["version"]
    except (OSError, ValueError, KeyError, IndexError):
        return "inconnue"


async def to_code(config):
    var = cg.new_Pvariable(config[CONF_ID])
    await cg.register_component(var, config)

    cg.add_define("HARMONIE_VERSION", cg.RawExpression('"%s"' % _version_harmonie()))
    cg.add_define("HARMONIE_CE_PIN", config[CONF_CE_PIN])
    cg.add_define("HARMONIE_CSN_PIN", config[CONF_CSN_PIN])
    for cle, macro in ((CONF_ACCOUNT_ID, "HARMONIE_ACCOUNT_ID"), (CONF_REMOTE_ID, "HARMONIE_REMOTE_ID"),
                       (CONF_EMAIL, "HARMONIE_EMAIL")):
        if cle in config:
            cg.add_define(macro, cg.RawExpression('"%s"' % config[cle]))
    cg.add(var.set_ce_pin(config[CONF_CE_PIN]))
    cg.add(var.set_csn_pin(config[CONF_CSN_PIN]))
    cg.add(var.set_forward_ir(config[CONF_FORWARD_IR]))
    # RF24 (embarqué) a besoin de la bibliothèque Arduino SPI, absente par défaut en mode ESP-IDF.
    # Reglages changes sur la telecommande -> evenement esphome.harmonie_reglages vers HA.
    cg.add_define("USE_API_HOMEASSISTANT_SERVICES")
    cg.add_library("SPI", None)
    cg.add_library("Preferences", None)  # mémorisation du mode hub (NVS)

    if config[CONF_BLUETOOTH] != "aucun":
        from esphome.components.esp32 import add_idf_sdkconfig_option, request_bluetooth
        request_bluetooth()                      # composant « bt » d'ESP-IDF (exclu par defaut)
        try:
            from esphome.components.esp32 import request_software_coexistence
            request_software_coexistence()       # Wi-Fi et Bluetooth sur la meme antenne
        except ImportError:
            pass
        cg.add_define("HARMONIE_BT")
        cg.add_define("HARMONIE_TAMPONS_TAS")   # grands tampons dans le tas : la DRAM statique va au controleur BT
        if config[CONF_BLUETOOTH] == "ble":
            cg.add_define("HARMONIE_BT_BLE")
            # BLE seul avec NimBLE (plus leger que Bluedroid), peripherique seulement, une connexion.
            options = (("CONFIG_BT_NIMBLE_ENABLED", True), ("CONFIG_BT_BLUEDROID_ENABLED", False),
                       ("CONFIG_BTDM_CTRL_MODE_BLE_ONLY", True), ("CONFIG_BTDM_CTRL_MODE_BR_EDR_ONLY", False),
                       ("CONFIG_BTDM_CTRL_MODE_BTDM", False), ("CONFIG_BTDM_CTRL_BLE_MAX_CONN", 1),
                       ("CONFIG_BT_NIMBLE_ROLE_CENTRAL", False), ("CONFIG_BT_NIMBLE_ROLE_OBSERVER", False),
                       ("CONFIG_BT_NIMBLE_ROLE_PERIPHERAL", True), ("CONFIG_BT_NIMBLE_ROLE_BROADCASTER", True),
                       ("CONFIG_BT_NIMBLE_MAX_CONNECTIONS", 1), ("CONFIG_BT_NIMBLE_MAX_BONDS", 3),
                       ("CONFIG_BT_NIMBLE_MAX_CCCDS", 8), ("CONFIG_BT_NIMBLE_NVS_PERSIST", True),
                       ("CONFIG_BT_NIMBLE_SECURITY_ENABLE", True), ("CONFIG_BT_NIMBLE_SM_SC", True),
                       ("CONFIG_BT_NIMBLE_SM_LEGACY", True), ("CONFIG_BT_NIMBLE_PINNED_TO_CORE_0", True),
                       ("CONFIG_BT_NIMBLE_LOG_LEVEL_NONE", True),
                       # serveur GATT seul (pas de client), sans BLE 5 (absent de l'ESP32), sans
                       # services d'exemple ; tampons de transport a la mesure d'un clavier :
                       # une connexion, des rapports de 8 octets au plus
                       ("CONFIG_BT_NIMBLE_GATT_CLIENT", False), ("CONFIG_BT_NIMBLE_50_FEATURE_SUPPORT", False),
                       ("CONFIG_BT_NIMBLE_PROX_SERVICE", False), ("CONFIG_BT_NIMBLE_ANS_SERVICE", False),
                       ("CONFIG_BT_NIMBLE_MSYS_1_BLOCK_COUNT", 12), ("CONFIG_BT_NIMBLE_MSYS_2_BLOCK_COUNT", 8),
                       ("CONFIG_BT_NIMBLE_TRANSPORT_ACL_FROM_LL_COUNT", 8),
                       ("CONFIG_BT_NIMBLE_TRANSPORT_EVT_COUNT", 12),
                       ("CONFIG_BT_NIMBLE_TRANSPORT_EVT_DISCARD_COUNT", 4))
        else:
            cg.add_define("HARMONIE_BT_CLASSIQUE")
            # Bluetooth classique seul avec Bluedroid, reduit au profil clavier (HID device) :
            # - controleur BR/EDR seul, une connexion (chacune coute 1,2 Ko de DRAM), pas de SCO ;
            # - pile sans BLE, sans audio (A2DP, HFP), sans port serie (SPP), sans journal ;
            # - blocs de controle de la pile alloues dans le tas plutot qu'en RAM statique.
            options = (("CONFIG_BT_BLUEDROID_ENABLED", True), ("CONFIG_BT_NIMBLE_ENABLED", False),
                       ("CONFIG_BTDM_CTRL_MODE_BR_EDR_ONLY", True), ("CONFIG_BTDM_CTRL_MODE_BLE_ONLY", False),
                       ("CONFIG_BTDM_CTRL_MODE_BTDM", False), ("CONFIG_BTDM_CTRL_BR_EDR_MAX_ACL_CONN", 1),
                       ("CONFIG_BTDM_CTRL_BR_EDR_MAX_SYNC_CONN", 0),
                       ("CONFIG_BT_CLASSIC_ENABLED", True), ("CONFIG_BT_BLE_ENABLED", False),
                       ("CONFIG_BT_HID_ENABLED", True), ("CONFIG_BT_HID_DEVICE_ENABLED", True),
                       ("CONFIG_BT_HID_HOST_ENABLED", False), ("CONFIG_BT_A2DP_ENABLE", False),
                       ("CONFIG_BT_SPP_ENABLED", False), ("CONFIG_BT_HFP_ENABLE", False),
                       ("CONFIG_BT_L2CAP_ENABLED", False), ("CONFIG_BT_ACL_CONNECTIONS", 1),
                       ("CONFIG_BT_BLE_DYNAMIC_ENV_MEMORY", True), ("CONFIG_BT_STACK_NO_LOG", True),
                       ("CONFIG_BT_BLUEDROID_PINNED_TO_CORE_0", True), ("CONFIG_BTDM_CTRL_PINNED_TO_CORE_0", True))
        for k, v in (("CONFIG_BT_ENABLED", True),) + options:
            add_idf_sdkconfig_option(k, v)
        from esphome.core import CORE
        CORE.add_job(_reseau_sobre)
        sens = await binary_sensor.new_binary_sensor(config[CONF_BT_CONNECTED])
        cg.add(var.set_bt_connected_sensor(sens))
        sens = await text_sensor.new_text_sensor(config[CONF_BT_JOURNAL])
        cg.add(var.set_bt_journal_sensor(sens))

    if CONF_TRANSMITTER in config:
        tx = await cg.get_variable(config[CONF_TRANSMITTER])
        cg.add(var.set_transmitter(tx))

    sens = await binary_sensor.new_binary_sensor(config[CONF_CONNECTED])
    cg.add(var.set_connected_sensor(sens))
    sens = await sensor.new_sensor(config[CONF_CHANNEL])
    cg.add(var.set_channel_sensor(sens))
    sens = await text_sensor.new_text_sensor(config[CONF_STATE])
    cg.add(var.set_state_sensor(sens))
    sens = await text_sensor.new_text_sensor(config[CONF_REMOTE_STATE])
    cg.add(var.set_remote_state_sensor(sens))
    sens = await text_sensor.new_text_sensor(config[CONF_LAST_CODE])
    cg.add(var.set_last_code_sensor(sens))
    sens = await text_sensor.new_text_sensor(config[CONF_ACTIVITY])
    cg.add(var.set_activity_sensor(sens))
    sens = await text_sensor.new_text_sensor(config[CONF_COMMAND])
    cg.add(var.set_command_sensor(sens))
    ev = await event.new_event(config[CONF_KEY], event_types=["touche"])
    cg.add(var.set_key_event(ev))
    for key, cls in ((CONF_REPAIR, RepairButton), (CONF_TEST_IR, TestIrButton)):
        b = await button.new_button(config[key])
        await cg.register_parented(b, var)
