// SPDX-License-Identifier: MIT
// tb_mac_campaign.v - exhaustive fault campaign for all five builds, N = 4.
//
// One "trial" is: reset, two back-to-back runs on the same operands, one fault.
// Faults are tried in every multiply cycle of both runs and in every bit, for
// every moment at which risk can rise (product 0 to 3, or never). Risk then
// either stays high ("held") or is high for one cycle of run 1 ("pulse").
// Exceptions: a stuck-at fault is present the whole time, and a double transient
// never starts in the last cycle of a run (it needs two cycles of the same run).
// Held and pulse trials are counted apart. The fault-kind, risk-point and
// latency tables use held or never only; pulse trials have their own table.
// Writes build/fault_campaign.csv (one line per trial) and build/fault_tables.md.
// Must be compiled with -DFAULT_INJ. Prints exactly one TB_RESULT line.
// Written with an AI assistant. See README.md.
`timescale 1ns/1ps

module mac_campaign #(
    parameter MODE = 0
) (
    input wire clk
);
    localparam N    = 4;
    localparam SETS = 4;            // number of operand sets
    localparam SEED = 2024;
    localparam NO_RISK = N;         // "risk rises at product N" means never

    // fault kinds
    localparam CLEAN = -1, TRANSIENT = 0, DOUBLE = 1, STUCK = 2, SUMFLIP = 3, OPERAND = 4;
    // outcomes
    localparam DET_WRONG = 0, DET_RIGHT = 1, SILENT = 2, MASKED = 3, DISCARDED = 4;

    reg rst   = 1'b1;
    reg start = 1'b0;
    reg risk  = 1'b0;

    reg signed [7:0] a_mem [0:N-1];
    reg signed [7:0] b_mem [0:N-1];
    reg signed [7:0] a_set [0:SETS*N-1];
    reg signed [7:0] b_set [0:SETS*N-1];

    wire [1:0]         idx;
    wire signed [7:0]  a = a_mem[idx];
    wire signed [7:0]  b = b_mem[idx];
    wire               busy, done, err, checked;
    wire signed [17:0] result;

    mac_tr #(.MODE(MODE), .N(N)) dut (
        .clk(clk), .rst(rst), .start(start), .risk(risk), .a(a), .b(b),
        .idx(idx), .busy(busy), .done(done), .result(result),
        .err(err), .checked(checked)
    );

    integer errors = 0;             // failed self-checks
    integer rows   = 0;             // lines written to the CSV
    integer fd;                     // CSV file

    integer count [0:124];          // [fault kind*25 + risk point*5 + outcome]
    integer pulse_count [0:249];    // pulse trials: [run*125 + the same index]
    integer lat_sum [0:4];          // detection latency per fault kind
    integer lat_n   [0:4];
    integer lat_max [0:4];

    // Filled in by trial:
    integer len [0:1];              // multiply cycles of run 1 and run 2
    reg [1:0] chk;                  // "checked" of run 1 (bit 0) and run 2 (bit 1)
    integer outcome;

    // ---- names used in the files ------------------------------------------
    function [8*8-1:0] build_name(input integer m);
        case (m)
            0: build_name = "never";
            1: build_name = "always";
            2: build_name = "rule A";
            3: build_name = "rule B";
            default: build_name = "rule C";
        endcase
    endfunction

    function [8*16-1:0] kind_name(input integer k);
        case (k)
            TRANSIENT: kind_name = "transient";
            DOUBLE:    kind_name = "double_transient";
            STUCK:     kind_name = "stuck_at";
            SUMFLIP:   kind_name = "sum_flip";
            default:   kind_name = "operand_flip";
        endcase
    endfunction

    function [8*16-1:0] outcome_name(input integer o);
        case (o)
            DET_WRONG: outcome_name = "detected_wrong";
            DET_RIGHT: outcome_name = "detected_right";
            SILENT:    outcome_name = "silent";
            MASKED:    outcome_name = "masked";
            default:   outcome_name = "discarded";
        endcase
    endfunction

    task expect_true(input ok, input [8*40-1:0] what);
        begin
            if (ok !== 1'b1) begin
                errors = errors + 1;
                if (errors <= 10)
                    $display("  FAIL MODE=%0d: %0s (time %0t)", MODE, what, $time);
            end
        end
    endtask

    // ---- one trial ---------------------------------------------------------
    // kind      : which fault (CLEAN = none)
    // rk        : product at which risk rises in run 1 (NO_RISK = never)
    // pulse     : 0 = risk then stays high, also in run 2; 1 = one cycle only
    // frun,fcyc : run (0 or 1) and multiply cycle in which the fault starts
    // bit_no    : which bit is damaged
    // target    : stuck_at: the stuck value; operand_flip: operand 0..7
    //             (pair number * 2, plus 1 for b)
    task trial(input integer set, input integer kind, input integer rk, input pulse,
               input integer frun, input integer fcyc,
               input integer bit_no, input integer target);
        integer i, r, c, good, last_fault, latency;
        reg wrong, detected, discarded;
        begin
            rst  = 1'b1;                        // also clears rule B's memory
            risk = 1'b0;
            good = 0;
            for (i = 0; i < N; i = i + 1) begin
                a_mem[i] = a_set[set * N + i];
                b_mem[i] = b_set[set * N + i];
                good     = good + a_mem[i] * b_mem[i];   // before any damage
            end
            @(negedge clk);
            rst = 1'b0;

            if (kind == STUCK && target == 0) dut.fi_sa0 = 16'd1 << bit_no;
            if (kind == STUCK && target == 1) dut.fi_sa1 = 16'd1 << bit_no;

            wrong      = 1'b0;
            detected   = 1'b0;
            discarded  = 1'b0;
            latency    = -1;
            last_fault = (kind == DOUBLE) ? fcyc + 1 : fcyc;

            for (r = 0; r < 2; r = r + 1) begin
                start = 1'b1;
                @(negedge clk);
                start = 1'b0;
                c = 0;
                while (done !== 1'b1 && c < 40) begin
                    if (r == frun && latency < 0 && err === 1'b1) latency = c - fcyc;
                    if (rk == NO_RISK) risk = 1'b0;
                    else if (pulse)    risk = (r == 0 && c == rk);
                    else               risk = (r == 1 || c >= rk);
                    if (r == frun) begin
                        if (kind == TRANSIENT || kind == DOUBLE)
                            dut.fi_flip = (c >= fcyc && c <= last_fault)
                                          ? (16'd1 << bit_no) : 16'd0;
                        if (kind == SUMFLIP && c == fcyc)
                            dut.result = dut.result ^ (18'd1 << bit_no);
                        if (kind == OPERAND && c == fcyc) begin
                            if (target % 2 == 0)
                                a_mem[target / 2] = a_mem[target / 2] ^ (8'd1 << bit_no);
                            else
                                b_mem[target / 2] = b_mem[target / 2] ^ (8'd1 << bit_no);
                        end
                    end
                    #1;                         // let the design see the new inputs
                    // Rule C restarting at or after the fault throws its effect away.
                    if (r == frun && dut.restart && c >= last_fault &&
                        (kind == TRANSIENT || kind == DOUBLE || kind == SUMFLIP))
                        discarded = 1'b1;
                    c = c + 1;
                    @(negedge clk);
                end
                if (r == frun && latency < 0 && err === 1'b1) latency = c - fcyc;
                expect_true(done === 1'b1, "run ends");
                len[r] = c;
                chk[r] = checked;
                if (result !== good) wrong = 1'b1;
                if (err === 1'b1)    detected = 1'b1;
                dut.fi_flip = 16'd0;
                for (i = 0; i < N; i = i + 1) begin   // repair a damaged operand
                    a_mem[i] = a_set[set * N + i];
                    b_mem[i] = b_set[set * N + i];
                end
                risk = 1'b0;
                @(negedge clk);
            end
            dut.fi_sa0 = 16'd0;
            dut.fi_sa1 = 16'd0;

            if (detected)       outcome = wrong ? DET_WRONG : DET_RIGHT;
            else if (wrong)     outcome = SILENT;
            else if (discarded) outcome = DISCARDED;
            else                outcome = MASKED;

            if (kind == CLEAN) begin
                expect_true(outcome == MASKED, "no fault: right result, no err");
            end else begin
                i = kind * 25 + rk * 5 + outcome;
                if (pulse) pulse_count[frun * 125 + i] = pulse_count[frun * 125 + i] + 1;
                else       count[i] = count[i] + 1;
                if (detected && !pulse) begin
                    lat_sum[kind] = lat_sum[kind] + latency;
                    lat_n[kind]   = lat_n[kind] + 1;
                    if (latency > lat_max[kind]) lat_max[kind] = latency;
                end
                $fwrite(fd, "%0s,%0d,%0s,", build_name(MODE), set, kind_name(kind));
                if (rk == NO_RISK) $fwrite(fd, "none,none,");
                else               $fwrite(fd, "%0d,%0s,", rk, pulse ? "pulse" : "held");
                if (kind == STUCK) $fwrite(fd, ",,");   // present the whole time
                else               $fwrite(fd, "%0d,%0d,", frun + 1, fcyc);
                $fwrite(fd, "%0d,", bit_no);
                if (kind == STUCK || kind == OPERAND) $fwrite(fd, "%0d,", target);
                else                                  $fwrite(fd, ",");
                $fwrite(fd, "%0s,", outcome_name(outcome));
                if (detected && kind != STUCK) $fwrite(fd, "%0d", latency);
                $fwrite(fd, "\n");
                rows = rows + 1;
            end
        end
    endtask

    // ---- all faults for one operand set and one risk shape -----------------
    task faults_at(input integer set, input integer rk, input pulse);
        integer r, c, bit_no, target, len1, len2, flen;
        begin
            // Fault-free first: how long are the two runs?
            trial(set, CLEAN, rk, pulse, 0, 0, 0, 0);
            len1 = len[0];
            len2 = len[1];

            for (r = 0; r < 2; r = r + 1) begin
                flen = (r == 0) ? len1 : len2;
                for (c = 0; c < flen; c = c + 1) begin
                    for (bit_no = 0; bit_no < 16; bit_no = bit_no + 1) begin
                        trial(set, TRANSIENT, rk, pulse, r, c, bit_no, 0);
                        if (c < flen - 1)
                            trial(set, DOUBLE, rk, pulse, r, c, bit_no, 0);
                    end
                    for (bit_no = 0; bit_no < 18; bit_no = bit_no + 1)
                        trial(set, SUMFLIP, rk, pulse, r, c, bit_no, 0);
                    for (target = 0; target < 2 * N; target = target + 1)
                        for (bit_no = 0; bit_no < 8; bit_no = bit_no + 1)
                            trial(set, OPERAND, rk, pulse, r, c, bit_no, target);
                end
            end
            for (bit_no = 0; bit_no < 16; bit_no = bit_no + 1)
                for (target = 0; target < 2; target = target + 1)
                    trial(set, STUCK, rk, pulse, 0, 0, bit_no, target);
        end
    endtask

    // ---- the whole campaign for this build ---------------------------------
    task run_campaign(input integer csv);
        integer i, s, rk, seed;
        begin
            fd = csv;
            for (i = 0; i < 125; i = i + 1) count[i] = 0;
            for (i = 0; i < 250; i = i + 1) pulse_count[i] = 0;
            for (i = 0; i < 5; i = i + 1) begin
                lat_sum[i] = 0; lat_n[i] = 0; lat_max[i] = 0;
            end
            seed = SEED;                        // same operands in every build
            for (i = 0; i < SETS * N; i = i + 1) begin
                a_set[i] = $random(seed);
                b_set[i] = $random(seed);
            end

            for (s = 0; s < SETS; s = s + 1) begin
                // held or never, then a one-cycle pulse (there is no "never" pulse)
                for (rk = 0; rk <= NO_RISK; rk = rk + 1) faults_at(s, rk, 1'b0);
                for (rk = 0; rk <  NO_RISK; rk = rk + 1) faults_at(s, rk, 1'b1);
            end
            check_counts;
            check_pulse_counts;
        end
    endtask

    // Counts that follow from the rules. If the design or the classification
    // were wrong, these would not match.
    task check_counts;
        integer rk, k, silent, wrong, right, disc, base;
        begin
            for (rk = 0; rk <= NO_RISK; rk = rk + 1) begin
                // Single transient, per operand set and bit: how many of the
                // multiply cycles of both runs end in each outcome.
                silent = 0; wrong = 0; right = 0; disc = 0;
                case (MODE)
                    0: silent = 2 * N;
                    1: begin wrong = 2 * N; right = 2 * N; end
                    2: if (rk == NO_RISK) silent = 2 * N;
                       else begin silent = rk; wrong = 2 * N - rk; right = 2 * N - rk; end
                    3: if (rk == 0)            begin wrong = 2 * N; right = 2 * N; end
                       else if (rk == NO_RISK) silent = 2 * N;
                       else                    begin silent = N; wrong = N; right = N; end
                    default:
                       if (rk == NO_RISK) silent = 2 * N;
                       else begin
                           wrong = 2 * N; right = 2 * N;
                           if (rk > 0) disc = rk + 1;
                       end
                endcase
                base = TRANSIENT * 25 + rk * 5;
                expect_true(count[base + SILENT]    == SETS * 16 * silent, "transient: silent");
                expect_true(count[base + DET_WRONG] == SETS * 16 * wrong,  "transient: detected wrong");
                expect_true(count[base + DET_RIGHT] == SETS * 16 * right,  "transient: detected right");
                expect_true(count[base + DISCARDED] == SETS * 16 * disc,   "transient: discarded");
                expect_true(count[base + MASKED]    == 0,                  "transient: masked");

                // No comparison can see a stuck-at fault or a damaged sum.
                for (k = STUCK; k <= SUMFLIP; k = k + 1) begin
                    base = k * 25 + rk * 5;
                    expect_true(count[base + DET_WRONG] + count[base + DET_RIGHT] == 0,
                                "stuck-at or sum flip detected");
                end
                // Only rule C can discard a fault.
                for (k = 0; k < 5; k = k + 1)
                    if (MODE != 4)
                        expect_true(count[k * 25 + rk * 5 + DISCARDED] == 0, "discarded");
            end
        end
    endtask

    // The same kind of check for the pulse trials, separately for the faults of
    // run 1 (run = 0) and of run 2 (run = 1). The pulse is in run 1 only.
    task check_pulse_counts;
        integer run, rk, k, silent, wrong, right, disc, base;
        begin
            for (run = 0; run < 2; run = run + 1)
                for (rk = 0; rk < NO_RISK; rk = rk + 1) begin
                    // Single transient, per operand set and bit.
                    silent = 0; wrong = 0; right = 0; disc = 0;
                    case (MODE)
                        0: silent = N;
                        1: begin wrong = N; right = N; end
                        2: if (run == 1) silent = N;
                           else begin silent = rk; wrong = N - rk; right = N - rk; end
                        // rule B checks run 1 (risk at product 0) or else run 2
                        3: if ((run == 0) ? (rk == 0) : (rk > 0)) begin wrong = N; right = N; end
                           else silent = N;
                        default:
                           if (run == 1) silent = N;
                           else begin
                               wrong = N; right = N;
                               if (rk > 0) disc = rk + 1;
                           end
                    endcase
                    base = run * 125 + TRANSIENT * 25 + rk * 5;
                    expect_true(pulse_count[base + SILENT]    == SETS * 16 * silent, "pulse: silent");
                    expect_true(pulse_count[base + DET_WRONG] == SETS * 16 * wrong,  "pulse: detected wrong");
                    expect_true(pulse_count[base + DET_RIGHT] == SETS * 16 * right,  "pulse: detected right");
                    expect_true(pulse_count[base + DISCARDED] == SETS * 16 * disc,   "pulse: discarded");
                    expect_true(pulse_count[base + MASKED]    == 0,                  "pulse: masked");

                    for (k = STUCK; k <= SUMFLIP; k = k + 1) begin
                        base = run * 125 + k * 25 + rk * 5;
                        expect_true(pulse_count[base + DET_WRONG] + pulse_count[base + DET_RIGHT] == 0,
                                    "pulse: stuck-at or sum flip detected");
                    end
                    for (k = 0; k < 5; k = k + 1)
                        if (MODE != 4)
                            expect_true(pulse_count[run * 125 + k * 25 + rk * 5 + DISCARDED] == 0,
                                        "pulse: discarded outside rule C");
                end
        end
    endtask

    // ---- table rows --------------------------------------------------------
    task write_cell(input integer out, input integer n, input integer total);
        begin
            $fwrite(out, " %0d (%0.1f%%) |", n, 100.0 * n / total);
        end
    endtask

    // All risk points together, one line for this build.
    task write_outcomes(input integer out, input integer kind);
        integer o, rk, total;
        integer n [0:4];
        begin
            total = 0;
            for (o = 0; o < 5; o = o + 1) begin
                n[o] = 0;
                for (rk = 0; rk <= NO_RISK; rk = rk + 1)
                    n[o] = n[o] + count[kind * 25 + rk * 5 + o];
                total = total + n[o];
            end
            $fwrite(out, "| %0s | %0d |", build_name(MODE), total);
            for (o = 0; o < 5; o = o + 1) write_cell(out, n[o], total);
            $fwrite(out, "\n");
        end
    endtask

    // Silent share of one fault kind, one column per risk point.
    task write_silent_by_risk(input integer out, input integer kind);
        integer o, rk, total;
        begin
            $fwrite(out, "| %0s |", build_name(MODE));
            for (rk = 0; rk <= NO_RISK; rk = rk + 1) begin
                total = 0;
                for (o = 0; o < 5; o = o + 1) total = total + count[kind * 25 + rk * 5 + o];
                $fwrite(out, " %0d/%0d (%0.1f%%) |", count[kind * 25 + rk * 5 + SILENT],
                        total, 100.0 * count[kind * 25 + rk * 5 + SILENT] / total);
            end
            $fwrite(out, "\n");
        end
    endtask

    // Pulse trials, single transient: silent share of the faults in one run
    // (run = 0 or 1), one column per product at which the pulse comes.
    task write_pulse_silent(input integer out, input integer run);
        integer o, rk, base, total;
        begin
            $fwrite(out, "| %0s | %0d |", build_name(MODE), run + 1);
            for (rk = 0; rk < NO_RISK; rk = rk + 1) begin
                base  = run * 125 + TRANSIENT * 25 + rk * 5;
                total = 0;
                for (o = 0; o < 5; o = o + 1) total = total + pulse_count[base + o];
                $fwrite(out, " %0d/%0d (%0.1f%%) |", pulse_count[base + SILENT],
                        total, 100.0 * pulse_count[base + SILENT] / total);
            end
            $fwrite(out, "\n");
        end
    endtask

    task write_latency(input integer out);
        integer k;
        begin
            for (k = 0; k < 5; k = k + 1)
                if (lat_n[k] > 0)
                    $fwrite(out, "| %0s | %0s | %0d | %0.2f | %0d |\n", build_name(MODE),
                            kind_name(k), lat_n[k], 1.0 * lat_sum[k] / lat_n[k], lat_max[k]);
        end
    endtask

    // Measured multiply cycles of two fault-free runs: "run1+run2".
    // A star marks a run that ended with checked = 1.
    task write_cycles(input integer out, input pulse);
        integer rk;
        begin
            $fwrite(out, "| %0s |", build_name(MODE));
            for (rk = 0; rk <= NO_RISK; rk = rk + 1) begin
                trial(0, CLEAN, rk, pulse, 0, 0, 0, 0);
                $fwrite(out, " %0d%0s + %0d%0s = %0d |", len[0], chk[0] ? "*" : "",
                        len[1], chk[1] ? "*" : "", len[0] + len[1]);
            end
            $fwrite(out, "\n");
        end
    endtask
endmodule

module tb_mac_campaign;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    mac_campaign #(.MODE(0)) never_  (.clk(clk));
    mac_campaign #(.MODE(1)) always_ (.clk(clk));
    mac_campaign #(.MODE(2)) rule_a  (.clk(clk));
    mac_campaign #(.MODE(3)) rule_b  (.clk(clk));
    mac_campaign #(.MODE(4)) rule_c  (.clk(clk));

    integer csv, out, kind, pulse, errors, rows;

    task header(input [8*16-1:0] first_column);
        begin
            $fwrite(out, "| %0s | risk at product 0 | product 1 | product 2 | product 3 | never |\n",
                    first_column);
            $fwrite(out, "|---|---|---|---|---|---|\n");
        end
    endtask

    initial begin
        csv = $fopen("build/fault_campaign.csv", "w");
        out = $fopen("build/fault_tables.md", "w");
        if (csv == 0 || out == 0) begin
            $display("cannot write into build/");
            $display("TB_RESULT mac_campaign FAIL");
            $finish_and_return(1);
        end
        $fwrite(csv, "build,operand_set,fault,risk_at_product,risk_shape,run,cycle,bit,target,outcome,latency\n");

        never_.run_campaign(csv);
        always_.run_campaign(csv);
        rule_a.run_campaign(csv);
        rule_b.run_campaign(csv);
        rule_c.run_campaign(csv);

        rows   = never_.rows + always_.rows + rule_a.rows + rule_b.rows + rule_c.rows;

        $fwrite(out, "N = %0d, operand sets = %0d, random seed = %0d, trials = %0d.\n\n",
                never_.N, never_.SETS, never_.SEED, rows);

        $fwrite(out, "## Multiply cycles of two back-to-back runs (no fault)\n\n");
        $fwrite(out, "\"run 1 + run 2 = total\". A star means that run ended with checked = 1.\n\n");
        for (pulse = 0; pulse < 2; pulse = pulse + 1) begin
            if (pulse == 0) $fwrite(out, "Risk rises in run 1 and stays high through run 2:\n\n");
            else            $fwrite(out, "\nRisk is high for one cycle of run 1 only:\n\n");
            header("build");
            never_.write_cycles(out, pulse);
            always_.write_cycles(out, pulse);
            rule_a.write_cycles(out, pulse);
            rule_b.write_cycles(out, pulse);
            rule_c.write_cycles(out, pulse);
        end

        $fwrite(out, "\n## Outcomes per fault kind (all five risk points together)\n");
        for (kind = 0; kind < 5; kind = kind + 1) begin
            $fwrite(out, "\n### %0s\n\n", never_.kind_name(kind));
            $fwrite(out, "| build | trials | detected, result wrong | detected, result right | silent | masked | discarded |\n");
            $fwrite(out, "|---|---|---|---|---|---|---|\n");
            never_.write_outcomes(out, kind);
            always_.write_outcomes(out, kind);
            rule_a.write_outcomes(out, kind);
            rule_b.write_outcomes(out, kind);
            rule_c.write_outcomes(out, kind);
        end

        $fwrite(out, "\n## Silent share of a single transient, by the moment risk rises\n\n");
        header("build");
        never_.write_silent_by_risk(out, 0);
        always_.write_silent_by_risk(out, 0);
        rule_a.write_silent_by_risk(out, 0);
        rule_b.write_silent_by_risk(out, 0);
        rule_c.write_silent_by_risk(out, 0);

        $fwrite(out, "\n## Detection latency\n\n");
        $fwrite(out, "Multiply cycles from the first damaged cycle until err is high (detected trials only).\n\n");
        $fwrite(out, "| build | fault | detections | mean | max |\n|---|---|---|---|---|\n");
        never_.write_latency(out);
        always_.write_latency(out);
        rule_a.write_latency(out);
        rule_b.write_latency(out);
        rule_c.write_latency(out);

        $fwrite(out, "\n## Single transient with a one-cycle risk pulse, by the run that has the fault\n\n");
        $fwrite(out, "The pulse is in run 1 only, so run 2 has no risk. Cells are silent / trials.\n");
        $fwrite(out, "The fault tables above count only risk that stays high or never rises; the number\n");
        $fwrite(out, "of trials at the top also includes these pulse trials.\n\n");
        $fwrite(out, "| build | run with the fault | risk at product 0 | product 1 | product 2 | product 3 |\n");
        $fwrite(out, "|---|---|---|---|---|---|\n");
        never_.write_pulse_silent(out, 0);
        never_.write_pulse_silent(out, 1);
        always_.write_pulse_silent(out, 0);
        always_.write_pulse_silent(out, 1);
        rule_a.write_pulse_silent(out, 0);
        rule_a.write_pulse_silent(out, 1);
        rule_b.write_pulse_silent(out, 0);
        rule_b.write_pulse_silent(out, 1);
        rule_c.write_pulse_silent(out, 0);
        rule_c.write_pulse_silent(out, 1);
        $fclose(csv);
        $fclose(out);

        errors = never_.errors + always_.errors + rule_a.errors + rule_b.errors + rule_c.errors;
        $display("CSV_ROWS %0d", rows);
        $display("errors: %0d", errors);
        if (errors == 0) begin
            $display("TB_RESULT mac_campaign PASS");
            $finish_and_return(0);
        end else begin
            $display("TB_RESULT mac_campaign FAIL");
            $finish_and_return(1);
        end
    end

    initial begin
        #1000000000;
        $display("watchdog: simulation took too long");
        $display("TB_RESULT mac_campaign FAIL");
        $finish_and_return(1);
    end
endmodule
