#include "protocol_manager.h"

// Constructor
ProtocolManager::ProtocolManager(SPIHandler& spi) 
    : _spi(spi)
    , _dataBuffer(256)  // Initialize ring buffer with 256 bytes (capable of at least 1KB)
    , _state(STATE_IDLE)
    , _currentProtocol(PROTOCOL_NONE)
    , _lastError(0)
    , _lastStateChange(0)
    , _stateTimeout(10000)  
    , _retryCount(0) {
    
    Serial.println("ProtocolManager initialized");
}

// Main processing function - call this in loop()
void ProtocolManager::process() {
    switch (_state) {
        case STATE_IDLE:
        case STATE_COMPLETE:
            // Nothing to do in these states
            break;
            
        case STATE_CONFIG_SENT:
            handleConfigSent();
            break;
            
        case STATE_WAITING_READY:
            handleWaitingReady();
            break;       
            
        case STATE_READING_DATA:
            handleReadingData();
            break;
            
        case STATE_ERROR:
            // Auto clear error after timeout
            if (checkTimeout()) {
                Serial.println("Error state timeout - returning to IDLE");
                handleCommand(PROTOCOL_RESET);
                changeState(STATE_IDLE);
            }
            break;
    }
}

// Public method to handle commands from BLE
bool ProtocolManager::handleCommand(uint16_t command) {
    Serial.printf("ProtocolManager handling command: 0x%04X\n", command);
    
    // Only accept commands when idle, complete, or error
    if (_state != STATE_IDLE && _state != STATE_COMPLETE && _state != STATE_ERROR) {
        Serial.println("Cannot accept command - busy");
        return false;
    }
    
    // Route to appropriate handler based on command
    switch (command) {
        // Protocol selection commands
        case PROTOCOL_I2C:
        case PROTOCOL_SPI0:
        case PROTOCOL_SPI1:
        case PROTOCOL_SPI2:
        case PROTOCOL_SPI3:
        case PROTOCOL_TTL:
        case PROTOCOL_RS232:
        case PROTOCOL_RS485:
        case PROTOCOL_RS422:
        case PROTOCOL_CAN:
            return handleProtocolCommand(command);
            
        // System commands
        case PROTOCOL_RESET:
            return handleResetCommand(); // Resets MCU state as well as FPGA 
            
        case PROTOCOL_STATUS:
            return handleStatusCommand(); // Unused by the app at the moment
            
        case PROTOCOL_STOP:
            return handleStopCommand(); 
            
        default:
            Serial.printf("Unknown command: 0x%04X\n", command);
            setError(0xFFFF); // Unknown command error
            return false;
    }
}

// Check if data is available in the buffer
bool ProtocolManager::hasDataAvailable() {
    return !_dataBuffer.isEmpty();
}

// Get data from buffer
void ProtocolManager::getData(uint8_t* buffer, size_t& length) {
    length = _dataBuffer.read(buffer, 1024);
    Serial.printf("Retrieved %d bytes from buffer\n", length);
}

// Reset protocol manager
void ProtocolManager::reset() {
    Serial.println("Resetting ProtocolManager");
    _dataBuffer.clear();
    _currentProtocol = PROTOCOL_NONE;
    _lastError = 0;
    _retryCount = 0;
    changeState(STATE_IDLE);
}

// Private State Handlers

void ProtocolManager::handleConfigSent() {
    Serial.println("Sending protocol configuration to FPGA");
    
    // Send protocol configuration (protocol, clear=0, start=1)
    _spi.sendProtocolConfig(_currentProtocol, 0x0000, 0x0001);
    
    changeState(STATE_WAITING_READY);
}

