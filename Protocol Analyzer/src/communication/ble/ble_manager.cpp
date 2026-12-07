
#include "interfaces/ble_manager.h"
#include "protocol_manager.h"
#include "config/ble_uuids.h"
#include <NimBLEDevice.h>

// Server Callbacks Implementation
class BLEHandler::ServerCallbacks : public NimBLEServerCallbacks {
public:
    ServerCallbacks(BLEHandler* handler) : _handler(handler) {}
    
    void onConnect(NimBLEServer* pServer, NimBLEConnInfo& connInfo) override {
        _handler->_deviceConnected = true;
        _handler->_oldDeviceConnected = true;
        _handler->_connHandle = connInfo.getConnHandle();
        Serial.println("Client connected");
        Serial.print("  Address: ");
        Serial.println(connInfo.getAddress().toString().c_str());
    }
    
    void onDisconnect(NimBLEServer* pServer, NimBLEConnInfo& connInfo, int reason) override {
        _handler->_deviceConnected = false;
        _handler->_connHandle = BLE_HS_CONN_HANDLE_NONE;
        Serial.println("Client disconnected");
    }
    
private:
    BLEHandler* _handler;
};

// Characteristic Callbacks Implementation
class BLEHandler::CharacteristicCallbacks : public NimBLECharacteristicCallbacks {
public:
    CharacteristicCallbacks(BLEHandler* handler) : _handler(handler) {}
    
    void onWrite(NimBLECharacteristic* pChar, NimBLEConnInfo& connInfo) override {
        std::string value = pChar->getValue();
        
        if (value.length() > 0) {
            Serial.print("Received BLE command: ");
            
            // Debug print
            for (int i = 0; i < value.length(); i++) {
                Serial.print("0x");
                Serial.print((uint8_t)value[i], HEX);
                Serial.print(" ");
            }
            Serial.println();
            
            // Parse the command (expecting 2-byte protocol command)
            if (value.length() >= 2) {
                uint16_t command = ((uint8_t)value[0] << 8) | (uint8_t)value[1];
                Serial.printf("→ Protocol command: 0x%04X\n", command);
                
                // Call handleCommand on the ProtocolManager instance
                if (_handler->_pProtocolManager != nullptr) {
                    _handler->_pProtocolManager->handleCommand(command);
                } else {
                    Serial.println("ERROR: ProtocolManager pointer is null!");
                }
            }
            
        }
    }
    
    void onRead(NimBLECharacteristic* pChar, NimBLEConnInfo& connInfo) override {
        Serial.println("Characteristic read by client");
    }
    
    void onSubscribe(NimBLECharacteristic* pChar, NimBLEConnInfo& connInfo, uint16_t subValue) override {
        Serial.print("Client subscribed with value: ");
        Serial.println(subValue);
    }
    
private:
    BLEHandler* _handler;
};

// BLEHandler Public Methods
BLEHandler::BLEHandler() 
    : _pServer(nullptr)
    , _pTxCharacteristic(nullptr)
    , _pRxCharacteristic(nullptr)
    , _pAdvertising(nullptr)
    , _pBatteryCharacteristic(nullptr) // For battery monitor
    , _lastBatteryLevel(0xFF) // For battery monitor
    , _pProtocolManager(nullptr)
    , _deviceConnected(false)
    , _oldDeviceConnected(false)
    , _lastCommand(0)
    , _commandAvailable(false)
    , _ledPin(-1)
    , _lastHeartbeat(0) {
    memset(_deviceName, 0, sizeof(_deviceName));
}

void BLEHandler::begin(const char* deviceName, int ledPin, ProtocolManager& protocolManager) {
    // Store the ProtocolManager reference
    _pProtocolManager = &protocolManager;
    
    // Store parameters
    strncpy(_deviceName, deviceName, sizeof(_deviceName) - 1);
    _ledPin = ledPin;
    
    if (_ledPin >= 0) {
        pinMode(_ledPin, OUTPUT);
        digitalWrite(_ledPin, LOW);
    }
    
    Serial.println("\n=== Initializing BLE Handler ===");
    Serial.printf("Device Name: %s\n", deviceName);
    Serial.printf("Service UUID: %s\n", SERVICE_UUID.toString().c_str());
    Serial.printf("RX Characteristic UUID: %s\n", RX_CHARACTERISTIC_UUID.toString().c_str());
    Serial.printf("TX Characteristic UUID: %s\n", TX_CHARACTERISTIC_UUID.toString().c_str());
    Serial.printf("Battery Characteristic UUID: %s\n", BATTERY_CHARACTERISTIC_UUID.toString().c_str());

    // 1. Initialize NimBLE device
    NimBLEDevice::init(deviceName);

    // Set power level
    NimBLEDevice::setPower(ESP_PWR_LVL_P9); // +9dBm

    // 2. Create Server with callbacks
    _pServer = NimBLEDevice::createServer();
    _pServer->setCallbacks(new ServerCallbacks(this));

    // 3. Create Service
    NimBLEService* pService = _pServer->createService(SERVICE_UUID);

    // 4. Create Characteristics
    // RX Characteristic (for receiving commands from phone)
    _pRxCharacteristic = pService->createCharacteristic(
        RX_CHARACTERISTIC_UUID,  
        NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_NR
    );
    
    // TX Characteristic (for sending fpga data to phone)
    _pTxCharacteristic = pService->createCharacteristic(
        TX_CHARACTERISTIC_UUID,  
        NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::NOTIFY | NIMBLE_PROPERTY::INDICATE
    );

    // Battery Characteristic (for sending battery percentage to phone)
    _pBatteryCharacteristic = pService->createCharacteristic(
        BATTERY_CHARACTERISTIC_UUID,
        NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::NOTIFY
    );

    // 5. Set Callbacks
    _pRxCharacteristic->setCallbacks(new CharacteristicCallbacks(this));

    // 6. Set initial values
    _pTxCharacteristic->setValue("Ready");
    uint8_t initialBatt = 100;
    _pBatteryCharacteristic->setValue(&initialBatt, 1);
   

    // 7. Start the service
    pService->start();
    
    // 8. Configure advertising
    _pAdvertising = NimBLEDevice::getAdvertising();
    _pAdvertising->setName(deviceName);
    _pAdvertising->addServiceUUID(pService->getUUID()); // Main service
    _pAdvertising->setMinInterval(400);
    _pAdvertising->setMaxInterval(800);
    
    // Enable scan response
    _pAdvertising->enableScanResponse(true);

    Serial.println("BLE Handler initialized successfully");
    
    // Start advertising by default
    startAdvertising();
}

