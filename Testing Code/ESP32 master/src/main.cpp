/*
 * ESP32 Master — Byte-Level Protocol Test
 *
 * Commands (upper or lower case):
 *   u = UART   6 bytes: 55 AA 01 02 03 FF
 *   s = SPI    3 transactions (1, 3, 5 bytes), shows MOSI and MISO
 *   i = I2C    write 4 bytes, then read 4 bytes
 *   c = CAN    ID 0x123, 4 bytes: DE AD BE EF
 *   a = all four of the above
 *
 * Overflow tests (each sends more than the FPGA sniffer can store):
 *   1 = UART overflow   0x55 sync byte + 300 data bytes in one burst
 *   2 = SPI  overflow   34 transactions x 8 bytes = 272 pairs  ('o' also works)
 *   3 = I2C  overflow   write 128 + repeated START + read 128, one transaction
 *
 *   h = help (also prints the clock settings)
 */
 
#include <Arduino.h>
#include <SPI.h>
#include <Wire.h>
#include "driver/twai.h"
#include "soc/gpio_sig_map.h"
 
// ============================================================================
//  CLOCK SETTINGS  --  change bus speeds here
// ============================================================================
 
// SPI SCK in Hz
constexpr uint32_t SPI_CLOCK_HZ = 16000000;
 
// I2C SCL in Hz
constexpr uint32_t I2C_CLOCK_HZ = 1000000;
 
// UART baud.  MUST equal UART2_BAUD in the slave.
// The FPGA's autobaud accepts 4800 to 1000000 baud (UART_PROBE_MAX_BAUD).
constexpr uint32_t UART2_BAUD = 1000000;
 
// ============================================================================
//  Pins and addresses
// ============================================================================
constexpr uint8_t I2C_SLAVE_ADDR = 0x08;
constexpr uint8_t LED_PIN        = 2;
 
constexpr int UART2_RX_PIN = 16;
constexpr int UART2_TX_PIN = 17;
 
constexpr int SPI_SCLK_PIN = 18;   // VSPI IO_MUX pins, same as the slave
constexpr int SPI_MISO_PIN = 19;
constexpr int SPI_MOSI_PIN = 23;
constexpr int SPI_CS_PIN   = 5;    // driven by hand, not by the SPI peripheral
 
constexpr int I2C_SDA_PIN = 21;
constexpr int I2C_SCL_PIN = 22;
 
constexpr gpio_num_t CAN_TX_PIN      = GPIO_NUM_25;
constexpr gpio_num_t CAN_TX_DUMMY_RX = GPIO_NUM_26;
 
// ============================================================================
//  Limits and overflow test sizes
// ============================================================================
// What the FPGA keeps per capture (top_new.v)
constexpr size_t FPGA_SPI_MAX_PAIRS  = 256;  // SPI_MAX_PAYLOAD_BYTES / 2
constexpr size_t FPGA_I2C_CAP_BYTES  = 256;  // raw bits incl. ACKs, START..STOP
constexpr size_t FPGA_UART_MAX_BYTES = 256;  // data bytes after the autobaud byte
 
constexpr size_t SPI_MAX_TXN_BYTES = 64;     // ESP32 SPI slave limit without DMA
constexpr size_t WIRE_BUF_BYTES    = 128;    // Arduino-ESP32 Wire buffer size
 
constexpr int    SPI_OVERFLOW_TXNS      = 34;
constexpr size_t SPI_OVERFLOW_TXN_BYTES = 8;
constexpr size_t I2C_OVERFLOW_BYTES     = 128;  // per direction
constexpr size_t UART_OVERFLOW_BYTES    = 300;  // data bytes after the 0x55 sync
 
static_assert(SPI_OVERFLOW_TXN_BYTES <= SPI_MAX_TXN_BYTES,
              "SPI transaction longer than the slave can take");
static_assert(SPI_OVERFLOW_TXNS * SPI_OVERFLOW_TXN_BYTES > FPGA_SPI_MAX_PAIRS,
              "SPI overflow test too small to overflow the FPGA");
static_assert(I2C_OVERFLOW_BYTES <= WIRE_BUF_BYTES,
              "I2C overflow test larger than the Wire buffer");
