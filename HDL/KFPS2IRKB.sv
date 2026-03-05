//
// KFPS2IRKB
// PS/2 keyboard converter for PCjr
//
// Written by kitune-san
//
module KFPS2IRKB #(
    parameter over_time = 16'd1000,
    parameter bit_phase_cycle = 16'd22000-16'd1,   // 440us @ 50MHz
    parameter [22:0] typematic_period_cycles = 23'd5000000-23'd1
) (
    input   logic           clock,
    input   logic           reset,

    input   logic           device_clock,
    input   logic           device_data,
    input   logic           tx_allowed,

    output  logic           ir_signal
);
    localparam [5:0] FRAME_HALF_BITS = 6'd42;
    localparam [15:0] HALF_BIT_CYCLE = {1'b0, bit_phase_cycle[15:1]};

    logic           irq;
    logic   [7:0]   keycode;
    logic           clear_keycode;

    logic   [7:0]   key_queue [0:15];
    logic   [3:0]   queue_head;
    logic   [3:0]   queue_tail;
    logic           irq_processed;

    logic   [7:0]   scancode;
    logic   [5:0]   half_bit_pos;
    logic   [15:0]  phase_cycle_count;
    logic           sending;
    logic           parity_bit;
    logic           current_bit;

    logic   [22:0]  typematic_timer;
    logic   [6:0]   last_make_key;

    wire    [3:0]   queue_tail_next = queue_tail + 4'd1;
    wire            queue_empty = (queue_head == queue_tail);
    wire            queue_full = (queue_tail_next == queue_head);
    wire    [7:0]   queue_front = key_queue[queue_head];
    wire            typematic_active = |typematic_timer;
    wire            is_repeat_filtered = ~keycode[7] &&
                                         (keycode[6:0] == last_make_key) &&
                                         typematic_active;

    integer queue_init_idx;

    //
    // PS/2 Keyboard
    //
    KFPS2KB #(
        .over_time          (over_time)
    ) u_KFPS2KB (
        .clock              (clock),
        .reset              (reset),
        .device_clock       (device_clock),
        .device_data        (device_data),
        .irq                (irq),
        .keycode            (keycode),
        .clear_keycode      (clear_keycode)
    );

    //
    // Receive keycodes and enqueue for IR transmission.
    //
    always_ff @(posedge clock, posedge reset) begin
        if (reset) begin
            clear_keycode <= 1'b0;
            irq_processed <= 1'b0;
            queue_tail <= 4'd0;
            typematic_timer <= 23'd0;
            last_make_key <= 7'd0;

            for (queue_init_idx = 0; queue_init_idx < 16; queue_init_idx = queue_init_idx + 1) begin
                key_queue[queue_init_idx] <= 8'h00;
            end
        end
        else begin
            clear_keycode <= 1'b0;

            if (typematic_active)
                typematic_timer <= typematic_timer - 23'd1;

            if (irq && ~irq_processed) begin
                clear_keycode <= 1'b1;
                irq_processed <= 1'b1;

                if (keycode[7]) begin
                    if (~queue_full) begin
                        key_queue[queue_tail] <= keycode;
                        queue_tail <= queue_tail_next;
                    end
                    typematic_timer <= 23'd0;
                end
                else if (~is_repeat_filtered) begin
                    if (~queue_full) begin
                        key_queue[queue_tail] <= keycode;
                        queue_tail <= queue_tail_next;
                    end
                    last_make_key <= keycode[6:0];
                    typematic_timer <= typematic_period_cycles;
                end
            end
            else if (~irq) begin
                irq_processed <= 1'b0;
            end
        end
    end

    //
    // Start and advance frame transmission.
    //
    always_ff @(posedge clock, posedge reset) begin
        if (reset) begin
            scancode <= 8'h00;
            half_bit_pos <= 6'd0;
            sending <= 1'b0;
            parity_bit <= 1'b0;
            queue_head <= 4'd0;
        end
        else if (~sending) begin
            if (~queue_empty && tx_allowed) begin
                scancode <= queue_front;
                half_bit_pos <= 6'd0;
                sending <= 1'b1;
                parity_bit <= ^queue_front;
                queue_head <= queue_head + 4'd1;
            end
        end
        else if (~|phase_cycle_count) begin
            if (half_bit_pos == (FRAME_HALF_BITS - 6'd1)) begin
                sending <= 1'b0;
                half_bit_pos <= 6'd0;
            end
            else begin
                half_bit_pos <= half_bit_pos + 6'd1;
            end
        end
    end

    //
    // Half-bit timing generator.
    //
    always_ff @(posedge clock, posedge reset) begin
        if (reset)
            phase_cycle_count <= HALF_BIT_CYCLE;
        else if (~sending)
            phase_cycle_count <= HALF_BIT_CYCLE;
        else if (~|phase_cycle_count)
            phase_cycle_count <= HALF_BIT_CYCLE;
        else
            phase_cycle_count <= phase_cycle_count - 16'd1;
    end

    //
    // Select current Manchester half-bit value.
    //
    always_ff @(posedge clock, posedge reset) begin
        if (reset)
            current_bit <= 1'b0;
        else if (sending) begin
            case (half_bit_pos)
                6'd0:   current_bit <= 1'b1;
                6'd1:   current_bit <= 1'b0;
                6'd2:   current_bit <= scancode[0];
                6'd3:   current_bit <= ~scancode[0];
                6'd4:   current_bit <= scancode[1];
                6'd5:   current_bit <= ~scancode[1];
                6'd6:   current_bit <= scancode[2];
                6'd7:   current_bit <= ~scancode[2];
                6'd8:   current_bit <= scancode[3];
                6'd9:   current_bit <= ~scancode[3];
                6'd10:  current_bit <= scancode[4];
                6'd11:  current_bit <= ~scancode[4];
                6'd12:  current_bit <= scancode[5];
                6'd13:  current_bit <= ~scancode[5];
                6'd14:  current_bit <= scancode[6];
                6'd15:  current_bit <= ~scancode[6];
                6'd16:  current_bit <= scancode[7];
                6'd17:  current_bit <= ~scancode[7];
                6'd18:  current_bit <= parity_bit;
                6'd19:  current_bit <= ~parity_bit;
                default:current_bit <= 1'b0;
            endcase
        end
        else begin
            current_bit <= 1'b0;
        end
    end

    //
    // Output ir signal.
    //
    always_ff @(posedge clock, posedge reset) begin
        if (reset)
            ir_signal <= 1'b1;
        else if (sending)
            ir_signal <= ~current_bit;
        else
            ir_signal <= 1'b1;
    end

endmodule

