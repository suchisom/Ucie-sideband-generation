`timescale 1ns / 1ps

module tb_ucie_sb_pkt_gen();

    reg         clk;
    reg         rst_n;
    
    // Application Interface
    reg         app_req_valid;
    wire        app_req_ready;
    reg  [7:0]  app_req_opcode;
    reg  [2:0]  app_req_srcid;
    reg  [2:0]  app_req_dstid;
    reg  [7:0]  app_req_tag;
    reg  [23:0] app_req_addr;
    reg  [31:0] app_req_data;
    reg         app_req_has_data;
    
    // TX Interface
    wire [63:0] sb_tx_data;
    wire        sb_tx_valid;
    reg         sb_tx_ready;

    // Instantiate DUT
    ucie_sb_pkt_gen dut (
        .clk(clk),
        .rst_n(rst_n),
        .app_req_valid(app_req_valid),
        .app_req_ready(app_req_ready),
        .app_req_opcode(app_req_opcode),
        .app_req_srcid(app_req_srcid),
        .app_req_dstid(app_req_dstid),
        .app_req_tag(app_req_tag),
        .app_req_addr(app_req_addr),
        .app_req_data(app_req_data),
        .app_req_has_data(app_req_has_data),
        .sb_tx_data(sb_tx_data),
        .sb_tx_valid(sb_tx_valid),
        .sb_tx_ready(sb_tx_ready)
    );

    // Clock Generation
    always #5 clk = ~clk;

    // ==========================================
    // SCOREBOARD / CHECKER QUEUE
    // ==========================================
    reg [63:0] expected_queue [0:255]; // Simple FIFO array
    integer queue_head = 0;
    integer queue_tail = 0;

    // Task to send a request and populate the scoreboard
    task send_req(
        input [7:0]  opcode,
        input [2:0]  srcid,
        input [2:0]  dstid,
        input [7:0]  tag,
        input [23:0] addr,
        input [31:0] data,
        input        has_data
    );
        reg dp_calc;
        reg cp_calc;
    begin
        // [FIX APPLIED HERE]: Synchronously wait for DUT to be ready
        @(posedge clk);
        while (app_req_ready === 1'b0) begin
            @(posedge clk);
        end
        
        // Drive DUT
        app_req_valid    <= 1'b1;
        app_req_opcode   <= opcode;
        app_req_srcid    <= srcid;
        app_req_dstid    <= dstid;
        app_req_tag      <= tag;
        app_req_addr     <= addr;
        app_req_data     <= data;
        app_req_has_data <= has_data;
        
        // Calculate Expected Parity
        dp_calc = ^data;
        cp_calc = ^{opcode, srcid, dstid, tag};

        // Push Expected Header to Scoreboard
        expected_queue[queue_tail] = {opcode, srcid, dstid, tag, dp_calc, cp_calc, addr, 16'h0000};
        queue_tail = queue_tail + 1;

        // Push Expected Data to Scoreboard (if applicable)
        if (has_data) begin
            expected_queue[queue_tail] = {32'h0000_0000, data};
            queue_tail = queue_tail + 1;
        end

        @(posedge clk);
        app_req_valid <= 1'b0;
    end
    endtask

    // ==========================================
    // SPY MODE & AUTOMATED CHECKER
    // ==========================================
    reg spy_expecting_data_flit = 0;
    reg [63:0] exp_flit;

    always @(posedge clk) begin
        if (sb_tx_valid && sb_tx_ready) begin
            $display("---------------------------------------------------");
            $display("[SPY @ %0t ns] Flit Captured on TX Bus: 64'h%h", $time, sb_tx_data);

            // 1. Automatic Verification against Scoreboard
            if (queue_head < queue_tail) begin
                exp_flit = expected_queue[queue_head];
                if (sb_tx_data !== exp_flit) begin
                    $display("[FAIL] Mismatch! Expected: 64'h%h, Got: 64'h%h", exp_flit, sb_tx_data);
                    $stop; // Halt simulation immediately on error
                end else begin
                    $display("[PASS] Flit matches expected output.");
                end
                queue_head = queue_head + 1;
            end else begin
                $display("[FAIL] Unexpected flit generated! Queue is empty.");
                $stop;
            end

            // 2. Protocol Decoding (Human Readable format)
            if (!spy_expecting_data_flit) begin
                $display("      >> FLIT TYPE : HEADER");
                $display("      >> Opcode    : 8'h%h", sb_tx_data[63:56]);
                $display("      >> SrcID     : 3'b%b", sb_tx_data[55:53]);
                $display("      >> DstID     : 3'b%b", sb_tx_data[52:50]);
                $display("      >> Tag       : 8'h%h", sb_tx_data[49:42]);
                $display("      >> Parity    : DP=%b, CP=%b", sb_tx_data[41], sb_tx_data[40]);
                $display("      >> Address   : 24'h%h", sb_tx_data[39:16]);
                
                if (sb_tx_data[63:56] == 8'h03 || sb_tx_data[63:56] == 8'h10) begin
                    spy_expecting_data_flit = 1;
                end
            end else begin
                $display("      >> FLIT TYPE : DATA PAYLOAD");
                $display("      >> Data      : 32'h%h", sb_tx_data[31:0]);
                spy_expecting_data_flit = 0; 
            end
            $display("---------------------------------------------------");
        end
    end

    // ==========================================
    // MAIN STIMULUS
    // ==========================================
    initial begin
        // Init
        clk = 0; rst_n = 0;
        app_req_valid = 0; app_req_opcode = 0; app_req_srcid = 0; app_req_dstid = 0;
        app_req_tag = 0; app_req_addr = 0; app_req_data = 0; app_req_has_data = 0;
        sb_tx_ready = 1;

        // Reset
        #20 rst_n = 1; #20;

        $display("\n================ STARTING TESTS ================\n");

        $display("*** INJECTING TEST 1: Link Management Message ***");
        send_req(8'h01, 3'b000, 3'b001, 8'hAA, 24'h000000, 32'h0, 1'b0);
        #40;

        $display("*** INJECTING TEST 2: Register Read Request ***");
        send_req(8'h02, 3'b011, 3'b100, 8'hBB, 24'h123456, 32'h0, 1'b0);
        #40;

        $display("*** INJECTING TEST 3: Register Write Request (With Backpressure) ***");
        sb_tx_ready = 0; 
        send_req(8'h03, 3'b000, 3'b001, 8'hCC, 24'hABCDEF, 32'hDEADBEEF, 1'b1);
        #20;
        sb_tx_ready = 1; 
        #60;

        $display("*** INJECTING TEST 4: Back-to-Back Traffic ***");
        fork
            begin
                send_req(8'h10, 3'b001, 3'b010, 8'h11, 24'h000001, 32'h11111111, 1'b1);
                send_req(8'h20, 3'b010, 3'b011, 8'h22, 24'h000002, 32'h0, 1'b0);
            end
        join

        // Give the simulation enough time to drain the final packets out
        #200;
        
        if (queue_head === queue_tail) begin
            $display("\n================================================");
            $display("    ALL TESTS PASSED WITH 0 MISMATCHES!         ");
            $display("================================================\n");
        end else begin
            $display("[FAIL] Simulation ended with unchecked flits in queue!");
        end
        $finish;
    end

endmodule