// I2C frames are 9 bits (8 data + ACK): addr+W, N writes, addr+R, N reads
static_assert(9 * (2 + 2 * I2C_OVERFLOW_BYTES) > 8 * FPGA_I2C_CAP_BYTES,
              "I2C overflow test too small to overflow the FPGA");
static_assert(UART_OVERFLOW_BYTES > FPGA_UART_MAX_BYTES,
              "UART overflow test too small to overflow the FPGA");
 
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
 
// ===================== SPI =====================
void spiTransaction(const uint8_t* txData, size_t len, int txnNum) {
    if (len > SPI_MAX_TXN_BYTES) {
        Serial.printf("  TX%d: %u bytes requested, clamped to %u\n",
                      txnNum, (unsigned)len, (unsigned)SPI_MAX_TXN_BYTES);
        len = SPI_MAX_TXN_BYTES;
    }
    uint8_t rxData[SPI_MAX_TXN_BYTES] = {0};
 
    SPI.beginTransaction(SPISettings(SPI_CLOCK_HZ, MSBFIRST, SPI_MODE0));
    digitalWrite(SPI_CS_PIN, LOW);
    delay(1);
 
    for (size_t i = 0; i < len; i++) {
        rxData[i] = SPI.transfer(txData[i]);
    }
 
    digitalWrite(SPI_CS_PIN, HIGH);
    SPI.endTransaction();
 
    char label[40];
    snprintf(label, sizeof(label), "  TX%d MOSI (%u bytes): ", txnNum, (unsigned)len);
    printHex(label, txData, len);
    snprintf(label, sizeof(label), "  TX%d MISO (%u bytes): ", txnNum, (unsigned)len);
    printHex(label, rxData, len);
}
 
void sendSPI() {
    Serial.println("[SPI] Starting 3 transactions...");
 
    const uint8_t tx1[] = {0x55};
    spiTransaction(tx1, sizeof(tx1), 1);
    delay(100);
 
    const uint8_t tx2[] = {0xDD, 0xAA, 0x11};
    spiTransaction(tx2, sizeof(tx2), 2);
    delay(100);
 
    const uint8_t tx3[] = {0xCA, 0xFE, 0xBA, 0xBE, 0x55};
    spiTransaction(tx3, sizeof(tx3), 3);
 
    Serial.println("[SPI] Done.\n");
}
 
void sendSPIoverflow() {
    Serial.printf("[SPI Overflow] %d transactions x %u bytes = %u pairs (FPGA keeps %u)...\n",
                  SPI_OVERFLOW_TXNS, (unsigned)SPI_OVERFLOW_TXN_BYTES,
                  (unsigned)(SPI_OVERFLOW_TXNS * SPI_OVERFLOW_TXN_BYTES),
                  (unsigned)FPGA_SPI_MAX_PAIRS);
 
    uint8_t tx[SPI_OVERFLOW_TXN_BYTES];
    memset(tx, 0xA5, sizeof(tx));
    for (int i = 1; i <= SPI_OVERFLOW_TXNS; i++) {
        spiTransaction(tx, sizeof(tx), i);
        delay(100);
    }
 
    Serial.printf("  FPGA should stop after transaction %u with trunc = 1.\n",
                  (unsigned)((FPGA_SPI_MAX_PAIRS + SPI_OVERFLOW_TXN_BYTES - 1) /
                             SPI_OVERFLOW_TXN_BYTES));
    Serial.println("[SPI Overflow] Done.\n");
}
 
// ===================== I2C =====================
void sendI2C() {
    Serial.println("[I2C] Write 4 bytes to slave 0x08...");
 
    const uint8_t txData[] = {0x01, 0x02, 0x03, 0x04};
    Wire.beginTransmission(I2C_SLAVE_ADDR);
    Wire.write(txData, sizeof(txData));
    uint8_t err = Wire.endTransmission();
 
    if (err == 0) {
        printHex("  W: [08+W] ", txData, sizeof(txData));
        Serial.println("     ACK");
    } else {
        Serial.printf("  W: ERROR %u (2 = address NACK, 3 = data NACK, 5 = timeout)\n", err);
    }
 
    delay(50);   // gives the slave time to load its reply
 
    Serial.println("[I2C] Read 4 bytes from slave 0x08...");
    uint8_t rx[4];
    size_t got = 0;
    Wire.requestFrom(I2C_SLAVE_ADDR, (uint8_t)sizeof(rx));
    while (Wire.available() && got < sizeof(rx)) rx[got++] = (uint8_t)Wire.read();
 
    if (got > 0) {
        printHex("  R: [08+R] ", rx, got);
    } else {
        Serial.println("  R: No response");
    }
 
    Serial.println("[I2C] Done.\n");
}
 
