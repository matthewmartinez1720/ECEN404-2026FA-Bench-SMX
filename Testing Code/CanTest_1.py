"""
Script: CanTest_1.py
Description: Tests USB-to-CAN transmission using the python-can gs_usb interface.
Hardware: candleLight-compatible USB-to-CAN adapter
Settings: 100 kbps | Hardware Loopback Mode (self-ACK) | Standard 11-bit IDs (0x100+)
Dependencies: python-can, pyusb, libusb-package
"""

"""
Serial Output:
Sent ID 0x100: b'AAAAAAAA'
Sent ID 0x101: b'The quic'
Sent ID 0x102: b'k brown '
Sent ID 0x103: b'fox jump'
Sent ID 0x104: b's over t'
Sent ID 0x105: b'he lazy '
Sent ID 0x106: b'dog 0123'
"""

import libusb_package
import can, time

bus = can.Bus(interface="gs_usb", channel=0, index=0, bitrate=100000)

# Enable hardware loopback mode (0x02) so the controller ACKs itself
GS_CAN_MODE_LOOP_BACK = 0x02
bus.gs_usb.stop()
bus.gs_usb.start(GS_CAN_MODE_LOOP_BACK)

# Test string starts with a dummy frame for automatic bitrate detection of the fpga
test_string = b"AAAAAAAAThe quick brown fox jumps over the lazy dog 0123456789"

# Split into 8-byte chunks and pad the final frame with null bytes (0x00)
chunks = [test_string[i:i+8].ljust(8, b"\x00") for i in range(0, len(test_string), 8)]

try:
    for idx, chunk in enumerate(chunks):
        msg = can.Message(
            arbitration_id=0x100 + idx,  # Increments ID (0x100..0x106) 
            data=list(chunk),
            is_extended_id=False
        )
        try:
            bus.send(msg, timeout=0.5)
            print(f"Sent ID 0x{msg.arbitration_id:03X}: {chunk!r}", flush=True) # Displays ID in hex, then full message of each chunk
        except can.CanError as e:
            print("error:", e, flush=True)
        time.sleep(0.05)
finally:
    print("done")
    bus.shutdown()
