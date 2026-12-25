// SPDX-License-Identifier: MIT
// tb_mac_basic.v - self-checking testbench for mac_tr, MODE 0 and 1, N = 8 and 1
// (plus MODE 1 with N = 5, a size that is not a power of two).
// Must be compiled with -DFAULT_INJ. Prints exactly one TB_RESULT line.
// Written by an AI assistant (Claude). See README.md.
`timescale 1ns/1ps

// One copy of the design together with everything that tests it.
module mac_check #(
    parameter MODE = 0,
    parameter N    = 8
) (
    input wire clk
);
    `include "mac_harness.vh"

    task run_tests(output integer error_count);
        integer i, offset, good, p;
        begin
            @(negedge clk);
            rst = 1'b1;
            repeat (2) @(negedge clk);
            rst = 1'b0;

            // Signed extremes and zeros.
            fill(-8'sd128, -8'sd128); clean_run;
            fill(-8'sd128,  8'sd127); clean_run;
            fill( 8'sd127,  8'sd127); clean_run;
            fill( 8'sd0,    8'sd0);   clean_run;
            fill( 8'sd0,   -8'sd128); clean_run;

            // Seeded random operands, back to back.
            for (i = 0; i < 200; i = i + 1) begin
                fill_random;
                clean_run;
            end
            stay_idle(3);

            // start while busy is ignored.
            fill_random;
            run(reference_sum(0), 1'b0, 1'b1, -1, 16'd0);
            stay_idle(2 * CYCLES + 3);

            // Reset in every multiply cycle (MUL1 and MUL2) and in DONE.
            for (offset = 0; offset <= CYCLES; offset = offset + 1) begin
                fill(8'sd100, 8'sd100);          // non-zero sum to be cleared
                start = 1'b1;
                @(negedge clk);
                start = 1'b0;
                repeat (offset) @(negedge clk);
                rst = 1'b1;
                @(negedge clk);
                rst = 1'b0;
                expect_true(busy === 1'b0 && done === 1'b0, "idle after reset");
                expect_true(result === 0,                   "result cleared by reset");
                expect_true(err === 1'b0,                   "err cleared by reset");
                expect_true(checked === 1'b0,               "checked cleared by reset");
                stay_idle(CYCLES + 2);
                fill_random;
                clean_run;
            end

            // Transient fault: bit 4 flips for one cycle, in the first
            // multiplication of pair K. MODE 1 reports it, MODE 0 is silent.
            // The result is wrong in both (MODE 1 keeps the first product).
            fill(8'sd3, 8'sd5);                  // every product is 15
            good = reference_sum(0);
            p    = 15;
            run(good - p + (p ^ 16), (MODE == 1), 1'b0, K_CYC, 16'h0010);
            stay_idle(3);
            expect_true(err === (MODE == 1), "err sticky until next start");
            clean_run;                           // the next start clears err

            // Same fault in the second multiplication: detected, result still right.
            if (MODE == 1) begin
                run(good, 1'b1, 1'b0, K_CYC + 1, 16'h0010);
                rst = 1'b1;                      // err is set here: reset must clear it
                @(negedge clk);
                rst = 1'b0;
                expect_true(err === 1'b0, "reset clears a set err");
                clean_run;
            end

            // Stuck-at faults: the fault is in both multiplications, so the two
            // wrong products agree. Missed by MODE 1: result wrong, err low.
            dut.fi_sa1 = 16'h0100;               // bit 8 stuck at 1: 15 becomes 271
            run(N * 271, 1'b0, 1'b0, -1, 16'd0);
            expect_true(result !== good, "stuck-at-1 changes the result");
            dut.fi_sa1 = 16'd0;

            dut.fi_sa0 = 16'h0001;               // bit 0 stuck at 0: 15 becomes 14
            run(N * 14, 1'b0, 1'b0, -1, 16'd0);
            expect_true(result !== good, "stuck-at-0 changes the result");
            dut.fi_sa0 = 16'd0;

            clean_run;
            error_count = errors;
        end
    endtask
endmodule

module tb_mac_basic;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    mac_check #(.MODE(0), .N(8)) never8  (.clk(clk));
    mac_check #(.MODE(1), .N(8)) always8 (.clk(clk));
    mac_check #(.MODE(0), .N(1)) never1  (.clk(clk));
    mac_check #(.MODE(1), .N(1)) always1 (.clk(clk));

    mac_check #(.MODE(1), .N(5)) always5 (.clk(clk));

    integer e0, e1, e2, e3, e4;

    initial begin
        never8.run_tests(e0);
        always8.run_tests(e1);
        never1.run_tests(e2);
        always1.run_tests(e3);
        always5.run_tests(e4);
        $display("errors: never N=8: %0d, always N=8: %0d, never N=1: %0d, always N=1: %0d, always N=5: %0d",
                 e0, e1, e2, e3, e4);
        if (e0 + e1 + e2 + e3 + e4 == 0) begin
            $display("TB_RESULT mac_basic PASS");
            $finish_and_return(0);
        end else begin
            $display("TB_RESULT mac_basic FAIL");
            $finish_and_return(1);
        end
    end

    // Watchdog: a design that never raises done must not hang the simulation.
    initial begin
        #200000;
        $display("watchdog: simulation took too long");
        $display("TB_RESULT mac_basic FAIL");
        $finish_and_return(1);
    end
endmodule