// The FPGA captures one START..STOP transaction and stores every bit,
// ACKs included, so the transaction has to be longer than
// 8 * FPGA_I2C_CAP_BYTES = 2048 bits.  Wire's buffer is 128 bytes, so a
// single write can't get there (129 frames = 1161 bits).  Write 128, then a
// repeated START and read 128 is 258 frames = 2322 bits, which does.
void sendI2Coverflow() {
    static uint8_t tx[I2C_OVERFLOW_BYTES];
    static uint8_t rx[I2C_OVERFLOW_BYTES];
    for (size_t i = 0; i < I2C_OVERFLOW_BYTES; i++) tx[i] = (uint8_t)i;
 
    const unsigned long bits = 9UL * (2 + 2 * I2C_OVERFLOW_BYTES);
    Serial.printf("[I2C Overflow] Write %u + repeated START + read %u, one transaction\n",
                  (unsigned)I2C_OVERFLOW_BYTES, (unsigned)I2C_OVERFLOW_BYTES);
    Serial.printf("  %lu bits on the wire; FPGA keeps %u -> expect trunc = 1\n",
                  bits, (unsigned)(8 * FPGA_I2C_CAP_BYTES));
 
    Wire.beginTransmission(I2C_SLAVE_ADDR);
    size_t queued = Wire.write(tx, I2C_OVERFLOW_BYTES);
    if (queued < I2C_OVERFLOW_BYTES) {
        Serial.printf("  Wire buffer only took %u bytes\n", (unsigned)queued);
    }
    Wire.endTransmission(false);   // no STOP: the read follows with a repeated START
 
    size_t got = 0;
    Wire.requestFrom(I2C_SLAVE_ADDR, (uint8_t)I2C_OVERFLOW_BYTES);   // Sr, read, STOP
    while (Wire.available() && got < sizeof(rx)) rx[got++] = (uint8_t)Wire.read();
 
    if (got == 0) {
        Serial.println("  No response (address NACK or bus error)");
    } else {
        printHex("  W: [08+W] ", tx, queued);
        printHex("  R: [08+R] ", rx, got);
        // An original-ESP32 slave can't clock-stretch, so it answers the read
        // with whatever it loaded before this transaction, not an echo of it.
        // The bus traffic, which is what the FPGA sees, is the same either way.
        Serial.println("  (read half is not an echo of this write; that's expected)");
    }
 
    Serial.println("[I2C Overflow] Done.\n");
}
 
// ===================== UART =====================
void sendUART() {
    Serial.println("[UART] Sending 6 bytes...");
 
    const uint8_t txData[] = {0x55, 0xAA, 0x01, 0x02, 0x03, 0xFF};
    Serial2.write(txData, sizeof(txData));
    Serial2.flush();   // wait until the last stop bit has left the pin
 
    printHex("  TX: ", txData, sizeof(txData));
    Serial.println("[UART] Done.\n");
}
 
// One unbroken burst: a 0x55 sync byte, then 00 01 02 ... FF 00 01 ...
// 0x55 is alternating bits, so the FPGA's autobaud locks on it and it is
// not recorded (uart_decoder_new.v: the first byte is used by autobaud).
// The FPGA then keeps 256 data bytes, 00..FF, and drops the rest.
// The slave checks the sequence, so a byte it lost shows up there.
void sendUARToverflow() {
    static uint8_t buf[1 + UART_OVERFLOW_BYTES];
    buf[0] = 0x55;
    for (size_t i = 0; i < UART_OVERFLOW_BYTES; i++) buf[1 + i] = (uint8_t)i;
 
    Serial.printf("[UART Overflow] 55 sync + %u data bytes (00..FF repeating) @ %lu baud\n",
                  (unsigned)UART_OVERFLOW_BYTES, (unsigned long)UART2_BAUD);
 
    const uint32_t t0 = micros();
    Serial2.write(buf, sizeof(buf));
    Serial2.flush();
    const uint32_t dt = micros() - t0;
 
    // 8N1 = 10 bits per byte
    const unsigned long ideal =
        (unsigned long)((uint64_t)sizeof(buf) * 10ULL * 1000000ULL / UART2_BAUD);
    Serial.printf("  Sent %u bytes in %lu us (back-to-back minimum %lu us)\n",
                  (unsigned)sizeof(buf), (unsigned long)dt, ideal);
    Serial.printf("  FPGA should keep data bytes 0..%u and drop %u..%u\n",
                  (unsigned)(FPGA_UART_MAX_BYTES - 1), (unsigned)FPGA_UART_MAX_BYTES,
                  (unsigned)(UART_OVERFLOW_BYTES - 1));
    Serial.println("[UART Overflow] Done.\n");
}
 
