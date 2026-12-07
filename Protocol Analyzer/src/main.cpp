#include <Arduino.h>
#include "interfaces/ble_manager.h"
#include "spi_fpga.h"
#include "communication/ble/protocol_manager.h"
#include <SPI.h> //TEMP
#include "coulomb_counter.h"

/*
pin definitions for devkit
#define LED_PIN 2
#define SCK_PIN 18
#define MOSI_PIN 23
#define MISO_PIN 19
#define CS_PIN 5 */

/*pin definitions for esp32c3-wroom02*/
#define LED_PIN 0
#define SCK_PIN 7
#define CS_PIN 6
#define MOSI_PIN 5
#define MISO_PIN 4

#define ONE_WIRE_PIN 1
#define PULLUP_PIN   3
#define BATTERY_MAH  2500

//Initalize BLE & SPI in that order for proper memory allocation
BLEHandler ble;
SPIHandler spi(CS_PIN, 1000000);  // 1MHz
ProtocolManager protocolManager(spi);
CoulombCounter gauge(ONE_WIRE_PIN, PULLUP_PIN, BATTERY_MAH);

void setup() {
    Serial.begin(115200);
    delay(2000);
    Serial.printf("Build: %s %s\n", __DATE__, __TIME__);
    Serial.println("\n=== Protocol Analyzer v2 (BLE Manager) ===");

    // Initialize BLE Manager
    Serial.println("Initializing BLE...");
    ble.begin("ProtocolAnalyzer v2", LED_PIN, protocolManager);

    // Initialize SPI communication with FPGA (using defined pins)
    Serial.println("Initializing SPI...");
    spi.begin();
    Serial.println("SPI initialized successfully");

    protocolManager.reset();

    gauge.begin(); // Initialize coulomb counter code
    
    Serial.println("System ready");
    Serial.println("Waiting for BLE connection...");
}

void loop() {
    // Update BLE and gauge handler 
    ble.update();
    gauge.update();
    
    // Process protocol state machine
    protocolManager.process();
    
    // Check for BLE commands
    if (ble.hasCommand()) {
        uint16_t cmd = ble.getCommand();
        Serial.printf("Received BLE command: 0x%04X\n", cmd);
        
        // Directly pass command to protocol manager
        if (protocolManager.handleCommand(cmd)) {
            // Command accepted
            ble.sendData("CMD_OK");
            Serial.println("Command accepted");
        } else {
            // Command rejected
            ble.sendData("CMD_ERR");
            Serial.println("Command rejected");
        }
    }

    // Fetch battery level and update the app through BLE every 30 seconds
    static uint32_t lastBattCheck = 0;
    if (millis() - lastBattCheck > 30000) {
        lastBattCheck = millis();
        if (gauge.isValid()) {
            ble.updateBatteryLevel(gauge.getPercent());
            Serial.printf("Batt: %u%%  %.3fV  %.1fmA\n",
                        gauge.getPercent(), gauge.getVoltage(), gauge.getCurrent() * 1000.0f);
        }
    }

    // Check if data is available from FPGA
    if (protocolManager.hasDataAvailable()) {
        uint8_t dataBuffer[1024];
        size_t dataLength;
        
        protocolManager.getData(dataBuffer, dataLength);
        
        if (dataLength > 0) {
            // Send directly via BLE
            ble.sendData(dataBuffer, dataLength);
            
            Serial.printf("Forwarded %d bytes to BLE\n", dataLength);
            
            Serial.print("Data: ");
            for (size_t i = 0; i < dataLength; i++) {
                Serial.printf("%02X ", dataBuffer[i]);
            }
            Serial.println();

            //Reset after sending data
            protocolManager.handleCommand(0x0202);
        }
    }
    
    // Small delay for watchdog
    delay(10);
}
