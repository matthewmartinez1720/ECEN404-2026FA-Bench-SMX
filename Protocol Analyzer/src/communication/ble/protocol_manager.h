#ifndef PROTOCOL_MANAGER_H
#define PROTOCOL_MANAGER_H

#include <Arduino.h>
#include "spi_fpga.h"
#include "ring_buffer.h"

// Protocol definitions
enum ProtocolType : uint16_t {
    PROTOCOL_SPI0 = 0x0001,
    PROTOCOL_SPI1 = 0x0011,
    PROTOCOL_SPI2 = 0x0021,
    PROTOCOL_SPI3 = 0x0031,
    PROTOCOL_I2C = 0x0002,
    PROTOCOL_TTL = 0x0003,
    PROTOCOL_RS232 = 0x0004,
    PROTOCOL_RS485 = 0x0005,
    PROTOCOL_RS422 = 0x0006,
    PROTOCOL_CAN = 0x0007,
    PROTOCOL_RESET = 0x0202,     // Reset FPGA
    PROTOCOL_STATUS = 0x8300,    // Query status
    PROTOCOL_STOP = 0x00FD,       // Stop current operation
    PROTOCOL_NONE = 0xFFFF
};

// Protocol states
enum ProtocolState {
    STATE_IDLE,
    STATE_CONFIG_SENT,
    STATE_WAITING_READY,
    STATE_ADDRESS_SET,
    STATE_READING_DATA,
    STATE_COMPLETE,
    STATE_ERROR
};

class ProtocolManager {
public:
    // Constructor - takes reference to SPI handler
    ProtocolManager(SPIHandler& spi);
    
    // Main processing function (call in loop())
    void process();
    
    // Handle command from BLE
    bool handleCommand(uint16_t command);
    
    // Check if data is available to read
    bool hasDataAvailable();
    
    // Get data from buffer (call when hasDataAvailable() is true)
    void getData(uint8_t* buffer, size_t& length);
    
    // Get current state
    ProtocolState getState() { return _state; }
    
    // Get last error code
    uint16_t getLastError() { return _lastError; }
    
    // Reset the protocol manager
    void reset();

private:
    // Reference to SPI handler
    SPIHandler& _spi;
    
    // Data buffer for storing received messages
    RingBuffer _dataBuffer;
    
    // State variables
    ProtocolState _state;
    uint16_t _currentProtocol;
    uint16_t _lastError;
    uint32_t _lastStateChange;
    uint32_t _stateTimeout;
    uint8_t _retryCount;
    
    // Private state handler methods
    void handleConfigSent();
    void handleWaitingReady();
    void handleReadingData();
    
    // Helper methods
    void changeState(ProtocolState newState);
    bool checkTimeout();
    void setError(uint16_t errorCode);  
    
    // Command handlers
    bool handleProtocolCommand(uint16_t protocol);
    bool handleResetCommand();
    bool handleStatusCommand();
    bool handleStopCommand();
};

#endif