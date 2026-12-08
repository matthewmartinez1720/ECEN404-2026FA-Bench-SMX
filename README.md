# Bench SMX: Portable Protocol Analyzer

**ECEN 403/404 Senior Capstone, Texas A&M University (Fall 2026)**

Bench SMX is a handheld serial-bus analyzer. You clip its probes onto a target bus, choose a protocol in the phone app, and the decoded traffic appears on your phone.
An FPGA does the decoding at full bus speed. An ESP32-C3 moves the results from the FPGA to the app over Bluetooth Low Energy (BLE).

| Protocol | Interfaces | Range |
|---|---|---|
| SPI | 4-wire, modes 0–3 | SCLK up to 16 MHz |
| I2C | 2-wire | up to 1 MHz |
| UART | TTL, RS-232, RS-485, RS-422 | auto-baud, up to 1 Mbaud |
| CAN | single-wire probe after the transceiver | auto-bitrate, 10 kbit/s – 1 Mbit/s |

---

## System architecture

```
 Target bus ──► Probe front end ──► XC3S200A FPGA ──SPI──► ESP32-C3 ──BLE──► Phone app
  (SPI/I2C/       (level shifting,     decoders +      1 MHz       BLE server,
   UART/CAN)       RS-232/485/422,     capture RAM     mode 0      battery gauge
                   CAN transceivers)   @ 64 MHz
```

1. The app sends a 16-bit protocol command to the ESP32 over BLE.
2. The ESP32 writes that protocol to the FPGA and starts a capture.
3. The FPGA decoder for that protocol watches the probe pins. It writes compact binary records into block RAM. A capture ends when the bus goes idle, the buffer fills, or an error occurs.
4. The ESP32 polls the FPGA status register until the capture is done. It then reads the error byte, the length, and the record stream.
5. The ESP32 sends the app one packet: `[ERR][record stream]`. The app turns the records into readable transactions.

---

## Repository layout

| Folder | Contents |
|---|---|
| `FPGA Firmware/` | Verilog source for the XC3S200A, plus `top.ucf` (pin and timing constraints) |
| `Protocol Analyzer/` | ESP32-C3 firmware (PlatformIO, Arduino framework): BLE server, FPGA SPI driver, battery gauge |
| `Testing Code/` | Bench test tools: an ESP32 traffic generator ("master"), an ESP32 target device ("slave"), and a USB-to-CAN Python script |
| `404 Presentations/` | Status update decks, demo slides and the final presentation |

---

## FPGA firmware

**Target:** Xilinx Spartan-3A XC3S200A-4VQ100
**Toolchain:** Xilinx ISE 14.7
**Clock:** 50 MHz oscillator (pin P43) → DCM (`clk_gen`) → 64 MHz system clock

### Modules

| File | Purpose |
|---|---|
| `top.v` | Top level. Selects the protocol, enables the decoder, and holds the 1024-byte capture buffer. Connects everything to `MCU_link`. |
| `clk_gen.v` | DCM wrapper (50 MHz → 64 MHz). `RST_IN` is tied to `1'b0`. |
| `MCU_link.v` | SPI slave that serves the ESP32 (see the register map below) |
| `glitch_filter.v` | Synchronizer and glitch filter on every probe input. A new level must hold for N samples: 2 for SPI, 5 for the other protocols. |
| `SPI_decoder.v` | SPI modes 0–3. Samples at 64 MHz. Stores MOSI/MISO byte pairs for each CS transaction. |
| `I2C_decoder.v` | START, STOP and repeated START, addresses and data, ACK/NACK |
| `UART_autobaud.v` | Measures the bit time from the line's edges and locks a baud estimate |
| `UART_decoder.v` | 16× oversampled UART receiver that uses the locked bit time. Shared by all four UART interfaces. |
| `CAN_decoder.v` | Bit-rate detection, bit de-stuffing, standard and extended IDs, RTR, DLC, data, and CRC-15 check |

### Building

1. Create an ISE 14.7 project for the **XC3S200A, VQ100, speed grade -4**.
2. Add every `.v` file in `FPGA Firmware/` and set `top.v` as the top module.
3. Add `top.ucf` as the constraints file. It sets the pin locations, LVCMOS33 I/O and a 20 ns period on `clk_in`.
4. Run Synthesize → Implement Design → Generate Programming File.
5. Load the `.bit` file over JTAG with iMPACT. For a configuration that survives power-off, generate a PROM file and program the configuration flash.

**Resource and timing summary (64 MHz):** about 84% of slices and 3 of 16 block RAMs used. Setup slack is 1.532 ns and hold slack is 0.638 ns. The best achievable period is 14.093 ns (about 71 MHz).

