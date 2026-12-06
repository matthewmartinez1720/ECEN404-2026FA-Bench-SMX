`timescale 1ns / 1ps

module i2c_decoder_new #(
    parameter integer CAP_BYTES       = 256,         // payload bytes per capture
    parameter integer BUF_BYTES       = 1024,        // record buffer (= max stream)
    parameter integer TIMEOUT_CYCLES  = 64_000_000,  // 1 s at 64 MHz
    parameter integer GLITCH_N        = 5,           // 5 at 64 MHz: rejects < 62 ns
    parameter integer NO_START_PULSES = 9,           // one address frame's worth
    parameter integer MAX_SR          = 32           // repeated STARTs listed
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        enable,
    input  wire        start,
    input  wire        scl,
    input  wire        sda,
    output reg         byte_valid,
    input  wire        byte_ready,
    output reg  [7:0]  byte_data,
    output reg         busy,
    output reg         done,
    output reg  [7:0]  err_flags
);

    function integer clog2_int;
        input integer value;
        integer i;
        begin
            value = value - 1;
            for (i = 0; value > 0; i = i + 1)
                value = value >> 1;
            clog2_int = (i < 1) ? 1 : i;
        end
    endfunction

    localparam integer AW     = clog2_int(BUF_BYTES);          // 10 for 1024
    localparam integer SR_AW  = clog2_int(MAX_SR);
    localparam integer IDLE_W = clog2_int(TIMEOUT_CYCLES + 1);
    localparam integer PW     = clog2_int(CAP_BYTES + 1);      // 9 for 256

    // worst case bytes a record needs besides its payload:
    // header (2) + sr_count (1) + MAX_SR positions (2 each)
    localparam integer REC_OVERHEAD = 3 + 2 * MAX_SR;

    localparam [15:0]   BUF16      = BUF_BYTES;
    localparam [15:0]   CAP16      = CAP_BYTES;
    localparam [15:0]   OVH16      = REC_OVERHEAD;
    localparam [PW-1:0] CAP_P      = CAP_BYTES;
    localparam [7:0]    MAX_SR8    = MAX_SR;
    localparam [IDLE_W-1:0] TMO_LAST = TIMEOUT_CYCLES - 1;

    // Input conditioning: synchroniser + glitch filter
    wire scl_s, sda_s;

    glitch_filter_new #(.N(GLITCH_N), .INIT(1'b1)) u_gf_scl
        (.clk(clk), .rst_n(rst_n), .d(scl), .q(scl_s));
    glitch_filter_new #(.N(GLITCH_N), .INIT(1'b1)) u_gf_sda
        (.clk(clk), .rst_n(rst_n), .d(sda), .q(sda_s));

    // Edge detect
    reg scl_d, sda_d;
    always @(posedge clk) begin
        if (!rst_n) begin
            scl_d <= 1'b1;
            sda_d <= 1'b1;
        end else begin
            scl_d <= scl_s;
            sda_d <= sda_s;
        end
    end
    wire scl_rise = (scl_d == 1'b0) && (scl_s == 1'b1);
    wire scl_fall = (scl_d == 1'b1) && (scl_s == 1'b0);
    wire sda_fall = (sda_d == 1'b1) && (sda_s == 1'b0);
    wire sda_rise = (sda_d == 1'b0) && (sda_s == 1'b1);
    wire bus_edge = (scl_d != scl_s) || (sda_d != sda_s);

    wire start_cond = (scl_s == 1'b1) && sda_fall;
    wire stop_cond  = (scl_s == 1'b1) && sda_rise;

    // Record buffer: one write port (capture) & one read port (read-out)
    (* ram_style = "block" *) reg [7:0] buf_mem [0:BUF_BYTES-1];

    reg          wr_en;
    reg [AW-1:0] wr_addr;
    reg [7:0]    wr_data;
    reg [AW-1:0] rd_addr;
    reg [7:0]    rd_byte;

    always @(posedge clk) begin
        if (wr_en)
            buf_mem[wr_addr] <= wr_data;
        rd_byte <= buf_mem[rd_addr];
    end


    (* ram_style = "distributed" *) reg [11:0] sr_mem [0:MAX_SR-1];

    reg             sr_we;
    reg [SR_AW-1:0] sr_waddr;
    reg [11:0]      sr_wdata;
    reg [7:0]       sr_count;      // positions stored (0..MAX_SR)
    reg             sr_ovf;        // more repeated STARTs than MAX_SR
    reg [7:0]       sr_idx;        // readout index

    always @(posedge clk) begin
        if (sr_we)
            sr_mem[sr_waddr] <= sr_wdata;
    end

    wire [11:0] sr_rd = sr_mem[sr_idx[SR_AW-1:0]];

	 // Capture side
    localparam [3:0]
        C_IDLE    = 4'd0,
        C_ARMED   = 4'd1,   // between records, waiting for START
        C_CAPT    = 4'd2,   // inside START..STOP
        C_CL_PART = 4'd3,   // close: trailing partial byte
        C_CL_CNT  = 4'd4,   // close: sr_count byte
        C_CL_SRHI = 4'd5,   // close: Sr position, high byte
        C_CL_SRLO = 4'd6,   // close: Sr position, low byte
        C_CL_HDRH = 4'd7,   // close: header high byte (patched in)
        C_CL_HDRL = 4'd8;   // close: header low byte, commit the record

    reg [3:0]        cst;
    reg [AW:0]       wr_ptr;        // next free byte
    reg [AW-1:0]     hdr_ptr;       // header slot of the record being captured
    reg [AW:0]       commit_ptr;    // bytes released to the read-out side
    reg [PW-1:0]     payload_used;  // payload bytes stored this capture

    reg [7:0]        shreg;
    reg [2:0]        bit_in_byte;
    reg [11:0]       bit_length;    // bits in the current record
    reg              pending_valid;
    reg              pending_bit;

    reg              rec_err;       // err bit of the current record
    reg              trunc_cur;     // payload limit reached in this record
    reg              end_after;     // end the capture once this record closes
    reg              start_pend;    // START seen while closing a record
    reg              have_txn;      // at least one record committed
    reg              cap_done;      // capture finished, read-out may still run

    reg [7:0]        nostart_cnt;   // SCL rises while waiting for START
    reg [IDLE_W-1:0] idle_cnt;      // bus-idle time (ARMED) / no-edge time (CAPT)

    // Room check: a new record may only start if the buffer can hold its worst case
    wire [15:0] used16  = {{(15-AW){1'b0}}, wr_ptr};
    wire [15:0] left16  = CAP16 - {{(16-PW){1'b0}}, payload_used};
    wire        room_ok = (BUF16 - used16) >= (OVH16 + left16);

	 // Read out side
    localparam [1:0]
        E_IDLE = 2'd0,
        E_WAIT = 2'd1,   // BRAM read latency
        E_OUT  = 2'd2;

    reg [1:0]  est;
    reg [AW:0] rd_ptr;

    wire can_emit = (!byte_valid) || byte_ready;
    wire pending  = (rd_ptr != commit_ptr);

	 // Main Function
    always @(posedge clk) begin
        if (!rst_n) begin
            cst            <= C_IDLE;
            est            <= E_IDLE;
            busy           <= 1'b0;
            done           <= 1'b0;
            byte_valid     <= 1'b0;
            byte_data      <= 8'h00;
            err_flags      <= 8'h00;

            wr_en          <= 1'b0;
            wr_addr        <= {AW{1'b0}};
            wr_data        <= 8'h00;
            rd_addr        <= {AW{1'b0}};

            wr_ptr         <= {(AW+1){1'b0}};
            hdr_ptr        <= {AW{1'b0}};
            commit_ptr     <= {(AW+1){1'b0}};
            rd_ptr         <= {(AW+1){1'b0}};
            payload_used   <= {PW{1'b0}};

            shreg          <= 8'h00;
            bit_in_byte    <= 3'd0;
            bit_length     <= 12'd0;
            pending_valid  <= 1'b0;
            pending_bit    <= 1'b0;

            rec_err        <= 1'b0;
            trunc_cur      <= 1'b0;
            end_after      <= 1'b0;
            start_pend     <= 1'b0;
            have_txn       <= 1'b0;
            cap_done       <= 1'b0;
            nostart_cnt    <= 8'd0;
            idle_cnt       <= {IDLE_W{1'b0}};

            sr_we          <= 1'b0;
            sr_waddr       <= {SR_AW{1'b0}};
            sr_wdata       <= 12'd0;
            sr_count       <= 8'd0;
            sr_ovf         <= 1'b0;
            sr_idx         <= 8'd0;
        end else begin
            done  <= 1'b0;
            wr_en <= 1'b0;
            sr_we <= 1'b0;

            if (byte_valid && byte_ready)
                byte_valid <= 1'b0;

            if (!enable) begin
                cst           <= C_IDLE;
                est           <= E_IDLE;
                busy          <= 1'b0;
                byte_valid    <= 1'b0;
                err_flags     <= 8'h00;
                wr_ptr        <= {(AW+1){1'b0}};
                commit_ptr    <= {(AW+1){1'b0}};
                rd_ptr        <= {(AW+1){1'b0}};
                payload_used  <= {PW{1'b0}};
                pending_valid <= 1'b0;
                start_pend    <= 1'b0;
                have_txn      <= 1'b0;
                cap_done      <= 1'b0;
                end_after     <= 1'b0;
                nostart_cnt   <= 8'd0;
                sr_count      <= 8'd0;
                sr_ovf        <= 1'b0;
            end else begin

					 // Capture
                case (cst)

                    C_IDLE: begin
                        pending_valid <= 1'b0;
                        if (start) begin
                            busy          <= 1'b1;
                            est           <= E_IDLE;
                            byte_valid    <= 1'b0;
                            commit_ptr    <= {(AW+1){1'b0}};
                            rd_ptr        <= {(AW+1){1'b0}};
                            payload_used  <= {PW{1'b0}};
                            have_txn      <= 1'b0;
                            start_pend    <= 1'b0;
                            nostart_cnt   <= 8'd0;
                            idle_cnt      <= {IDLE_W{1'b0}};
                            shreg         <= 8'h00;
                            bit_in_byte   <= 3'd0;
                            bit_length    <= 12'd0;
                            sr_count      <= 8'd0;
                            sr_ovf        <= 1'b0;
                            trunc_cur     <= 1'b0;

                            if (!scl_s || !sda_s) begin
                                // Bus not idle: one empty record with err = 1
                                // (80 00 00) through the normal close path, then the capture ends
                                err_flags <= 8'h01;
                                rec_err   <= 1'b1;
                                end_after <= 1'b1;
                                cap_done  <= 1'b0;
                                hdr_ptr   <= {AW{1'b0}};
                                wr_ptr    <= {{(AW-1){1'b0}}, 2'd2};
                                cst       <= C_CL_PART;
                            end else begin
                                err_flags <= 8'h00;
                                rec_err   <= 1'b0;
                                end_after <= 1'b0;
                                cap_done  <= 1'b0;
                                wr_ptr    <= {(AW+1){1'b0}};
                                cst       <= C_ARMED;
                            end
                        end
                    end


                    C_ARMED: begin
                        pending_valid <= 1'b0;
                        if (start_cond || start_pend) begin
                            start_pend <= 1'b0;
                            if (!room_ok) begin
                                // No room for another worst case record
                                cap_done <= 1'b1;
                                cst      <= C_IDLE;
                            end else begin
                                // New record
                                hdr_ptr     <= wr_ptr[AW-1:0];
                                wr_ptr      <= wr_ptr + 2'd2;
                                shreg       <= 8'h00;
                                bit_in_byte <= 3'd0;
                                bit_length  <= 12'd0;
                                sr_count    <= 8'd0;
                                sr_ovf      <= 1'b0;
                                trunc_cur   <= 1'b0;
                                rec_err     <= 1'b0;
                                nostart_cnt <= 8'd0;
                                idle_cnt    <= {IDLE_W{1'b0}};
                                cst         <= C_CAPT;
                            end
                        end else begin
                            if (stop_cond) begin
                                // Bus returned to idle -> START should follow
                                nostart_cnt <= 8'd0;
                            end else if (scl_rise) begin
                                if (nostart_cnt != 8'hFF)
                                    nostart_cnt <= nostart_cnt + 8'd1;
                                if ((nostart_cnt + 8'd1) >= NO_START_PULSES[7:0])
                                    err_flags[1] <= 1'b1;
                            end

                            // Bus idle long enough after the last record
                            if (have_txn) begin
                                if (idle_cnt == TMO_LAST) begin
                                    cap_done <= 1'b1;
                                    cst      <= C_IDLE;
                                end else begin
                                    idle_cnt <= idle_cnt + 1'b1;
                                end
                            end
                        end
                    end


                    C_CAPT: begin
                        // No-STOP watchdog: any edge on SCL or SDA restarts it
                        if (bus_edge)
                            idle_cnt <= {IDLE_W{1'b0}};
                        else if (idle_cnt != TMO_LAST)
                            idle_cnt <= idle_cnt + 1'b1;

                        if (stop_cond) begin
                            pending_valid <= 1'b0;
                            cst           <= C_CL_PART;

                        end else if (start_cond) begin
                            // Repeated START
                            pending_valid <= 1'b0;
                            if (sr_count < MAX_SR8) begin
                                sr_we    <= 1'b1;
                                sr_waddr <= sr_count[SR_AW-1:0];
                                sr_wdata <= bit_length;
                                sr_count <= sr_count + 8'd1;
                            end else begin
                                sr_ovf   <= 1'b1;
                            end

                        end else if (!bus_edge && (idle_cnt == TMO_LAST)) begin
                            // Bus stuck mid-transaction: close with err = 1 and end the capture
                            pending_valid <= 1'b0;
                            err_flags[2]  <= 1'b1;
                            rec_err       <= 1'b1;
                            end_after     <= 1'b1;
                            cst           <= C_CL_PART;

                        end else begin
                            if (scl_rise) begin
                                pending_valid <= 1'b1;
                                pending_bit   <= sda_s;
                            end

                            if (scl_fall && pending_valid) begin
                                // Commit one bit
                                pending_valid <= 1'b0;
                                shreg         <= {shreg[6:0], pending_bit};
                                bit_length    <= bit_length + 12'd1;

                                if (bit_in_byte == 3'd7) begin
                                    wr_en        <= 1'b1;
                                    wr_addr      <= wr_ptr[AW-1:0];
                                    wr_data      <= {shreg[6:0], pending_bit};
                                    wr_ptr       <= wr_ptr + 1'b1;
                                    payload_used <= payload_used + 1'b1;
                                    shreg        <= 8'h00;
                                    bit_in_byte  <= 3'd0;

                                    if ((payload_used + 1'b1) == CAP_P) begin
                                        // Payload limit reached: close now
                                        trunc_cur <= 1'b1;
                                        end_after <= 1'b1;
                                        cst       <= C_CL_PART;
                                    end
                                end else begin
                                    bit_in_byte <= bit_in_byte + 3'd1;
                                end
                            end
                        end
                    end


                    // close the record
                    C_CL_PART: begin
                        // trailing partial byte, left-aligned. Room is guaranteed
                        // the limit closes the record as soon as the last payload byte is full
                        if (bit_in_byte != 3'd0) begin
                            wr_en        <= 1'b1;
                            wr_addr      <= wr_ptr[AW-1:0];
                            wr_data      <= shreg << (4'd8 - {1'b0, bit_in_byte});
                            wr_ptr       <= wr_ptr + 1'b1;
                            payload_used <= payload_used + 1'b1;
                            bit_in_byte  <= 3'd0;
                            shreg        <= 8'h00;
                            if ((payload_used + 1'b1) == CAP_P) begin
                                // partial byte took the last slot
                                trunc_cur <= 1'b1;
                                end_after <= 1'b1;
                            end
                        end
                        cst <= C_CL_CNT;
                    end

                    C_CL_CNT: begin
                        wr_en   <= 1'b1;
                        wr_addr <= wr_ptr[AW-1:0];
                        wr_data <= {sr_ovf, sr_count[6:0]};
                        wr_ptr  <= wr_ptr + 1'b1;
                        sr_idx  <= 8'd0;
                        cst     <= (sr_count == 8'd0) ? C_CL_HDRH : C_CL_SRHI;
                    end

                    C_CL_SRHI: begin
                        wr_en   <= 1'b1;
                        wr_addr <= wr_ptr[AW-1:0];
                        wr_data <= {4'b0000, sr_rd[11:8]};
                        wr_ptr  <= wr_ptr + 1'b1;
                        cst     <= C_CL_SRLO;
                    end

                    C_CL_SRLO: begin
                        wr_en   <= 1'b1;
                        wr_addr <= wr_ptr[AW-1:0];
                        wr_data <= sr_rd[7:0];
                        wr_ptr  <= wr_ptr + 1'b1;
                        if ((sr_idx + 8'd1) >= sr_count) begin
                            cst <= C_CL_HDRH;
                        end else begin
                            sr_idx <= sr_idx + 8'd1;
                            cst    <= C_CL_SRHI;
                        end
                    end

                    C_CL_HDRH: begin
                        wr_en   <= 1'b1;
                        wr_addr <= hdr_ptr;
                        wr_data <= {rec_err, trunc_cur, 2'b00, bit_length[11:8]};
                        cst     <= C_CL_HDRL;
                    end

                    C_CL_HDRL: begin
                        wr_en      <= 1'b1;
                        wr_addr    <= hdr_ptr + 1'b1;
                        wr_data    <= bit_length[7:0];
                        commit_ptr <= wr_ptr;          // release the record
                        have_txn   <= 1'b1;
                        idle_cnt   <= {IDLE_W{1'b0}};
                        nostart_cnt<= 8'd0;
                        if (end_after) begin
                            cap_done <= 1'b1;
                            cst      <= C_IDLE;
                        end else begin
                            cst      <= C_ARMED;
                        end
                    end

                    default: cst <= C_IDLE;
                endcase

                // A START during the close is held for C_ARMED
                if ((cst >= C_CL_PART) && start_cond)
                    start_pend <= 1'b1;

                // Read-out: stream committed bytes in order
                case (est)
                    E_IDLE: begin
                        if (pending) begin
                            rd_addr <= rd_ptr[AW-1:0];
                            est     <= E_WAIT;
                        end
                    end

                    E_WAIT: est <= E_OUT;

                    E_OUT: begin
                        if (can_emit) begin
                            byte_data  <= rd_byte;
                            byte_valid <= 1'b1;
                            rd_ptr     <= rd_ptr + 1'b1;
                            est        <= E_IDLE;
                        end
                    end

                    default: est <= E_IDLE;
                endcase


                // Capture finished
                if (busy && cap_done && (cst == C_IDLE) && !pending &&
                    (est == E_IDLE) && !byte_valid) begin
                    busy     <= 1'b0;
                    done     <= 1'b1;
                    cap_done <= 1'b0;
                end
            end
        end
    end

endmodule