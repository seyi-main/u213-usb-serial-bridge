#include "serial_tls.h"

#include <algorithm>
#include <ctime>
#include <fcntl.h>
#include <lwip/sockets.h>

#include "credentials.h"
#include "esphome/components/network/util.h"
#include "esphome/core/hal.h"
#include "esphome/core/log.h"

namespace esphome::serial_tls {

static constexpr char TAG[] = "serial_tls";
static constexpr std::time_t MIN_VALID_TIME = 1767225600;  // 2026-01-01 UTC
static constexpr uint32_t HANDSHAKE_TIMEOUT_MS = 5000;

static bool wants_io(int result) {
  return result == ESP_TLS_ERR_SSL_WANT_READ || result == ESP_TLS_ERR_SSL_WANT_WRITE;
}

void SerialTls::start_listener_() {
  int fd = lwip_socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (fd < 0)
    return;

  sockaddr_in address{};
  address.sin_family = AF_INET;
  address.sin_port = htons(this->port_);
  address.sin_addr.s_addr = htonl(INADDR_ANY);
  if (lwip_fcntl(fd, F_SETFL, O_NONBLOCK) < 0 ||
      lwip_bind(fd, reinterpret_cast<sockaddr *>(&address), sizeof(address)) < 0 ||
      lwip_listen(fd, 1) < 0) {
    ESP_LOGW(TAG, "Could not open TLS listener");
    lwip_close(fd);
    return;
  }
  this->listener_ = fd;
  ESP_LOGI(TAG, "TLS listener ready on port %u", this->port_);
}

void SerialTls::accept_client_(uint32_t now) {
  int fd = lwip_accept(this->listener_, nullptr, nullptr);
  if (fd < 0)
    return;

  this->client_ = fd;
  if (lwip_fcntl(fd, F_SETFL, O_NONBLOCK) < 0) {
    this->close_client_();
    return;
  }
  this->tls_ = esp_tls_init();
  this->config_.cacert_buf = CLIENT_CA;
  this->config_.cacert_bytes = sizeof(CLIENT_CA);
  this->config_.servercert_buf = SERVER_CERT;
  this->config_.servercert_bytes = sizeof(SERVER_CERT);
  this->config_.serverkey_buf = SERVER_KEY;
  this->config_.serverkey_bytes = sizeof(SERVER_KEY);
  if (this->tls_ == nullptr ||
      esp_tls_server_session_init(&this->config_, fd, this->tls_) != ESP_OK) {
    this->close_client_();
    return;
  }
  this->handshake_started_ = now;
}

void SerialTls::close_client_() {
  if (this->tls_ != nullptr) {
    esp_tls_server_session_delete(this->tls_);
    this->tls_ = nullptr;
  }
  if (this->client_ >= 0) {
    lwip_close(this->client_);
    this->client_ = -1;
  }
  this->authenticated_ = false;
  this->output_size_ = 0;
  this->output_offset_ = 0;
}

void SerialTls::drain_uart_() {
  uint8_t unused[128];
  size_t count = std::min<size_t>(this->available(), sizeof(unused));
  if (count != 0)
    this->read_array(unused, count);
}

void SerialTls::loop() {
  if (!network::is_connected()) {
    if (this->listener_ >= 0)
      this->on_shutdown();
    return;
  }
  uint32_t now = millis();
  if (this->listener_ < 0) {
    if (std::time(nullptr) >= MIN_VALID_TIME && now - this->last_listen_attempt_ >= 1000) {
      this->last_listen_attempt_ = now;
      this->start_listener_();
    }
    return;
  }
  if (this->client_ < 0) {
    this->drain_uart_();
    this->accept_client_(now);
    return;
  }
  if (!this->authenticated_) {
    this->drain_uart_();
    if (now - this->handshake_started_ >= HANDSHAKE_TIMEOUT_MS) {
      this->close_client_();
      return;
    }
    int result = esp_tls_server_session_continue_async(this->tls_);
    if (result == 0) {
      this->authenticated_ = true;
      ESP_LOGI(TAG, "Authenticated collector connected");
    } else if (!wants_io(result)) {
      this->close_client_();
    }
    return;
  }

  if (this->output_offset_ == this->output_size_) {
    this->output_offset_ = 0;
    this->output_size_ = 0;
    uint8_t input[128];
    size_t room = std::min(this->parent_->paced_write_room(this->last_uart_write_), sizeof(input));
    if (room != 0) {
      int count = esp_tls_conn_read(this->tls_, input, room);
      if (count > 0) {
        this->write_array(input, count);
        this->last_uart_write_ = now;
      } else if (!wants_io(count)) {
        this->close_client_();
        return;
      }
    }
    size_t count = std::min<size_t>(this->available(), sizeof(this->output_));
    if (count != 0 && this->read_array(this->output_, count))
      this->output_size_ = count;
  }
  if (this->output_offset_ < this->output_size_) {
    int count = esp_tls_conn_write(this->tls_, this->output_ + this->output_offset_,
                                   this->output_size_ - this->output_offset_);
    if (count > 0)
      this->output_offset_ += count;
    else if (!wants_io(count))
      this->close_client_();
  }
}

void SerialTls::on_shutdown() {
  this->close_client_();
  if (this->listener_ >= 0) {
    lwip_close(this->listener_);
    this->listener_ = -1;
  }
}

}  // namespace esphome::serial_tls