> **XST note:** ISE 14.7 XST can mis-evaluate part-selects of integer parameters when they are used in logic (for example `PARAM[15:0]`). The firmware therefore copies those constants into sized localparams first, such as `localparam [15:0] MIN_TICKS_W = MIN_BIT_TICKS;`. Keep this pattern when you add parameters. A bug of this kind does not show up in behavioral simulation. Use the post-place-and-route simulation model to catch it.

### Pinout (`top.ucf`)

| Signal | Pin | | Signal | Pin |
|---|---|---|---|---|
| `clk_in` (50 MHz) | P43 | | `i2c_scl_i` | P34 |
| `mcu_sclk_i` | P41 | | `i2c_sda_i` | P35 |
| `mcu_cs_n_i` | P44 | | `probe_uart_ttl_rx_i` | P37 |
| `mcu_mosi_i` | P49 | | `probe_uart_rs232_rx_i` | P10 |
| `mcu_miso_o` | P50 | | `probe_uart_rs485_rx_i` | P6 |
| `spi_sclk_i` | P32 | | `probe_uart_rs422_rx_i` | P9 |
| `spi_cs_n_i` | P33 | | `probe_can_rx_i` | P3 |
| `spi_mosi_i` | P20 | | `CAN_drive` | P4 |
| `spi_miso_i` | P28 | | `slope_control` | P5 |

### Capture limits and timeouts (`top.v` parameters)

| Protocol | Limit per capture | Idle timeout |
|---|---|---|
| SPI | 512 payload bytes (256 MOSI + 256 MISO) | 1 s |
| I2C | 256 bytes | 1 s |
| UART | 256 output bytes | 128 idle bit times after the last byte |
| CAN | 256 bytes. Only whole frame records are kept. A frame that would not fit is dropped and `ERR[4]` is set. | 20 s (`CAN_IDLE_TIMEOUT`) |

---

## ESP32 firmware (`Protocol Analyzer/`)

**Target:** ESP32-C3-WROOM-02 (`esp32-c3-devkitm-1`), 160 MHz, Arduino framework
**Libraries:** NimBLE-Arduino ^2.3.7, SPI, OneWire

### Build and flash

```bash
cd "Protocol Analyzer"
pio run -e master -t upload      # ESP32-C3 board (upload_port COM4)
pio device monitor -b 115200     # expect the build timestamp, then "System ready"
```

There is also a `masterdev` environment for an ESP32 DevKit on COM3. To build for the DevKit, swap the commented-out DevKit pins (SCK 18, MOSI 23, MISO 19, CS 5, LED 2) into `main.cpp` and `spi_fpga.cpp`, and change the SPI instance to `VSPI`. Edit `upload_port` in `platformio.ini` to match your machine.

### ESP32-C3 pins

| Signal | GPIO |
|---|---|
| FPGA SCLK | 7 |
| FPGA CS | 6 |
| FPGA MOSI | 5 |
| FPGA MISO | 4 |
| 1-Wire (battery gauge) | 1 |
| Status LED | 0 |

### BLE interface

| Item | Value |
|---|---|
| Device name | `ProtocolAnalyzer v2` |
| Service UUID | `0x180F` |
| TX characteristic (data notifications to the app) | `0x1820` |
| RX characteristic (commands from the app) | `0x1821` |
| Battery characteristic | `9378712c-f1e9-48ee-8ab6-93dad310e0c0` |

The app writes a 16-bit command to the RX characteristic. The ESP32 replies `CMD_OK` if it accepts the command and `CMD_ERR` if it rejects it. It accepts commands only in the IDLE, COMPLETE or ERROR state. The ESP32 forwards a protocol command to the FPGA unchanged, so the command word is the FPGA protocol byte (see the next section).

| Command | Value |
|---|---|
| Reset FPGA and ESP32 state | `0x0202` |
| Status (printed to the serial port) | `0x8300` |
| Stop / return to IDLE | `0x00FD` |

Every 30 s the ESP32 reads the battery gauge (2500 mAh pack) and notifies the app of the charge percentage.

---

## ESP32 ↔ FPGA link

The link is SPI mode 0 at 1 MHz with the ESP32 as master. Each command is a separate chip-select transaction of two bytes:

```
byte 0: {R/W, addr[6:0]}    R/W = 1 for a read
byte 1: write data, or 0x00 for a read (the read value comes back on MISO in this byte)
```

### Register map

