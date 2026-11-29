// ===========================================================
// SIMPLE SDRAM CONTROLLER  (states only)
// Not included yet: refresh and start-up sequence
//
// Chip: 2 banks x 16 rows x 16 columns x 8-bit words
// CPU address (9 bits) = { bank[8], row[7:4], col[3:0] }
// ===========================================================
module sdram #(
    parameter tRCD = 2,      // ACTIVE    -> READ/WRITE (clocks)
    parameter CL   = 2,      // READ      -> data       (clocks)
    parameter tWR  = 2,      // WRITE     -> PRECHARGE  (clocks)
    parameter tRP  = 2       // PRECHARGE -> next ACTIVE (clocks)
)(
    input        clk,
    input        rst_n,
    // ---- CPU side ----
    input        req,        // CPU has a request (hold until ack)
    input        we,         // 1 = write, 0 = read
    input  [8:0] addr,
    input  [7:0] wdata,
    output       ack,        // controller accepted the request
    output reg   done,       // finished (read data valid / write issued)
    output reg [7:0] rdata,
    // ---- SDRAM side ----
    output       cs_n, ras_n, cas_n, we_n,   // 4 command wires
    output       ba,                         // bank address (1 bit)
    output [3:0] a,                          // row or column number
    inout  [7:0] dq                          // data wires
);

    // ---------- 1. States and storage ----------
    localparam IDLE = 0, ACT = 1, RD = 2, WR = 3, CAP = 4, PRE = 5, WAIT = 6;

    reg [2:0] state, ret_state;   // state = now, ret_state = go here after WAIT
    reg [3:0] cnt;                // clocks left to wait

    // saved copy of the CPU request
    reg        we_l, bank_l;
    reg [3:0]  row_l, col_l;
    reg [7:0]  wdata_l;

    // ---------- 2. Next state (every clock) ----------
    always @(posedge clk) begin
        if (!rst_n) state <= IDLE;
        else case (state)
            IDLE: if (req) state <= ACT;

            ACT : begin state <= WAIT; ret_state <= we_l ? WR : RD; cnt <= tRCD-2; end
            RD  : begin state <= WAIT; ret_state <= CAP;            cnt <= CL-2;   end
            CAP : state <= PRE;
            WR  : begin state <= WAIT; ret_state <= PRE;            cnt <= tWR-2;  end
            PRE : begin state <= WAIT; ret_state <= IDLE;           cnt <= tRP-2;  end

            WAIT: if (cnt == 0) state <= ret_state;
                  else          cnt   <= cnt - 1;

            default: state <= IDLE;
        endcase
    end

    // ---------- 3. Command wires (decided by the state) ----------
    localparam [3:0] NOP       = 4'b0111,
                     ACTIVE    = 4'b0011,
                     READ      = 4'b0101,
                     WRITE     = 4'b0100,
                     PRECHARGE = 4'b0010;

    reg [3:0] cmd;
    always @(*) begin
        cmd = NOP;                       // default: do nothing
        case (state)
            ACT: cmd = ACTIVE;
            RD : cmd = READ;
            WR : cmd = WRITE;
            PRE: cmd = PRECHARGE;
        endcase
    end

    assign {cs_n, ras_n, cas_n, we_n} = cmd;

    // ---------- 4. CPU side ----------
    assign ack = (state == IDLE) && req;       // accept only when free

    always @(posedge clk) begin
        if (ack) begin                         // save our own copy of the request
            we_l    <= we;
            bank_l  <= addr[8];
            row_l   <= addr[7:4];
            col_l   <= addr[3:0];
            wdata_l <= wdata;
        end
        done <= (state == WR) || (state == CAP);   // tell the CPU we are finished
        if (state == CAP) rdata <= dq;             // take the read data from the chip
    end

    // ---------- 5. SDRAM address and data wires ----------
    assign ba = bank_l;
    assign a  = (state == ACT) ? row_l : col_l;     // row in ACT, column in RD/WR
    assign dq = (state == WR)  ? wdata_l : 8'bz;    // drive data only in WR

endmodule
