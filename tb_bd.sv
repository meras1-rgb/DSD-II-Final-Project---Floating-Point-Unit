`timescale 1ns/1ps
// tb_bd.sv - simulates the VIO block design without a board.
module tb_bd;
    logic clk = 0;
    always #4 clk = ~clk;

    design_1_wrapper dut (.clk(clk));

    logic [31:0] A, B, O;
    logic [1:0]  opcode;
    logic        nan_err;
    int          pass = 0, fail = 0;

    task automatic check(input string name, input logic [31:0] a, input logic [31:0] b,
                         input logic [1:0] op, input logic [31:0] exp_o, input logic exp_nan);
        @(negedge clk);
        A = a; B = b; opcode = op;
        force dut.design_1_i.vio_0.probe_out0 = A;
        force dut.design_1_i.vio_0.probe_out1 = B;
        force dut.design_1_i.vio_0.probe_out2 = opcode;
        repeat (3) @(posedge clk);
        #1;
        O       = dut.design_1_i.vio_0.probe_in0;
        nan_err = dut.design_1_i.vio_0.probe_in1;
        if (O === exp_o && nan_err === exp_nan) pass++; else fail++;
        $display("%s  %-10s A=%h B=%h op=%0d  O=%h nan_err=%b  expected %h %b",
                 (O === exp_o && nan_err === exp_nan) ? "PASS" : "FAIL",
                 name, a, b, op, O, nan_err, exp_o, exp_nan);
    endtask

    initial begin
        check("1.5+2.5", 32'h3FC00000, 32'h40200000, 2'd0, 32'h40800000, 1'b0);
        check("3-1",     32'h40400000, 32'h3F800000, 2'd1, 32'h40000000, 1'b0);
        check("pi*2",    32'h40490FDB, 32'h40000000, 2'd2, 32'h40C90FDB, 1'b0);
        check("1/3",     32'h3F800000, 32'h40400000, 2'd3, 32'h3EAAAAAB, 1'b0);
        check("1/0",     32'h3F800000, 32'h00000000, 2'd3, 32'h7F800000, 1'b0);
        check("0/0",     32'h00000000, 32'h00000000, 2'd3, 32'h7FC00000, 1'b1);
        check("NaN+1",   32'h7FC00000, 32'h3F800000, 2'd0, 32'h7FC00000, 1'b1);
        check("max*2",   32'h7F7FFFFF, 32'h40000000, 2'd2, 32'h7F800000, 1'b0);
        $display("Block design test: %0d passed, %0d failed", pass, fail);
        $finish;
    end
endmodule
