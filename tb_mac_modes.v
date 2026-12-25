// SPDX-License-Identifier: MIT
// tb_mac_modes.v - when does each build switch protection on?
// Runs MODE 0 to 4 with N = 1, 5 and 8 and changes "risk" at chosen moments.
// Checks result, err, checked and the number of multiply cycles of every run.
// Prints exactly one TB_RESULT line.
// Written by an AI assistant (Claude). See README.md.
`timescale 1ns/1ps

module mac_mode_check #(
    parameter MODE = 0,
    parameter N    = 8
) (
    input wire clk
);
    localparam HELD = 1000;   // "risk stays high" (longer than any run)

    reg rst   = 1'b1;
    reg start = 1'b0;
    reg risk  = 1'b0;

    reg signed [7:0] a_mem [0:N-1];
    reg signed [7:0] b_mem [0:N-1];

    wire [((N > 1) ? $clog2(N) : 1)-1:0] idx;
    wire signed [7:0]                    a = a_mem[idx];
    wire signed [7:0]                    b = b_mem[idx];
    wire                                 busy, done, err, checked;
    wire signed [16+$clog2(N)-1:0]       result;

    mac_tr #(.MODE(MODE), .N(N)) dut (
        .clk(clk), .rst(rst), .start(start), .risk(risk), .a(a), .b(b),
        .idx(idx), .busy(busy), .done(done), .result(result),
        .err(err), .checked(checked)
    );

    integer errors = 0;
    integer seed   = 4321;

    // Extra places where risk can be high, set by a test before a run.
    reg risk_at_start = 1'b0;   // during the cycle in which start is accepted
    reg risk_at_done  = 1'b0;   // during DONE
    reg odd_only      = 1'b0;   // only in odd multiply cycles (MUL2 of a protected run)
    reg poke_start    = 1'b0;   // keep start high while busy

    task expect_true(input ok, input [8*40-1:0] what);
        begin
            if (ok !== 1'b1) begin
                errors = errors + 1;
                if (errors <= 10)
                    $display("  FAIL MODE=%0d N=%0d: %0s (time %0t)", MODE, N, what, $time);
            end
        end
    endtask

    // One run with new random operands. risk is high in the multiply cycles
    // from "from" up to, but not including, "to" (cycle 0 is the first one).
    // Before risk rises, multiply cycle k is the MUL1 of product k.
    task run(input integer from, input integer to,
             input integer exp_cycles, input exp_checked);
        integer i, cycles, expected;
        begin
            expected = 0;
            for (i = 0; i < N; i = i + 1) begin
                a_mem[i] = $random(seed);
                b_mem[i] = $random(seed);
                expected = expected + a_mem[i] * b_mem[i];
            end
            start = 1'b1;
            risk  = risk_at_start;
            @(negedge clk);
            start  = 1'b0;
            cycles = 0;
            while (done !== 1'b1) begin
                start  = poke_start;
                risk   = odd_only ? cycles[0] : (cycles >= from && cycles < to);
                cycles = cycles + 1;
                @(negedge clk);
            end
            start = poke_start;
            risk  = risk_at_done;
            expect_true(cycles == exp_cycles,    "number of multiply cycles");
            expect_true(result === expected,     "result");
            expect_true(err === 1'b0,            "err without a fault");
            expect_true(checked === exp_checked, "checked");
            @(negedge clk);
            start = 1'b0;
            risk  = 1'b0;
            expect_true(busy === 1'b0 && done === 1'b0, "idle after done");
        end
    endtask

    // A run of a build that sees no risk and remembers none.
    task quiet_run;
        begin
            run(0, 0, (MODE == 1) ? 2 * N : N, (MODE == 1));
        end
    endtask

    task reset_dut;
        begin
            rst = 1'b1;
            @(negedge clk);
            rst = 1'b0;
        end
    endtask

    // Risk rises in the first run at product k (k = N means: never) and is high
    // for "width" cycles. The expected values are those of the table in README.md.
    task rise_at(input integer k, input integer width);
        integer cyc;
        reg     chk;
        begin
            case (MODE)
                0:       begin cyc = N;                              chk = 1'b0;     end
                1:       begin cyc = 2 * N;                          chk = 1'b1;     end
                2:       begin cyc = k + 2 * (N - k);                chk = (k == 0); end
                3:       begin cyc = (k == 0) ? 2 * N : N;           chk = (k == 0); end
                default: begin cyc = (k == 0) ? 2 * N
                                   : (k == N) ? N : k + 1 + 2 * N;   chk = (k < N);  end
            endcase
            run(k, (k == N) ? k : k + width, cyc, chk);
        end
    endtask

    task run_tests(output integer error_count);
        integer k, w, width, offset;
        begin
            @(negedge clk);
            reset_dut;

            for (k = 0; k <= N; k = k + 1) begin
                // One-cycle pulse, two cycles, and held until the run ends.
                // Then two runs with risk low: does the build remember?
                for (w = 0; w < 3; w = w + 1) begin
                    width = (w == 0) ? 1 : (w == 1) ? 2 : HELD;
                    reset_dut;
                    rise_at(k, width);
                    if (MODE == 3 && k > 0 && k < N) run(0, 0, 2 * N, 1'b1);   // rule B
                    else                             quiet_run;
                    quiet_run;                       // back to back, memory used up
                end

                // Risk stays high through a second run.
                reset_dut;
                rise_at(k, HELD);
                if (MODE == 0 || k == N) quiet_run;
                else                     run(0, HELD, 2 * N, 1'b1);
                quiet_run;
            end

            // risk only with start, or only in DONE, is not seen.
            reset_dut;
            risk_at_start = 1'b1; quiet_run; risk_at_start = 1'b0; quiet_run;
            risk_at_done  = 1'b1; quiet_run; risk_at_done  = 1'b0; quiet_run;

            // Rule B: risk during MUL2 of the protected run does not ask for
            // another protected run.
            if (MODE == 3 && N > 1) begin
                reset_dut;
                rise_at(1, 1);
                odd_only = 1'b1; run(0, 0, 2 * N, 1'b1); odd_only = 1'b0;
                quiet_run;
            end

            // Reset clears what rule B remembered.
            if (N > 1) begin
                reset_dut;
                rise_at(1, 1);
                reset_dut;
                quiet_run;
            end

            // Reset in the middle of a run with risk high, at every point
            // (3N+2 cycles is longer than any run here, so DONE is included).
            for (offset = 0; offset <= 3 * N + 2; offset = offset + 1) begin
                reset_dut;
                start = 1'b1;
                @(negedge clk);
                start = 1'b0;
                for (k = 0; k < offset; k = k + 1) begin
                    risk = (k >= 1);
                    @(negedge clk);
                end
                reset_dut;
                risk = 1'b0;
                expect_true(busy === 1'b0 && done === 1'b0, "idle after reset");
                expect_true(result === 0 && err === 1'b0 && checked === 1'b0,
                            "outputs cleared by reset");
                quiet_run;
            end

            // start while busy is ignored, also around a restart.
            if (N > 1) begin
                reset_dut;
                poke_start = 1'b1;
                rise_at(1, HELD);
                poke_start = 1'b0;
                repeat (2) @(negedge clk);
                expect_true(busy === 1'b0, "no extra run");
            end

            error_count = errors;
        end
    endtask
endmodule

module tb_mac_modes;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    mac_mode_check #(.MODE(0), .N(8)) m0n8 (.clk(clk));
    mac_mode_check #(.MODE(1), .N(8)) m1n8 (.clk(clk));
    mac_mode_check #(.MODE(2), .N(8)) m2n8 (.clk(clk));
    mac_mode_check #(.MODE(3), .N(8)) m3n8 (.clk(clk));
    mac_mode_check #(.MODE(4), .N(8)) m4n8 (.clk(clk));
    mac_mode_check #(.MODE(0), .N(5)) m0n5 (.clk(clk));
    mac_mode_check #(.MODE(1), .N(5)) m1n5 (.clk(clk));
    mac_mode_check #(.MODE(2), .N(5)) m2n5 (.clk(clk));
    mac_mode_check #(.MODE(3), .N(5)) m3n5 (.clk(clk));
    mac_mode_check #(.MODE(4), .N(5)) m4n5 (.clk(clk));
    mac_mode_check #(.MODE(0), .N(1)) m0n1 (.clk(clk));
    mac_mode_check #(.MODE(1), .N(1)) m1n1 (.clk(clk));
    mac_mode_check #(.MODE(2), .N(1)) m2n1 (.clk(clk));
    mac_mode_check #(.MODE(3), .N(1)) m3n1 (.clk(clk));
    mac_mode_check #(.MODE(4), .N(1)) m4n1 (.clk(clk));

    integer e, total;

    initial begin
        total = 0;
        m0n8.run_tests(e); total = total + e;
        m1n8.run_tests(e); total = total + e;
        m2n8.run_tests(e); total = total + e;
        m3n8.run_tests(e); total = total + e;
        m4n8.run_tests(e); total = total + e;
        m0n5.run_tests(e); total = total + e;
        m1n5.run_tests(e); total = total + e;
        m2n5.run_tests(e); total = total + e;
        m3n5.run_tests(e); total = total + e;
        m4n5.run_tests(e); total = total + e;
        m0n1.run_tests(e); total = total + e;
        m1n1.run_tests(e); total = total + e;
        m2n1.run_tests(e); total = total + e;
        m3n1.run_tests(e); total = total + e;
        m4n1.run_tests(e); total = total + e;
        $display("errors: %0d", total);
        if (total == 0) begin
            $display("TB_RESULT mac_modes PASS");
            $finish_and_return(0);
        end else begin
            $display("TB_RESULT mac_modes FAIL");
            $finish_and_return(1);
        end
    end

    initial begin
        #1000000;
        $display("watchdog: simulation took too long");
        $display("TB_RESULT mac_modes FAIL");
        $finish_and_return(1);
    end
endmodule
