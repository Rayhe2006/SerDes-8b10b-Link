// Receive side: serial bit stream in, aligned and decoded characters out.
//
// Word alignment ("comma alignment"): the receiver does not know where a 10-bit word
// starts. It keeps a sliding 10-bit window and looks for the K28.5 character, whose
// leading comma pattern (0011111 or 1100000) cannot appear across the boundary of two
// legal 8b/10b symbols. When it matches, it learns the word boundary and then emits a
// word every 10 bits. A K28.5 seen out of phase later re-aligns it (slip pulse).
//
// This is a bit-synchronous receiver: the sample clock is assumed to be the transmit bit
// clock (no clock/data recovery). See the README for what is and is not modelled.
module serdes_rx (
    input  logic       clk,
    input  logic       rst,
    input  logic       ser_in,
    output logic [7:0] rx_data,
    output logic       rx_k,
    output logic       rx_valid,   // rx_data / rx_k / error flags are valid this cycle
    output logic       code_err,
    output logic       disp_err,
    output logic       locked,
    output logic       slip        // pulses when the word boundary moved
);
    localparam logic [9:0] K285_NEG = 10'h17C;   // K28.5 sent at RD-: wire order 0011111010
    localparam logic [9:0] K285_POS = 10'h283;   // K28.5 sent at RD+: wire order 1100000101

    logic [9:0] win;
    logic [9:0] win_n;
    logic [3:0] bitcnt;      // bits of the current word already received
    logic [3:0] fill;        // how many real bits the window holds (saturates at 10)
    logic [9:0] word_q;
    logic       word_v;
    logic       word_sync;   // this word came from a comma match that (re)acquired alignment
    logic       word_sync_rd;
    logic       rd;

    assign win_n = {ser_in, win[9:1]};      // newest bit enters at the top, oldest ('a') ends at bit 0
    wire   match = (fill == 4'd10) && (win_n == K285_NEG || win_n == K285_POS);

    always_ff @(posedge clk) begin
        if (rst) begin
            win <= 10'd0; bitcnt <= 4'd0; fill <= 4'd0; locked <= 1'b0;
            word_q <= 10'd0; word_v <= 1'b0; slip <= 1'b0;
            word_sync <= 1'b0; word_sync_rd <= 1'b0;
        end else begin
            win    <= win_n;
            word_v <= 1'b0;
            slip   <= 1'b0;
            word_sync <= 1'b0;
            if (fill != 4'd10) fill <= fill + 4'd1;

            if (match) begin
                // comma found: this is the last bit of a word
                if (locked && bitcnt != 4'd9) slip <= 1'b1;
                // When alignment is (re)acquired the receiver has no history, so it takes the
                // running disparity from the comma itself: the RD- form (0011111010) was sent at RD-.
                if (!locked || bitcnt != 4'd9) begin
                    word_sync    <= 1'b1;
                    word_sync_rd <= (win_n == K285_POS);
                end
                locked <= 1'b1;
                bitcnt <= 4'd0;
                word_q <= win_n;
                word_v <= 1'b1;
            end else if (locked && bitcnt == 4'd9) begin
                bitcnt <= 4'd0;
                word_q <= win_n;
                word_v <= 1'b1;
            end else if (locked) begin
                bitcnt <= bitcnt + 4'd1;
            end
        end
    end

    // decode stage
    logic [7:0] d_data;
    logic       d_k, d_cerr, d_derr, d_rd;
    wire rd_use = word_sync ? word_sync_rd : rd;
    dec_8b10b u_dec (.code(word_q), .rd_in(rd_use), .data(d_data), .k(d_k),
                     .code_err(d_cerr), .disp_err(d_derr), .rd_out(d_rd));

    always_ff @(posedge clk) begin
        if (rst) begin
            rd <= 1'b0; rx_valid <= 1'b0; rx_data <= 8'd0; rx_k <= 1'b0;
            code_err <= 1'b0; disp_err <= 1'b0;
        end else begin
            rx_valid <= word_v;
            if (word_v) begin
                rx_data  <= d_data;
                rx_k     <= d_k;
                code_err <= d_cerr;
                disp_err <= d_derr;
                rd       <= d_rd;
            end else begin
                code_err <= 1'b0;
                disp_err <= 1'b0;
            end
        end
    end
endmodule
