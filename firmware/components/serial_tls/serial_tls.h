#pragma once

#include <esp_tls.h>

#include "esphome/components/uart/uart.h"
#include "esphome/core/component.h"

namespace esphome::serial_tls {

class SerialTls : public Component, public uart::UARTDevice {
 public:
  void set_port(uint16_t port) { this->port_ = port; }
  void loop() override;
  void on_shutdown() override;

 protected:
  void start_listener_();
  void accept_client_(uint32_t now);
  void close_client_();
  void drain_uart_();

  uint16_t port_{};
  int listener_{-1};
  int client_{-1};
  esp_tls_t *tls_{nullptr};
  esp_tls_cfg_server_t config_{};
  uint32_t last_listen_attempt_{0};
  uint32_t handshake_started_{0};
  uint32_t last_uart_write_{0};
  bool authenticated_{false};
  uint8_t output_[128]{};
  size_t output_size_{0};
  size_t output_offset_{0};
};

}  // namespace esphome::serial_tls
