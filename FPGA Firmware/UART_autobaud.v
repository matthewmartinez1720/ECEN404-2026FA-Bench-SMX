`timescale 1ns / 1ps

module uart_autobaud_samples_new #(
    parameter integer MIN_BIT_TICKS       = 16,    // 16x oversample @ MAX_BAUD
    parameter integer MAX_BIT_TICKS       = 3333,  // sample_hz / MIN_BAUD = 4 MHz / 1200
    parameter integer EDGE_COUNT_REQUIRED = 8,
    parameter integer ANCHOR_MIN_TICKS    = 14     // shortest low pulse taken as a start bit
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        enable,
    input  wire        start,

    input  wire        sample_ce,
    input  wire        sample_in,

    output reg [15:0]  bit_ticks,
    output reg         baud_valid,
    output reg         busy,
    output reg         anchor_reject   // 1-clk pulse: anchor was a glitch, dropped
);

    reg        prev_sample;
    reg [15:0] edge_ticks;
    reg [3:0]  edge_count;
    reg [15:0] min_ticks;
    reg        first_edge;
    reg        anchor_ok;

    // sized copies of the integer parameters, added bc of ISE misevaluation during routing
    localparam [15:0] MIN_TICKS_W    = MIN_BIT_TICKS;
    localparam [15:0] MAX_TICKS_W    = MAX_BIT_TICKS;
    localparam [15:0] ANCHOR_TICKS_W = ANCHOR_MIN_TICKS;
    localparam [3:0]  EDGES_REQ_W    = EDGE_COUNT_REQUIRED;

    wire edge_seen = (sample_in != prev_sample);
    wire in_range  = (edge_ticks >= MIN_TICKS_W) &&
                     (edge_ticks <= MAX_TICKS_W);

    always @(posedge clk) begin
        if (!rst_n) begin
            prev_sample <= 1'b1;
            edge_ticks  <= 16'd0;
            edge_count  <= 4'd0;
            min_ticks   <= 16'd0;
            bit_ticks   <= 16'd16;
            baud_valid  <= 1'b0;
            busy        <= 1'b0;
            first_edge  <= 1'b0;
            anchor_ok   <= 1'b0;
            anchor_reject <= 1'b0;
        end else begin
            anchor_reject <= 1'b0;

            if (!enable) begin
                prev_sample <= 1'b1;
                edge_ticks  <= 16'd0;
                edge_count  <= 4'd0;
                min_ticks   <= 16'd0;
                baud_valid  <= 1'b0;
                busy        <= 1'b0;
                first_edge  <= 1'b0;
                anchor_ok   <= 1'b0;
            end else begin
                if (start) begin
                    prev_sample <= 1'b1;
                    edge_ticks  <= 16'd0;
                    edge_count  <= 4'd0;
                    min_ticks   <= 16'd0;
                    baud_valid  <= 1'b0;
                    busy        <= 1'b1;
                    first_edge  <= 1'b0;
                    anchor_ok   <= 1'b0;
                end else if (busy && sample_ce) begin
                    if (edge_seen) begin
                        if (!first_edge) begin
                            first_edge <= 1'b1;
                            anchor_ok  <= 1'b0;
                        end else if (!anchor_ok &&
                                     (edge_ticks < ANCHOR_TICKS_W)) begin
                            first_edge    <= 1'b0;
                            anchor_reject <= 1'b1;
                        end else begin
                            anchor_ok <= 1'b1;

                            if (in_range) begin
                                if (edge_count == 4'd0) begin
                                    min_ticks  <= edge_ticks;
                                    edge_count <= 4'd1;
                                end else begin
                                    if (edge_ticks < min_ticks)
                                        min_ticks <= edge_ticks;
                                    if (edge_count < EDGES_REQ_W)
                                        edge_count <= edge_count + 4'd1;
                                end

                                if ((edge_count + 4'd1) >= EDGES_REQ_W) begin
                                    bit_ticks  <= (edge_ticks < min_ticks) ? edge_ticks
                                                                           : min_ticks;
                                    baud_valid <= 1'b1;
                                    busy       <= 1'b0;
                                end
                            end
                        end

                        edge_ticks  <= 16'd1;
                        prev_sample <= sample_in;
                    end else begin
                        if (edge_ticks < MAX_TICKS_W)
                            edge_ticks <= edge_ticks + 16'd1;
                    end
                end
            end
        end
    end

endmodule