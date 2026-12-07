#ifndef BLE_HANDLER_H
#define BLE_HANDLER_H

#include <Arduino.h>
#include <functional>
#include "../src/communication/ble/protocol_manager.h"

// Forward declarations for NimBLE types
class NimBLEServer;
class NimBLECharacteristic;
class NimBLEAdvertising;

class BLEHandler {
public:
    // Constructor
    BLEHandler();
    
    // Initialize BLE with device name, led pin and reference to ProtocolManager
    void begin(const char* deviceName, int ledPin, ProtocolManager& protocolManager);
    
    // Start/stop advertising
    void startAdvertising();
    void stopAdvertising();
    
    // Main loop function 
    void update();
    
    // Send data to mobile app 
    void sendData(uint8_t* data, size_t length);
    void sendData(const char* data); // for strings
    void updateBatteryLevel(uint8_t percent); // battery life monitor 
    
    // Check if new command received
    bool hasCommand();
    
    // Get received command (returns 16-bit command value)
    uint16_t getCommand();

    
    // Check connection status
    bool isConnected();
    
    // Get number of connected devices
    int getConnectionCount();

private:
    class ServerCallbacks;
    class CharacteristicCallbacks;
    
    // Private members
    NimBLEServer* _pServer;
    NimBLECharacteristic* _pTxCharacteristic; // Variable for primary data transfer
    NimBLECharacteristic* _pRxCharacteristic; // Variable for start/stop signals from app
    NimBLEAdvertising* _pAdvertising;
    NimBLECharacteristic* _pBatteryCharacteristic; // Characteristic for battery life monitor
    uint8_t _lastBatteryLevel; // Variable for battery monitor
    ProtocolManager* _pProtocolManager; 
    bool _deviceConnected;
    uint16_t _connHandle;
    bool _oldDeviceConnected;
    uint16_t _lastCommand;
    bool _commandAvailable;
    int _ledPin;
    unsigned long _lastHeartbeat;
    char _deviceName[32];

    // Internal methods
    void updateLED();
    void sendHeartbeat();
};

#endif
