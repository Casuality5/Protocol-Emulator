`timescale 1ns/1ps

module tb_all_protocols;

    reg  [7:0] ui_in;
    wire [7:0] uo_out;
    /* verilator lint_off UNOPTFLAT */
    wire [7:0] uio_in;
    /* verilator lint_on UNOPTFLAT */
    wire [7:0] uio_out;
    wire [7:0] uio_oe;
    reg        ena;
    reg        clk;
    reg        rst_n;

    reg        ext_o0_low;
    reg        ext_data_low;
    reg        ext_serial_in;
    reg        ext_re;
    reg        ext_wr_stb;
    reg  [1:0] ext_sel;
    reg        ext_uo_sel;

    wire bus_o0;
    wire bus_serial_out;
    pullup(bus_o0);
    pullup(bus_serial_out);

    assign bus_o0         = ext_o0_low   ? 1'b0 : (uio_oe[0] ? uio_out[0] : 1'bz);
    assign bus_serial_out = ext_data_low ? 1'b0 : (uio_oe[1] ? uio_out[1] : 1'bz);
    assign uio_in         = {ext_uo_sel, ext_sel, ext_wr_stb, ext_re, ext_serial_in, bus_serial_out, bus_o0};

    tt_um_casuality5_pfsm_emulator dut (
        .ui_in  (ui_in),
        .uo_out (uo_out),
        .uio_in (uio_in),
        .uio_out(uio_out),
        .uio_oe (uio_oe),
        .ena    (ena),
        .clk    (clk),
        .rst_n  (rst_n)
    );

    initial clk = 1'b0;
    always #10 clk = ~clk;

    `include "generated_programs.vh"

    integer pass_cnt;
    integer fail_cnt;

    function [7:0] rev8;
        input [7:0] v;
        begin
            rev8 = {v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7]};
        end
    endfunction

    task read_shift_reg;
        output [7:0] sr_val;
        begin
            ext_uo_sel = 1'b1;
            #1;
            sr_val = uo_out;
            ext_uo_sel = 1'b0;
            #1;
        end
    endtask

    task reset_and_load;
        input integer prog_idx;
        integer idx;
        reg [9:0] word;
        begin
            @(negedge clk);
            rst_n         = 1'b0;
            ena           = 1'b1;
            ui_in         = 8'd0;
            ext_o0_low    = 1'b0;
            ext_data_low  = 1'b0;
            ext_serial_in = 1'b0;
            ext_re        = 1'b0;
            ext_wr_stb    = 1'b0;
            ext_sel       = 2'b00;
            ext_uo_sel    = 1'b0;
            repeat (4) @(posedge clk);
            @(negedge clk);
            rst_n = 1'b1;

            for (idx = 0; idx < prog_lengths[prog_idx]; idx = idx + 1) begin
                word = prog_streams[prog_idx][idx];
                @(negedge clk);
                ext_sel    = word[9:8];
                ui_in      = word[7:0];
                ext_wr_stb = 1'b1;
                @(posedge clk);
                @(negedge clk);
                ext_wr_stb = 1'b0;
            end
            @(negedge clk);
            ext_sel = 2'b00;
            ui_in   = 8'd0;
        end
    endtask

    task test_uart_tx;
        reg [7:0] cap;
        reg       start_b, stop_b;
        integer   k;
        begin
            $display("=== Test 1: UART TX (0xA3) ===");
            reset_and_load(PROG_UART_TX);
            ui_in  = rev8(8'hA3);
            ext_re = 1'b1;
            @(posedge clk);
            ext_serial_in = 1'b1;
            wait (bus_serial_out == 1'b0);
            ext_serial_in = 1'b0;
            repeat (128) @(posedge clk);
            start_b = bus_serial_out;
            for (k = 0; k < 8; k = k + 1) begin
                repeat (256) @(posedge clk);
                cap[k] = bus_serial_out;
            end
            repeat (256) @(posedge clk);
            stop_b = bus_serial_out;

            if (start_b === 1'b0 && cap === 8'hA3 && stop_b === 1'b1) begin
                $display("  PASS UART TX: Start=%b Byte=0x%02h Stop=%b", start_b, cap, stop_b);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL UART TX: Start=%b Byte=0x%02h Stop=%b", start_b, cap, stop_b);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    task test_uart_rx;
        reg [7:0] stim, dec, sr_cap;
        integer   k;
        begin
            $display("=== Test 2: UART RX (0xB4) ===");
            reset_and_load(PROG_UART_RX);
            ext_serial_in = 1'b1;
            ext_re        = 1'b1;
            repeat (10) @(posedge clk);

            stim          = 8'hB4;
            ext_serial_in = 1'b0;
            repeat (256) @(posedge clk);
            for (k = 0; k < 8; k = k + 1) begin
                ext_serial_in = stim[k];
                repeat (256) @(posedge clk);
            end
            ext_serial_in = 1'b1;

            wait (bus_o0 == 1'b0);
            read_shift_reg(sr_cap);
            dec = rev8(sr_cap);
            if (dec === 8'hB4) begin
                $display("  PASS UART RX: captured 0x%02h", dec);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL UART RX: got 0x%02h", dec);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    task test_i2c_master;
        reg [7:0] addr_rx, data_rx;
        reg       start_ok, stop_ok;
        integer   ibit;
        begin
            $display("=== Test 3: I2C Master Open-Drain (0xA0 -> ACK -> 0x55 -> ACK -> STOP) ===");
            reset_and_load(PROG_I2C_MASTER);
            ui_in  = 8'hA0;
            ext_re = 1'b1;
            @(posedge clk);
            ext_serial_in = 1'b1;

            @(negedge bus_serial_out);
            ext_serial_in = 1'b0;
            start_ok      = (bus_o0 === 1'b1);
            for (ibit = 7; ibit >= 0; ibit = ibit - 1) begin
                @(posedge bus_o0);
                addr_rx[ibit] = bus_serial_out;
            end
            @(negedge bus_o0);
            ext_data_low = 1'b1;
            @(posedge bus_o0);
            @(negedge bus_o0);
            ext_data_low = 1'b0;
            ui_in        = 8'h55;

            for (ibit = 7; ibit >= 0; ibit = ibit - 1) begin
                @(posedge bus_o0);
                data_rx[ibit] = bus_serial_out;
            end
            @(negedge bus_o0);
            ext_data_low = 1'b1;
            @(posedge bus_o0);
            @(negedge bus_o0);
            ext_data_low = 1'b0;

            @(posedge bus_serial_out);
            stop_ok = (bus_o0 === 1'b1);
            if (start_ok && addr_rx === 8'hA0 && data_rx === 8'h55 && stop_ok) begin
                $display("  PASS I2C Master: Addr=0x%02h Data=0x%02h (ACK1/2 + STOP)", addr_rx, data_rx);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL I2C Master: start=%b addr=0x%02h data=0x%02h stop=%b",
                         start_ok, addr_rx, data_rx, stop_ok);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    task test_onewire;
        reg [7:0] wr_cap, slv_tx, rd_cap, sr_cap;
        integer   obit;
        begin
            $display("=== Test 4: 1-Wire Write (0x6B) + Read (0x9C) ===");
            reset_and_load(PROG_ONEWIRE);
            ui_in  = rev8(8'h6B);
            wr_cap = 8'h00;
            slv_tx = 8'h9C;
            ext_re = 1'b1;
            @(posedge clk);
            ext_serial_in = 1'b1;

            for (obit = 0; obit < 8; obit = obit + 1) begin
                @(negedge bus_serial_out);
                ext_serial_in = 1'b0;
                repeat (10) @(posedge clk);
                wr_cap[obit]  = bus_serial_out;
                wait (bus_serial_out == 1'b1);
            end

            wait (bus_o0 == 1'b0);
            for (obit = 0; obit < 8; obit = obit + 1) begin
                @(negedge bus_serial_out);
                if (slv_tx[obit] == 1'b0) begin
                    ext_data_low = 1'b1;
                    repeat (21) @(posedge clk);
                    ext_data_low = 1'b0;
                end else begin
                    wait (bus_serial_out == 1'b1);
                end
            end

            wait (bus_o0 == 1'b0);
            read_shift_reg(sr_cap);
            rd_cap = rev8(sr_cap);
            if (wr_cap === 8'h6B && rd_cap === 8'h9C) begin
                $display("  PASS 1-Wire: Write=0x%02h Read=0x%02h", wr_cap, rd_cap);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL 1-Wire: Write=0x%02h Read=0x%02h", wr_cap, rd_cap);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    task test_ps2;
        reg [10:0] frame;
        integer    pbit;
        begin
            $display("=== Test 5: PS/2 11-bit Frame (0x1C, Odd Parity=0) ===");
            reset_and_load(PROG_PS2);
            ui_in  = rev8(8'h1C);
            ext_re = 1'b1;
            @(posedge clk);
            ext_serial_in = 1'b1;

            for (pbit = 0; pbit < 11; pbit = pbit + 1) begin
                @(negedge bus_o0);
                ext_serial_in = 1'b0;
                frame[pbit]   = bus_serial_out;
            end

            if (frame[0] === 1'b0 && frame[8:1] === 8'h1C && frame[9] === 1'b0 && frame[10] === 1'b1) begin
                $display("  PASS PS/2: Start=%b Data=0x%02h Parity=%b Stop=%b",
                         frame[0], frame[8:1], frame[9], frame[10]);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL PS/2: frame=%b", frame);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    task test_swd;
        reg [7:0] hdr, sr_cap;
        reg [2:0] ack_tx, ack_cap;
        integer   wbit;
        begin
            $display("=== Test 6: SWD Half-Duplex (Hdr 0xA5 + Trn + 3-bit ACK) ===");
            reset_and_load(PROG_SWD);
            ui_in  = rev8(8'hA5);
            hdr    = 8'h00;
            ack_tx = 3'b001;
            ext_re = 1'b1;
            @(posedge clk);
            ext_serial_in = 1'b1;

            for (wbit = 0; wbit < 8; wbit = wbit + 1) begin
                @(posedge bus_o0);
                ext_serial_in = 1'b0;
                hdr[wbit]     = bus_serial_out;
            end
            @(posedge bus_o0);
            for (wbit = 0; wbit < 3; wbit = wbit + 1) begin
                @(negedge bus_o0);
                ext_data_low = (ack_tx[wbit] == 1'b0);
                @(posedge bus_o0);
            end
            @(negedge bus_o0);
            ext_data_low = 1'b0;
            repeat (8) @(posedge clk);

            read_shift_reg(sr_cap);
            ack_cap = {sr_cap[0], sr_cap[1], sr_cap[2]};
            if (hdr === 8'hA5 && ack_cap === 3'b001) begin
                $display("  PASS SWD: Header=0x%02h Slave_ACK=%b", hdr, ack_cap);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL SWD: Header=0x%02h ACK=%b", hdr, ack_cap);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    task test_spi_master;
        reg [7:0] slave_tx, slave_rx, sr_cap;
        integer   sbit;
        begin
            $display("=== Test 7: SPI Master Mode 0 (MOSI=0xD6, MISO=0x3C) ===");
            reset_and_load(PROG_SPI_MASTER);
            ui_in    = 8'hD6;
            slave_tx = 8'h3C;
            slave_rx = 8'h00;
            ext_re   = 1'b1;
            @(posedge clk);
            ext_serial_in = 1'b1;

            wait (uo_out[0] == 1'b0);
            ext_serial_in = 1'b0;
            for (sbit = 7; sbit >= 0; sbit = sbit - 1) begin
                ext_serial_in = slave_tx[sbit];
                @(posedge bus_o0);
                slave_rx[sbit] = bus_serial_out;
                @(negedge bus_o0);
            end
            wait (uo_out[0] == 1'b1);
            @(posedge clk);

            read_shift_reg(sr_cap);
            if (slave_rx === 8'hD6 && sr_cap === 8'h3C) begin
                $display("  PASS SPI Master: Slave got 0x%02h, Master got 0x%02h", slave_rx, sr_cap);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL SPI Master: Slave=0x%02h Master=0x%02h", slave_rx, sr_cap);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    task test_jtag;
        reg [3:0] tap_state;
        reg [7:0] tap_dr, sr_cap;
        integer   jclk;
        begin
            $display("=== Test 8: JTAG Master (TDI=0xCA -> TDO=0x53) ===");
            reset_and_load(PROG_JTAG);
            ui_in     = 8'hCA;
            tap_state = 4'd0;
            tap_dr    = 8'h53;
            ext_re    = 1'b1;
            @(posedge clk);
            ext_serial_in = 1'b1;

            for (jclk = 0; jclk < 14; jclk = jclk + 1) begin
                @(posedge bus_o0);
                ext_serial_in = tap_dr[7];
                case (tap_state)
                    4'd0: tap_state = uo_out[0] ? 4'd0 : 4'd1;
                    4'd1: tap_state = uo_out[0] ? 4'd2 : 4'd1;
                    4'd2: tap_state = uo_out[0] ? 4'd0 : 4'd3;
                    4'd3: tap_state = uo_out[0] ? 4'd5 : 4'd4;
                    4'd4: begin
                        tap_dr    = {tap_dr[6:0], bus_serial_out};
                        tap_state = uo_out[0] ? 4'd5 : 4'd4;
                    end
                    4'd5: tap_state = uo_out[0] ? 4'd6 : 4'd4;
                    4'd6: tap_state = uo_out[0] ? 4'd2 : 4'd1;
                    default: tap_state = 4'd0;
                endcase
                @(negedge bus_o0);
                ext_serial_in = tap_dr[7];
            end

            wait (uo_out[1] == 1'b1);
            read_shift_reg(sr_cap);
            if (tap_state === 4'd1 && tap_dr === 8'hCA && sr_cap === 8'h53) begin
                $display("  PASS JTAG: TAP=RTI, Slave_DR=0x%02h, Master_TDO=0x%02h",
                         tap_dr, sr_cap);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL JTAG: state=%0d DR=0x%02h TDO=0x%02h",
                         tap_state, tap_dr, sr_cap);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    task wr_cmd;
        input [1:0] cmd_sel;
        input [7:0] cmd_data;
        begin
            @(negedge clk);
            ext_sel    = cmd_sel;
            ui_in      = cmd_data;
            ext_wr_stb = 1'b1;
            @(posedge clk);
            @(negedge clk);
            ext_wr_stb = 1'b0;
        end
    endtask

    task test_addr_jump_and_write_protect;
        reg [1:0] uo_before;
        reg [1:0] uo_after_rst;
        reg [7:0] sr_cap;
        integer   q;
        begin
            $display("=== Test 9: Partial Reprogram (sel=2'b00), Write Protect & Reset ===");
            @(negedge clk);
            rst_n         = 1'b0;
            ena           = 1'b1;
            ui_in         = 8'd0;
            ext_o0_low    = 1'b0;
            ext_data_low  = 1'b0;
            ext_serial_in = 1'b0;
            ext_re        = 1'b0;
            ext_wr_stb    = 1'b0;
            ext_sel       = 2'b00;
            ext_uo_sel    = 1'b0;
            repeat (4) @(posedge clk);
            @(negedge clk);
            rst_n = 1'b1;

            for (q = 0; q < 4; q = q + 1) begin
                wr_cmd(2'b00, q[1:0] * 8'd64);
                wr_cmd(2'b01, q[0] ? 8'd1 : 8'd0);
                wr_cmd(2'b01, 8'd3);
                wr_cmd(2'b01, 8'd2);
                wr_cmd(2'b01, 8'd3);
            end
            wr_cmd(2'b00, 8'd0);
            wr_cmd(2'b10, 8'hC9); wr_cmd(2'b11, 8'h00);
            wr_cmd(2'b10, 8'hE0); wr_cmd(2'b11, 8'h00);
            wr_cmd(2'b10, 8'hC0); wr_cmd(2'b11, 8'h00);
            wr_cmd(2'b10, 8'hC1); wr_cmd(2'b11, 8'h01);

            wr_cmd(2'b00, 8'h01); wr_cmd(2'b01, 8'd2);
            wr_cmd(2'b00, 8'h41); wr_cmd(2'b01, 8'd2);
            wr_cmd(2'b00, 8'h81); wr_cmd(2'b01, 8'd2);
            wr_cmd(2'b00, 8'hC1); wr_cmd(2'b01, 8'd2);
            wr_cmd(2'b00, 8'd2);
            wr_cmd(2'b10, 8'hC1); wr_cmd(2'b11, 8'h02);

            @(negedge clk);
            ext_sel = 2'b00;
            ui_in   = 8'h5A;
            ext_re  = 1'b1;
            @(posedge clk);
            ext_serial_in = 1'b1;
            repeat (4) @(posedge clk);
            #1;
            uo_before = uo_out[1:0];
            read_shift_reg(sr_cap);

            ext_sel    = 2'b11;
            ui_in      = 8'h00;
            ext_wr_stb = 1'b1;
            repeat (3) @(posedge clk);
            ext_wr_stb = 1'b0;
            #1;

            ext_re = 1'b0;
            @(negedge clk);
            rst_n = 1'b0;
            repeat (2) @(posedge clk);
            @(negedge clk);
            rst_n  = 1'b1;
            ext_re = 1'b1;
            #1;
            uo_after_rst = uo_out[1:0];

            if (uo_before === 2'b10 && sr_cap === 8'h5A &&
                uo_out[1:0] === 2'b00 && uo_after_rst === 2'b00) begin
                $display("  PASS Reprogram/Protect/Reset: uo=%b SR=0x%02h after_rst=%b",
                         uo_before, sr_cap, uo_after_rst);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL Reprogram/Protect/Reset: uo=%b SR=0x%02h after_rst=%b",
                         uo_before, sr_cap, uo_after_rst);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    initial begin
        pass_cnt = 0;
        fail_cnt = 0;
        init_compiled_programs();

        $dumpfile("tt_pfsm_all.vcd");
        $dumpvars(0, tb_all_protocols);

        test_uart_tx();
        test_uart_rx();
        test_i2c_master();
        test_onewire();
        test_ps2();
        test_swd();
        test_spi_master();
        test_jtag();
        test_addr_jump_and_write_protect();

        $display("================================================");
        $display("SUMMARY: %0d CHECKS PASSED, %0d FAILED", pass_cnt, fail_cnt);
        $display("================================================");
        if (fail_cnt != 0) $fatal(1, "Simulation failed");
        $finish;
    end

endmodule
