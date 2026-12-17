`timescale 1ns/1ps
// Top-level FPU.
// opcode: 00 = ADD, 01 = SUB, 10 = MULT, 11 = DIV
// O is updated on the rising clock edge (1-cycle delay).
module single_precision_FPU (
    input  logic        clk,
    input  logic [31:0] A,
    input  logic [31:0] B,
    input  logic [1:0]  opcode,
    output logic [31:0] O,
    output logic        nan_err
);
    logic [31:0] result;
    logic        nan_in, invalid, div_zero, overflow, inexact, res_nan;

    fpu_core u_core (
        .A(A), .B(B), .opcode(opcode), .result(result),
        .nan_in(nan_in), .invalid(invalid), .div_zero(div_zero),
        .overflow(overflow), .inexact(inexact)
    );
    fpu_nan_detector u_nan_o (.x(result), .is_nan(res_nan));

    always_ff @(posedge clk) begin
        O       <= result;
        nan_err <= res_nan;
    end
endmodule