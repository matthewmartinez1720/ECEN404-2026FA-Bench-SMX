`timescale 1ns / 1ps

module can_decoder_new #(
    parameter integer CLK_HZ          = 64_000_000,
    parameter integer MAX_FRAME_BYTES = 32,
    parameter integer IDLE_TIMEOUT    = CLK_HZ * 20,  // 20 s @ 64 MHz
    parameter integer MIN_BAUD        = 10_000,      // slowest CAN bit rate
    parameter integer MAX_BAUD        = 1_000_000,   // fastest CAN bit rate
    parameter integer GLITCH_N        = 5,
    parameter integer MAX_OUT_BYTES   = 256          // capture limit, whole frame records only
)(
    input  wire        clk,
    input  wire        rst_n,

    input  wire        enable,
    input  wire        start,

    input  wire        can_rx,

    output reg         byte_valid,
    input  wire        byte_ready,
    output reg  [7:0]  byte_data,

    output reg         busy,
    output reg         done,
    output reg         baud_locked,
    output reg  [7:0]  err_flags     // [0] dominant at start [1] no ACK [2] CRC [3] stuff [4] 256-byte limit
);

    // Timing constants (full integer width)
    localparam integer BT_W            = 16;
    localparam integer MIN_BIT_CYCLES  = CLK_HZ / MAX_BAUD;      // 64 @ 64 MHz
    localparam integer MAX_BIT_CYCLES  = CLK_HZ / MIN_BAUD;      // 6400 @ 64 MHz
    localparam integer PULSE_FLOOR_RAW = (MIN_BIT_CYCLES * 3) / 4;
    localparam integer PULSE_FLOOR     = (PULSE_FLOOR_RAW < 2) ? 2 : PULSE_FLOOR_RAW;
    localparam integer IDLE_BUS_CYCLES = 10 * MIN_BIT_CYCLES;

    localparam [BT_W-1:0] INIT_MIN   = {BT_W{1'b1}};
    localparam [4:0]      LOCK_EDGES = 5'd12;

    // Sized copies of the integer constants for use in logic
    // ISE 14.7 XST misevaluates part selects of int params used in logic
    localparam [BT_W-1:0] MIN_BIT_W      = MIN_BIT_CYCLES;
    localparam [BT_W-1:0] MAX_BIT_W      = MAX_BIT_CYCLES;
    localparam [BT_W-1:0] PULSE_FLOOR_W  = PULSE_FLOOR;
    localparam [31:0]     IDLE_BUS_W     = IDLE_BUS_CYCLES;
    localparam [31:0]     IDLE_TIMEOUT_W = IDLE_TIMEOUT;
    localparam [9:0]      MAX_OUT_W      = MAX_OUT_BYTES;


    // Input conditioning: synchroniser + glitch filter
    wire rx_s;

    glitch_filter_new #(.N(GLITCH_N), .INIT(1'b1)) u_gf_rx
        (.clk(clk), .rst_n(rst_n), .d(can_rx), .q(rx_s));

    reg rx_prev;
    always @(posedge clk) begin
        if (!rst_n) rx_prev <= 1'b1;
        else        rx_prev <= rx_s;
    end
    wire rx_falling = ( rx_prev) & (~rx_s);
    wire rx_rising  = (~rx_prev) & ( rx_s);
    wire rx_edge    = rx_falling | rx_rising;

	 // state encoding 
    localparam [3:0]
        S_OFF         = 4'd0,
        S_WAIT_IDLE   = 4'd1,
        S_WAIT_SOF    = 4'd2,
        S_BAUD_HUNT   = 4'd3,
        S_SOF         = 4'd4,
        S_ARBITRATION = 4'd5,
        S_CONTROL     = 4'd6,
        S_DATA        = 4'd7,
        S_CRC         = 4'd8,
        S_ACK_EOF     = 4'd9,
        S_EMIT        = 4'd10,
        S_DONE        = 4'd11;

    reg [3:0] state;

    // Explicit field predicates instead of state-value ranges
    wire in_frame     = (state == S_SOF)      || (state == S_ARBITRATION) ||
                        (state == S_CONTROL)  || (state == S_DATA)        ||
                        (state == S_CRC)      || (state == S_ACK_EOF);
    wire in_stuffed   = (state == S_ARBITRATION) || (state == S_CONTROL) ||
                        (state == S_DATA)        || (state == S_CRC);
    wire in_crc_span  = (state == S_ARBITRATION) || (state == S_CONTROL) ||
                        (state == S_DATA);
    wire hunting      = (state != S_OFF) && (state != S_DONE) && (state != S_EMIT);

    // Bit time measurement
    reg  [BT_W-1:0] edge_cnt;
    reg  [BT_W-1:0] min_pulse;
    reg  [BT_W-1:0] bit_time;
    reg  [4:0]      edge_tally;

    wire min_pulse_valid = (min_pulse >= MIN_BIT_W) &&
                           (min_pulse <= MAX_BIT_W);

    // Bit sampling at 75 % of the bit time
    reg  [BT_W-1:0] sample_cnt;
    reg             sample_tick;
    reg             sampled_bit;

    wire [BT_W-1:0] sample_point = bit_time - (bit_time >> 2);
    wire [BT_W-1:0] early_win    = bit_time >> 2;

    // Resync only on a falling edge near a bit boundary
    wire resync_ok = (sample_cnt < early_win) || (sample_cnt > sample_point);

    // Bit destuffing
    reg [2:0] consec_same;
    reg       prev_bit;
    reg       destuffed_valid;
    reg       destuffed_bit;
    reg       stuff_abort;      // one-cycle abort pulse

    // CRC-15 (x^15 + x^14 + x^10 + x^8 + x^7 + x^4 + x^3 + 1 = 15'h4599)
    reg  [14:0] crc_reg;
    wire        crc_nxt_bit = destuffed_bit ^ crc_reg[14];

    // Parsed frame fields
    reg        is_extended;
    reg        is_rtr;
    reg [28:0] frame_id;
    reg  [3:0] dlc;
    reg [14:0] rx_crc;

    reg        frm_crc_err;
    reg        frm_stuff_err;
    reg        err_resync;      // after this frame, resync on bus idle
    reg        done_sent;       // done pulse already given for this S_DONE

    reg  [6:0] field_cnt;
    reg  [6:0] data_bits_left;
    reg [31:0] idle_timer;
    reg  [4:0] out_idx;
    reg  [9:0] total_out;     // bytes emitted this capture

    // DLC assembled combinationally on its final bit, then clamped
    wire [3:0] dlc_raw = {dlc[3:1], destuffed_bit};
    wire [3:0] dlc_eff = (dlc_raw > 4'd8) ? 4'd8 : dlc_raw;

    // Data byte count is zero for remote frames
    wire [4:0] n_data  = is_rtr ? 5'd0 : {1'b0, dlc};
    wire [4:0] out_len = (is_extended ? 5'd7 : 5'd5) + n_data;
    wire [9:0] total_after = total_out + {5'd0, out_len};

    // Bus idle threshold: 8 recessive bit times once locked, else 200 us
    wire [31:0] idle_need = baud_locked ? ({16'd0, bit_time} << 3)
                                        : IDLE_BUS_W;

    // Data bytes: written to a small RAM as each byte completes
    (* ram_style = "distributed" *) reg [7:0] dbytes [0:7];

    reg        dbyte_we;
    reg  [2:0] dbyte_waddr;
    reg  [7:0] dbyte_wdata;
    reg  [7:0] dshift;        // data byte being assembled
    reg  [2:0] dbit;          // bits already in dshift
    reg  [3:0] dcount;        // data bytes stored for this frame

    always @(posedge clk) begin
        if (dbyte_we)
            dbytes[dbyte_waddr] <= dbyte_wdata;
    end

    // Output byte for record position out_idx\
    wire [4:0] data_off = is_extended ? 5'd5 : 5'd3;
    wire [4:0] data_idx = out_idx - data_off;       // 0..7 while emitting data
    wire [7:0] dbyte_rd = dbytes[data_idx[2:0]];

    reg [7:0] emit_byte;
    always @(*) begin
        if (out_idx == 5'd0)
            emit_byte = {is_extended, is_rtr, frm_crc_err, frm_stuff_err, dlc};
        else if (!is_extended && out_idx == 5'd1)
            emit_byte = {5'd0, frame_id[10:8]};
        else if (!is_extended && out_idx == 5'd2)
            emit_byte = frame_id[7:0];
        else if ( is_extended && out_idx == 5'd1)
            emit_byte = {3'd0, frame_id[28:24]};
        else if ( is_extended && out_idx == 5'd2)
            emit_byte = frame_id[23:16];
        else if ( is_extended && out_idx == 5'd3)
            emit_byte = frame_id[15:8];
        else if ( is_extended && out_idx == 5'd4)
            emit_byte = frame_id[7:0];
        else if (out_idx < (data_off + n_data))
            // a byte never received (frame cut short) reads as 00
            emit_byte = (data_idx < {1'b0, dcount}) ? dbyte_rd : 8'h00;
        else if (out_idx == (data_off + n_data))
            emit_byte = {1'b0, rx_crc[14:8]};
        else
            emit_byte = rx_crc[7:0];
    end

    // Main sequential process
    always @(posedge clk) begin
        if (!rst_n) begin
            state           <= S_OFF;
            busy            <= 1'b0;
            done            <= 1'b0;
            byte_valid      <= 1'b0;
            byte_data       <= 8'd0;
            err_flags       <= 8'd0;
            baud_locked     <= 1'b0;
            edge_cnt        <= 0;
            min_pulse       <= INIT_MIN;
            bit_time        <= 0;
            edge_tally      <= 0;
            sample_cnt      <= 0;
            sample_tick     <= 1'b0;
            sampled_bit     <= 1'b1;
            consec_same     <= 3'd0;
            prev_bit        <= 1'b1;
            destuffed_valid <= 1'b0;
            destuffed_bit   <= 1'b0;
            stuff_abort     <= 1'b0;
            crc_reg         <= 15'd0;
            out_idx         <= 5'd0;
            total_out       <= 10'd0;
            field_cnt       <= 7'd0;
            data_bits_left  <= 7'd0;
            is_extended     <= 1'b0;
            is_rtr          <= 1'b0;
            frame_id        <= 29'd0;
            dlc             <= 4'd0;
            rx_crc          <= 15'd0;
            dbyte_we        <= 1'b0;
            dbyte_waddr     <= 3'd0;
            dbyte_wdata     <= 8'd0;
            dshift          <= 8'd0;
            dbit            <= 3'd0;
            dcount          <= 4'd0;
            frm_crc_err     <= 1'b0;
            frm_stuff_err   <= 1'b0;
            err_resync      <= 1'b0;
            done_sent       <= 1'b0;
            idle_timer      <= 32'd0;
        end else begin

            // 1 cycle defaults
            sample_tick     <= 1'b0;
            destuffed_valid <= 1'b0;
            stuff_abort     <= 1'b0;
            done            <= 1'b0;
            dbyte_we        <= 1'b0;

            // Edge spacing measurement
            if (hunting) begin
                if (rx_edge) begin
                    if ((edge_cnt < min_pulse) && (edge_cnt >= PULSE_FLOOR_W))
                        min_pulse <= edge_cnt;
                    edge_cnt <= {{(BT_W-1){1'b0}}, 1'b1};
                    if (edge_tally < LOCK_EDGES)
                        edge_tally <= edge_tally + 1'b1;
                end else if (edge_cnt != INIT_MIN) begin
                    edge_cnt <= edge_cnt + 1'b1;
                end
            end

            // Bit clock: hard reset at SOF, soft resync near a bit boundary
            if (baud_locked && in_frame) begin
                if (rx_falling && resync_ok)
                    sample_cnt <= 0;
                else if (sample_cnt >= (bit_time - 1'b1))
                    sample_cnt <= 0;
                else
                    sample_cnt <= sample_cnt + 1'b1;

                if (sample_cnt == sample_point) begin
                    sample_tick <= 1'b1;
                    sampled_bit <= rx_s;
                end
            end else begin
                sample_cnt <= 0;
            end

            // Destuffing
            if (sample_tick && in_stuffed) begin
                if (consec_same == 3'd5) begin
                    if (sampled_bit == prev_bit) begin
                        frm_stuff_err <= 1'b1;
                        stuff_abort   <= 1'b1;
                    end
                    consec_same <= 3'd1;
                    prev_bit    <= sampled_bit;
                end else begin
                    destuffed_valid <= 1'b1;
                    destuffed_bit   <= sampled_bit;
                    consec_same     <= (sampled_bit == prev_bit) ? consec_same + 1'b1 : 3'd1;
                    prev_bit        <= sampled_bit;
                end
            end

            if (destuffed_valid && in_crc_span) begin
                crc_reg <= crc_nxt_bit ? ({crc_reg[13:0], 1'b0} ^ 15'h4599)
                                       :  {crc_reg[13:0], 1'b0};
            end

            // Bus idle timer
            if ((rx_s == 1'b0) || rx_edge)
                idle_timer <= 32'd0;
            else if (idle_timer != {32{1'b1}})
                idle_timer <= idle_timer + 1'b1;
					 
            case (state)

            // disabled
            S_OFF: begin
                busy      <= 1'b0;
                done_sent <= 1'b0;
                if (enable && start) begin
                    frm_crc_err   <= 1'b0;
                    frm_stuff_err <= 1'b0;
                    err_resync    <= 1'b0;
                    baud_locked   <= 1'b0;
                    bit_time      <= 0;
                    min_pulse     <= INIT_MIN;
                    edge_tally    <= 5'd0;
                    edge_cnt      <= 0;
                    idle_timer    <= 32'd0;
                    total_out     <= 10'd0;

                    if (!rx_s) begin
                        // bus dominant at start: flag and finish
                        err_flags <= 8'h01;
                        state     <= S_DONE;
                    end else begin
                        err_flags <= 8'h00;
                        busy      <= 1'b1;
                        state     <= S_WAIT_IDLE;
                    end
                end
            end

            // wait for a genuine interframe gap
            S_WAIT_IDLE: begin
                if (idle_timer >= idle_need)
                    state <= S_WAIT_SOF;
                else if (idle_timer >= IDLE_TIMEOUT_W)
                    state <= S_DONE;
            end

            // wait for SOF (falling edge = dominant)
            S_WAIT_SOF: begin
                if (rx_falling) begin
                    // per-frame reset
                    crc_reg       <= 15'd0;
                    rx_crc        <= 15'd0;
                    field_cnt     <= 7'd0;
                    is_extended   <= 1'b0;
                    is_rtr        <= 1'b0;
                    frame_id      <= 29'd0;
                    dlc           <= 4'd0;
                    dcount        <= 4'd0;
                    dbit          <= 3'd0;
                    frm_crc_err   <= 1'b0;
                    frm_stuff_err <= 1'b0;
                    err_resync    <= 1'b0;
                    sample_cnt    <= 0;

                    if (baud_locked) begin
                        state       <= S_SOF;
                    end else begin
                        state       <= S_BAUD_HUNT;
                        edge_cnt    <= {{(BT_W-1){1'b0}}, 1'b1};
                        min_pulse   <= INIT_MIN;
                        edge_tally  <= 5'd0;
                    end
                end else if (idle_timer >= IDLE_TIMEOUT_W) begin
                    state <= S_DONE;
                end
            end

            // measure bit time over 1 frames worth of edges
            S_BAUD_HUNT: begin
                if (edge_tally >= LOCK_EDGES) begin
                    if (min_pulse_valid) begin
                        bit_time    <= min_pulse;
                        baud_locked <= 1'b1;
                        
			// return through WAIT_IDLE so decoding starts at frame boundary
                        state       <= S_WAIT_IDLE;
                    end else begin
                        // implausible measurement -> re-hunt
                        min_pulse   <= INIT_MIN;
                        edge_tally  <= 5'd0;
                    end
                end
                if (idle_timer >= IDLE_TIMEOUT_W)
                    state <= S_DONE;
            end

            // SOF bit
            S_SOF: begin
                if (sample_tick) begin
                    if (sampled_bit == 1'b0) begin
                        prev_bit    <= 1'b0;
                        consec_same <= 3'd1;
                        field_cnt   <= 7'd0;
                        state       <= S_ARBITRATION;
                    end else begin
                        state <= S_WAIT_SOF;   // glitch, not a real SOF
                    end
                end
            end

            // arbitration field
            // STD: ID[10:0] + RTR + IDE(0)
            // EXT: ID_A[10:0] + SRR + IDE(1) + ID_B[17:0] + RTR + r1
            S_ARBITRATION: begin
                if (destuffed_valid) begin
                    field_cnt <= field_cnt + 1'b1;

                    if (!is_extended) begin
                        if (field_cnt <= 7'd10) begin
                            frame_id[28 - field_cnt] <= destuffed_bit;
                        end else if (field_cnt == 7'd11) begin
                            is_rtr <= destuffed_bit;
                        end else if (field_cnt == 7'd12) begin
                            if (destuffed_bit) begin
                                is_extended <= 1'b1;
                                is_rtr      <= 1'b0;
                                field_cnt   <= 7'd13;
                            end else begin
                                frame_id[10:0]  <= frame_id[28:18];
                                frame_id[28:11] <= 18'd0;
                                state           <= S_CONTROL;
                                field_cnt       <= 7'd0;      // r0 comes next
                            end
                        end
                    end else begin
                        if ((field_cnt >= 7'd13) && (field_cnt <= 7'd30))
                            frame_id[30 - field_cnt] <= destuffed_bit;
                        else if (field_cnt == 7'd31)
                            is_rtr <= destuffed_bit;
                        else if (field_cnt == 7'd32) begin
                            state     <= S_CONTROL;               // this bit is r1
                            field_cnt <= 7'd0;                    // r0 comes next
                        end
                    end
                end
            end

            // control field: r0 + DLC[3:0]
            S_CONTROL: begin
                if (destuffed_valid) begin
                    field_cnt <= field_cnt + 1'b1;
                    case (field_cnt)
                        7'd0: ;
                        7'd1: dlc[3] <= destuffed_bit;
                        7'd2: dlc[2] <= destuffed_bit;
                        7'd3: dlc[1] <= destuffed_bit;
                        7'd4: begin
                            dlc            <= dlc_eff;
                            field_cnt      <= 7'd0;
                            data_bits_left <= {3'd0, dlc_eff} << 3;
                            state          <= ((dlc_eff == 4'd0) || is_rtr) ? S_CRC : S_DATA;
                        end
                        default: ;
                    endcase
                end
            end

            // data field
            S_DATA: begin
                if (destuffed_valid) begin
                    dshift         <= {dshift[6:0], destuffed_bit};
                    data_bits_left <= data_bits_left - 1'b1;
                    if (dbit == 3'd7) begin
                        // byte complete: store it at the next data index
                        dbyte_we    <= 1'b1;
                        dbyte_waddr <= dcount[2:0];
                        dbyte_wdata <= {dshift[6:0], destuffed_bit};
                        dcount      <= dcount + 4'd1;
                        dbit        <= 3'd0;
                    end else begin
                        dbit        <= dbit + 3'd1;
                    end
                    if (data_bits_left == 7'd1) begin
                        field_cnt <= 7'd0;
                        state     <= S_CRC;
                    end
                end
            end

            // CRC field
            S_CRC: begin
                if (destuffed_valid) begin
                    rx_crc    <= {rx_crc[13:0], destuffed_bit};
                    field_cnt <= field_cnt + 1'b1;
                    if (field_cnt == 7'd14) begin
                        state     <= S_ACK_EOF;
                        field_cnt <= 7'd0;
                    end
                end
            end

            // CRC delimiter + ACK slot + ACK delimiter + EOF
            S_ACK_EOF: begin
                if (sample_tick) begin
                    if (consec_same == 3'd5) begin
                        consec_same <= 3'd0;          // trailing stuff bit
                    end else begin
                        field_cnt <= field_cnt + 1'b1;

                        // field_cnt: 0 CRC delim, 1 ACK slot, 2 ACK delim, 3-9 EOF
                        if ((field_cnt == 7'd1) && (sampled_bit == 1'b1))
                            err_flags[1] <= 1'b1;     // nobody drove ACK

                        if (field_cnt >= 7'd9) begin
                            if (crc_reg != rx_crc) begin
                                frm_crc_err  <= 1'b1;
                                err_flags[2] <= 1'b1;
                            end
                            out_idx    <= 5'd0;
                            byte_valid <= 1'b0;
                            state      <= S_EMIT;
                        end
                    end
                end
                if (idle_timer >= ({16'd0, bit_time} << 4)) begin
                    if (crc_reg != rx_crc) begin
                        frm_crc_err  <= 1'b1;
                        err_flags[2] <= 1'b1;
                    end
                    out_idx    <= 5'd0;
                    byte_valid <= 1'b0;
                    state      <= S_EMIT;
                end
            end

            // emit the frame record, 1 byte per accepted handshake
            S_EMIT: begin
                if (!byte_valid || byte_ready) begin
                    if ((out_idx == 5'd0) && (total_after > MAX_OUT_W)) begin
                        // next record would pass the limit: drop it, flag, end
                        err_flags[4] <= 1'b1;
                        byte_valid   <= 1'b0;
                        state        <= S_DONE;
                    end else if (out_idx < out_len) begin
                        byte_data  <= emit_byte;
                        byte_valid <= 1'b1;
                        out_idx    <= out_idx + 5'd1;
                        total_out  <= total_out + 10'd1;
                    end else begin
                        byte_valid <= 1'b0;
                        if (total_out >= MAX_OUT_W) begin
                            // limit filled exactly: end the capture
                            err_flags[4] <= 1'b1;
                            state        <= S_DONE;
                        end else begin
                            state <= err_resync ? S_WAIT_IDLE : S_WAIT_SOF;
                        end
                    end
                end
            end

            // capture session finished
            S_DONE: begin
                byte_valid <= 1'b0;
                busy       <= 1'b0;
                if (!done_sent) begin
                    done      <= 1'b1; // one-cycle pulse
                    done_sent <= 1'b1;
                end

                if (!enable) begin
                    state <= S_OFF;
                end else if (start) begin
                    frm_crc_err   <= 1'b0;
                    frm_stuff_err <= 1'b0;
                    err_resync    <= 1'b0;
                    baud_locked   <= 1'b0;
                    bit_time      <= 0;
                    min_pulse     <= INIT_MIN;
                    edge_tally    <= 5'd0;
                    edge_cnt      <= 0;
                    idle_timer    <= 32'd0;
                    total_out     <= 10'd0;
                    done          <= 1'b0;
                    done_sent     <= 1'b0;

                    if (!rx_s) begin
                        // bus dominant at start: flag and finish again
                        err_flags <= 8'h01;
                    end else begin
                        err_flags <= 8'h00;
                        busy      <= 1'b1;
                        state     <= S_WAIT_IDLE;
                    end
                end
            end

            default: state <= S_OFF;

            endcase
				
            // stuff rule violation
            if (stuff_abort && in_stuffed) begin
                err_flags[3] <= 1'b1;
                out_idx      <= 5'd0;
                byte_valid   <= 1'b0;
                err_resync   <= 1'b1;
                state        <= S_EMIT;
            end

            // global disable
            if (!enable && (state != S_OFF)) begin
                state       <= S_OFF;
                busy        <= 1'b0;
                done        <= 1'b0;
                byte_valid  <= 1'b0;
                baud_locked <= 1'b0;
                err_flags   <= 8'h00;
            end
        end
    end

endmodule