| Addr | Name | Access | Bits |
|---|---|---|---|
| `0x00` | PROTO | W | `[2:0]` protocol, `[5:4]` SPI probe mode `{CPOL, CPHA}` |
| `0x02` | CTRL | W | `[0]` START, `[1]` CLEAR |
| `0x03` | STATUS | R | `[0]` busy, `[1]` done |
| `0x04` / `0x05` | LEN_LO / LEN_HI | R | Length of the record stream in bytes |
| `0x06` / `0x08` | RADDR_LO / RADDR_HI | W | Read pointer into the capture buffer |
| `0x07` | DATA | R | Stream read with auto-increment |
| `0x09` | ERR | R | Error flags of the selected decoder |
| `0x0A` | SPI_MODE | R | `{CPOL, CPHA}` |
| `0x0F` | ID | R | `0x5A` |
| `0x55` | RESET | W | Key `0x00` triggers a soft reset |

### Protocol codes (PROTO `[2:0]`)

| Code | Protocol | Command word sent by the app |
|---|---|---|
| 1 | SPI | `0x0001` / `0x0011` / `0x0021` / `0x0031` for modes 0 / 1 / 2 / 3 |
| 2 | I2C | `0x0002` |
| 3 | UART TTL | `0x0003` |
| 4 | CAN | `0x0004` |
| 5 | UART RS-232 | `0x0005` |
| 6 | UART RS-485 | `0x0006` |
| 7 | UART RS-422 | `0x0007` |

### Capture sequence

```
00 PP          select the protocol (PP = protocol byte)
02 02          clear
02 01          start
83 00  ...     poll STATUS until it reads 0x02 (done)
89 00          read ERR
84 00, 85 00   read LEN low and high
06 00          set the read address to 0
87 00 00 ...   read LEN bytes of data in one CS transaction
55 00          soft reset (when needed)
```

---

## Data format

Each packet sent to the app is `[ERR][record stream]`. If the error byte has a bit set in the ESP32's fatal mask, the packet contains only the error byte. The mask is `0x03` for SPI and `0x01` for every other protocol, where bit 0 means the line was not idle when the capture started. All multi-byte fields are MSB first.

### Record formats

**SPI** (one record per CS transaction)
```
{err, trunc, 00, bit_len[11:0]}   2-byte header
MOSI0 MISO0 MOSI1 MISO1 ...       byte pairs
```

**I2C** (one record per START … STOP)
```
{err, trunc, 00, bit_len[11:0]}   2-byte header
bit bytes                         address, data and ACK/NACK bits, packed
{ovf, sr_count}                   number of repeated STARTs
{0000, pos[11:8]} pos[7:0]        bit position of each repeated START, 2 bytes each
```

**UART**
```
{err, 000, bit_ticks[11:0]}       2-byte header
data bytes
```
`bit_ticks` is the locked bit time in 16 MHz sample ticks, so **baud = 16,000,000 / bit_ticks**.

**CAN** (one record per frame)
```
{ext, rtr, crc_err, stuff_err, dlc[3:0]}
ID: 2 bytes (standard, 11-bit) or 4 bytes (extended, 29-bit)
data: dlc bytes
CRC: {0, crc[14:8]} crc[7:0]
```

### Error flags (ERR byte)

| Bit | SPI | I2C | UART | CAN |
|---|---|---|---|---|
| 0 | Line not idle at start | Bus not idle at start | Line not idle at start | Bus dominant at start |
| 1 | CS pulse with no SCLK | SCL clocking with no START | Framing error (stop bit low) | No ACK |
| 2 | SCLK with CS high | Bus stuck mid-transaction | — | CRC error |
| 3 | SCLK idle level does not match CPOL | — | — | Stuff error |
| 4 | — | — | — | 256-byte limit reached; frame dropped |

---

## Testing code (`Testing Code/`)

| Tool | Purpose |
|---|---|
| `ESP32 master/` | Serial-menu traffic generator. `u` UART (6 bytes), `s` SPI (3 transactions of 1, 3 and 5 bytes), `i` I2C (write 4, read 4), `c` CAN (ID `0x123`, `DE AD BE EF`), `a` all of these. `1` / `2` / `3` send overflow tests for UART / SPI / I2C. |
| `ESP32 slave/` | The target device for the master. It is an I2C slave at `0x08` that echoes the last write, and an SPI slave. Keep its clock settings in step with the master. |
| `CanTest_1.py` | Sends a test string as CAN frames (IDs `0x100`–`0x106`, 100 kbit/s) through a gs_usb USB-to-CAN adapter in loopback mode, using python-can. |

The PlatformIO environments for the master and slave target `esp32dev` on COM4 and COM5. Change the ports to match your setup.

---

## Team

- Sean Feigl
- Sam Hildebrandt
- Matthew Martinez
- Xing Pan
