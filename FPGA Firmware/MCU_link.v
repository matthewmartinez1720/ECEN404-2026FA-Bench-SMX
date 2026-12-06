`timescale 1ns / 1ps

module mcu_spi_slave_new #(
    parameter [7:0]   ID_CODE      = 8'h5A,
    parameter integer RESET_CYCLES = 64      // soft reset length (2..255)
)(
    input  wire        clk,          // system clock (64 MHz, DCM output)
    input  wire        rst_n,        // active-low reset

    // SPI from MCU
    input  wire        spi_sclk_i,
    input  wire        spi_cs_n_i,
    input  wire        spi_mosi_i,
    output wire        spi_miso_o,

    // control to top
    output reg  [2:0]  proto_sel_o,  // held value, valid after proto_we_o
    output reg         proto_we_o,   // 1-clk pulse: proto_sel_o updated
    output reg         start_o,      // 1-clk pulse: begin capture
    output reg         clear_o,      // 1-clk pulse: clear capture
    output reg  [1:0]  spi_mode_o,   // SPI probe mode {CPOL, CPHA}
    output wire        soft_rst_o,   // high RESET_CYCLES clks after MOSI 55 00

    // status from top
    input  wire        busy_i,
    input  wire        done_i,
    input  wire        overflow_i,   // unused rn 
    input  wire        locked_i,     // unused rn
    input  wire [7:0]  err_i,        // selected decoders error flags
    input  wire [15:0] length_i,

    // capture RAM read port
    output wire [15:0] rd_addr_o,    // registered read pointer
    input  wire [7:0]  rd_data_i     // RAM data, 1 clk after rd_addr_o
);

    // register addresses
    localparam [6:0] REG_PROTO    = 7'h00;
    localparam [6:0] REG_CTRL     = 7'h02;
    localparam [6:0] REG_STATUS   = 7'h03;
    localparam [6:0] REG_LEN_LO   = 7'h04;
    localparam [6:0] REG_LEN_HI   = 7'h05;
    localparam [6:0] REG_RADDR_LO = 7'h06;
    localparam [6:0] REG_DATA     = 7'h07;
    localparam [6:0] REG_RADDR_HI = 7'h08;
    localparam [6:0] REG_ERR      = 7'h09;
    localparam [6:0] REG_SPI_MODE = 7'h0A;
    localparam [6:0] REG_ID       = 7'h0F;
    localparam [6:0] REG_RESET    = 7'h55;
    localparam [7:0] RESET_KEY    = 8'h00;

    // CTRL bits
    localparam integer CTRL_START = 0;
    localparam integer CTRL_CLEAR = 1;


    // reset (MOSI 55 00)
    reg       rst_req;
    reg [7:0] rst_cnt = 8'd0;

    always @(posedge clk) begin
        if (rst_req)
            rst_cnt <= RESET_CYCLES[7:0];
        else if (rst_cnt != 8'd0)
            rst_cnt <= rst_cnt - 8'd1;
    end

    assign soft_rst_o = (rst_cnt != 8'd0);

    // sync the asynchronous SPI inputs into the clk domain
    reg [2:0] sclk_sync;
    reg [1:0] mosi_sync;
    reg [2:0] cs_sync;

    always @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 3'b000;
            mosi_sync <= 2'b00;
            cs_sync   <= 3'b111;
        end else begin
            sclk_sync <= {sclk_sync[1:0], spi_sclk_i};
            mosi_sync <= {mosi_sync[0],   spi_mosi_i};
            cs_sync   <= {cs_sync[1:0],   spi_cs_n_i};
        end
    end

    wire sclk_rise  = (sclk_sync[2:1] == 2'b01);
    wire sclk_fall  = (sclk_sync[2:1] == 2'b10);
    wire cs_active  = (cs_sync[2] == 1'b0);
    wire cs_fall    = (cs_sync[2:1] == 2'b10);   // start of frame
    wire mosi_bit   = mosi_sync[1];

    // shift registers and framing counters
    reg  [7:0] rx_shift;      // MOSI bits assembled here
    reg  [7:0] tx_shift;      // MISO bits shifted out from here
    reg  [2:0] bit_cnt;       // bit index inside the current byte
    reg  [7:0] byte_cnt;      // byte index inside the current frame
    reg        miso_reg;

    reg  [6:0] cmd_addr;      // latched address from byte 0
    reg        cmd_read;      // latched R/W from byte 0

    reg [15:0] rd_ptr;        // read pointer: next byte NOT yet sent
    reg [15:0] fetch_addr;    // RAM address, runs one byte ahead of rd_ptr

    assign spi_miso_o = cs_active ? miso_reg : 1'b0;
    assign rd_addr_o  = fetch_addr;

    // byte currently being assembled
    wire [7:0] rx_byte  = {rx_shift[6:0], mosi_bit};

    // address/direction that select the NEXT byte to transmit
    wire [6:0] sel_addr = (byte_cnt == 8'd0) ? rx_byte[6:0] : cmd_addr;
    wire       sel_read = (byte_cnt == 8'd0) ? rx_byte[7]   : cmd_read;

    // read data mux
    reg [7:0] rd_mux;
    always @(*) begin
        case (sel_addr)
            REG_STATUS: rd_mux = {6'b000000, done_i, busy_i};
            REG_LEN_LO: rd_mux = length_i[7:0];
            REG_LEN_HI: rd_mux = length_i[15:8];
            REG_DATA:   rd_mux = rd_data_i;
            REG_ERR:    rd_mux = err_i;
            REG_SPI_MODE: rd_mux = {6'b000000, spi_mode_o};
            REG_ID:     rd_mux = ID_CODE;
            default:    rd_mux = 8'h00;
        endcase
    end

    wire [7:0] next_tx_byte = sel_read ? rd_mux : 8'h00;

    // True at a byte boundary that loads a capture-RAM byte for transmit.
    wire data_stream = sel_read && (sel_addr == REG_DATA);

    // Main SPI state machine
    always @(posedge clk) begin
        if (!rst_n) begin
            rx_shift    <= 8'h00;
            tx_shift    <= 8'h00;
            bit_cnt     <= 3'd0;
            byte_cnt    <= 8'd0;
            miso_reg    <= 1'b0;
            cmd_addr    <= 7'h00;
            cmd_read    <= 1'b0;
            rd_ptr      <= 16'd0;
            fetch_addr  <= 16'd0;
            proto_sel_o <= 3'd0;
            proto_we_o  <= 1'b0;
            start_o     <= 1'b0;
            clear_o     <= 1'b0;
            spi_mode_o  <= 2'd0;
            rst_req     <= 1'b0;
        end else begin
            // command strobes are single cycle pulses
            rst_req    <= 1'b0;
            proto_we_o <= 1'b0;
            start_o    <= 1'b0;
            clear_o    <= 1'b0;

            // start of frame
            if (cs_fall) begin
                bit_cnt  <= 3'd0;
                byte_cnt <= 8'd0;
                rx_shift <= 8'h00;
                tx_shift <= 8'h00;   // byte 0 of MISO is always 0x00
                miso_reg <= 1'b0;
                cmd_addr <= 7'h00;
                cmd_read <= 1'b0;
                // resync the RAM prefetch to the committed pointer
                fetch_addr <= rd_ptr;
            end

            if (cs_active) begin
                // sample MOSI on the rising edge
                if (sclk_rise) begin
                    rx_shift <= rx_byte;

                    if (bit_cnt == 3'd7) begin
                        bit_cnt  <= 3'd0;
                        if (byte_cnt != 8'hFF)
                            byte_cnt <= byte_cnt + 8'd1;

                        // load byte that goes out next
                        tx_shift <= next_tx_byte;

                        // capture RAM streaming
                        if (data_stream) begin
                            fetch_addr <= fetch_addr + 16'd1;
                            if (byte_cnt != 8'd0)
                                rd_ptr <= rd_ptr + 16'd1;
                        end

                        if (byte_cnt == 8'd0) begin
                            // command byte complete
                            cmd_addr <= rx_byte[6:0];
                            cmd_read <= rx_byte[7];
                        end else if (byte_cnt == 8'd1 && !cmd_read) begin
                            // data byte of a write complete
                            case (cmd_addr)
                                REG_PROTO: begin
                                    // {2'b00, SPI_MODE[1:0], 1'b0, PROTO[2:0]}
                                    proto_sel_o <= rx_byte[2:0];
                                    spi_mode_o  <= rx_byte[5:4];
                                    proto_we_o  <= 1'b1;
                                end
                                REG_CTRL: begin
                                    start_o <= rx_byte[CTRL_START];
                                    clear_o <= rx_byte[CTRL_CLEAR];
                                    if (rx_byte[CTRL_CLEAR]) begin
                                        rd_ptr     <= 16'd0;
                                        fetch_addr <= 16'd0;
                                    end
                                end
                                REG_RADDR_LO: begin
                                    rd_ptr     <= {8'h00, rx_byte};
                                    fetch_addr <= {8'h00, rx_byte};
                                end
                                REG_RESET: begin
                                    if (rx_byte == RESET_KEY)
                                        rst_req <= 1'b1;
                                end
                                REG_RADDR_HI: begin
                                    rd_ptr[15:8]     <= rx_byte;
                                    fetch_addr[15:8] <= rx_byte;
                                end
                                default: ; // no effect
                            endcase
                        end
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end

                // drive MISO on the falling edge
                if (sclk_fall) begin
                    miso_reg <= tx_shift[7];
                    tx_shift <= {tx_shift[6:0], 1'b0};
                end
            end
        end
    end

endmodule
