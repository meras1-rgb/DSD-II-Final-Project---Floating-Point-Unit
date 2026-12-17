`timescale 1ns/1ps
// fpu_bd_top.v
// Plain-Verilog shell around single_precision_FPU. Vivado IP Integrator cannot
// add a module whose top file is SystemVerilog, so the block design uses this one.
module fpu_bd_top (
    input  wire        clk,
    input  wire [31:0] A,
    input  wire [31:0] B,
    input  wire [1:0]  opcode,
    output wire [31:0] O,
    output wire        nan_err
);
    single_precision_FPU u_fpu (
        .clk(clk), .A(A), .B(B), .opcode(opcode), .O(O), .nan_err(nan_err)
    );
endmodule
