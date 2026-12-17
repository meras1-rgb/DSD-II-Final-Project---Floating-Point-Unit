`timescale 1ns/1ps
// fpu_nan_detector.sv
// IEEE-754 single-precision NaN detector.
module fpu_nan_detector (
    input  logic [31:0] x,
    output logic        is_nan
);
    assign is_nan = (x[30:23] == 8'hFF) && (x[22:0] != 23'd0);
endmodule
