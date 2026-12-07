#ifndef RING_BUFFER_H
#define RING_BUFFER_H

#include <Arduino.h>
#include <cstring>

class RingBuffer {
public:
    // Constructor - creates buffer of specified size (default 256 bytes)
    RingBuffer(size_t size = 256);
    
    // Destructor - frees allocated memory
    ~RingBuffer();
    
    // Write data to buffer
    size_t write(const uint8_t* data, size_t length);
    size_t write(uint8_t byte);  // Single byte write
    
    // Read data from buffer (removes data from buffer)
    size_t read(uint8_t* buffer, size_t maxLength);
    
    // Peek at data without removing it
    size_t peek(uint8_t* buffer, size_t maxLength);
    uint8_t peek(size_t index = 0);  // Peek at single byte
    
    // Buffer status
    size_t available() const;        // Bytes available to read
    size_t capacity() const;          // Total buffer capacity
    bool isEmpty() const;
    bool isFull() const;
    
    // Clear buffer
    void clear();
    
    // Advanced: Skip bytes without reading
    bool skip(size_t bytes);

private:
    uint8_t* _buffer;
    size_t _size;
    size_t _head;  // Write position
    size_t _tail;  // Read position
    bool _full;
    
    // Internal helpers
    size_t getContiguousWriteSize() const;
    size_t getContiguousReadSize() const;
    void incrementHead();
    void incrementTail();
};

#endif