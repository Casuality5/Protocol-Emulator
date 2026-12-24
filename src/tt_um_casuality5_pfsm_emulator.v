module tt_um_casuality5_pfsm_emulator (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);

    wire o0_oe;
    wire serial_oe;
    wire _unused = &{ena, uio_in[0], 1'b0};

    assign uio_out = 8'b00000000;
    assign uio_oe  = {6'b000000, serial_oe, o0_oe};

    Emulator core (
        .clk           (clk),
        .rst           (rst_n),
        .read_enable   (uio_in[3]),
        .wr_stb        (uio_in[4]),
        .sel           (uio_in[6:5]),
        .serial_in     (uio_in[2]),
        .serial_bus_in (uio_in[1]),
        .uo_sel        (uio_in[7]),
        .ui_in         (ui_in),
        .uo_out        (uo_out),
        .o0_oe         (o0_oe),
        .serial_oe     (serial_oe)
    );

endmodule
