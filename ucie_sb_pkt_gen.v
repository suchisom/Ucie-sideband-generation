`timescale 1ns / 1ps

module ucie_sb_pkt_gen (
    input  wire         clk,
    input  wire         rst_n,
    
    // Application Interface
    input  wire         app_req_valid,
    output wire         app_req_ready,
    input  wire [7:0]   app_req_opcode,
    input  wire [2:0]   app_req_srcid,
    input  wire [2:0]   app_req_dstid,
    input  wire [7:0]   app_req_tag,
    input  wire [23:0]  app_req_addr,
    input  wire [31:0]  app_req_data,
    input  wire         app_req_has_data,
    
    // UCIe Sideband TX Interface
    output reg  [63:0]  sb_tx_data,
    output reg          sb_tx_valid,
    input  wire         sb_tx_ready
);

    // FSM States
    localparam IDLE      = 2'b00;
    localparam TX_HEADER = 2'b01;
    localparam TX_DATA   = 2'b10;

    reg [1:0] state;

    // Internal registers to hold payload for multi-cycle packets
    reg [31:0] latched_data;
    reg        latched_has_data;

    // Combinational Parity Calculation for Header
    wire dp = ^app_req_data;
    wire cp = ^{app_req_opcode, app_req_srcid, app_req_dstid, app_req_tag};

    // Combinational Header Flit Assembly
    wire [63:0] header_flit = {
        app_req_opcode,
        app_req_srcid,
        app_req_dstid,
        app_req_tag,
        dp,
        cp,
        app_req_addr,
        16'h0000
    };

    // The generator is ready for a new request when it is completely IDLE
    assign app_req_ready = (state == IDLE);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state            <= IDLE;
            sb_tx_data       <= 64'h0;
            sb_tx_valid      <= 1'b0;
            latched_data     <= 32'h0;
            latched_has_data <= 1'b0;
        end else begin
            case (state)
                IDLE: begin
                    if (app_req_valid) begin
                        // Capture inputs and drive header immediately
                        sb_tx_data       <= header_flit;
                        sb_tx_valid      <= 1'b1;
                        
                        // Latch data payload for the next cycle
                        latched_data     <= app_req_data;
                        latched_has_data <= app_req_has_data;
                        
                        state            <= TX_HEADER;
                    end else begin
                        sb_tx_valid      <= 1'b0;
                    end
                end

                TX_HEADER: begin
                    // Wait until receiver accepts the header
                    if (sb_tx_ready) begin
                        if (latched_has_data) begin
                            // Drive data payload
                            sb_tx_data  <= {32'h0000_0000, latched_data};
                            sb_tx_valid <= 1'b1;
                            state       <= TX_DATA;
                        end else begin
                            // End of packet (No data needed)
                            sb_tx_valid <= 1'b0;
                            state       <= IDLE;
                        end
                    end
                end

                TX_DATA: begin
                    // Wait until receiver accepts the data
                    if (sb_tx_ready) begin
                        sb_tx_valid <= 1'b0;
                        state       <= IDLE;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule