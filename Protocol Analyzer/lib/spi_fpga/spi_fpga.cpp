#include "spi_fpga.h"
#include <SPI.h>
#include "interfaces/ble_manager.h"

// Create BLE instance 
BLEHandler ble_spi;

/* Define SPI pins - adjust these to match your hardware*/
#define FPGA_MISO   4
#define FPGA_MOSI   5
#define FPGA_SCLK   7
#define FPGA_CS     6


/*pin definitions for devkit
#define FPGA_SCLK 18
#define FPGA_MOSI 23
#define FPGA_MISO 19
#define FPGA_CS 5
*/

// Create SPI instance
SPIClass fpgaSPI(SPI); // change to VSPI if using devkit, SPI if using C3

SPIHandler::SPIHandler(uint8_t csPin, uint32_t spiSpeed)
    : _csPin(csPin),
      _spiSpeed(spiSpeed),
      _spiSettings(spiSpeed, MSBFIRST, SPI_MODE0)
{
    pinMode(_csPin, OUTPUT);
    deselect();
}

void SPIHandler::begin() {
    // Initialize SPI with specific pins like the test code
    fpgaSPI.begin(FPGA_SCLK, FPGA_MISO, FPGA_MOSI, FPGA_CS);
    Serial.println("SPI Master Initialized for FPGA");
}

void SPIHandler::end() {
    fpgaSPI.end();
}

void SPIHandler::select() {
    digitalWrite(_csPin, LOW);
    delayMicroseconds(10);
}

void SPIHandler::deselect() {
    delayMicroseconds(10);
    digitalWrite(_csPin, HIGH);
}

bool SPIHandler::configureAndWaitForResponse(uint16_t protocol, uint32_t timeoutMs) {
    Serial.printf("configureAndWaitForResponse: proto=0x%04X timeout=%d\n", 
                  protocol, timeoutMs);
    
    // Send configuration
    sendProtocolConfig(protocol, 0x0202, 0x0201);
    
    // Wait for ready 
    uint32_t startTime = millis();
    int attempts = 0;
    
    while (millis() - startTime < timeoutMs) {
        attempts++;
        
        uint16_t status = readStatus(); // Function returns value sent by FPGA, expect 0002 if FPGA is ready
        Serial.printf("  Attempt %d: status=0x%04X\n", attempts, status);
        
        if (status == 0x0002 | status == 0x0012) { // changed 0002->0001 per fpga output stream; if read 0 then error
            Serial.printf("Ready after %d ms (%d attempts)\n", 
                         millis() - startTime, attempts);
            return true;
        }
        
        delay(500); 
    }
    
    Serial.printf("Timeout after %d ms (%d attempts)\n", 
                  millis() - startTime, attempts);
    return false;
}

void SPIHandler::sendProtocolConfig(uint16_t protocol, uint16_t clear, uint16_t start) {
    Serial.printf("SPI Send: proto=0x%04X clear=0x%04X start=0x%04X\n", protocol, clear, start);

    fpgaSPI.beginTransaction(_spiSettings);
    digitalWrite(_csPin, LOW);

    // Send all three commands using byte transfers
    uint16_t resp1 = fpgaSPI.transfer16(protocol);
    
    digitalWrite(_csPin, HIGH);
    fpgaSPI.endTransaction();

    delay(1000); 

    fpgaSPI.beginTransaction(_spiSettings);
    digitalWrite(_csPin, LOW);

    uint16_t resp2 = fpgaSPI.transfer16(clear);
    
    digitalWrite(_csPin, HIGH);
    fpgaSPI.endTransaction();

    delay(1000); // 

    fpgaSPI.beginTransaction(_spiSettings);
    digitalWrite(_csPin, LOW);

    uint16_t resp3 = fpgaSPI.transfer16(start);
    
    digitalWrite(_csPin, HIGH);
    fpgaSPI.endTransaction();
    
    Serial.printf("SPI Responses: 0x%04X 0x%04X 0x%04X\n", resp1, resp2, resp3);
}

uint16_t SPIHandler::readStatus() {
    fpgaSPI.beginTransaction(_spiSettings);
    digitalWrite(_csPin, LOW);
    
    // Send a READ_STATUS command (0x8300)
    uint16_t cmd = 0x8300;
    uint16_t status = fpgaSPI.transfer16(cmd);
    
    digitalWrite(_csPin, HIGH);
    fpgaSPI.endTransaction();
    
    return status;
}

void SPIHandler::readMessage(uint8_t* buffer, size_t maxLength, size_t& actualLength) {

    fpgaSPI.beginTransaction(_spiSettings);
    digitalWrite(_csPin, LOW);
                    
    uint16_t errorFlag = fpgaSPI.transfer16(0x8900);

    digitalWrite(_csPin, HIGH);
    fpgaSPI.endTransaction();    

    Serial.printf("Error Flags = %d \n", errorFlag);
    
    uint8_t errorByte = errorFlag & 0xFF;
    buffer[0] = errorByte;   // error byte always goes to the app

    if (errorByte & _fatalErrorMask) {
        actualLength = 1;    // only the error byte is sent
        return;
    }
    

    // Message Length Low Transaction
    fpgaSPI.beginTransaction(_spiSettings);
    digitalWrite(_csPin, LOW);            

    uint16_t msgLengthLow = fpgaSPI.transfer16(0x8400);

    digitalWrite(_csPin, HIGH);
    fpgaSPI.endTransaction();                         

    delay(1);

    // Message Length High Transactions 
    fpgaSPI.beginTransaction(_spiSettings);
    digitalWrite(_csPin, LOW);
    
    uint16_t msgLengthHigh = fpgaSPI.transfer16(0x8500);
    
    digitalWrite(_csPin, HIGH);
    fpgaSPI.endTransaction();
    delay(10);                          
    
    uint16_t msgLength = ((msgLengthHigh << 8) | msgLengthLow) + 1; 

    actualLength = min((size_t)msgLength, maxLength);
    Serial.printf("Message length: %d bytes\n", actualLength);

    
    // Send SET READ ADDRESS command once
    fpgaSPI.beginTransaction(_spiSettings);
    digitalWrite(_csPin, LOW);
    delayMicroseconds(10);                         

    fpgaSPI.transfer16(0x0600);

    digitalWrite(_csPin, HIGH);
    fpgaSPI.endTransaction();
    delay(10); 
    

    // Send dummy byte before reading data, specifically for the first 2 bytes to ensure proper timing
    fpgaSPI.beginTransaction(_spiSettings);
    digitalWrite(_csPin, LOW);
    delayMicroseconds(10);                         

    fpgaSPI.transfer(0x87);

    // Read data stream
    for (size_t i = 1; i < actualLength; i++) {
        buffer[i] = fpgaSPI.transfer(0x00);
    }

    digitalWrite(_csPin, HIGH);
    fpgaSPI.endTransaction();

}

bool SPIHandler::isDataReady() {
    uint16_t status = readStatus();
    return (status == 0x0002);
}

void SPIHandler::resetCommand() {
    // Send reset to FPGA 
    fpgaSPI.beginTransaction(_spiSettings);
    digitalWrite(_csPin, LOW);

    // Send using byte transfers
    fpgaSPI.transfer16(0x55);
    fpgaSPI.transfer16(0x00);
    
    digitalWrite(_csPin, HIGH);
    fpgaSPI.endTransaction();
}

