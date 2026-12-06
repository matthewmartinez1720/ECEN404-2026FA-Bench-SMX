`timescale 1ns / 1ps

module glitch_filter_new #(
    parameter integer N    = 2,     // samples a new level must have
    parameter [0:0]   INIT = 1'b1   // output level after reset
)(
    input  wire clk,
    input  wire rst_n,
    input  wire d,                  // asynchronous probe input
    output reg  q                   // synchronised + filtered output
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

    localparam integer NN = (N < 1) ? 1 : N;
    localparam integer CW = clog2_int(NN + 1);

    reg          s1, s2;            // synchroniser
    reg [CW-1:0] run;               // consecutive samples that differ from q

    always @(posedge clk) begin
        if (!rst_n) begin
            s1  <= INIT;
            s2  <= INIT;
            q   <= INIT;
            run <= {CW{1'b0}};
        end else begin
            s1 <= d;
            s2 <= s1;

            if (s2 != q) begin
                if (run >= NN - 1) begin
                    q   <= s2;
                    run <= {CW{1'b0}};
                end else begin
                    run <= run + 1'b1;
                end
            end else begin
                run <= {CW{1'b0}};
            end
        end
    end

endmodule
