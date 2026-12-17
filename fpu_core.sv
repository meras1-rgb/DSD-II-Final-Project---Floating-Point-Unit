`timescale 1ns/1ps
// fpu_core.sv
// Combinational FPU math: ADD, SUB, MULT, DIV.
// Rounds to nearest (ties go to even), supports tiny (subnormal) numbers,
// handles 0, Inf and NaN. Every NaN result is 0x7FC00000.
module fpu_core (
    input  logic [31:0] A,
    input  logic [31:0] B,
    input  logic [1:0]  opcode,
    output logic [31:0] result,
    output logic        nan_in,
    output logic        invalid, 
    output logic        div_zero,
    output logic        overflow, 
    output logic        inexact 
);
    localparam logic [1:0] OP_ADD = 2'b00, OP_SUB = 2'b01, OP_MUL = 2'b10, OP_DIV = 2'b11;
    localparam logic [31:0] QNAN = 32'h7FC0_0000;
    localparam int N = 64;

    // Takes a raw mantissa and exponent, rounds it, and packs it into 32 bits.
    // Returns {overflow, inexact, result}.
    function automatic logic [33:0] round_pack(input logic s, input int e_unb,
                                               input logic [N-1:0] m, input logic sticky_in);
        int          p, sh, e_b, expf;
        logic [N-1:0] q, mask;
        logic        g, st, rnd;
        logic [24:0] q25;
        begin
            if (m == '0) return {2'b00, s, 31'd0};
            p = 0;
            for (int i = 0; i < N; i++) if (m[i]) p = i; 
            e_b = e_unb + p + 127;
            sh  = (e_b >= 1) ? (p - 23) : (-149 - e_unb);   
            if (sh <= 0) begin
                q = m << (-sh); g = 1'b0; st = sticky_in;
            end else if (sh > N) begin
                q = '0; g = 1'b0; st = 1'b1;
            end else begin
                q    = m >> sh;
                g    = m[sh-1];
                mask = (sh == 1) ? '0 : ({N{1'b1}} >> (N - (sh - 1)));
                st   = (|(m & mask)) | sticky_in;
            end
            rnd = g & (st | q[0]); 
            q25 = {1'b0, q[23:0]} + 25'(rnd);
            if (e_b >= 1) begin
                expf = e_b;
                if (q25[24]) begin expf = e_b + 1; q25 = q25 >> 1; end
            end else begin
                expf = q25[23] ? 1 : 0; 
            end
            if (expf >= 255) return {1'b1, 1'b1, s, 8'hFF, 23'd0};
            return {1'b0, (g | st), s, expf[7:0], q25[22:0]};
        end
    endfunction


    function automatic int eff_exp(input logic [31:0] x);
        return (x[30:23] == 8'd0) ? 1 : int'(x[30:23]);
    endfunction
    function automatic logic [23:0] sig(input logic [31:0] x);
        return {(x[30:23] != 8'd0), x[22:0]};
    endfunction

    // ADD (b's sign is already flipped for SUB)
    function automatic logic [33:0] f_add(input logic [31:0] a, input logic [31:0] b);
        logic [31:0] x, y;
        int          ex, ey, d;
        logic [N-1:0] X, Y, Yf, S;
        logic        stk;
        begin
            if (a[30:0] >= b[30:0]) begin x = a; y = b; end else begin x = b; y = a; end 
            ex = eff_exp(x); ey = eff_exp(y); d = ex - ey;
            X  = N'(sig(x)) << 26;
            Yf = N'(sig(y)) << 26;
            if (d >= 50) begin Y = '0; stk = (Yf != '0); end
            else begin
                Y   = Yf >> d;
                stk = |(Yf & ((N'(1) << d) - N'(1)));
            end
            Y[0] = Y[0] | stk;
            S = (x[31] == y[31]) ? (X + Y) : (X - Y);
            if (S == '0) return {2'b00, (x[31] & y[31]), 31'd0};
            return round_pack(x[31], ex - 176, S, 1'b0);
        end
    endfunction

    //  MULT: multiply mantissas, add exponents 
    function automatic logic [33:0] f_mul(input logic [31:0] a, input logic [31:0] b);
        logic [N-1:0] P;
        begin
            P = N'(sig(a)) * N'(sig(b));
            return round_pack(a[31] ^ b[31], eff_exp(a) + eff_exp(b) - 300, P, 1'b0);
        end
    endfunction

    // DIV: divide mantissas, subtract exponents 
    function automatic logic [33:0] f_div(input logic [31:0] a, input logic [31:0] b);
        logic [23:0] ma, mb;
        int          ea, eb;
        logic [49:0] dividend, q;
        logic [24:0] rem;
        begin
            ma = sig(a); mb = sig(b); ea = eff_exp(a); eb = eff_exp(b);
            for (int i = 0; i < 23; i++) begin
                if (!ma[23]) begin ma = ma << 1; ea = ea - 1; end
                if (!mb[23]) begin mb = mb << 1; eb = eb - 1; end
            end
            dividend = {ma, 26'd0};
            rem = '0; q = '0;
            for (int i = 49; i >= 0; i--) begin 
                rem = {rem[23:0], dividend[i]};
                if (rem >= {1'b0, mb}) begin rem = rem - {1'b0, mb}; q[i] = 1'b1; end
            end
            return round_pack(a[31] ^ b[31], ea - eb - 26, N'(q), (rem != '0));
        end
    endfunction

    // Check for special inputs (NaN, Inf, zero)
    logic a_nan, b_nan, a_inf, b_inf, a_zero, b_zero;
    fpu_nan_detector u_nan_a (.x(A), .is_nan(a_nan));
    fpu_nan_detector u_nan_b (.x(B), .is_nan(b_nan));
    assign a_inf  = (A[30:0] == 31'h7F80_0000);
    assign b_inf  = (B[30:0] == 31'h7F80_0000);
    assign a_zero = (A[30:0] == 31'd0);
    assign b_zero = (B[30:0] == 31'd0);
    assign nan_in = a_nan | b_nan;

    logic [31:0] Bx;
    logic [33:0] r;
    logic        s_mul;
    assign Bx    = (opcode == OP_SUB) ? {~B[31], B[30:0]} : B;
    assign s_mul = A[31] ^ B[31];

    always_comb begin
        r = '0; invalid = 1'b0; div_zero = 1'b0;
        if (nan_in) begin
            r = {2'b00, QNAN};
        end else begin
            unique case (opcode)
                OP_ADD, OP_SUB: begin
                    if (a_inf && b_inf && (A[31] != Bx[31])) begin invalid = 1'b1; r = {2'b00, QNAN}; end
                    else if (a_inf) r = {2'b00, A};
                    else if (b_inf) r = {2'b00, Bx};
                    else            r = f_add(A, Bx);
                end
                OP_MUL: begin
                    if ((a_inf && b_zero) || (a_zero && b_inf)) begin invalid = 1'b1; r = {2'b00, QNAN}; end
                    else if (a_inf || b_inf) r = {2'b00, s_mul, 31'h7F80_0000};
                    else                     r = f_mul(A, B);
                end
                OP_DIV: begin
                    if ((a_inf && b_inf) || (a_zero && b_zero)) begin invalid = 1'b1; r = {2'b00, QNAN}; end
                    else if (a_inf)  r = {2'b00, s_mul, 31'h7F80_0000};
                    else if (b_inf)  r = {2'b00, s_mul, 31'd0};
                    else if (b_zero) begin div_zero = 1'b1; r = {2'b00, s_mul, 31'h7F80_0000}; end
                    else if (a_zero) r = {2'b00, s_mul, 31'd0};
                    else             r = f_div(A, B);
                end
            endcase
        end
    end

    assign result   = r[31:0];
    assign inexact  = r[32];
    assign overflow = r[33];
endmodule