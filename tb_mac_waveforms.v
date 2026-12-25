// SPDX-License-Identifier: MIT
// tb_mac_waveforms.v - short, readable runs for the waveform pictures (N = 4).
// Writes build/waveforms.vcd, which tools/waveforms.py turns into SVG figures.
//   rule_a, rule_b, rule_c : two runs; risk rises at product 2 of run 1
//   transient              : always protected, one bit of one product flipped
// Must be compiled with -DFAULT_INJ. Prints exactly one TB_RESULT line.
// Written with an AI assistant. See README.md.
`timescale 1ns/1ps

module mac_wave_unit #(
    parameter MODE = 2
) (
    input wire clk
);
    reg rst   = 1'b1;
    reg start = 1'b0;
    reg risk  = 1'b0;

    reg signed [7:0] a_mem [0:3];
    reg signed [7:0] b_mem [0:3];

    wire [1:0]         idx;
    wire signed [7:0]  a = a_mem[idx];
    wire signed [7:0]  b = b_mem[idx];
    wire               busy, done, err, checked;
    wire signed [17:0] result;

    mac_tr #(.MODE(MODE), .N(4)) dut (
        .clk(clk), .rst(rst), .start(start), .risk(risk), .a(a), .b(b),
        .idx(idx), .busy(busy), .done(done), .result(result),
        .err(err), .checked(checked)
    );

    integer errors = 0;
    integer i;

    // Easy numbers: the products are 6, 8, 10, 12 and the sum is 36.
    initial begin
        for (i = 0; i < 4; i = i + 1) begin
            a_mem[i] = i + 3;
            b_mem[i] = 2;
        end
        repeat (2) @(negedge clk);
        rst = 1'b0;
    end

    // One run. risk goes high in multiply cycle risk_from and stays high
    // (-1 = never). In multiply cycle flip_cycle, product bit 4 is flipped.
    task run(input integer risk_from, input integer flip_cycle,
             input integer exp_cycles, input integer exp_result,
             input exp_err, input exp_checked);
        integer cycles;
        begin
            start = 1'b1;
            @(negedge clk);
            start  = 1'b0;
            cycles = 0;
            while (done !== 1'b1 && cycles < 40) begin
                if (risk_from >= 0 && cycles >= risk_from) risk = 1'b1;
                dut.fi_flip = (cycles == flip_cycle) ? 16'h0010 : 16'h0000;
                cycles      = cycles + 1;
                @(negedge clk);
            end
            dut.fi_flip = 16'h0000;
            if (done !== 1'b1 || cycles != exp_cycles || result !== exp_result ||
                err !== exp_err || checked !== exp_checked) begin
                errors = errors + 1;
                $display("  FAIL MODE=%0d: cycles %0d, result %0d, err %b, checked %b",
                         MODE, cycles, result, err, checked);
            end
            @(negedge clk);
        end
    endtask
endmodule

module tb_mac_waveforms;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    mac_wave_unit #(.MODE(2)) rule_a    (.clk(clk));
    mac_wave_unit #(.MODE(3)) rule_b    (.clk(clk));
    mac_wave_unit #(.MODE(4)) rule_c    (.clk(clk));
    mac_wave_unit #(.MODE(1)) transient (.clk(clk));

    integer errors;

    initial begin
        $dumpfile("build/waveforms.vcd");
        $dumpvars(0, tb_mac_waveforms);
        repeat (3) @(negedge clk);

        // Run 1: risk rises at product 2. The three rules start together.
        fork
            rule_a.run(2, -1,  6, 36, 1'b0, 1'b0);
            rule_b.run(2, -1,  4, 36, 1'b0, 1'b0);
            rule_c.run(2, -1, 11, 36, 1'b0, 1'b1);
        join
        // Run 2: risk is still high.
        fork
            rule_a.run(0, -1, 8, 36, 1'b0, 1'b1);
            rule_b.run(0, -1, 8, 36, 1'b0, 1'b1);
            rule_c.run(0, -1, 8, 36, 1'b0, 1'b1);
        join

        // Cycle 2 is the first multiplication of product 1: 8 becomes 24.
        repeat (2) @(negedge clk);
        transient.run(-1, 2, 8, 52, 1'b1, 1'b1);
        repeat (2) @(negedge clk);

        errors = rule_a.errors + rule_b.errors + rule_c.errors + transient.errors;
        if (errors == 0) begin
            $display("TB_RESULT mac_waveforms PASS");
            $finish_and_return(0);
        end else begin
            $display("TB_RESULT mac_waveforms FAIL");
            $finish_and_return(1);
        end
    end

    initial begin
        #10000;
        $display("TB_RESULT mac_waveforms FAIL");
        $finish_and_return(1);
    end
endmodule
