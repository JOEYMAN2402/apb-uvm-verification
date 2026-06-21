`include "uvm_macros.svh"
import uvm_pkg::*;

//======================================================================
// INTERFACE
//======================================================================
interface apb_if (input bit pclk);
    logic        presetn;
    logic [31:0] paddr;
    logic        pwrite;
    logic        psel;
    logic        penable;
    logic [31:0] pwdata;
    logic [31:0] prdata;
    logic        pready;
endinterface


//======================================================================
// TRANSACTION
//======================================================================
class apb_transaction extends uvm_sequence_item;

    rand bit [31:0] addr;
    rand bit [31:0] data;
    rand bit        write; // 1 = write, 0 = read

    bit [31:0] rdata; // populated by monitor after a read completes

    `uvm_object_utils_begin(apb_transaction)
        `uvm_field_int(addr,  UVM_ALL_ON)
        `uvm_field_int(data,  UVM_ALL_ON)
        `uvm_field_int(write, UVM_ALL_ON)
        `uvm_field_int(rdata, UVM_ALL_ON)
    `uvm_object_utils_end

    function new(string name = "apb_transaction");
        super.new(name);
    endfunction

    constraint addr_range_c {
        addr inside {[0:3]};
    }

endclass


//======================================================================
// SEQUENCER
//======================================================================
class apb_sequencer extends uvm_sequencer #(apb_transaction);
    `uvm_component_utils(apb_sequencer)

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction
endclass


//======================================================================
// SCOREBOARD
// Extends uvm_subscriber so it can receive transactions via an
// analysis port from the monitor, instead of being called directly.
//======================================================================
class apb_scoreboard extends uvm_subscriber#(apb_transaction);
    `uvm_component_utils(apb_scoreboard)

    bit [31:0] expected_reg0;
    bit [31:0] expected_reg1;
    localparam bit [31:0] EXPECTED_STATUS = 32'hCAFE_1234;

    int pass_count = 0;
    int fail_count = 0;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void write(apb_transaction t);
        bit [1:0] word_addr = t.addr[1:0];

        if (t.write) begin
            case (word_addr)
                0: expected_reg0 = t.data;
                1: expected_reg1 = t.data;
                2: `uvm_info("SCOREBOARD",
                       "Write to read-only STATUS register attempted (expected to be ignored)",
                       UVM_LOW)
                default: ;
            endcase
        end
        else begin
            bit [31:0] expected;
            case (word_addr)
                0: expected = expected_reg0;
                1: expected = expected_reg1;
                2: expected = EXPECTED_STATUS;
                default: expected = 32'hDEAD_DEAD;
            endcase

            if (t.rdata == expected) begin
                pass_count++;
                `uvm_info("SCOREBOARD",
                    $sformatf("PASS: addr=%0d expected=0x%0h got=0x%0h",
                              t.addr, expected, t.rdata), UVM_LOW)
            end
            else begin
                fail_count++;
                `uvm_error("SCOREBOARD",
                    $sformatf("FAIL: addr=%0d expected=0x%0h got=0x%0h",
                              t.addr, expected, t.rdata))
            end
        end
    endfunction

    function void report_phase(uvm_phase phase);
        `uvm_info("SCOREBOARD",
            $sformatf("Final result: %0d PASS, %0d FAIL", pass_count, fail_count),
            UVM_LOW)
    endfunction

endclass


//======================================================================
// MONITOR
// Passively observes the APB bus and broadcasts completed transactions
// via an analysis port. Never drives anything -- read-only observer.
//======================================================================
class apb_monitor extends uvm_monitor;
    `uvm_component_utils(apb_monitor)

    virtual apb_if vif;
    uvm_analysis_port#(apb_transaction) ap;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        ap = new("ap", this);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual apb_if)::get(this, "", "apb_if", vif))
            `uvm_fatal("MONITOR", "Could not get vif from config_db")
    endfunction

    task run_phase(uvm_phase phase);
        forever begin
            apb_transaction tr;

            @(posedge vif.pclk);
            wait (vif.psel && !vif.penable);

            tr = apb_transaction::type_id::create("tr");
            tr.addr  = vif.paddr >> 2;
            tr.write = vif.pwrite;
            tr.data  = vif.pwdata;

            @(posedge vif.pclk);
            wait (vif.penable && vif.pready);

            if (!tr.write)
                tr.rdata = vif.prdata;

            ap.write(tr);
        end
    endtask

endclass


//======================================================================
// DRIVER
//======================================================================
class apb_driver extends uvm_driver #(apb_transaction);
    `uvm_component_utils(apb_driver)

    virtual apb_if vif;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual apb_if)::get(this, "", "apb_if", vif))
            `uvm_fatal("DRIVER", "Could not get vif from config_db")
    endfunction

    task run_phase(uvm_phase phase);
        forever begin
            apb_transaction tr;
            seq_item_port.get_next_item(tr);
            drive_transaction(tr);
            seq_item_port.item_done();
        end
    endtask

    task drive_transaction(apb_transaction tr);
        @(posedge vif.pclk);
        vif.psel    <= 1'b1;
        vif.penable <= 1'b0;
        vif.pwrite  <= tr.write;
        vif.paddr   <= tr.addr << 2;
        vif.pwdata  <= tr.write ? tr.data : 32'h0;

        @(posedge vif.pclk);
        vif.penable <= 1'b1;

        wait (vif.pready == 1'b1);

        if (!tr.write)
            tr.rdata = vif.prdata;

        @(posedge vif.pclk);
        vif.psel    <= 1'b0;
        vif.penable <= 1'b0;
    endtask

endclass


//======================================================================
// SEQUENCE
//======================================================================
class apb_basic_sequence extends uvm_sequence #(apb_transaction);
    `uvm_object_utils(apb_basic_sequence)

    function new(string name = "apb_basic_sequence");
        super.new(name);
    endfunction

    task body();
        apb_transaction tr;

        tr = apb_transaction::type_id::create("tr");
        start_item(tr);
        tr.addr  = 0;
        tr.data  = 32'hA5A5_A5A5;
        tr.write = 1;
        finish_item(tr);

        tr = apb_transaction::type_id::create("tr");
        start_item(tr);
        tr.addr  = 0;
        tr.write = 0;
        finish_item(tr);

        tr = apb_transaction::type_id::create("tr");
        start_item(tr);
        tr.addr  = 2;
        tr.data  = 32'hFFFF_FFFF;
        tr.write = 1;
        finish_item(tr);

        tr = apb_transaction::type_id::create("tr");
        start_item(tr);
        tr.addr  = 2;
        tr.write = 0;
        finish_item(tr);
    endtask
