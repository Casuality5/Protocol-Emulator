`default_nettype none
/* verilator lint_off DECLFILENAME */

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

    reg [5:0]  STATERAM  [0:127];
    reg [15:0] OUTPUTRAM [0:63];
    reg [5:0]  CURRENT_STATE;
    reg [7:0]  SHIFT_REG;
    reg [6:0]  ADDR_REG;
    reg        WR_STB_D;
    integer    i;

    reg        TICK;
    reg [7:0]  BAUD_TICK;
    wire       BAUD_TICK_CARRY = &BAUD_TICK;

    reg [3:0]  HALF_BAUD_TICK;
    wire       HALF_BAUD_TICK_CARRY = &HALF_BAUD_TICK;

    reg [1:0]  SHORT;
    wire       SHORT_CARRY = &SHORT;

    reg [2:0]  BIT_CNT;
    wire       BIT_CNT_CARRY = &BIT_CNT;

    wire       re_i      = uio_in[3];
    wire       wr_stb_i  = uio_in[4];
    wire       wr_pulse  = wr_stb_i & ~WR_STB_D;
    wire [1:0] demux_sel = uio_in[6:5];

    wire [15:0] OUTPUTRAM_OUT = re_i ? OUTPUTRAM[CURRENT_STATE] : 16'd0;
    wire [1:0]  BAUD_SEL      = OUTPUTRAM_OUT[15:14];
    wire        LOAD          = OUTPUTRAM_OUT[13];
    wire        SHIFT_ENABLE  = OUTPUTRAM_OUT[12];
    wire        O11           = OUTPUTRAM_OUT[11];
    wire        O10           = OUTPUTRAM_OUT[10];
    wire        O9            = OUTPUTRAM_OUT[9];
    wire [2:0]  COND_SEL      = OUTPUTRAM_OUT[8:6];
    wire        PUSH_PULL_EN  = OUTPUTRAM_OUT[5];
    wire        O0_DRV        = OUTPUTRAM_OUT[0];

    wire        SR_DATA_IN    = O9  ? uio_in[1]    : uio_in[2];
    wire        DATA_MUX_OUT  = O10 ? SHIFT_REG[7] : O11;

    reg SELECTED_COND;
    always @(*) begin
        case (COND_SEL)
            3'd0: SELECTED_COND = BIT_CNT_CARRY;
            3'd1: SELECTED_COND = uio_in[5];
            3'd2: SELECTED_COND = uio_in[6];
            3'd3: SELECTED_COND = uio_in[2];
            3'd4: SELECTED_COND = uio_in[1];
            3'd5: SELECTED_COND = uio_in[0];
            3'd6: SELECTED_COND = SHIFT_REG[7];
            3'd7: SELECTED_COND = 1'b0;
            default: SELECTED_COND = 1'b0;
        endcase
    end

    wire [6:0] STATE_ADDR = {SELECTED_COND, CURRENT_STATE};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < 128; i = i + 1) begin
                STATERAM[i] <= 6'd0;
            end
            for (i = 0; i < 64; i = i + 1) begin
                OUTPUTRAM[i] <= 16'd0;
            end
            BAUD_TICK      <= 8'd0;
            HALF_BAUD_TICK <= 4'd0;
            SHORT          <= 2'd0;
            BIT_CNT        <= 3'd0;
            CURRENT_STATE  <= 6'd0;
            SHIFT_REG      <= 8'd0;
            ADDR_REG       <= 7'd0;
            WR_STB_D       <= 1'b0;
        end else begin
            WR_STB_D <= wr_stb_i;

            if (!re_i) begin
                BAUD_TICK      <= 8'd0;
                HALF_BAUD_TICK <= 4'd0;
                SHORT          <= 2'd0;
                BIT_CNT        <= 3'd0;
                CURRENT_STATE  <= 6'd0;

                if (wr_pulse) begin
                    case (demux_sel)
                        2'b00: ADDR_REG <= ui_in[6:0];
                        2'b01: begin
                            STATERAM[ADDR_REG] <= ui_in[5:0];
                            ADDR_REG <= ADDR_REG + 7'd1;
                        end
                        2'b10: OUTPUTRAM[ADDR_REG[5:0]][7:0]  <= ui_in;
                        2'b11: begin
                            OUTPUTRAM[ADDR_REG[5:0]][15:8] <= ui_in;
                            ADDR_REG <= ADDR_REG + 7'd1;
                        end
                    endcase
                end
            end else begin
                if (LOAD) begin
                    BIT_CNT <= 3'd0;
                end else if (TICK && SHIFT_ENABLE) begin
                    BIT_CNT <= BIT_CNT + 3'd1;
                end

                if (TICK) begin
                    CURRENT_STATE  <= STATERAM[STATE_ADDR];
                    BAUD_TICK      <= 8'd0;
                    HALF_BAUD_TICK <= 4'd0;
                    SHORT          <= 2'd0;

                    if (LOAD) begin
                        SHIFT_REG <= ui_in;
                    end else if (SHIFT_ENABLE) begin
                        SHIFT_REG <= {SHIFT_REG[6:0], SR_DATA_IN};
                    end
                end else begin
                    BAUD_TICK      <= BAUD_TICK + 8'd1;
                    HALF_BAUD_TICK <= HALF_BAUD_TICK + 4'd1;
                    SHORT          <= SHORT + 2'd1;
                end
            end
        end
    end

    always @(*) begin
        case (BAUD_SEL)
            2'b00: TICK = BAUD_TICK_CARRY;
            2'b01: TICK = HALF_BAUD_TICK_CARRY;
            2'b10: TICK = SHORT_CARRY;
            2'b11: TICK = 1'b1;
            default: TICK = 1'b1;
        endcase
    end

    assign uo_out = uio_in[7] ? SHIFT_REG : OUTPUTRAM_OUT[8:1];

    assign uio_out = {6'b000000,
                      (re_i && PUSH_PULL_EN) ? DATA_MUX_OUT : 1'b0,
                      (re_i && PUSH_PULL_EN) ? O0_DRV       : 1'b0};

    assign uio_oe  = re_i ? {6'b000000,
                             PUSH_PULL_EN ? 1'b1 : ~DATA_MUX_OUT,
                             PUSH_PULL_EN ? 1'b1 : ~O0_DRV}
                          : 8'b00000000;

    wire _unused = &{ena, 1'b0};

endmodule
/* verilator lint_on DECLFILENAME */
`default_nettype wire
