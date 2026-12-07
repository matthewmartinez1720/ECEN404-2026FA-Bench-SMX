#pragma once
#include <Arduino.h>
#include <OneWire.h>

// DS2756 battery gauge reader (voltage, current, accumulated energy into percent)
class CoulombCounter {
public:
    // oneWirePin     : GPIO connected to DS2756 DQ
    // capacity_mAh   : usable battery capacity
    // senseOhms      : sense resistor (20 mOhm chosen)
    CoulombCounter(uint8_t oneWirePin, uint8_t pullupPin,
                   float capacity_mAh, float senseOhms = 0.020f);

    //Initializes coulomb counter
    void begin();

    /* 
    Call every loop. It only talks to the
    DS2756 once per sample interval and integrates using real elapsed time.
    Returns true if the last sample succeeded. 
    */
    bool update();

    uint8_t getPercent() const;      // 0-100
    float   getVoltage() const   { return voltage_V_; }
    float   getCurrent() const   { return current_A_; }
    float   getEnergyWs() const  { return energyWs_; }
    bool    isValid() const      { return valid_; }

    void setSampleIntervalMs(uint32_t ms) { sampleIntervalMs_ = ms; }

private:
    bool readMeasurements(float &voltage_V, float &current_A);
    bool readStoredEnergy(uint16_t &ws);
    bool writeStoredEnergy(uint16_t ws);
    float estimateEnergyFromVoltage(float voltage_V) const;

    OneWire ds_;
    uint8_t pullupPin_;
    float   senseOhms_;
    float   capacityWs_;

    float   voltage_V_ = 0.0f;
    float   current_A_ = 0.0f;
    float   energyWs_  = 0.0f;   
    bool    valid_     = false;

    uint32_t lastSampleMs_     = 0;
    uint32_t sampleIntervalMs_ = 10000;
};