// ===================== CAN =====================
void sendCAN() {
    Serial.println("[CAN] Initialising TWAI driver...");
 
    // NO_ACK mode: transmit without requiring an ACK from another node.
    // The FPGA sniffer does not send ACK, so normal mode would stall forever.
    twai_general_config_t g_config = TWAI_GENERAL_CONFIG_DEFAULT(
        CAN_TX_PIN, CAN_TX_DUMMY_RX, TWAI_MODE_NO_ACK);
    g_config.alerts_enabled = TWAI_ALERT_TX_SUCCESS | TWAI_ALERT_TX_FAILED |
                              TWAI_ALERT_BUS_ERROR  | TWAI_ALERT_BUS_OFF;
    twai_timing_config_t  t_config = TWAI_TIMING_CONFIG_500KBITS();
    twai_filter_config_t  f_config = TWAI_FILTER_CONFIG_ACCEPT_ALL();
 
    if (twai_driver_install(&g_config, &t_config, &f_config) != ESP_OK) {
        Serial.println("[CAN] Driver install failed.\n");
        return;
    }
 
    // The inverting level-shifter flips the polarity on the wire.
    // Compensate by inverting the TWAI TX signal in the ESP32 GPIO matrix
    // so that the physical pin matches what the HVD251 D pin expects.
    // (pinMatrixOutAttach works on core 2.x and 3.x; gpio_matrix_out() was
    // removed in ESP-IDF 5, so it doesn't compile on Arduino-ESP32 3.x.)
    pinMatrixOutAttach(CAN_TX_PIN, TWAI_TX_IDX, /*invertOut=*/true, /*invertEnable=*/false);
 
    if (twai_start() != ESP_OK) {
        Serial.println("[CAN] Start failed.\n");
        twai_driver_uninstall();
        return;
    }
 
    // Build a standard 11-bit CAN frame
    twai_message_t msg;
    memset(&msg, 0, sizeof(msg));
    msg.identifier       = 0x123;
    msg.extd             = 0;       // standard frame (11-bit ID)
    msg.rtr              = 0;
    msg.ss               = 1;       // single shot: one frame on the wire, no retries
    msg.data_length_code = 4;
    msg.data[0]          = 0xDE;
    msg.data[1]          = 0xAD;
    msg.data[2]          = 0xBE;
    msg.data[3]          = 0xEF;
 
    Serial.println("[CAN] Sending frame...");
    esp_err_t result = twai_transmit(&msg, pdMS_TO_TICKS(1000));
    if (result != ESP_OK) {
        Serial.printf("  Could not queue frame (esp_err=0x%X)\n", result);
    } else {
        // twai_transmit() only queues the frame.  Wait for the controller to
        // finish it: twai_stop() straight away would cut it off mid-frame.
        bool sent = false, failed = false, busError = false;
        const uint32_t start = millis();
        while (!sent && !failed && (millis() - start) < 100) {
            uint32_t alerts = 0;
            if (twai_read_alerts(&alerts, pdMS_TO_TICKS(10)) != ESP_OK) continue;
            if (alerts & TWAI_ALERT_TX_SUCCESS) sent = true;
            if (alerts & (TWAI_ALERT_TX_FAILED | TWAI_ALERT_BUS_OFF)) failed = true;
            if (alerts & TWAI_ALERT_BUS_ERROR) busError = true;
        }
 
        if (sent) {
            Serial.printf("  ID:  0x%03lX\n", (unsigned long)msg.identifier);
            Serial.printf("  DLC: %d\n", msg.data_length_code);
            printHex("  Data: ", msg.data, msg.data_length_code);
        } else if (failed || busError) {
            // The controller reads its own bits back on the RX pin; a bit
            // error means it did not see what it sent.
            Serial.println("  TX failed: bus/bit error. Check that the RX pin sees the bus.");
        } else {
            Serial.println("  TX timed out (no completion within 100 ms)");
        }
    }
 
    twai_stop();
    twai_driver_uninstall();
    Serial.println("[CAN] Done.\n");
}
 