void BLEHandler::startAdvertising() {
    if (_pAdvertising) {
        _pAdvertising->start();
        Serial.printf("Advertising as: %s\n", _deviceName);
        Serial.println("Waiting for connection...");
    }
}

void BLEHandler::stopAdvertising() {
    if (_pAdvertising) {
        _pAdvertising->stop();
    }
}

void BLEHandler::update() {
    // Update connection status
    if (_pServer) {
        _deviceConnected = (_pServer->getConnectedCount() > 0);
    }
    
    // Handle disconnection
    if (!_deviceConnected && _oldDeviceConnected) {
        Serial.println("Device disconnected - restarting advertising");
        delay(500); // give bluetooth stack time to get ready
        startAdvertising();
        _oldDeviceConnected = false;
    }
    
    // Handle connection
    if (_deviceConnected && !_oldDeviceConnected) {
        Serial.println("Device connected");
        _oldDeviceConnected = true;
        _lastHeartbeat = millis(); // Reset heartbeat timer on connect
    }
    
    // Update LED status
    updateLED();
    
    // Send heartbeat if connected
    if (_deviceConnected) {
        //sendHeartbeat(); // heartbeat message off for now
    }
}

void BLEHandler::updateBatteryLevel(uint8_t percent) {
    if (!_pBatteryCharacteristic) return;
    if (percent > 100) percent = 100;
    if (percent == _lastBatteryLevel) return;   // only notify on change

    _lastBatteryLevel = percent;
    _pBatteryCharacteristic->setValue(&percent, 1);

    if (_deviceConnected) {
        _pBatteryCharacteristic->notify();
    }
}

void BLEHandler::sendData(uint8_t* data, size_t length) {
    if (!_deviceConnected || !_pTxCharacteristic) return;

    size_t mtu = _pServer->getPeerMTU(_connHandle) - 3;
    // reserve a couple bytes for your own chunk header
    size_t chunkPayload = mtu - 2;

    uint16_t totalChunks = (length + chunkPayload - 1) / chunkPayload;
    for (uint16_t i = 0; i < totalChunks; i++) {
        size_t offset = i * chunkPayload;
        size_t thisChunk = min(chunkPayload, length - offset);

        uint8_t packet[thisChunk + 2];
        packet[0] = i;              // chunk index
        packet[1] = totalChunks;    // total chunk count, so the app knows when it's done
        memcpy(&packet[2], data + offset, thisChunk);

        _pTxCharacteristic->setValue(packet, thisChunk + 2);
        _pTxCharacteristic->indicate();   // waits for client ack before returning 
    }
}

void BLEHandler::sendData(const char* data) {
    if (!_deviceConnected || !_pTxCharacteristic) {              
        return;
    }
    
    size_t length = strlen(data);
    sendData((uint8_t*)data, length);
}

bool BLEHandler::hasCommand() {
    bool available = _commandAvailable;
    if (available) {
        _commandAvailable = false; // Set to false when checked
    }
    return available;
}

uint16_t BLEHandler::getCommand() {
    return _lastCommand;
}

bool BLEHandler::isConnected() {
    return _deviceConnected;
}

int BLEHandler::getConnectionCount() {
    return (_pServer) ? _pServer->getConnectedCount() : 0;
}

// Private Methods

void BLEHandler::updateLED() {
    if (_ledPin < 0) return;
    
    static unsigned long lastBlink = 0;
    static bool ledState = false;
    
    if (_deviceConnected) {
        // Solid LED when connected
        digitalWrite(_ledPin, HIGH);
    } else {
        // Blink LED when advertising/disconnected
        if (millis() - lastBlink > 2000) {
            lastBlink = millis();
            ledState = !ledState;
            digitalWrite(_ledPin, ledState);
        }
    }
}

void BLEHandler::sendHeartbeat() {
    // Send heartbeat every 10 seconds
    if (millis() - _lastHeartbeat > 10000) {
        _lastHeartbeat = millis();
        
        char heartbeatMsg[50];
        snprintf(heartbeatMsg, sizeof(heartbeatMsg), "HB:%lu", millis() / 1000);
        sendData(heartbeatMsg);
    }
}
