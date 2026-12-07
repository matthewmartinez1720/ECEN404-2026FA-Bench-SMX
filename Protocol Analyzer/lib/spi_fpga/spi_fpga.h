#ifndef SPI_HANDLER_H
#define SPI_HANDLER_H

#ifndef SPI_FPGA_H
#define SPI_FPGA_H

#include <Arduino.h>
#include <SPI.h>

class SPIHandler {
public:
    SPIHandler(uint8_t csPin, uint32_t spiSpeed = 1000000); // Constructor
    
    void begin(); // Initializes SPI 
    void end();
    
    bool configureAndWaitForResponse(uint16_t protocol, uint32_t timeoutMs = 100000);
    void sendProtocolConfig(uint16_t protocol, uint16_t clear, uint16_t start);
    uint16_t readStatus();
    void readMessage(uint8_t* buffer, size_t maxLength, size_t& actualLength);
    bool isDataReady();
    void resetCommand();
    void setFatalErrorMask(uint8_t mask) { _fatalErrorMask = mask; } // Sets mask before ReadMessage but after configureAndWait


private:
    uint8_t _csPin; // Chip select
    uint32_t _spiSpeed; // Speed of SPI transaction between MCU & FPGA
    SPISettings _spiSettings;
    uint8_t _fatalErrorMask = 0x01;   // default
    
    void select();
    void deselect();
};

#endif // SPI_FPGA_H
#endif // SPI_HANDLER_H