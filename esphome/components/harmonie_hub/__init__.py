"""Hub Harmonie : nRF24L01+ qui se fait passer pour un recepteur Logitech Unifying."""
import voluptuous as vol

import esphome.codegen as cg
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


async def to_code(config):
    var = cg.new_Pvariable(config[CONF_ID])
    await cg.register_component(var, config)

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
