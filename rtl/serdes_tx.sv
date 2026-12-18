// Transmit side: byte (or K character) in, serial 8b/10b stream out.
// tx_word_req pulses once per 10 bit-clocks; present tx_data/tx_k in that cycle.
module serdes_tx (
    input  logic       clk,
    input  logic       rst,
    input  logic [7:0] tx_data,
    input  logic       tx_k,
    output logic       tx_word_req,
    output logic       ser_out,
    output logic       tx_k_err
);
    logic [9:0] code;
    logic       rd_out;
    logic       rd;          // running disparity of everything sent so far

    enc_8b10b u_enc (.data(tx_data), .k(tx_k), .rd_in(rd), .code(code),
                     .rd_out(rd_out), .k_err(tx_k_err));

    serializer u_ser (.clk(clk), .rst(rst), .word(code), .word_req(tx_word_req),
                      .ser_out(ser_out));

    always_ff @(posedge clk) begin
        if (rst)              rd <= 1'b0;        // start at RD-
        else if (tx_word_req) rd <= rd_out;
    end
endmodule
