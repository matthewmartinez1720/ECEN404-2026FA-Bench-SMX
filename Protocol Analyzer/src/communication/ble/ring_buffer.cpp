#include "ring_buffer.h"

RingBuffer::RingBuffer(size_t size) 
    : _size(size)
    , _head(0)
    , _tail(0)
    , _full(false) {
    // Allocate buffer memory
    _buffer = new uint8_t[_size];
}

RingBuffer::~RingBuffer() {
    // Free allocated memory
    delete[] _buffer;
}

size_t RingBuffer::write(const uint8_t* data, size_t length) {
    if (length == 0) return 0;
    
    size_t written = 0;
    
    // Write data in chunks
    while (written < length) {
        // Stop writing if buffer is full
        if (isFull()) {
            break;
        }
        
        // Calculates available space before the end of the buffer
        size_t available = _size - _head;
        
        // Calculate how much can be written in this chunk
        size_t toWrite = length - written;
        if (toWrite > available) {
            toWrite = available;
        }
        
        // Don't write past the tail 
        if (!isEmpty() && _head < _tail) {
            // If tail is ahead of head, don't write past tail
            size_t maxBeforeTail = _tail - _head;
            if (toWrite > maxBeforeTail) {
                toWrite = maxBeforeTail;
            }
        } else if (_full) {
            break;
        }
        
        // Write message
        memcpy(_buffer + _head, data + written, toWrite);
        _head += toWrite;
        written += toWrite;
        
        // Wrap head if necessary
        if (_head >= _size) {
            _head = 0;
        }
        
        // Check if buffer is full
        if (_head == _tail) {
            _full = true;
        }
    }
    
    return written;
}

size_t RingBuffer::write(uint8_t byte) {
    return write(&byte, 1);
}

size_t RingBuffer::read(uint8_t* buffer, size_t maxLength) {
    if (isEmpty()) return 0;
    
    size_t read = 0;
    
    // Read data in chunks
    while (read < maxLength && !isEmpty()) {
        // Calculate available data until end of buffer
        size_t available;
        if (_head > _tail) {
            available = _head - _tail;
        } else {
            available = _size - _tail;
        }
        
        // Calculate how much to read in this chunk
        size_t toRead = maxLength - read;
        if (toRead > available) {
            toRead = available;
        }
        
        // Perform the read
        memcpy(buffer + read, _buffer + _tail, toRead);
        _tail += toRead;
        read += toRead;
        
        // Wrap tail if necessary
        if (_tail >= _size) {
            _tail = 0;
        }
        
        // Buffer is no longer full after reading
        _full = false;
    }
    
    return read;
}

size_t RingBuffer::peek(uint8_t* buffer, size_t maxLength) {
    // Save current state
    size_t oldTail = _tail;
    bool oldFull = _full;
    
    // Perform read
    size_t bytesRead = read(buffer, maxLength);
    
    // Restore state
    _tail = oldTail;
    _full = oldFull;
    
    return bytesRead;
}

uint8_t RingBuffer::peek(size_t index) {
    if (isEmpty() || index >= available()) {
        return 0;  // Return 0 if out of bounds
    }
    
    size_t actualIndex = (_tail + index) % _size;
    return _buffer[actualIndex];
}

size_t RingBuffer::available() const {
    if (_full) return _size;
    if (_head >= _tail) return _head - _tail;
    return _size - _tail + _head;
}

size_t RingBuffer::capacity() const {
    return _size;
}

bool RingBuffer::isEmpty() const {
    return (!_full && (_head == _tail));
}

bool RingBuffer::isFull() const {
    return _full;
}

void RingBuffer::clear() {
    _head = 0;
    _tail = 0;
    _full = false;
}

bool RingBuffer::skip(size_t bytes) {
    if (bytes > available()) {
        return false;
    }
    if (bytes == 0) {
        return true;   
    }
    _tail = (_tail + bytes) % _size;
    _full = false;
    return true;
}
