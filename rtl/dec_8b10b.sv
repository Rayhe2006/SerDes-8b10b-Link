// 8b/10b decoder with code-violation and running-disparity checking.
// Same bit order as the encoder: code[0] = 'a' (first bit on the wire).
//
// How it works: the 6b and 4b blocks are first mapped back to a character (x, y, K).
// The character is then re-encoded at the current running disparity and at the opposite
// one, and compared with the received word:
//
//   matches the encoding at rd_in        -> good
//   matches only the encoding at ~rd_in  -> disp_err  (legal word, wrong running disparity)
//   matches neither                      -> code_err  (not a legal 8b/10b word at all)
//
// So code_err is exactly "this 10-bit word is not in the 8b/10b table", which the
// testbench checks against all 1024 possible words.
module dec_8b10b (
    input  logic [9:0] code,
    input  logic       rd_in,
    output logic [7:0] data,
    output logic       k,
    output logic       code_err,
    output logic       disp_err,
    output logic       rd_out
);
    function automatic [5:0] rev6(input logic [5:0] v);
        rev6 = {v[0], v[1], v[2], v[3], v[4], v[5]};
    endfunction
    function automatic [3:0] rev4(input logic [3:0] v);
        rev4 = {v[0], v[1], v[2], v[3]};
    endfunction
    function automatic [2:0] ones6(input logic [5:0] v);
        ones6 = v[0] + v[1] + v[2] + v[3] + v[4] + v[5];
    endfunction
    function automatic [2:0] ones4(input logic [3:0] v);
        ones4 = v[0] + v[1] + v[2] + v[3];
    endfunction

    // 6b (wire order, leftmost sent first) -> {valid, is_k28, data5}
    function automatic [6:0] d6(input logic [5:0] w);
        case (w)
            6'b100111, 6'b011000: d6 = {1'b1, 1'b0, 5'd0};
            6'b011101, 6'b100010: d6 = {1'b1, 1'b0, 5'd1};
            6'b101101, 6'b010010: d6 = {1'b1, 1'b0, 5'd2};
            6'b110001:            d6 = {1'b1, 1'b0, 5'd3};
            6'b110101, 6'b001010: d6 = {1'b1, 1'b0, 5'd4};
            6'b101001:            d6 = {1'b1, 1'b0, 5'd5};
            6'b011001:            d6 = {1'b1, 1'b0, 5'd6};
            6'b111000, 6'b000111: d6 = {1'b1, 1'b0, 5'd7};
            6'b111001, 6'b000110: d6 = {1'b1, 1'b0, 5'd8};
            6'b100101:            d6 = {1'b1, 1'b0, 5'd9};
            6'b010101:            d6 = {1'b1, 1'b0, 5'd10};
            6'b110100:            d6 = {1'b1, 1'b0, 5'd11};
            6'b001101:            d6 = {1'b1, 1'b0, 5'd12};
            6'b101100:            d6 = {1'b1, 1'b0, 5'd13};
            6'b011100:            d6 = {1'b1, 1'b0, 5'd14};
            6'b010111, 6'b101000: d6 = {1'b1, 1'b0, 5'd15};
            6'b011011, 6'b100100: d6 = {1'b1, 1'b0, 5'd16};
            6'b100011:            d6 = {1'b1, 1'b0, 5'd17};
            6'b010011:            d6 = {1'b1, 1'b0, 5'd18};
            6'b110010:            d6 = {1'b1, 1'b0, 5'd19};
            6'b001011:            d6 = {1'b1, 1'b0, 5'd20};
            6'b101010:            d6 = {1'b1, 1'b0, 5'd21};
            6'b011010:            d6 = {1'b1, 1'b0, 5'd22};
            6'b111010, 6'b000101: d6 = {1'b1, 1'b0, 5'd23};
            6'b110011, 6'b001100: d6 = {1'b1, 1'b0, 5'd24};
            6'b100110:            d6 = {1'b1, 1'b0, 5'd25};
            6'b010110:            d6 = {1'b1, 1'b0, 5'd26};
            6'b110110, 6'b001001: d6 = {1'b1, 1'b0, 5'd27};
            6'b001110:            d6 = {1'b1, 1'b0, 5'd28};
            6'b101110, 6'b010001: d6 = {1'b1, 1'b0, 5'd29};
            6'b011110, 6'b100001: d6 = {1'b1, 1'b0, 5'd30};
            6'b101011, 6'b010100: d6 = {1'b1, 1'b0, 5'd31};
            6'b001111, 6'b110000: d6 = {1'b1, 1'b1, 5'd28};   // K28
            default:              d6 = {1'b0, 1'b0, 5'd0};
        endcase
    endfunction

    // 4b (wire order) -> {valid, data3} for D characters and K23/27/29/30.7
    function automatic [3:0] d4(input logic [3:0] w);
        case (w)
            4'b1011, 4'b0100: d4 = {1'b1, 3'd0};
            4'b1001:          d4 = {1'b1, 3'd1};
            4'b0101:          d4 = {1'b1, 3'd2};
            4'b1100, 4'b0011: d4 = {1'b1, 3'd3};
            4'b1101, 4'b0010: d4 = {1'b1, 3'd4};
            4'b1010:          d4 = {1'b1, 3'd5};
            4'b0110:          d4 = {1'b1, 3'd6};
            4'b1110, 4'b0001, 4'b0111, 4'b1000: d4 = {1'b1, 3'd7};
            default:          d4 = {1'b0, 3'd0};
        endcase
    endfunction

    // 4b for K28.y: depends on which K28 6b form came first
    //   K28 sent as 001111 (RD+ afterwards) -> K.y uses the RD+ column
    //   K28 sent as 110000 (RD- afterwards) -> K.y uses the RD- column
    function automatic [3:0] d4k28(input logic [3:0] w, input logic after_pos);
        if (after_pos)
            case (w)
                4'b0100: d4k28 = {1'b1, 3'd0};
                4'b1001: d4k28 = {1'b1, 3'd1};
                4'b0101: d4k28 = {1'b1, 3'd2};
                4'b0011: d4k28 = {1'b1, 3'd3};
                4'b0010: d4k28 = {1'b1, 3'd4};
                4'b1010: d4k28 = {1'b1, 3'd5};
                4'b0110: d4k28 = {1'b1, 3'd6};
                4'b1000: d4k28 = {1'b1, 3'd7};
                default: d4k28 = {1'b0, 3'd0};
            endcase
        else
            case (w)
                4'b1011: d4k28 = {1'b1, 3'd0};
                4'b0110: d4k28 = {1'b1, 3'd1};
                4'b1010: d4k28 = {1'b1, 3'd2};
                4'b1100: d4k28 = {1'b1, 3'd3};
                4'b1101: d4k28 = {1'b1, 3'd4};
                4'b0101: d4k28 = {1'b1, 3'd5};
                4'b1001: d4k28 = {1'b1, 3'd6};
                4'b0111: d4k28 = {1'b1, 3'd7};
                default: d4k28 = {1'b0, 3'd0};
            endcase
    endfunction

    // wire-order views
    wire [5:0] w6 = rev6(code[5:0]);
    wire [3:0] w4 = rev4(code[9:6]);

    logic [6:0] r6;
    logic [3:0] r4;
    logic       is_k28, k_x7;
    logic [4:0] x;
    logic [2:0] ones;

    always @* begin
        r6     = d6(w6);
        is_k28 = r6[5];
        x      = r6[4:0];
        r4     = is_k28 ? d4k28(w4, (w6 == 6'b001111)) : d4(w4);

        // K23/27/29/30.7 are the only legal uses of the A7 form (0111/1000) on those x values
        k_x7 = !is_k28 && (w4 == 4'b0111 || w4 == 4'b1000) &&
               (x == 5'd23 || x == 5'd27 || x == 5'd29 || x == 5'd30);

        data = {r4[2:0], x};
        k    = is_k28 | k_x7;
    end

    // re-encode at both running disparities
    logic [9:0] c_same, c_opp;
    logic       rdo_same, rdo_opp, kerr_same, kerr_opp;
    enc_8b10b u_same (.data(data), .k(k), .rd_in(rd_in),  .code(c_same), .rd_out(rdo_same), .k_err(kerr_same));
    enc_8b10b u_opp  (.data(data), .k(k), .rd_in(~rd_in), .code(c_opp),  .rd_out(rdo_opp),  .k_err(kerr_opp));

    wire ok_same = r6[6] && r4[3] && !kerr_same && (c_same == code);
    wire ok_opp  = r6[6] && r4[3] && !kerr_opp  && (c_opp  == code);

    always @* begin
        ones     = code[0] + code[1] + code[2] + code[3] + code[4] +
                   code[5] + code[6] + code[7] + code[8] + code[9];
        code_err = !ok_same && !ok_opp;
        disp_err = !ok_same &&  ok_opp;
        rd_out   = ok_same ? rdo_same :
                   ok_opp  ? rdo_opp  :
                   (ones > 3'd5) ? 1'b1 : (ones < 3'd5) ? 1'b0 : rd_in;   // best guess after an error
    end
endmodule
