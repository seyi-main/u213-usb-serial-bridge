import esphome.codegen as cg
import esphome.config_validation as cv
from esphome.components import esp32, uart
from esphome.const import CONF_ID, CONF_PORT, CONF_UART_ID

DEPENDENCIES = ["ethernet", "uart"]
namespace = cg.esphome_ns.namespace("serial_tls")
SerialTls = namespace.class_("SerialTls", cg.Component, uart.UARTDevice)

CONFIG_SCHEMA = cv.Schema({
    cv.GenerateID(): cv.declare_id(SerialTls),
    cv.Required(CONF_UART_ID): cv.use_id(uart.UARTComponent),
    cv.Required(CONF_PORT): cv.port,
}).extend(cv.COMPONENT_SCHEMA)


async def to_code(config):
    esp32.request_tls()
    esp32.add_idf_sdkconfig_option("CONFIG_MBEDTLS_HAVE_TIME_DATE", True)
    esp32.add_idf_sdkconfig_option("CONFIG_MBEDTLS_TLS_SERVER_AND_CLIENT", True)
    var = await uart.new_uart_component(config)
    cg.add(var.set_port(config[CONF_PORT]))
