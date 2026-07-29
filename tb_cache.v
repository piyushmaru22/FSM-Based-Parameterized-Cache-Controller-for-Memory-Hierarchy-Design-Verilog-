`timescale 1ns/1ps

module tb_cache;

    // ---------------------------------------------------------------
    // DUT signals
    // ---------------------------------------------------------------
    reg         clk;
    reg         reset;
    reg         cpu_req;
    reg         cpu_rw;
    reg  [11:0] cpu_address;
    reg  [7:0]  cpu_data_in;

    wire [7:0]  cpu_data_out;
    wire        cpu_ready;
    wire        cache_hit;

    top_wraper DUT (
        .clk         (clk),
        .reset       (reset),
        .cpu_req     (cpu_req),
        .cpu_rw      (cpu_rw),
        .cpu_address (cpu_address),
        .cpu_data_in (cpu_data_in),
        .cpu_data_out(cpu_data_out),
        .cpu_ready   (cpu_ready),
        .cache_hit   (cache_hit)
    );

    // ---------------------------------------------------------------
    // Clock: 100 MHz
    // ---------------------------------------------------------------
    initial clk = 0;
    always #5 clk = ~clk;

    initial begin
        $dumpfile("cache_tb.vcd");
        $dumpvars(0, tb_cache);
    end

    // ---------------------------------------------------------------
    // Statistics
    // ---------------------------------------------------------------
    integer total_access;
    integer hit_count;
    integer miss_count;

    // ---------------------------------------------------------------
    // Single CPU transaction task.
    // ---------------------------------------------------------------
    task automatic access;
        input  [11:0] addr;
        input         rw;          // 0 = read, 1 = write
        input  [7:0]  wdata;
        output [7:0]  rdata;
        output        was_hit;
        begin
            @(negedge clk);
            cpu_address = addr;
            cpu_rw      = rw;
            cpu_data_in = wdata;
            #1;                       
            was_hit = cache_hit;
            cpu_req = 1'b1;

            @(posedge clk); #1;
            while (!cpu_ready) begin
                @(posedge clk); #1;
            end
            rdata = cpu_data_out;

            total_access = total_access + 1;
            if (was_hit) hit_count  = hit_count  + 1;
            else         miss_count = miss_count + 1;

            $display("t=%0t addr=%0d(0x%0h) tag=%0d idx=%0d off=%0d %s %s data=0x%0h",
                      $time, addr, addr, addr[11:5], addr[4:2], addr[1:0],
                      rw ? "WR" : "RD",
                      was_hit ? "HIT " : "MISS",
                      rw ? wdata : rdata);

            @(negedge clk);
            cpu_req = 1'b0;
            @(negedge clk);           // one idle cycle before next access
        end
    endtask

    // ---------------------------------------------------------------
    // Test sequence
    // ---------------------------------------------------------------
    reg [7:0] rdata;
    reg       hit;
    integer   errors;
    integer   i, j;
    reg [11:0] addr;
    reg [11:0] base_addr;
    reg        rw_r;
    reg [7:0]  wdata_r;

    initial begin
        cpu_req      = 0;
        cpu_rw       = 0;
        cpu_address  = 0;
        cpu_data_in  = 0;
        total_access = 0;
        hit_count    = 0;
        miss_count   = 0;
        errors       = 0;

        reset = 1;
        repeat (3) @(posedge clk);
        reset = 0;
        @(negedge clk);

        $display("\n===== DIRECTED TEST CASES =====");

        // T1: cold / compulsory miss
        access(12'd0, 1'b0, 8'h00, rdata, hit);
        if (hit !== 1'b0) begin errors = errors + 1; $display("  ERROR T1: expected MISS"); end

        // T2: re-read same address -> hit
        access(12'd0, 1'b0, 8'h00, rdata, hit);
        if (hit !== 1'b1) begin errors = errors + 1; $display("  ERROR T2: expected HIT"); end

        // T3: same block, different offset -> hit
        access(12'd1, 1'b0, 8'h00, rdata, hit);
        if (hit !== 1'b1) begin errors = errors + 1; $display("  ERROR T3: expected HIT"); end

        // T4: write hit -> dirties the line
        access(12'd0, 1'b1, 8'hAA, rdata, hit);
        if (hit !== 1'b1) begin errors = errors + 1; $display("  ERROR T4: expected HIT"); end

        // T5: addr 32 (tag=1, idx=0) -> conflict miss, evicts dirty line
        access(12'd32, 1'b0, 8'h00, rdata, hit);
        if (hit !== 1'b0) begin errors = errors + 1; $display("  ERROR T5: expected MISS"); end

        // T6: addr 0 again -> evicted, so MISS again. Check write-back.
        access(12'd0, 1'b0, 8'h00, rdata, hit);
        if (hit !== 1'b0) begin errors = errors + 1; $display("  ERROR T6: expected MISS"); end
        if (rdata !== 8'hAA) begin
            errors = errors + 1;
            $display("  ERROR T6: write-back data lost, expected 0xAA got 0x%0h", rdata);
        end else begin
            $display("  CHECK  T6: write-back verified, read back 0xAA");
        end

        // T7: addr 64 (tag=2, idx=0), write -> conflict miss
        access(12'd64, 1'b1, 8'h55, rdata, hit);
        if (hit !== 1'b0) begin errors = errors + 1; $display("  ERROR T7: expected MISS"); end

        // T8: fill all 8 lines with tag=0 blocks -> all miss
        $display("\n  -- filling all 8 cache lines (tag=0) --");
        for (i = 0; i < 8; i = i + 1) begin
            access(i*4, 1'b0, 8'h00, rdata, hit);
        end

        // T9: re-read the same 8 lines -> all hit
        $display("\n  -- re-reading same 8 lines --");
        for (i = 0; i < 8; i = i + 1) begin
            access(i*4, 1'b0, 8'h00, rdata, hit);
            if (hit !== 1'b1) begin
                errors = errors + 1;
                $display("  ERROR T9[%0d]: expected HIT", i);
            end
        end

        $display("\nDirected tests complete: %0d error(s)", errors);

        // -----------------------------------------------------------
        // High-Locality Randomized statistical test
        // -----------------------------------------------------------
        $display("\n===== RANDOMIZED STATISTICS RUN (HIGH LOCALITY) =====");
        total_access = 0;
        hit_count    = 0;
        miss_count   = 0;

        // Run 50 loops of 4 accesses = 200 total accesses
        for (i = 0; i < 50; i = i + 1) begin
            // Generate a random block base address (Offset always 0)
            base_addr = ($unsigned($random) % 4) * 32 + ($unsigned($random) % 8) * 4;
            
            // Access all 4 offsets in this block sequentially to simulate a CPU burst fetch
            for (j = 0; j < 4; j = j + 1) begin
                addr    = base_addr + j;
                rw_r    = $unsigned($random) % 2;
                wdata_r = $random;
                access(addr, rw_r, wdata_r, rdata, hit);
            end
        end

        $display("\n===== SUMMARY =====");
        $display("Total accesses : %0d", total_access);
        $display("Hits           : %0d (%0.2f%%)", hit_count,
                   (hit_count  * 100.0) / total_access);
        $display("Misses         : %0d (%0.2f%%)", miss_count,
                   (miss_count * 100.0) / total_access);

        if (errors == 0)
            $display("\nALL DIRECTED CHECKS PASSED");
        else
            $display("\n%0d DIRECTED CHECK(S) FAILED", errors);

        $finish;
    end

endmodule