// ===================== Menu =====================
void printClocks() {
    const uint32_t spiActual = spiClockDivToFrequency(spiFrequencyToClockDiv(SPI_CLOCK_HZ));
    Serial.println("Clocks:");
    Serial.printf("  SPI : %lu Hz set, %lu Hz actual\n",
                  (unsigned long)SPI_CLOCK_HZ, (unsigned long)spiActual);
    Serial.printf("  I2C : %lu Hz\n", (unsigned long)Wire.getClock());
    Serial.printf("  UART: %lu baud set, %lu baud actual\n",
                  (unsigned long)UART2_BAUD, (unsigned long)Serial2.baudRate());
}
 
void printMenu() {
    Serial.println();
    printClocks();
    Serial.println();
    Serial.println("Byte-Level Protocols:");
    Serial.println("  u = UART  (6 bytes)");
    Serial.println("  s = SPI   (3 txns: 1, 3, 5 bytes)");
    Serial.println("  i = I2C   (write 4, read 4)");
    Serial.println("  c = CAN   (ID 0x123, 4 bytes: DE AD BE EF)");
    Serial.println("  a = all of the above");
    Serial.println();
    Serial.println("Overflow tests:");
    Serial.printf ("  1 = UART  (55 sync + %u bytes, one burst)\n", (unsigned)UART_OVERFLOW_BYTES);
    Serial.printf ("  2 = SPI   (%d txns x %u bytes; 'o' also works)\n",
                   SPI_OVERFLOW_TXNS, (unsigned)SPI_OVERFLOW_TXN_BYTES);
    Serial.printf ("  3 = I2C   (write %u + Sr + read %u, one transaction)\n",
                   (unsigned)I2C_OVERFLOW_BYTES, (unsigned)I2C_OVERFLOW_BYTES);
    Serial.println();
    Serial.println("  h = help");
    Serial.println();
}
 
// ===================== Main =====================
void setup() {
    Serial.begin(115200);
    delay(1000);
 
    pinMode(LED_PIN, OUTPUT);
    pinMode(SPI_CS_PIN, OUTPUT);
    digitalWrite(SPI_CS_PIN, HIGH);
 
    Serial2.begin(UART2_BAUD, SERIAL_8N1, UART2_RX_PIN, UART2_TX_PIN);
 
    SPI.begin(SPI_SCLK_PIN, SPI_MISO_PIN, SPI_MOSI_PIN, -1);   // CS is manual
 
    Wire.begin(I2C_SDA_PIN, I2C_SCL_PIN);
    Wire.setClock(I2C_CLOCK_HZ);
    Wire.setTimeOut(1000);   // ms; the overflow transaction takes ~23 ms at 100 kHz
 
    Serial.println();
    Serial.println("===================================");
    Serial.println("  ESP32 MASTER - Byte-Level Test");
    Serial.println("===================================");
    printMenu();
}
 
void loop() {
    if (Serial.available()) {
        char cmd = Serial.read();
        if (cmd == '\n' || cmd == '\r') return;
 
        digitalWrite(LED_PIN, HIGH);
 
        switch (cmd) {
            case 'u': case 'U': sendUART(); break;
            case 's': case 'S': sendSPI();  break;
            case 'i': case 'I': sendI2C();  break;
            case 'c': case 'C': sendCAN();  break;
            case 'a': case 'A':
                sendUART(); delay(200);
                sendSPI();  delay(200);
                sendI2C();  delay(200);
                sendCAN();
                break;
            case '1':                     sendUARToverflow(); break;
            case '2': case 'o': case 'O': sendSPIoverflow();  break;
            case '3':                     sendI2Coverflow();  break;
            case 'h': case 'H': printMenu(); break;
            default:
                Serial.printf("> Unknown '%c'. Press 'h' for help.\n", cmd);
                break;
        }
 
        digitalWrite(LED_PIN, LOW);
    }
}
 