void ProtocolManager::handleWaitingReady() {
    // Read status from FPGA
    uint16_t status = _spi.readStatus();
    
    if (status == 0x0083) { // READY status
        Serial.println("FPGA ready - moving to address set");
        changeState(STATE_ADDRESS_SET);
        _retryCount = 0; // Reset retry count on success
    } 
    else if (checkTimeout()) {
        _retryCount++;
        if (_retryCount < 3) {
            Serial.printf("Timeout waiting for ready, retry %d/3...\n", _retryCount);
            changeState(STATE_CONFIG_SENT); // Retry configuration
        } else {
            setError(0x0001); // Timeout error
            Serial.println("Failed to get ready status");
        }
    }
}


void ProtocolManager::handleReadingData() {
    uint8_t tempBuffer[1024];
    size_t actualLength = 0;
    
    Serial.println("Reading data from FPGA");
    
    // Read message from FPGA
    _spi.readMessage(tempBuffer, 1024, actualLength);
    
    if (actualLength > 0) {
        // Store in ring buffer
        size_t written = _dataBuffer.write(tempBuffer, actualLength); 
        Serial.printf("Read %d bytes from FPGA, stored %d bytes in buffer\n", 
                     actualLength, written);
        
        changeState(STATE_COMPLETE);
    } 
    else if (checkTimeout()) {
        setError(0x0002); // Read timeout error
        Serial.println("Timeout reading data from FPGA");
    }

    else Serial.println("you need to fix this");
}

// Private Command Handlers

bool ProtocolManager::handleProtocolCommand(uint16_t protocol) {
    Serial.printf("Setting protocol to 0x%04X\n", protocol);
    
    _currentProtocol = protocol;   
    bool isSpi0to3 = (protocol == PROTOCOL_SPI0 || protocol == PROTOCOL_SPI1 ||
                      protocol == PROTOCOL_SPI2 || protocol == PROTOCOL_SPI3);
    _spi.setFatalErrorMask(isSpi0to3 ? 0x03 : 0x01);

    // Directly configure and wait
    if (_spi.configureAndWaitForResponse(protocol, 50000)) {
        // read data
        uint8_t tempBuffer[1024];
        size_t actualLength = 0;
        delayMicroseconds(500); // DEBUG: Short delay to ensure FPGA is ready to send data
        _spi.readMessage(tempBuffer, 1024, actualLength);
        
        if (actualLength > 0) {
            _dataBuffer.write(tempBuffer, actualLength);
            Serial.printf("Read %d bytes\n", actualLength);
            return true;
        } else {
            setError(0x1FFF); // No data error, this error is now obsolete since the buffer will always at least have the error byte
            return false;
        }
    } else {
        setError(0xFFFF); // Protocol setup failed
        return false;
    }
}

/**/
bool ProtocolManager::handleResetCommand() {
    Serial.println("Executing reset command");
    
    _spi.resetCommand();
    
    // Clear local state
    _dataBuffer.clear();
    _currentProtocol = PROTOCOL_NONE;
    _spi.setFatalErrorMask(0x01);
    _lastError = 0;
    changeState(STATE_IDLE);
    
    return true;
}

bool ProtocolManager::handleStatusCommand() {
    Serial.println("Executing status command");
    
    uint16_t fpgaStatus = _spi.readStatus();
    uint16_t systemStatus = (_state << 8) | (fpgaStatus & 0xFF);
    
    Serial.printf("System status: 0x%04X, FPGA status: 0x%04X\n", 
                  _state, fpgaStatus);
    
    return true;
}

bool ProtocolManager::handleStopCommand() {
    Serial.println("Executing stop command");
    changeState(STATE_IDLE);
    return true;
}

// Private Helper Methods

void ProtocolManager::changeState(ProtocolState newState) {
    Serial.printf("State change: %d -> %d\n", _state, newState);
    _state = newState;
    _lastStateChange = millis();
}

bool ProtocolManager::checkTimeout() {
    return (millis() - _lastStateChange) > _stateTimeout;
}

void ProtocolManager::setError(uint16_t errorCode) {
    _lastError = errorCode;
    _state = STATE_ERROR;
    _lastStateChange = millis();
    Serial.printf("Error set: 0x%04X\n", errorCode);
}