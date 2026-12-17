// tb_fpu.sv -- testbench for single_precision_FPU
// Runs hardcoded edge cases and then 10,000 random cases
// compares answers against a reference model
`timescale 1ns/1ps
module tb_fpu;
    logic        clk = 0;
    logic [31:0] A, B, O;
    logic [1:0]  opcode;
    logic        nan_err;

    single_precision_FPU dut (.clk(clk), .A(A), .B(B), .opcode(opcode), .O(O), .nan_err(nan_err));
    always #5 clk = ~clk;

    int num_tests = 10000, seed = 1, verbose = 0, fd;
    int pass_cnt[4], fail_cnt[4], dir_pass = 0, dir_fail = 0;
    function automatic string op_name(input logic [1:0] op);
        case (op) 2'b00: return "ADD"; 2'b01: return "SUB"; 2'b10: return "MULT"; default: return "DIV"; endcase
    endfunction

    // reference model
    function automatic logic is_nan(input logic [31:0] x);
        return (x[30:23] == 8'hFF) && (x[22:0] != 0);
    endfunction
    function automatic logic is_inf(input logic [31:0] x);
        return x[30:0] == 31'h7F80_0000;
    endfunction
    function automatic logic is_zero(input logic [31:0] x);
        return x[30:0] == 31'd0;
    endfunction

    // float bits to real number
    function automatic real f2r(input logic [31:0] x);
        real mag; int e;
        e   = (x[30:23] == 0) ? 1 : int'(x[30:23]);
        mag = real'({x[30:23] != 0, x[22:0]}) * (2.0 ** (e - 150));
        return x[31] ? -mag : mag;
    endfunction

    // real number to float bits
    function automatic logic [31:0] r2f(input real r);
        logic [63:0] d, M, q, rem, half;
        logic s; int e, shift;
        d = $realtobits(r);
        s = d[63];
        if (d[62:52] == 0) return {s, 31'd0}; 
        e = int'(d[62:52]) - 1023;
        M = {11'd0, 1'b1, d[51:0]}; 
        if (e > 127) return {s, 31'h7F80_0000};
        if (e >= -126) shift = 29; else shift = 29 + (-126 - e);
        if (shift >= 54) return {s, 31'd0};
        q    = M >> shift;
        rem  = M & ((64'd1 << shift) - 1);
        half = 64'd1 << (shift - 1);
        if (rem > half || (rem == half && q[0])) q = q + 1; 
        if (e >= -126) begin
            if (q[24]) begin q = q >> 1; e = e + 1; end
            if (e > 127) return {s, 31'h7F80_0000};
            return {s, 8'(e + 127), q[22:0]};
        end
        return {s, q[30:0]}; 
    endfunction

    function automatic logic [31:0] ref_fpu(input logic [31:0] a, input logic [31:0] b, input logic [1:0] op);
        logic [31:0] qnan = 32'h7FC0_0000, bx;
        logic s;
        if (is_nan(a) || is_nan(b)) return qnan;
        s = a[31] ^ b[31];
        case (op)
            2'b00, 2'b01: begin
                bx = (op == 2'b01) ? {~b[31], b[30:0]} : b;
                if (is_inf(a) && is_inf(bx)) return (a[31] == bx[31]) ? a : qnan;
                if (is_inf(a)) return a;
                if (is_inf(bx)) return bx;
                if (is_zero(a) && is_zero(bx)) return {a[31] & bx[31], 31'd0};
                if (is_zero(a)) return bx;
                if (is_zero(bx)) return a;
                return r2f(f2r(a) + f2r(bx));
            end
            2'b10: begin
                if ((is_inf(a) && is_zero(b)) || (is_zero(a) && is_inf(b))) return qnan;
                if (is_inf(a) || is_inf(b)) return {s, 31'h7F80_0000};
                if (is_zero(a) || is_zero(b)) return {s, 31'd0};
                return r2f(f2r(a) * f2r(b));
            end
            default: begin
                if ((is_inf(a) && is_inf(b)) || (is_zero(a) && is_zero(b))) return qnan;
                if (is_inf(a))  return {s, 31'h7F80_0000};
                if (is_inf(b))  return {s, 31'd0};
                if (is_zero(b)) return {s, 31'h7F80_0000};
                if (is_zero(a)) return {s, 31'd0};
                return r2f(f2r(a) / f2r(b));
            end
        endcase
    endfunction

    // input generators 
    logic [31:0] rng_state;
    function automatic logic [31:0] urand();
        logic [31:0] x = rng_state;
        x ^= x << 13; x ^= x >> 17; x ^= x << 5;
        rng_state = x;
        return x;
    endfunction

    // list of special values
    function automatic logic [31:0] special_val(input int k);
        case (k % 14)
            0:  return 32'h0000_0000;  1:  return 32'h8000_0000;   // +0, -0
            2:  return 32'h7F80_0000;  3:  return 32'hFF80_0000;   // +Inf, -Inf
            4:  return 32'h7FC0_0000;  5:  return 32'h7F80_0001;   // qNaN, sNaN
            6:  return 32'h0000_0001;  7:  return 32'h007F_FFFF;   // smallest / largest subnormal
            8:  return 32'h0080_0000;  9:  return 32'h7F7F_FFFF;   // smallest / largest normal
            10: return 32'h3F80_0000;  11: return 32'hBF80_0000;   // +1, -1
            12: return 32'h3F7F_FFFF;  default: return 32'h3F80_0001;
        endcase
    endfunction

    task automatic gen_pair(output logic [31:0] a, output logic [31:0] b);
        int c;
        logic sel; logic [31:0] r;
        c = int'(urand() % 100);
        a = urand(); b = urand();
        if (c < 45) ; 
        else if (c < 65) begin 
            r = urand(); a = {a[31], 8'(119 + (r & 15)), a[22:0]};
            r = urand(); b = {b[31], 8'(119 + (r & 15)), b[22:0]};
        end else if (c < 75) begin 
            logic       r_sign;
            logic [3:0] r_lsb;
            r_sign = 1'(urand());
            r_lsb  = 4'(urand());
            b = {r_sign, a[30:4], a[3:0] ^ r_lsb};
        end else if (c < 83) begin 
            a = {a[31], 8'd0, a[22:0]};
            sel = urand() & 1;
            if (sel) b = {b[31], 8'd0, b[22:0]};
        end else if (c < 90) begin 
            sel = urand() & 1; r = urand();
            a = {a[31], sel ? 8'(240 + (r & 14)) : 8'(1 + (r & 15)), a[22:0]};
            sel = urand() & 1; r = urand();
            b = {b[31], sel ? 8'(240 + (r & 14)) : 8'(1 + (r & 15)), b[22:0]};
        end else begin  
            r = urand(); a = special_val(r & 63);
            sel = urand() & 1;
            if (sel) begin r = urand(); b = special_val(r & 63); end
        end
    endtask

    // apply one test and compare 
    task automatic run_vec(input logic [31:0] a, input logic [31:0] b, input logic [1:0] op,
                           input logic directed, output logic ok);
        logic [31:0] exp_o;
        @(negedge clk); A = a; B = b; opcode = op;
        @(posedge clk); #1;
        exp_o = ref_fpu(a, b, op);
        ok = is_nan(exp_o) ? (is_nan(O) && nan_err) : ((O === exp_o) && !nan_err);
        if (!ok || verbose)
            $display("%s %s A=%h B=%h  DUT=%h nan_err=%b  REF=%h", ok ? "PASS" : "FAIL",
                     op_name(op), a, b, O, nan_err, exp_o);
    endtask

    task automatic directed(input logic [31:0] a, input logic [31:0] b, input logic [1:0] op,
                            input logic [31:0] golden);
        logic ok; logic [31:0] r;
        r = ref_fpu(a, b, op);
        if (!(is_nan(golden) ? is_nan(r) : r === golden))
            $display("REFMODEL MISMATCH %s A=%h B=%h ref=%h golden=%h", op_name(op), a, b, r, golden);
        run_vec(a, b, op, 1'b1, ok);
        ok = ok && (is_nan(golden) ? is_nan(O) : O === golden);
        if (ok) dir_pass++; else dir_fail++;
    endtask

    initial begin
        logic [31:0] a, b; logic [1:0] op; logic ok;
        void'($value$plusargs("NUM_TESTS=%d", num_tests));
        void'($value$plusargs("SEED=%d", seed));
        if ($test$plusargs("VERBOSE")) verbose = 1;
        rng_state = (seed == 0) ? 32'h2545_F491 : 32'(seed) * 32'h9E37_79B9;
        foreach (pass_cnt[i]) begin pass_cnt[i] = 0; fail_cnt[i] = 0; end
        A = 0; B = 0; opcode = 0;

        $display("==== Directed corner cases ====");
        directed(32'h4049_0FDB, 32'h4000_0000, 2'b10, 32'h40C9_0FDB); // pi * 2 = 2pi
        directed(32'h3F80_0000, 32'h3F80_0000, 2'b00, 32'h4000_0000); // 1+1=2
        directed(32'h4040_0000, 32'h3F80_0000, 2'b01, 32'h4000_0000); // 3-1=2
        directed(32'h3FC0_0000, 32'h4000_0000, 2'b10, 32'h4040_0000); // 1.5*2=3
        directed(32'h3F80_0000, 32'h4040_0000, 2'b11, 32'h3EAA_AAAB); // 1/3
        directed(32'h4120_0000, 32'h4000_0000, 2'b11, 32'h40A0_0000); // 10/2=5
        directed(32'h3F80_0000, 32'h3F80_0000, 2'b01, 32'h0000_0000); // 1-1=+0
        directed(32'h8000_0000, 32'h8000_0000, 2'b00, 32'h8000_0000); // -0 + -0 = -0
        directed(32'h0000_0000, 32'h8000_0000, 2'b00, 32'h0000_0000); // +0 + -0 = +0
        directed(32'h7F80_0000, 32'h7F80_0000, 2'b01, 32'h7FC0_0000); // Inf-Inf = NaN
        directed(32'h7F80_0000, 32'h7F80_0000, 2'b00, 32'h7F80_0000); // Inf+Inf = Inf
        directed(32'h0000_0000, 32'h7F80_0000, 2'b10, 32'h7FC0_0000); // 0*Inf = NaN
        directed(32'h0000_0000, 32'h0000_0000, 2'b11, 32'h7FC0_0000); // 0/0 = NaN
        directed(32'h7F80_0000, 32'hFF80_0000, 2'b11, 32'h7FC0_0000); // Inf/-Inf = NaN
        directed(32'h3F80_0000, 32'h0000_0000, 2'b11, 32'h7F80_0000); // 1/+0 = +Inf
        directed(32'h3F80_0000, 32'h8000_0000, 2'b11, 32'hFF80_0000); // 1/-0 = -Inf
        directed(32'h4000_0000, 32'h7F80_0000, 2'b11, 32'h0000_0000); // 2/Inf = +0
        directed(32'h7FC0_0000, 32'h3F80_0000, 2'b00, 32'h7FC0_0000); // NaN+1 = NaN
        directed(32'h3F80_0000, 32'h7F80_0001, 2'b10, 32'h7FC0_0000); // 1*NaN = NaN
        directed(32'h7F7F_FFFF, 32'h7F7F_FFFF, 2'b00, 32'h7F80_0000); // max+max -> Inf
        directed(32'h7F7F_FFFF, 32'h4000_0000, 2'b10, 32'h7F80_0000); // max*2 -> Inf
        directed(32'h0000_0001, 32'h0000_0001, 2'b00, 32'h0000_0002); // tiny + tiny
        directed(32'h0080_0000, 32'h007F_FFFF, 2'b01, 32'h0000_0001); // smallest normal - largest tiny
        directed(32'h0080_0000, 32'h3F00_0000, 2'b10, 32'h0040_0000); // smallest normal * 0.5 -> tiny
        directed(32'h0000_0001, 32'h3F00_0000, 2'b10, 32'h0000_0000); // smallest tiny * 0.5 -> 0 (tie, even)
        directed(32'h0000_0001, 32'h3F40_0000, 2'b10, 32'h0000_0001); // smallest tiny * 0.75 -> rounds up
        directed(32'h0000_0003, 32'h3F00_0000, 2'b10, 32'h0000_0002); // 3 tiny * 0.5 -> tie -> 2
        directed(32'h0000_0001, 32'h4B00_0000, 2'b10, 32'h0080_0000); // tiny * 2^23 = smallest normal
        directed(32'h0040_0000, 32'h4000_0000, 2'b11, 32'h0020_0000); // tiny / 2
        directed(32'h0000_0001, 32'h0000_0001, 2'b11, 32'h3F80_0000); // tiny / tiny = 1
        directed(32'h3F80_0000, 32'h3380_0000, 2'b00, 32'h3F80_0000); // 1 + half ulp (tie) -> 1
        directed(32'h3F80_0001, 32'h3380_0000, 2'b00, 32'h3F80_0002); // tie -> rounds up to even
        directed(32'h3F80_0000, 32'h3380_0001, 2'b00, 32'h3F80_0001); // just over tie -> up
        directed(32'h3F80_0000, 32'h3300_0000, 2'b01, 32'h3F80_0000); // 1 - tiny bit (tie) -> 1
        directed(32'h3F80_0000, 32'h3F7F_FFFF, 2'b01, 32'h3380_0000); // 1 - (just under 1) = 2^-24
        directed(32'hC0A0_0000, 32'h4000_0000, 2'b10, 32'hC120_0000); // -5*2 = -10
        directed(32'h3F80_0000, 32'h00800000, 2'b11, 32'h7E80_0000); // 1/smallest normal = 2^126
        directed(32'h3F80_0000, 32'h0000_0001, 2'b11, 32'h7F80_0000); // 1/smallest tiny -> Inf
        $display("Directed: %0d passed, %0d failed", dir_pass, dir_fail);

        $display("==== %0d random tests (seed %0d) ====", num_tests, seed);
        fd = $fopen("fpu_vectors.txt", "w");
        for (int i = 0; i < num_tests; i++) begin
            gen_pair(a, b);
            op = 2'(urand() >> 30);
            run_vec(a, b, op, 1'b0, ok);
            $fdisplay(fd, "%h %h %0d %h", a, b, op, O);
            if (ok) pass_cnt[op]++; else fail_cnt[op]++;
        end
        $fclose(fd);

        $display("==== Summary ====");
        for (int k = 0; k < 4; k++)
            $display("%-4s : %5d passed, %0d failed", op_name(k), pass_cnt[k], fail_cnt[k]);
        if (dir_fail == 0 && (fail_cnt[0] + fail_cnt[1] + fail_cnt[2] + fail_cnt[3]) == 0)
            $display("*** ALL TESTS PASSED (%0d directed + %0d random) ***", dir_pass, num_tests);
        else
            $display("*** TESTS FAILED ***");
        $finish;
    end
endmodule
