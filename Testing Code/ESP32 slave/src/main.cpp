/*
 * ESP32 Slave — Byte-Level Protocol Responder
 * COM4
 *
 * UART: prints each burst (bytes up to an idle gap) with its length, and
 *       checks the master's overflow pattern (55, then 00 01 02 ... FF 00 ...).
 * SPI : slave in a dedicated FreeRTOS task using blocking
 *       spi_slave_transmit(), so it's always ready for the next transaction.
 *       MISO = 10 20 30 ... F0 FF, repeating.
 * I2C : slave 0x08, answers reads with the last bytes written to it.
 */
 
#include <Arduino.h>
#include <Wire.h>
#include <driver/spi_slave.h>
 
// ============================================================================
//  CLOCK SETTINGS  --  keep in step with the master
// ============================================================================
 
// UART baud.  MUST equal UART2_BAUD in the master.
constexpr uint32_t UART2_BAUD = 1000000;
// I2C: the master drives SCL.  This only tunes the slave's SDA sample/hold
// timing, so set it to the master's I2C_CLOCK_HZ.
constexpr uint32_t I2C_CLOCK_HZ = 1000000;
 
// SPI: nothing to set.  The slave follows whatever SCK the master drives
// (the ESP32 SPI slave is rated to 10 MHz).
 
// ============================================================================
//  Pins and addresses
// ============================================================================
constexpr uint8_t I2C_SLAVE_ADDR = 0x08;
constexpr uint8_t LED_PIN        = 2;
 
constexpr int UART2_RX_PIN = 16;
constexpr int UART2_TX_PIN = 17;
 
constexpr int SPI_MOSI_PIN = 23;
constexpr int SPI_MISO_PIN = 19;
constexpr int SPI_SCLK_PIN = 18;
constexpr int SPI_CS_PIN   = 5;
 
constexpr int I2C_SDA_PIN = 21;
constexpr int I2C_SCL_PIN = 22;
 
// ===================== Helpers =====================
// Print bytes as hex after a label, 16 per line, wrapped lines aligned
// under the first byte.
void printHex(const char* label, const uint8_t* data, size_t len) {
    const size_t indent = strlen(label);
    Serial.print(label);
    for (size_t i = 0; i < len; i++) {
        if (i > 0 && (i % 16) == 0) {
            Serial.println();
            for (size_t k = 0; k < indent; k++) Serial.print(' ');
        }
        Serial.printf("%02X ", data[i]);
    }
    Serial.println();
}
 
// ===================== UART =====================
constexpr size_t UART_RX_BUF_BYTES = 1024;   // driver buffer, holds a whole overflow burst
constexpr size_t UART_BURST_MAX    = 1024;   // longest burst printed in one block
 
// A burst ends after 20 character times of silence (at least 2 ms).
// 8N1 = 10 bits per character.
constexpr uint32_t UART_IDLE_US =
    (200000000UL / UART2_BAUD > 2000UL) ? 200000000UL / UART2_BAUD : 2000UL;
 
uint8_t  uartBurst[UART_BURST_MAX];
size_t   uartLen    = 0;
uint32_t uartLastUs = 0;
 
// The master's overflow test sends 55, then 00 01 02 ... FF 00 01 ...
// Check that sequence, so a byte lost on the way here stands out.
void checkUARTPattern(const uint8_t* d, size_t n) {
    if (n < 3 || d[0] != 0x55 || d[1] != 0x00 || d[2] != 0x01) return;
 
    for (size_t i = 1; i < n; i++) {
        const uint8_t expect = (uint8_t)(i - 1);
        if (d[i] != expect) {
            Serial.printf("  Pattern: BROKEN at data byte %u (expected %02X, got %02X)\n",
                          (unsigned)(i - 1), expect, d[i]);
            return;
        }
    }
    Serial.printf("  Pattern: OK, sync + %u data bytes in sequence\n", (unsigned)(n - 1));
}
 
