`timescale 1ns / 1ps

module uart_rx_buffered_autobaud_new #(
    parameter integer CLK_HZ            = 64_000_000,
    parameter integer MAX_BAUD          = 1_000_000,
    parameter integer MIN_BAUD          = 4800,
    parameter integer OVERSAMPLE        = 16,
    parameter [3:0]   INVERT_RX         = 4'b0000, // bit n inverts rx[n]
    parameter integer RAW_BYTES         = 2048,  // unused, kept for compatibility
    parameter integer IDLE_DONE_BITS    = 128,
    parameter integer OUT_BYTES         = 256,   // max data bytes per capture
    parameter integer FRAME_BITS        = 10,    // 1 start + 8 data + 1 stop
    parameter integer DROP_BAD_FRAMES   = 0,     // 0 = keep + flag, 1 = discard
    parameter integer ARM_TIMEOUT_TICKS = 0,     // 0 = disabled
    parameter integer GLITCH_N          = 5
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        enable,
    input  wire        start,
    input  wire [3:0]  rx,               // top_new: TTL, RS-232, RS-485, RS-422
    input  wire [1:0]  rx_sel,           // rx[] input to decode

    output reg         byte_valid,
    input  wire        byte_ready,
    output reg  [7:0]  byte_data,

    output reg         busy,
    output reg         done,

    output reg         baud_locked,
    output reg [15:0]  locked_bit_ticks,
    output reg         raw_overflow,     // never set: no raw buffer exists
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

    localparam integer SAMPLE_HZ     = MAX_BAUD * OVERSAMPLE;
    localparam integer MIN_BIT_TICKS = SAMPLE_HZ / MAX_BAUD;
    localparam integer MAX_BIT_TICKS = SAMPLE_HZ / MIN_BAUD;
    localparam integer MAX_OUT_DATA  = OUT_BYTES;

    localparam [11:0] MAX_OUT_W    = MAX_OUT_DATA;
    localparam [15:0] IDLE_BITS_W  = IDLE_DONE_BITS;
    localparam [31:0] SAMPLE_HZ_W  = SAMPLE_HZ;
    localparam [31:0] CLK_HZ_W     = CLK_HZ;

    localparam integer ANCHOR_MIN_TICKS = MIN_BIT_TICKS - MIN_BIT_TICKS / 8;

    // sample clock: exact divider when CLK_HZ / SAMPLE_HZ is an integer >= 2
    localparam integer SAMPLE_DIV = CLK_HZ / SAMPLE_HZ;                 // 16
    localparam integer EXACT_DIV  = ((CLK_HZ % SAMPLE_HZ) == 0) &&
                                    (SAMPLE_DIV >= 2);
    localparam integer DIV_N      = (SAMPLE_DIV < 2) ? 2 : SAMPLE_DIV;
    localparam integer DIV_W      = clog2_int(DIV_N);                   // 4
    localparam [DIV_W-1:0] DIV_LAST = DIV_N - 1;                        // 15

    localparam integer AW = 24;                       // frame-grid counter width
    localparam [AW-1:0] FRAME_BITS_W = FRAME_BITS;
    localparam [31:0]   ARM_TO_W     = ARM_TIMEOUT_TICKS;

    // suppress unused parameter warnings
    wire _unused_raw = |RAW_BYTES;

    // states
    localparam [3:0]
        ST_IDLE       = 4'd0,
        ST_HUNT_BAUD  = 4'd1,
        ST_HDR1       = 4'd2,
        ST_HDR2       = 4'd3,
        ST_ALIGN      = 4'd4,   // project the frame grid past "now"
        ST_WAIT_FRAME = 4'd5,   // wait for the next frame boundary
        ST_HUNT_EDGE  = 4'd6,
        ST_SAMPLE     = 4'd7,
        ST_RESYNC     = 4'd8,   // recover after a framing error
        ST_DONE       = 4'd9;

    reg [3:0] state;

    // input conditioning
    wire [3:0] rx_in = rx ^ INVERT_RX;
    wire [3:0] rx_f;                     // filtered, one per input

    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : g_rx
            glitch_filter_new #(.N(GLITCH_N), .INIT(1'b1)) u_gf_rx
                (.clk(clk), .rst_n(rst_n), .d(rx_in[g]), .q(rx_f[g]));
        end
    endgenerate

    wire rx_s = rx_f[rx_sel];

    // sample clock
    reg  [DIV_W-1:0] div_cnt;
    reg  [31:0]      sample_accum;
    wire [31:0]      sample_accum_sum = sample_accum + SAMPLE_HZ_W;
    wire             sample_ce        = (EXACT_DIV != 0)
                                        ? (div_cnt == DIV_LAST)
                                        : (sample_accum_sum >= CLK_HZ_W);

    // falling edge detect on the sample_ce grid
    reg rx_prev_ce;
    wire falling_edge_ce = sample_ce && rx_prev_ce && !rx_s;

    // autobaud
    wire [15:0] ab_bit_ticks;
    wire        ab_valid, ab_busy;
    wire        ab_anchor_reject;    // first falling edge was a glitch

    uart_autobaud_samples_new #(
        .MIN_BIT_TICKS       (MIN_BIT_TICKS),
        .MAX_BIT_TICKS       (MAX_BIT_TICKS),
        .EDGE_COUNT_REQUIRED (8),
        .ANCHOR_MIN_TICKS    (ANCHOR_MIN_TICKS)
    ) u_autobaud (
        .clk       (clk),
        .rst_n     (rst_n),
        .enable    (enable),
        .start     (start),
        .sample_ce (sample_ce),
        .sample_in (rx_s),
        .bit_ticks (ab_bit_ticks),
        .baud_valid(ab_valid),
        .busy      (ab_busy),
        .anchor_reject(ab_anchor_reject)
    );

    // per bit sampling state
    reg [15:0] half_bit_ticks;
    reg [15:0] tick_cnt;      // sample_ce ticks since reference edge/bit
    reg  [3:0] bit_idx;       // 0 = start, 1-8 = data bits, 9 = stop
    reg  [7:0] data_shreg;    // assembled byte (LSB first)
    reg [23:0] idle_tick_cnt; // idle sample_ce ticks while hunting
    reg [11:0] bytes_out;     // decoded data bytes emitted
    reg [15:0] resync_high;   // consecutive recessive ticks after a bad frame
    reg        abort_hdr;     // start check failed: send header, then finish

    // frame-grid alignment
    reg [AW-1:0] align_cnt;       // sample ticks since the anchor edge
    reg [AW-1:0] next_boundary;   // next predicted frame boundary
    reg [AW-1:0] frame_ticks;     // locked_bit_ticks * FRAME_BITS
    reg          first_edge_seen; // anchor captured
    reg          align_valid;     // anchor still trustworthy

    // arm watchdog
    reg [31:0] guard_cnt;
    wire       arm_timeout_en = (ARM_TIMEOUT_TICKS != 0);

    // Idle timeout threshold, from the locked bit period
    wire [23:0] idle_threshold = IDLE_BITS_W * locked_bit_ticks;

    // a falling edge is only a start bit if the line was recessive for 1/4 bit first
    wire [15:0] start_guard = locked_bit_ticks >> 2;

    // sequential
    always @(posedge clk) begin
        if (!rst_n) begin
            state            <= ST_IDLE;
            rx_prev_ce       <= 1'b1;
            sample_accum     <= 32'd0;
            div_cnt          <= {DIV_W{1'b0}};

            byte_valid       <= 1'b0;
            byte_data        <= 8'h00;

            busy             <= 1'b0;
            done             <= 1'b0;

            baud_locked      <= 1'b0;
            locked_bit_ticks <= 16'd0;
            raw_overflow     <= 1'b0;
            err_flags        <= 8'h00;

            half_bit_ticks   <= 16'd0;
            tick_cnt         <= 16'd0;
            bit_idx          <= 4'd0;
            data_shreg       <= 8'h00;
            idle_tick_cnt    <= 24'd0;
            bytes_out        <= 12'd0;
            resync_high      <= 16'd0;
            abort_hdr        <= 1'b0;

            align_cnt        <= {AW{1'b0}};
            next_boundary    <= {AW{1'b0}};
            frame_ticks      <= {AW{1'b0}};
            first_edge_seen  <= 1'b0;
            align_valid      <= 1'b0;
            guard_cnt        <= 32'd0;
        end else begin
            // defaults
            done <= 1'b0;

            // sample clock
            if (!enable || state == ST_IDLE || state == ST_DONE) begin
                sample_accum <= 32'd0;
                div_cnt      <= {DIV_W{1'b0}};
            end else if (sample_ce) begin
                sample_accum <= sample_accum_sum - CLK_HZ_W;
                div_cnt      <= {DIV_W{1'b0}};
            end else begin
                sample_accum <= sample_accum_sum;
                div_cnt      <= div_cnt + 1'b1;
            end

            if (sample_ce)
                rx_prev_ce <= rx_s;

            // framegrid tick counter
            if (sample_ce && first_edge_seen && align_valid) begin
                if (align_cnt == {AW{1'b1}})
                    align_valid <= 1'b0;   // too long; stop trusting it
                else
                    align_cnt <= align_cnt + {{(AW-1){1'b0}}, 1'b1};
            end

            // anchor: first falling edge after arming
            if (busy && !first_edge_seen && falling_edge_ce) begin
                first_edge_seen <= 1'b1;
                align_valid     <= 1'b1;
                align_cnt       <= {AW{1'b0}};
            end

            // anchor was a glitch
            if (ab_anchor_reject) begin
                first_edge_seen <= 1'b0;
                align_valid     <= 1'b0;
            end

            // arm watchdog
            if (arm_timeout_en && busy && !baud_locked && sample_ce)
                guard_cnt <= guard_cnt + 32'd1;

            // output handshake
            if (byte_valid && byte_ready)
                byte_valid <= 1'b0;

            // disable
            if (!enable) begin
                state           <= ST_IDLE;
                busy            <= 1'b0;
                baud_locked     <= 1'b0;
                byte_valid      <= 1'b0;
                first_edge_seen <= 1'b0;
                align_valid     <= 1'b0;
                err_flags       <= 8'h00;
                abort_hdr       <= 1'b0;
                guard_cnt       <= 32'd0;
            end else if (start) begin
                // start pulse
                busy             <= 1'b1;
                done             <= 1'b0;

                baud_locked      <= 1'b0;
                locked_bit_ticks <= 16'd0;
                half_bit_ticks   <= 16'd0;
                raw_overflow     <= 1'b0;

                tick_cnt         <= 16'd0;
                bit_idx          <= 4'd0;
                data_shreg       <= 8'h00;
                idle_tick_cnt    <= 24'd0;
                bytes_out        <= 12'd0;
                resync_high      <= 16'd0;

                align_cnt        <= {AW{1'b0}};
                next_boundary    <= {AW{1'b0}};
                frame_ticks      <= {AW{1'b0}};
                first_edge_seen  <= 1'b0;
                align_valid      <= 1'b0;
                guard_cnt        <= 32'd0;

                byte_valid       <= 1'b0;
                rx_prev_ce       <= 1'b1;

                if (!rx_s) begin
                    // required signal not idle: flag, send one error header & end capture
                    err_flags <= 8'h01;
                    abort_hdr <= 1'b1;
                    state     <= ST_HDR1;
                end else begin
                    err_flags <= 8'h00;
                    abort_hdr <= 1'b0;
                    state     <= ST_HUNT_BAUD;
                end
            end else begin
                case (state)

                ST_IDLE: begin
                    busy <= 1'b0;
                end

                // wait for autobaud to lock
                ST_HUNT_BAUD: begin
                    if (ab_valid) begin
                        baud_locked      <= 1'b1;
                        locked_bit_ticks <= ab_bit_ticks;
                        half_bit_ticks   <= ab_bit_ticks >> 1;
                        frame_ticks      <= {{(AW-16){1'b0}}, ab_bit_ticks} *
                                            FRAME_BITS_W;
                        state            <= ST_HDR1;
                    end
                end

                // emit 2 byte header, MSB first: {err, 3'b000, bit_ticks[11:0]}
                ST_HDR1: begin
                    if (!byte_valid) begin
                        byte_data  <= {(|err_flags), 3'b000, locked_bit_ticks[11:8]};
                        byte_valid <= 1'b1;
                        state      <= ST_HDR2;
                    end
                end

                ST_HDR2: begin
                    if (!byte_valid) begin
                        byte_data     <= locked_bit_ticks[7:0];
                        byte_valid    <= 1'b1;
                        tick_cnt      <= 16'd0;
                        idle_tick_cnt <= 24'd0;

                        if (abort_hdr) begin
                            state <= ST_DONE;
                            busy  <= 1'b0;
                            done  <= 1'b1;
                        end else if (first_edge_seen && align_valid) begin
                            // rejoin the frame grid projected from the anchor
                            next_boundary <= {AW{1'b0}};
                            state         <= ST_ALIGN;
                        end else begin
                            // no trustworthy anchor: fall back to hunting
                            state <= ST_HUNT_EDGE;
                        end
                    end
                end

                // advance the predicted boundary until it is ahead of "now"
                ST_ALIGN: begin
                    if (next_boundary <= align_cnt)
                        next_boundary <= next_boundary + frame_ticks;
                    else
                        state <= ST_WAIT_FRAME;
                end

                // resume decoding exactly at a frame boundary
                ST_WAIT_FRAME: begin
                    if (sample_ce) begin
                        if ((align_cnt + {{(AW-1){1'b0}}, 1'b1}) >= next_boundary) begin
                            if (!rx_s) begin
                                // boundary is a start bit: decode this frame
                                tick_cnt      <= 16'd1;
                                bit_idx       <= 4'd0;
                                idle_tick_cnt <= 24'd0;
                                align_cnt     <= {AW{1'b0}};
                                next_boundary <= frame_ticks;
                                state         <= ST_SAMPLE;
                            end else begin
                                // boundary is idle: next falling edge is a genuine start bit
                                idle_tick_cnt <= {8'd0, start_guard};
                                state         <= ST_HUNT_EDGE;
                            end
                        end
                    end
                end

                // hunt for the falling edge that opens the next frame
                // ends the capture after IDLE_DONE_BITS of idle line
                ST_HUNT_EDGE: begin
                    if (sample_ce) begin
                        if (rx_s) begin
                            if (idle_tick_cnt != {24{1'b1}})
                                idle_tick_cnt <= idle_tick_cnt + 24'd1;

                            if ((bytes_out != 12'd0 || baud_locked) &&
                                idle_tick_cnt >= idle_threshold) begin
                                state <= ST_DONE;
                                busy  <= 1'b0;
                                done  <= 1'b1;
                            end
                        end else if (rx_prev_ce &&
                                     (idle_tick_cnt >= {8'd0, start_guard})) begin
                            // qualified falling edge -> start bit
                            tick_cnt      <= 16'd1;
                            bit_idx       <= 4'd0;
                            idle_tick_cnt <= 24'd0;
                            align_cnt     <= {AW{1'b0}};
                            next_boundary <= frame_ticks;
                            state         <= ST_SAMPLE;
                        end else begin
                            // dominant but unqualified: restart the guard
                            idle_tick_cnt <= 24'd0;
                        end
                    end
                end

                // sample 10 bits of a UART frame
                ST_SAMPLE: begin
                    if (sample_ce) begin
                        if (bit_idx == 4'd0) begin
                            // Start bit centre
                            if (tick_cnt + 16'd1 >= half_bit_ticks) begin
                                if (rx_s) begin
                                    // not low at the centre -> glitch
                                    idle_tick_cnt <= 24'd0;
                                    state         <= ST_HUNT_EDGE;
                                end else begin
                                    bit_idx  <= 4'd1;
                                    tick_cnt <= 16'd0;
                                end
                            end else begin
                                tick_cnt <= tick_cnt + 16'd1;
                            end
                        end else begin
                            // data/stop bit centres
                            if (tick_cnt + 16'd1 >= locked_bit_ticks) begin
                                if (bit_idx <= 4'd8) begin
                                    // data bit: LSB first
                                    data_shreg <= {rx_s, data_shreg[7:1]};
                                    bit_idx    <= bit_idx + 4'd1;
                                    tick_cnt   <= 16'd0;
                                end else if (rx_s) begin
                                    // stop bit high -> good frame
                                    if (!byte_valid) begin
                                        byte_data  <= data_shreg;
                                        byte_valid <= 1'b1;
                                        bytes_out  <= bytes_out + 12'd1;
                                    end
                                    idle_tick_cnt <= 24'd0;

                                    if ((bytes_out + 12'd1) >= MAX_OUT_W) begin
                                        state <= ST_DONE;
                                        busy  <= 1'b0;
                                        done  <= 1'b1;
                                    end else begin
                                        state <= ST_HUNT_EDGE;
                                    end
                                end else begin
                                    // stop bit low -> framing error
                                    err_flags[1] <= 1'b1;

                                    if (DROP_BAD_FRAMES == 0) begin
                                        if (!byte_valid) begin
                                            byte_data  <= data_shreg;
                                            byte_valid <= 1'b1;
                                            bytes_out  <= bytes_out + 12'd1;
                                        end
                                    end

                                    resync_high   <= 16'd0;
                                    idle_tick_cnt <= 24'd0;

                                    if ((DROP_BAD_FRAMES == 0) &&
                                        ((bytes_out + 12'd1) >= MAX_OUT_W)) begin
                                        state <= ST_DONE;
                                        busy  <= 1'b0;
                                        done  <= 1'b1;
                                    end else begin
                                        state <= ST_RESYNC;
                                    end
                                end
                            end else begin
                                tick_cnt <= tick_cnt + 16'd1;
                            end
                        end
                    end
                end

                // after a framing error, wait for a full recessive bit before trsuting another edge
                ST_RESYNC: begin
                    if (sample_ce) begin
                        if (!rx_s) begin
                            resync_high <= 16'd0;
                        end else if (resync_high + 16'd1 >= locked_bit_ticks) begin
                            idle_tick_cnt <= {8'd0, start_guard};
                            state         <= ST_HUNT_EDGE;
                        end else begin
                            resync_high <= resync_high + 16'd1;
                        end
                    end
                end

                ST_DONE: begin
                    busy <= 1'b0;
                end

                default: state <= ST_IDLE;
                endcase

                if (arm_timeout_en && busy && !baud_locked && !abort_hdr &&
                    (guard_cnt >= ARM_TO_W)) begin
                    state <= ST_DONE;
                    busy  <= 1'b0;
                    done  <= 1'b1;
                end
            end
        end
    end

endmodule

