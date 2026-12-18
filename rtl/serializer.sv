// 10:1 serializer. One clock = one bit (the "bit clock").
// word_req is high in the last cycle of each word: the caller must present the next
// 10-bit word on `word` in that cycle; it is loaded on the following clock edge.
// The least-significant bit of `word` ('a' of the 8b/10b code) is sent first.
module serializer (
    input  logic       clk,
    input  logic       rst,
    input  logic [9:0] word,
    output logic       word_req,
    output logic       ser_out
);
    logic [9:0] sh;
    logic [3:0] cnt;

    assign word_req = (cnt == 4'd9);
    assign ser_out  = sh[0];

    always_ff @(posedge clk) begin
        if (rst) begin
            sh  <= 10'd0;
            cnt <= 4'd9;          // request the first word right away
        end else if (word_req) begin
            sh  <= word;
            cnt <= 4'd0;
        end else begin
            sh  <= {1'b0, sh[9:1]};
            cnt <= cnt + 4'd1;
        end
    end
endmodule
