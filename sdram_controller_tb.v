// ===========================================================
// TESTBENCH for sdram_simple.v
//
// The testbench plays the CPU:
//   1. writes 3 words
//   2. reads them back and checks the values
// It also prints what the SDRAM chip sees on every clock,
// so you can match it with the tables we made.
//
// The tiny SDRAM model (sdram_mini) is at the bottom of this file.
// ===========================================================
`timescale 1ns/1ps
module tb_simple;

    // ---------- signals ----------
    reg        clk = 0, rst_n = 0;
    reg        req = 0, we = 0;
    reg  [8:0] addr = 0;
    reg  [7:0] wdata = 0;
    wire       ack, done;
    wire [7:0] rdata;

    wire       cs_n, ras_n, cas_n, we_n, ba;
    wire [3:0] a;
    wire [7:0] dq;

    always #5 clk = ~clk;              // clock period 10 ns (100 MHz)

    // ---------- the controller and the chip ----------
    sdram_simple dut (
        .clk(clk), .rst_n(rst_n),
        .req(req), .we(we), .addr(addr), .wdata(wdata),
        .ack(ack), .done(done), .rdata(rdata),
        .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
        .ba(ba), .a(a), .dq(dq)
    );

    sdram_mini mem (
        .clk(clk), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
        .ba(ba), .a(a), .dq(dq)
    );

    // ---------- CPU tasks ----------
    // Keep req high until the controller says ack, then wait for done.
    task cpu_write;
        input [8:0] ad;
        input [7:0] d;
        begin
            $display("\nCPU: WRITE 0x%h to address %0d  (bank %0d, row %0d, column %0d)",
                     d, ad, ad[8], ad[7:4], ad[3:0]);
            req <= 1; we <= 1; addr <= ad; wdata <= d;
            @(posedge clk);
            while (!ack) @(posedge clk);
            req <= 0;
            while (!done) @(posedge clk);
        end
    endtask

    integer errors = 0;

    task cpu_read;
        input [8:0] ad;
        input [7:0] exp_d;             // value we expect to get back
        begin
            $display("\nCPU: READ address %0d  (bank %0d, row %0d, column %0d)",
                     ad, ad[8], ad[7:4], ad[3:0]);
            req <= 1; we <= 0; addr <= ad;
            @(posedge clk);
            while (!ack) @(posedge clk);
            req <= 0;
            while (!done) @(posedge clk);
            if (rdata === exp_d)
                $display("PASS: got 0x%h", rdata);
            else begin
                errors = errors + 1;
                $display("FAIL: got 0x%h, expected 0x%h", rdata, exp_d);
            end
        end
    endtask

    // ---------- print what the chip sees on every busy clock ----------
    reg [31:0] sname;                  // state name as 4 characters
    always @(*) begin
        case (dut.state)
            0: sname = "IDLE";  1: sname = "ACT ";  2: sname = "RD  ";
            3: sname = "WR  ";  4: sname = "CAP ";  5: sname = "PRE ";
            6: sname = "WAIT";  default: sname = "????";
        endcase
    end

    always @(posedge clk)
        if (rst_n && dut.state !== 3'd0)
            $display("%4d ns  state=%s  CS#RAS#CAS#WE#=%b%b%b%b  BA=%b  A=%2d  DQ=%h",
                     $time, sname, cs_n, ras_n, cas_n, we_n, ba, a, dq);

    // ---------- the test ----------
    initial begin
        $dumpfile("simple.vcd");
        $dumpvars(0, tb_simple);

        repeat (3) @(posedge clk);
        @(negedge clk) rst_n = 1;       // release reset
        repeat (2) @(posedge clk);

        cpu_write(9'd100, 8'h3C);       // bank 0, row 6,  column 4
        cpu_write(9'd300, 8'hA5);       // bank 1, row 2,  column 12
        cpu_write(9'd101, 8'h11);       // bank 0, row 6,  column 5  (same row as 100)

        cpu_read (9'd100, 8'h3C);
        cpu_read (9'd300, 8'hA5);
        cpu_read (9'd101, 8'h11);

        $display("\n----------------------------------------");
        if (errors == 0) $display("*** PASS: all reads matched ***");
        else             $display("*** FAIL: %0d wrong reads ***", errors);
        $finish;
    end

    // stop if something hangs
    initial begin
        #100000;
        $display("*** TIMEOUT ***");
        $finish;
    end

endmodule


// ===========================================================
// TINY SDRAM MODEL  (only for simulation)
//   - remembers which row is open in each bank (ACTIVE)
//   - WRITE stores the data wires into memory
//   - READ puts the stored data on the wires CL clocks later
// It does not check timing; it only behaves like the memory.
// ===========================================================
module sdram_mini #(
    parameter CL = 2
)(
    input        clk,
    input        cs_n, ras_n, cas_n, we_n,
    input        ba,
    input  [3:0] a,
    inout  [7:0] dq
);
    reg [7:0] mem      [0:511];        // 512 words = 2 banks x 16 rows x 16 columns
    reg [3:0] open_row [0:1];          // open row of each bank

    wire [3:0] cmd = {cs_n, ras_n, cas_n, we_n};

    reg        pending;                // a READ is waiting to put its data out
    integer    wait_cnt;
    reg  [7:0] rd_data;
    reg        oe;                     // 1 = chip drives the data wires
    reg  [7:0] dq_o;
    assign dq = oe ? dq_o : 8'bz;

    initial begin oe = 0; pending = 0; wait_cnt = 0; end

    always @(posedge clk) begin
        // data goes out CL-1 clocks after the READ edge,
        // so the controller can take it at the CL-th edge
        if (pending) begin
            if (wait_cnt == 1) begin
                dq_o <= rd_data; oe <= 1; pending = 0;
            end else
                wait_cnt = wait_cnt - 1;
        end else
            oe <= 0;

        case (cmd)
            4'b0011: open_row[ba] = a;                                   // ACTIVE: remember the row
            4'b0101: begin                                               // READ: fetch the word
                         rd_data  = mem[{ba, open_row[ba], a}];
                         pending  = 1;
                         wait_cnt = CL - 1;
                     end
            4'b0100: mem[{ba, open_row[ba], a}] = dq;                    // WRITE: store the word
        endcase
    end
endmodule