void reportUARTBurst(bool bufferFull) {
    digitalWrite(LED_PIN, HIGH);
 
    char label[48];
    snprintf(label, sizeof(label), "[UART RX] %u bytes%s: ",
             (unsigned)uartLen, bufferFull ? " (buffer full, more follows)" : "");
    printHex(label, uartBurst, uartLen);
    checkUARTPattern(uartBurst, uartLen);
 
    uartLen = 0;
    digitalWrite(LED_PIN, LOW);
}
 
void serviceUART() {
    while (Serial2.available()) {
        const int b = Serial2.read();
        if (b < 0) break;
        uartBurst[uartLen++] = (uint8_t)b;
        uartLastUs = micros();
        if (uartLen == UART_BURST_MAX) reportUARTBurst(true);
    }
 
    if (uartLen > 0 && (micros() - uartLastUs) >= UART_IDLE_US) {
        reportUARTBurst(false);
    }
}
 
// ===================== I2C Slave =====================
constexpr size_t I2C_BUF_BYTES = 128;   // Arduino-ESP32 Wire buffer size
 
// Last write from the master.  Written by the Wire slave task, read by
// loop() and onRequest: guarded by i2cMux.
portMUX_TYPE i2cMux = portMUX_INITIALIZER_UNLOCKED;
uint8_t i2cRxBuf[I2C_BUF_BYTES];
size_t  i2cRxLen   = 0;
bool    i2cNewData = false;
 
void onI2CReceive(int numBytes) {
    uint8_t tmp[I2C_BUF_BYTES];
    size_t n = 0;
    while (Wire.available() && n < sizeof(tmp)) tmp[n++] = (uint8_t)Wire.read();
    while (Wire.available()) Wire.read();   // drop anything past our buffer
 
    portENTER_CRITICAL(&i2cMux);
    memcpy(i2cRxBuf, tmp, n);
    i2cRxLen   = n;
    i2cNewData = true;
    portEXIT_CRITICAL(&i2cMux);
 
#if CONFIG_IDF_TARGET_ESP32
    // The original ESP32 can't clock-stretch as an I2C slave, and its
    // onRequest only runs after the master has finished reading.  So the
    // reply has to be loaded now, before the read starts.
    if (n > 0) Wire.slaveWrite(tmp, n);
#endif
}
 
void onI2CRequest() {
    // ESP32-S2/S3/C3: runs while the slave holds SCL low, so this data goes
    // out in the current read.  Original ESP32: runs after the read is over,
    // so this re-loads the same reply for the next read.
    uint8_t tmp[I2C_BUF_BYTES];
    portENTER_CRITICAL(&i2cMux);
    const size_t n = i2cRxLen;
    memcpy(tmp, i2cRxBuf, n);
    portEXIT_CRITICAL(&i2cMux);
 
    if (n > 0) Wire.write(tmp, n);
}
 
void serviceI2C() {
    uint8_t buf[I2C_BUF_BYTES];
    size_t  n     = 0;
    bool    fresh = false;
 
    portENTER_CRITICAL(&i2cMux);
    if (i2cNewData) {
        i2cNewData = false;
        n = i2cRxLen;
        memcpy(buf, i2cRxBuf, n);
        fresh = true;
    }
    portEXIT_CRITICAL(&i2cMux);
 
    if (!fresh) return;
 
    digitalWrite(LED_PIN, HIGH);
    char label[32];
    snprintf(label, sizeof(label), "[I2C  RX] %u bytes: ", (unsigned)n);
    printHex(label, buf, n);
    digitalWrite(LED_PIN, LOW);
}
 
// ===================== SPI Slave =====================
constexpr size_t SPI_MAX_TXN_BYTES = 64;   // ESP32 SPI slave limit without DMA
 
const uint8_t misoPattern[] = {
    0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70, 0x80,
    0x90, 0xA0, 0xB0, 0xC0, 0xD0, 0xE0, 0xF0, 0xFF
};
 
