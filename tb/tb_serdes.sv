// Self-checking testbench for the 8b/10b SerDes link.
//
//  Test 1  Exhaustive codec check against golden vectors from an independent reference
//          (vectors/golden.mem, made by scripts/gen_golden.py): all 256 data + 12 control
//          characters at both running disparities, encoder and decoder, plus all 1024
//          possible 10-bit words fed to the decoder.
//  Test 2  Loopback with random traffic. The receiver is released 0..9 bit-clocks after
//          the transmitter so every possible word alignment is exercised. A scoreboard
//          checks every received character. A monitor checks run length and DC balance.
//  Test 3  Single-bit error injection: one flipped bit per trial, counting how many are
//          caught (code violation or disparity error) and checking for false alarms.
//
// Prints "RESULT: PASS" or "RESULT: FAIL" at the end.
`timescale 1ns/1ps

module tb_serdes;
    // ------------------------------------------------------------------ clock / reset
    logic clk = 1'b0;
    always #5 clk = ~clk;                      // 100 MHz bit clock (arbitrary)

    int errors   = 0;
    int cyc      = 0;
    always @(posedge clk) cyc <= cyc + 1;

    integer seed = 32'h5EED_1234;
    function automatic int rnd(input int n);  // uniform 0..n-1
        rnd = $unsigned($random(seed)) % n;
    endfunction

    localparam logic [7:0] K28_5 = 8'hBC;
    // Control characters used in random traffic: the 12 legal K characters minus K28.7.
    // K28.7 (0xFC) is left out on purpose: next to certain neighbours it forms a false comma
    // across a word boundary, which is why standards (1G Ethernet, PCIe, SATA) do not send it
    // and align only on K28.5. See the README.
    localparam int NK = 11;
    logic [7:0] kchars [0:NK-1];
    initial begin
        kchars[0]=8'h1C; kchars[1]=8'h3C; kchars[2]=8'h5C; kchars[3]=8'h7C;
        kchars[4]=8'h9C; kchars[5]=8'hBC; kchars[6]=8'hDC;
        kchars[7]=8'hF7; kchars[8]=8'hFB; kchars[9]=8'hFD; kchars[10]=8'hFE;
    end

    // ------------------------------------------------------------------ Test 1 DUTs
    logic [7:0] e_data;  logic e_k, e_rd;
    logic [9:0] e_code;  logic e_rd_out, e_kerr;
    enc_8b10b u_enc (.data(e_data), .k(e_k), .rd_in(e_rd), .code(e_code),
                     .rd_out(e_rd_out), .k_err(e_kerr));

    logic [9:0] d_code;  logic d_rd;
    logic [7:0] d_data;  logic d_k, d_cerr, d_derr, d_rd_out;
    dec_8b10b u_dec (.code(d_code), .rd_in(d_rd), .data(d_data), .k(d_k),
                     .code_err(d_cerr), .disp_err(d_derr), .rd_out(d_rd_out));

    // ------------------------------------------------------------------ link DUTs
    logic rst_tx = 1'b1, rst_rx = 1'b1, flip = 1'b0;
    logic [7:0] tx_data;  logic tx_k, tx_word_req, ser_tx, tx_k_err;
    logic ser_ch;
    logic [7:0] rx_data;  logic rx_k, rx_valid, rx_cerr, rx_derr, rx_locked, rx_slip;

    localparam int CH_DELAY = 3;
    serdes_tx u_tx (.clk(clk), .rst(rst_tx), .tx_data(tx_data), .tx_k(tx_k),
                    .tx_word_req(tx_word_req), .ser_out(ser_tx), .tx_k_err(tx_k_err));
    channel_model #(.DELAY(CH_DELAY)) u_ch (.clk(clk), .ser_in(ser_tx), .flip(flip), .ser_out(ser_ch));
    serdes_rx u_rx (.clk(clk), .rst(rst_rx), .ser_in(ser_ch), .rx_data(rx_data), .rx_k(rx_k),
                    .rx_valid(rx_valid), .code_err(rx_cerr), .disp_err(rx_derr),
                    .locked(rx_locked), .slip(rx_slip));

    // ------------------------------------------------------------------ stimulus store
    localparam int MAXW = 16384;
    logic [7:0] stim_d [0:MAXW-1];
    logic       stim_k [0:MAXW-1];
    int stim_n = 0;
    int tx_idx = 0;
    int load_cyc [0:MAXW-1];

    assign tx_data = (tx_idx < stim_n) ? stim_d[tx_idx] : K28_5;
    assign tx_k    = (tx_idx < stim_n) ? stim_k[tx_idx] : 1'b1;

    always @(posedge clk) begin
        if (!rst_tx && tx_word_req) begin
            if (tx_idx < MAXW) load_cyc[tx_idx] <= cyc;
            tx_idx <= tx_idx + 1;
        end
    end

    task automatic add_word(input logic [7:0] d, input logic k);
        stim_d[stim_n] = d; stim_k[stim_n] = k; stim_n++;
    endtask

    task automatic add_idles(input int n);
        for (int i = 0; i < n; i++) add_word(K28_5, 1'b1);
    endtask

    // random payload: mostly D characters, about 1 in 12 a legal K character
    task automatic add_random(input int n, input logic first_is_d);
        for (int i = 0; i < n; i++) begin
            if (!(first_is_d && i == 0) && rnd(12) == 0) add_word(kchars[rnd(NK)], 1'b1);
            else                                         add_word(rnd(256), 1'b0);
        end
    endtask

    // ------------------------------------------------------------------ stream monitor
    // run length <= 5 and running digital sum stays near zero (DC balance)
    int  mon_bits = 0, run_len = 0, max_run = 0, rds = -1, rds_min = 0, rds_max = 0;
    bit  mon_on = 0, prev_bit = 0;
    int  mon_errors = 0;
    always @(posedge clk) begin
        if (rst_tx) begin
            mon_on <= 0; mon_bits <= 0; run_len <= 0; rds <= -1;
        end else begin
            if (tx_word_req && !mon_on) mon_on <= 1;
            if (mon_on) begin
                if (mon_bits == 0 || ser_tx != prev_bit) run_len = 1; else run_len = run_len + 1;
                if (run_len > max_run) max_run = run_len;
                prev_bit <= ser_tx;
                rds = rds + (ser_tx ? 1 : -1);
                if (rds < rds_min) rds_min = rds;
                if (rds > rds_max) rds_max = rds;
                mon_bits <= mon_bits + 1;
                if ((mon_bits % 10) == 9 && rds != -1 && rds != 1 && !flip_active) begin
                    mon_errors = mon_errors + 1;
                end
            end
        end
    end
    bit flip_active = 0;       // set during Test 3, where the stream is deliberately corrupted
                               // downstream of the transmitter; the monitor watches the TX pin,
                               // so this stays 0 and is kept only for clarity.

    // ------------------------------------------------------------------ Test 1
    function automatic int ones10(input logic [9:0] v);
        ones10 = 0;
        for (int i = 0; i < 10; i++) ones10 += v[i];
    endfunction

    task automatic test_codec();
        logic [20:0] gold [0:535];
        bit valid_any [0:1023];
        int n_enc = 0, n_dec = 0, n_bad_words = 0, n_bad_flagged = 0;
        int n_wrongrd = 0, n_wrongrd_flagged = 0, n_wrongrd_unbalanced = 0, n_wrongrd_unbalanced_flagged = 0;
        int n_k = 0, n_d = 0;
        $readmemh("vectors/golden.mem", gold);
        for (int i = 0; i < 1024; i++) valid_any[i] = 0;
        for (int i = 0; i < 536; i++) valid_any[gold[i][19:10]] = 1;

        for (int i = 0; i < 536; i++) begin
            e_data = gold[i][7:0]; e_k = gold[i][8]; e_rd = gold[i][9];
            #1;
            n_enc++;
            if (gold[i][8]) n_k++; else n_d++;
            if (e_code !== gold[i][19:10] || e_rd_out !== gold[i][20] || e_kerr !== 1'b0) begin
                errors++;
                $display("  ENC MISMATCH data=%02x k=%0d rd=%0d: got code=%03x rd_out=%0d, want code=%03x rd_out=%0d",
                         e_data, e_k, e_rd, e_code, e_rd_out, gold[i][19:10], gold[i][20]);
            end
            d_code = gold[i][19:10]; d_rd = gold[i][9];
            #1;
            n_dec++;
            if (d_data !== gold[i][7:0] || d_k !== gold[i][8] || d_cerr !== 1'b0 ||
                d_derr !== 1'b0 || d_rd_out !== gold[i][20]) begin
                errors++;
                $display("  DEC MISMATCH code=%03x rd=%0d: got data=%02x k=%0d cerr=%0d derr=%0d rd_out=%0d, want data=%02x k=%0d rd_out=%0d",
                         d_code, d_rd, d_data, d_k, d_cerr, d_derr, d_rd_out, gold[i][7:0], gold[i][8], gold[i][20]);
            end
        end

        // every one of the 1024 words, at both running disparities
        for (int c = 0; c < 1024; c++) begin
            for (int r = 0; r < 2; r++) begin
                d_code = c[9:0]; d_rd = r[0];
                #1;
                if (!valid_any[c]) begin
                    n_bad_words++;
                    if (d_cerr) n_bad_flagged++;
                    else begin
                        errors++;
                        $display("  ILLEGAL WORD NOT FLAGGED code=%03x rd=%0d", c, r);
                    end
                end else begin
                    if (d_cerr) begin
                        errors++;
                        $display("  LEGAL WORD FLAGGED AS ILLEGAL code=%03x rd=%0d", c, r);
                    end
                    // is this word legal at this rd? (is it in the golden table with this rd_in)
                    begin : chk_rd
                        bit legal_here = 0;
                        for (int i = 0; i < 536; i++)
                            if (gold[i][19:10] == c[9:0] && gold[i][9] == r[0]) legal_here = 1;
                        if (!legal_here) begin
                            n_wrongrd++;
                            if (d_derr) n_wrongrd_flagged++;
                            if (ones10(c[9:0]) != 5) begin
                                n_wrongrd_unbalanced++;
                                if (d_derr) n_wrongrd_unbalanced_flagged++;
                                else begin
                                    errors++;
                                    $display("  DISPARITY ERROR MISSED code=%03x rd=%0d", c, r);
                                end
                            end
                        end else if (d_derr) begin
                            errors++;
                            $display("  FALSE DISPARITY ERROR code=%03x rd=%0d", c, r);
                        end
                    end
                end
            end
        end

        $display("TEST 1 codec: %0d encoder + %0d decoder vectors (%0d D, %0d K entries) vs reference",
                 n_enc, n_dec, n_d, n_k);
        $display("  illegal 10-bit words flagged: %0d / %0d", n_bad_flagged, n_bad_words);
        $display("  legal words presented at the wrong running disparity: %0d, disparity error raised on %0d",
                 n_wrongrd, n_wrongrd_flagged);
        $display("    of those, unbalanced words: %0d, flagged %0d",
                 n_wrongrd_unbalanced, n_wrongrd_unbalanced_flagged);
        if (n_wrongrd != n_wrongrd_flagged) begin
            errors++;
            $display("  SOME WRONG-DISPARITY WORDS WERE NOT FLAGGED");
        end
    endtask

    // ------------------------------------------------------------------ Test 2
    int sb_exp = 0, sb_first = 0, sb_checked = 0, sb_err = 0, sb_seen = 0, sb_nidle = 0, sb_ndata = 0;
    bit sb_on = 0;

    always @(posedge clk) begin
        if (sb_on && rx_valid) begin
            if (rx_cerr || rx_derr) begin
                sb_err++;
            end
            if (!sb_seen) begin
                if (!(rx_k && rx_data == K28_5)) begin   // first non-idle character
                    sb_seen = 1; sb_exp = sb_nidle;
                end
            end
            if (sb_seen && sb_exp < sb_nidle + sb_ndata) begin
                if (rx_data !== stim_d[sb_exp] || rx_k !== stim_k[sb_exp]) begin
                    sb_err++;
                    if (sb_err < 10)
                        $display("  SCOREBOARD MISMATCH word %0d: got %02x/k%0d want %02x/k%0d",
                                 sb_exp, rx_data, rx_k, stim_d[sb_exp], stim_k[sb_exp]);
                end
                sb_exp++; sb_checked++;
            end
        end
    end

    task automatic reset_link();
        rst_tx = 1; rst_rx = 1; flip = 0;
        repeat (4) @(negedge clk);
        tx_idx = 0;
    endtask

    task automatic loopback(input int offset, input int n_idle, input int n_data);
        stim_n = 0;
        add_idles(n_idle);
        add_random(n_data, 1'b1);
        add_idles(8);
        sb_nidle = n_idle; sb_ndata = n_data; sb_seen = 0; sb_exp = 0; sb_checked = 0; sb_err = 0;
        reset_link();
        sb_on = 1;
        @(negedge clk); rst_tx = 0;
        repeat (offset) @(negedge clk);
        rst_rx = 0;
        wait (sb_checked >= n_data || cyc > 400000);
        repeat (30) @(negedge clk);
        sb_on = 0;
        if (sb_checked != n_data || sb_err != 0 || !rx_locked) begin
            errors++;
            $display("  offset %0d: FAIL (checked %0d/%0d, errors %0d, locked %0d)",
                     offset, sb_checked, n_data, sb_err, rx_locked);
        end else
            $display("  offset %0d: ok  (%0d characters, 0 errors)", offset, sb_checked);
    endtask

    task automatic test_loopback();
        int saved_max;
        $display("TEST 2 loopback, receiver released 0..9 bit-clocks late (every word alignment):");
        for (int off = 0; off < 10; off++) loopback(off, 20, 2000);
        $display("  stream monitor: longest run of equal bits = %0d, digital sum range = [%0d, %0d], DC-balance violations at word boundaries = %0d",
                 max_run, rds_min, rds_max, mon_errors);
        if (max_run > 5)  begin errors++; $display("  RUN LENGTH VIOLATION"); end
        if (mon_errors != 0) begin errors++; $display("  DC BALANCE VIOLATION"); end
    endtask

    // ------------------------------------------------------------------ Test 3
    localparam int NTRIALS = 300, BLK = 38, NIDLE_T = 8, LATC = 30, CLEAN_AFTER = 140;
    int flip_word [0:NTRIALS-1];
    int flip_bit  [0:NTRIALS-1];
    int flip_cyc  [0:NTRIALS-1];
    bit flipped   [0:NTRIALS-1];
    bit detected  [0:NTRIALS-1];
    int flip_cd = 0, false_alarms = 0, cur_t = 0;
    int det_lat_max = 0, det_fast = 0;
    bit t3_on = 0;

    always @(posedge clk) begin
        flip <= 1'b0;
        if (t3_on) begin
            if (flip_cd > 0) begin
                flip_cd <= flip_cd - 1;
                if (flip_cd == 1) flip <= 1'b1;
            end
            if (!rst_tx && tx_word_req) begin
                for (int t = 0; t < NTRIALS; t++)
                    if (tx_idx == flip_word[t]) flip_cd <= flip_bit[t] + CH_DELAY + 1;
            end
            if (flip) begin
                flip_cyc[cur_flip_t()] = cyc; flipped[cur_flip_t()] = 1;
            end
        end
    end

    // trial whose flip is currently being delivered (the last one whose word has been loaded)
    function automatic int cur_flip_t();
        cur_flip_t = 0;
        for (int t = 0; t < NTRIALS; t++) if (tx_idx > flip_word[t]) cur_flip_t = t;
    endfunction

    // classify receiver error flags by trial
    always @(posedge clk) begin
        if (t3_on && rx_valid && !rst_rx) begin
            // advance the trial pointer when the next trial's first word has had time to arrive
            while (cur_t + 1 < NTRIALS && (cur_t + 1) * BLK < MAXW &&
                   load_cyc[(cur_t + 1) * BLK] != 0 && cyc >= load_cyc[(cur_t + 1) * BLK] + LATC)
                cur_t++;
            if (rx_cerr || rx_derr) begin
                if (flipped[cur_t]) begin
                    if (!detected[cur_t]) begin
                        if (cyc - flip_cyc[cur_t] > det_lat_max) det_lat_max = cyc - flip_cyc[cur_t];
                        if (cyc - flip_cyc[cur_t] <= 40) det_fast++;
                    end
                    detected[cur_t] = 1;
                end
                else if (load_cyc[cur_t * BLK] != 0 && cyc >= load_cyc[cur_t * BLK] + LATC + CLEAN_AFTER)
                    false_alarms++;
            end
        end
    end

    task automatic test_errors();
        int n_det = 0, n_flip = 0;
        stim_n = 0;
        for (int t = 0; t < NTRIALS; t++) begin
            add_idles(NIDLE_T);
            add_random(BLK - NIDLE_T, 1'b1);
            flip_word[t] = t * BLK + NIDLE_T + 12 + rnd(15);
            flip_bit[t]  = rnd(10);
            flipped[t] = 0; detected[t] = 0; flip_cyc[t] = 0;
        end
        for (int i = 0; i < MAXW; i++) load_cyc[i] = 0;
        reset_link();
        cur_t = 0; false_alarms = 0; flip_cd = 0; det_lat_max = 0; det_fast = 0;
        t3_on = 1;
        @(negedge clk); rst_tx = 0;
        repeat (3) @(negedge clk);
        rst_rx = 0;
        wait (tx_idx >= stim_n + 6);
        repeat (60) @(negedge clk);
        t3_on = 0;
        for (int t = 0; t < NTRIALS; t++) begin
            if (flipped[t]) n_flip++;
            if (flipped[t] && detected[t]) n_det++;
        end
        $display("TEST 3 single-bit error injection: %0d bits flipped, %0d caught by a code violation or disparity error (%0d%%), %0d missed, false alarms on clean data: %0d",
                 n_flip, n_det, (n_flip == 0) ? 0 : (100 * n_det) / n_flip, n_flip - n_det, false_alarms);
        $display("  first flag came within 40 bit-clocks (about 4 words) of the flip in %0d of %0d trials; slowest was %0d bit-clocks",
                 det_fast, n_det, det_lat_max);
        if (n_flip != NTRIALS) begin errors++; $display("  injector delivered %0d of %0d flips", n_flip, NTRIALS); end
        if (false_alarms != 0) begin errors++; $display("  FALSE ALARMS"); end
        if ((100 * n_det) / (n_flip == 0 ? 1 : n_flip) < THRESH_PCT) begin
            errors++; $display("  DETECTION RATE BELOW %0d%%", THRESH_PCT);
        end
    endtask
    localparam int THRESH_PCT = 90;

    // ------------------------------------------------------------------ main
    initial begin
        if ($test$plusargs("vcd")) begin
            $dumpfile("sim/serdes.vcd");
            $dumpvars(0, tb_serdes);
        end
        for (int i = 0; i < MAXW; i++) load_cyc[i] = 0;
        #1;
        test_codec();
        test_loopback();
        test_errors();
        if (errors == 0) $display("RESULT: PASS");
        else             $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

    // watchdog
    initial begin
        #200_000_000;
        $display("RESULT: FAIL (timeout)");
        $finish;
    end
endmodule
