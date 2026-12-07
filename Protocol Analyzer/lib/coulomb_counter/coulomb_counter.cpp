#include "coulomb_counter.h"

namespace {
// DS2756 1-Wire commands / registers
constexpr uint8_t CMD_SKIP_ROM  = 0xCC;
constexpr uint8_t CMD_READ_DATA = 0x69;
constexpr uint8_t CMD_WRITE_DATA = 0x6C;
constexpr uint8_t REG_VOLTAGE_MSB = 0x0C;  // 0x0C/0x0D voltage, 0x0E/0x0F current
constexpr uint8_t REG_SHADOW_RAM  = 0x20;  // 16-bit energy accumulator

constexpr float VOLTAGE_LSB_V  = 0.00488f;      // 4.88 mV per LSB
constexpr float CURRENT_LSB_V  = 0.000015625f;  // 15.625 uV per LSB across Rsense

// Positive current is charging
constexpr float FULL_VOLTAGE_V   = 4.15f;
constexpr float FULL_TAPER_A     = 0.050f;
constexpr float EMPTY_VOLTAGE_V  = 3.30f;
constexpr float NOMINAL_VOLTAGE_V = 3.7f;
}

CoulombCounter::CoulombCounter(uint8_t oneWirePin, uint8_t pullupPin,
                               float capacity_mAh, float senseOhms)
    : ds_(oneWirePin), pullupPin_(pullupPin), senseOhms_(senseOhms) {
    // mAh -> watt-seconds at nominal voltage. 
    capacityWs_ = (capacity_mAh / 1000.0f) * NOMINAL_VOLTAGE_V * 3600.0f;
    if (capacityWs_ > 65535.0f) capacityWs_ = 65535.0f;
}

void CoulombCounter::begin() {
    pinMode(pullupPin_, OUTPUT);
    digitalWrite(pullupPin_, HIGH);
    delay(100);

    float v = 0, i = 0;
    if (readMeasurements(v, i)) {
        voltage_V_ = v;
        current_A_ = i;

        uint16_t stored = 0;
        if (readStoredEnergy(stored) && stored != 0 && stored != 0xFFFF) {
            energyWs_ = stored;  // resume from last stored value
        } else {
            energyWs_ = estimateEnergyFromVoltage(v); // first boot 
            writeStoredEnergy((uint16_t)energyWs_);
        }
        valid_ = true;
    }
    lastSampleMs_ = millis();
}

bool CoulombCounter::update() {
    uint32_t now = millis();
    if (now - lastSampleMs_ < sampleIntervalMs_) return valid_;

    float dt_s = (now - lastSampleMs_) / 1000.0f;   
    lastSampleMs_ = now;

    float v = 0, i = 0;
    if (!readMeasurements(v, i)) {
        valid_ = false;
        return false;
    }
    voltage_V_ = v;
    current_A_ = i;

    // energy += P*dt, positive is charging
    energyWs_ += i * v * dt_s;

    // Resync at full/empty so drift doesn't build up
    if (i >= 0 && i < FULL_TAPER_A && v >= FULL_VOLTAGE_V) energyWs_ = capacityWs_;
    if (v <= EMPTY_VOLTAGE_V && i < 0)                     energyWs_ = 0;

    if (energyWs_ < 0) energyWs_ = 0;
    if (energyWs_ > capacityWs_) energyWs_ = capacityWs_;

    valid_ = writeStoredEnergy((uint16_t)(energyWs_ + 0.5f));
    return valid_;
}

uint8_t CoulombCounter::getPercent() const {
    float pct = (energyWs_ / capacityWs_) * 100.0f;
    if (pct < 0) pct = 0;
    if (pct > 100) pct = 100;
    return (uint8_t)(pct + 0.5f);
}

bool CoulombCounter::readMeasurements(float &voltage_V, float &current_A) {
    if (!ds_.reset()) return false;
    ds_.write(CMD_SKIP_ROM);
    ds_.write(CMD_READ_DATA);
    ds_.write(REG_VOLTAGE_MSB);

    uint8_t b[4];
    for (int k = 0; k < 4; k++) b[k] = ds_.read();

    // Voltage: 10-bit value, 4.88 mV/LSB
    uint16_t vRaw = ((uint16_t)b[0] << 8) | b[1];
    voltage_V = (vRaw >> 5) * VOLTAGE_LSB_V;

    // Current: signed 12-bit + sign, 15.625 uV/LSB across Rsense
    int16_t cRaw = ((int16_t)b[2] << 8) | b[3];
    int16_t c13  = cRaw >> 3;   // shift keeps the sign
    current_A = (c13 * CURRENT_LSB_V) / senseOhms_;
    return true;
}

bool CoulombCounter::readStoredEnergy(uint16_t &ws) {
    if (!ds_.reset()) return false;
    ds_.write(CMD_SKIP_ROM);
    ds_.write(CMD_READ_DATA);
    ds_.write(REG_SHADOW_RAM);
    uint8_t hi = ds_.read();
    uint8_t lo = ds_.read();
    ws = ((uint16_t)hi << 8) | lo;
    return true;
}

bool CoulombCounter::writeStoredEnergy(uint16_t ws) {
    if (!ds_.reset()) return false;
    uint8_t buf[2] = { (uint8_t)(ws >> 8), (uint8_t)(ws & 0xFF) };
    ds_.write(CMD_SKIP_ROM);
    ds_.write(CMD_WRITE_DATA);
    ds_.write(REG_SHADOW_RAM);
    ds_.write_bytes(buf, 2);
    return true;
}

// Rough linear estimate, only used on first boot
float CoulombCounter::estimateEnergyFromVoltage(float v) const {
    float frac = (v - EMPTY_VOLTAGE_V) / (FULL_VOLTAGE_V - EMPTY_VOLTAGE_V);
    if (frac < 0) frac = 0;
    if (frac > 1) frac = 1;
    return frac * capacityWs_;
}