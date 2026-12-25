// SPDX-License-Identifier: MIT
// mac_harness.vh - the part both testbenches share: the signals, one copy of the
// design, the operand memory and the helper tasks. It is pasted by `include into
// a module that has the parameters MODE and N and the input clk.
// Written by an AI assistant (Claude). See README.md.

    localparam CYCLES = (MODE == 1) ? 2 * N : N;    // expected multiply cycles
    localparam K      = (N > 3) ? 3 : 0;            // pair hit by the transient fault
    localparam K_CYC  = (MODE == 1) ? 2 * K : K;    // cycle of its first multiplication

    // Inputs of the design (driven on the falling edge, sampled on the rising edge).
    reg rst   = 1'b1;
    reg start = 1'b0;
    reg risk  = 1'b0;

    // The source holds all N operand pairs and shows the one that idx asks for.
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

    integer errors    = 0;
    integer seed      = 12345;    // fixed seeds: the same "random" values every time
    integer risk_seed = 777;

    // Count and report a failed check.
    task expect_true(input ok, input [8*40-1:0] what);
        begin
            if (ok !== 1'b1) begin
                errors = errors + 1;
                if (errors <= 10)
                    $display("  FAIL MODE=%0d N=%0d: %0s (time %0t)", MODE, N, what, $time);
            end
        end
    endtask

    // Reference model: the sum the hardware should produce without any fault.
    // "dummy" is not used: a Verilog-2005 function needs at least one input.
    function integer reference_sum(input dummy);
        integer i;
        begin
            reference_sum = 0;
            for (i = 0; i < N; i = i + 1)
                reference_sum = reference_sum + a_mem[i] * b_mem[i];
        end
    endfunction

    // Fill all operand pairs with the same two values.
    task fill(input signed [7:0] av, input signed [7:0] bv);
        integer i;
        begin
            for (i = 0; i < N; i = i + 1) begin
                a_mem[i] = av;
                b_mem[i] = bv;
            end
        end
    endtask

    task fill_random;
        integer i;
        begin
            for (i = 0; i < N; i = i + 1) begin
                a_mem[i] = $random(seed);
                b_mem[i] = $random(seed);
            end
        end
    endtask

    integer flip_len = 1;   // how many cycles in a row the flip is applied

    // One complete run. Call at a falling edge while the design is idle; it
    // returns at the first idle falling edge, so two calls are back to back.
    //   poke_start : keep start high while busy (it must be ignored)
    //   flip_cycle : multiply cycle in which flip_mask is applied (-1 = never)
    //   expected / exp_err : what result and err must be at done
    task run(input integer expected, input exp_err, input poke_start,
             input integer flip_cycle, input [15:0] flip_mask);
        integer cycles;
        begin
            start = 1'b1;
            @(negedge clk);                       // start was accepted
            start = 1'b0;
            expect_true(busy === 1'b1, "busy after start");
            cycles = 0;
            while (done !== 1'b1) begin
                expect_true(busy === 1'b1,            "busy while multiplying");
                start       = poke_start;
                risk        = $random(risk_seed); // must have no effect in MODE 0/1
                dut.fi_flip = (cycles >= flip_cycle && cycles < flip_cycle + flip_len)
                              ? flip_mask : 16'd0;
                cycles      = cycles + 1;
                @(negedge clk);
            end
            dut.fi_flip = 16'd0;
            start       = poke_start;             // also poke during DONE
            expect_true(busy === 1'b1,               "busy during DONE");
            expect_true(cycles == CYCLES,            "number of multiply cycles");
            expect_true(result === expected,         "result");
            expect_true(err === exp_err,             "err");
            expect_true(checked === (MODE == 1),     "checked");
            @(negedge clk);
            start = 1'b0;
            expect_true(done === 1'b0,               "done is a one-cycle pulse");
            expect_true(busy === 1'b0,               "idle after done");
            expect_true(result === expected,         "result held");
            expect_true(err === exp_err,             "err held");
            expect_true(checked === (MODE == 1),     "checked held");
        end
    endtask

    // A normal run with no fault.
    task clean_run;
        begin
            run(reference_sum(0), 1'b0, 1'b0, -1, 16'd0);
        end
    endtask

    // The design must stay idle and show no late done.
    task stay_idle(input integer n_cycles);
        integer i;
        begin
            for (i = 0; i < n_cycles; i = i + 1) begin
                @(negedge clk);
                expect_true(busy === 1'b0 && done === 1'b0, "stays idle");
            end
        end
    endtask
