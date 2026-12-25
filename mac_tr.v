// SPDX-License-Identifier: MIT
// mac_tr.v - multiply-accumulate (MAC) unit: result = a[0]*b[0] + ... + a[N-1]*b[N-1]
//
// Builds, chosen with MODE:
//   0 never protected  - each product is computed once
//   1 always protected - each product is computed twice on the same multiplier
//                        and the two results are compared
//   2 rule A - risk rises mid-run: check from this product on
//   3 rule B - risk rises mid-run: finish unchecked, protect the next run
//   4 rule C - risk rises mid-run: throw the sum away and restart, checked
// In rules A, B and C, risk seen at the first product protects the whole run.
// "risk" is looked at only in state MUL1.
//
// Written by an AI assistant (Claude). See README.md.
`timescale 1ns/1ps

module mac_tr #(
    parameter MODE = 2,   // 0 never, 1 always, 2 rule A, 3 rule B, 4 rule C
    parameter N    = 8    // number of operand pairs per run (1 or more)
) (
    input  wire                               clk,
    input  wire                               rst,      // synchronous, active high
    input  wire                               start,    // begins a run; ignored while busy
    input  wire                               risk,     // protection wanted; not used in MODE 0 and 1
    input  wire signed [7:0]                  a,        // operand pair number idx,
    input  wire signed [7:0]                  b,        //   supplied by the source
    output reg  [((N > 1) ? $clog2(N) : 1)-1:0] idx,    // which pair is wanted
    output wire                               busy,     // high from MUL1 up to and including DONE
    output wire                               done,     // high for one cycle
    output reg  signed [16+$clog2(N)-1:0]     result,   // wide enough for N products
    output reg                                err,      // a comparison failed; held until next start
    output reg                                checked   // every product was compared (not "is correct")
);

`ifndef SYNTHESIS
    // Stop the simulation if a build that does not exist is asked for.
    initial begin
        if (MODE < 0 || MODE > 4) begin
            $display("ERROR: mac_tr MODE=%0d does not exist. Use 0, 1, 2, 3 or 4.", MODE);
            $finish_and_return(1);   // Icarus only, hence the ifndef
        end
    end
`endif

    localparam NEVER = 0, ALWAYS = 1, RULE_A = 2, RULE_B = 3, RULE_C = 4;
    localparam SWITCHING = (MODE == RULE_A || MODE == RULE_B || MODE == RULE_C);

    localparam [1:0] IDLE = 2'd0,   // waiting for start
                     MUL1 = 2'd1,   // first multiplication of pair idx
                     MUL2 = 2'd2,   // second multiplication (checked products only)
                     DONE = 2'd3;   // result is ready

    reg [1:0]         state;
    reg signed [15:0] first;        // product from MUL1, kept for the comparison
    reg               prot;         // rules A, B, C: check every product until the run ends
    reg               pending;      // rule B: risk rose mid-run, protect the next run
    reg               unchecked;    // a product in this sum was added without a check

    // The one and only multiplier; MUL1 and MUL2 both use it.
    wire signed [15:0] raw_product = a * b;

`ifdef FAULT_INJ
    // Simulation only: the testbench writes these to damage the multiplier output.
    reg [15:0] fi_flip = 16'd0;     // 1 = invert this bit
    reg [15:0] fi_sa0  = 16'd0;     // 1 = this bit is stuck at 0
    reg [15:0] fi_sa1  = 16'd0;     // 1 = this bit is stuck at 1
    wire signed [15:0] product = ((raw_product ^ fi_flip) & ~fi_sa0) | fi_sa1;
`else
    wire signed [15:0] product = raw_product;
`endif

    wire last = (idx == N - 1);     // is this the final pair?

    // The three decisions taken in MUL1. MODE is a constant, so the parts that
    // belong to other builds disappear.
    // Check this product (compute it a second time)?
    wire check_now = (MODE == ALWAYS) || (SWITCHING && prot) ||
                     (risk && (MODE == RULE_A ||
                               ((MODE == RULE_B || MODE == RULE_C) && idx == 0)));
    // Rule C: risk appeared after unchecked products, so start the run again.
    wire restart  = (MODE == RULE_C) && risk && !prot && (idx != 0);
    // Rule B: risk appeared after unchecked products, so remember it.
    wire remember = (MODE == RULE_B) && risk && !prot && (idx != 0);

    assign busy = (state != IDLE);
    assign done = (state == DONE);

    always @(posedge clk) begin
        if (rst) begin
            state     <= IDLE;
            idx       <= 0;
            first     <= 0;
            result    <= 0;
            err       <= 1'b0;
            checked   <= 1'b0;
            prot      <= 1'b0;
            pending   <= 1'b0;
            unchecked <= 1'b0;
        end else begin
            case (state)
                IDLE: if (start) begin          // clear the previous run's outputs
                    idx       <= 0;
                    result    <= 0;
                    err       <= 1'b0;
                    checked   <= 1'b0;
                    unchecked <= 1'b0;
                    prot      <= (MODE == RULE_B) && pending;
                    pending   <= 1'b0;
                    state     <= MUL1;
                end

                MUL1: begin
                    if (remember) pending <= 1'b1;
                    if (restart) begin          // rule C: this cycle's product is not used
                        idx       <= 0;
                        result    <= 0;
                        unchecked <= 1'b0;
                        prot      <= 1'b1;
                    end else if (check_now) begin   // remember, check next cycle
                        first <= product;
                        prot  <= SWITCHING;         // stays protected until the run ends
                        state <= MUL2;
                    end else begin                  // unchecked: add at once
                        unchecked <= 1'b1;
                        result    <= result + product;
                        if (last) state <= DONE;
                        else      idx   <= idx + 1'b1;
                    end
                end

                // MODE 0 never gets here. Saying so with the constant MODE lets
                // synthesis remove the comparator from that build.
                MUL2: if (MODE == NEVER) begin
                    state <= IDLE;
                end else begin                  // same operands, multiplied again
                    if (product != first) err <= 1'b1;
                    result <= result + first;   // detection only: keep the first product
                    if (last) begin
                        checked <= !unchecked;  // 1 only if every product was compared
                        state   <= DONE;
                    end else begin
                        idx   <= idx + 1'b1;
                        state <= MUL1;
                    end
                end

                DONE: state <= IDLE;
            endcase
        end
    end
endmodule
