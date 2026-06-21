
module apb_slave (
    input  logic        pclk,
    input  logic        presetn,
    input  logic [31:0]  paddr,
    input  logic         pwrite,
    input  logic         psel,
    input  logic         penable,
    input  logic [31:0]  pwdata,
    output logic [31:0]  prdata,
    output logic         pready
);

    // Register map (word-addressed, byte address >> 2):
    // 0x0 : REG0 - read/write
    // 0x1 : REG1 - read/write
    // 0x2 : STATUS - read-only (fixed pattern, writes ignored)
    // 0x3 : COUNTER - increments every time it is read

    logic [31:0] reg0, reg1;
    logic [31:0] counter;
    localparam STATUS_VALUE = 32'hCAFE_1234;

    wire [1:0] word_addr = paddr[3:2];
    wire       apb_write = psel && penable && pwrite;
    wire       apb_read  = psel && penable && !pwrite;

    // pready is always high here -> zero-wait-state slave.
    // (Kept simple on purpose; this is a deliberate, documented design choice.)
    assign pready = 1'b1;

    always_ff @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            reg0    <= 32'h0;
            reg1    <= 32'h0;
            counter <= 32'h0;
        end else begin
            if (apb_write) begin
                case (word_addr)
                    2'd0: reg0 <= pwdata;
                    2'd1: reg1 <= pwdata;
                    2'd2: ; // STATUS is read-only: write silently ignored
                    2'd3: ; // COUNTER is read-only: write silently ignored
                    default: ;
                endcase
            end
            else if (apb_read && word_addr == 2'd3) begin
                counter <= counter + 1'b1; // read-triggered increment
            end
        end
    end

    always_comb begin
        case (word_addr)
            2'd0: prdata = reg0;
            2'd1: prdata = reg1;
            2'd2: prdata = STATUS_VALUE;
            2'd3: prdata = counter;
            default: prdata = 32'hDEAD_DEAD;
        endcase
    end

endmodule
