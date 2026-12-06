`timescale 1ns/1ps

module spi_decoder_new #(
    parameter integer CLK_HZ            = 64_000_000,
    parameter integer SAMPLE_HZ         = 64_000_000,
    parameter integer MAX_PAYLOAD_BYTES = 512,         // MOSI + MISO bytes per capture
    parameter integer TIMEOUT_CYCLES    = (CLK_HZ/100),
    parameter integer GLITCH_N          = 2,
    parameter integer SCLK_NO_CS_EDGES  = 4            // edges while CS high to flag
)(
    input  wire        clk,
    input  wire        rst_n,

    input  wire        enable,
    input  wire        start,
    input  wire [1:0]  mode, // SPI mode 0-3 = {CPOL, CPHA}, latched on start

    input  wire        sclk,
    input  wire        cs_n,
    input  wire        mosi,
    input  wire        miso,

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

    localparam integer PAIRS_MAX = MAX_PAYLOAD_BYTES / 2;    // 256 pairs
    localparam integer BUF_WORDS = PAIRS_MAX * 2;            // + 1 header each
    localparam integer AW        = clog2_int(BUF_WORDS);      // 9
    localparam integer IDLE_W    = clog2_int(TIMEOUT_CYCLES + 1);

    localparam [8:0]  PAIRS_MAX9 = PAIRS_MAX;
    localparam [AW:0] BUF_END    = BUF_WORDS;


    // record buffer: 1 write port (capture), 1 read port (read-out)
    (* ram_style = "block" *) reg [15:0] buf_mem [0:BUF_WORDS-1];

    reg            wr_en;
    reg [AW-1:0]   wr_addr;
    reg [15:0]     wr_data;
    reg [AW-1:0]   rd_addr;
    reg [15:0]     rd_word;

    always @(posedge clk) begin
        if (wr_en)
            buf_mem[wr_addr] <= wr_data;
        rd_word <= buf_mem[rd_addr];
    end

    // input conditioning: synchroniser + glitch filter
    wire sclk_s, cs_s, mosi_s, miso_s;

    glitch_filter_new #(.N(GLITCH_N), .INIT(1'b0)) u_gf_sclk
        (.clk(clk), .rst_n(rst_n), .d(sclk), .q(sclk_s));
    glitch_filter_new #(.N(GLITCH_N), .INIT(1'b1)) u_gf_cs
        (.clk(clk), .rst_n(rst_n), .d(cs_n), .q(cs_s));
    glitch_filter_new #(.N(GLITCH_N), .INIT(1'b0)) u_gf_mosi
        (.clk(clk), .rst_n(rst_n), .d(mosi), .q(mosi_s));
    glitch_filter_new #(.N(GLITCH_N), .INIT(1'b0)) u_gf_miso
        (.clk(clk), .rst_n(rst_n), .d(miso), .q(miso_s));

    reg sclk_prev, cs_prev;
    wire sclk_rise   = (sclk_prev == 1'b0) && (sclk_s == 1'b1);
    wire sclk_fall   = (sclk_prev == 1'b1) && (sclk_s == 1'b0);
    wire cs_assert   = (cs_prev == 1'b1) && (cs_s == 1'b0);
    wire cs_deassert = (cs_prev == 1'b0) && (cs_s == 1'b1);

    // mode latched on start
    reg  [1:0] mode_q;
    wire       cpol_q      = mode_q[1];
    wire       sample_edge = (mode_q[1] ^ mode_q[0]) ? sclk_fall : sclk_rise;

    // capture side
        localparam [1:0]
        C_IDLE  = 2'd0,
        C_ARMED = 2'd1,
        C_CAPT  = 2'd2,
        C_CLOSE = 2'd3;

    reg [1:0]        cst;
    reg [AW:0]       wr_ptr;        // next free word
    reg [AW-1:0]     hdr_ptr;       // header slot of the record being captured
    reg [AW:0]       commit_ptr;    // words released to the read-out side
    reg [7:0]        sh_mosi, sh_miso;
    reg [2:0]        bit_in_byte;
    reg [11:0]       bitlen_cur;
    reg [8:0]        pairs_used;    // pairs stored this capture (0..256)
    reg              have_txn;
    reg [IDLE_W-1:0] idle_cnt;
    reg              sclk_seen;     // any SCLK edge during this CS window
    reg              txn_err;       // CPOL mismatch on this transaction
    reg              trunc_cur;     // bits dropped because limit was hit
    reg              close_step;    // 0 = partial pair, 1 = header
    reg              cap_done;      // capture finished
    reg              assert_pend;   // CS asserted while closing last record
    reg              pend_cpol_err; // CPOL check
    reg [7:0]        nocs_edges;    // SCLK edges during this CS-high period

    wire buf_full = ((wr_ptr + {{AW{1'b0}}, 1'b1}) >= BUF_END);


    // readout side
    localparam [1:0]
        E_IDLE = 2'd0,
        E_WAIT = 2'd1,
        E_HI   = 2'd2,
        E_LO   = 2'd3;

    reg [1:0]  est;
    reg [AW:0] rd_ptr;

    wire can_emit = ~byte_valid;
    wire pending  = (rd_ptr != commit_ptr);

    always @(posedge clk) begin
        if (!rst_n) begin
            cst            <= C_IDLE;
            est            <= E_IDLE;
            byte_valid     <= 1'b0;
            byte_data      <= 8'h00;
            busy           <= 1'b0;
            done           <= 1'b0;
            err_flags      <= 8'h00;

            sclk_prev      <= 1'b0;
            cs_prev        <= 1'b1;
            mode_q         <= 2'd0;

            wr_en          <= 1'b0;
            wr_addr        <= {AW{1'b0}};
            wr_data        <= 16'h0000;
            rd_addr        <= {AW{1'b0}};

            wr_ptr         <= {(AW+1){1'b0}};
            hdr_ptr        <= {AW{1'b0}};
            commit_ptr     <= {(AW+1){1'b0}};
            rd_ptr         <= {(AW+1){1'b0}};

            sh_mosi        <= 8'h00;
            sh_miso        <= 8'h00;
            bit_in_byte    <= 3'd0;
            bitlen_cur     <= 12'd0;
            pairs_used     <= 9'd0;
            have_txn       <= 1'b0;
            idle_cnt       <= {IDLE_W{1'b0}};
            sclk_seen      <= 1'b0;
            txn_err        <= 1'b0;
            trunc_cur      <= 1'b0;
            close_step     <= 1'b0;
            cap_done       <= 1'b0;
            assert_pend    <= 1'b0;
            pend_cpol_err  <= 1'b0;
            nocs_edges     <= 8'd0;
        end else begin
            done  <= 1'b0;
            wr_en <= 1'b0;

            if (byte_valid && byte_ready)
                byte_valid <= 1'b0;

            sclk_prev <= sclk_s;
            cs_prev   <= cs_s;

            if (!enable) begin
                cst           <= C_IDLE;
                est           <= E_IDLE;
                byte_valid    <= 1'b0;
                busy          <= 1'b0;
                done          <= 1'b0;
                err_flags     <= 8'h00;

                wr_ptr        <= {(AW+1){1'b0}};
                commit_ptr    <= {(AW+1){1'b0}};
                rd_ptr        <= {(AW+1){1'b0}};
                pairs_used    <= 9'd0;
                bit_in_byte   <= 3'd0;
                bitlen_cur    <= 12'd0;
                have_txn      <= 1'b0;
                idle_cnt      <= {IDLE_W{1'b0}};
                sclk_seen     <= 1'b0;
                txn_err       <= 1'b0;
                trunc_cur     <= 1'b0;
                close_step    <= 1'b0;
                cap_done      <= 1'b0;
                assert_pend   <= 1'b0;
                nocs_edges    <= 8'd0;
            end else begin

                // capture
                case (cst)
                    C_IDLE: begin
                        if (start) begin
                            busy          <= 1'b1;
                            mode_q        <= mode;
                            have_txn      <= 1'b0;
                            idle_cnt      <= {IDLE_W{1'b0}};
                            pairs_used    <= 9'd0;
                            wr_ptr        <= {(AW+1){1'b0}};
                            commit_ptr    <= {(AW+1){1'b0}};
                            rd_ptr        <= {(AW+1){1'b0}};
                            hdr_ptr       <= {AW{1'b0}};
                            sh_mosi       <= 8'h00;
                            sh_miso       <= 8'h00;
                            bit_in_byte   <= 3'd0;
                            bitlen_cur    <= 12'd0;
                            sclk_seen     <= 1'b0;
                            txn_err       <= 1'b0;
                            trunc_cur     <= 1'b0;
                            close_step    <= 1'b0;
                            assert_pend   <= 1'b0;
                            nocs_edges    <= 8'd0;
                            est           <= E_IDLE;
                            byte_valid    <= 1'b0;

                            if (cs_s == 1'b0) begin
                                // required signal not idle: 1 error record then capture is over
                                err_flags  <= 8'h01;
                                wr_en      <= 1'b1;
                                wr_addr    <= {AW{1'b0}};
                                wr_data    <= 16'h8000;
                                wr_ptr     <= {{AW{1'b0}}, 1'b1};
                                commit_ptr <= {{AW{1'b0}}, 1'b1};
                                cap_done   <= 1'b1;
                            end else begin
                                err_flags  <= 8'h00;
                                cap_done   <= 1'b0;
                                cst        <= C_ARMED;
                            end
                        end
                    end

                    C_ARMED: begin
                        if ((cs_assert || assert_pend) && !cap_done) begin
                            assert_pend <= 1'b0;
                            hdr_ptr     <= wr_ptr[AW-1:0];
                            wr_ptr      <= wr_ptr + {{AW{1'b0}}, 1'b1};
                            sh_mosi     <= 8'h00;
                            sh_miso     <= 8'h00;
                            bit_in_byte <= 3'd0;
                            bitlen_cur  <= 12'd0;
                            sclk_seen   <= 1'b0;
                            trunc_cur   <= 1'b0;
                            idle_cnt    <= {IDLE_W{1'b0}};
                            cst         <= C_CAPT;

                            // CPOL check on the CS edge
                            if (assert_pend) begin
                                txn_err <= pend_cpol_err;
                            end else begin
                                txn_err <= (sclk_s != cpol_q);
                                if (sclk_s != cpol_q)
                                    err_flags[3] <= 1'b1;
                            end
                        end else if (buf_full) begin
                            // no room left for another record
                            cap_done <= 1'b1;
                        end else if (have_txn) begin
                            if (idle_cnt == TIMEOUT_CYCLES - 1)
                                cap_done <= 1'b1;
                            else
                                idle_cnt <= idle_cnt + {{(IDLE_W-1){1'b0}}, 1'b1};
                        end
                    end

                    C_CAPT: begin
                        if ((cs_s == 1'b0) && (sclk_rise || sclk_fall))
                            sclk_seen <= 1'b1;

                        if ((cs_s == 1'b0) && sample_edge) begin
                            if (pairs_used == PAIRS_MAX9) begin
                                // capture limit reached: drop bit
                                trunc_cur <= 1'b1;
                            end else begin
                                sh_mosi    <= {sh_mosi[6:0], mosi_s};
                                sh_miso    <= {sh_miso[6:0], miso_s};
                                bitlen_cur <= bitlen_cur + 12'd1;

                                if (bit_in_byte == 3'd7) begin
                                    // byte complete: 1 word = {MOSI, MISO}
                                    wr_en       <= 1'b1;
                                    wr_addr     <= wr_ptr[AW-1:0];
                                    wr_data     <= {{sh_mosi[6:0], mosi_s},
                                                    {sh_miso[6:0], miso_s}};
                                    wr_ptr      <= wr_ptr + {{AW{1'b0}}, 1'b1};
                                    pairs_used  <= pairs_used + 9'd1;
                                    bit_in_byte <= 3'd0;
                                    sh_mosi     <= 8'h00;
                                    sh_miso     <= 8'h00;

                                    if ((pairs_used + 9'd1) == PAIRS_MAX9) begin
                                        // no room for more: close now
                                        trunc_cur  <= 1'b1;
                                        close_step <= 1'b1;   // nothing partial
                                        cst        <= C_CLOSE;
                                    end
                                end else begin
                                    bit_in_byte <= bit_in_byte + 3'd1;
                                end
                            end
                        end else if (cs_deassert) begin
                            if (!sclk_seen)
                                err_flags[1] <= 1'b1;
                            close_step <= (bit_in_byte == 3'd0);  // skip partial
                            cst        <= C_CLOSE;
                        end
                    end

                    // 2 cycles: trailing partial pair then header
                    C_CLOSE: begin
                        if (!close_step) begin
                            // trailing partial byte, left-aligned
                            wr_en      <= 1'b1;
                            wr_addr    <= wr_ptr[AW-1:0];
                            wr_data    <= {(sh_mosi << (4'd8 - {1'b0, bit_in_byte})),
                                           (sh_miso << (4'd8 - {1'b0, bit_in_byte}))};
                            wr_ptr     <= wr_ptr + {{AW{1'b0}}, 1'b1};
                            pairs_used <= pairs_used + 9'd1;
                            close_step <= 1'b1;

                            if ((pairs_used + 9'd1) == PAIRS_MAX9)
                                trunc_cur <= 1'b1;   // partial byte took the last slot
                        end else begin
                            // header word for this record
                            wr_en      <= 1'b1;
                            wr_addr    <= hdr_ptr;
                            wr_data    <= {(txn_err | ~sclk_seen), trunc_cur,
                                           2'b00, bitlen_cur};
                            commit_ptr <= wr_ptr;        // release the record
                            have_txn   <= 1'b1;
                            idle_cnt   <= {IDLE_W{1'b0}};
                            close_step <= 1'b0;

                            if (trunc_cur || (pairs_used == PAIRS_MAX9)) begin
                                cap_done <= 1'b1;        // limit reached
                                cst      <= C_IDLE;      // read-out finishes up
                            end else begin
                                cst      <= C_ARMED;
                            end
                        end

                        // new transaction may start during these two cycles
                        if (cs_assert) begin
                            assert_pend   <= 1'b1;
                            pend_cpol_err <= (sclk_s != cpol_q);
                            if (sclk_s != cpol_q)
                                err_flags[3] <= 1'b1;
                        end
                    end

                    default: cst <= C_IDLE;
                endcase

                // readout: stream committed words, high byte first
                case (est)
                    E_IDLE: begin
                        if (pending) begin
                            rd_addr <= rd_ptr[AW-1:0];
                            est     <= E_WAIT;
                        end
                    end

                    E_WAIT: begin              // BRAM read latency
                        est <= E_HI;
                    end

                    E_HI: begin
                        if (can_emit) begin
                            byte_data  <= rd_word[15:8];
                            byte_valid <= 1'b1;
                            est        <= E_LO;
                        end
                    end

                    E_LO: begin
                        if (can_emit) begin
                            byte_data  <= rd_word[7:0];
                            byte_valid <= 1'b1;
                            rd_ptr     <= rd_ptr + {{AW{1'b0}}, 1'b1};
                            est        <= E_IDLE;
                        end
                    end

                    default: est <= E_IDLE;
                endcase


                // capture finished
                if (busy && cap_done && !pending && (est == E_IDLE) &&
                    !byte_valid && (cst != C_CLOSE)) begin
                    busy     <= 1'b0;
                    done     <= 1'b1;
                    cap_done <= 1'b0;
                    cst      <= C_IDLE;
                end


                // SCLK without CS: clock edges during CS high period
                if (busy && cs_s && (sclk_rise || sclk_fall)) begin
                    if (nocs_edges != 8'hFF)
                        nocs_edges <= nocs_edges + 8'd1;
                    if ((nocs_edges + 8'd1) >= SCLK_NO_CS_EDGES[7:0])
                        err_flags[2] <= 1'b1;
                end else if (!cs_s) begin
                    nocs_edges <= 8'd0;
                end
            end
        end
    end

endmodule
