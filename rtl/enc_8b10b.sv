// 8b/10b encoder (Widmer-Franaszek code, as used by PCIe gen1/2, SATA, 1G Ethernet).
// Combinational: the running disparity (rd_in) is kept by the caller.
//
// Bit order of `code`: code[0] = 'a' is the FIRST bit sent on the wire,
// code[9] = 'j' is the last (a b c d e i f g h j).
//
// rd_in / rd_out: 0 = RD-  (more 0s sent so far),  1 = RD+  (more 1s sent so far)
module enc_8b10b (
    input  logic [7:0] data,    // HGF EDCBA, i.e. {y[2:0], x[4:0]} for Dx.y / Kx.y
    input  logic       k,       // 1 = control (K) character
    input  logic       rd_in,
    output logic [9:0] code,
    output logic       rd_out,
    output logic       k_err    // k=1 but data is not one of the 12 legal K characters
);
    // ---- table entries are written in wire order: leftmost bit is sent first ----
    // 5b/6b: {code used at RD-, code used at RD+}
    function automatic [11:0] t6(input logic [4:0] x);
        case (x)
            5'd0 : t6 = {6'b100111, 6'b011000};
            5'd1 : t6 = {6'b011101, 6'b100010};
            5'd2 : t6 = {6'b101101, 6'b010010};
            5'd3 : t6 = {6'b110001, 6'b110001};
            5'd4 : t6 = {6'b110101, 6'b001010};
            5'd5 : t6 = {6'b101001, 6'b101001};
            5'd6 : t6 = {6'b011001, 6'b011001};
            5'd7 : t6 = {6'b111000, 6'b000111};
            5'd8 : t6 = {6'b111001, 6'b000110};
            5'd9 : t6 = {6'b100101, 6'b100101};
            5'd10: t6 = {6'b010101, 6'b010101};
            5'd11: t6 = {6'b110100, 6'b110100};
            5'd12: t6 = {6'b001101, 6'b001101};
            5'd13: t6 = {6'b101100, 6'b101100};
            5'd14: t6 = {6'b011100, 6'b011100};
            5'd15: t6 = {6'b010111, 6'b101000};
            5'd16: t6 = {6'b011011, 6'b100100};
            5'd17: t6 = {6'b100011, 6'b100011};
            5'd18: t6 = {6'b010011, 6'b010011};
            5'd19: t6 = {6'b110010, 6'b110010};
            5'd20: t6 = {6'b001011, 6'b001011};
            5'd21: t6 = {6'b101010, 6'b101010};
            5'd22: t6 = {6'b011010, 6'b011010};
            5'd23: t6 = {6'b111010, 6'b000101};
            5'd24: t6 = {6'b110011, 6'b001100};
            5'd25: t6 = {6'b100110, 6'b100110};
            5'd26: t6 = {6'b010110, 6'b010110};
            5'd27: t6 = {6'b110110, 6'b001001};
            5'd28: t6 = {6'b001110, 6'b001110};
            5'd29: t6 = {6'b101110, 6'b010001};
            5'd30: t6 = {6'b011110, 6'b100001};
            default: t6 = {6'b101011, 6'b010100}; // 31
        endcase
    endfunction

    // 3b/4b for data characters: {code at RD-, code at RD+}, RD = disparity after the 6b block
    function automatic [7:0] t4d(input logic [2:0] y);
        case (y)
            3'd0: t4d = {4'b1011, 4'b0100};
            3'd1: t4d = {4'b1001, 4'b1001};
            3'd2: t4d = {4'b0101, 4'b0101};
            3'd3: t4d = {4'b1100, 4'b0011};
            3'd4: t4d = {4'b1101, 4'b0010};
            3'd5: t4d = {4'b1010, 4'b1010};
            3'd6: t4d = {4'b0110, 4'b0110};
            default: t4d = {4'b1110, 4'b0001};   // "primary" D.x.P7
        endcase
    endfunction

    // 3b/4b for control characters
    function automatic [7:0] t4k(input logic [2:0] y);
        case (y)
            3'd0: t4k = {4'b1011, 4'b0100};
            3'd1: t4k = {4'b0110, 4'b1001};
            3'd2: t4k = {4'b1010, 4'b0101};
            3'd3: t4k = {4'b1100, 4'b0011};
            3'd4: t4k = {4'b1101, 4'b0010};
            3'd5: t4k = {4'b0101, 4'b1010};
            3'd6: t4k = {4'b1001, 4'b0110};
            default: t4k = {4'b0111, 4'b1000};
        endcase
    endfunction

    function automatic [5:0] rev6(input logic [5:0] v);
        rev6 = {v[0], v[1], v[2], v[3], v[4], v[5]};
    endfunction
    function automatic [3:0] rev4(input logic [3:0] v);
        rev4 = {v[0], v[1], v[2], v[3]};
    endfunction
    function automatic [2:0] ones4(input logic [3:0] v);
        ones4 = v[0] + v[1] + v[2] + v[3];
    endfunction
    function automatic [2:0] ones6(input logic [5:0] v);
        ones6 = v[0] + v[1] + v[2] + v[3] + v[4] + v[5];
    endfunction

    wire [4:0] x = data[4:0];
    wire [2:0] y = data[7:5];

    // legal control characters: K28.0-K28.7 and K23.7 / K27.7 / K29.7 / K30.7
    wire k28   = (x == 5'd28);
    wire k_x7  = (y == 3'd7) && (x == 5'd23 || x == 5'd27 || x == 5'd29 || x == 5'd30);
    assign k_err = k && !(k28 || k_x7);

    logic [11:0] e6;
    logic [5:0]  b6;
    logic [7:0]  e4;
    logic [3:0]  b4;
    logic        rd_mid;
    logic        use_a7;

    always @* begin
        // ---- 6b block ----
        e6 = (k && k28) ? {6'b001111, 6'b110000} : t6(x);
        b6 = rd_in ? e6[5:0] : e6[11:6];
        // disparity after the 6b block: 4 ones -> RD+, 2 ones -> RD-, 3 ones -> unchanged
        rd_mid = (ones6(b6) == 3'd4) ? 1'b1 :
                 (ones6(b6) == 3'd2) ? 1'b0 : rd_in;

        // ---- 4b block ----
        // Alternate D.x.A7 avoids a run of five equal bits across the 6b/4b boundary
        use_a7 = !k && (y == 3'd7) &&
                 ((!rd_mid && (x == 5'd17 || x == 5'd18 || x == 5'd20)) ||
                  ( rd_mid && (x == 5'd11 || x == 5'd13 || x == 5'd14)));
        e4 = k ? t4k(y) : (use_a7 ? {4'b0111, 4'b1000} : t4d(y));
        b4 = rd_mid ? e4[3:0] : e4[7:4];
        rd_out = (ones4(b4) == 3'd3) ? 1'b1 :
                 (ones4(b4) == 3'd1) ? 1'b0 : rd_mid;

        // wire order: a b c d e i  f g h j ; bit 0 is sent first
        code = {rev4(b4), rev6(b6)};
    end
endmodule
