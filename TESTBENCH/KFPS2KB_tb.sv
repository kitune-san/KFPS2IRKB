`define TB_CYCLE        20
`define TB_FINISH_COUNT 300000

module tb();

    timeunit        1ns;
    timeprecision   10ps;

`ifdef IVERILOG
    initial begin
        $dumpfile("tb_kfps2kb.vcd");
        $dumpvars(0, tb);
    end
`endif

    logic clock;
    initial clock = 1'b0;
    always #(`TB_CYCLE / 2) clock = ~clock;

    logic reset;
    initial begin
        reset = 1'b1;
        #(`TB_CYCLE * 10);
        reset = 1'b0;
    end

    logic [31:0] tb_cycle_counter;
    always_ff @(negedge clock, posedge reset) begin
        if (reset)
            tb_cycle_counter <= 32'h0;
        else
            tb_cycle_counter <= tb_cycle_counter + 32'h1;
    end

    always_comb begin
        if (tb_cycle_counter == `TB_FINISH_COUNT) begin
            $fatal(1, "SIMULATION TIMEOUT at cycle %0d", tb_cycle_counter);
        end
    end

    logic       device_clock;
    logic       device_data;
    logic       irq;
    logic [7:0] keycode;
    logic       clear_keycode;

    KFPS2KB #(
        .over_time(16'd2000)
    ) u_KFPS2KB (
        .clock(clock),
        .reset(reset),
        .device_clock(device_clock),
        .device_data(device_data),
        .irq(irq),
        .keycode(keycode),
        .clear_keycode(clear_keycode)
    );

    task automatic init_lines();
    begin
        device_clock = 1'b1;
        device_data = 1'b1;
        clear_keycode = 1'b0;
    end
    endtask

    task automatic send_ps2_bit(input logic bit_value);
    begin
        device_data = bit_value;
        #(`TB_CYCLE * 2);
        device_clock = 1'b1;
        #(`TB_CYCLE * 2);
        device_clock = 1'b0;
        #(`TB_CYCLE * 2);
        device_clock = 1'b1;
        #(`TB_CYCLE * 2);
    end
    endtask

    task automatic send_ps2_byte(input logic [7:0] data_byte);
        logic parity_bit;
        integer i;
    begin
        parity_bit = ~^data_byte;
        send_ps2_bit(1'b0);
        for (i = 0; i < 8; i = i + 1) begin
            send_ps2_bit(data_byte[i]);
        end
        send_ps2_bit(parity_bit);
        send_ps2_bit(1'b1);
        #(`TB_CYCLE * 8);
    end
    endtask

    task automatic pulse_clear_keycode();
    begin
        clear_keycode = 1'b1;
        @(posedge clock);
        clear_keycode = 1'b0;
        @(posedge clock);
    end
    endtask

    task automatic wait_irq_high(input integer max_cycles, input string reason);
        integer i;
    begin
        for (i = 0; i < max_cycles; i = i + 1) begin
            @(posedge clock);
            if (irq == 1'b1) return;
        end
        $fatal(1, "IRQ did not assert: %s", reason);
    end
    endtask

    task automatic expect_no_irq(input integer cycles, input string reason);
        integer i;
    begin
        for (i = 0; i < cycles; i = i + 1) begin
            @(posedge clock);
            if (irq == 1'b1) begin
                $fatal(1, "Unexpected IRQ: %s", reason);
            end
        end
    end
    endtask

    initial begin
        init_lines();
        @(negedge reset);
        @(posedge clock);

        send_ps2_byte(8'h1C);
        wait_irq_high(2000, "Make code should assert IRQ");
        assert (keycode == 8'h1E) else $fatal(1, "Expected make keycode 0x1E, got 0x%02h", keycode);
        pulse_clear_keycode();
        assert (irq == 1'b0) else $fatal(1, "IRQ should clear after clear_keycode");

        send_ps2_byte(8'hE0);
        expect_no_irq(200, "E0 prefix must not raise IRQ");
        assert (keycode == 8'h00) else $fatal(1, "E0 should not produce keycode");

        send_ps2_byte(8'hE1);
        expect_no_irq(200, "E1 prefix must not raise IRQ");
        assert (keycode == 8'h00) else $fatal(1, "E1 should not produce keycode");

        send_ps2_byte(8'hFA);
        expect_no_irq(200, "FA ACK must not raise IRQ");
        assert (keycode == 8'h00) else $fatal(1, "FA should not produce keycode");

        send_ps2_byte(8'hF0);
        expect_no_irq(200, "F0 prefix alone must not raise IRQ");
        pulse_clear_keycode();

        send_ps2_byte(8'h1C);
        wait_irq_high(2000, "Break sequence should assert IRQ on second byte");
        assert (keycode == 8'h9E) else $fatal(1, "Expected break keycode 0x9E, got 0x%02h", keycode);
        pulse_clear_keycode();
        assert (irq == 1'b0) else $fatal(1, "IRQ should clear after break");

        send_ps2_byte(8'h1C);
        wait_irq_high(2000, "Second make should still work");
        assert (keycode == 8'h1E) else $fatal(1, "Expected make keycode 0x1E after break, got 0x%02h", keycode);

        $display("KFPS2KB_tb: PASS");
        $finish;
    end

endmodule