endclass


//======================================================================
// AGENT
//======================================================================
class apb_agent extends uvm_agent;
    `uvm_component_utils(apb_agent)

    apb_sequencer seqr;
    apb_driver    drv;
    apb_monitor   mon;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        seqr = apb_sequencer::type_id::create("seqr", this);
        drv  = apb_driver::type_id::create("drv", this);
        mon  = apb_monitor::type_id::create("mon", this);
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        drv.seq_item_port.connect(seqr.seq_item_export);
    endfunction
endclass


//======================================================================
// ENVIRONMENT
//======================================================================
class apb_env extends uvm_env;
    `uvm_component_utils(apb_env)

    apb_agent      agent;
    apb_scoreboard sb;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        agent = apb_agent::type_id::create("agent", this);
        sb    = apb_scoreboard::type_id::create("sb", this);
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        agent.mon.ap.connect(sb.analysis_export);
    endfunction
endclass


//======================================================================
// TEST
//======================================================================
class apb_basic_test extends uvm_test;
    `uvm_component_utils(apb_basic_test)

    apb_env env;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        env = apb_env::type_id::create("env", this);
    endfunction

    task run_phase(uvm_phase phase);
        apb_basic_sequence seq;
        phase.raise_objection(this);

        seq = apb_basic_sequence::type_id::create("seq");
        seq.start(env.agent.seqr);

        repeat (5) @(posedge env.agent.drv.vif.pclk);
        phase.drop_objection(this);
    endtask
endclass


//======================================================================
// TOP-LEVEL
//======================================================================
module tb_top;

    bit pclk;
    initial pclk = 0;
    always #5 pclk = ~pclk;

    apb_if intf(pclk);

    apb_slave dut (
        .pclk    (pclk),
        .presetn (intf.presetn),
        .paddr   (intf.paddr),
        .pwrite  (intf.pwrite),
        .psel    (intf.psel),
        .penable (intf.penable),
        .pwdata  (intf.pwdata),
        .prdata  (intf.prdata),
        .pready  (intf.pready)
    );

    initial begin
        $dumpfile("dump.vcd");
        $dumpvars(0, tb_top);

        uvm_config_db#(virtual apb_if)::set(null, "*", "apb_if", intf);

        intf.presetn = 0;
        intf.psel    = 0;
        intf.penable = 0;
        intf.pwrite  = 0;
        intf.paddr   = 0;
        intf.pwdata  = 0;
    end

    initial begin
        repeat (2) @(posedge pclk);
        intf.presetn = 1;
    end

    initial begin
        run_test("apb_basic_test");
    end

endmodule
