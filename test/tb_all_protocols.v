`timescale 1ns/1ps

module tb_all_protocols;

    reg  [7:0] ui_in;
    wire [7:0] uo_out;
    wire [7:0] uio_in;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;
    reg        ena;
    reg        clk;
    reg        rst_n;

    reg        ext_o0_low;
    reg        ext_data_low;
    reg        ext_data_in;
    reg        ext_re;
    reg        ext_wr_stb;
    reg  [1:0] ext_in_bus;
    reg        ext_uo_sel;

    /* verilator lint_off UNOPTFLAT */
    wire bus_o0;
    wire bus_data_out;
    pullup(bus_o0);
    pullup(bus_data_out);

    assign bus_o0       = uio_oe[0] ? uio_out[0] : 1'bz;
    assign bus_o0       = ext_o0_low ? 1'b0 : 1'bz;

    assign bus_data_out = uio_oe[1] ? uio_out[1] : 1'bz;
    assign bus_data_out = ext_data_low ? 1'b0 : 1'bz;

    assign uio_in = {ext_uo_sel, ext_in_bus, ext_wr_stb, ext_re, ext_data_in, bus_data_out, bus_o0};
    /* verilator lint_on UNOPTFLAT */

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
    always #10 clk = ~clk; // 50 MHz Tiny Tapeout reference clock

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
            rst_n        = 1'b0;
            ena          = 1'b1;
            ui_in        = 8'd0;
            ext_o0_low   = 1'b0;
            ext_data_low = 1'b0;
            ext_data_in  = 1'b1;
            ext_re       = 1'b0;
            ext_wr_stb   = 1'b0;
            ext_in_bus   = 2'b00;
            ext_uo_sel   = 1'b0;
            repeat (4) @(posedge clk);
            @(negedge clk);
            rst_n = 1'b1;

            for (idx = 0; idx < prog_lengths[prog_idx]; idx = idx + 1) begin
                word = prog_streams[prog_idx][idx];
                @(negedge clk);
                ext_in_bus = word[9:8];
                ui_in      = word[7:0];
                ext_wr_stb = 1'b1;
                @(posedge clk);
                @(negedge clk);
                ext_wr_stb = 1'b0;
            end
            @(negedge clk);
            ext_in_bus = 2'b00;
            ui_in      = 8'd0;
        end
    endtask

    // =========================================================================
    // TEST 1: UART TX (two bytes: 0xA3 and 0x5D via external ui_in loader)
    // =========================================================================
    task test_uart_tx_byte;
        input [7:0] tx_byte;
        reg [7:0] rx_cap;
        reg       start_b, stop_b;
        integer   k;
        begin
            ui_in = rev8(tx_byte);
            @(posedge clk);
            ext_in_bus = 2'b01; // EXTIN[0] = 1
            wait (bus_data_out == 1'b0);
            ext_in_bus = 2'b00;
            repeat (128) @(posedge clk);
            start_b = bus_data_out;
            for (k = 0; k < 8; k = k + 1) begin
                repeat (256) @(posedge clk);
                rx_cap[k] = bus_data_out;
            end
            repeat (256) @(posedge clk);
            stop_b = bus_data_out;
            repeat (64) @(posedge clk);

            if (start_b === 1'b0 && rx_cap === tx_byte && stop_b === 1'b1) begin
                $display("  PASS UART TX: Start=%b Byte=0x%02h Stop=%b", start_b, rx_cap, stop_b);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL UART TX: Start=%b Got=0x%02h (Exp=0x%02h) Stop=%b",
                         start_b, rx_cap, tx_byte, stop_b);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    task test_uart_tx;
        begin
            $display("=== Test 1: UART TX (Pin-Loaded, 8N1, Multi-Byte) ===");
            reset_and_load(PROG_UART_TX);
            ext_re = 1'b1;
            @(posedge clk);
            test_uart_tx_byte(8'hA3);
            test_uart_tx_byte(8'h5D);
        end
    endtask

    // =========================================================================
    // TEST 2: UART RX (DATA_IN only, glitch reject + 0xB4 & 0xE7 via UO_SEL=1)
    // =========================================================================
    task test_uart_rx_byte;
        input [7:0] stim_byte;
        reg [7:0] rx_dec;
        reg [7:0] sr_raw;
        integer   k;
        begin
            ext_data_in = 1'b0;
            repeat (256) @(posedge clk);
            for (k = 0; k < 8; k = k + 1) begin
                ext_data_in = stim_byte[k];
                repeat (256) @(posedge clk);
            end
            ext_data_in = 1'b1;
            wait (uo_out[0] == 1'b1); // Wait O1=1 DONE
            read_shift_reg(sr_raw);
            rx_dec = rev8(sr_raw);
            wait (uo_out[0] == 1'b0); // Wait return to S0 IDLE
            if (rx_dec === stim_byte) begin
                $display("  PASS UART RX: captured 0x%02h via UO_SEL=1 (raw SR=%b)", rx_dec, sr_raw);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL UART RX: expected 0x%02h got 0x%02h", stim_byte, rx_dec);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    task test_uart_rx;
        begin
            $display("=== Test 2: UART RX (Glitch Reject + 0xB4, 0xE7 via UO_SEL) ===");
            reset_and_load(PROG_UART_RX);
            ext_data_in = 1'b1;
            ext_re      = 1'b1;
            repeat (10) @(posedge clk);

            // Narrow 20-clock start glitch -> must be rejected at half-bit verify
            ext_data_in = 1'b0;
            repeat (20) @(posedge clk);
            ext_data_in = 1'b1;
            repeat (150) @(posedge clk);

            test_uart_rx_byte(8'hB4);
            test_uart_rx_byte(8'hE7);
        end
    endtask

    // =========================================================================
    // TEST 3: SPI Master Mode 0 (MOSI=0xD6, MISO=0x3C)
    // =========================================================================
    task test_spi_master;
        reg [7:0] slave_tx, slave_rx, master_rx;
        integer   sbit;
        begin
            $display("=== Test 3: SPI Master Mode 0 (MOSI=0xD6, MISO=0x3C) ===");
            reset_and_load(PROG_SPI_MASTER);
            ui_in    = 8'hD6;
            slave_tx = 8'h3C;
            slave_rx = 8'h00;
            ext_re   = 1'b1;
            @(posedge clk);
            ext_in_bus = 2'b01; // EXTIN[0] = 1

            wait (uo_out[0] == 1'b0); // CS_n active low
            ext_in_bus = 2'b00;
            for (sbit = 7; sbit >= 0; sbit = sbit - 1) begin
                ext_data_in = slave_tx[sbit];
                @(posedge bus_o0);
                slave_rx[sbit] = bus_data_out;
                @(negedge bus_o0);
            end
            wait (uo_out[0] == 1'b1); // CS_n high
            @(posedge clk);
            read_shift_reg(master_rx);

            if (slave_rx === 8'hD6 && master_rx === 8'h3C) begin
                $display("  PASS SPI Master: Slave got 0x%02h, Master got 0x%02h via uo_out",
                         slave_rx, master_rx);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL SPI Master: Slave=0x%02h Master=0x%02h", slave_rx, master_rx);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    // =========================================================================
    // TEST 4: I2C Master Open-Drain (Addr 0xA0 -> ACK -> Stretch -> 0x55 -> ACK -> STOP)
    // =========================================================================
    task test_i2c_master;
        reg [7:0] addr_rx, data_rx;
        reg       start_ok, stop_ok;
        integer   ibit;
        begin
            $display("=== Test 4: I2C Master Open-Drain w/ Native O0 Clock Stretch ===");
            reset_and_load(PROG_I2C_MASTER);
            ui_in   = 8'hA0;
            addr_rx = 8'h00;
            data_rx = 8'h00;
            ext_re  = 1'b1;
            @(posedge clk);
            ext_in_bus = 2'b01;

            @(negedge bus_data_out);
            ext_in_bus = 2'b00;
            start_ok = (bus_o0 === 1'b1);
            for (ibit = 7; ibit >= 0; ibit = ibit - 1) begin
                @(posedge bus_o0);
                addr_rx[ibit] = bus_data_out;
            end
            @(negedge bus_o0);
            ext_data_low = 1'b1; // ACK1
            @(posedge bus_o0);
            @(negedge bus_o0);
            ext_data_low = 1'b0;
            ui_in        = 8'h55; // Present Byte 2

            for (ibit = 7; ibit >= 0; ibit = ibit - 1) begin
                if (ibit == 7) begin
                    wait (uo_out[1] == 1'b1); // State 8 (load Byte 2; may already be 1)
                    wait (uo_out[1] == 1'b0); // Entered State 9 (SCL=0)
                    ext_o0_low = 1'b1;    // Stretch SCL low!
                    repeat (20) @(posedge clk);
                    if (bus_o0 !== 1'b0) begin
                        $display("  FAIL I2C Stretch: bus_o0 rose while stretched!");
                        fail_cnt = fail_cnt + 1;
                    end
                    ext_o0_low = 1'b0;    // Release SCL
                    #1;
                    data_rx[ibit] = bus_data_out;
                end else begin
                    @(posedge bus_o0);
                    data_rx[ibit] = bus_data_out;
                end
            end
            @(negedge bus_o0);
            ext_data_low = 1'b1; // ACK2
            @(posedge bus_o0);
            @(negedge bus_o0);
            ext_data_low = 1'b0;

            @(posedge bus_data_out);
            stop_ok = (bus_o0 === 1'b1) && (uo_out[0] === 1'b1);
            if (start_ok && addr_rx === 8'hA0 && data_rx === 8'h55 && stop_ok) begin
                $display("  PASS I2C Master: Addr=0x%02h Data=0x%02h (Stretch + ACK1/2 + STOP)",
                         addr_rx, data_rx);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL I2C Master: start=%b addr=0x%02h data=0x%02h stop=%b O1=%b",
                         start_ok, addr_rx, data_rx, stop_ok, uo_out[0]);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    // =========================================================================
    // TEST 5: 1-Wire Write (0x6B) + Read (0x9C) on open-drain uio[1]
    // =========================================================================
    task test_onewire;
        reg [7:0] ow_wr_cap, ow_slave_tx, ow_rd_cap, sr_raw;
        integer   obit;
        begin
            $display("=== Test 5: 1-Wire Write (0x6B) + Read (0x9C) ===");
            reset_and_load(PROG_ONEWIRE);
            ui_in       = rev8(8'h6B);
            ow_wr_cap   = 8'h00;
            ow_slave_tx = 8'h9C;
            ext_re      = 1'b1;
            @(posedge clk);
            ext_in_bus  = 2'b01;

            for (obit = 0; obit < 8; obit = obit + 1) begin
                @(negedge bus_data_out);
                ext_in_bus = 2'b00;
                repeat (10) @(posedge clk);
                ow_wr_cap[obit] = bus_data_out;
                wait (bus_data_out == 1'b1);
            end

            wait (uo_out[1] == 1'b1); // O2 read phase
            for (obit = 0; obit < 8; obit = obit + 1) begin
                @(negedge bus_data_out);
                if (ow_slave_tx[obit] == 1'b0) begin
                    ext_data_low = 1'b1;
                    repeat (21) @(posedge clk);
                    ext_data_low = 1'b0;
                end else begin
                    wait (bus_data_out == 1'b1);
                end
            end

            wait (uo_out[0] == 1'b1); // O1 DONE
            read_shift_reg(sr_raw);
            ow_rd_cap = rev8(sr_raw);
            if (ow_wr_cap === 8'h6B && ow_rd_cap === 8'h9C) begin
                $display("  PASS 1-Wire: Write=0x%02h Read=0x%02h via uo_out", ow_wr_cap, ow_rd_cap);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL 1-Wire: Write=0x%02h Read=0x%02h", ow_wr_cap, ow_rd_cap);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    // =========================================================================
    // TEST 6: PS/2 11-bit Frame (0x1C 'A', Odd Parity=0)
    // =========================================================================
    task test_ps2;
        reg [10:0] ps2_frame;
        integer    pbit;
        begin
            $display("=== Test 6: PS/2 11-bit Frame (0x1C 'A', Odd Parity=0) ===");
            reset_and_load(PROG_PS2);
            ui_in  = rev8(8'h1C);
            ext_re = 1'b1;
            @(posedge clk);
            ext_in_bus = 2'b01;

            for (pbit = 0; pbit < 11; pbit = pbit + 1) begin
                @(negedge bus_o0);
                ext_in_bus      = 2'b00;
                ps2_frame[pbit] = bus_data_out;
            end
            wait (uo_out[0] == 1'b1);

            if (ps2_frame[0] === 1'b0 && ps2_frame[8:1] === 8'h1C &&
                ps2_frame[9] === 1'b0 && ps2_frame[10] === 1'b1) begin
                $display("  PASS PS/2: Start=%b Data=0x%02h Parity=%b Stop=%b",
                         ps2_frame[0], ps2_frame[8:1], ps2_frame[9], ps2_frame[10]);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL PS/2: frame=%b", ps2_frame);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    // =========================================================================
    // TEST 7: SWD Half-Duplex (Hdr 0xA5 + Turnaround + 3-bit ACK 3'b001)
    // =========================================================================
    task test_swd;
        reg [7:0] swd_hdr, sr_raw;
        reg [2:0] swd_ack_tx, swd_ack_cap;
        integer   wbit;
        begin
            $display("=== Test 7: SWD Half-Duplex (Hdr 0xA5 + Trn + 3-bit ACK) ===");
            reset_and_load(PROG_SWD);
            ui_in      = rev8(8'hA5);
            swd_hdr    = 8'h00;
            swd_ack_tx = 3'b001;
            ext_re     = 1'b1;
            @(posedge clk);
            ext_in_bus = 2'b01;

            for (wbit = 0; wbit < 8; wbit = wbit + 1) begin
                @(posedge bus_o0);
                ext_in_bus    = 2'b00;
                swd_hdr[wbit] = bus_data_out;
            end
            @(posedge bus_o0); // Turnaround clock
            for (wbit = 0; wbit < 3; wbit = wbit + 1) begin
                @(negedge bus_o0);
                ext_data_low = (swd_ack_tx[wbit] == 1'b0);
                @(posedge bus_o0);
            end
            @(negedge bus_o0);
            ext_data_low = 1'b0;

            wait (uo_out[0] == 1'b1);
            read_shift_reg(sr_raw);
            swd_ack_cap = {sr_raw[0], sr_raw[1], sr_raw[2]};
            if (swd_hdr === 8'hA5 && swd_ack_cap === 3'b001) begin
                $display("  PASS SWD: Header=0x%02h Slave_ACK=%b via uo_out", swd_hdr, swd_ack_cap);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL SWD: Header=0x%02h ACK=%b", swd_hdr, swd_ack_cap);
                fail_cnt = fail_cnt + 1;
            end
        end
    endtask

    // =========================================================================
    // TEST 8: JTAG Master (TDI=0xCA -> TDO=0x53 through IEEE 1149.1 TAP FSM)
    // =========================================================================
    task test_jtag;
        reg [3:0] tap_state;
        reg [7:0] tap_dr, master_tdo;
        integer   jclk;
        begin
            $display("=== Test 8: JTAG Master (TDI=0xCA -> TDO=0x53) ===");
            reset_and_load(PROG_JTAG);
            ui_in       = 8'hCA;
            tap_state   = 4'd0;
            tap_dr      = 8'h53;
            ext_data_in = tap_dr[7];
            ext_re      = 1'b1;
            @(posedge clk);
            ext_in_bus  = 2'b01;

            for (jclk = 0; jclk < 14; jclk = jclk + 1) begin
                @(posedge bus_o0);
                ext_in_bus = 2'b00;
                case (tap_state)
                    4'd0: tap_state = uo_out[0] ? 4'd0 : 4'd1;
                    4'd1: tap_state = uo_out[0] ? 4'd2 : 4'd1;
                    4'd2: tap_state = uo_out[0] ? 4'd0 : 4'd3;
                    4'd3: tap_state = uo_out[0] ? 4'd5 : 4'd4;
                    4'd4: begin
                        tap_dr    = {tap_dr[6:0], bus_data_out};
                        tap_state = uo_out[0] ? 4'd5 : 4'd4;
                    end
                    4'd5: tap_state = uo_out[0] ? 4'd6 : 4'd4;
                    4'd6: tap_state = uo_out[0] ? 4'd2 : 4'd1;
                    default: tap_state = 4'd0;
                endcase
                @(negedge bus_o0);
                ext_data_in = tap_dr[7];
            end

            wait (uo_out[1] == 1'b1); // O2 DONE
            read_shift_reg(master_tdo);
            if (tap_state === 4'd1 && tap_dr === 8'hCA && master_tdo === 8'h53) begin
                $display("  PASS JTAG: TAP=RTI, Slave_DR=0x%02h, Master_TDO=0x%02h via uo_out",
                         tap_dr, master_tdo);
                pass_cnt = pass_cnt + 1;
            end else begin
                $display("  FAIL JTAG: state=%0d DR=0x%02h TDO=0x%02h",
                         tap_state, tap_dr, master_tdo);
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
        test_spi_master();
        test_i2c_master();
        test_onewire();
        test_ps2();
        test_swd();
        test_jtag();

        $display("================================================");
        $display("SUMMARY: %0d CHECKS PASSED, %0d FAILED", pass_cnt, fail_cnt);
        $display("================================================");
        if (fail_cnt != 0) $fatal(1, "Simulation failed");
        $finish;
    end

endmodule