void spiSlaveTask(void* param) {
    WORD_ALIGNED_ATTR uint8_t rxBuf[SPI_MAX_TXN_BYTES];
    WORD_ALIGNED_ATTR uint8_t txBuf[SPI_MAX_TXN_BYTES];
    int txnCount = 0;
 
    // Fill the whole TX buffer.  The driver sends from all 64 bytes, so a
    // 16-byte copy left MISO bytes 17-64 as leftover stack data.
    for (size_t i = 0; i < SPI_MAX_TXN_BYTES; i++) {
        txBuf[i] = misoPattern[i % sizeof(misoPattern)];
    }
 
    while (true) {
        memset(rxBuf, 0, sizeof(rxBuf));
 
        spi_slave_transaction_t trans = {};
        trans.length    = SPI_MAX_TXN_BYTES * 8;
        trans.tx_buffer = txBuf;
        trans.rx_buffer = rxBuf;
 
        // Blocks here until master clocks a full transaction
        esp_err_t ret = spi_slave_transmit(VSPI_HOST, &trans, portMAX_DELAY);
        if (ret != ESP_OK || trans.trans_len == 0) continue;
 
        size_t bytes = (trans.trans_len + 7) / 8;
        if (bytes > SPI_MAX_TXN_BYTES) bytes = SPI_MAX_TXN_BYTES;
        txnCount++;
 
        if (trans.trans_len % 8) {
            Serial.printf("[SPI  RX] Txn %d (%u bits, last byte partial)\n",
                          txnCount, (unsigned)trans.trans_len);
        } else {
            Serial.printf("[SPI  RX] Txn %d (%u bytes)\n", txnCount, (unsigned)bytes);
        }
        printHex("  MOSI: ", rxBuf, bytes);
        printHex("  MISO: ", txBuf, bytes);
    }
}
 
void setupSPISlave() {
    spi_bus_config_t busConfig = {};
    busConfig.mosi_io_num   = SPI_MOSI_PIN;
    busConfig.miso_io_num   = SPI_MISO_PIN;
    busConfig.sclk_io_num   = SPI_SCLK_PIN;
    busConfig.quadwp_io_num = -1;
    busConfig.quadhd_io_num = -1;
 
    spi_slave_interface_config_t slaveConfig = {};
    slaveConfig.mode          = 0;
    slaveConfig.spics_io_num  = SPI_CS_PIN;
    slaveConfig.queue_size    = 1;
    slaveConfig.post_trans_cb = NULL;
 
    esp_err_t ret = spi_slave_initialize(VSPI_HOST, &busConfig, &slaveConfig, SPI_DMA_DISABLED);
    if (ret != ESP_OK) {
        Serial.printf("[SPI] Init failed: %s\n", esp_err_to_name(ret));
        return;
    }
 
    // Launch SPI listener on core 1
    xTaskCreatePinnedToCore(spiSlaveTask, "spi_slave", 4096, NULL, 5, NULL, 1);
    Serial.println("[SPI] Slave task started");
}
 
// ===================== Main =====================
void setup() {
    Serial.begin(115200);
    delay(1000);
 
    pinMode(LED_PIN, OUTPUT);
 
    Serial2.setRxBufferSize(UART_RX_BUF_BYTES);   // must come before begin()
    Serial2.begin(UART2_BAUD, SERIAL_8N1, UART2_RX_PIN, UART2_TX_PIN);
 
    Wire.onReceive(onI2CReceive);
    Wire.onRequest(onI2CRequest);
    if (!Wire.begin(I2C_SLAVE_ADDR, I2C_SDA_PIN, I2C_SCL_PIN, I2C_CLOCK_HZ)) {
        Serial.println("[I2C] Slave init failed");
    }
 
    setupSPISlave();
 
    Serial.println();
    Serial.println("===================================");
    Serial.println("  ESP32 SLAVE - Byte-Level Monitor");
    Serial.println("===================================");
    Serial.printf ("  UART @ %lu baud (RX=GPIO%d)\n", (unsigned long)UART2_BAUD, UART2_RX_PIN);
    Serial.printf ("  SPI  slave Mode 0 (CS=GPIO%d)\n", SPI_CS_PIN);
    Serial.println("    MISO pattern: 10 20 30 40 50...");
    Serial.printf ("  I2C  slave addr 0x%02X @ %lu Hz\n", I2C_SLAVE_ADDR, (unsigned long)I2C_CLOCK_HZ);
    Serial.println("===================================");
    Serial.println("Listening...\n");
}
 
void loop() {
    serviceUART();
    serviceI2C();
    delay(1);
}