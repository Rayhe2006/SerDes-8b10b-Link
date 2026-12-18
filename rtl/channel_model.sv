// Behavioural channel: a fixed bit delay plus a controllable single-bit error.
// Stands in for the wire. It models no loss, jitter or noise.
module channel_model #(
    parameter int DELAY = 3
) (
    input  logic clk,
    input  logic ser_in,
    input  logic flip,      // 1 for one cycle flips the bit passing through
    output logic ser_out
);
    logic [DELAY:0] pipe;
    always_ff @(posedge clk) pipe <= {pipe[DELAY-1:0], ser_in};
    assign ser_out = pipe[DELAY] ^ flip;
endmodule
