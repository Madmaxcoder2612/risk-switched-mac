// SPDX-License-Identifier: MIT
// tb_mac_faults.v - more fault cases for mac_tr, MODE 0 and 1, N = 8 and 1
// (plus MODE 1 with N = 5). Chosen cases, not an exhaustive campaign.
// Must be compiled with -DFAULT_INJ. Prints exactly one TB_RESULT line.
// Written by an AI assistant (Claude). See README.md.
`timescale 1ns/1ps

// One copy of the design together with everything that tests it.
module mac_fault_check #(
    parameter MODE = 0,
    parameter N    = 8
) (
    input wire clk
);
    `include "mac_harness.vh"

    // More fault cases. All operands are 3 and 5, so every product is 15, and
    // flipping bit 4 turns a 15 into 31 (16 too much).
    task fault_tests;
        integer c, bit_no, good;
        begin
            fill(8'sd3, 8'sd5);
            good = reference_sum(0);

            // The transient in every multiply cycle. Only a damaged first
            // multiplication (MODE 0: every cycle) reaches the result.
            for (c = 0; c < CYCLES; c = c + 1)
                run((MODE == 1 && c % 2 == 1) ? good : good + 16,
                    (MODE == 1), 1'b0, c, 16'h0010);

            // The sum register is not protected: silent in both modes.
            fork
                run(good + 1024, 1'b0, 1'b0, -1, 16'd0);
                begin
                    repeat (K_CYC + 1) @(negedge clk);
                    dut.result = dut.result ^ 1024;
                end
            join

            // An operand that is wrong in both multiplications: silent.
            a_mem[K] = 8'sd19;                   // was 3
            run(good + 16 * 5, 1'b0, 1'b0, -1, 16'd0);
            a_mem[K] = 8'sd3;

            if (MODE == 1) begin
                // Every one of the 16 product bits is compared (second
                // multiplication of pair 0, so the result stays right).
                for (bit_no = 0; bit_no < 16; bit_no = bit_no + 1)
                    run(good, 1'b1, 1'b0, 1, 16'd1 << bit_no);

                // The same transient in both multiplications: silent.
                flip_len = 2;
                run(good + 16, 1'b0, 1'b0, K_CYC, 16'h0010);
                flip_len = 1;

                // Stored first product damaged before the comparison:
                // detected, but the damaged value is what gets added.
                fork
                    run(good + 16, 1'b1, 1'b0, -1, 16'd0);
                    begin
                        repeat (K_CYC + 2) @(negedge clk);   // in MUL2 of pair K
                        dut.first = dut.first ^ 16'h0010;
                    end
                join

                // Operand changes between the two multiplications: detected.
                fork
                    run(good, 1'b1, 1'b0, -1, 16'd0);
                    begin
                        repeat (K_CYC + 2) @(negedge clk);
                        a_mem[K] = 8'sd19;
                    end
                join
                a_mem[K] = 8'sd3;
            end
        end
    endtask

    task run_tests(output integer error_count);
        begin
            @(negedge clk);
            rst = 1'b1;
            repeat (2) @(negedge clk);
            rst = 1'b0;

            fault_tests;
            clean_run;                           // still works after all the faults
            error_count = errors;
        end
    endtask
endmodule

module tb_mac_faults;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    mac_fault_check #(.MODE(0), .N(8)) never8  (.clk(clk));
    mac_fault_check #(.MODE(1), .N(8)) always8 (.clk(clk));
    mac_fault_check #(.MODE(0), .N(1)) never1  (.clk(clk));
    mac_fault_check #(.MODE(1), .N(1)) always1 (.clk(clk));

    mac_fault_check #(.MODE(1), .N(5)) always5 (.clk(clk));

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
            $display("TB_RESULT mac_faults PASS");
            $finish_and_return(0);
        end else begin
            $display("TB_RESULT mac_faults FAIL");
            $finish_and_return(1);
        end
    end

    // Watchdog: a design that never raises done must not hang the simulation.
    initial begin
        #200000;
        $display("watchdog: simulation took too long");
        $display("TB_RESULT mac_faults FAIL");
        $finish_and_return(1);
    end
endmodule
