#pragma once
#include <NimBLEDevice.h>

#define SERVICE_UUID        NimBLEUUID("180F")  // Custom service

// Characteristic UUIDs - must be unique within service
#define TX_CHARACTERISTIC_UUID NimBLEUUID("1820")  // For sending data TO phone
#define RX_CHARACTERISTIC_UUID NimBLEUUID("1821")  // For receiving data FROM phone
#define BATTERY_CHARACTERISTIC_UUID NimBLEUUID("9378712c-f1e9-48ee-8ab6-93dad310e0c0")  // For sending battery data to app