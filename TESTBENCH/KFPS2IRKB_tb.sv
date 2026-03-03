`define TB_CYCLE        20
`define TB_FINISH_COUNT 400000

module tb();

    timeunit        1ns;
    timeprecision   10ps;

    //
    // Generate wave file to check
    //
`ifdef IVERILOG
    initial begin
        $dumpfile("tb.vcd");
        $dumpvars(0, tb);
    end
`endif

    //
    // Generate clock
    //
    logic   clock;
    initial clock = 1'b0;
    always #(`TB_CYCLE / 2) clock = ~clock;

    //
    // Generate reset
    //
    logic reset;
    initial begin
        reset = 1'b1;
            # (`TB_CYCLE * 10)
        reset = 1'b0;
    end

    //
    // Cycle counter
    //
    logic   [31:0]  tb_cycle_counter;
    always_ff @(negedge clock, posedge reset) begin
        if (reset)
            tb_cycle_counter <= 32'h0;
        else
            tb_cycle_counter <= tb_cycle_counter + 32'h1;
    end

    always_comb begin
        if (tb_cycle_counter == `TB_FINISH_COUNT) begin
            $display("***** SIMULATION TIMEOUT ***** at %d", tb_cycle_counter);
`ifdef IVERILOG
            $finish;
`elsif  MODELSIM
            $stop;
`else
            $finish;
`endif
        end
    end

    logic           device_clock;
    logic           device_data;
    logic           tx_allowed;
    logic           ir_signal;

    KFPS2IRKB #(
        .over_time(16'd40),
        .bit_phase_cycle(16'd12-16'd1),
        .typematic_period_cycles(23'd500)
    ) u_KFPS2IRKB (
        .clock(clock),
        .reset(reset),
        .device_clock(device_clock),
        .device_data(device_data),
        .tx_allowed(tx_allowed),
        .ir_signal(ir_signal)
    );

    integer frame_count;
    logic prev_sending;

    always_ff @(posedge clock, posedge reset) begin
        if (reset) begin
            frame_count <= 0;
            prev_sending <= 1'b0;
        end
        else begin
            if (prev_sending && ~u_KFPS2IRKB.sending)
                frame_count <= frame_count + 1;
            prev_sending <= u_KFPS2IRKB.sending;
        end
    end

    task automatic task_init();
    begin
        device_clock = 1'b1;
        device_data = 1'b1;
        tx_allowed = 1'b1;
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

    task automatic wait_for_frame_count(input integer target, input integer max_cycles);
        integer i;
    begin
        for (i = 0; i < max_cycles; i = i + 1) begin
            @(posedge clock);
            if (frame_count >= target) return;
        end
        $fatal(1, "Timed out waiting for frame_count=%0d, current=%0d", target, frame_count);
    end
    endtask

    task automatic wait_for_sending(input integer max_cycles);
        integer i;
    begin
        for (i = 0; i < max_cycles; i = i + 1) begin
            @(posedge clock);
            if (u_KFPS2IRKB.sending) return;
        end
        $fatal(1, "Timed out waiting for transmission start");
    end
    endtask

    integer base_frames;
    integer half_step_count;
    integer max_half_pos;
    integer prev_half_pos;

    initial begin
        task_init();
        @(negedge reset);
        @(posedge clock);

        // 1) Frame length: 42 half-bits.
        send_ps2_byte(8'h1C);
        wait_for_sending(8000);
        half_step_count = 1;
        max_half_pos = u_KFPS2IRKB.half_bit_pos;
        prev_half_pos = u_KFPS2IRKB.half_bit_pos;

        while (u_KFPS2IRKB.sending) begin
            @(posedge clock);
            if (u_KFPS2IRKB.sending && (u_KFPS2IRKB.half_bit_pos != prev_half_pos)) begin
                half_step_count = half_step_count + 1;
                prev_half_pos = u_KFPS2IRKB.half_bit_pos;
                if (u_KFPS2IRKB.half_bit_pos > max_half_pos)
                    max_half_pos = u_KFPS2IRKB.half_bit_pos;
            end
        end

        assert (max_half_pos == 41) else
            $fatal(1, "Expected max half-bit position 41, got %0d", max_half_pos);
        assert (half_step_count == 42) else
            $fatal(1, "Expected 42 half-bits, got %0d", half_step_count);
        wait_for_frame_count(1, 8000);

        // 2) Queueing: two quick keycodes must produce two frames.
        base_frames = frame_count;
        send_ps2_byte(8'h21);
        send_ps2_byte(8'h32);
        wait_for_frame_count(base_frames + 2, 20000);

        // 3) Typematic filtering: repeat make code inside window should be filtered.
        base_frames = frame_count;
        send_ps2_byte(8'h1C);
        wait_for_frame_count(base_frames + 1, 12000);
        send_ps2_byte(8'h1C);
        repeat (300) @(posedge clock);
        assert (frame_count == base_frames + 1) else
            $fatal(1, "Typematic filter failed, unexpected repeated frame");
        repeat (700) @(posedge clock);
        send_ps2_byte(8'h1C);
        wait_for_frame_count(base_frames + 2, 12000);

        // 4) tx_allowed gate: queued key must wait until tx_allowed is asserted.
        base_frames = frame_count;
        tx_allowed = 1'b0;
        send_ps2_byte(8'h23);
        repeat (500) @(posedge clock);
        assert (frame_count == base_frames) else
            $fatal(1, "Frame started while tx_allowed=0");
        assert (u_KFPS2IRKB.queue_head != u_KFPS2IRKB.queue_tail) else
            $fatal(1, "Expected pending queued key while tx_allowed=0");
        tx_allowed = 1'b1;
        wait_for_frame_count(base_frames + 1, 12000);

        $display("KFPS2IRKB_tb: PASS");
        $finish;
    end

endmodule

